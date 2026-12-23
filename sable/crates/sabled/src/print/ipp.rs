//! IPP/1.1 and 2.0 messages (RFC 8010), and a printer that takes documents
//! without a driver: what macOS, Windows and Linux ask of an IPP Everywhere
//! one. It prints on no paper; what it is sent is saved.

use std::io::{self, Read};

pub const PDF: &str = "application/pdf";
pub const PWG: &str = "image/pwg-raster";
pub const URF: &str = "image/urf";
pub const ANY: &str = "application/octet-stream";
const FORMATS: [&str; 4] = [PDF, PWG, URF, ANY];
pub const URF_SAYS: [&str; 6] = ["V1.4", "CP1", "PQ4", "RS300", "SRGB24", "W8"];
pub const MODEL: &str = "SableOS Print To Go";
/// Pages sent as pictures come at this resolution.
const DPI: i32 = 300;
/// Jobs a computer can still ask about.
const KEPT: usize = 20;
/// Collections in collections that are read.
const DEPTH: usize = 8;

const OPERATION: u8 = 1;
const JOB: u8 = 2;
const END: u8 = 3;
const PRINTER: u8 = 4;

mod tag {
    pub const NO_VALUE: u8 = 0x13;
    pub const INTEGER: u8 = 0x21;
    pub const BOOLEAN: u8 = 0x22;
    pub const ENUM: u8 = 0x23;
    pub const RESOLUTION: u8 = 0x32;
    pub const RANGE: u8 = 0x33;
    pub const COLLECTION: u8 = 0x34;
    pub const COLLECTION_END: u8 = 0x37;
    pub const TEXT: u8 = 0x41;
    pub const NAME: u8 = 0x42;
    pub const KEYWORD: u8 = 0x44;
    pub const URI: u8 = 0x45;
    pub const CHARSET: u8 = 0x47;
    pub const LANGUAGE: u8 = 0x48;
    pub const MIME: u8 = 0x49;
    pub const MEMBER: u8 = 0x4a;
}

pub mod status {
    pub const OK: u16 = 0;
    pub const BAD_REQUEST: u16 = 0x0400;
    pub const NOT_POSSIBLE: u16 = 0x0404;
    pub const NOT_FOUND: u16 = 0x0406;
    pub const FORMAT: u16 = 0x040a;
    pub const INTERNAL: u16 = 0x0500;
    pub const OPERATION: u16 = 0x0501;
    pub const VERSION: u16 = 0x0503;
}

mod op {
    pub const PRINT_JOB: u16 = 2;
    pub const VALIDATE_JOB: u16 = 4;
    pub const CREATE_JOB: u16 = 5;
    pub const SEND_DOCUMENT: u16 = 6;
    pub const CANCEL_JOB: u16 = 8;
    pub const GET_JOB_ATTRIBUTES: u16 = 9;
    pub const GET_JOBS: u16 = 0x0a;
    pub const GET_PRINTER_ATTRIBUTES: u16 = 0x0b;
    pub const CLOSE_JOB: u16 = 0x3b;
    pub const IDENTIFY_PRINTER: u16 = 0x3c;
    pub const ALL: [u16; 10] = [
        PRINT_JOB,
        VALIDATE_JOB,
        CREATE_JOB,
        SEND_DOCUMENT,
        CANCEL_JOB,
        GET_JOB_ATTRIBUTES,
        GET_JOBS,
        GET_PRINTER_ATTRIBUTES,
        CLOSE_JOB,
        IDENTIFY_PRINTER,
    ];
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum State {
    Processing = 5,
    Canceled = 7,
    Aborted = 8,
    Completed = 9,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Value {
    /// Everything but a collection, as it is on the wire.
    Plain(u8, Vec<u8>),
    Collection(Vec<Attribute>),
}

impl Value {
    fn int(tag: u8, n: i32) -> Self {
        Self::Plain(tag, n.to_be_bytes().to_vec())
    }

    fn text(&self) -> Option<&str> {
        match self {
            Self::Plain(0x40..=0x5f, bytes) => std::str::from_utf8(bytes).ok(),
            _ => None,
        }
    }

    fn number(&self) -> Option<i32> {
        match self {
            Self::Plain(tag::INTEGER | tag::ENUM, bytes) => {
                Some(i32::from_be_bytes(bytes.as_slice().try_into().ok()?))
            }
            _ => None,
        }
    }
}

pub type Attribute = (String, Vec<Value>);

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Message {
    pub version: u16,
    /// The operation asked for, or how it went.
    pub code: u16,
    pub id: i32,
    pub groups: Vec<(u8, Vec<Attribute>)>,
}

fn bad(what: &str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, what.to_owned())
}

fn bytes<const N: usize>(input: &mut impl Read) -> io::Result<[u8; N]> {
    let mut out = [0; N];
    input.read_exact(&mut out)?;
    Ok(out)
}

fn field(input: &mut impl Read) -> io::Result<Vec<u8>> {
    let mut out = vec![0; usize::from(u16::from_be_bytes(bytes(input)?))];
    input.read_exact(&mut out)?;
    Ok(out)
}

/// A tag's name and value.
fn entry(input: &mut impl Read) -> io::Result<(String, Vec<u8>)> {
    let name = String::from_utf8(field(input)?).map_err(|e| bad(&e.to_string()))?;
    Ok((name, field(input)?))
}

fn add(attributes: &mut Vec<Attribute>, name: String, value: Value) {
    match attributes.last_mut() {
        Some((_, values)) if name.is_empty() => values.push(value),
        _ => attributes.push((name, vec![value])),
    }
}

fn collection(input: &mut impl Read, depth: usize) -> io::Result<Value> {
    if depth > DEPTH {
        return Err(bad("collections too deep"));
    }
    let mut members: Vec<Attribute> = Vec::new();
    loop {
        let [tag] = bytes(input)?;
        let (_, value) = entry(input)?;
        match tag {
            tag::COLLECTION_END => return Ok(Value::Collection(members)),
            tag::MEMBER => {
                let name = String::from_utf8(value).map_err(|e| bad(&e.to_string()))?;
                members.push((name, Vec::new()));
            }
            tag => {
                let value = if tag == tag::COLLECTION {
                    collection(input, depth + 1)?
                } else {
                    Value::Plain(tag, value)
                };
                let (_, values) = members
                    .last_mut()
                    .ok_or_else(|| bad("a member without a name"))?;
                values.push(value);
            }
        }
    }
}

impl Message {
    /// Reads a message and stops where it ends, before the document that
    /// comes with some.
    pub fn read(input: &mut impl Read) -> io::Result<Self> {
        let version = u16::from_be_bytes(bytes(input)?);
        let code = u16::from_be_bytes(bytes(input)?);
        let id = i32::from_be_bytes(bytes(input)?);
        let mut groups: Vec<(u8, Vec<Attribute>)> = Vec::new();
        loop {
            let [tag] = bytes(input)?;
            match (tag, groups.last_mut()) {
                (END, _) => break,
                (1..=0x0f, _) => groups.push((tag, Vec::new())),
                (_, Some((_, attributes))) if tag > 0x0f => {
                    let (name, value) = entry(input)?;
                    let value = if tag == tag::COLLECTION {
                        collection(input, 0)?
                    } else {
                        Value::Plain(tag, value)
                    };
                    add(attributes, name, value);
                }
                _ => return Err(bad("an attribute outside a group")),
            }
        }
        Ok(Self {
            version,
            code,
            id,
            groups,
        })
    }

    pub fn to_bytes(&self) -> Vec<u8> {
        let mut out = Vec::new();
        out.extend(self.version.to_be_bytes());
        out.extend(self.code.to_be_bytes());
        out.extend(self.id.to_be_bytes());
        for (tag, attributes) in &self.groups {
            out.push(*tag);
            for (name, values) in attributes {
                for (i, value) in values.iter().enumerate() {
                    write(&mut out, if i == 0 { name } else { "" }, value);
                }
            }
        }
        out.push(END);
        out
    }

    fn values(&self, group: u8, name: &str) -> &[Value] {
        self.groups
            .iter()
            .find(|(tag, _)| *tag == group)
            .and_then(|(_, attributes)| attributes.iter().find(|(n, _)| n == name))
            .map_or(&[], |(_, values)| values)
    }

    fn text(&self, name: &str) -> Option<&str> {
        self.values(OPERATION, name).first()?.text()
    }

    /// The names under `requested-attributes`.
    fn asked(&self) -> Vec<&str> {
        self.values(OPERATION, "requested-attributes")
            .iter()
            .filter_map(Value::text)
            .collect()
    }

    /// RFC 8011 4.1.4: the charset, the language, then what it is about.
    fn well_formed(&self) -> bool {
        self.id > 0
            && self.groups.first().is_some_and(|(tag, attributes)| {
                let named = |i: usize, name| {
                    attributes
                        .get(i)
                        .is_some_and(|(n, _): &Attribute| n == name)
                };
                *tag == OPERATION
                    && named(0, "attributes-charset")
                    && named(1, "attributes-natural-language")
                    && attributes
                        .iter()
                        .any(|(n, _)| n == "printer-uri" || n == "job-uri")
            })
    }
}

fn write(out: &mut Vec<u8>, name: &str, value: &Value) {
    let mut put = |tag: u8, name: &str, value: &[u8]| {
        out.push(tag);
        for part in [name.as_bytes(), value] {
            // Nothing here is longer than a line.
            let part = &part[..part.len().min(usize::from(u16::MAX))];
            out.extend(u16::try_from(part.len()).unwrap_or(u16::MAX).to_be_bytes());
            out.extend(part);
        }
    };
    match value {
        Value::Plain(tag, bytes) => put(*tag, name, bytes),
        Value::Collection(members) => {
            put(tag::COLLECTION, name, &[]);
            for (member, values) in members {
                write(
                    out,
                    "",
                    &Value::Plain(tag::MEMBER, member.as_bytes().to_vec()),
                );
                for value in values {
                    write(out, "", value);
                }
            }
            write(out, "", &Value::Plain(tag::COLLECTION_END, Vec::new()));
        }
    }
}

fn texts(tag: u8, name: &str, values: &[&str]) -> Attribute {
    let values = values
        .iter()
        .map(|v| Value::Plain(tag, v.as_bytes().to_vec()));
    (name.into(), values.collect())
}

fn ints(tag: u8, name: &str, values: &[i32]) -> Attribute {
    (
        name.into(),
        values.iter().map(|n| Value::int(tag, *n)).collect(),
    )
}

fn yes(name: &str, value: bool) -> Attribute {
    (
        name.into(),
        vec![Value::Plain(tag::BOOLEAN, vec![u8::from(value)])],
    )
}

fn dots(name: &str) -> Attribute {
    let mut bytes = [DPI.to_be_bytes(), DPI.to_be_bytes()].concat();
    bytes.push(3); // per inch
    (name.into(), vec![Value::Plain(tag::RESOLUTION, bytes)])
}

/// Paper, in hundredths of a millimetre.
const PAPER: [(&str, i32, i32); 3] = [
    ("iso_a4_210x297mm", 21000, 29700),
    ("na_letter_8.5x11in", 21590, 27940),
    ("na_legal_8.5x14in", 21590, 35560),
];
const MARGINS: [&str; 4] = [
    "media-top-margin",
    "media-bottom-margin",
    "media-left-margin",
    "media-right-margin",
];

fn size((_, width, height): (&str, i32, i32)) -> Value {
    Value::Collection(vec![
        ints(tag::INTEGER, "x-dimension", &[width]),
        ints(tag::INTEGER, "y-dimension", &[height]),
    ])
}

fn paper(of: (&str, i32, i32)) -> Value {
    let mut members = vec![("media-size".to_owned(), vec![size(of)])];
    members.extend(MARGINS.map(|m| ints(tag::INTEGER, m, &[0])));
    Value::Collection(members)
}

#[derive(Clone, Debug)]
struct Job {
    id: i32,
    name: String,
    user: String,
    state: State,
    /// Seconds the printer had been on.
    made: i32,
    ended: Option<i32>,
}

pub struct Printer {
    pub name: String,
    /// `ipp://address:port/ipp/print`
    pub uri: String,
    /// `urn:uuid:…`
    pub uuid: String,
    jobs: Vec<Job>,
}

impl Printer {
    pub fn new(name: String, uri: String, uuid: String) -> Self {
        Self {
            name,
            uri,
            uuid,
            jobs: Vec::new(),
        }
    }

    /// The answer to `request`. `save` takes the document that follows one
    /// that prints, under the job's name and in the format it says to have.
    pub fn answer(
        &mut self,
        request: &Message,
        up: i32,
        save: &mut dyn FnMut(&str, &str) -> bool,
    ) -> Message {
        let done = |code| (code, Vec::new());
        let (code, groups) = if !matches!(request.version >> 8, 1 | 2) {
            done(status::VERSION)
        } else if !request.well_formed() {
            done(status::BAD_REQUEST)
        } else {
            let format = request.text("document-format").unwrap_or(PDF).to_owned();
            let known = FORMATS.contains(&format.as_str());
            match request.code {
                op::GET_PRINTER_ATTRIBUTES => {
                    let asked = request.asked();
                    let all = asked.is_empty()
                        || asked.iter().any(|a| {
                            [
                                "all",
                                "printer-description",
                                "job-template",
                                "media-col-database",
                            ]
                            .contains(a)
                        });
                    let mut said = self.says(up);
                    said.retain(|(name, _)| all || asked.contains(&name.as_str()));
                    (status::OK, vec![(PRINTER, said)])
                }
                op::VALIDATE_JOB | op::PRINT_JOB | op::SEND_DOCUMENT if !known => {
                    done(status::FORMAT)
                }
                op::VALIDATE_JOB | op::IDENTIFY_PRINTER => done(status::OK),
                op::CREATE_JOB => {
                    let at = self.make(request, up);
                    (status::OK, vec![self.job(at, up)])
                }
                op::PRINT_JOB => {
                    let at = self.make(request, up);
                    self.finish(at, &format, up, save)
                }
                op::SEND_DOCUMENT => match self.find(request) {
                    None => done(status::NOT_FOUND),
                    Some(_) if request.values(OPERATION, "last-document").is_empty() => {
                        done(status::BAD_REQUEST)
                    }
                    // Each job is one document.
                    Some(at) if self.jobs[at].state != State::Processing => {
                        done(status::NOT_POSSIBLE)
                    }
                    Some(at) => self.finish(at, &format, up, save),
                },
                op::CANCEL_JOB => match self.find(request) {
                    None => done(status::NOT_FOUND),
                    Some(at) if self.jobs[at].state != State::Processing => {
                        done(status::NOT_POSSIBLE)
                    }
                    Some(at) => {
                        self.jobs[at].state = State::Canceled;
                        self.jobs[at].ended = Some(up);
                        done(status::OK)
                    }
                },
                op::CLOSE_JOB | op::GET_JOB_ATTRIBUTES => match self.find(request) {
                    None => done(status::NOT_FOUND),
                    Some(_) if request.code == op::CLOSE_JOB => done(status::OK),
                    Some(at) => (status::OK, vec![self.job(at, up)]),
                },
                op::GET_JOBS => (status::OK, self.list(request, up)),
                _ => done(status::OPERATION),
            }
        };
        let head = vec![
            texts(tag::CHARSET, "attributes-charset", &["utf-8"]),
            texts(tag::LANGUAGE, "attributes-natural-language", &["en"]),
        ];
        Message {
            version: request.version,
            code,
            id: request.id,
            groups: std::iter::once((OPERATION, head)).chain(groups).collect(),
        }
    }

    fn make(&mut self, request: &Message, up: i32) -> usize {
        let name = request
            .text("job-name")
            .or_else(|| request.text("document-name"));
        if self.jobs.len() == KEPT {
            self.jobs.remove(0);
        }
        self.jobs.push(Job {
            id: self.jobs.last().map_or(1, |j| j.id + 1),
            name: name.unwrap_or("Print").to_owned(),
            user: request
                .text("requesting-user-name")
                .unwrap_or("anonymous")
                .to_owned(),
            state: State::Processing,
            made: up,
            ended: None,
        });
        self.jobs.len() - 1
    }

    fn find(&self, request: &Message) -> Option<usize> {
        let id = request
            .values(OPERATION, "job-id")
            .first()
            .and_then(Value::number)
            .or_else(|| request.text("job-uri")?.rsplit('/').next()?.parse().ok())?;
        self.jobs.iter().position(|j| j.id == id)
    }

    fn finish(
        &mut self,
        at: usize,
        format: &str,
        up: i32,
        save: &mut dyn FnMut(&str, &str) -> bool,
    ) -> (u16, Vec<(u8, Vec<Attribute>)>) {
        let saved = save(&self.jobs[at].name, format);
        self.jobs[at].state = if saved {
            State::Completed
        } else {
            State::Aborted
        };
        self.jobs[at].ended = Some(up);
        let code = if saved { status::OK } else { status::INTERNAL };
        (code, vec![self.job(at, up)])
    }

    /// RFC 8011 4.2.6: those that are not done unless asked, the newest
    /// first, with only their id and address unless asked.
    fn list(&self, request: &Message, up: i32) -> Vec<(u8, Vec<Attribute>)> {
        let ended = request.text("which-jobs") == Some("completed");
        let mut asked = request.asked();
        if asked.is_empty() {
            asked = vec!["job-id", "job-uri"];
        }
        let all = asked.iter().any(|a| ["all", "job-description"].contains(a));
        (0..self.jobs.len())
            .rev()
            .filter(|at| (self.jobs[*at].state != State::Processing) == ended)
            .map(|at| {
                let (tag, mut said) = self.job(at, up);
                said.retain(|(name, _)| all || asked.contains(&name.as_str()));
                (tag, said)
            })
            .collect()
    }

    fn job(&self, at: usize, up: i32) -> (u8, Vec<Attribute>) {
        let job = &self.jobs[at];
        let reason = match job.state {
            State::Processing => "none",
            State::Canceled => "job-canceled-by-user",
            State::Aborted => "aborted-by-system",
            State::Completed => "job-completed-successfully",
        };
        let ended = job.ended.map_or_else(
            || {
                (
                    "time-at-completed".to_owned(),
                    vec![Value::Plain(tag::NO_VALUE, Vec::new())],
                )
            },
            |t| ints(tag::INTEGER, "time-at-completed", &[t]),
        );
        (
            JOB,
            vec![
                ints(tag::INTEGER, "job-id", &[job.id]),
                texts(tag::URI, "job-uri", &[&format!("{}/{}", self.uri, job.id)]),
                texts(tag::URI, "job-printer-uri", &[&self.uri]),
                texts(tag::NAME, "job-name", &[&job.name]),
                ints(tag::ENUM, "job-state", &[job.state as i32]),
                texts(tag::KEYWORD, "job-state-reasons", &[reason]),
                texts(tag::NAME, "job-originating-user-name", &[&job.user]),
                ints(tag::INTEGER, "time-at-creation", &[job.made]),
                ints(tag::INTEGER, "time-at-processing", &[job.made]),
                ended,
                ints(tag::INTEGER, "job-printer-up-time", &[up]),
            ],
        )
    }

    /// What the printer is and can do.
    #[allow(clippy::too_many_lines, reason = "one list of what the printer can do")]
    fn says(&self, up: i32) -> Vec<Attribute> {
        let word = |name, value: &str| texts(tag::KEYWORD, name, &[value]);
        let page = self.uri.replacen("ipp://", "http://", 1);
        let page = page.split("/ipp").next().unwrap_or_default();
        let sizes = PAPER.map(|p| p.0);
        let mut said = vec![
            texts(tag::URI, "printer-uri-supported", &[&self.uri]),
            word("uri-security-supported", "none"),
            word("uri-authentication-supported", "none"),
            texts(tag::NAME, "printer-name", &[&self.name]),
            texts(tag::TEXT, "printer-info", &[&self.name]),
            texts(tag::TEXT, "printer-location", &[""]),
            texts(tag::URI, "printer-more-info", &[page]),
            texts(tag::TEXT, "printer-make-and-model", &[MODEL]),
            texts(
                tag::TEXT,
                "printer-device-id",
                &["MFG:SableOS;MDL:Print To Go;CMD:PDF,PWGRaster,URF;CLS:PRINTER;"],
            ),
            texts(tag::URI, "printer-uuid", &[&self.uuid]),
            word("printer-kind", "document"),
            ints(tag::ENUM, "printer-state", &[3]),
            word("printer-state-reasons", "none"),
            yes("printer-is-accepting-jobs", true),
            ints(tag::INTEGER, "printer-up-time", &[up]),
            ints(tag::INTEGER, "queued-job-count", &[0]),
            ints(tag::INTEGER, "pages-per-minute", &[60]),
            ints(tag::INTEGER, "pages-per-minute-color", &[60]),
            texts(tag::KEYWORD, "ipp-versions-supported", &["1.1", "2.0"]),
            ints(tag::ENUM, "operations-supported", &op::ALL.map(i32::from)),
            texts(tag::CHARSET, "charset-configured", &["utf-8"]),
            texts(tag::CHARSET, "charset-supported", &["utf-8"]),
            texts(tag::LANGUAGE, "natural-language-configured", &["en"]),
            texts(
                tag::LANGUAGE,
                "generated-natural-language-supported",
                &["en"],
            ),
            texts(tag::MIME, "document-format-default", &[PDF]),
            texts(tag::MIME, "document-format-supported", &FORMATS),
            word("pdl-override-supported", "attempted"),
            word("compression-supported", "none"),
            word("identify-actions-supported", "display"),
            texts(
                tag::KEYWORD,
                "which-jobs-supported",
                &["completed", "not-completed"],
            ),
            word(
                "multiple-document-handling-supported",
                "separate-documents-uncollated-copies",
            ),
        ];
        // The paper.
        said.extend([
            texts(tag::KEYWORD, "media-supported", &sizes),
            word("media-default", sizes[0]),
            texts(tag::KEYWORD, "media-ready", &sizes),
            ("media-col-default".into(), vec![paper(PAPER[0])]),
            ("media-size-supported".into(), PAPER.map(size).into()),
            ("media-col-database".into(), PAPER.map(paper).into()),
            ("media-col-ready".into(), PAPER.map(paper).into()),
            texts(
                tag::KEYWORD,
                "media-col-supported",
                &[&["media-size"], &MARGINS[..]].concat(),
            ),
            word("media-source-supported", "auto"),
            word("media-type-supported", "stationery"),
        ]);
        said.extend(MARGINS.map(|m| ints(tag::INTEGER, &format!("{m}-supported"), &[0])));
        // What a print dialog offers.
        said.extend([
            yes("color-supported", true),
            texts(
                tag::KEYWORD,
                "print-color-mode-supported",
                &["color", "monochrome"],
            ),
            word("print-color-mode-default", "color"),
            word("sides-supported", "one-sided"),
            word("sides-default", "one-sided"),
            (
                "copies-supported".into(),
                vec![Value::Plain(tag::RANGE, vec![0, 0, 0, 1, 0, 0, 0, 1])],
            ),
            ints(tag::INTEGER, "copies-default", &[1]),
            yes("page-ranges-supported", false),
            word("output-bin-supported", "face-up"),
            word("output-bin-default", "face-up"),
            ints(tag::ENUM, "orientation-requested-supported", &[3, 4]),
            ints(tag::ENUM, "orientation-requested-default", &[3]),
            ints(tag::ENUM, "print-quality-supported", &[4]),
            ints(tag::ENUM, "print-quality-default", &[4]),
            dots("printer-resolution-supported"),
            dots("printer-resolution-default"),
            dots("pwg-raster-document-resolution-supported"),
            texts(
                tag::KEYWORD,
                "pwg-raster-document-type-supported",
                &["sgray_8", "srgb_8"],
            ),
            word("pwg-raster-document-sheet-back", "normal"),
            texts(tag::KEYWORD, "urf-supported", &URF_SAYS),
            ints(tag::ENUM, "finishings-supported", &[3]),
            ints(tag::ENUM, "finishings-default", &[3]),
            word("job-hold-until-supported", "no-hold"),
            word("job-hold-until-default", "no-hold"),
            texts(tag::NAME, "job-sheets-supported", &["none"]),
            texts(tag::NAME, "job-sheets-default", &["none"]),
        ]);
        said
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
pub mod tests {
    use super::*;

    pub fn request(code: u16, more: Vec<Attribute>) -> Message {
        let mut attributes = vec![
            texts(tag::CHARSET, "attributes-charset", &["utf-8"]),
            texts(tag::LANGUAGE, "attributes-natural-language", &["en"]),
            texts(
                tag::URI,
                "printer-uri",
                &["ipp://192.168.1.5:8631/ipp/print"],
            ),
        ];
        attributes.extend(more);
        Message {
            version: 0x0200,
            code,
            id: 7,
            groups: vec![(OPERATION, attributes)],
        }
    }

    fn printer() -> Printer {
        Printer::new(
            "Phone".into(),
            "ipp://192.168.1.5:8631/ipp/print".into(),
            "urn:uuid:1234".into(),
        )
    }

    fn state(message: &Message) -> Option<i32> {
        message.values(JOB, "job-state").first()?.number()
    }

    #[test]
    fn messages_are_read_as_written_and_leave_the_document() {
        let said = printer().answer(
            &request(op::GET_PRINTER_ATTRIBUTES, vec![]),
            5,
            &mut |_, _| false,
        );
        let mut wire = said.to_bytes();
        wire.extend(b"%PDF-1.7");
        let mut input = wire.as_slice();
        assert_eq!(Message::read(&mut input).unwrap(), said);
        assert_eq!(input, b"%PDF-1.7");
        let papers = said.values(PRINTER, "media-col-database");
        assert_eq!(papers.len(), 3);
        // Cut anywhere, it is refused and nothing worse.
        for end in 0..wire.len() - 8 {
            assert!(Message::read(&mut &wire[..end]).is_err());
        }
    }

    #[test]
    fn answers_what_computers_ask_before_they_print() {
        let mut p = printer();
        let one = request(
            op::GET_PRINTER_ATTRIBUTES,
            vec![texts(
                tag::KEYWORD,
                "requested-attributes",
                &["printer-up-time"],
            )],
        );
        let said = p.answer(&one, 42, &mut |_, _| false);
        assert_eq!(
            (said.code, said.id, said.groups[1].1.len()),
            (status::OK, 7, 1)
        );
        assert_eq!(
            said.values(PRINTER, "printer-up-time")[0].number(),
            Some(42)
        );
        let mut code = |r: &Message| p.answer(r, 1, &mut |_, _| false).code;
        let format = |f| vec![texts(tag::MIME, "document-format", &[f])];
        assert_eq!(
            code(&request(op::VALIDATE_JOB, format("image/jpeg"))),
            status::FORMAT
        );
        assert_eq!(code(&request(op::VALIDATE_JOB, format(URF))), status::OK);
        assert_eq!(code(&request(0x10, vec![])), status::OPERATION);
        let mut old = request(op::VALIDATE_JOB, vec![]);
        old.version = 0x0300;
        assert_eq!(code(&old), status::VERSION);
        let mut none = request(op::VALIDATE_JOB, vec![]);
        none.groups.clear();
        assert_eq!(code(&none), status::BAD_REQUEST);
    }

    #[test]
    fn a_job_is_saved_and_told_of() {
        let mut p = printer();
        let print = request(
            op::PRINT_JOB,
            vec![texts(tag::NAME, "job-name", &["Boarding pass"])],
        );
        let mut seen = Vec::new();
        let said = p.answer(&print, 3, &mut |name, format| {
            seen.push((name.to_owned(), format.to_owned()));
            true
        });
        assert_eq!(seen, [("Boarding pass".into(), PDF.into())]);
        assert_eq!((said.code, state(&said)), (status::OK, Some(9)));
        let said = p.answer(&print, 3, &mut |_, _| false);
        assert_eq!((said.code, state(&said)), (status::INTERNAL, Some(8)));
        let jobs = |p: &mut Printer, more| {
            p.answer(&request(op::GET_JOBS, more), 4, &mut |_, _| false)
                .groups
                .len()
                - 1
        };
        assert_eq!(jobs(&mut p, vec![]), 0);
        assert_eq!(
            jobs(
                &mut p,
                vec![texts(tag::KEYWORD, "which-jobs", &["completed"])]
            ),
            2
        );
    }

    #[test]
    fn a_job_can_be_made_first_and_sent_after() {
        let mut p = printer();
        let made = p.answer(&request(op::CREATE_JOB, vec![]), 1, &mut |_, _| false);
        let id = made.values(JOB, "job-id")[0].number().unwrap();
        let id = ints(tag::INTEGER, "job-id", &[id]);
        let send = |more: Vec<Attribute>| request(op::SEND_DOCUMENT, more);
        let mut code = |r: Message| p.answer(&r, 1, &mut |_, _| true).code;
        assert_eq!(code(send(vec![id.clone()])), status::BAD_REQUEST);
        assert_eq!(
            code(send(vec![id.clone(), yes("last-document", true)])),
            status::OK
        );
        assert_eq!(
            code(send(vec![id.clone(), yes("last-document", true)])),
            status::NOT_POSSIBLE
        );
        assert_eq!(
            code(request(op::CANCEL_JOB, vec![id])),
            status::NOT_POSSIBLE
        );
        assert_eq!(
            code(send(vec![ints(tag::INTEGER, "job-id", &[99])])),
            status::NOT_FOUND
        );
    }
}
