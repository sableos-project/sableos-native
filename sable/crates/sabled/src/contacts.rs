//! `org.sableos.Contacts`: the contact files (`.vcf`) in the owner's folders,
//! read for the Contacts app, which shows who is in one and saves them.
//! Phones and mail services write vCard 2.1, 3.0 and 4.0; all are read.

use std::fs;
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

use serde::Serialize;
use zbus::{fdo, interface};

use crate::reader::text::decode;
use crate::service::{self, failed};
use crate::Fault;

/// Folders down from the owner's folders.
const DEPTH: usize = 4;
/// A larger file is not a list of people. Photos in it count.
const LARGEST: u64 = 200 << 20;

#[derive(Debug, PartialEq, Serialize)]
struct Entry {
    #[serde(rename = "type")]
    kind: &'static str,
    value: String,
}

/// A person as the Contacts app saves one.
#[derive(Debug, Default, PartialEq, Serialize)]
struct Person {
    name: String,
    phones: Vec<Entry>,
    emails: Vec<Entry>,
    organization: String,
    note: String,
}

#[derive(Serialize)]
struct Listed {
    path: String,
    name: String,
    folder: String,
    people: usize,
    changed: u64,
}

struct Contacts;

fn is_contacts(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| ["vcf", "vcard"].contains(&e.to_ascii_lowercase().as_str()))
}

fn folders() -> Vec<PathBuf> {
    let user = std::env::var("USER").unwrap_or_else(|_| "user".into());
    vec![
        service::folder("DOWNLOAD", "Downloads"),
        service::folder("DOCUMENTS", "Documents"),
        PathBuf::from("/run/media").join(user),
    ]
}

/// Where a file lands that another app shares with Contacts: its cache, or
/// the one it has when it took over a runner started ahead.
fn shared() -> [PathBuf; 2] {
    let cache = marathon_rt::dirs::cache().join("marathon-apps");
    [cache.join("contacts"), cache.join(".spare")]
}

fn read(path: &Path) -> Result<String, Fault> {
    if fs::metadata(path)?.len() > LARGEST {
        return Err("this file is too large".into());
    }
    Ok(decode(&fs::read(path)?))
}

fn starts_card(line: &str) -> bool {
    line.trim().eq_ignore_ascii_case("BEGIN:VCARD")
}

/// The contact files in `folders`, the newest first.
fn list(folders: &[PathBuf]) -> Vec<Listed> {
    let mut found = Vec::new();
    for folder in folders {
        service::find(folder, DEPTH, is_contacts, &mut found);
    }
    found.sort();
    found.dedup();
    let mut listed: Vec<Listed> = found
        .iter()
        .filter_map(|path| {
            let text = read(path).ok()?;
            let changed = path.metadata().ok()?.modified().ok()?;
            Some(Listed {
                path: path.to_str()?.to_owned(),
                name: path.file_name()?.to_string_lossy().into_owned(),
                folder: path.parent()?.file_name()?.to_string_lossy().into_owned(),
                people: text.lines().filter(|l| starts_card(l)).count(),
                changed: changed.duration_since(UNIX_EPOCH).ok()?.as_secs(),
            })
        })
        .filter(|l| l.people > 0)
        .collect();
    listed.sort_by_key(|l| std::cmp::Reverse(l.changed));
    listed
}

/// `path`, if it is a contact file in one of `folders`.
fn allowed(path: &str, folders: &[PathBuf]) -> Result<PathBuf, Fault> {
    let real = fs::canonicalize(path)?;
    let inside = folders
        .iter()
        .filter_map(|f| fs::canonicalize(f).ok())
        .any(|f| real.starts_with(f));
    if inside && is_contacts(&real) {
        Ok(real)
    } else {
        Err("this is not a contact file in your folders".into())
    }
}

/// One property of a card: `item1.TEL;TYPE=cell,voice:+1 555`.
struct Property {
    name: String,
    /// The parameters, in capitals: `TYPE=CELL,VOICE`, or `CELL` in 2.1.
    params: Vec<String>,
    value: String,
}

impl Property {
    fn parse(line: &str) -> Option<Self> {
        let mut quoted = false;
        let colon = line.find(|c| {
            quoted ^= c == '"';
            c == ':' && !quoted
        })?;
        let mut head = line[..colon].split(';');
        // Behind the group, which ties a label to its number.
        let name = head.next()?.rsplit('.').next()?.trim().to_ascii_uppercase();
        let params: Vec<String> = head.map(|p| p.trim().to_ascii_uppercase()).collect();
        let raw = &line[colon + 1..];
        let value = if params.iter().any(|p| p.contains("QUOTED-PRINTABLE")) {
            quoted_printable(raw)
        } else {
            raw.to_owned()
        };
        Some(Self {
            name,
            params,
            value,
        })
    }

    fn is(&self, kind: &str) -> bool {
        self.params.iter().any(|p| {
            p.strip_prefix("TYPE=")
                .unwrap_or(p)
                .split(',')
                .any(|t| t.trim_matches('"') == kind)
        })
    }

    /// The value's parts at each `;` that is not escaped.
    fn parts(&self) -> Vec<String> {
        let mut parts = vec![String::new()];
        let mut escaped = false;
        for c in self.value.chars() {
            if c == ';' && !escaped {
                parts.push(String::new());
            } else if let Some(last) = parts.last_mut() {
                last.push(c);
            }
            escaped = c == '\\' && !escaped;
        }
        parts.iter().map(|p| line_of(&unescape(p))).collect()
    }

    fn line(&self) -> String {
        line_of(&unescape(&self.value))
    }
}

/// Bytes written as `=C3=A9`.
fn quoted_printable(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        let coded = (bytes[i] == b'=')
            .then(|| text.get(i + 1..i + 3))
            .flatten()
            .and_then(|hex| u8::from_str_radix(hex, 16).ok());
        if let Some(byte) = coded {
            out.push(byte);
            i += 3;
        } else {
            out.push(bytes[i]);
            i += 1;
        }
    }
    decode(&out)
}

fn unescape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut chars = text.chars();
    while let Some(c) = chars.next() {
        if c != '\\' {
            out.push(c);
            continue;
        }
        match chars.next() {
            Some('n' | 'N') => out.push('\n'),
            Some(c) => out.push(c),
            None => out.push('\\'),
        }
    }
    out
}

/// `text` on one line: the address book keeps one property a line.
fn line_of(text: &str) -> String {
    text.split(|c: char| c.is_whitespace() || c.is_control())
        .filter(|w| !w.is_empty())
        .collect::<Vec<_>>()
        .join(" ")
}

/// The file's lines, those that were folded put together.
fn unfold(text: &str) -> Vec<String> {
    let mut lines: Vec<String> = Vec::new();
    // Whether the line before goes on: quoted-printable ends it with "=".
    let mut open = false;
    for line in text.lines() {
        match lines.last_mut() {
            Some(last) if open => {
                last.pop();
                last.push_str(line);
            }
            Some(last) if line.starts_with([' ', '\t']) => last.push_str(&line[1..]),
            _ => lines.push(line.to_owned()),
        }
        open = lines.last().is_some_and(|l| {
            l.ends_with('=')
                && l.split_once(':')
                    .is_some_and(|(head, _)| head.to_ascii_uppercase().contains("QUOTED-PRINTABLE"))
        });
    }
    lines
}

fn phone_kind(p: &Property) -> &'static str {
    // A fax at work is a fax.
    [
        ("FAX", "fax"),
        ("CELL", "mobile"),
        ("IPHONE", "mobile"),
        ("HOME", "home"),
        ("WORK", "work"),
    ]
    .into_iter()
    .find(|(kind, _)| p.is(kind))
    .map_or("other", |(_, name)| name)
}

fn email_kind(p: &Property) -> &'static str {
    if p.is("HOME") {
        "home"
    } else if p.is("WORK") {
        "work"
    } else {
        "other"
    }
}

/// `value` without the `tel:` or `mailto:` of 4.0.
fn bare(value: &str, scheme: &str) -> String {
    match value.get(..scheme.len()) {
        Some(start) if start.eq_ignore_ascii_case(scheme) => {
            let rest = &value[scheme.len()..];
            rest.split(';').next().unwrap_or(rest).to_owned()
        }
        _ => value.to_owned(),
    }
}

fn add(entries: &mut Vec<Entry>, kind: &'static str, value: String) {
    if !value.is_empty() && !entries.iter().any(|e| e.value == value) {
        entries.push(Entry { kind, value });
    }
}

fn joined(parts: &[String], with: &str) -> String {
    let parts: Vec<&str> = parts
        .iter()
        .map(String::as_str)
        .filter(|p| !p.is_empty())
        .collect();
    parts.join(with)
}

fn person(card: &[Property]) -> Option<Person> {
    let mut p = Person::default();
    let mut structured = String::new();
    let mut notes = Vec::new();
    // What the address book has no place for goes to the note.
    let mut more = Vec::new();
    for property in card {
        let line = property.line();
        if line.is_empty() {
            continue;
        }
        match property.name.as_str() {
            "FN" if p.name.is_empty() => p.name = line,
            "N" => {
                let n = property.parts();
                let at = |i: usize| n.get(i).cloned().unwrap_or_default();
                structured = joined(&[at(3), at(1), at(2), at(0), at(4)], " ");
            }
            "TEL" => add(&mut p.phones, phone_kind(property), bare(&line, "tel:")),
            "EMAIL" => add(&mut p.emails, email_kind(property), bare(&line, "mailto:")),
            "ORG" if p.organization.is_empty() => {
                p.organization = property.parts().into_iter().next().unwrap_or_default();
            }
            "NOTE" => notes.push(
                unescape(&property.value)
                    .replace('\r', "")
                    .trim()
                    .to_owned(),
            ),
            "TITLE" => more.push(format!("Job title: {line}")),
            "ADR" => {
                let address = joined(&property.parts(), ", ");
                if !address.is_empty() {
                    more.push(format!("Address: {address}"));
                }
            }
            "BDAY" => more.push(format!("Birthday: {line}")),
            "URL" => more.push(format!("Website: {line}")),
            _ => {}
        }
    }
    // Some phones write a name in N alone, or a number for one.
    if p.name.is_empty() {
        p.name = structured;
    }
    for name in [
        &p.organization,
        p.emails.first().map_or(&p.organization, |e| &e.value),
        p.phones.first().map_or(&p.organization, |e| &e.value),
    ] {
        if p.name.is_empty() {
            p.name.clone_from(name);
        }
    }
    notes.append(&mut more);
    p.note = notes.join("\n");
    (!p.name.is_empty()).then_some(p)
}

fn people(text: &str) -> Vec<Person> {
    let mut people = Vec::new();
    let mut card: Option<Vec<Property>> = None;
    for line in unfold(text) {
        if starts_card(&line) {
            card = Some(Vec::new());
        } else if line.trim().eq_ignore_ascii_case("END:VCARD") {
            people.extend(card.take().and_then(|c| person(&c)));
        } else if let (Some(card), Some(property)) = (&mut card, Property::parse(&line)) {
            card.push(property);
        }
    }
    people
}

#[interface(name = "org.sableos.Contacts1")]
impl Contacts {
    /// The contact files in the owner's folders.
    async fn files(&self) -> fdo::Result<String> {
        service::used();
        let listed = blocking::unblock(|| list(&folders())).await;
        serde_json::to_string(&listed).map_err(failed)
    }

    /// The people in one.
    async fn read(&self, path: String) -> fdo::Result<String> {
        service::used();
        let people = blocking::unblock(move || {
            let mut folders = folders();
            folders.extend(shared());
            read(&allowed(&path, &folders)?).map(|text| people(&text))
        })
        .await
        .map_err(failed)?;
        serde_json::to_string(&people).map_err(failed)
    }
}

pub async fn serve() -> Result<(), Fault> {
    service::serve("Contacts", Contacts).await
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    fn numbers(p: &Person) -> Vec<(&str, &str)> {
        p.phones.iter().map(|e| (e.kind, &*e.value)).collect()
    }

    #[test]
    fn version_3_from_an_iphone_or_google() {
        let found = people(
            "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Chen;Maya;;Dr.;\r\nFN:Dr. Maya\r\n  Chen\r\n\
             ORG:Acme\\, Inc.;Sales;\r\nTITLE:Buyer\r\n\
             item1.TEL;type=pref:+1 415 555 0142\r\nitem1.X-ABLabel:_$!<Other>!$_\r\n\
             TEL;type=IPHONE;type=CELL;type=VOICE:(415) 555-0100\r\n\
             TEL;type=WORK;type=FAX:415 555 0199\r\n\
             EMAIL;type=INTERNET;type=HOME:maya@example.com\r\n\
             ADR;type=HOME:;;1 Main St;Springfield;IL;62701;USA\r\n\
             BDAY:1990-04-02\r\nNOTE:Met in May\\nLikes tea\r\n\
             PHOTO;ENCODING=b;TYPE=JPEG:/9j/4AAQ\r\n SkZJRg==\r\nEND:VCARD\r\n",
        );
        assert_eq!(found.len(), 1);
        let p = &found[0];
        assert_eq!(p.name, "Dr. Maya Chen");
        assert_eq!(p.organization, "Acme, Inc.");
        assert_eq!(
            numbers(p),
            [
                ("other", "+1 415 555 0142"),
                ("mobile", "(415) 555-0100"),
                ("fax", "415 555 0199"),
            ]
        );
        assert_eq!(p.emails[0].kind, "home");
        assert_eq!(
            p.note,
            "Met in May\nLikes tea\nJob title: Buyer\n\
             Address: 1 Main St, Springfield, IL, 62701, USA\nBirthday: 1990-04-02"
        );
    }

    #[test]
    fn version_2_1_from_an_old_phone() {
        let found = people(
            "BEGIN:VCARD\nVERSION:2.1\n\
             N;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:Roux;=C3=89mile;;;\n\
             TEL;CELL;PREF:0612345678\nTEL;HOME:0112345678\n\
             NOTE;ENCODING=QUOTED-PRINTABLE:one=0D=0Atwo and=\n three\nEND:VCARD\n\
             BEGIN:VCARD\nVERSION:2.1\nTEL;CELL:555 0100\nEND:VCARD\n",
        );
        assert_eq!(found[0].name, "Émile Roux");
        assert_eq!(
            numbers(&found[0]),
            [("mobile", "0612345678"), ("home", "0112345678")]
        );
        assert_eq!(found[0].note, "one\ntwo and three");
        assert_eq!(found[1].name, "555 0100");
    }

    #[test]
    fn version_4_and_what_is_not_a_person() {
        let found = people(
            "hello\nBEGIN:VCARD\nVERSION:4.0\nFN:Sam\\, Rivera\n\
             TEL;VALUE=uri;TYPE=\"voice,cell\":tel:+15550002;ext=5\n\
             EMAIL:MAILTO:sam@example.com\nEMAIL:sam@example.com\nEND:VCARD\n\
             BEGIN:VCARD\nVERSION:4.0\nEND:VCARD\nBEGIN:VCARD\nFN:Cut off\n",
        );
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].name, "Sam, Rivera");
        assert_eq!(numbers(&found[0]), [("mobile", "+15550002")]);
        assert_eq!(found[0].emails.len(), 1);
    }

    // A name with a line break would write properties of its own.
    #[test]
    fn a_name_stays_on_one_line() {
        let found = people("BEGIN:VCARD\nFN:Eve\\nTEL:900\nORG:A\\nB\nEND:VCARD\n");
        assert_eq!(found[0].name, "Eve TEL:900");
        assert_eq!(found[0].organization, "A B");
    }

    #[test]
    fn files_are_found_and_others_refused() {
        let dir = tempfile::tempdir().unwrap();
        let folders = [dir.path().join("Downloads")];
        let inside = folders[0].join("phone/All.VCF");
        fs::create_dir_all(inside.parent().unwrap()).unwrap();
        fs::write(&inside, "BEGIN:VCARD\nEND:VCARD\nBEGIN:VCARD\nEND:VCARD\n").unwrap();
        fs::write(folders[0].join("empty.vcf"), "").unwrap();
        let outside = dir.path().join("secret.vcf");
        fs::write(&outside, "BEGIN:VCARD\n").unwrap();
        let listed = list(&folders);
        assert_eq!(listed.len(), 1);
        assert_eq!(
            (&*listed[0].name, &*listed[0].folder, listed[0].people),
            ("All.VCF", "phone", 2)
        );
        assert!(allowed(inside.to_str().unwrap(), &folders).is_ok());
        assert!(allowed(outside.to_str().unwrap(), &folders).is_err());
        std::os::unix::fs::symlink(&outside, folders[0].join("link.vcf")).unwrap();
        assert!(allowed(folders[0].join("link.vcf").to_str().unwrap(), &folders).is_err());
    }
}
