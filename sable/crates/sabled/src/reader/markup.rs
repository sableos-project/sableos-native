//! A chapter's XHTML as the blocks the Reader lays out: headings,
//! paragraphs, quotes, list items, pictures. Books are often not well formed,
//! so this reads tags as they come and never fails.

use std::fmt::Write as _;

use serde::{Deserialize, Serialize};

/// How a block is set.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    #[default]
    Text,
    Title,
    Heading,
    Quote,
    Item,
    Code,
    Rule,
    Image,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Block {
    pub kind: Kind,
    /// `StyledText`: escaped, with only b, i, sub, sup and br tags.
    #[serde(skip_serializing_if = "String::is_empty")]
    pub text: String,
    /// A picture's address in the book; its file once taken out.
    #[serde(skip_serializing_if = "String::is_empty")]
    pub image: String,
    #[serde(skip_serializing_if = "is_zero")]
    pub width: usize,
    #[serde(skip_serializing_if = "is_zero")]
    pub height: usize,
    /// What the contents and notes point at.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub ids: Vec<String>,
}

#[allow(clippy::trivially_copy_pass_by_ref, reason = "serde's signature")]
fn is_zero(n: &usize) -> bool {
    *n == 0
}

/// `text` for `StyledText`.
pub fn escape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for c in text.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            _ => out.push(c),
        }
    }
    out
}

/// `text` without the tags and entities of [`escape`].
pub fn plain(styled: &str) -> String {
    let mut out = String::with_capacity(styled.len());
    let mut rest = styled;
    while let Some(at) = rest.find('<') {
        out.push_str(&rest[..at]);
        let end = rest[at..].find('>').map_or(rest.len(), |end| at + end + 1);
        if &rest[at..end] == "<br>" {
            out.push(' ');
        }
        rest = &rest[end..];
    }
    out.push_str(rest);
    out.replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&amp;", "&")
}

fn entity(name: &str) -> Option<char> {
    if let Some(n) = name.strip_prefix('#') {
        let code = match n.strip_prefix(['x', 'X']) {
            Some(hex) => u32::from_str_radix(hex, 16).ok()?,
            None => n.parse().ok()?,
        };
        return char::from_u32(code).filter(|c| !c.is_control() || *c == '\n');
    }
    Some(match name {
        "amp" => '&',
        "lt" => '<',
        "gt" => '>',
        "quot" => '"',
        "apos" => '\'',
        "nbsp" => '\u{a0}',
        "ensp" => '\u{2002}',
        "emsp" => '\u{2003}',
        "thinsp" => '\u{2009}',
        "shy" => '\u{ad}',
        "ndash" => '–',
        "mdash" => '—',
        "lsquo" => '‘',
        "rsquo" => '’',
        "sbquo" => '‚',
        "ldquo" => '“',
        "rdquo" => '”',
        "bdquo" => '„',
        "laquo" => '«',
        "raquo" => '»',
        "hellip" => '…',
        "bull" => '•',
        "middot" => '·',
        "copy" => '©',
        "reg" => '®',
        "trade" => '™',
        "deg" => '°',
        "sect" => '§',
        "para" => '¶',
        "dagger" => '†',
        "Dagger" => '‡',
        "times" => '×',
        "frac12" => '½',
        "frac14" => '¼',
        "frac34" => '¾',
        "pound" => '£',
        "euro" => '€',
        "cent" => '¢',
        "yen" => '¥',
        "iexcl" => '¡',
        "iquest" => '¿',
        "agrave" => 'à',
        "aacute" => 'á',
        "acirc" => 'â',
        "atilde" => 'ã',
        "auml" => 'ä',
        "aring" => 'å',
        "aelig" => 'æ',
        "ccedil" => 'ç',
        "egrave" => 'è',
        "eacute" => 'é',
        "ecirc" => 'ê',
        "euml" => 'ë',
        "igrave" => 'ì',
        "iacute" => 'í',
        "icirc" => 'î',
        "iuml" => 'ï',
        "ntilde" => 'ñ',
        "ograve" => 'ò',
        "oacute" => 'ó',
        "ocirc" => 'ô',
        "otilde" => 'õ',
        "ouml" => 'ö',
        "oslash" => 'ø',
        "oelig" => 'œ',
        "ugrave" => 'ù',
        "uacute" => 'ú',
        "ucirc" => 'û',
        "uuml" => 'ü',
        "szlig" => 'ß',
        "Agrave" => 'À',
        "Aacute" => 'Á',
        "Acirc" => 'Â',
        "Auml" => 'Ä',
        "Aring" => 'Å',
        "AElig" => 'Æ',
        "Ccedil" => 'Ç',
        "Egrave" => 'È',
        "Eacute" => 'É',
        "Ecirc" => 'Ê',
        "Ntilde" => 'Ñ',
        "Oacute" => 'Ó',
        "Ouml" => 'Ö',
        "Oslash" => 'Ø',
        "OElig" => 'Œ',
        "Uacute" => 'Ú',
        "Uuml" => 'Ü',
        _ => return None,
    })
}

/// `text` with its entities as what they stand for.
pub fn decode(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(at) = rest.find('&') {
        out.push_str(&rest[..at]);
        rest = &rest[at + 1..];
        let end = rest
            .bytes()
            .take(12)
            .position(|b| b == b';')
            .and_then(|end| Some((entity(&rest[..end])?, end)));
        if let Some((c, end)) = end {
            out.push(c);
            rest = &rest[end + 1..];
        } else {
            out.push('&');
        }
    }
    out.push_str(rest);
    out
}

/// A tag's attributes: `name="value"`, in either quote or none.
fn attributes(mut rest: &str) -> Vec<(String, String)> {
    let mut found = Vec::new();
    loop {
        rest = rest.trim_start_matches(|c: char| c.is_whitespace() || c == '/');
        let end = rest
            .find(|c: char| c.is_whitespace() || c == '=')
            .unwrap_or(rest.len());
        if end == 0 {
            return found;
        }
        let name = rest[..end].to_ascii_lowercase();
        rest = rest[end..].trim_start();
        let Some(after) = rest.strip_prefix('=') else {
            continue;
        };
        rest = after.trim_start();
        let value;
        match rest.chars().next() {
            Some(q @ ('"' | '\'')) => {
                let body = &rest[1..];
                let end = body.find(q).unwrap_or(body.len());
                value = &body[..end];
                rest = body.get(end + 1..).unwrap_or("");
            }
            _ => {
                let end = rest.find(char::is_whitespace).unwrap_or(rest.len());
                value = &rest[..end];
                rest = &rest[end..];
            }
        }
        found.push((name, decode(value)));
    }
}

#[derive(Default)]
struct Reader {
    blocks: Vec<Block>,
    now: Block,
    /// Inline tags open: b, i, sub, sup.
    open: Vec<&'static str>,
    quotes: usize,
    code: usize,
    /// Each open list's number so far; 0 for one without numbers.
    lists: Vec<usize>,
    space: bool,
}

impl Reader {
    fn kind(&self) -> Kind {
        if self.code > 0 {
            Kind::Code
        } else if self.quotes > 0 {
            Kind::Quote
        } else {
            Kind::Text
        }
    }

    /// Ends the block being read; the next is a `kind`.
    fn start(&mut self, kind: Kind) {
        for tag in self.open.iter().rev() {
            write!(self.now.text, "</{tag}>").ok();
        }
        let kept = Block {
            kind,
            ..Block::default()
        };
        let mut done = std::mem::replace(&mut self.now, kept);
        if plain(&done.text).trim().is_empty() {
            // What pointed at nothing points at what follows.
            self.now.ids = done.ids;
        } else {
            while let Some(shorter) = done.text.strip_suffix("<br>") {
                done.text.truncate(shorter.len());
            }
            self.blocks.push(done);
        }
        for tag in &self.open {
            write!(self.now.text, "<{tag}>").ok();
        }
        self.space = false;
    }

    fn push(&mut self, kind: Kind, image: String) {
        let next = self.kind();
        self.start(next);
        let ids = std::mem::take(&mut self.now.ids);
        self.blocks.push(Block {
            kind,
            image,
            ids,
            ..Block::default()
        });
    }

    fn text(&mut self, raw: &str) {
        let text = decode(raw);
        if self.code > 0 {
            let lines: Vec<String> = text
                .split('\n')
                .map(|l| {
                    let body = l.trim_start_matches(' ');
                    "\u{a0}".repeat(l.len() - body.len()) + &escape(body.trim_end())
                })
                .collect();
            self.now.text += &lines.join("<br>");
            return;
        }
        for c in text.chars() {
            if matches!(c, ' ' | '\n' | '\t' | '\r') {
                self.space = true;
                continue;
            }
            if self.space && !self.empty() {
                self.now.text.push(' ');
            }
            self.space = false;
            match c {
                '&' => self.now.text.push_str("&amp;"),
                '<' => self.now.text.push_str("&lt;"),
                '>' => self.now.text.push_str("&gt;"),
                _ => self.now.text.push(c),
            }
        }
    }

    /// Nothing is on the line yet.
    fn empty(&self) -> bool {
        self.now.text.ends_with("<br>")
            || self.now.text.ends_with('\u{2002}')
            || plain(&self.now.text).is_empty()
    }

    fn inline(&mut self, tag: &'static str, closing: bool) {
        if closing {
            // Tags that cross are closed and opened again.
            if let Some(at) = self.open.iter().rposition(|t| *t == tag) {
                let above = self.open.split_off(at + 1);
                for t in above.iter().rev() {
                    write!(self.now.text, "</{t}>").ok();
                }
                write!(self.now.text, "</{tag}>").ok();
                self.open.pop();
                for t in &above {
                    write!(self.now.text, "<{t}>").ok();
                }
                self.open.extend(above);
            }
        } else {
            if self.space && !self.empty() {
                self.now.text.push(' ');
                self.space = false;
            }
            write!(self.now.text, "<{tag}>").ok();
            self.open.push(tag);
        }
    }

    fn tag(&mut self, name: &str, closing: bool, attrs: &[(String, String)]) {
        let attr = |n: &str| attrs.iter().find(|(k, _)| k == n).map(|(_, v)| v.as_str());
        match name {
            "b" | "strong" => self.inline("b", closing),
            "i" | "em" | "cite" | "dfn" | "var" => self.inline("i", closing),
            "sub" => self.inline("sub", closing),
            "sup" => self.inline("sup", closing),
            "br" => {
                if !self.empty() {
                    self.now.text.push_str("<br>");
                }
                self.space = false;
            }
            "hr" => self.push(Kind::Rule, String::new()),
            "img" | "image" if !closing => {
                if let Some(src) = attr("src")
                    .or_else(|| attr("xlink:href"))
                    .or_else(|| attr("href"))
                {
                    self.push(Kind::Image, src.to_owned());
                }
            }
            "h1" | "h2" => self.start(if closing { self.kind() } else { Kind::Title }),
            "h3" | "h4" | "h5" | "h6" => {
                self.start(if closing { self.kind() } else { Kind::Heading });
            }
            "blockquote" => {
                self.quotes = if closing {
                    self.quotes.saturating_sub(1)
                } else {
                    self.quotes + 1
                };
                self.start(self.kind());
            }
            "pre" => {
                self.code = if closing {
                    self.code.saturating_sub(1)
                } else {
                    self.code + 1
                };
                self.start(self.kind());
            }
            "ul" | "ol" => {
                if closing {
                    self.lists.pop();
                } else {
                    let first = attr("start").and_then(|s| s.parse().ok()).unwrap_or(1);
                    self.lists.push(if name == "ol" { first } else { 0 });
                }
                self.start(self.kind());
            }
            "li" => {
                self.start(if closing { self.kind() } else { Kind::Item });
                if !closing {
                    let deep = "\u{2003}".repeat(self.lists.len().saturating_sub(1));
                    let mark = match self.lists.last_mut() {
                        Some(n) if *n > 0 => {
                            *n += 1;
                            format!("{}.", *n - 1)
                        }
                        _ => "•".to_owned(),
                    };
                    // Before the inline tags, which `start` may have opened.
                    self.now
                        .text
                        .insert_str(0, &format!("{deep}{mark}\u{2002}"));
                }
            }
            // A paragraph in a list item goes on with its line.
            "p" | "div"
                if self.now.kind == Kind::Item
                    && !closing
                    && self.now.text.ends_with('\u{2002}') => {}
            "td" | "th" => {
                if !closing && !self.empty() {
                    self.now.text.push('\u{2003}');
                    self.space = false;
                }
            }
            "p" | "div" | "section" | "article" | "aside" | "header" | "footer" | "nav"
            | "figure" | "figcaption" | "table" | "tr" | "caption" | "dl" | "dt" | "dd"
            | "address" | "body" | "center" | "main" | "details" | "summary" => {
                // The end of a heading's inner div leaves it a heading.
                self.start(self.kind());
            }
            _ => {}
        }
        if !closing {
            if let Some(id) = attr("id").or_else(|| (name == "a").then(|| attr("name")).flatten()) {
                match (name, self.blocks.last_mut()) {
                    ("img" | "image" | "hr", Some(last)) => last.ids.push(id.to_owned()),
                    _ => self.now.ids.push(id.to_owned()),
                }
            }
        }
    }
}

/// The blocks of a chapter.
pub fn blocks(html: &str) -> Vec<Block> {
    let mut reader = Reader::default();
    // What stands before the body is not the book's text.
    let lower = html.to_ascii_lowercase();
    let mut at = lower.find("<body").unwrap_or(0);
    while at < html.len() {
        let rest = &html[at..];
        let Some(open) = rest.find('<') else {
            reader.text(rest);
            break;
        };
        if open > 0 {
            reader.text(&rest[..open]);
            at += open;
            continue;
        }
        let to = |end: &str| rest.find(end).map_or(html.len(), |e| at + e + end.len());
        if rest.starts_with("<!--") {
            at = to("-->");
            continue;
        }
        if let Some(data) = rest.strip_prefix("<![CDATA[") {
            let end = data.find("]]>").unwrap_or(data.len());
            reader.text(&data[..end].replace('&', "&amp;"));
            at = to("]]>");
            continue;
        }
        if rest.starts_with("<?") || rest.starts_with("<!") {
            at = to(">");
            continue;
        }
        // A < that starts no tag is text.
        if !rest[1..].starts_with(|c: char| c.is_ascii_alphabetic() || c == '/') {
            reader.text("&lt;");
            at += 1;
            continue;
        }
        let end = tag_end(rest);
        let inner = rest[1..end].trim_end_matches('/');
        let (closing, inner) = inner
            .strip_prefix('/')
            .map_or((false, inner), |inner| (true, inner));
        let name_end = inner
            .find(|c: char| c.is_whitespace())
            .unwrap_or(inner.len());
        let name = inner[..name_end].to_ascii_lowercase();
        let name = name.rsplit(':').next().unwrap_or_default();
        at += (end + 1).min(rest.len());
        if !closing && matches!(name, "script" | "style" | "title" | "head" | "rt" | "rp") {
            if !rest[..end].ends_with('/') {
                let close = format!("</{name}");
                at = lower[at..].find(&close).map_or(html.len(), |e| at + e);
            }
            continue;
        }
        let attributes = attributes(&inner[name_end..]);
        reader.tag(name, closing, &attributes);
        // Where the printed book's pages turned.
        let page_number = attributes
            .iter()
            .any(|(_, value)| value == "pagebreak" || value == "doc-pagebreak");
        if page_number && !rest[..end].ends_with('/') {
            at = lower[at..].find("</").map_or(html.len(), |e| at + e);
        }
    }
    reader.start(Kind::Text);
    reader.blocks
}

/// Where the tag `rest` starts with ends: a > outside its quotes.
fn tag_end(rest: &str) -> usize {
    let mut quote = None;
    for (i, b) in rest.bytes().enumerate() {
        match (quote, b) {
            (None, b'>') => return i,
            (None, b'"' | b'\'') => quote = Some(b),
            (Some(q), _) if q == b => quote = None,
            // An attribute left open does not take in the rest of the book.
            (Some(_), b'<') => return rest.find('>').unwrap_or(rest.len()),
            _ => {}
        }
    }
    rest.len()
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::{blocks, plain, Kind};

    fn texts(html: &str) -> Vec<(Kind, String)> {
        blocks(html).into_iter().map(|b| (b.kind, b.text)).collect()
    }

    #[test]
    fn a_chapter_becomes_headings_and_paragraphs() {
        let html = "<html><head><title>X</title><style>p{}</style></head><body>\
            <h2 id='c1'>Chapter\n 1</h2><p>It was <em>very</em>  cold &amp; dark&mdash;so.</p>\
            <blockquote><p>Said.</p></blockquote><hr/><p></p>\
            <ol><li>One</li><li><p>Two</p></li></ol><p>End</p></body></html>";
        assert_eq!(
            texts(html),
            [
                (Kind::Title, "Chapter 1".into()),
                (Kind::Text, "It was <i>very</i> cold &amp; dark—so.".into()),
                (Kind::Quote, "Said.".into()),
                (Kind::Rule, String::new()),
                (Kind::Item, "1.\u{2002}One".into()),
                (Kind::Item, "2.\u{2002}Two".into()),
                (Kind::Text, "End".into()),
            ]
        );
        assert_eq!(blocks(html)[0].ids, ["c1"]);
    }

    #[test]
    fn pictures_keep_their_place_and_address() {
        let found = blocks("<p>a<img alt='x>y' src=\"../i/1%20b.jpg\"/>b</p><svg><image xlink:href='c.png'/></svg>");
        assert_eq!(found.len(), 4);
        assert_eq!(
            (found[1].kind, found[1].image.as_str()),
            (Kind::Image, "../i/1%20b.jpg")
        );
        assert_eq!(found[3].image, "c.png");
    }

    #[test]
    fn broken_markup_still_gives_the_text() {
        assert_eq!(
            texts("<p>1 < 2 <b>bold <i>both</b> i</i><p>next"),
            [
                (
                    Kind::Text,
                    "1 &lt; 2 <b>bold <i>both</i></b><i> i</i>".into()
                ),
                (Kind::Text, "next".into())
            ]
        );
        assert_eq!(
            texts("<p title=\"open>a</p><p>b</p>").last().unwrap().1,
            "b"
        );
        for junk in [
            "<",
            "</",
            "<p",
            "&",
            "&#;",
            "&#xZ;",
            "<!--",
            "<![CDATA[",
            "<a b=",
            "</b></i>",
            "<é>",
        ] {
            blocks(junk);
        }
    }

    #[test]
    fn printed_page_numbers_are_left_out() {
        let html = "<p>One <span epub:type='pagebreak' id='p2'>2</span>two <a role='doc-pagebreak'/>three</p>";
        assert_eq!(texts(html), [(Kind::Text, "One two three".into())]);
    }

    #[test]
    fn plain_is_what_is_read() {
        assert_eq!(
            plain("a<br>b <b>c</b>&lt;d&gt; &amp;amp;"),
            "a b c<d> &amp;"
        );
    }
}
