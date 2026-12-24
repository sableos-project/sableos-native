//! What an Android app's own files say about it: what its manifest asks for
//! and leaves open to other apps, who signed it, its native code, and the
//! tracker libraries packed into it.

use std::collections::BTreeSet;
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;

use crate::Fault;

/// Longer than any dex file: its format counts to 4 GiB, its tools to far less.
const MOST_CODE: u64 = 128 * 1024 * 1024;
const MOST_MANIFEST: u64 = 16 * 1024 * 1024;

/// A library that reports on who uses an app: its name, the start of its
/// classes, and the names of the version files its build tools leave.
type Tracker = (
    &'static str,
    &'static [&'static str],
    &'static [&'static str],
);

/// Taken from SableOS's Android release.
pub const TRACKERS: [Tracker; 30] = [
    (
        "Google Firebase Analytics",
        &[
            "com.google.firebase.analytics",
            "com.google.android.gms.measurement",
        ],
        &["firebase-analytics", "play-services-measurement"],
    ),
    (
        "Google AdMob",
        &["com.google.android.gms.ads"],
        &["play-services-ads"],
    ),
    (
        "Firebase Crashlytics",
        &["com.google.firebase.crashlytics"],
        &["firebase-crashlytics"],
    ),
    (
        "Meta Audience Network",
        &["com.facebook.ads"],
        &["audience-network"],
    ),
    ("AppsFlyer", &["com.appsflyer"], &[]),
    ("Adjust", &["com.adjust.sdk"], &[]),
    ("Branch", &["io.branch"], &[]),
    ("Kochava", &["com.kochava"], &[]),
    ("Singular", &["com.singular.sdk"], &[]),
    ("Flurry", &["com.flurry"], &[]),
    ("Mixpanel", &["com.mixpanel"], &[]),
    ("Amplitude", &["com.amplitude"], &[]),
    ("Segment", &["com.segment.analytics"], &[]),
    ("Braze", &["com.braze", "com.appboy"], &[]),
    ("OneSignal", &["com.onesignal"], &[]),
    ("CleverTap", &["com.clevertap"], &[]),
    ("Unity Ads", &["com.unity3d.ads"], &[]),
    ("AppLovin", &["com.applovin"], &[]),
    ("ironSource", &["com.ironsource"], &[]),
    ("Vungle", &["com.vungle"], &[]),
    ("Chartboost", &["com.chartboost"], &[]),
    ("InMobi", &["com.inmobi"], &[]),
    ("StartApp", &["com.startapp"], &[]),
    ("Tapjoy", &["com.tapjoy"], &[]),
    ("Fyber", &["com.fyber"], &[]),
    ("Bugsnag", &["com.bugsnag"], &[]),
    ("Microsoft App Center", &["com.microsoft.appcenter"], &[]),
    ("Yandex Metrica", &["com.yandex.metrica"], &[]),
    ("Umeng", &["com.umeng"], &[]),
    ("Baidu Mobstat", &["com.baidu.mobstat"], &[]),
];

/// Services and receivers with these over the rest of the phone, by the
/// permission that guards them.
const POWERS: [(&str, &str); 6] = [
    (
        "android.permission.BIND_ACCESSIBILITY_SERVICE",
        "accessibility",
    ),
    ("android.permission.BIND_DEVICE_ADMIN", "admin"),
    (
        "android.permission.BIND_NOTIFICATION_LISTENER_SERVICE",
        "notifications",
    ),
    ("android.permission.BIND_VPN_SERVICE", "vpn"),
    ("android.permission.BIND_INPUT_METHOD", "keyboard"),
    ("android.permission.BIND_AUTOFILL_SERVICE", "autofill"),
];

/// Who signed an app.
#[derive(Debug, PartialEq, Eq)]
pub struct Signer {
    /// SHA-256 of the certificate, in hex.
    pub digest: String,
    pub name: String,
}

#[derive(Debug, Default)]
pub struct Apk {
    pub permissions: BTreeSet<String>,
    /// "activity org.example.Share", open to any other app.
    pub exposed: BTreeSet<String>,
    pub powers: BTreeSet<String>,
    pub trackers: BTreeSet<String>,
    /// Kinds of processor its native code is for.
    pub native: BTreeSet<String>,
    pub signer: Option<Signer>,
}

/// Reads an app from its files, the first of which is its base.
pub fn read(files: &[impl AsRef<Path>]) -> Result<Apk, Fault> {
    let mut apk = Apk::default();
    for (i, path) in files.iter().enumerate() {
        let mut zip = zip::ZipArchive::new(File::open(path)?)?;
        let names: Vec<String> = zip
            .file_names()
            .map(|name| Ok(name?.into_owned()))
            .collect::<Result<_, zip::result::ZipError>>()?;
        for name in &names {
            apk.entry(name);
            if name.starts_with("classes") && ends_in(name, "dex") {
                let mut code = Vec::new();
                zip.by_name(name)?.take(MOST_CODE).read_to_end(&mut code)?;
                apk.code(&code);
            }
        }
        if i == 0 {
            let mut bytes = Vec::new();
            zip.by_name("AndroidManifest.xml")?
                .take(MOST_MANIFEST)
                .read_to_end(&mut bytes)?;
            apk.manifest(&elements(&bytes).ok_or("the manifest cannot be read")?);
            // Signed the old way only, or not at all: nothing to name.
            apk.signer = signer(&mut File::open(path)?)?;
        }
    }
    Ok(apk)
}

fn ends_in(name: &str, extension: &str) -> bool {
    Path::new(name).extension().is_some_and(|e| e == extension)
}

impl Apk {
    fn entry(&mut self, name: &str) {
        if let Some((abi, file)) = name.strip_prefix("lib/").and_then(|n| n.split_once('/')) {
            if ends_in(file, "so") {
                self.native.insert(abi.to_owned());
            }
        }
        if name.starts_with("META-INF/") && ends_in(name, "version") {
            for (tracker, _, files) in TRACKERS {
                if files.iter().any(|f| name.contains(f)) {
                    self.trackers.insert(tracker.to_owned());
                }
            }
        }
    }

    /// Finds the trackers' classes among the types that dex code names:
    /// `Lcom/appsflyer/AppsFlyerLib;`.
    fn code(&mut self, dex: &[u8]) {
        let mut wanted: Vec<(&str, Vec<u8>)> = Vec::new();
        for (tracker, classes, _) in TRACKERS {
            if !self.trackers.contains(tracker) {
                wanted.extend(
                    classes
                        .iter()
                        .map(|c| (tracker, format!("L{}/", c.replace('.', "/")).into_bytes())),
                );
            }
        }
        for (at, _) in dex.iter().enumerate().filter(|(_, b)| **b == b'L') {
            let rest = dex.get(at..).unwrap_or_default();
            if !rest.starts_with(b"Lcom/") && !rest.starts_with(b"Lio/") {
                continue;
            }
            for (tracker, class) in &wanted {
                if rest.starts_with(class) {
                    self.trackers.insert((*tracker).to_owned());
                }
            }
        }
    }

    fn manifest(&mut self, elements: &[Element]) {
        let package = elements
            .iter()
            .find(|e| e.name == "manifest")
            .and_then(|e| e.text(0, "package"))
            .unwrap_or_default();
        for (i, element) in elements.iter().enumerate() {
            let name = element.text(NAME, "name").unwrap_or_default();
            match element.name.as_str() {
                "uses-permission" | "uses-permission-sdk-23" => {
                    self.permissions.insert(name.to_owned());
                }
                kind @ ("activity" | "activity-alias" | "service" | "receiver" | "provider") => {
                    let guard = element.text(PERMISSION, "permission").unwrap_or_default();
                    if let Some((_, power)) = POWERS.iter().find(|(p, _)| *p == guard) {
                        self.powers.insert((*power).to_owned());
                    }
                    // Before Android 12 a component with a filter was open
                    // without saying so.
                    let filter = elements
                        .iter()
                        .skip(i + 1)
                        .take_while(|e| e.depth > element.depth)
                        .any(|e| e.name == "intent-filter");
                    let open = element.flag(EXPORTED, "exported").unwrap_or(filter);
                    let class = match name.find('.') {
                        Some(0) => format!("{package}{name}"),
                        Some(_) => name.to_owned(),
                        None => format!("{package}.{name}"),
                    };
                    if open && guard.is_empty() {
                        let kind = kind.trim_end_matches("-alias");
                        self.exposed.insert(format!("{kind} {class}"));
                    }
                }
                _ => {}
            }
        }
    }
}

/// Android's own numbers for the attributes; tools may drop their names.
const NAME: u32 = 0x0101_0003;
const PERMISSION: u32 = 0x0101_0006;
const EXPORTED: u32 = 0x0101_0010;

#[derive(Debug)]
enum Content {
    Text(String),
    Number(u32),
}

/// An element of a binary XML file, in the order they start.
#[derive(Debug)]
struct Element {
    depth: usize,
    name: String,
    /// Android's number (0 for none), name and content.
    attributes: Vec<(u32, String, Content)>,
}

impl Element {
    fn attribute(&self, id: u32, name: &str) -> Option<&Content> {
        self.attributes
            .iter()
            .find(|(i, n, _)| {
                if id != 0 && *i != 0 {
                    *i == id
                } else {
                    n == name
                }
            })
            .map(|(_, _, content)| content)
    }
    fn text(&self, id: u32, name: &str) -> Option<&str> {
        match self.attribute(id, name)? {
            Content::Text(text) => Some(text),
            Content::Number(_) => None,
        }
    }
    fn flag(&self, id: u32, name: &str) -> Option<bool> {
        match self.attribute(id, name)? {
            Content::Number(n) => Some(*n != 0),
            Content::Text(_) => None,
        }
    }
}

fn u16_at(bytes: &[u8], at: usize) -> Option<usize> {
    let two = bytes.get(at..at.checked_add(2)?)?;
    Some(usize::from(u16::from_le_bytes(two.try_into().ok()?)))
}
fn u32_at(bytes: &[u8], at: usize) -> Option<u32> {
    let four = bytes.get(at..at.checked_add(4)?)?;
    Some(u32::from_le_bytes(four.try_into().ok()?))
}
fn size_at(bytes: &[u8], at: usize) -> Option<usize> {
    usize::try_from(u32_at(bytes, at)?).ok()
}

/// The strings that the rest of a binary XML file names by number.
fn strings(chunk: &[u8]) -> Option<Vec<String>> {
    let count = size_at(chunk, 8)?;
    let utf8 = u32_at(chunk, 16)? & 0x100 != 0;
    let start = size_at(chunk, 20)?;
    let header = u16_at(chunk, 2)?;
    let mut all = Vec::new();
    for i in 0..count {
        let at = start.checked_add(size_at(chunk, header.checked_add(i.checked_mul(4)?)?)?)?;
        all.push(string(chunk.get(at..)?, utf8)?);
    }
    Some(all)
}

fn string(from: &[u8], utf8: bool) -> Option<String> {
    if utf8 {
        // Its length in UTF-16, then in bytes; each in one byte or two.
        let first = if from.first()? & 0x80 == 0 { 1 } else { 2 };
        let byte = usize::from(*from.get(first)?);
        let (length, at) = if byte & 0x80 == 0 {
            (byte, first + 1)
        } else {
            let low = usize::from(*from.get(first + 1)?);
            ((byte & 0x7f) << 8 | low, first + 2)
        };
        Some(String::from_utf8_lossy(from.get(at..at + length)?).into_owned())
    } else {
        let first = u16_at(from, 0)?;
        let (length, at): (usize, usize) = if first & 0x8000 == 0 {
            (first, 2)
        } else {
            ((first & 0x7fff) << 16 | u16_at(from, 2)?, 4)
        };
        let units: Vec<u16> = from
            .get(at..at.checked_add(length.checked_mul(2)?)?)?
            .as_chunks()
            .0
            .iter()
            .map(|two| u16::from_le_bytes(*two))
            .collect();
        Some(String::from_utf16_lossy(&units))
    }
}

/// The elements of a binary XML file, as Android's tools pack a manifest.
fn elements(file: &[u8]) -> Option<Vec<Element>> {
    if u16_at(file, 0)? != 0x0003 {
        return None;
    }
    let mut at = u16_at(file, 2)?;
    let mut pool = Vec::new();
    let mut ids = Vec::new();
    let mut found = Vec::new();
    let mut depth = 0_usize;
    while at < file.len() {
        let size = size_at(file, at + 4)?;
        if size < 8 {
            return None;
        }
        let chunk = file.get(at..at.checked_add(size)?)?;
        match u16_at(chunk, 0)? {
            0x0001 => pool = strings(chunk)?,
            0x0180 => {
                ids = chunk
                    .get(8..)?
                    .as_chunks()
                    .0
                    .iter()
                    .map(|id| u32::from_le_bytes(*id))
                    .collect();
            }
            0x0102 => {
                depth += 1;
                found.push(element(chunk, depth, &pool, &ids)?);
            }
            0x0103 => depth = depth.saturating_sub(1),
            _ => {}
        }
        at += size;
    }
    Some(found)
}

fn element(chunk: &[u8], depth: usize, pool: &[String], ids: &[u32]) -> Option<Element> {
    let text = |at: usize| pool.get(size_at(chunk, at)?).cloned();
    let body = u16_at(chunk, 2)?;
    let first = body.checked_add(u16_at(chunk, body + 8)?)?;
    let each = u16_at(chunk, body + 10)?;
    let mut attributes = Vec::new();
    for i in 0..u16_at(chunk, body + 12)? {
        let at = first + i * each;
        let name = size_at(chunk, at + 4)?;
        let content = if chunk.get(at + 15)? == &3 {
            Content::Text(text(at + 16).unwrap_or_default())
        } else {
            Content::Number(u32_at(chunk, at + 16)?)
        };
        attributes.push((
            ids.get(name).copied().unwrap_or_default(),
            pool.get(name).cloned().unwrap_or_default(),
            content,
        ));
    }
    Some(Element {
        depth,
        name: text(body + 4)?,
        attributes,
    })
}

/// Who signed the file, from the block before its list of entries (Android's
/// signature schemes 2 and 3). Android checked it as the app went in.
fn signer(file: &mut File) -> Result<Option<Signer>, Fault> {
    let length = file.seek(SeekFrom::End(0))?;
    // The end record is last, but for a comment of up to 64 KiB.
    let tail = length.min(22 + 0xffff);
    let end = part(file, length - tail, tail)?;
    let Some(record) = end.windows(4).rposition(|w| w == b"PK\x05\x06") else {
        return Ok(None);
    };
    let Some(entries) = u32_at(&end, record + 16).map(u64::from) else {
        return Ok(None);
    };
    if entries < 32 {
        return Ok(None);
    }
    let foot = part(file, entries - 24, 24)?;
    if foot.get(8..) != Some(b"APK Sig Block 42") {
        return Ok(None);
    }
    let size = u64_at(&foot, 0).unwrap_or_default();
    if size < 24 || size > entries.min(64 * 1024 * 1024) {
        return Ok(None);
    }
    let block = part(file, entries - size, size - 24)?;
    Ok(certificate(&block).map(|der| Signer {
        digest: ring::digest::digest(&ring::digest::SHA256, der)
            .as_ref()
            .iter()
            .fold(String::new(), |hex, b| hex + &format!("{b:02x}")),
        name: common_name(der).unwrap_or_default(),
    }))
}

fn part(file: &mut File, at: u64, length: u64) -> Result<Vec<u8>, Fault> {
    file.seek(SeekFrom::Start(at))?;
    let mut bytes = Vec::new();
    file.take(length).read_to_end(&mut bytes)?;
    Ok(bytes)
}

fn u64_at(bytes: &[u8], at: usize) -> Option<u64> {
    let eight = bytes.get(at..at.checked_add(8)?)?;
    Some(u64::from_le_bytes(eight.try_into().ok()?))
}

/// What follows its own length in four bytes.
fn counted(bytes: &[u8]) -> Option<&[u8]> {
    bytes.get(4..size_at(bytes, 0)?.checked_add(4)?)
}

/// The first signer's certificate.
fn certificate(mut pairs: &[u8]) -> Option<&[u8]> {
    while let Some(size) = u64_at(pairs, 0) {
        let size = usize::try_from(size).ok()?;
        let pair = pairs.get(8..size.checked_add(8)?)?;
        if matches!(u32_at(pair, 0)?, 0x7109_871a | 0xf053_68c0) {
            let signed = counted(counted(counted(pair.get(4..)?)?)?)?;
            let digests = counted(signed)?.len() + 4;
            return counted(counted(signed.get(digests..)?)?);
        }
        pairs = pairs.get(size + 8..)?;
    }
    None
}

/// The name in a certificate: its subject's, which comes after its issuer's;
/// the organisation where there is no other.
fn common_name(der: &[u8]) -> Option<String> {
    let last = |kind: u8| {
        let at = der.windows(5).rposition(|w| w == [6, 3, 0x55, 4, kind])?;
        let length = usize::from(*der.get(at + 6)?);
        let text = der.get(at + 7..at + 7 + length)?;
        Some(String::from_utf8_lossy(text).trim().to_owned())
    };
    last(3)
        .filter(|name| !name.is_empty() && name != "Unknown")
        .or_else(|| last(10))
        .filter(|name| !name.is_empty() && name != "Unknown")
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    /// Its depth, name and attributes.
    type Packed<'a> = (usize, &'a str, &'a [(&'a str, &'a str)]);

    /// A binary manifest as Android's tools pack one, its strings in UTF-16
    /// or UTF-8.
    fn packed(elements: &[Packed], utf8: bool) -> Vec<u8> {
        fn number(pool: &mut Vec<String>, text: &str) -> u32 {
            let at = pool.iter().position(|t| t == text).unwrap_or_else(|| {
                pool.push(text.to_owned());
                pool.len() - 1
            });
            u32::try_from(at).unwrap_or_default()
        }
        fn chunk(kind: u16, header: u16, body: &[u8]) -> Vec<u8> {
            let size = u32::try_from(body.len() + 8).unwrap_or_default();
            [
                &kind.to_le_bytes()[..],
                &header.to_le_bytes(),
                &size.to_le_bytes(),
                body,
            ]
            .concat()
        }
        // The first strings are those that Android has numbers for.
        let mut pool: Vec<String> = ["", "", ""].map(str::to_owned).to_vec();
        let ids = [NAME, PERMISSION, EXPORTED];
        let mut nodes = Vec::new();
        let mut depth = 0;
        for (level, name, attributes) in elements {
            while depth >= *level && depth > 0 {
                nodes.extend(chunk(0x0103, 16, &[0; 16]));
                depth -= 1;
            }
            depth += 1;
            let mut body = vec![0; 12];
            body.extend(number(&mut pool, name).to_le_bytes());
            body.extend([20, 0, 20, 0]);
            body.extend([u8::try_from(attributes.len()).unwrap_or_default(), 0]);
            body.extend([0; 6]);
            for (key, value) in *attributes {
                let key = match *key {
                    "name" => 0,
                    "permission" => 1,
                    "exported" => 2,
                    other => number(&mut pool, other),
                };
                body.extend([0; 4]);
                body.extend(key.to_le_bytes());
                body.extend([0; 4]);
                let (kind, data) = match *value {
                    "true" => (0x12, u32::MAX),
                    "false" => (0x12, 0),
                    text => (3, number(&mut pool, text)),
                };
                body.extend([8, 0, 0, kind]);
                body.extend(data.to_le_bytes());
            }
            nodes.extend(chunk(0x0102, 16, &body));
        }
        let mut offsets = Vec::new();
        let mut text = Vec::new();
        for one in &pool {
            offsets.extend(u32::try_from(text.len()).unwrap_or_default().to_le_bytes());
            let length = u8::try_from(one.len()).unwrap_or_default();
            if utf8 {
                text.extend([length, length]);
                text.extend(one.bytes());
                text.push(0);
            } else {
                text.extend([length, 0]);
                text.extend(one.encode_utf16().flat_map(u16::to_le_bytes));
                text.extend([0, 0]);
            }
        }
        let count = u32::try_from(pool.len()).unwrap_or_default();
        let head = [count, 0, u32::from(utf8) << 8, 28 + count * 4, 0];
        let mut strings: Vec<u8> = head.iter().flat_map(|n| n.to_le_bytes()).collect();
        strings.extend(offsets);
        strings.extend(text);
        let ids: Vec<u8> = ids.iter().flat_map(|n| n.to_le_bytes()).collect();
        let body = [chunk(1, 28, &strings), chunk(0x0180, 8, &ids), nodes].concat();
        chunk(3, 8, &body)
    }

    const MANIFEST: &[Packed] = &[
        (1, "manifest", &[("package", "org.a")]),
        (
            2,
            "uses-permission",
            &[("name", "android.permission.CAMERA")],
        ),
        (2, "application", &[]),
        (3, "activity", &[("name", ".Main")]),
        (4, "intent-filter", &[]),
        (3, "activity", &[("name", ".Inside")]),
        (3, "activity", &[("name", "Shut"), ("exported", "false")]),
        (4, "intent-filter", &[]),
        (
            3,
            "service",
            &[
                ("name", "org.b.Sees"),
                ("exported", "true"),
                (
                    "permission",
                    "android.permission.BIND_ACCESSIBILITY_SERVICE",
                ),
            ],
        ),
        (
            3,
            "provider",
            &[("name", "org.b.Files"), ("exported", "true")],
        ),
    ];

    #[test]
    fn reads_a_manifest() -> Result<(), Fault> {
        for utf8 in [false, true] {
            let mut apk = Apk::default();
            apk.manifest(&elements(&packed(MANIFEST, utf8)).ok_or("unreadable")?);
            assert_eq!(apk.permissions, ["android.permission.CAMERA".into()].into());
            assert_eq!(
                apk.exposed,
                ["activity org.a.Main".into(), "provider org.b.Files".into()].into()
            );
            assert_eq!(apk.powers, ["accessibility".into()].into());
        }
        Ok(())
    }

    #[test]
    fn a_broken_manifest_is_refused() {
        let whole = packed(MANIFEST, false);
        for end in 0..whole.len() {
            // Never a panic; the end alone may be missing.
            elements(whole.get(..end).unwrap_or_default());
        }
        assert!(elements(b"<manifest/>").is_none());
    }

    #[test]
    fn finds_trackers_and_native_code() -> Result<(), Fault> {
        let folder = tempfile::tempdir()?;
        let path = folder.path().join("base.apk");
        let mut zip = zip::ZipWriter::new(File::create(&path)?);
        let plain = zip::write::SimpleFileOptions::default();
        for (name, bytes) in [
            ("AndroidManifest.xml", packed(MANIFEST, true)),
            (
                "classes2.dex",
                b"\0\x18Lcom/appsflyer/internal/A;\0Lcom/adjust/sdkless;".to_vec(),
            ),
            ("lib/arm64-v8a/liba.so", Vec::new()),
            (
                "META-INF/com.google.firebase_firebase-crashlytics.version",
                Vec::new(),
            ),
        ] {
            zip.start_file(name, plain)?;
            zip.write_all(&bytes)?;
        }
        zip.finish()?;
        let apk = read(&[&path])?;
        assert_eq!(
            apk.trackers,
            ["AppsFlyer".into(), "Firebase Crashlytics".into()].into()
        );
        assert_eq!(apk.native, ["arm64-v8a".into()].into());
        assert_eq!(apk.signer, None, "not signed");
        Ok(())
    }
}
