//! `org.sableos.Podcasts`: the shows the owner follows, their episodes and
//! where the owner is in each. Shows are found in Apple's public directory,
//! which needs no account; everything else comes from the show itself.
//!
//! An audiobook is a show too, its chapters in order: one of `LibriVox`'s,
//! which has a feed for each, or a folder of files, in Music/Audiobooks or
//! where the owner said.

use std::collections::{BTreeMap, BTreeSet};
use std::os::unix::fs::MetadataExt as _;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, PoisonError};

use jiff::Timestamp;
use marathon_rt::daemon::Shared;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use zbus::{fdo, interface};

use crate::chosen::{self, Chosen};
use crate::copies;
use crate::reader::{book::natural, markup};
use crate::service::{self, failed};
use crate::{web, Fault};

const FILE: &str = "podcasts.json";
/// Folders and files with audiobooks that the owner added.
const CHOSEN: &str = "audiobook-folders.json";
const DIRECTORY: &str = "https://itunes.apple.com/search?media=podcast&limit=40&term=";
const LIBRIVOX: &str = "https://librivox.org/api/feed/audiobooks/?format=json&coverart=1&limit=30&";
/// What an audiobook in a folder has for a feed, before the folder.
const FOLDER: &str = "folder:";
const SOUNDS: [&str; 9] = [
    "mp3", "m4a", "m4b", "aac", "ogg", "opus", "mp4", "flac", "wav",
];
const PICTURES: [&str; 4] = ["jpg", "jpeg", "png", "webp"];
/// Episodes kept of a show, the newest.
const KEPT: usize = 300;
/// The longest episode saved, in bytes.
const LARGEST: u64 = 2 << 30;
/// Shows looked at again when they were last read this long ago, in seconds.
const STALE: i64 = 3600;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
struct Episode {
    /// The feed's own name for it.
    id: String,
    title: String,
    /// When it came out, in seconds since the epoch.
    date: i64,
    /// How long it is, in seconds; 0 when the feed does not say.
    length: u32,
    url: String,
    notes: String,
    /// The file it was saved in, or "".
    file: String,
    /// Where the owner is, in seconds.
    place: u32,
    heard: bool,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
struct Show {
    name: String,
    author: String,
    /// Its picture: an address, or a file on the phone.
    art: String,
    about: String,
    checked: i64,
    /// Why it could not be read the last time, or "".
    fault: String,
    /// An audiobook.
    book: bool,
    /// When it was last heard, in seconds since the epoch.
    used: i64,
    /// The newest first; an audiobook's in order.
    episodes: Vec<Episode>,
}

type Shows = BTreeMap<String, Show>;

#[derive(Serialize)]
struct Listed<'a> {
    feed: &'a str,
    name: &'a str,
    author: &'a str,
    art: String,
    /// The first file of the owner's own book, which may have a picture in it.
    file: &'a str,
    fault: &'a str,
    book: bool,
    /// Episodes not heard.
    new: usize,
    all: usize,
    latest: i64,
    used: i64,
    /// How much of it is heard, from 0 to 1.
    part: f64,
}

#[derive(Serialize)]
struct Told<'a> {
    feed: &'a str,
    show: &'a str,
    art: String,
    /// How much of it has come in, in percent; -1 when it is not being saved.
    saving: i32,
    #[serde(flatten)]
    episode: &'a Episode,
}

#[derive(Debug, PartialEq, Serialize)]
struct Found {
    feed: String,
    name: String,
    author: String,
    art: String,
}

/// "1:02:03", "62:03" or "3723" in seconds.
fn seconds(text: &str) -> u32 {
    text.trim().split(':').fold(0_u32, |sum, part| {
        let whole = part.split('.').next().unwrap_or_default();
        sum.saturating_mul(60)
            .saturating_add(whole.trim().parse().unwrap_or(0))
    })
}

/// HTML as plain paragraphs.
pub fn words(html: &str) -> String {
    let text: Vec<String> = markup::blocks(html)
        .iter()
        .map(|b| markup::plain(&b.text))
        .filter(|t| !t.trim().is_empty())
        .collect();
    let mut text = text.join("\n");
    if let Some((end, _)) = text.char_indices().nth(4000) {
        text.truncate(end);
        text.push('…');
    }
    text
}

fn read(feed: &str) -> Result<Show, Fault> {
    let document = web::xml(feed)?;
    let channel = web::children(document.root_element(), "channel")
        .next()
        .ok_or("this is not a podcast")?;
    // Both "image" with a "url" in it, and iTunes's with an address.
    let art = |node: roxmltree::Node<'_, '_>| {
        web::children(node, "image")
            .find_map(|i| i.attribute("href").map(str::to_owned))
            .or_else(|| {
                web::children(node, "image")
                    .map(|i| web::said(i, "url"))
                    .find(|u| !u.is_empty())
            })
            .unwrap_or_default()
    };
    let mut episodes: Vec<Episode> = web::children(channel, "item")
        .filter_map(|item| {
            let url = web::children(item, "enclosure")
                .find(|e| !e.attribute("type").unwrap_or_default().starts_with("image"))?
                .attribute("url")?
                .trim()
                .to_owned();
            let guid = web::said(item, "guid");
            let date = web::said(item, "pubDate");
            let notes = ["description", "encoded", "summary"]
                .into_iter()
                .map(|n| web::said(item, n))
                .max_by_key(String::len)
                .unwrap_or_default();
            Some(Episode {
                id: if guid.is_empty() { url.clone() } else { guid },
                title: words(&web::said(item, "title")).replace('\n', " "),
                date: jiff::fmt::rfc2822::DateTimeParser::new()
                    .relaxed_weekday(true)
                    .parse_timestamp(date.as_str())
                    .map_or(0, Timestamp::as_second),
                length: seconds(&web::said(item, "duration")),
                url,
                notes: words(&notes),
                ..Episode::default()
            })
        })
        .collect();
    episodes.sort_by_key(|e| std::cmp::Reverse(e.date));
    Ok(Show {
        name: web::said(channel, "title"),
        author: web::said(channel, "author"),
        art: art(channel),
        about: words(&web::said(channel, "description")),
        checked: Timestamp::now().as_second(),
        used: 0,
        fault: String::new(),
        book: false,
        episodes,
    })
}

impl Show {
    /// How much of it is heard. Chapters whose length is not known count as
    /// the others do.
    fn part(&self) -> f64 {
        let known: Vec<_> = self.episodes.iter().filter(|e| e.length > 0).collect();
        let usual = known
            .iter()
            .map(|e| f64::from(e.length))
            .sum::<f64>()
            .max(1.0)
            / f64::from(u32::try_from(known.len()).unwrap_or(1).max(1));
        let long = |e: &Episode| {
            if e.length > 0 {
                f64::from(e.length)
            } else {
                usual
            }
        };
        let heard = |e: &Episode| {
            if e.heard {
                long(e)
            } else {
                f64::from(e.place).min(long(e))
            }
        };
        let whole: f64 = self.episodes.iter().map(long).sum();
        if whole > 0.0 {
            self.episodes.iter().map(heard).sum::<f64>() / whole
        } else {
            0.0
        }
    }

    /// What a feed says now, with what the owner did with its episodes. Of a
    /// show followed just now only the newest episode counts as new.
    fn update(&mut self, mut now: Self) {
        let first = self.checked == 0 && !now.book;
        for (n, episode) in now.episodes.iter_mut().enumerate() {
            match self.episodes.iter().find(|e| e.id == episode.id) {
                Some(old) => {
                    episode.file.clone_from(&old.file);
                    (episode.place, episode.heard) = (old.place, old.heard);
                    if episode.length == 0 {
                        episode.length = old.length;
                    }
                }
                None => episode.heard = first && n > 0,
            }
        }
        now.episodes.truncate(KEPT);
        // One that was saved stays when the feed drops it.
        let gone: Vec<Episode> = self
            .episodes
            .iter()
            .filter(|e| !e.file.is_empty() && now.episodes.iter().all(|n| n.id != e.id))
            .cloned()
            .collect();
        now.episodes.extend(gone);
        now.used = self.used;
        *self = now;
    }

    fn episode(&mut self, id: &str) -> Option<&mut Episode> {
        self.episodes.iter_mut().find(|e| e.id == id)
    }
}

/// A feed of `LibriVox`'s is a book, the chapters in the order they are read.
fn show_at(feed: &str) -> Result<Show, Fault> {
    let mut show = read(&web::text(feed)?)?;
    if feed.contains("://librivox.org/") || feed.contains("://www.librivox.org/") {
        show.book = true;
        // "Moby Dick by Herman Melville (1819 - 1891) | LibriVox"
        let name = show.name.trim_end_matches(" | LibriVox").to_owned();
        if let Some((title, author)) = name.rsplit_once(" by ") {
            show.name = title.to_owned();
            show.author = author.split(" (").next().unwrap_or(author).to_owned();
        } else {
            show.name = name;
        }
        show.episodes.reverse();
        // One day for all of them: then the feed's own order is the book's.
        if show
            .episodes
            .iter()
            .all(|e| e.date == show.episodes[0].date)
        {
            show.episodes.reverse();
        }
        if show.art.is_empty() {
            show.art = show
                .episodes
                .iter()
                .find_map(|e| archived(&e.url))
                .unwrap_or_default();
        }
    }
    Ok(show)
}

/// `LibriVox` keeps its books at the Internet Archive, which has a picture of
/// each.
fn archived(url: &str) -> Option<String> {
    let book = url
        .split_once("archive.org/download/")?
        .1
        .split('/')
        .next()?;
    (!book.is_empty()).then(|| format!("https://archive.org/services/img/{book}"))
}

/// The names a picture of a book's cover goes by.
const COVERS: [&str; 4] = ["cover", "folder", "front", "albumart"];

/// The picture that lies beside a book's files: one named for it, or else in
/// a folder of the book's own the largest.
fn cover_of(book: &Path, files: &[PathBuf]) -> Option<PathBuf> {
    let own = book.is_dir();
    let folder = if own { book } else { book.parent()? };
    let mut folders = vec![folder.to_owned()];
    folders.extend(files.first().and_then(|f| f.parent()).map(Path::to_owned));
    let mut found: Vec<(bool, u64, PathBuf)> = folders
        .iter()
        .filter_map(|folder| std::fs::read_dir(folder).ok())
        .flat_map(|entries| entries.flatten().map(|e| e.path()))
        .filter(|path| {
            path.extension()
                .and_then(|e| e.to_str())
                .is_some_and(|e| PICTURES.contains(&e.to_ascii_lowercase().as_str()))
        })
        .filter_map(|path| {
            let name = stem(&path).to_lowercase();
            let named = if own {
                COVERS.iter().any(|c| name.starts_with(c))
            } else {
                name == stem(book).to_lowercase()
            };
            let size = path.metadata().ok()?.len();
            (named || own).then_some((named, size, path))
        })
        .collect();
    found.sort();
    found.pop().map(|(.., path)| path)
}

/// `art` as an address, which a file's path is not yet.
fn address(art: &str) -> String {
    if !art.starts_with('/') {
        return art.to_owned();
    }
    art.bytes().fold("file://".to_owned(), |mut url, b| {
        if b.is_ascii_alphanumeric() || b"/-_.~".contains(&b) {
            url.push(char::from(b));
        } else {
            url.extend(format!("%{b:02X}").chars());
        }
        url
    })
}

fn is_sound(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| SOUNDS.contains(&e.to_ascii_lowercase().as_str()))
}

/// An m4b is a whole book; other files side by side are one's chapters.
fn is_chapter(path: &Path) -> bool {
    is_sound(path)
        && path
            .extension()
            .is_none_or(|e| !e.eq_ignore_ascii_case("m4b"))
}

fn stem(path: &Path) -> String {
    path.file_stem()
        .unwrap_or_default()
        .to_string_lossy()
        .into_owned()
}

/// The files at `book`, a folder or one file, as a show.
fn book_of(book: &Path, mut files: Vec<PathBuf>) -> (String, Show) {
    files.sort_by_cached_key(|f| natural(&f.to_string_lossy()));
    let name = if book.is_dir() {
        book.file_name()
            .unwrap_or_default()
            .to_string_lossy()
            .into_owned()
    } else {
        stem(book)
    };
    let show = Show {
        name,
        art: cover_of(book, &files).map_or_else(String::new, |p| p.to_string_lossy().into_owned()),
        book: true,
        checked: Timestamp::now().as_second(),
        episodes: files
            .iter()
            .map(|file| Episode {
                id: file.to_string_lossy().into_owned(),
                title: stem(file),
                file: file.to_string_lossy().into_owned(),
                ..Episode::default()
            })
            .collect(),
        ..Show::default()
    };
    (format!("{FOLDER}{}", book.display()), show)
}

/// Whether both are the same audiobook: the same files, or one of them from
/// `LibriVox` and as long, of one name.
fn twins(a: (&String, &Show), b: (&String, &Show)) -> bool {
    let ((a_feed, a), (b_feed, b)) = (a, b);
    if !a.book || !b.book || a.episodes.len() != b.episodes.len() || a.episodes.is_empty() {
        return false;
    }
    if a_feed.starts_with(FOLDER) && b_feed.starts_with(FOLDER) {
        let mut pairs = a.episodes.iter().zip(&b.episodes);
        return pairs.all(|(a, b)| copies::same(Path::new(&a.id), Path::new(&b.id)));
    }
    let author = [&a.author, &b.author].map(|n| copies::person(n));
    copies::plain(&a.name) == copies::plain(&b.name)
        && (author[0] == author[1] || author.iter().any(String::is_empty))
}

/// The feeds to list: each audiobook once, of copies the one begun, else the
/// one on the phone.
fn once<'a>(shows: &'a Shows, present: &BTreeSet<String>) -> Vec<(&'a String, &'a Show)> {
    let mut all: Vec<_> = shows
        .iter()
        .filter(|(feed, _)| !feed.starts_with(FOLDER) || present.contains(*feed))
        .collect();
    all.sort_by_key(|(feed, show)| {
        let begun = show.episodes.iter().any(|e| e.heard || e.place > 0);
        (!begun, !feed.starts_with(FOLDER))
    });
    let mut once: Vec<(&String, &Show)> = Vec::new();
    for show in all {
        if !once.iter().any(|other| twins(*other, show)) {
            once.push(show);
        }
    }
    once
}

/// Says no to what is all listed already.
fn new_here(shows: &Shows, books: &[(String, Show)]) -> Result<(), Fault> {
    let known = |feed: &String, book: &Show| {
        shows
            .iter()
            .any(|(f, s)| f != feed && twins((f, s), (feed, book)))
    };
    if !books.is_empty() && books.iter().all(|(feed, book)| known(feed, book)) {
        return Err("this audiobook is in Media already".into());
    }
    Ok(())
}

/// The books in `folder`: each folder in it, and each file by itself.
fn books_in(folder: &Path) -> Vec<(String, Show)> {
    let mut found = Vec::new();
    service::find(folder, 4, is_sound, &mut found);
    let mut books: BTreeMap<PathBuf, Vec<PathBuf>> = BTreeMap::new();
    for file in found {
        let of = file
            .strip_prefix(folder)
            .ok()
            .and_then(|p| p.components().next())
            .map(|first| folder.join(first));
        books.entry(of.unwrap_or_default()).or_default().push(file);
    }
    books
        .into_iter()
        .map(|(book, files)| book_of(&book, files))
        .collect()
}

/// The books at a place the owner added: a file, a folder with a book's files
/// in it, or a folder of books. What is in `own` is listed anyway.
fn books_at(place: &Path, own: &Path) -> Vec<(String, Show)> {
    let mut found = Vec::new();
    if place.is_file() {
        found.push(place.to_owned());
    } else {
        service::find(place, 0, is_chapter, &mut found);
        if found.is_empty() {
            let mut books = books_in(place);
            books.retain(|(_, show)| {
                let mut files = show.episodes.iter();
                !files.any(|e| Path::new(&e.id).starts_with(own))
            });
            return books;
        }
        found.clear();
        service::find(place, 4, is_sound, &mut found);
        found.retain(|file| !file.starts_with(own));
    }
    vec![book_of(place, found)]
}

/// Takes in the owner's audiobooks, those in `folder` and at the `chosen`
/// places, and lets go of those that are not there any more. Those that are.
fn take_books(shows: &mut Shows, folder: &Path, chosen: &[PathBuf]) -> BTreeSet<String> {
    let mut books = books_in(folder);
    books.extend(
        chosen
            .iter()
            .filter(|p| p.exists())
            .flat_map(|p| books_at(p, folder)),
    );
    let present: BTreeSet<String> = books.iter().map(|(feed, _)| feed.clone()).collect();
    // A book on a card that is out keeps its place, but is not shown.
    let out = |feed: &str| {
        feed.strip_prefix(FOLDER).is_some_and(|book| {
            chosen
                .iter()
                .any(|p| Path::new(book).starts_with(p) && !p.exists())
        })
    };
    shows.retain(|feed, _| !feed.starts_with(FOLDER) || present.contains(feed) || out(feed));
    for (feed, now) in books {
        let show = shows.entry(feed).or_default();
        // Its files are what it is: `update` would keep those that went.
        show.episodes
            .retain(|e| now.episodes.iter().any(|n| n.id == e.id));
        show.update(now);
    }
    present
}

/// Media sees the folders in `seen` only. A file elsewhere is linked into
/// its cache, `links`, which takes no room; links no book has any more go.
fn link_in(shows: &mut Shows, seen: &[PathBuf], links: &Path) {
    let mut used = BTreeSet::new();
    let mut link = |name: &str| {
        let file = Path::new(name);
        if seen.iter().any(|folder| file.starts_with(folder)) || !file.exists() {
            return None;
        }
        let ending = file.extension().unwrap_or_default().to_string_lossy();
        let link = links.join(format!("{}.{ending}", crate::reader::key(name)));
        if !same(file, &link) {
            std::fs::create_dir_all(links).ok();
            std::fs::remove_file(&link).ok();
            if let Err(e) = std::fs::hard_link(file, &link) {
                marathon_rt::log::warn("podcasts", format_args!("{}: {e}", file.display()));
                return None;
            }
        }
        let told = link.to_string_lossy().into_owned();
        used.insert(link);
        Some(told)
    };
    for (_, show) in shows
        .iter_mut()
        .filter(|(feed, _)| feed.starts_with(FOLDER))
    {
        for episode in &mut show.episodes {
            if let Some(file) = link(&episode.id) {
                episode.file = file;
            }
        }
        if let Some(art) = link(&show.art) {
            show.art = art;
        }
    }
    for entry in std::fs::read_dir(links).into_iter().flatten().flatten() {
        if !used.contains(&entry.path()) {
            std::fs::remove_file(entry.path()).ok();
        }
    }
}

/// Whether both are one file.
fn same(a: &Path, b: &Path) -> bool {
    let id = |p: &Path| p.metadata().map(|m| (m.dev(), m.ino())).ok();
    id(a).is_some_and(|a| Some(a) == id(b))
}

fn own_folder() -> PathBuf {
    service::folder("MUSIC", "Music").join("Audiobooks")
}

fn chosen() -> Chosen {
    Chosen::load(CHOSEN, vec![own_folder()])
}

/// The folders Media sees, as the shell's `sandbox.rs` gives them.
fn seen() -> Vec<PathBuf> {
    [
        ("PICTURES", "Pictures"),
        ("MUSIC", "Music"),
        ("VIDEOS", "Videos"),
        ("DOCUMENTS", "Documents"),
        ("DOWNLOAD", "Downloads"),
    ]
    .into_iter()
    .map(|(key, usual)| service::folder(key, usual))
    .chain([chosen::cards()])
    .collect()
}

/// `LibriVox`'s answer.
fn volumes(json: &str) -> Result<Vec<Found>, Fault> {
    let answer: Value = serde_json::from_str(json)?;
    let text = |v: &Value, key: &str| v[key].as_str().unwrap_or_default().trim().to_owned();
    Ok(answer["books"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|book| Found {
            feed: text(book, "url_rss"),
            name: text(book, "title"),
            author: book["authors"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|a| format!("{} {}", text(a, "first_name"), text(a, "last_name")))
                .collect::<Vec<_>>()
                .join(", "),
            art: text(book, "coverart_thumbnail"),
        })
        .filter(|f| !f.feed.is_empty())
        .collect())
}

/// Free audiobooks by title, and by their author's last name.
fn search_books(words: &str) -> Result<Vec<Found>, Fault> {
    let words = web::query(words);
    let mut books: Vec<Found> = Vec::new();
    let mut fault = None;
    for by in [format!("title=%5E{words}"), format!("author={words}")] {
        match web::text(&format!("{LIBRIVOX}{by}")).and_then(|json| volumes(&json)) {
            Ok(more) => {
                for book in more {
                    if books.iter().all(|b| b.feed != book.feed) {
                        books.push(book);
                    }
                }
            }
            // It answers 404 when it has none.
            Err(e) if e.to_string() == web::GONE => {}
            Err(e) => fault = Some(e),
        }
    }
    match fault {
        Some(e) if books.is_empty() => Err(e),
        _ => Ok(books),
    }
}

/// Apple's answer.
fn found(json: &str) -> Result<Vec<Found>, Fault> {
    let answer: Value = serde_json::from_str(json)?;
    let text = |v: &Value, key: &str| v[key].as_str().unwrap_or_default().to_owned();
    Ok(answer["results"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|show| Found {
            feed: text(show, "feedUrl"),
            name: text(show, "collectionName"),
            author: text(show, "artistName"),
            art: text(show, "artworkUrl100"),
        })
        .filter(|f| !f.feed.is_empty())
        .collect())
}

fn show<'a>(shows: &'a mut Shows, feed: &str) -> Result<&'a mut Show, Fault> {
    shows
        .get_mut(feed)
        .ok_or_else(|| "this show is not followed".into())
}

/// The folder of a show's saved episodes. It is in Music, which the Media
/// app sees.
fn folder(name: &str) -> PathBuf {
    service::folder("MUSIC", "Music")
        .join("Podcasts")
        .join(web::file_name(name))
}

/// The file an episode is saved in, one that is not there.
fn file(folder: &Path, episode: &Episode) -> PathBuf {
    let address = episode.url.split(['?', '#']).next().unwrap_or_default();
    let ending = Path::new(address)
        .extension()
        .and_then(|e| e.to_str())
        .map(str::to_ascii_lowercase)
        .filter(|e| ["mp3", "m4a", "aac", "ogg", "opus", "mp4", "m4b"].contains(&e.as_str()))
        .unwrap_or_else(|| "mp3".into());
    let name = web::file_name(&episode.title);
    (1..1000)
        .map(|n| match n {
            1 => folder.join(format!("{name}.{ending}")),
            n => folder.join(format!("{name} {n}.{ending}")),
        })
        .find(|p| !p.exists())
        .unwrap_or_default()
}

/// What is being saved: the feed, the episode and how much, in percent. One
/// that is taken out stops.
type Saving = Arc<Mutex<BTreeMap<(String, String), i32>>>;

struct Podcasts {
    shows: Shared<Shows>,
    saving: Saving,
    reading: Arc<AtomicBool>,
}

impl Podcasts {
    async fn with<R: Send + 'static>(
        &self,
        job: impl FnOnce(&mut Shows) -> Result<R, Fault> + Send + 'static,
    ) -> fdo::Result<R> {
        service::used();
        self.shows.with(move |s| job(s).map_err(failed)).await
    }

    async fn change<R: Send + 'static>(
        &self,
        job: impl FnOnce(&mut Shows) -> Result<R, Fault> + Send + 'static,
    ) -> fdo::Result<R> {
        self.with(move |shows| {
            let answer = job(shows)?;
            service::save(FILE, shows)?;
            Ok(answer)
        })
        .await
    }

    /// Reads these feeds again, one after another.
    async fn read_again(shows: Shared<Shows>, feeds: Vec<String>) -> Result<(), Fault> {
        for feed in feeds {
            service::used();
            let address = feed.clone();
            let now = blocking::unblock(move || show_at(&address)).await;
            shows
                .with(move |shows| {
                    // It may have been left in the meantime.
                    let Some(show) = shows.get_mut(&feed) else {
                        return Ok(());
                    };
                    match now {
                        Ok(now) => show.update(now),
                        Err(e) => show.fault = e.to_string(),
                    }
                    service::save(FILE, shows)
                })
                .await?;
        }
        Ok(())
    }
}

#[interface(name = "org.sableos.Podcasts1")]
impl Podcasts {
    /// The shows followed as a JSON list, the one with the newest episode
    /// first.
    async fn shows(&self) -> fdo::Result<String> {
        self.with(|shows| {
            let present = take_books(shows, &own_folder(), chosen().paths());
            let links = marathon_rt::dirs::cache().join("marathon-apps/music/audiobooks");
            link_in(shows, &seen(), &links);
            let mut listed: Vec<Listed<'_>> = once(shows, &present)
                .into_iter()
                .map(|(feed, show)| Listed {
                    feed,
                    name: &show.name,
                    author: &show.author,
                    art: address(&show.art),
                    file: if feed.starts_with(FOLDER) {
                        show.episodes.first().map_or("", |e| &e.file)
                    } else {
                        ""
                    },
                    fault: &show.fault,
                    book: show.book,
                    new: show.episodes.iter().filter(|e| !e.heard).count(),
                    all: show.episodes.len(),
                    latest: show.episodes.first().map_or(0, |e| e.date),
                    used: show.used,
                    part: show.part(),
                })
                .collect();
            listed.sort_by_key(|l| std::cmp::Reverse(l.latest));
            Ok(serde_json::to_string(&listed)?)
        })
        .await
    }

    /// What is in a folder, to add audiobooks from it; `Chosen::look`.
    async fn look(&self, path: String) -> fdo::Result<String> {
        self.with(move |_| chosen().look(&path, is_sound)).await
    }

    /// Lists a folder's audiobooks too, or one file.
    async fn add(&self, path: String) -> fdo::Result<()> {
        self.with(move |shows| {
            new_here(shows, &books_at(Path::new(&path), &own_folder()))?;
            chosen().add(&path, is_sound)
        })
        .await
    }

    async fn remove(&self, path: String) -> fdo::Result<()> {
        self.with(move |_| chosen().remove(&path)).await
    }

    /// The episodes of a show, or with "" those of all shows that are not
    /// heard, as a JSON list, the newest first.
    async fn episodes(&self, feed: String) -> fdo::Result<String> {
        let saving = self
            .saving
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone();
        self.with(move |shows| {
            let mut told: Vec<Told<'_>> = shows
                .iter()
                .filter(|(f, show)| {
                    if feed.is_empty() {
                        !show.book
                    } else {
                        **f == feed
                    }
                })
                .flat_map(|(feed, show)| {
                    let saving = &saving;
                    show.episodes.iter().map(move |episode| Told {
                        feed,
                        show: &show.name,
                        art: address(&show.art),
                        saving: saving
                            .get(&(feed.clone(), episode.id.clone()))
                            .copied()
                            .unwrap_or(-1),
                        episode,
                    })
                })
                .filter(|t| !feed.is_empty() || !t.episode.heard)
                .collect();
            if feed.is_empty() {
                told.sort_by_key(|t| std::cmp::Reverse(t.episode.date));
            }
            told.truncate(KEPT);
            Ok(serde_json::to_string(&told)?)
        })
        .await
    }

    /// Shows with these words, as a JSON list; or the show at an address.
    async fn search(&self, words: String) -> fdo::Result<String> {
        service::used();
        blocking::unblock(move || {
            let words = words.trim();
            let shows = if words.contains("://") {
                let show = read(&web::text(words)?)?;
                vec![Found {
                    feed: words.to_owned(),
                    name: show.name,
                    author: show.author,
                    art: show.art,
                }]
            } else {
                found(&web::text(&format!("{DIRECTORY}{}", web::query(words)))?)?
            };
            Ok::<_, Fault>(serde_json::to_string(&shows)?)
        })
        .await
        .map_err(failed)
    }

    /// Free audiobooks with this title or author, as a JSON list like
    /// `search`'s.
    async fn search_books(&self, words: String) -> fdo::Result<String> {
        service::used();
        blocking::unblock(move || {
            Ok::<_, Fault>(serde_json::to_string(&search_books(words.trim())?)?)
        })
        .await
        .map_err(failed)
    }

    /// Follows the show at `feed`, once it can be read.
    async fn follow(&self, feed: String) -> fdo::Result<()> {
        service::used();
        let address = feed.clone();
        let now = blocking::unblock(move || show_at(&address))
            .await
            .map_err(failed)?;
        self.change(move |shows| {
            let now = [(feed, now)];
            new_here(shows, &now)?;
            let [(feed, now)] = now;
            shows.entry(feed).or_default().update(now);
            Ok(())
        })
        .await
    }

    /// Follows it no more. What was saved of it goes too.
    /// A folder's files are the owner's own, and stay.
    async fn leave(&self, feed: String) -> fdo::Result<()> {
        if feed.starts_with(FOLDER) {
            return Err(failed("this audiobook is a folder on the phone"));
        }
        self.saving
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .retain(|(f, _), _| *f != feed);
        self.change(move |shows| {
            for episode in shows.remove(&feed).unwrap_or_default().episodes {
                if !episode.file.is_empty() {
                    std::fs::remove_file(&episode.file).ok();
                }
            }
            Ok(())
        })
        .await
    }

    /// Looks for new episodes: of every show with `all`, else of those not
    /// looked at for an hour. Whether it is looking; `busy` tells when it is
    /// done.
    async fn refresh(&self, all: bool) -> fdo::Result<bool> {
        let before = Timestamp::now().as_second() - STALE;
        let feeds = self
            .with(move |shows| {
                Ok(shows
                    .iter()
                    .filter(|(feed, _)| !feed.starts_with(FOLDER))
                    // A book does not change; those from before had no picture.
                    .filter(|(_, s)| {
                        if s.book {
                            s.art.is_empty()
                        } else {
                            all || s.checked < before
                        }
                    })
                    .map(|(feed, _)| feed.clone())
                    .collect::<Vec<_>>())
            })
            .await?;
        if feeds.is_empty() || self.reading.swap(true, Ordering::AcqRel) {
            return Ok(self.reading.load(Ordering::Acquire));
        }
        let (shows, reading) = (self.shows.clone(), Arc::clone(&self.reading));
        std::thread::spawn(move || {
            if let Err(e) = async_io::block_on(Self::read_again(shows, feeds)) {
                marathon_rt::log::warn("podcasts", format_args!("{e}"));
            }
            reading.store(false, Ordering::Release);
        });
        Ok(true)
    }

    /// Whether shows are being read or episodes saved.
    fn busy(&self) -> bool {
        self.reading.load(Ordering::Acquire)
            || !self
                .saving
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .is_empty()
    }

    /// Saves an episode on the phone; `episodes` tells how far it is.
    async fn save(&self, feed: String, id: String) -> fdo::Result<()> {
        let key = (feed.clone(), id.clone());
        let (episode, folder) = self
            .with(move |shows| {
                let show = show(shows, &feed)?;
                let folder = folder(&show.name);
                Ok((show.episode(&id).ok_or("no such episode")?.clone(), folder))
            })
            .await?;
        if !episode.file.is_empty() && Path::new(&episode.file).exists() {
            return Ok(());
        }
        if self
            .saving
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .insert(key.clone(), 0)
            .is_some()
        {
            return Ok(());
        }
        let (shows, saving) = (self.shows.clone(), Arc::clone(&self.saving));
        std::thread::spawn(move || {
            let to = file(&folder, &episode);
            let whole = web::size(&episode.url);
            let saved = web::download(&episode.url, &to, LARGEST, |done| {
                service::used();
                let mut saving = saving.lock().unwrap_or_else(PoisonError::into_inner);
                match saving.get_mut(&key) {
                    Some(now) => {
                        *now = web::percent(done, whole);
                        false
                    }
                    None => true,
                }
            });
            let (feed, id) = key.clone();
            let kept = saved.and_then(|()| {
                async_io::block_on(shows.with(move |shows| {
                    let episode = show(shows, &feed)?.episode(&id).ok_or("no such episode")?;
                    episode.file = to.to_string_lossy().into_owned();
                    service::save(FILE, shows)
                }))
            });
            if let Err(e) = kept {
                marathon_rt::log::warn("podcasts", format_args!("not saved: {e}"));
            }
            saving
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .remove(&key);
        });
        Ok(())
    }

    /// Deletes an episode's file, or stops saving it.
    async fn drop_file(&self, feed: String, id: String) -> fdo::Result<()> {
        if feed.starts_with(FOLDER) {
            return Err(failed("this audiobook is a folder on the phone"));
        }
        self.saving
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .remove(&(feed.clone(), id.clone()));
        self.change(move |shows| {
            let episode = show(shows, &feed)?.episode(&id).ok_or("no such episode")?;
            let file = std::mem::take(&mut episode.file);
            if !file.is_empty() {
                std::fs::remove_file(file).ok();
            }
            Ok(())
        })
        .await
    }

    /// Where the owner is in an episode, in seconds, how long it is, and
    /// whether it is heard.
    async fn keep(
        &self,
        feed: String,
        id: String,
        place: u32,
        length: u32,
        heard: bool,
    ) -> fdo::Result<()> {
        self.change(move |shows| {
            let show = show(shows, &feed)?;
            show.used = Timestamp::now().as_second();
            let episode = show.episode(&id).ok_or("no such episode")?;
            (episode.place, episode.heard) = (place, heard);
            if length > 0 {
                episode.length = length;
            }
            Ok(())
        })
        .await
    }
}

pub async fn serve() -> Result<(), Fault> {
    let shows = blocking::unblock(|| service::load::<Shows>(FILE)).await;
    service::serve(
        "Podcasts",
        Podcasts {
            shows: Shared::new(shows),
            saving: Saving::default(),
            reading: Arc::default(),
        },
    )
    .await
}

#[cfg(test)]
mod tests {
    use super::*;

    const FEED: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" version="2.0"><channel>
<title>Harbour Tales</title><itunes:author>Ann Example</itunes:author>
<image><url>https://pod.example/plain.jpg</url></image>
<itunes:image href="https://pod.example/art.jpg"/>
<item><title>One &amp; only</title><guid isPermaLink="false">a1</guid>
<pubDate>Mon, 07 Dec 2026 08:00:00 GMT</pubDate><itunes:duration>1:02:03</itunes:duration>
<enclosure url="https://pod.example/1.mp3?x=1" type="audio/mpeg" length="5"/>
<description><![CDATA[<p>First <b>words</b>.</p><p>More.</p>]]></description></item>
<item><title>Two</title><pubDate>Mon, 14 Dec 2026 08:00:00 -0500</pubDate>
<itunes:duration>754</itunes:duration>
<enclosure url="https://pod.example/2.m4a" type="audio/x-m4a"/></item>
<item><title>Only words</title><guid>c3</guid></item>
</channel></rss>"#;

    fn feed() -> Show {
        read(FEED).unwrap_or_default()
    }

    #[test]
    fn reads_a_feed() {
        let show = feed();
        assert_eq!(show.name, "Harbour Tales");
        assert_eq!(show.author, "Ann Example");
        assert_eq!(show.art, "https://pod.example/art.jpg");
        let told: Vec<_> = show
            .episodes
            .iter()
            .map(|e| (e.id.as_str(), e.title.as_str(), e.length))
            .collect();
        assert_eq!(
            told,
            [
                ("https://pod.example/2.m4a", "Two", 754),
                ("a1", "One & only", 3723)
            ]
        );
        assert_eq!(show.episodes[1].date, 1_796_630_400);
        assert_eq!(show.episodes[1].notes, "First words.\nMore.");
        assert!(read("<html/>").is_err());
    }

    #[test]
    fn what_the_owner_did_stays() {
        let mut show = Show::default();
        show.update(feed());
        // Only the newest is new.
        assert_eq!(
            show.episodes.iter().map(|e| e.heard).collect::<Vec<_>>(),
            [false, true]
        );
        if let Some(e) = show.episode("a1") {
            (e.place, e.heard, e.file) = (90, false, "/m/1.mp3".into());
        }
        show.update(feed());
        assert_eq!(
            (show.episodes[1].place, show.episodes[1].heard),
            (90, false)
        );
        // The feed drops both: the saved one stays.
        show.update(Show {
            checked: 1,
            ..Show::default()
        });
        assert_eq!(show.episodes.len(), 1);
        assert_eq!(show.episodes[0].id, "a1");
    }

    #[test]
    fn how_much_of_a_book_is_heard() {
        let of = |length, place, heard| Episode {
            length,
            place,
            heard,
            ..Episode::default()
        };
        let part = |episodes| {
            let share = Show {
                episodes,
                ..Show::default()
            }
            .part();
            (share * 100.0).round()
        };
        assert_eq!(part(vec![]), 0.0);
        assert_eq!(part(vec![of(100, 0, true), of(300, 100, false)]), 50.0);
        // The second is as long as the first, as far as is known.
        assert_eq!(part(vec![of(100, 0, true), of(0, 0, false)]), 50.0);
        assert_eq!(part(vec![of(0, 0, true), of(0, 0, true)]), 100.0);
    }

    #[test]
    fn folders_are_audiobooks() {
        let told = tempfile::tempdir().map_err(Fault::from).and_then(|dir| {
            let dir = dir.path();
            for file in [
                "Whale/2 b.mp3",
                "Whale/10 c.mp3",
                "Whale/1 a.mp3",
                "Alone.m4b",
                "x.txt",
            ] {
                marathon_rt::fs::write_private(&dir.join(file), b"x")?;
            }
            let mut shows = Shows::default();
            take_books(&mut shows, dir, &[]);
            let told: Vec<_> = shows
                .values()
                .map(|s| {
                    let titles: Vec<_> = s.episodes.iter().map(|e| e.title.as_str()).collect();
                    format!("{}: {}", s.name, titles.join(","))
                })
                .collect();
            assert_eq!(told, ["Alone: Alone", "Whale: 1 a,2 b,10 c"]);
            assert!(shows.values().all(|s| s.episodes.iter().all(|e| !e.heard)));
            // What was heard stays so; what is gone goes.
            for show in shows.values_mut() {
                show.episodes[0].heard = true;
            }
            std::fs::remove_file(dir.join("Alone.m4b"))?;
            std::fs::remove_file(dir.join("Whale/10 c.mp3"))?;
            take_books(&mut shows, dir, &[]);
            Ok(shows.into_values().map(|s| s.episodes).collect::<Vec<_>>())
        });
        let told = told.unwrap_or_default();
        assert_eq!(told.len(), 1);
        assert_eq!(
            told[0].iter().map(|e| e.heard).collect::<Vec<_>>(),
            [true, false]
        );
    }

    #[test]
    fn audiobooks_come_from_other_places_too() {
        let told = tempfile::tempdir().map_err(Fault::from).and_then(|dir| {
            let dir = dir.path();
            for file in [
                "One/1.mp3",
                "One/CD 2/2.mp3",
                "Many/A/1.mp3",
                "Many/B.m4b",
                "C.ogg",
            ] {
                marathon_rt::fs::write_private(&dir.join(file), b"x")?;
            }
            let mut places = ["One", "Many", "C.ogg"].map(|p| dir.join(p)).to_vec();
            let (own, links) = (dir.join("none"), dir.join("links"));
            let mut shows = Shows::default();
            assert_eq!(take_books(&mut shows, &own, &places).len(), 4);
            let names: Vec<_> = shows.values().map(|s| s.name.as_str()).collect();
            assert_eq!(names, ["C", "A", "B", "One"]);

            // Media sees Many; the others are linked in, once.
            let seen = [dir.join("Many")];
            for _ in 0..2 {
                link_in(&mut shows, &seen, &links);
            }
            assert_eq!(std::fs::read_dir(&links)?.count(), 3);
            for episode in shows.values().flat_map(|s| &s.episodes) {
                assert!(same(Path::new(&episode.file), Path::new(&episode.id)));
                assert_eq!(episode.file == episode.id, episode.id.contains("Many"));
            }

            // As a card that is taken out, and put in again.
            for show in shows.values_mut() {
                show.episodes[0].place = 7;
            }
            std::fs::rename(dir.join("One"), dir.join("away"))?;
            assert_eq!(take_books(&mut shows, &own, &places).len(), 3);
            std::fs::rename(dir.join("away"), dir.join("One"))?;
            assert_eq!(take_books(&mut shows, &own, &places).len(), 4);
            assert!(shows.values().all(|s| s.episodes[0].place == 7));

            places.clear();
            take_books(&mut shows, &own, &places);
            link_in(&mut shows, &seen, &links);
            assert_eq!(std::fs::read_dir(&links)?.count(), 0);
            Ok(shows.len())
        });
        assert!(told.is_ok_and(|n| n == 0));
    }

    #[test]
    fn an_audiobook_is_listed_once() {
        let told = tempfile::tempdir().map_err(Fault::from).and_then(|dir| {
            let dir = dir.path();
            for (file, sound) in [
                ("own/Whale/1.mp3", "a"),
                ("own/Whale/2.mp3", "b"),
                ("Copy of Whale/1.mp3", "a"),
                ("Copy of Whale/2.mp3", "b"),
                ("Whale/1.mp3", "a"),
                ("Whale/2.mp3", "c"),
            ] {
                marathon_rt::fs::write_private(&dir.join(file), sound.as_bytes())?;
            }
            let own = dir.join("own");
            let places = ["Copy of Whale", "Whale"].map(|p| dir.join(p));
            let mut shows = Shows::default();
            let present = take_books(&mut shows, &own, &places);
            assert_eq!(present.len(), 3);
            assert_eq!(once(&shows, &present).len(), 2);
            assert!(new_here(&shows, &books_at(&places[0], &own)).is_err());
            assert!(new_here(&shows, &books_at(&own, &places[0])).is_err());
            // Everything it is in does not list it again.
            assert!(books_at(dir, &own).iter().all(|(_, s)| s.name != "own"));

            // LibriVox's of that name, with as many chapters.
            let feed = "https://librivox.org/rss/1".to_owned();
            let mut book = shows.values().next().cloned().unwrap_or_default();
            "WHALE".clone_into(&mut book.name);
            assert!(new_here(&shows, &[(feed.clone(), book.clone())]).is_err());
            shows.insert(feed.clone(), book.clone());
            assert_eq!(once(&shows, &present).len(), 2);
            book.episodes.pop();
            shows.insert(feed, book);
            assert_eq!(once(&shows, &present).len(), 3);
            Ok(())
        });
        assert!(told.is_ok());
    }

    #[test]
    fn reads_librivox() {
        let books = volumes(
            r#"{"books":[{"title":"Moby Dick","url_rss":"https://librivox.org/rss/1",
            "coverart_thumbnail":"https://archive.org/download/moby/thumb.jpg",
            "authors":[{"first_name":"Herman","last_name":"Melville"}]}]}"#,
        );
        assert!(books.is_ok_and(|b| b[0].author == "Herman Melville"
            && b[0].art.ends_with("thumb.jpg")
            && b.len() == 1));
        assert_eq!(
            archived("https://www.archive.org/download/moby/1_64kb.mp3").as_deref(),
            Some("https://archive.org/services/img/moby")
        );
        assert_eq!(archived("https://pod.example/1.mp3"), None);
    }

    #[test]
    fn a_book_has_the_picture_beside_it() {
        let told = tempfile::tempdir().map_err(Fault::from).and_then(|dir| {
            let dir = dir.path();
            for (file, long) in [
                ("One/1.mp3", 1),
                ("One/back page.JPG", 9),
                ("One/Cover 1.jpg", 2),
                ("Two/CD 1/1.mp3", 1),
                ("Two/scan.png", 3),
                ("Three/1.mp3", 1),
                ("Four.m4b", 1),
                ("Four.jpg", 1),
                ("Five.m4b", 1),
            ] {
                marathon_rt::fs::write_private(&dir.join(file), &vec![b'x'; long])?;
            }
            let mut shows = Shows::default();
            take_books(&mut shows, dir, &[]);
            let pictures = |shows: &Shows| {
                shows
                    .values()
                    .map(|s| {
                        let name = Path::new(&s.art).file_name().unwrap_or_default();
                        format!("{}: {}", s.name, name.to_string_lossy())
                    })
                    .collect::<Vec<_>>()
            };
            assert_eq!(
                pictures(&shows),
                [
                    "Five: ",
                    "Four: Four.jpg",
                    "One: Cover 1.jpg",
                    "Three: ",
                    "Two: scan.png"
                ]
            );
            // Media cannot see this folder: the pictures are linked in too.
            link_in(&mut shows, &[], &dir.join("links"));
            assert!(shows
                .values()
                .all(|s| s.art.is_empty() || Path::new(&s.art).starts_with(dir.join("links"))));
            Ok(())
        });
        assert!(told.is_ok());
        assert_eq!(address("/a b/é.jpg"), "file:///a%20b/%C3%A9.jpg");
        assert_eq!(
            address("https://pod.example/a b"),
            "https://pod.example/a b"
        );
    }

    #[test]
    fn reads_the_directory() {
        let shows = found(
            r#"{"resultCount":2,"results":[
            {"collectionName":"Harbour Tales","artistName":"Ann","feedUrl":"https://pod.example/f","artworkUrl100":"a"},
            {"collectionName":"No feed"}]}"#,
        );
        assert!(shows.is_ok_and(|s| s.len() == 1 && s[0].name == "Harbour Tales"));
    }

    #[test]
    fn files_are_named_after_the_episode() {
        let episode = &feed().episodes[1];
        assert_eq!(
            file(Path::new("/none"), episode),
            Path::new("/none/One & only.mp3")
        );
    }
}
