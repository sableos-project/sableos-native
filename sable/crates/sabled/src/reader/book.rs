//! One book file: EPUB, comic archive (CBZ, CBR), PDF or plain text.

use std::borrow::Cow;
use std::collections::HashMap;
use std::fs::File;
use std::io::{BufReader, Read as _};
use std::path::Path;

use hayro::hayro_interpret::InterpreterSettings;
use hayro::hayro_syntax::Pdf;
use hayro::vello_cpu::color::palette::css::WHITE;
use hayro::{PixmapSettings, RenderCache, RenderSettings};
use roxmltree::{Document, Node, ParsingOptions};
use serde::{Deserialize, Serialize};
use zip::ZipArchive;

use super::markup::{self, Block, Kind};
use super::style::Sheet;
use super::text;
use crate::Fault;

/// The most of one file in a book that is read: a book is a download, and an
/// archive can claim to hold far more than it is long.
const TEXT_LIMIT: u64 = 32 << 20;
const IMAGE_LIMIT: u64 = 64 << 20;
const PDF_LIMIT: u64 = 256 << 20;
const RAR_MEMORY: u64 = 320 << 20;
/// Blocks of a note that are shown, and letters.
const NOTE_BLOCKS: usize = 6;
const NOTE: usize = 3000;
/// A PDF's page is drawn this wide, two and a half screens, so that it can be
/// made larger; its cover as wide as the shelf shows it.
const PAGE: f32 = 1800.0;
const COVER: f32 = 240.0;

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct Entry {
    pub title: String,
    pub chapter: usize,
    /// The id in the chapter it points at, "" for its start.
    pub id: String,
    pub depth: usize,
}

enum Body {
    /// Its chapters' files, and the style sheets read so far.
    Epub(
        ZipArchive<BufReader<File>>,
        Vec<String>,
        HashMap<String, String>,
    ),
    /// Its pages' files.
    Comic(ZipArchive<BufReader<File>>, Vec<String>),
    /// The same in a RAR, its pages by their place in it.
    Rar(Box<rars::Archive>, Vec<(String, usize)>),
    Text(Vec<(String, Vec<Block>)>),
    Pdf(Box<Pdf>),
}

/// What a book says of itself.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize)]
pub struct About {
    pub text: String,
    pub publisher: String,
    pub published: String,
    pub subjects: String,
    pub series: String,
}

pub struct Book {
    pub title: String,
    pub author: String,
    /// As it names it, "hi" or "en-GB", or "".
    pub language: String,
    pub about: About,
    pub contents: Vec<Entry>,
    /// How long each chapter is, to tell how far along a place is.
    pub sizes: Vec<u64>,
    cover: Option<String>,
    body: Body,
}

fn names(zip: &ZipArchive<BufReader<File>>) -> impl Iterator<Item = String> + '_ {
    zip.file_names().flatten().map(Cow::into_owned)
}

fn read(zip: &mut ZipArchive<BufReader<File>>, name: &str, limit: u64) -> Result<Vec<u8>, Fault> {
    let index = zip
        .index_for_name(name)
        // Some books name their files in another case than they hold them.
        .or_else(|| {
            let found = names(zip).find(|n| n.eq_ignore_ascii_case(name))?;
            zip.index_for_name(&found)
        })
        .ok_or_else(|| format!("{name} is missing"))?;
    let mut bytes = Vec::new();
    zip.by_index(index)?
        .take(limit + 1)
        .read_to_end(&mut bytes)?;
    if bytes.len() as u64 > limit {
        return Err(format!("{name} is too large").into());
    }
    Ok(bytes)
}

/// How much a RAR may ask for: a page's size, and the memory to unpack it.
fn unpacking() -> rars::ArchiveReadOptions<'static> {
    let mut options = rars::ArchiveReadOptions::default();
    options.max_member_output_bytes = Some(IMAGE_LIMIT);
    options.max_reader_workspace_bytes = Some(RAR_MEMORY);
    options
}

fn xml(text: &str) -> Result<Document<'_>, Fault> {
    let options = ParsingOptions {
        allow_dtd: true,
        nodes_limit: 500_000,
        ..ParsingOptions::default()
    };
    Ok(Document::parse_with_options(text, options)?)
}

fn named<'a, 'i>(node: Node<'a, 'i>, name: &'a str) -> impl Iterator<Item = Node<'a, 'i>> {
    node.descendants()
        .filter(move |n| n.tag_name().name() == name)
}

fn said(node: Node<'_, '_>) -> String {
    let all: String = node
        .descendants()
        .filter(roxmltree::Node::is_text)
        .filter_map(|n| n.text())
        .collect();
    all.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// `href` as `base` means it: a path in the archive, and the id after #.
pub fn resolve(base: &str, href: &str) -> (String, String) {
    let (path, id) = href.split_once('#').unwrap_or((href, ""));
    let path = percent(path);
    if path.is_empty() {
        return (base.to_owned(), percent(id));
    }
    let mut parts: Vec<&str> = if path.starts_with('/') {
        Vec::new()
    } else {
        base.split('/')
            .rev()
            .skip(1)
            .collect::<Vec<_>>()
            .into_iter()
            .rev()
            .collect()
    };
    for part in path.split('/') {
        match part {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            part => parts.push(part),
        }
    }
    (parts.join("/"), percent(id))
}

pub fn percent(text: &str) -> String {
    let mut out = Vec::with_capacity(text.len());
    let mut rest = text.as_bytes();
    while let [first, after @ ..] = rest {
        let value = match (first, after) {
            (b'%', [a, b, ..]) => std::str::from_utf8(&[*a, *b])
                .ok()
                .and_then(|hex| u8::from_str_radix(hex, 16).ok()),
            _ => None,
        };
        out.push(value.unwrap_or(*first));
        rest = &after[if value.is_some() { 2 } else { 0 }..];
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Page `n` as a PNG, `wide` pixels wide.
fn draw(pdf: &Pdf, n: usize, wide: f32) -> Result<Vec<u8>, Fault> {
    let page = pdf.pages().get(n).ok_or("no such page")?;
    let (width, height) = page.render_dimensions();
    // A banner as long as a street would not fit in memory.
    let scale = (wide / width).min(3.0 * wide / height);
    if !scale.is_finite() || scale <= 0.0 {
        return Err("this page has no size".into());
    }
    let picture = hayro::render(
        page,
        &RenderCache::new(),
        &InterpreterSettings::default(),
        &RenderSettings::default(),
        &PixmapSettings {
            x_scale: scale,
            y_scale: scale,
            bg_color: WHITE,
        },
    );
    Ok(picture.into_png()?)
}

fn is_image(name: &str) -> bool {
    let name = name.to_ascii_lowercase();
    let hidden =
        name.starts_with("__macosx") || name.rsplit('/').next().is_some_and(|n| n.starts_with('.'));
    !hidden
        && [".jpg", ".jpeg", ".png", ".gif", ".webp", ".bmp"]
            .iter()
            .any(|e| name.ends_with(e))
}

/// What a digit is, in the scripts of India too.
fn digit(c: char) -> Option<char> {
    const ZEROS: [u32; 11] = [
        0x660, 0x6f0, 0x966, 0x9e6, 0xa66, 0xae6, 0xb66, 0xbe6, 0xc66, 0xce6, 0xd66,
    ];
    if c.is_ascii_digit() {
        return Some(c);
    }
    let zero = ZEROS
        .iter()
        .find(|z| (**z..**z + 10).contains(&u32::from(c)))?;
    char::from_digit(u32::from(c) - zero, 10)
}

/// "page 10" after "page 9".
pub fn natural(name: &str) -> Vec<(String, u64)> {
    let mut parts = Vec::new();
    let (mut word, mut number) = (String::new(), String::new());
    for c in name.to_lowercase().chars() {
        if let Some(digit) = digit(c) {
            number.push(digit);
        } else {
            if !number.is_empty() {
                parts.push((
                    std::mem::take(&mut word),
                    number.parse().unwrap_or(u64::MAX),
                ));
                number.clear();
            }
            word.push(c);
        }
    }
    parts.push((word, number.parse().unwrap_or(0)));
    parts
}

impl Book {
    pub fn open(path: &Path) -> Result<Self, Fault> {
        let name = path
            .file_stem()
            .unwrap_or_default()
            .to_string_lossy()
            .into_owned();
        let extension = path
            .extension()
            .unwrap_or_default()
            .to_string_lossy()
            .to_lowercase();
        let mut book = match extension.as_str() {
            "epub" => Self::epub(path)?,
            "cbz" | "cbr" => Self::comic(path)?,
            "pdf" => Self::pdf(path)?,
            _ => Self::text(path)?,
        };
        if book.title.is_empty() {
            book.title = name.replace('_', " ");
        }
        Ok(book)
    }

    fn text(path: &Path) -> Result<Self, Fault> {
        if path.metadata()?.len() > TEXT_LIMIT {
            return Err("this text is too large".into());
        }
        let chapters = text::chapters(&text::decode(&std::fs::read(path)?));
        let contents = chapters
            .iter()
            .enumerate()
            .filter(|(_, (name, _))| !name.is_empty())
            .map(|(chapter, (name, _))| Entry {
                title: name.clone(),
                chapter,
                ..Entry::default()
            })
            .collect();
        Ok(Self {
            title: String::new(),
            author: String::new(),
            language: String::new(),
            about: About::default(),
            contents,
            sizes: chapters
                .iter()
                .map(|(_, blocks)| blocks.iter().map(|b| b.text.len() as u64).sum())
                .collect(),
            cover: None,
            body: Body::Text(chapters),
        })
    }

    fn pdf(path: &Path) -> Result<Self, Fault> {
        if path.metadata()?.len() > PDF_LIMIT {
            return Err("this PDF is too large".into());
        }
        let pdf = Pdf::new(std::fs::read(path)?).map_err(|e| match e {
            hayro::hayro_syntax::LoadPdfError::Decryption(_) => "this PDF has a password",
            hayro::hayro_syntax::LoadPdfError::Invalid => "this PDF is damaged",
        })?;
        if pdf.pages().is_empty() {
            return Err("this PDF has no pages".into());
        }
        let of = |field: &Option<Box<[u8]>>| {
            let text = field.as_deref().map_or_default(text::decode);
            let text = text.trim_matches(|c: char| c.is_control() || c.is_whitespace());
            // What a program put there for want of a name.
            let real =
                !text.is_empty() && !text.starts_with("Microsoft Word") && text != "untitled";
            if real {
                text.to_owned()
            } else {
                String::new()
            }
        };
        Ok(Self {
            title: of(&pdf.metadata().title),
            author: of(&pdf.metadata().author),
            language: String::new(),
            about: About::default(),
            contents: Vec::new(),
            sizes: vec![1; pdf.pages().len()],
            cover: Some("cover.png".into()),
            body: Body::Pdf(Box::new(pdf)),
        })
    }

    fn comic(path: &Path) -> Result<Self, Fault> {
        // What it is, not what it is called: many a .cbr is a ZIP.
        let mut start = Vec::new();
        File::open(path)?.take(4).read_to_end(&mut start)?;
        if start == b"Rar!" {
            return Self::rar(path);
        }
        let zip = ZipArchive::new(BufReader::new(File::open(path)?))?;
        let mut pages: Vec<String> = names(&zip).filter(|n| is_image(n)).collect();
        pages.sort_by_cached_key(|n| natural(n));
        if pages.is_empty() {
            return Err("this archive has no pictures".into());
        }
        Ok(Self {
            title: String::new(),
            author: String::new(),
            language: String::new(),
            about: About::default(),
            contents: Vec::new(),
            sizes: vec![1; pages.len()],
            cover: pages.first().cloned(),
            body: Body::Comic(zip, pages),
        })
    }

    fn rar(path: &Path) -> Result<Self, Fault> {
        let rar = rars::ArchiveReader::read_reader(File::open(path)?)?;
        let mut pages: Vec<(String, usize)> = rar
            .member_refs()
            .enumerate()
            .filter(|(_, member)| member.has_payload())
            .map(|(place, member)| {
                let name = String::from_utf8_lossy(member.name_bytes()).into_owned();
                (name.replace('\\', "/"), place)
            })
            .filter(|(name, _)| is_image(name))
            .collect();
        pages.sort_by_cached_key(|(name, _)| natural(name));
        if pages.is_empty() {
            return Err("this archive has no pictures".into());
        }
        Ok(Self {
            title: String::new(),
            author: String::new(),
            language: String::new(),
            about: About::default(),
            contents: Vec::new(),
            sizes: vec![1; pages.len()],
            cover: pages.first().map(|(name, _)| name.clone()),
            body: Body::Rar(Box::new(rar), pages),
        })
    }

    #[allow(
        clippy::too_many_lines,
        reason = "a book is read in one go, in the order its files point"
    )]
    fn epub(path: &Path) -> Result<Self, Fault> {
        let mut zip = ZipArchive::new(BufReader::new(File::open(path)?))?;
        let container = text::decode(&read(&mut zip, "META-INF/container.xml", TEXT_LIMIT)?);
        let package = named(xml(&container)?.root(), "rootfile")
            .find_map(|n| n.attribute("full-path").map(str::to_owned))
            .ok_or("the book names no package")?;
        let opf = text::decode(&read(&mut zip, &package, TEXT_LIMIT)?);
        let opf = xml(&opf)?;
        let root = opf.root();

        let first = |name| {
            named(root, name)
                .map(said)
                .find(|t| !t.is_empty())
                .unwrap_or_default()
        };
        let author = named(root, "creator")
            .map(said)
            .collect::<Vec<_>>()
            .join(", ");
        // id, file, type, properties
        let items: Vec<[String; 4]> = named(root, "item")
            .filter_map(|n| {
                let a = |k| n.attribute(k).unwrap_or_default().to_owned();
                Some([
                    n.attribute("id")?.to_owned(),
                    resolve(&package, n.attribute("href")?).0,
                    a("media-type"),
                    a("properties"),
                ])
            })
            .collect();
        let by_id = |id: &str| items.iter().find(|i| i[0] == id);
        let chapters: Vec<String> = named(root, "itemref")
            .filter_map(|n| by_id(n.attribute("idref")?))
            .map(|i| i[1].clone())
            .filter(|file| zip.index_for_name(file).is_some())
            .collect();
        if chapters.is_empty() {
            return Err("the book has no chapters".into());
        }
        if let Ok(locks) = read(&mut zip, "META-INF/encryption.xml", TEXT_LIMIT) {
            let locks = text::decode(&locks);
            let locked = xml(&locks).is_ok_and(|d| {
                named(d.root(), "CipherReference")
                    .filter_map(|n| n.attribute("URI"))
                    // Hidden fonts are common, and not a lock on the text.
                    .any(|uri| chapters.contains(&resolve("", uri).0))
            });
            if locked {
                return Err("this book is locked to the shop's own reader".into());
            }
        }
        let cover = items
            .iter()
            .find(|i| i[3].split(' ').any(|p| p == "cover-image"))
            .or_else(|| {
                let id = named(root, "meta")
                    .find(|n| n.attribute("name") == Some("cover"))?
                    .attribute("content")?;
                by_id(id)
            })
            .or_else(|| {
                items
                    .iter()
                    .find(|i| i[2].starts_with("image/") && i[0].to_lowercase().contains("cover"))
            })
            .filter(|i| i[2].starts_with("image/"))
            .map(|i| i[1].clone());

        let nav = items
            .iter()
            .find(|i| i[3].split(' ').any(|p| p == "nav"))
            .map(|i| i[1].clone());
        let ncx = named(root, "spine")
            .find_map(|n| by_id(n.attribute("toc")?))
            .or_else(|| items.iter().find(|i| i[2] == "application/x-dtbncx+xml"))
            .map(|i| i[1].clone());
        let title = first("title");
        let mut contents = Vec::new();
        for (file, of) in [(nav, from_nav as fn(&Document<'_>) -> _), (ncx, from_ncx)] {
            let Some(file) = file.filter(|_| contents.is_empty()) else {
                continue;
            };
            // A book without contents still reads.
            let Ok(source) = read(&mut zip, &file, TEXT_LIMIT) else {
                continue;
            };
            let source = text::decode(&source);
            let Ok(document) = xml(&source) else { continue };
            contents = of(&document)
                .into_iter()
                .filter_map(|(title, href, depth)| {
                    let (path, id) = resolve(&file, &href);
                    Some(Entry {
                        chapter: chapters.iter().position(|c| *c == path)?,
                        title,
                        id,
                        depth,
                    })
                })
                .collect();
        }
        let named_meta = |name: &str| {
            named(root, "meta")
                .find(|n| n.attribute("name") == Some(name))
                .and_then(|n| n.attribute("content"))
                .unwrap_or_default()
                .to_owned()
        };
        let about = About {
            text: markup::blocks(&first("description"))
                .iter()
                .map(|b| markup::plain(&b.text))
                .collect::<Vec<_>>()
                .join("\n"),
            publisher: first("publisher"),
            published: first("date").chars().take(10).collect(),
            subjects: named(root, "subject")
                .map(said)
                .filter(|t| !t.is_empty())
                .take(8)
                .collect::<Vec<_>>()
                .join(", "),
            series: match (
                named_meta("calibre:series"),
                named_meta("calibre:series_index"),
            ) {
                (series, n) if series.is_empty() || n.is_empty() => series,
                (series, n) => format!("{series} {}", n.trim_end_matches(".0")),
            },
        };
        let language = first("language");
        let sizes = chapters
            .iter()
            .map(|file| zip.by_name(file).map_or(0, |f| f.size()))
            .collect();
        Ok(Self {
            title,
            author,
            language,
            about,
            contents,
            sizes,
            cover,
            body: Body::Epub(zip, chapters, HashMap::new()),
        })
    }

    /// Its chapters are pages, each a picture.
    pub fn paged(&self) -> bool {
        matches!(self.body, Body::Comic(..) | Body::Rar(..) | Body::Pdf(_))
    }

    /// The blocks of chapter `n`; a comic's is its page. Pictures have their
    /// place in the archive as their address.
    pub fn chapter(&mut self, n: usize) -> Result<Vec<Block>, Fault> {
        match &mut self.body {
            Body::Text(chapters) => Ok(chapters.get(n).ok_or("no such chapter")?.1.clone()),
            Body::Comic(_, pages) => Ok(vec![Block {
                kind: Kind::Image,
                image: pages.get(n).ok_or("no such page")?.clone(),
                ..Block::default()
            }]),
            Body::Rar(_, pages) => Ok(vec![Block {
                kind: Kind::Image,
                image: pages.get(n).ok_or("no such page")?.0.clone(),
                ..Block::default()
            }]),
            Body::Pdf(pdf) if n < pdf.pages().len() => Ok(vec![Block {
                kind: Kind::Image,
                image: format!("{n}.png"),
                ..Block::default()
            }]),
            Body::Pdf(_) => Err("no such page".into()),
            Body::Epub(zip, chapters, styles) => {
                let file = chapters.get(n).ok_or("no such chapter")?;
                let html = text::decode(&read(zip, file, TEXT_LIMIT)?);
                let (named, own) = markup::sheets(&html);
                let mut sheet = Sheet::default();
                for href in named {
                    let name = resolve(file, &href).0;
                    let css = styles.entry(name.clone()).or_insert_with(|| {
                        read(zip, &name, TEXT_LIMIT)
                            .map_or_else(|_| String::new(), |css| text::decode(&css))
                    });
                    sheet.read(css);
                }
                sheet.read(&own);
                let link = |href: &str| {
                    let href = href.trim();
                    if href.starts_with("http://") || href.starts_with("https://") {
                        return Some(href.to_owned());
                    }
                    let (path, id) = resolve(file, href);
                    let chapter = chapters.iter().position(|c| *c == path)?;
                    Some(format!("book:{chapter}:{}", crate::web::query(&id)))
                };
                let mut blocks = markup::chapter(&html, &sheet, &link);
                for block in blocks.iter_mut().filter(|b| b.kind == Kind::Image) {
                    block.image = resolve(file, &block.image).0;
                }
                Ok(blocks)
            }
        }
    }

    /// What stands at `id` of chapter `n`: a note, up to where the next begins.
    pub fn note(&mut self, n: usize, id: &str) -> Result<Vec<Block>, Fault> {
        let blocks = self.chapter(n)?;
        let at = blocks
            .iter()
            .position(|b| b.ids.iter().any(|i| i == id))
            .ok_or("this note is not there")?;
        let mut long = 0;
        Ok(blocks
            .into_iter()
            .skip(at)
            .enumerate()
            .take_while(|(i, block)| {
                let begun = long;
                long += block.text.len();
                let more = block.ids.is_empty() && begun < NOTE && *i < NOTE_BLOCKS;
                *i == 0 || (more && !matches!(block.kind, Kind::Title | Kind::Heading))
            })
            .map(|(_, block)| block)
            .collect())
    }

    pub fn cover(&mut self) -> Option<(String, Vec<u8>)> {
        let name = self.cover.clone()?;
        Some((name.clone(), self.image(&name).ok()?))
    }

    pub fn image(&mut self, name: &str) -> Result<Vec<u8>, Fault> {
        match &mut self.body {
            Body::Text(_) => Err("a text has no pictures".into()),
            Body::Pdf(pdf) => {
                let (n, wide) = match name.trim_end_matches(".png") {
                    "cover" => (0, COVER),
                    n => (n.parse()?, PAGE),
                };
                draw(pdf, n, wide)
            }
            Body::Rar(rar, pages) => {
                let (_, place) = pages
                    .iter()
                    .find(|(page, _)| page == name)
                    .ok_or_else(|| format!("{name} is missing"))?;
                let mut bytes = Vec::new();
                rar.open_member(*place, unpacking())?
                    .read_to_end(&mut bytes)?;
                Ok(bytes)
            }
            Body::Comic(zip, _) | Body::Epub(zip, ..) => read(zip, name, IMAGE_LIMIT),
        }
    }
}

type Named = Vec<(String, String, usize)>;

/// EPUB 3's contents: nested lists of links.
fn from_nav(document: &Document<'_>) -> Named {
    let is_toc = |n: &Node<'_, '_>| {
        n.attributes()
            .any(|a| a.name() == "type" && a.value() == "toc")
    };
    let Some(nav) = named(document.root(), "nav")
        .find(is_toc)
        .or_else(|| named(document.root(), "nav").next())
    else {
        return Vec::new();
    };
    named(nav, "a")
        .filter_map(|a| {
            let depth = a
                .ancestors()
                .filter(|n| n.tag_name().name() == "ol")
                .count();
            Some((
                said(a),
                a.attribute("href")?.to_owned(),
                depth.saturating_sub(1),
            ))
        })
        .collect()
}

/// EPUB 2's: nested points.
fn from_ncx(document: &Document<'_>) -> Named {
    named(document.root(), "navPoint")
        .filter_map(|point| {
            let child = |name| point.children().find(|n| n.tag_name().name() == name);
            let depth = point
                .ancestors()
                .filter(|n| n.tag_name().name() == "navPoint")
                .count();
            Some((
                said(child("navLabel")?),
                child("content")?.attribute("src")?.to_owned(),
                depth.saturating_sub(1),
            ))
        })
        .collect()
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
pub mod tests {
    use super::*;
    use std::io::Write as _;
    use zip::write::SimpleFileOptions;

    pub fn archive(path: &Path, files: &[(&str, &str)]) {
        let mut zip = zip::ZipWriter::new(File::create(path).unwrap());
        for (name, body) in files {
            zip.start_file(*name, SimpleFileOptions::default()).unwrap();
            zip.write_all(body.as_bytes()).unwrap();
        }
        zip.finish().unwrap();
    }

    const CONTAINER: &str = r#"<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>"#;
    const OPF: &str = r#"<package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata><dc:title>A
        Tale</dc:title><dc:creator>Ann Author</dc:creator><dc:language>hi</dc:language><meta name="cover" content="pic"/></metadata>
        <manifest><item id="pic" href="img/c.jpg" media-type="image/jpeg"/><item id="a" href="text/one.xhtml" media-type="application/xhtml+xml"/>
        <item id="b" href="text/two%20b.xhtml" media-type="application/xhtml+xml"/><item id="n" href="toc.ncx" media-type="application/x-dtbncx+xml"/></manifest>
        <spine toc="n"><itemref idref="a"/><itemref idref="b"/><itemref idref="gone"/></spine></package>"#;
    const NCX: &str = r#"<!DOCTYPE ncx PUBLIC "-//NISO//DTD ncx 2005-1//EN" "http://www.daisy.org/z3986/2005/ncx-2005-1.dtd"><ncx><navMap><navPoint><navLabel><text>One</text></navLabel><content src="text/one.xhtml"/>
        <navPoint><navLabel><text>Inside</text></navLabel><content src="text/two%20b.xhtml#mid"/></navPoint></navPoint></navMap></ncx>"#;

    pub fn epub(path: &Path, more: &[(&str, &str)]) {
        let mut files = vec![
            ("META-INF/container.xml", CONTAINER),
            ("OPS/book.opf", OPF),
            ("OPS/toc.ncx", NCX),
            ("OPS/img/c.jpg", "jpeg"),
            (
                "OPS/text/one.xhtml",
                "<body><h1>One</h1><p>The first <b>whale</b>.</p><img src='../img/c.jpg'/></body>",
            ),
            (
                "OPS/text/two b.xhtml",
                "<body><p>Two <a href='one.xhtml#x'>*</a></p><p id='mid'>A second whale.</p></body>",
            ),
        ];
        files.extend(more);
        archive(path, &files);
    }

    #[test]
    fn an_epub_has_its_names_chapters_contents_and_cover() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("x.epub");
        epub(&path, &[]);
        let mut book = Book::open(&path).unwrap();
        assert_eq!(
            (book.title.as_str(), book.author.as_str()),
            ("A Tale", "Ann Author")
        );
        assert_eq!(book.sizes.len(), 2);
        assert_eq!(
            book.contents[1],
            Entry {
                title: "Inside".into(),
                chapter: 1,
                id: "mid".into(),
                depth: 1
            }
        );
        assert_eq!(book.cover().unwrap().1, b"jpeg");
        let one = book.chapter(0).unwrap();
        assert_eq!(one[2].image, "OPS/img/c.jpg");
        assert_eq!(book.chapter(1).unwrap()[1].ids, ["mid"]);
        assert!(book.chapter(2).is_err());
        assert!(book.chapter(1).unwrap()[0].text.contains("book:0:"));
        assert_eq!(book.note(1, "mid").unwrap()[0].text, "A second whale.");
        assert!(book.note(1, "none").is_err());
        assert_eq!(book.language, "hi");
    }

    #[test]
    fn a_locked_book_says_so_and_hidden_fonts_do_not_lock() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("x.epub");
        let lock = |uri: &str| {
            format!("<encryption><EncryptedData><CipherData><CipherReference URI=\"{uri}\"/></CipherData></EncryptedData></encryption>")
        };
        epub(&path, &[("META-INF/encryption.xml", &lock("OPS/font.otf"))]);
        assert!(Book::open(&path).is_ok());
        epub(
            &path,
            &[("META-INF/encryption.xml", &lock("OPS/text/one.xhtml"))],
        );
        assert!(Book::open(&path)
            .err()
            .unwrap()
            .to_string()
            .contains("locked"));
    }

    #[test]
    fn comic_pages_are_in_reading_order() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("My_comic.cbz");
        archive(
            &path,
            &[
                ("p10.jpg", "x"),
                ("p9.jpg", "x"),
                ("p1.PNG", "x"),
                ("__MACOSX/p1.png", ""),
                ("info.xml", ""),
            ],
        );
        let mut book = Book::open(&path).unwrap();
        assert_eq!(book.title, "My comic");
        let pages: Vec<_> = (0..3)
            .map(|n| book.chapter(n).unwrap()[0].image.clone())
            .collect();
        assert_eq!(pages, ["p1.PNG", "p9.jpg", "p10.jpg"]);
    }

    #[test]
    fn a_rar_comic_reads_whichever_page_is_asked_for() {
        let dir = tempfile::tempdir().unwrap();
        for (format, solid) in [
            (rars::ArchiveVersion::Rar20, true),
            (rars::ArchiveVersion::Rar29, true),
            (rars::ArchiveVersion::Rar29, false),
            (rars::ArchiveVersion::Rar50, true),
        ] {
            let path = dir.path().join("My_comic.cbr");
            let page = |n: &str| format!("page {n} ").repeat(500).into_bytes();
            let mut rar = rars::Builder::new(format).solid(solid);
            for name in ["c/p10.jpg", "c/p9.jpg", "c/p1.PNG", "c/info.xml"] {
                rar.add_bytes(name.into(), page(name), None, None).unwrap();
            }
            std::fs::write(&path, rar.to_bytes().unwrap()).unwrap();
            let mut book = Book::open(&path).unwrap();
            assert_eq!(book.title, "My comic");
            assert!(book.paged());
            assert_eq!(book.sizes.len(), 3);
            assert_eq!(book.cover().unwrap().1, page("c/p1.PNG"));
            for (n, name) in [(2, "c/p10.jpg"), (0, "c/p1.PNG"), (1, "c/p9.jpg")] {
                assert_eq!(book.chapter(n).unwrap()[0].image, name);
                assert_eq!(book.image(name).unwrap(), page(name));
            }
        }
    }

    #[test]
    fn a_zip_named_cbr_and_a_broken_rar() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("a.cbr");
        archive(&path, &[("p1.jpg", "x")]);
        assert_eq!(Book::open(&path).unwrap().image("p1.jpg").unwrap(), b"x");
        std::fs::write(&path, b"Rar!\x1a\x07\x01\0nothing").unwrap();
        assert!(Book::open(&path).is_err());
    }

    #[test]
    fn addresses_stay_in_the_archive() {
        assert_eq!(
            resolve("a/b/c.x", "../i/1%20x.png#top"),
            ("a/i/1 x.png".into(), "top".into())
        );
        assert_eq!(resolve("c.x", "../../../etc/passwd").0, "etc/passwd");
        assert_eq!(resolve("a/c.x", "#here"), ("a/c.x".into(), "here".into()));
        assert_eq!(percent("100%"), "100%");
    }
}
