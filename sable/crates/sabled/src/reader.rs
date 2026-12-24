//! `org.sableos.Reader`: the books in the owner's folders, their text a
//! chapter at a time, and where the owner is in each. The Reader itself sees
//! none of the owner's files: pictures it shows are put in its cache.

pub mod book;
mod catalog;
mod dictionary;
pub mod markup;
pub mod text;

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::hash::{DefaultHasher, Hash as _, Hasher as _};
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

use jiff::Timestamp;
use marathon_rt::daemon::Shared;
use serde::{Deserialize, Serialize};
use zbus::{fdo, interface};

use crate::chosen::{self, Chosen};
use crate::copies;
use crate::service::{self, failed};
use crate::Fault;
use book::{Book, Entry};
use markup::{Block, Kind};

const FILE: &str = "books.json";
/// Folders and files the owner added.
const CHOSEN: &str = "book-folders.json";
/// Folders into folders that are looked through, and books that are listed.
const DEPTH: usize = 5;
/// Places a search tells.
const HITS: usize = 200;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
struct Place {
    chapter: usize,
    block: usize,
    /// How far into the block, 0 to 1.
    part: f64,
    /// The words there, for a bookmark.
    #[serde(skip_serializing_if = "String::is_empty")]
    text: String,
}

/// What is kept about a book.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
struct Kept {
    title: String,
    author: String,
    cover: String,
    /// The file's size and time when it was read.
    size: u64,
    changed: u64,
    /// It could not be read; why.
    fault: String,
    place: Place,
    /// How far along, 0 to 1.
    progress: f64,
    /// When it was last open, in seconds; 0 for never.
    opened: i64,
    marks: Vec<Place>,
}

#[derive(Serialize)]
struct Listed<'a> {
    path: &'a str,
    #[serde(flatten)]
    kept: &'a Kept,
}

#[derive(Serialize)]
struct Opened<'a> {
    title: &'a str,
    author: &'a str,
    /// Its chapters are pages.
    paged: bool,
    contents: &'a [Entry],
    sizes: &'a [u64],
    place: &'a Place,
    marks: &'a [Place],
}

#[derive(Debug, PartialEq, Serialize)]
struct Hit {
    chapter: usize,
    block: usize,
    /// Around what was found, `StyledText`, with it in bold.
    text: String,
}

struct Shelf {
    folders: Vec<PathBuf>,
    /// Where the Reader can see files, and nothing else can be put.
    cache: PathBuf,
    books: BTreeMap<String, Kept>,
    open: Option<(String, Book)>,
}

fn is_book(path: &Path) -> bool {
    path.extension().and_then(|e| e.to_str()).is_some_and(|e| {
        ["epub", "pdf", "cbz", "cbr", "txt"].contains(&e.to_ascii_lowercase().as_str())
    })
}

pub fn key(text: &str) -> String {
    let mut hasher = DefaultHasher::new();
    text.hash(&mut hasher);
    format!("{:016x}", hasher.finish())
}

/// Puts a picture in `folder` of the cache, where the Reader sees it, once.
fn put(
    folder: &Path,
    name: &str,
    bytes: impl FnOnce() -> Result<Vec<u8>, Fault>,
) -> Result<String, Fault> {
    let ending = Path::new(name)
        .extension()
        .and_then(|e| e.to_str())
        .map(str::to_ascii_lowercase)
        .filter(|e| e.len() <= 4 && e.bytes().all(|b| b.is_ascii_alphanumeric()))
        .unwrap_or_else(|| "img".into());
    let path = folder.join(format!("{}.{ending}", key(name)));
    if !path.exists() {
        marathon_rt::fs::write_private(&path, &bytes()?)?;
    }
    Ok(path.to_string_lossy().into_owned())
}

impl Shelf {
    fn on_this_phone() -> Self {
        let home = marathon_rt::dirs::home();
        Self {
            folders: vec![
                home.join("Books"),
                service::folder("DOCUMENTS", "Documents"),
                service::folder("DOWNLOAD", "Downloads"),
                chosen::cards(),
            ],
            cache: marathon_rt::dirs::cache().join("marathon-apps/reader/books"),
            books: service::load(FILE),
            open: None,
        }
    }

    fn chosen(&self) -> Chosen {
        Chosen::load(CHOSEN, self.folders.clone())
    }

    /// Everywhere there are books.
    fn places(&self) -> Vec<PathBuf> {
        let chosen = self.chosen();
        self.folders.iter().chain(chosen.paths()).cloned().collect()
    }

    fn save(&self) -> Result<(), Fault> {
        service::save(FILE, &self.books)
    }

    /// `path`, if it is a book in one of the folders.
    fn allowed(&self, path: &str) -> Result<PathBuf, Fault> {
        let real = fs::canonicalize(path)?;
        let inside = self
            .places()
            .iter()
            .filter_map(|f| fs::canonicalize(f).ok())
            .any(|f| real.starts_with(f));
        if inside && is_book(&real) {
            Ok(real)
        } else {
            Err("this is not a book in your folders".into())
        }
    }

    /// Every book there is, new ones read for their names and covers.
    fn list(&mut self) -> Result<String, Fault> {
        let mut found = Vec::new();
        for place in self.places() {
            if place.is_file() {
                found.push(place);
            } else {
                service::find(&place, DEPTH, is_book, &mut found);
            }
        }
        let mut changed = false;
        let mut present = Vec::new();
        for path in found {
            let Some(name) = path.to_str() else { continue };
            let Ok(meta) = path.metadata() else { continue };
            let time = meta
                .modified()
                .ok()
                .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                .map_or(0, |t| t.as_secs());
            present.push(name.to_owned());
            let before = self.books.get(name);
            if before.is_some_and(|b| {
                (b.size, b.changed) == (meta.len(), time)
                    && (b.cover.is_empty() || Path::new(&b.cover).exists())
            }) {
                continue;
            }
            let mut kept = before.cloned().unwrap_or_default();
            (kept.size, kept.changed) = (meta.len(), time);
            // Should reading it end this service, it is not tried again.
            kept.title = path
                .file_stem()
                .unwrap_or_default()
                .to_string_lossy()
                .into_owned();
            kept.fault = "this file could not be read".into();
            self.books.insert(name.to_owned(), kept.clone());
            self.save()?;
            match Book::open(&path) {
                Ok(mut book) => {
                    kept.title.clone_from(&book.title);
                    kept.author.clone_from(&book.author);
                    let covers = self.cache.join("covers");
                    kept.cover = book
                        .cover()
                        .and_then(|(file, bytes)| {
                            // Of this version of the file.
                            put(&covers, &format!("{time}{name}{file}"), || Ok(bytes)).ok()
                        })
                        .unwrap_or_default();
                    kept.fault = String::new();
                }
                Err(e) => kept.fault = e.to_string(),
            }
            self.books.insert(name.to_owned(), kept);
            changed = true;
        }
        if changed {
            self.save()?;
        }
        // A book on a card that is out keeps its place, but is not shown.
        present.sort();
        present.dedup();
        let listed: Vec<Listed<'_>> = self
            .once(&present)
            .into_iter()
            .map(|(path, kept)| Listed { path, kept })
            .collect();
        Ok(serde_json::to_string(&listed)?)
    }

    /// These books, each once: of copies the one read last. Copies are the
    /// same file, or EPUBs with one title and author, as a shop or catalog
    /// changes them. In order of their paths.
    fn once(&self, present: &[String]) -> BTreeMap<&String, &Kept> {
        let mut all: Vec<_> = present
            .iter()
            .filter_map(|p| self.books.get_key_value(p))
            .collect();
        all.sort_by_key(|(_, kept)| std::cmp::Reverse(kept.opened));
        let mut sizes: BTreeMap<u64, Vec<&String>> = BTreeMap::new();
        let mut names = BTreeSet::new();
        all.into_iter()
            .filter(|(path, kept)| {
                let as_long = sizes.entry(kept.size).or_default();
                if as_long
                    .iter()
                    .any(|p| copies::same(Path::new(p), Path::new(path)))
                {
                    return false;
                }
                as_long.push(path);
                let name = [copies::plain(&kept.title), copies::person(&kept.author)];
                let epub = path.to_ascii_lowercase().ends_with(".epub");
                !epub || name.iter().any(String::is_empty) || names.insert(name)
            })
            .collect()
    }

    /// The owner's choice of a folder, or of a file that is not a copy.
    fn add(&mut self, path: &str) -> Result<(), Fault> {
        let copy = self.books.iter().find(|(p, _)| {
            Path::new(path).is_file()
                && *p != path
                && copies::same(Path::new(p), Path::new(path))
                && self.allowed(p).is_ok()
        });
        if let Some((_, kept)) = copy {
            return Err(format!("{} is in Reader already", kept.title).into());
        }
        self.chosen().add(path, is_book)
    }

    fn book(&mut self, path: &str) -> Result<&mut Book, Fault> {
        if self.open.as_ref().is_none_or(|(open, _)| open != path) {
            let book = Book::open(&self.allowed(path)?)?;
            self.open = Some((path.to_owned(), book));
        }
        self.open
            .as_mut()
            .map(|(_, book)| book)
            .ok_or_else(|| "not open".into())
    }

    fn start(&mut self, path: &str) -> Result<String, Fault> {
        self.book(path)?;
        // The pictures of the book before are taken out again when needed.
        let own = key(path);
        if let Ok(entries) = fs::read_dir(&self.cache) {
            for entry in entries.flatten() {
                let name = entry.file_name();
                if name != "covers" && name.to_string_lossy() != own {
                    fs::remove_dir_all(entry.path()).ok();
                }
            }
        }
        let kept = self.books.entry(path.to_owned()).or_default();
        kept.opened = Timestamp::now().as_second();
        self.save()?;
        let (Some((_, book)), Some(kept)) = (&self.open, self.books.get(path)) else {
            return Err("not open".into());
        };
        Ok(serde_json::to_string(&Opened {
            title: &book.title,
            author: &book.author,
            paged: book.paged(),
            contents: &book.contents,
            sizes: &book.sizes,
            place: &kept.place,
            marks: &kept.marks,
        })?)
    }

    fn chapter(&mut self, path: &str, n: usize) -> Result<String, Fault> {
        let folder = self.cache.join(key(path));
        let book = self.book(path)?;
        let mut blocks = book.chapter(n)?;
        for block in blocks.iter_mut().filter(|b| b.kind == Kind::Image) {
            // One that is missing leaves an empty block: places count them.
            let name = std::mem::take(&mut block.image);
            let Ok(file) = put(&folder, &name, || book.image(&name)) else {
                continue;
            };
            if let Ok(size) = imagesize::size(&file) {
                (block.width, block.height) = (size.width, size.height);
            }
            block.image = file;
        }
        Ok(serde_json::to_string(&blocks)?)
    }

    fn keep(&mut self, path: &str, change: impl FnOnce(&mut Kept)) -> Result<(), Fault> {
        change(self.books.get_mut(path).ok_or("no such book")?);
        self.save()
    }

    fn search(&mut self, path: &str, words: &str) -> Result<Vec<Hit>, Fault> {
        let words = words.trim().to_lowercase();
        let mut hits = Vec::new();
        if words.is_empty() {
            return Ok(hits);
        }
        let book = self.book(path)?;
        for chapter in 0..book.sizes.len() {
            let Ok(blocks) = book.chapter(chapter) else {
                continue;
            };
            // Numbered as `chapter` answers them.
            for (block, Block { text, .. }) in blocks.iter().enumerate() {
                if let Some(text) = around(&markup::plain(text), &words) {
                    hits.push(Hit {
                        chapter,
                        block,
                        text,
                    });
                    if hits.len() == HITS {
                        return Ok(hits);
                    }
                }
            }
        }
        Ok(hits)
    }
}

/// `words`, in lower case, in `text`, with some of what is around them.
fn around(text: &str, words: &str) -> Option<String> {
    // Compared letter by letter: lower case can be longer than upper.
    let letters: Vec<char> = text.chars().collect();
    let wanted: Vec<char> = words.chars().collect();
    let same = |a: char, b: char| a.to_lowercase().next() == Some(b);
    let at = letters
        .windows(wanted.len())
        .position(|w| w.iter().zip(&wanted).all(|(a, b)| same(*a, *b)))?;
    let end = at + wanted.len();
    let part =
        |from: usize, to: usize| markup::escape(&letters[from..to].iter().collect::<String>());
    let from = at.saturating_sub(30);
    let to = (end + 60).min(letters.len());
    Some(format!(
        "{}{}<b>{}</b>{}{}",
        if from > 0 { "…" } else { "" },
        part(from, at),
        part(at, end),
        part(end, to),
        if to < letters.len() { "…" } else { "" }
    ))
}

struct Reader(Shared<Shelf>);

/// What `work` finds, as JSON, while the books stay free.
async fn answer<R: Serialize + Send + 'static>(
    work: impl FnOnce() -> Result<R, Fault> + Send + 'static,
) -> fdo::Result<String> {
    service::used();
    blocking::unblock(move || Ok::<_, Fault>(serde_json::to_string(&work()?)?))
        .await
        .map_err(failed)
}

impl Reader {
    async fn on<R: Send + 'static>(
        &self,
        work: impl FnOnce(&mut Shelf) -> Result<R, Fault> + Send + 'static,
    ) -> fdo::Result<R> {
        service::used();
        self.0.with(|shelf| work(shelf).map_err(failed)).await
    }
}

#[interface(name = "org.sableos.Reader1")]
impl Reader {
    /// Every book, as a JSON list.
    async fn list(&self) -> fdo::Result<String> {
        self.on(Shelf::list).await
    }

    /// What is in a folder, to add books from it; `Chosen::look`.
    async fn look(&self, path: String) -> fdo::Result<String> {
        self.on(move |shelf| shelf.chosen().look(&path, is_book))
            .await
    }

    /// Lists the books of a folder too, or one file.
    async fn add(&self, path: String) -> fdo::Result<()> {
        self.on(move |shelf| shelf.add(&path)).await
    }

    async fn remove(&self, path: String) -> fdo::Result<()> {
        self.on(move |shelf| shelf.chosen().remove(&path)).await
    }

    /// A book's names, contents, chapter lengths, place and bookmarks.
    async fn open(&self, path: String) -> fdo::Result<String> {
        self.on(move |shelf| shelf.start(&path)).await
    }

    /// The blocks of a chapter, or a comic's page, as a JSON list.
    async fn chapter(&self, path: String, n: u32) -> fdo::Result<String> {
        self.on(move |shelf| shelf.chapter(&path, n as usize)).await
    }

    /// Keeps where the owner is, and how far along that is.
    async fn set_place(&self, path: String, place: String, progress: f64) -> fdo::Result<()> {
        self.on(move |shelf| {
            let place = serde_json::from_str(&place)?;
            shelf.keep(&path, |kept| {
                kept.place = place;
                kept.progress = progress.clamp(0.0, 1.0);
            })
        })
        .await
    }

    async fn set_marks(&self, path: String, marks: String) -> fdo::Result<()> {
        self.on(move |shelf| {
            let marks = serde_json::from_str(&marks)?;
            shelf.keep(&path, |kept| kept.marks = marks)
        })
        .await
    }

    /// What `word` means, as JSON: the word as the dictionary has it, or "",
    /// and its senses.
    async fn define(&self, word: String) -> fdo::Result<String> {
        answer(move || dictionary::define(Path::new(dictionary::FOLDER), &word)).await
    }

    /// The dictionary's words that begin with `start`, as a JSON list.
    async fn words(&self, start: String) -> fdo::Result<String> {
        answer(move || dictionary::like(Path::new(dictionary::FOLDER), &start)).await
    }

    /// A page of an online catalog, as JSON.
    async fn catalog(&self, url: String) -> fdo::Result<String> {
        answer(move || catalog::page(&url)).await
    }

    /// What a catalog has for `words`; `at` is its page's `search`.
    async fn search_catalog(&self, at: String, words: String) -> fdo::Result<String> {
        answer(move || catalog::search(&at, &words)).await
    }

    /// Begins to take a catalog's book into Books. The file it will be.
    async fn get_book(&self, url: String, title: String, kind: String) -> fdo::Result<String> {
        service::used();
        let folder = marathon_rt::dirs::home().join("Books");
        blocking::unblock(move || catalog::get(&folder, url, &title, &kind))
            .await
            .map_err(failed)
    }

    /// How much of that file has come in, in percent.
    async fn got(&self, file: String) -> fdo::Result<i32> {
        service::used();
        blocking::unblock(move || catalog::got(Path::new(&file)))
            .await
            .map_err(failed)
    }

    /// Where `words` are, as a JSON list of chapter, block and text.
    async fn search(&self, path: String, words: String) -> fdo::Result<String> {
        self.on(move |shelf| Ok(serde_json::to_string(&shelf.search(&path, &words)?)?))
            .await
    }
}

pub async fn serve() -> Result<(), Fault> {
    let shelf = blocking::unblock(Shelf::on_this_phone).await;
    service::serve("Reader", Reader(Shared::new(shelf))).await
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    fn shelf(dir: &Path) -> Shelf {
        // `save` writes there.
        std::env::set_var("XDG_DATA_HOME", dir.join("data"));
        fs::create_dir_all(dir.join("Books/deep")).unwrap();
        Shelf {
            folders: vec![dir.join("Books")],
            cache: dir.join("cache"),
            books: BTreeMap::new(),
            open: None,
        }
    }

    #[test]
    fn books_are_found_read_and_kept() {
        let _one = service::tests::data();
        let dir = tempfile::tempdir().unwrap();
        let mut shelf = shelf(dir.path());
        let path = dir.path().join("Books/deep/x.epub");
        book::tests::epub(&path, &[]);
        fs::write(dir.path().join("Books/broken.epub"), "no zip").unwrap();
        fs::write(dir.path().join("Books/.hidden.txt"), "x").unwrap();
        fs::write(dir.path().join("Books/list.doc"), "x").unwrap();

        let list: serde_json::Value = serde_json::from_str(&shelf.list().unwrap()).unwrap();
        assert_eq!(list.as_array().unwrap().len(), 2);
        assert_ne!(list[0]["fault"], "");
        assert_eq!(list[1]["title"], "A Tale");
        assert_eq!(
            fs::read(list[1]["cover"].as_str().unwrap()).unwrap(),
            b"jpeg"
        );

        let path = path.to_str().unwrap();
        let open: serde_json::Value = serde_json::from_str(&shelf.start(path).unwrap()).unwrap();
        assert_eq!(open["contents"][1]["id"], "mid");
        let blocks: Vec<Block> = serde_json::from_str(&shelf.chapter(path, 0).unwrap()).unwrap();
        assert!(Path::new(&blocks[2].image).starts_with(dir.path().join("cache")));

        let place = Place {
            chapter: 1,
            block: 1,
            ..Place::default()
        };
        shelf.keep(path, |k| k.place = place.clone()).unwrap();
        let open: serde_json::Value = serde_json::from_str(&shelf.start(path).unwrap()).unwrap();
        assert_eq!(open["place"]["chapter"], 1);

        let hits = shelf.search(path, " WHALE").unwrap();
        assert_eq!(hits.len(), 2);
        assert_eq!(hits[0].text, "The first <b>whale</b>.");
        assert_eq!((hits[1].chapter, hits[1].block), (1, 1));
    }

    #[test]
    fn a_book_is_listed_once() {
        let _one = service::tests::data();
        let dir = tempfile::tempdir().unwrap();
        let mut shelf = shelf(dir.path());
        let at = |name: &str| dir.path().join(name);
        fs::create_dir(at("more")).unwrap();
        shelf.folders.push(at("more"));
        // Comics of one name are two, unless they are the same file.
        for (name, page) in [
            ("Books/1.cbz", "a"),
            ("more/1.cbz", "b"),
            ("more/2.cbz", "a"),
        ] {
            book::tests::archive(&at(name), &[("p.jpg", page)]);
        }
        book::tests::epub(&at("Books/tale.epub"), &[]);
        book::tests::epub(&at("more/tale, again.epub"), &[("more.txt", "x")]);
        let listed = |shelf: &mut Shelf| -> Vec<String> {
            let list: serde_json::Value = serde_json::from_str(&shelf.list().unwrap()).unwrap();
            let path = |b: &serde_json::Value| b["path"].as_str().unwrap().to_owned();
            list.as_array()
                .unwrap()
                .iter()
                .map(|b| path(b).replace(&*dir.path().to_string_lossy(), ""))
                .collect()
        };
        let all = listed(&mut shelf);
        assert_eq!(all, ["/Books/1.cbz", "/Books/tale.epub", "/more/1.cbz"]);
        // The one being read is the one that is shown.
        shelf.start(at("more/2.cbz").to_str().unwrap()).unwrap();
        let all = listed(&mut shelf);
        assert_eq!(all, ["/Books/tale.epub", "/more/1.cbz", "/more/2.cbz"]);

        fs::copy(at("Books/1.cbz"), at("copy.cbz")).unwrap();
        let refused = shelf.add(at("copy.cbz").to_str().unwrap());
        assert!(refused.unwrap_err().to_string().contains("already"));
    }

    #[test]
    fn only_books_in_the_folders_open() {
        let _one = service::tests::data();
        let dir = tempfile::tempdir().unwrap();
        let mut shelf = shelf(dir.path());
        let outside = dir.path().join("secret.txt");
        fs::write(&outside, "secret").unwrap();
        std::os::unix::fs::symlink(&outside, dir.path().join("Books/link.txt")).unwrap();
        fs::write(dir.path().join("Books/key.pem"), "key").unwrap();
        for path in [
            "secret.txt",
            "Books/link.txt",
            "Books/../secret.txt",
            "Books/key.pem",
            "Books/none.txt",
        ] {
            assert!(
                shelf
                    .start(dir.path().join(path).to_str().unwrap())
                    .is_err(),
                "{path}"
            );
        }
        // Once the owner adds it, it is one.
        service::save(CHOSEN, &[fs::canonicalize(&outside).unwrap()]).unwrap();
        assert!(shelf.start(outside.to_str().unwrap()).is_ok());
        assert!(shelf.list().unwrap().contains("secret.txt"));
    }
}
