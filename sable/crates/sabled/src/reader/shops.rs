//! Two libraries that are no OPDS catalogs: Wikisource, whose API lists the
//! works of a language and which makes a book of each, and Standard Ebooks,
//! whose pages say what is on them.

use std::collections::BTreeSet;

use serde_json::Value;

use super::catalog::{Entry, Offer, Page};
use super::markup;
use crate::{web, Fault};

const STANDARD: &str = "https://standardebooks.org";
/// Works to a page of a search.
const FOUND: u64 = 20;

/// The language of a Wikisource's API, out of its address.
fn wikisource(url: &str) -> Option<&str> {
    let (language, rest) = url
        .strip_prefix("https://")?
        .split_once(".wikisource.org/w/api.php?")?;
    let known = !rest.is_empty() && language.bytes().all(|b| b.is_ascii_lowercase());
    known.then_some(language)
}

/// The page at `url`, when it is of one of these.
pub fn page(url: &str) -> Option<Result<Page, Fault>> {
    if let Some(language) = wikisource(url) {
        let read = |url: &str| works(&web::text(url)?, language, url);
        return Some(match read(url) {
            // The small ones keep no count of what is read.
            Ok(page) if page.entries.is_empty() && !page.next.is_empty() => read(&page.next),
            page => page,
        });
    }
    let standard = url.starts_with(STANDARD) && url[STANDARD.len()..].starts_with("/ebooks");
    standard.then(|| web::text(url).map(|html| standards(&html, url)))
}

fn api(language: &str) -> String {
    format!("https://{language}.wikisource.org/w/api.php?action=query&format=json&formatversion=2")
}

/// A list of works. First those read most, then, on "more", all by name.
fn works(json: &str, language: &str, url: &str) -> Result<Page, Fault> {
    let answer: Value = serde_json::from_str(json)?;
    let query = &answer["query"];
    let list = ["search", "mostviewed", "allpages"]
        .into_iter()
        .find(|k| query[k].is_array())
        .ok_or("Wikisource did not answer")?;
    let main = query["general"]["mainpage"].as_str().unwrap_or_default();
    let mut names = BTreeSet::new();
    let mut entries = Vec::new();
    for found in query[list].as_array().into_iter().flatten() {
        let title = found["title"].as_str().unwrap_or_default();
        if found["ns"] != 0 || title == main {
            continue;
        }
        // A chapter is found for its work; elsewhere only works are listed.
        let work = match title.split_once('/') {
            Some((work, _)) if list == "search" => work,
            Some(_) => continue,
            None => title,
        };
        if work.is_empty() || !names.insert(work.to_owned()) {
            continue;
        }
        entries.push(Entry {
            title: work.to_owned(),
            files: vec![Offer {
                url: format!(
                    "https://ws-export.wmcloud.org/?format=epub-3&lang={language}&page={}",
                    web::query(&work.replace(' ', "_"))
                ),
                kind: "epub",
            }],
            ..Entry::default()
        });
    }
    let more = &answer["continue"];
    let all = format!(
        "{}&list=allpages&apnamespace=0&apfilterredir=nonredirects&aplimit=200",
        api(language)
    );
    let next = match list {
        "search" => more["sroffset"].as_u64().map(|at| {
            let asked = url.split("&sroffset=").next().unwrap_or(url);
            format!("{asked}&sroffset={at}")
        }),
        // One page of those is enough; the rest are hardly read.
        "mostviewed" => Some(all),
        _ => more["apcontinue"]
            .as_str()
            .map(|at| format!("{all}&apcontinue={}", web::query(at))),
    };
    Ok(Page {
        title: format!("Wikisource ({language})"),
        search: format!(
            "{}&list=search&srnamespace=0&srprop=&srlimit={FOUND}&srsearch={{searchTerms}}",
            api(language)
        ),
        next: next.unwrap_or_default(),
        entries,
    })
}

/// What stands after `mark` in `text`, up to `end`.
fn after<'a>(text: &'a str, mark: &str, end: &str) -> Option<&'a str> {
    let from = text.find(mark)? + mark.len();
    let rest = &text[from..];
    Some(&rest[..rest.find(end)?])
}

fn standards(html: &str, url: &str) -> Page {
    let name = |text: &str| {
        after(text, "property=\"schema:name\">", "<")
            .map_or_else(String::new, |t| markup::decode(t).trim().to_owned())
    };
    let entries = html
        .split("typeof=\"schema:Book\"")
        .skip(1)
        .filter_map(|item| {
            let item = item.split("</li>").next().unwrap_or(item);
            let place = after(item, "about=\"/ebooks/", "\"")?;
            let safe = |c: char| c.is_ascii_alphanumeric() || matches!(c, '-' | '/' | '_');
            if !place.chars().all(safe) {
                return None;
            }
            let title = name(item);
            let author = item
                .split_once("class=\"author\"")
                .map_or(String::new(), |(_, rest)| name(rest));
            Some(Entry {
                author,
                cover: after(item, "<img src=\"", "\"")
                    .map_or_else(String::new, |src| web::join(STANDARD, src)),
                files: vec![Offer {
                    url: format!(
                        "{STANDARD}/ebooks/{place}/downloads/{}.epub",
                        place.replace('/', "_")
                    ),
                    kind: "epub",
                }],
                title,
                ..Entry::default()
            })
        })
        .filter(|e| !e.title.is_empty())
        .collect();
    // `<a href="/ebooks?page=2" rel="next">`
    let next = html
        .split("<a ")
        .filter_map(|tag| tag.split('>').next())
        .find(|tag| tag.contains("rel=\"next\""))
        .and_then(|tag| after(tag, "href=\"", "\""))
        .map_or_else(String::new, |href| web::join(url, &markup::decode(href)));
    Page {
        title: "Standard Ebooks".into(),
        search: format!("{STANDARD}/ebooks?query={{searchTerms}}"),
        next,
        entries,
    }
}

/// Where a page sends the browser on to, as Standard Ebooks' does to the
/// file itself once it has said its thanks.
pub fn sent_on(html: &str, url: &str) -> Option<String> {
    let tag = html
        .split("<meta ")
        .find(|tag| tag.starts_with("http-equiv=\"refresh\""))?;
    let content = after(tag, "content=\"", "\"")?;
    let to = markup::decode(content.split_once("url=")?.1.trim());
    let to = web::join(url, &to);
    // Only within the same site.
    let site = |u: &str| u.split('/').take(3).collect::<Vec<_>>().join("/");
    (site(&to) == site(url) && to != url).then_some(to)
}

/// Whether what came is a web page and not a book.
pub fn is_page(file: &std::path::Path) -> bool {
    use std::io::Read as _;
    let mut start = Vec::new();
    std::fs::File::open(file)
        .and_then(|f| f.take(512).read_to_end(&mut start))
        .is_ok_and(|_| {
            String::from_utf8_lossy(&start)
                .trim_start()
                .starts_with('<')
        })
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    #[test]
    fn wikisource_lists_works() {
        let popular = r#"{"query":{"mostviewed":[{"ns":0,"title":"मुखपृष्ठ"},{"ns":0,"title":"गो-दान"},{"ns":0,"title":"गो-दान/१"},{"ns":4,"title":"x"}],"general":{"mainpage":"मुखपृष्ठ"}}}"#;
        let page = works(popular, "hi", "").unwrap();
        assert_eq!(page.entries.len(), 1);
        assert!(page.entries[0].files[0]
            .url
            .ends_with("lang=hi&page=%E0%A4%97%E0%A5%8B-%E0%A4%A6%E0%A4%BE%E0%A4%A8"));
        assert!(page.next.contains("list=allpages"));
        let found = r#"{"continue":{"sroffset":20},"query":{"search":[{"ns":0,"title":"A b/1"},{"ns":0,"title":"A b/2"},{"ns":0,"title":"C"}]}}"#;
        let url = format!("{}&srsearch=x&sroffset=0", api("ta"));
        let page = works(found, "ta", &url).unwrap();
        let titles: Vec<_> = page.entries.iter().map(|e| e.title.as_str()).collect();
        assert_eq!(titles, ["A b", "C"]);
        assert!(page.next.ends_with("&srsearch=x&sroffset=20"));
        assert_eq!(wikisource(&url), Some("ta"));
        assert_eq!(
            wikisource("https://evil.example/x.wikisource.org/w/api.php?a"),
            None
        );
        assert!(works("{}", "hi", "").is_err());
    }

    #[test]
    fn standard_ebooks_lists_books() {
        let html = r#"<li typeof="schema:Book" about="/ebooks/a-b/the-c"><img src="/images/c.jpg" alt=""/>
            <p><a><span property="schema:name">The C &amp; D</span></a></p>
            <p class="author"><a><span property="schema:name">A. B.</span></a></p></li>
            <li typeof="schema:Book" about="/ebooks/&quot;"></li><a href="/ebooks?page=2" rel="next">Next</a>"#;
        let page = standards(html, "https://standardebooks.org/ebooks");
        assert_eq!(page.entries.len(), 1);
        let book = &page.entries[0];
        assert_eq!(
            (book.title.as_str(), book.author.as_str()),
            ("The C & D", "A. B.")
        );
        assert_eq!(book.cover, "https://standardebooks.org/images/c.jpg");
        assert_eq!(
            book.files[0].url,
            "https://standardebooks.org/ebooks/a-b/the-c/downloads/a-b_the-c.epub"
        );
        assert_eq!(page.next, "https://standardebooks.org/ebooks?page=2");
        let thanks =
            r#"<html><meta http-equiv="refresh" content="0; url=/x.epub?t=1&amp;u=2" /></html>"#;
        assert_eq!(
            sent_on(thanks, "https://a.example/y").unwrap(),
            "https://a.example/x.epub?t=1&u=2"
        );
        let away = thanks.replace("url=/", "url=https://b.example/");
        assert_eq!(sent_on(&away, "https://a.example/y"), None);
    }
}
