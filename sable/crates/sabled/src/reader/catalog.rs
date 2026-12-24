//! Online catalogs of books, as OPDS feeds: Project Gutenberg's, or any that
//! the owner adds, such as their own Calibre library.

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, PoisonError};

use roxmltree::Node;
use serde::Serialize;

use super::{markup, shops, wikibook};
use crate::{service, web, Fault};

/// The largest book taken, in bytes.
const LARGEST: u64 = 1 << 30;

#[derive(Debug, Default, PartialEq, Serialize)]
pub struct Page {
    pub title: String,
    /// What a search is put in; "" when it has none.
    pub search: String,
    /// The page after this one, or "".
    pub next: String,
    pub entries: Vec<Entry>,
}

#[derive(Debug, Default, PartialEq, Serialize)]
pub struct Entry {
    pub title: String,
    pub author: String,
    pub about: String,
    pub cover: String,
    /// Another page of the catalog, or "".
    pub page: String,
    /// The best first.
    pub files: Vec<Offer>,
}

#[derive(Debug, PartialEq, Serialize)]
pub struct Offer {
    pub url: String,
    /// The file's ending.
    pub kind: &'static str,
}

/// The kinds the Reader reads, the best first.
fn kind(mime: &str) -> Option<&'static str> {
    Some(match mime.split(';').next()?.trim() {
        "application/epub+zip" => "epub",
        "application/pdf" => "pdf",
        "application/vnd.comicbook+zip" | "application/x-cbz" => "cbz",
        "application/vnd.comicbook-rar" | "application/x-cbr" => "cbr",
        "text/plain" => "txt",
        _ => return None,
    })
}

fn is_page(mime: &str) -> bool {
    mime.starts_with("application/atom+xml")
}

fn entry(node: Node<'_, '_>, base: &str) -> Entry {
    let mut entry = Entry {
        title: web::said(node, "title"),
        author: web::children(node, "author")
            .map(|a| web::said(a, "name"))
            .filter(|n| !n.is_empty())
            .collect::<Vec<_>>()
            .join(", "),
        ..Entry::default()
    };
    let about = ["summary", "content"]
        .into_iter()
        .map(|n| web::said(node, n))
        .find(|t| !t.is_empty())
        .unwrap_or_default();
    entry.about = markup::blocks(&about)
        .iter()
        .map(|b| markup::plain(&b.text))
        .collect::<Vec<_>>()
        .join("\n");
    // Gutenberg's is a list of facts, with this among them.
    if let Some((_, summary)) = entry.about.split_once("Summary: ") {
        let end = [" (This is an automatically", " Reading Level:"]
            .iter()
            .filter_map(|after| summary.find(after))
            .min();
        entry.about = summary[..end.unwrap_or(summary.len())].into();
    }
    let mut small = String::new();
    for link in web::children(node, "link") {
        let (rel, mime) = (
            link.attribute("rel").unwrap_or_default(),
            link.attribute("type").unwrap_or_default(),
        );
        let href = link.attribute("href").unwrap_or_default();
        // Pictures written into the page itself are but small icons.
        if href.starts_with("data:") {
            continue;
        }
        let url = web::join(base, href);
        if let Some(way) = rel.strip_prefix("http://opds-spec.org/acquisition") {
            // Not those to buy or to borrow.
            if let Some(kind) = kind(mime).filter(|_| ["", "/open-access"].contains(&way)) {
                entry.files.push(Offer { url, kind });
            }
        } else if rel.contains("thumbnail") {
            small = url;
        } else if rel.contains("opds-spec.org/image") || rel.contains("opds-spec.org/cover") {
            entry.cover = url;
        } else if entry.page.is_empty() && is_page(mime) && !["self", "related"].contains(&rel) {
            entry.page = url;
        }
    }
    if !small.is_empty() {
        entry.cover = small;
    }
    let order = ["epub", "pdf", "cbz", "cbr", "txt"];
    entry
        .files
        .sort_by_key(|f| order.iter().position(|k| *k == f.kind));
    entry.files.dedup_by_key(|f| f.kind);
    entry
}

fn read(feed: &str, base: &str) -> Result<Page, Fault> {
    let document = web::xml(feed)?;
    let root = document.root_element();
    if root.tag_name().name() != "feed" {
        return Err("this is not a catalog".into());
    }
    let link = |rel: &str, mime: fn(&str) -> bool| {
        web::children(root, "link")
            .filter(|l| l.attribute("rel") == Some(rel))
            .find(|l| mime(l.attribute("type").unwrap_or_default()))
            .and_then(|l| l.attribute("href"))
            .map_or_else(String::new, |href| web::join(base, href))
    };
    let direct = link("search", is_page);
    let mut entries: Vec<Entry> = Vec::new();
    for now in web::children(root, "entry").map(|e| entry(e, base)) {
        if now.page.is_empty() && now.files.is_empty() {
            continue;
        }
        // Gutenberg tells of a book twice, without its pictures and with.
        match entries.last_mut() {
            Some(last)
                if !now.files.is_empty()
                    && !last.files.is_empty()
                    && last.title == now.title
                    && last.author == now.author =>
            {
                *last = now;
            }
            _ => entries.push(now),
        }
    }
    Ok(Page {
        title: web::said(root, "title"),
        search: if direct.contains("{searchTerms}") {
            direct
        } else {
            link("search", |m| m.contains("opensearch"))
        },
        next: link("next", |_| true),
        entries,
    })
}

pub fn page(url: &str) -> Result<Page, Fault> {
    if let Some(page) = shops::page(url) {
        return page;
    }
    read(&web::text(url)?, url)
}

/// The address to search at, out of an `OpenSearch` description.
fn template(description: &str, base: &str) -> Result<String, Fault> {
    let document = web::xml(description)?;
    let found = web::children(document.root_element(), "Url")
        .filter(|u| is_page(u.attribute("type").unwrap_or_default()))
        .find_map(|u| u.attribute("template"))
        .ok_or("this catalog cannot be searched")?;
    Ok(web::join(base, found))
}

pub fn search(at: &str, words: &str) -> Result<Page, Fault> {
    let at = if at.contains("{searchTerms}") {
        at.to_owned()
    } else {
        template(&web::text(at)?, at)?
    };
    let mut url = at.replace("{searchTerms}", &web::query(words.trim()));
    // What else may be asked for, and need not be.
    while let Some((open, close)) = url.find('{').zip(url.find('}')).filter(|(o, c)| o < c) {
        url.replace_range(open..=close, "");
    }
    page(&url)
}

/// The books coming in, by the file they go to: how much has come, in
/// percent, or why it did not.
static COMING: Mutex<BTreeMap<PathBuf, Result<i32, String>>> = Mutex::new(BTreeMap::new());

/// Begins to take the book at `url` into `folder`. Its file.
pub fn get(folder: &Path, url: String, title: &str, kind: &str) -> Result<String, Fault> {
    let kind = ["epub", "pdf", "cbz", "cbr", "txt"]
        .into_iter()
        .find(|k| *k == kind)
        .ok_or("the Reader does not read this kind of file")?;
    let to = folder.join(format!("{}.{kind}", web::file_name(title)));
    let told = to.to_string_lossy().into_owned();
    if to.exists() {
        return Ok(told);
    }
    let before = coming(&to, Some(Ok(0)));
    if before.is_some_and(|b| b.is_ok()) {
        return Ok(told);
    }
    std::thread::spawn(move || {
        let take = |url: &str| {
            // Wikisource makes the book when asked, and does not know yet.
            let whole = if url.contains("ws-export.") {
                0
            } else {
                web::size(url)
            };
            web::download(url, &to, LARGEST, |done| {
                service::used();
                coming(&to, Some(Ok(web::percent(done, whole))));
                false
            })
        };
        // Where only the export can be reached, or it has all, it makes it.
        let made = url.contains("ws-export.")
            && wikibook::make(&url, &to, |done, whole| {
                service::used();
                coming(&to, Some(Ok(web::percent(done, whole))));
            })
            .unwrap_or(false);
        let got = if made { Ok(()) } else { take(&url) }.and_then(|()| {
            // Some sites answer with a page that sends the browser on.
            if !shops::is_page(&to) || to.extension().is_some_and(|e| e == "txt") {
                return Ok(());
            }
            let page = std::fs::read(&to).unwrap_or_default();
            std::fs::remove_file(&to)?;
            let sent = shops::sent_on(&String::from_utf8_lossy(&page), &url);
            take(&sent.ok_or("the site did not send the book")?)?;
            if shops::is_page(&to) {
                std::fs::remove_file(&to)?;
                return Err("the site did not send the book".into());
            }
            Ok(())
        });
        coming(&to, got.err().map(|e| Err(e.to_string())));
    });
    Ok(told)
}

/// Sets how far `file` is, or forgets it. What it was before.
fn coming(file: &Path, now: Option<Result<i32, String>>) -> Option<Result<i32, String>> {
    let mut coming = COMING.lock().unwrap_or_else(PoisonError::into_inner);
    match now {
        Some(now) => coming.insert(file.to_owned(), now),
        None => coming.remove(file),
    }
}

/// How much of `file` has come in, in percent.
pub fn got(file: &Path) -> Result<i32, Fault> {
    let coming = COMING.lock().unwrap_or_else(PoisonError::into_inner);
    match coming.get(file) {
        Some(Ok(done)) => Ok(*done),
        Some(Err(why)) => Err(why.clone().into()),
        None if file.exists() => Ok(100),
        None => Err("it did not come".into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const FEED: &str = r#"<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom"><title>Pier Library</title>
<link rel="search" type="application/opensearchdescription+xml" href="/search.xml"/>
<link rel="next" type="application/atom+xml;profile=opds-catalog" href="?page=2"/>
<entry><title>Newest</title><content type="text">The latest books.</content>
<link type="application/atom+xml;profile=opds-catalog" href="new.opds"/></entry>
<entry><title>The Keeper</title><author><name>Ann Example</name></author>
<summary type="html">&lt;p&gt;A &lt;i&gt;light&lt;/i&gt; story.&lt;/p&gt;</summary>
<link rel="http://opds-spec.org/image" href="/c/1.jpg" type="image/jpeg"/>
<link rel="http://opds-spec.org/image/thumbnail" href="/c/1s.jpg" type="image/jpeg"/>
<link rel="http://opds-spec.org/acquisition" href="/b/1.txt" type="text/plain; charset=utf-8"/>
<link rel="http://opds-spec.org/acquisition/open-access" href="/b/1.epub" type="application/epub+zip"/>
<link rel="http://opds-spec.org/acquisition" href="/b/1.mobi" type="application/x-mobipocket-ebook"/></entry>
<entry><title>Twice</title><summary>Title: Twice Summary: A long tale. (This is an automatically generated summary.) Reading Level: 7</summary>
<link rel="http://opds-spec.org/acquisition" href="/b/3.epub.noimages" type="application/epub+zip"/></entry>
<entry><title>Twice</title><summary>Title: Twice Summary: A long tale. (This is an automatically generated summary.) Reading Level: 7</summary>
<link rel="http://opds-spec.org/image/thumbnail" href="data:image/png;base64,AAAA" type="image/png"/>
<link rel="http://opds-spec.org/acquisition" href="/b/3.epub3" type="application/epub+zip"/>
<link rel="http://opds-spec.org/acquisition" href="/b/3.epub" type="application/epub+zip"/></entry>
<entry><title>For sale</title>
<link rel="http://opds-spec.org/acquisition/buy" href="/b/2.epub" type="application/epub+zip"/></entry>
</feed>"#;

    #[test]
    fn reads_a_catalog() {
        let page = read(FEED, "https://pier.example/opds/index").unwrap_or_default();
        assert_eq!(page.title, "Pier Library");
        assert_eq!(page.search, "https://pier.example/search.xml");
        assert_eq!(page.next, "https://pier.example/opds/index?page=2");
        assert_eq!(page.entries.len(), 3);
        assert_eq!(page.entries[0].page, "https://pier.example/opds/new.opds");
        let book = &page.entries[1];
        assert_eq!(book.author, "Ann Example");
        assert_eq!(book.about, "A light story.");
        assert_eq!(book.cover, "https://pier.example/c/1s.jpg");
        let kinds: Vec<_> = book.files.iter().map(|f| f.kind).collect();
        assert_eq!(kinds, ["epub", "txt"]);
        // As Gutenberg has them: told twice, the second time with pictures.
        let twice = &page.entries[2];
        assert_eq!(twice.about, "A long tale.");
        assert_eq!(twice.cover, "");
        assert_eq!(twice.files.len(), 1);
        assert_eq!(twice.files[0].url, "https://pier.example/b/3.epub3");
        assert!(read("<html/>", "").is_err());
    }

    #[test]
    fn finds_where_to_search() {
        let at = template(
            r#"<OpenSearchDescription xmlns="http://a9.com/-/spec/opensearch/1.1/">
            <Url type="text/html" template="/h?q={searchTerms}"/>
            <Url type="application/atom+xml" template="/s.opds/?query={searchTerms}"/>
            </OpenSearchDescription>"#,
            "https://pier.example/search.xml",
        );
        assert!(at.is_ok_and(|a| a == "https://pier.example/s.opds/?query={searchTerms}"));
    }
}
