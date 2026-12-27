//! The messages a phone and a carrier's MMS centre exchange (OMA MMS
//! Encapsulation 1.2 over WAP-230 WSP), as far as sending and fetching a
//! picture message takes.

/// `X-Mms-Message-Type`.
const SEND_REQ: u8 = 0x80;
const SEND_CONF: u8 = 0x81;
const NOTIFICATION_IND: u8 = 0x82;
const NOTIFYRESP_IND: u8 = 0x83;
const RETRIEVE_CONF: u8 = 0x84;

const CONTENT_LOCATION: u8 = 0x83;
const CONTENT_TYPE: u8 = 0x84;
const FROM: u8 = 0x89;
const MESSAGE_CLASS: u8 = 0x8A;
const MESSAGE_TYPE: u8 = 0x8C;
const MMS_VERSION: u8 = 0x8D;
const PRIORITY: u8 = 0x8F;
const DELIVERY_REPORT: u8 = 0x86;
const READ_REPORT: u8 = 0x90;
const RESPONSE_STATUS: u8 = 0x92;
const STATUS: u8 = 0x95;
const TO: u8 = 0x97;
const TRANSACTION_ID: u8 = 0x98;
const RETRIEVE_STATUS: u8 = 0x99;
const VERSION_1_2: u8 = 0x92;
const OK: u8 = 0x80;
const NO: u8 = 0x81;
const RETRIEVED: u8 = 0x81;
/// The first of the statuses that no further try changes.
const PERMANENT: u8 = 0xE0;

/// The types WSP gives a number, as far as messages have them.
const TYPES: &[(u8, &str)] = &[
    (0x02, "text/html"),
    (0x03, "text/plain"),
    (0x06, "text/x-vcalendar"),
    (0x07, "text/x-vcard"),
    (0x0C, "multipart/mixed"),
    (0x0F, "multipart/alternative"),
    (0x1D, "image/gif"),
    (0x1E, "image/jpeg"),
    (0x1F, "image/tiff"),
    (0x20, "image/png"),
    (0x21, "image/vnd.wap.wbmp"),
    (0x22, "application/vnd.wap.multipart.*"),
    (0x23, "application/vnd.wap.multipart.mixed"),
    (0x26, "application/vnd.wap.multipart.alternative"),
    (0x33, "application/vnd.wap.multipart.related"),
    (0x3E, "application/vnd.wap.mms-message"),
];

/// A header's value, by WSP's rule for ones that aren't known.
enum Field<'a> {
    Octet(u8),
    Text(&'a [u8]),
    Data(&'a [u8]),
}

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn byte(&mut self) -> Option<u8> {
        let (first, rest) = self.0.split_first()?;
        self.0 = rest;
        Some(*first)
    }

    fn take(&mut self, length: usize) -> Option<&'a [u8]> {
        let (taken, rest) = self.0.split_at_checked(length)?;
        self.0 = rest;
        Some(taken)
    }

    fn uintvar(&mut self) -> Option<usize> {
        let mut value: usize = 0;
        for _ in 0..5 {
            let byte = self.byte()?;
            value = value.checked_mul(128)? | usize::from(byte & 0x7F);
            if byte & 0x80 == 0 {
                return Some(value);
            }
        }
        None
    }

    /// Up to the next zero, without it.
    fn text(&mut self) -> Option<&'a [u8]> {
        let end = self.0.iter().position(|b| *b == 0)?;
        let text = self.take(end)?;
        self.byte()?;
        // A quote before a text that starts with a byte over 127, or a string.
        Some(match text.split_first() {
            Some((0x7F | b'"', rest)) => rest,
            _ => text,
        })
    }

    fn field(&mut self) -> Option<Field<'a>> {
        let first = *self.0.first()?;
        Some(match first {
            0x80.. => Field::Octet(self.byte()?),
            0..=30 => {
                self.byte()?;
                Field::Data(self.take(usize::from(first))?)
            }
            31 => {
                self.byte()?;
                let length = self.uintvar()?;
                Field::Data(self.take(length)?)
            }
            _ => Field::Text(self.text()?),
        })
    }
}

fn lossy(text: &[u8]) -> String {
    String::from_utf8_lossy(text).into_owned()
}

/// Text in a character set, by its MIB number.
fn decode(charset: usize, text: &[u8]) -> String {
    let wide = |of: fn([u8; 2]) -> u16| {
        let units: Vec<u16> = text
            .chunks_exact(2)
            .map(|pair| of([pair[0], pair[1]]))
            .collect();
        String::from_utf16_lossy(&units)
            .trim_start_matches('\u{FEFF}')
            .to_owned()
    };
    match charset {
        4 => text.iter().map(|b| char::from(*b)).collect(),
        1000 | 1013 => wide(u16::from_be_bytes),
        1014 => wide(u16::from_le_bytes),
        1015 if text.starts_with(&[0xFF, 0xFE]) => wide(u16::from_le_bytes),
        1015 => wide(u16::from_be_bytes),
        _ => lossy(text),
    }
}

/// A number of WSP's in the shape `field` gave it.
fn number(field: &Field<'_>) -> Option<usize> {
    match field {
        Field::Octet(b) => Some(usize::from(b & 0x7F)),
        Field::Data(bytes) if bytes.len() <= 4 => {
            Some(bytes.iter().fold(0, |n, b| n << 8 | usize::from(*b)))
        }
        _ => None,
    }
}

/// A text that may say its character set.
fn encoded(field: &Field<'_>) -> Option<String> {
    match field {
        Field::Text(text) => Some(lossy(text)),
        Field::Data(data) => {
            let mut data = Reader(data);
            let charset = number(&data.field()?)?;
            let text = data.0.strip_suffix(&[0]).unwrap_or(data.0);
            let text = text.strip_prefix(&[0x7F]).unwrap_or(text);
            Some(decode(charset, text))
        }
        Field::Octet(_) => None,
    }
}

/// An address without the kind behind it, `+15550100/TYPE=PLMN`.
fn address(text: &str) -> String {
    text.split_once("/TYPE=")
        .map_or(text, |(address, _)| address)
        .trim()
        .to_owned()
}

#[derive(Default)]
struct ContentType {
    media: String,
    charset: Option<usize>,
    name: String,
}

fn media(field: &Field<'_>) -> String {
    match field {
        Field::Text(text) => lossy(text).to_ascii_lowercase(),
        Field::Octet(b) => TYPES
            .iter()
            .find(|(n, _)| *n == b & 0x7F)
            .map_or("application/octet-stream", |(_, name)| name)
            .to_owned(),
        Field::Data(_) => "application/octet-stream".to_owned(),
    }
}

fn content_type(field: &Field<'_>) -> Option<ContentType> {
    let Field::Data(data) = field else {
        return Some(ContentType {
            media: media(field),
            ..ContentType::default()
        });
    };
    let mut data = Reader(data);
    let mut found = ContentType {
        media: media(&data.field()?),
        ..ContentType::default()
    };
    // What can't be read of the parameters is done without.
    while let Some(key) = data.field() {
        let Some(value) = data.field() else { break };
        let named = match key {
            Field::Text(key) => lossy(key).to_ascii_lowercase(),
            Field::Octet(0x81) => "charset".to_owned(),
            Field::Octet(0x85 | 0x86 | 0x97 | 0x98) => "name".to_owned(),
            _ => String::new(),
        };
        match named.as_str() {
            "charset" => found.charset = number(&value),
            "name" | "filename" => found.name = encoded(&value).unwrap_or_default(),
            _ => {}
        }
    }
    Some(found)
}

/// The headers this module reads, of any of the messages.
#[derive(Default)]
struct Headers {
    kind: u8,
    transaction: String,
    location: String,
    from: String,
    response: Option<u8>,
    retrieve: Option<u8>,
    content: Option<ContentType>,
}

/// The headers, and the body where there is one.
fn headers(pdu: &[u8]) -> Option<(Headers, &[u8])> {
    let mut reader = Reader(pdu);
    let mut found = Headers::default();
    while let Some(&first) = reader.0.first() {
        if first < 0x80 {
            // A header with its name written out.
            reader.text()?;
            reader.text()?;
            continue;
        }
        reader.byte()?;
        let value = reader.field()?;
        match (first, &value) {
            (MESSAGE_TYPE, Field::Octet(kind)) => found.kind = *kind,
            (TRANSACTION_ID, Field::Text(id)) => found.transaction = lossy(id),
            (CONTENT_LOCATION, Field::Text(url)) => found.location = lossy(url),
            (RESPONSE_STATUS, Field::Octet(status)) => found.response = Some(*status),
            (RETRIEVE_STATUS, Field::Octet(status)) => found.retrieve = Some(*status),
            (FROM, Field::Data(data)) => {
                let mut data = Reader(data);
                if data.byte() == Some(0x80) {
                    // The address, with or without its character set.
                    let from = data.field().as_ref().and_then(encoded);
                    found.from = address(&from.unwrap_or_default());
                }
            }
            (CONTENT_TYPE, value) => {
                found.content = content_type(value);
                return Some((found, reader.0));
            }
            _ => {}
        }
    }
    Some((found, &[]))
}

/// What the text that a picture message waits is told with says.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Notification {
    pub transaction: String,
    pub location: String,
    pub from: String,
}

/// The notification in a text's data: a WAP push of an MMS message.
pub fn notification(data: &[u8]) -> Option<Notification> {
    let mut push = Reader(data);
    push.byte()?;
    // A push, or a confirmed one.
    if !matches!(push.byte()?, 0x06 | 0x07) {
        return None;
    }
    let length = push.uintvar()?;
    let mut about = Reader(push.take(length)?);
    if content_type(&about.field()?)?.media != "application/vnd.wap.mms-message" {
        return None;
    }
    let (found, _) = headers(push.0)?;
    (found.kind == NOTIFICATION_IND && !found.location.is_empty()).then_some(Notification {
        transaction: found.transaction,
        location: found.location,
        from: found.from,
    })
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Part {
    pub content_type: String,
    pub name: String,
    pub data: Vec<u8>,
}

/// A message fetched from the carrier.
#[derive(Debug, PartialEq, Eq)]
pub struct Received {
    pub from: String,
    pub text: String,
    /// All that is neither text nor the layout.
    pub parts: Vec<Part>,
}

/// Why the carrier didn't do as asked.
#[derive(Debug, PartialEq, Eq)]
pub enum Refusal {
    /// Another try may do.
    ForNow(String),
    Final(String),
}

fn refusal(what: &str, status: u8) -> Refusal {
    let said = format!("the carrier {what}: status 0x{status:02x}");
    if status >= PERMANENT || matches!(status, 0x82..=0x85 | 0x87 | 0x88) {
        Refusal::Final(said)
    } else {
        Refusal::ForNow(said)
    }
}

/// The parts of a message, those within parts too, `depth` levels down.
fn parts(content: ContentType, body: &[u8], depth: u8) -> Option<Vec<(ContentType, &[u8])>> {
    if !content.media.contains("multipart") {
        return Some(vec![(content, body)]);
    }
    let mut body = Reader(body);
    let mut found = Vec::new();
    for _ in 0..body.uintvar()? {
        let about = body.uintvar()?;
        let length = body.uintvar()?;
        let mut about = Reader(body.take(about)?);
        let data = body.take(length)?;
        let mut kind = content_type(&about.field()?)?;
        while let Some(&first) = about.0.first() {
            if first < 0x80 {
                if about.text().is_none() || about.text().is_none() {
                    break;
                }
                continue;
            }
            about.byte();
            let Some(value) = about.field() else { break };
            // Content-Location, else Content-ID, names a part that has no name.
            if kind.name.is_empty() && matches!(first, 0x8E | 0xC0) {
                if let Field::Text(name) = value {
                    lossy(name)
                        .trim_matches(['<', '>', '"'])
                        .clone_into(&mut kind.name);
                }
            }
        }
        if kind.media.contains("multipart") {
            found.extend(parts(kind, data, depth.checked_sub(1)?)?);
        } else {
            found.push((kind, data));
        }
    }
    Some(found)
}

/// The message in the answer to a fetch.
pub fn received(pdu: &[u8]) -> Result<Received, Refusal> {
    let broken = || Refusal::ForNow("the carrier's answer is not a message".to_owned());
    let (found, body) = headers(pdu).ok_or_else(broken)?;
    if found.kind != RETRIEVE_CONF {
        return Err(broken());
    }
    if let Some(status) = found.retrieve.filter(|status| *status != OK) {
        return Err(refusal("has no such message", status));
    }
    let mut message = Received {
        from: found.from,
        text: String::new(),
        parts: Vec::new(),
    };
    let content = found.content.ok_or_else(broken)?;
    for (kind, data) in parts(content, body, 4).ok_or_else(broken)? {
        if kind.media == "application/smil" {
            continue;
        }
        if kind.media == "text/plain" {
            if !message.text.is_empty() {
                message.text.push('\n');
            }
            message
                .text
                .push_str(&decode(kind.charset.unwrap_or(106), data));
        } else {
            message.parts.push(Part {
                content_type: kind.media,
                name: kind.name,
                data: data.to_vec(),
            });
        }
    }
    Ok(message)
}

/// Whether the carrier took a message.
pub fn sent(pdu: &[u8]) -> Result<(), Refusal> {
    let answer = headers(pdu)
        .map(|(found, _)| found)
        .filter(|found| found.kind == SEND_CONF);
    match answer.and_then(|found| found.response) {
        Some(OK) => Ok(()),
        Some(status) => Err(refusal("refused the message", status)),
        None => Err(Refusal::ForNow(
            "the carrier's answer says nothing of the message".to_owned(),
        )),
    }
}

fn put_uintvar(to: &mut Vec<u8>, value: usize) {
    let mut septets = vec![value & 0x7F];
    let mut left = value >> 7;
    while left > 0 {
        septets.push(left & 0x7F | 0x80);
        left >>= 7;
    }
    to.extend(
        septets
            .iter()
            .rev()
            .filter_map(|septet| u8::try_from(*septet).ok()),
    );
}

/// A text, quoted where its first byte would be taken for something else.
fn put_text(to: &mut Vec<u8>, text: &str) {
    if text.as_bytes().first().is_some_and(|b| *b >= 0x80) {
        to.push(0x7F);
    }
    to.extend(text.bytes().filter(|b| *b != 0));
    to.push(0);
}

fn put_data(to: &mut Vec<u8>, data: &[u8]) {
    match u8::try_from(data.len()) {
        Ok(length @ 0..=30) => to.push(length),
        _ => {
            to.push(31);
            put_uintvar(to, data.len());
        }
    }
    to.extend(data);
}

fn start(kind: u8, transaction: &str) -> Vec<u8> {
    let mut pdu = vec![MESSAGE_TYPE, kind, TRANSACTION_ID];
    put_text(&mut pdu, transaction);
    pdu.extend([MMS_VERSION, VERSION_1_2]);
    pdu
}

/// Tells the carrier that the message was fetched, which it then forgets.
pub fn fetched(transaction: &str) -> Vec<u8> {
    let mut pdu = start(NOTIFYRESP_IND, transaction);
    pdu.extend([STATUS, RETRIEVED]);
    pdu
}

/// An address as the carrier wants it: a number with its kind, or mail.
fn to(recipient: &str) -> String {
    if recipient.contains('@') {
        return recipient.to_owned();
    }
    let number: String = recipient
        .chars()
        .filter(|c| c.is_ascii_digit() || *c == '+')
        .collect();
    format!("{number}/TYPE=PLMN")
}

/// The message to `recipients`, for the carrier to send on.
pub fn send(transaction: &str, recipients: &[String], parts: &[Part]) -> Vec<u8> {
    let mut pdu = start(SEND_REQ, transaction);
    // The carrier fills in the number of the SIM.
    pdu.extend([FROM, 1, 0x81]);
    for recipient in recipients {
        pdu.push(TO);
        put_text(&mut pdu, &to(recipient));
    }
    // Personal, of normal priority, with no reports.
    pdu.extend([MESSAGE_CLASS, 0x80, PRIORITY, 0x81]);
    pdu.extend([DELIVERY_REPORT, NO, READ_REPORT, NO]);
    // application/vnd.wap.multipart.mixed
    pdu.extend([CONTENT_TYPE, 0x23 | 0x80]);
    put_uintvar(&mut pdu, parts.len());
    for part in parts {
        let mut kind = Vec::new();
        put_text(&mut kind, &part.content_type);
        if part.content_type.starts_with("text/") {
            // UTF-8
            kind.extend([0x81, 106 | 0x80]);
        }
        kind.push(0x85);
        put_text(&mut kind, &part.name);
        let mut about = Vec::new();
        put_data(&mut about, &kind);
        about.push(0x8E);
        put_text(&mut about, &part.name);
        put_uintvar(&mut pdu, about.len());
        put_uintvar(&mut pdu, part.data.len());
        pdu.extend(about);
        pdu.extend(&part.data);
    }
    pdu
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    /// A push as a carrier sends it, with an application header and an expiry.
    fn push() -> Vec<u8> {
        let mut pdu = vec![0x2A, 0x06, 0x03, 0xBE, 0xAF, 0x84];
        pdu.extend([0x8C, 0x82, 0x98]);
        pdu.extend(b"T1234\0");
        pdu.extend([0x8D, 0x92, 0x89, 0x18, 0x80]);
        pdu.extend(b"+15550100555/TYPE=PLMN\0");
        pdu.extend([0x8A, 0x80, 0x8E, 0x03, 0x01, 0x86, 0xA0]);
        pdu.extend([0x88, 0x05, 0x81, 0x03, 0x03, 0xF4, 0x80, 0x83]);
        pdu.extend(b"http://mmsc.example/get?id=1\0");
        pdu
    }

    #[test]
    fn a_push_tells_where_the_message_is() {
        assert_eq!(
            notification(&push()),
            Some(Notification {
                transaction: "T1234".to_owned(),
                location: "http://mmsc.example/get?id=1".to_owned(),
                from: "+15550100555".to_owned(),
            })
        );
    }

    #[test]
    fn other_data_is_no_notification() {
        assert_eq!(notification(&[]), None);
        assert_eq!(notification(b"\x01\x06\x04\x03\xae\x81\xea"), None);
        let whole = push();
        for end in 0..whole.len() - 1 {
            assert_eq!(notification(&whole[..end]), None, "{end}");
        }
    }

    fn picture() -> Part {
        Part {
            content_type: "image/jpeg".to_owned(),
            name: "photo é.jpg".to_owned(),
            data: (0..=255).cycle().take(70_000).collect(),
        }
    }

    /// What is sent is read again, as the carrier hands it on.
    #[test]
    fn a_message_keeps_its_text_and_picture() {
        let text = Part {
            content_type: "text/plain".to_owned(),
            name: "text.txt".to_owned(),
            data: "Grüße 👋".as_bytes().to_vec(),
        };
        let mut pdu = send("T9", &["+1 (555) 010-0555".to_owned()], &[text, picture()]);
        assert_eq!(&pdu[..7], b"\x8c\x80\x98T9\0\x8d");
        let to = b"\x97+15550100555/TYPE=PLMN\0";
        assert!(pdu.windows(to.len()).any(|w| w == to));
        pdu[1] = RETRIEVE_CONF;
        assert_eq!(
            received(&pdu),
            Ok(Received {
                from: String::new(),
                text: "Grüße 👋".to_owned(),
                parts: vec![picture()],
            })
        );
        for end in [0, 1, 20, 60, 200, pdu.len() - 1] {
            assert!(received(&pdu[..end]).is_err(), "{end}");
        }
    }

    #[test]
    fn a_carriers_message_is_read() {
        let mut pdu = vec![0x8C, 0x84, 0x98];
        pdu.extend(b"T\0");
        pdu.extend([
            0x8D, 0x90, 0x85, 0x04, 0x65, 0, 0, 0, 0x89, 0x10, 0x80, 0x0E, 0xEA,
        ]);
        pdu.extend(b"+15550100555\0");
        pdu.extend([0x84, 0x1A, 0xB3, 0x8A]);
        pdu.extend(b"<s>\0");
        pdu.extend([0x89]);
        pdu.extend(b"application/smil\0");
        pdu.extend([0x81, 0xEA]);
        // The layout, a text in UTF-16 and a picture named by its place.
        pdu.push(3);
        pdu.extend([0x17, 0x07]);
        pdu.extend(b"application/smil\0\xC0\"<s>\0");
        pdu.extend(b"<smil/>");
        pdu.extend([0x06, 0x06, 0x05, 0x83, 0x81, 0x02, 0x03, 0xF7]);
        pdu.extend([0xFF, 0xFE, b'H', 0, b'i', 0]);
        pdu.extend([0x08, 0x03, 0x9E, 0x8E]);
        pdu.extend(b"a.jpg\0");
        pdu.extend(b"JPG");
        let message = received(&pdu).unwrap();
        assert_eq!(message.from, "+15550100555");
        assert_eq!(message.text, "Hi");
        assert_eq!(
            message.parts,
            [Part {
                content_type: "image/jpeg".to_owned(),
                name: "a.jpg".to_owned(),
                data: b"JPG".to_vec(),
            }]
        );
    }

    #[test]
    fn a_refusal_says_whether_to_try_again() {
        let conf = |status| [0x8C, 0x81, 0x98, b'T', 0, 0x8D, 0x92, 0x92, status];
        assert_eq!(sent(&conf(0x80)), Ok(()));
        assert!(matches!(sent(&conf(0xC0)), Err(Refusal::ForNow(_))));
        assert!(matches!(sent(&conf(0xE1)), Err(Refusal::Final(_))));
        assert!(matches!(sent(b"<html>"), Err(Refusal::ForNow(_))));
        let gone = [0x8C, 0x84, 0x99, 0xE2];
        assert!(matches!(received(&gone), Err(Refusal::Final(_))));
    }

    #[test]
    fn the_carrier_hears_that_a_message_was_fetched() {
        assert_eq!(fetched("T1"), b"\x8c\x83\x98T1\0\x8d\x92\x95\x81");
    }
}
