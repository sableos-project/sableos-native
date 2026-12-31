//! What podcasts, catalogs and the dictionary get from the internet.

use std::fs::{self, File};
use std::io::{self, Read as _};
use std::path::Path;
use std::time::Duration;

use roxmltree::{Document, Node, ParsingOptions};

use crate::Fault;

const AGENT: &str = concat!("SableOS/", env!("CARGO_PKG_VERSION"));
/// The longest feed or catalog page read.
const TEXT: u64 = 32 << 20;

/// The fault of what a site does not have.
pub const GONE: &str = "it is not there any more";

fn agent(whole: Option<Duration>) -> ureq::Agent {
    // A file can be made when it is asked for, as Wikisource's books are.
    let answer = if whole.is_some() { 30 } else { 240 };
    ureq::Agent::config_builder()
        .user_agent(AGENT)
        .timeout_connect(Some(Duration::from_secs(15)))
        .timeout_recv_response(Some(Duration::from_secs(answer)))
        .timeout_global(whole)
        .build()
        .into()
}

/// `error` in the owner's words.
fn told(error: ureq::Error) -> Fault {
    match error {
        ureq::Error::StatusCode(401 | 403) => "the site asks for a sign-in".into(),
        ureq::Error::StatusCode(404 | 410) => GONE.into(),
        ureq::Error::StatusCode(code) => format!("the site answered {code}").into(),
        ureq::Error::Io(_)
        | ureq::Error::Timeout(_)
        | ureq::Error::HostNotFound
        | ureq::Error::ConnectionFailed => "there is no connection".into(),
        other => other.to_string().into(),
    }
}

fn is_web(url: &str) -> Result<(), Fault> {
    if url.starts_with("https://") || url.starts_with("http://") {
        Ok(())
    } else {
        Err("this is not a web address".into())
    }
}

/// The page at `url`.
pub fn text(url: &str) -> Result<String, Fault> {
    text_within(url, Duration::from_secs(60))
}

/// The same while somebody waits for it.
pub fn page(url: &str) -> Result<String, Fault> {
    text_within(url, Duration::from_secs(8))
}

fn text_within(url: &str, whole: Duration) -> Result<String, Fault> {
    is_web(url)?;
    let mut response = agent(Some(whole)).get(url).call().map_err(told)?;
    let bytes = response
        .body_mut()
        .with_config()
        .limit(TEXT)
        .read_to_vec()
        .map_err(told)?;
    Ok(crate::reader::text::decode(&bytes))
}

/// How large the file at `url` is, or 0 when the site does not say.
pub fn size(url: &str) -> u64 {
    agent(Some(Duration::from_secs(20)))
        .head(url)
        .call()
        .ok()
        .and_then(|r| {
            r.headers()
                .get("content-length")?
                .to_str()
                .ok()?
                .parse()
                .ok()
        })
        .unwrap_or(0)
}

/// A file on the web that never changes.
pub struct Known<'a> {
    pub url: &'a str,
    pub size: u64,
    /// Its SHA-256.
    pub sum: &'a str,
}

impl Known<'_> {
    pub fn is_at(&self, path: &Path) -> bool {
        fs::read(path).is_ok_and(|bytes| sum(&bytes) == self.sum)
    }

    /// `download`, and `to` only once it is known to be what it should.
    pub fn fetch(&self, to: &Path, gone: impl FnMut(u64) -> bool) -> Result<(), Fault> {
        let new = to.with_extension("new");
        download(self.url, &new, self.size, gone)?;
        if !self.is_at(&new) {
            fs::remove_file(&new)?;
            return Err("the download is damaged".into());
        }
        Ok(fs::rename(&new, to)?)
    }
}

fn sum(bytes: &[u8]) -> String {
    ring::digest::digest(&ring::digest::SHA256, bytes)
        .as_ref()
        .iter()
        .fold(String::new(), |hex, b| hex + &format!("{b:02x}"))
}

/// Puts the file at `url` at `to`, once all of it is there. `gone` is asked
/// as it comes in whether to stop.
pub fn download(
    url: &str,
    to: &Path,
    limit: u64,
    mut gone: impl FnMut(u64) -> bool,
) -> Result<(), Fault> {
    is_web(url)?;
    let part = to.with_added_extension("part");
    if let Some(folder) = to.parent() {
        fs::create_dir_all(folder)?;
    }
    let fetched = (|| {
        let response = agent(None).get(url).call().map_err(told)?;
        let mut from = response.into_body().into_reader().take(limit + 1);
        let mut file = File::create(&part)?;
        let mut done = 0;
        loop {
            // In pieces, so that it can be stopped and told how far it is.
            let n = io::copy(&mut from.by_ref().take(256 << 10), &mut file)?;
            done += n;
            if done > limit {
                return Err("it is too large".into());
            }
            if gone(done) {
                return Err("stopped".into());
            }
            if n == 0 {
                break;
            }
        }
        file.sync_all()?;
        Ok::<_, Fault>(fs::rename(&part, to)?)
    })();
    if fetched.is_err() {
        fs::remove_file(&part).ok();
    }
    fetched
}

/// `name` as a file's name, on a card too.
pub fn file_name(name: &str) -> String {
    let clean: String = name
        .chars()
        .map(|c| match c {
            '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|' => ' ',
            c if c.is_control() => ' ',
            c => c,
        })
        .collect();
    let words = clean.split_whitespace().collect::<Vec<_>>().join(" ");
    let short: String = words.trim_start_matches('.').chars().take(80).collect();
    match short.trim_end_matches(['.', ' ']) {
        "" => "Untitled".into(),
        name => name.into(),
    }
}

/// `href` on the page at `base`.
pub fn join(base: &str, href: &str) -> String {
    let href = href.trim();
    let Some((scheme, rest)) = base.split_once("://") else {
        return href.into();
    };
    if href.is_empty() || href.contains("://") {
        return href.into();
    }
    if href.starts_with("//") {
        return format!("{scheme}:{href}");
    }
    let host = rest.split(['/', '?', '#']).next().unwrap_or_default();
    let path = rest[host.len()..].split(['?', '#']).next().unwrap_or("/");
    if href.starts_with('/') {
        return format!("{scheme}://{host}{href}");
    }
    if href.starts_with('?') {
        return format!("{scheme}://{host}{path}{href}");
    }
    let mut parts: Vec<&str> = path.split('/').collect();
    parts.pop();
    if parts.is_empty() {
        parts.push("");
    }
    let mut href = href;
    loop {
        if let Some(rest) = href.strip_prefix("./") {
            href = rest;
        } else if let Some(rest) = href.strip_prefix("../") {
            href = rest;
            if parts.len() > 1 {
                parts.pop();
            }
        } else {
            break;
        }
    }
    format!("{scheme}://{host}{}/{href}", parts.join("/"))
}

/// How much `done` is of the `whole`, in percent; 100 is told once all is
/// kept.
pub fn percent(done: u64, whole: u64) -> i32 {
    i32::try_from((done * 100).checked_div(whole).unwrap_or(0).min(99)).unwrap_or(0)
}

/// `text` for a query in an address.
pub fn query(text: &str) -> String {
    use std::fmt::Write as _;
    text.bytes().fold(String::new(), |mut out, b| {
        if b.is_ascii_alphanumeric() || b"-_.~".contains(&b) {
            out.push(char::from(b));
        } else {
            write!(out, "%{b:02X}").ok();
        }
        out
    })
}

pub fn xml(text: &str) -> Result<Document<'_>, Fault> {
    let options = ParsingOptions {
        allow_dtd: true,
        nodes_limit: 1_000_000,
        ..ParsingOptions::default()
    };
    Ok(Document::parse_with_options(
        text.trim_start_matches(['\u{feff}', ' ', '\n', '\r', '\t']),
        options,
    )?)
}

/// `node`'s children of this name, whatever the namespace.
pub fn children<'a, 'i>(
    node: Node<'a, 'i>,
    name: &'a str,
) -> impl Iterator<Item = Node<'a, 'i>> + 'a {
    node.children().filter(move |n| n.tag_name().name() == name)
}

/// The words in `node`'s first child of this name, or "".
pub fn said(node: Node<'_, '_>, name: &str) -> String {
    children(node, name)
        .map(|n| {
            n.descendants()
                .filter(roxmltree::Node::is_text)
                .filter_map(|n| n.text())
                .collect::<String>()
        })
        .find(|text| !text.trim().is_empty())
        .map_or_else(String::new, |text| text.trim().to_owned())
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    #[test]
    fn a_file_is_told_by_its_sum() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("empty");
        let known = Known {
            url: "",
            size: 0,
            sum: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        };
        assert!(!known.is_at(&path));
        fs::write(&path, "").unwrap();
        assert!(known.is_at(&path));
        fs::write(&path, "x").unwrap();
        assert!(!known.is_at(&path));
    }

    #[test]
    fn names_fit_any_card() {
        assert_eq!(file_name("Q&A: why? / part 2..."), "Q&A why part 2");
        assert_eq!(file_name("../.."), "Untitled");
        assert_eq!(file_name(&"é".repeat(200)).chars().count(), 80);
    }

    #[test]
    fn addresses_are_joined() {
        let join = |href| join("https://a.example/x/y/feed?p=1", href);
        assert_eq!(join("https://b.example/"), "https://b.example/");
        assert_eq!(join("//b.example/z"), "https://b.example/z");
        assert_eq!(join("/z"), "https://a.example/z");
        assert_eq!(join("z.epub"), "https://a.example/x/y/z.epub");
        assert_eq!(join("../z"), "https://a.example/x/z");
        assert_eq!(join("?p=2"), "https://a.example/x/y/feed?p=2");
    }

    #[test]
    fn progress_is_whole_once_it_is_kept() {
        assert_eq!(percent(50, 200), 25);
        assert_eq!(percent(200, 200), 99);
        assert_eq!(percent(50, 0), 0);
    }

    #[test]
    fn queries_are_escaped() {
        assert_eq!(query("jazz & blues é"), "jazz%20%26%20blues%20%C3%A9");
    }
}
