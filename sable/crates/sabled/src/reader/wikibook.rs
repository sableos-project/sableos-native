//! A Wikisource book put together from its chapters, where Wikisource's own
//! export knows only its first page: so it is with most in Hindi, whose
//! pages do not list their chapters.

use std::collections::{BTreeSet, VecDeque};
use std::fmt::Write as _;
use std::fs::{self, File};
use std::io::Write as _;
use std::path::Path;
use std::thread::sleep;
use std::time::Duration;

use serde_json::Value;
use zip::write::SimpleFileOptions;

use super::book::natural;
use super::markup;
use crate::{web, Fault};

/// The longest book taken, in chapters.
const MOST: usize = 600;

/// The site's page, which it may hold back for a while when many are asked.
fn page(url: &str) -> Result<String, Fault> {
    for wait in [2, 10, 30] {
        match web::text(url) {
            Err(e) if ["429", "503"].iter().any(|c| e.to_string().ends_with(c)) => {
                sleep(Duration::from_secs(wait));
            }
            answer => return answer,
        }
    }
    web::text(url)
}

fn shown(language: &str, title: &str) -> String {
    format!(
        "https://{language}.wikisource.org/w/index.php?action=render&title={}",
        web::query(title)
    )
}

/// The names of all pages under the work's.
fn chapters(language: &str, work: &str) -> Result<Vec<String>, Fault> {
    let all = format!(
        "https://{language}.wikisource.org/w/api.php?action=query&format=json&formatversion=2&list=allpages&apnamespace=0&apfilterredir=nonredirects&aplimit=500&apprefix={}",
        web::query(&format!("{work}/"))
    );
    let mut names = Vec::new();
    let mut url = all.clone();
    while names.len() < MOST {
        let answer: Value = serde_json::from_str(&page(&url)?)?;
        let found = answer["query"]["allpages"].as_array().into_iter().flatten();
        names.extend(found.filter_map(|p| p["title"].as_str().map(str::to_owned)));
        match answer["continue"]["apcontinue"].as_str() {
            Some(at) => url = format!("{all}&apcontinue={}", web::query(at)),
            None => break,
        }
    }
    names.sort_by_key(|name| natural(name));
    names.truncate(MOST);
    Ok(names)
}

/// In what order the chapters are read: those the work's page leads to as it
/// has them, and the others by their numbers.
fn ordered(first: &str, names: Vec<String>) -> (Vec<String>, bool) {
    let known: BTreeSet<&String> = names.iter().collect();
    let mut seen = BTreeSet::new();
    let mut order = Vec::new();
    // The one that is but the next page is no list.
    let list = first.split("gen_header_forelink");
    for link in list.flat_map(|part| part.split("title=\"").skip(1)) {
        let title = markup::decode(link.split('"').next().unwrap_or_default());
        if known.contains(&title) && seen.insert(title.clone()) {
            order.push(title);
        }
    }
    let whole = order.len() == names.len();
    if order.len() < 2 {
        return (names, whole);
    }
    order.extend(names.into_iter().filter(|n| !seen.contains(n)));
    (order, whole)
}

/// The chapter that the page's own "next" leads to.
fn next(html: &str, work: &str) -> Option<String> {
    let (_, rest) = html.split_once("id=\"headernext\"")?;
    let (_, title) = rest.split("</div>").next()?.split_once("title=\"")?;
    let title = markup::decode(title.split('"').next()?);
    title
        .strip_prefix(work)
        .is_some_and(|sub| sub.starts_with('/'))
        .then_some(title)
}

/// Without its pictures, which would have to be fetched one by one.
fn without_pictures(html: &str) -> String {
    let mut parts = html.split("<img ");
    let mut text = parts.next().unwrap_or_default().to_owned();
    for part in parts {
        text += part.split_once('>').map_or("", |(_, rest)| rest);
    }
    text
}

fn safe(text: &str) -> String {
    text.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
}

/// The author, as the work's page names them.
fn author(first: &str) -> String {
    let named = first
        .split_once("id=\"ws-author\">")
        .or_else(|| first.split_once("class=\"fn\">"));
    named.map_or_else(String::new, |(_, rest)| {
        let html = rest.split("</span>").next().unwrap_or_default();
        markup::plain(html).trim().to_owned()
    })
}

fn write(
    to: &Path,
    language: &str,
    work: &str,
    author: &str,
    chapters: &[(String, String)],
) -> Result<(), Fault> {
    let (mut items, mut spine, mut contents) = (String::new(), String::new(), String::new());
    for (n, (name, _)) in chapters.iter().enumerate() {
        write!(
            items,
            "<item id=\"c{n}\" href=\"c{n}.xhtml\" media-type=\"application/xhtml+xml\"/>"
        )?;
        write!(spine, "<itemref idref=\"c{n}\"/>")?;
        write!(
            contents,
            "<navPoint id=\"n{n}\"><navLabel><text>{}</text></navLabel><content src=\"c{n}.xhtml\"/></navPoint>",
            safe(name)
        )?;
    }
    let opf = format!(
        "<?xml version=\"1.0\" encoding=\"utf-8\"?><package xmlns=\"http://www.idpf.org/2007/opf\" version=\"2.0\"><metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>{}</dc:title><dc:creator>{}</dc:creator><dc:language>{language}</dc:language><dc:publisher>Wikisource</dc:publisher></metadata><manifest><item id=\"toc\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>{items}</manifest><spine toc=\"toc\">{spine}</spine></package>",
        safe(work),
        safe(author)
    );
    let ncx = format!("<?xml version=\"1.0\" encoding=\"utf-8\"?><ncx xmlns=\"http://www.daisy.org/z3986/2005/ncx/\" version=\"2005-1\"><navMap>{contents}</navMap></ncx>");
    let part = to.with_added_extension("part");
    if let Some(folder) = to.parent() {
        fs::create_dir_all(folder)?;
    }
    let written = (|| {
        let mut zip = zip::ZipWriter::new(File::create(&part)?);
        let mut put = |name: &str, body: &str| -> Result<(), Fault> {
            zip.start_file(name, SimpleFileOptions::default())?;
            Ok(zip.write_all(body.as_bytes())?)
        };
        put("mimetype", "application/epub+zip")?;
        put("META-INF/container.xml", "<?xml version=\"1.0\"?><container version=\"1.0\" xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><rootfiles><rootfile full-path=\"book.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>")?;
        put("book.opf", &opf)?;
        put("toc.ncx", &ncx)?;
        for (n, (_, html)) in chapters.iter().enumerate() {
            let page = format!("<html xmlns=\"http://www.w3.org/1999/xhtml\" lang=\"{language}\"><body>{html}</body></html>");
            put(&format!("c{n}.xhtml"), &page)?;
        }
        zip.finish()?.sync_all()?;
        Ok::<_, Fault>(fs::rename(&part, to)?)
    })();
    if written.is_err() {
        fs::remove_file(&part).ok();
    }
    written
}

/// Makes the book that `url`, an address of Wikisource's export, is for.
/// False where the export has all of it.
pub fn make(url: &str, to: &Path, told: impl Fn(u64, u64)) -> Result<bool, Fault> {
    let of = |key: &str| {
        let value = url.split(['?', '&']).find_map(|p| p.strip_prefix(key))?;
        Some(super::book::percent(value))
    };
    let (Some(language), Some(work)) = (of("lang="), of("page=")) else {
        return Ok(false);
    };
    let work = work.replace('_', " ");
    let first = page(&shown(&language, &work))?;
    // Where the page has a list made for it, the export goes by that.
    if first.contains("ws-summary") {
        return Ok(false);
    }
    let (order, whole) = match chapters(&language, &work) {
        Ok(names) => ordered(&first, names),
        // From one to the next, then, as a reader goes.
        Err(_) => (next(&first, &work).into_iter().collect(), false),
    };
    if whole || order.is_empty() {
        return Ok(false);
    }
    let listed = order.len() > 1;
    let mut seen: BTreeSet<String> = order.iter().cloned().collect();
    let mut order = VecDeque::from(order);
    let mut texts = vec![(work.clone(), without_pictures(&first))];
    let mut done = 0;
    while let Some(title) = order.pop_front() {
        done += 1;
        // How many follow is not known where they are not listed.
        told(
            done,
            done + (order.len() as u64).max(if listed { 1 } else { 30 }),
        );
        sleep(Duration::from_millis(250));
        let html = match page(&shown(&language, &title)) {
            Err(e) if e.to_string() == web::GONE => continue,
            html => html?,
        };
        if !listed && texts.len() < MOST {
            order.extend(next(&html, &work).filter(|n| seen.insert(n.clone())));
        }
        let html = without_pictures(&html);
        let name = title.get(work.len() + 1..).unwrap_or(&title);
        let start: String = markup::plain(&html).chars().take(400).collect();
        let head = if start.contains(name) {
            String::new()
        } else {
            format!("<h2>{}</h2>", safe(name))
        };
        texts.push((name.to_owned(), head + &html));
    }
    let by = author(&first);
    write(to, &language, &work, &by, &texts)?;
    Ok(true)
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;
    use crate::reader::book::Book;

    #[test]
    fn chapters_are_read_in_their_order() {
        let names = |of: &[&str]| of.iter().map(|n| format!("गो-दान/{n}")).collect::<Vec<_>>();
        let mut all = names(&["१०", "२", "१"]);
        all.sort_by_key(|n| natural(n));
        assert_eq!(all, names(&["१", "२", "१०"]));
        // The page leads to the first only: its next.
        let next = r#"<a title="लेखक:प्रेमचंद">x</a><div class="gen_header_forelink"><a title="गो-दान/१">आगे</a>"#;
        assert_eq!(ordered(next, all.clone()), (all, false));
        let list = r#"<a title="a/End">3</a><a title="a/Start">1</a>"#;
        let three = ["a/Between", "a/End", "a/Start"].map(String::from);
        let (order, whole) = ordered(list, three.to_vec());
        assert_eq!(order, ["a/End", "a/Start", "a/Between"]);
        assert!(!whole);
        assert!(ordered(list, three[1..].to_vec()).1);
    }

    #[test]
    fn a_page_leads_to_the_next_of_its_work() {
        let html = r#"<div id="headerprevious"><a title="a/1">x</a></div><div id="headernext"><a href="y" title="a/3">x</a></div>"#;
        assert_eq!(next(html, "a").as_deref(), Some("a/3"));
        assert_eq!(next(html, "b"), None);
        assert_eq!(
            next("<div id=\"headernext\"></div><a title=\"a/1\">", "a"),
            None
        );
    }

    #[test]
    fn the_book_opens() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("x.epub");
        let page = r#"<div id="headerContainer" class="ws-noexport noprint"><div>←</div><br><a title="x">पीछे</a><div class="ws-noexport">y</div></div><p>होरीराम ने<img src="x"> कहा</p>"#;
        let texts = [("१ & २".to_owned(), without_pictures(page))];
        write(&path, "hi", "गो-दान <1>", "प्रेमचंद", &texts).unwrap();
        let mut book = Book::open(&path).unwrap();
        assert_eq!(book.title, "गो-दान <1>");
        assert_eq!(book.author, "प्रेमचंद");
        assert_eq!(book.language, "hi");
        assert_eq!(book.contents[0].title, "१ & २");
        let blocks = book.chapter(0).unwrap();
        assert_eq!(blocks.len(), 1);
        assert_eq!(blocks[0].text, "होरीराम ने कहा");
        assert_eq!(
            author(r#"<span class="fn"><a href="x">प्रेमचंद</a></span>"#),
            "प्रेमचंद"
        );
    }
}
