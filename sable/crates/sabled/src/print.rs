//! `org.sableos.Print`: Print To Go. While it is on, computers on the same
//! Wi-Fi see the phone as a printer, and what they print is kept as a PDF.
//! It turns itself off when nothing has been printed for a while.

mod ipp;
mod raster;
mod server;

use std::fs::{self, File};
use std::io::{self, BufRead as _, BufReader, BufWriter, Read};
use std::net::{IpAddr, SocketAddr};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use async_io::Timer;
use jiff::Zoned;
use mdns_sd::{IfKind, ServiceDaemon, ServiceInfo};
use serde::{Deserialize, Serialize};
use zbus::{fdo, interface};

use crate::service::{self, failed};
use crate::{notify, Fault};
use ipp::Printer;
use server::Server;

/// Over 1024, so it needs no rights; computers learn it with the name.
const PORT: u16 = 8631;
const IDLE: Duration = Duration::from_secs(10 * 60);
const FILE: &str = "print.json";
/// The longest document, and prints the list shows.
const LONGEST: u64 = 512 << 20;
const SHOWN: usize = 50;

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
struct Settings {
    /// The same each time, so that computers know the printer again.
    uuid: String,
}

/// Why it is off: by the owner, by itself, or it could not.
#[derive(Clone, Copy, Default, Serialize)]
#[serde(rename_all = "lowercase")]
enum Off {
    #[default]
    Owner,
    Idle,
    Wifi,
    Fault,
}

struct On {
    server: Server,
    mdns: ServiceDaemon,
    last: Instant,
}

#[derive(Default)]
struct Inner {
    on: Option<On>,
    off: Off,
    /// A document is coming in: its name.
    coming: Option<String>,
}

type Shared = Arc<Mutex<Inner>>;

fn lock(shared: &Shared) -> MutexGuard<'_, Inner> {
    // Nothing is left half done where it is held.
    shared.lock().unwrap_or_else(PoisonError::into_inner)
}

#[derive(Serialize)]
struct Print {
    name: String,
    path: String,
    size: u64,
    time: i64,
}

#[derive(Serialize)]
struct Said {
    on: bool,
    off: Off,
    name: String,
    /// Minutes until it turns itself off.
    left: u64,
    coming: Option<String>,
    prints: Vec<Print>,
}

fn folder() -> PathBuf {
    dirs::document_dir()
        .unwrap_or_else(|| marathon_rt::dirs::home().join("Documents"))
        .join("Print To Go")
}

/// The printer's name on the computers.
fn name() -> String {
    let model = fs::read_to_string("/proc/device-tree/model").unwrap_or_default();
    match model.trim_matches(['\0', '\n']) {
        "" => "Sable Print To Go".into(),
        model => format!("Sable Print To Go ({model})"),
    }
}

/// The phone's Wi-Fi address, with the interface's name.
fn wifi() -> Option<(String, IpAddr)> {
    if_addrs::get_if_addrs()
        .ok()?
        .into_iter()
        .filter(|i| i.name.starts_with("wl") && !i.is_loopback() && !i.is_link_local())
        .find(|i| i.ip().is_ipv4())
        .map(|i| (i.name.clone(), i.ip()))
}

/// The file a job is kept as: its own name made safe, then when it came.
fn file_name(job: &str, now: &Zoned) -> String {
    let job = job.rsplit(['/', '\\']).next().unwrap_or_default();
    let stem = match job.rsplit_once('.') {
        Some((
            stem,
            "pdf" | "doc" | "docx" | "xls" | "xlsx" | "ppt" | "pptx" | "txt" | "htm" | "html"
            | "png" | "jpg" | "jpeg" | "rtf" | "odt",
        )) => stem,
        _ => job,
    };
    let safe: String = stem
        .chars()
        .map(|c| {
            if c.is_control() || ":*?\"<>|".contains(c) {
                ' '
            } else {
                c
            }
        })
        .collect();
    let words: Vec<&str> = safe.trim_start_matches('.').split_whitespace().collect();
    let short: String = words.join(" ").chars().take(60).collect();
    let short = if short.trim().is_empty() {
        "Print"
    } else {
        short.trim()
    };
    format!("{short} {}", now.strftime("%Y-%m-%d %H%M"))
}

/// Keeps `document` in `folder`; its file name.
fn keep(folder: &Path, job: &str, document: &mut dyn Read) -> io::Result<String> {
    let mut input = BufReader::new(document.take(LONGEST + 1));
    let head = input.fill_buf()?;
    // What it is, whatever it says it is.
    let pdf = head.starts_with(b"%PDF");
    if !pdf && !head.starts_with(raster::PWG) && !head.starts_with(&raster::URF[..4]) {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "not a PDF or pages in pictures",
        ));
    }
    fs::create_dir_all(folder)?;
    let coming = folder.join(format!(".coming-{}", std::process::id()));
    let written = (|| {
        let mut out = BufWriter::new(File::create(&coming)?);
        if pdf {
            io::copy(&mut input, &mut out)?;
        } else {
            raster::to_pdf(&mut input, &mut out)?;
        }
        if input.into_inner().limit() == 0 {
            return Err(io::Error::new(
                io::ErrorKind::FileTooLarge,
                "too long a document",
            ));
        }
        out.into_inner()?.sync_all()
    })();
    if let Err(e) = written {
        fs::remove_file(&coming).ok();
        return Err(e);
    }
    let stem = file_name(job, &Zoned::now());
    let mut name = format!("{stem}.pdf");
    let mut n = 1;
    // Not over another: a link is only made where nothing is.
    while let Err(e) = fs::hard_link(&coming, folder.join(&name)) {
        if e.kind() != io::ErrorKind::AlreadyExists || n > 99 {
            fs::remove_file(&coming).ok();
            return Err(e);
        }
        n += 1;
        name = format!("{stem} ({n}).pdf");
    }
    fs::remove_file(&coming)?;
    Ok(name)
}

fn prints() -> Vec<Print> {
    let mut found: Vec<Print> = fs::read_dir(folder())
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|entry| {
            let path = entry.path();
            let meta = entry.metadata().ok()?;
            let name = path.file_name()?.to_str()?.to_owned();
            let time = meta
                .modified()
                .ok()?
                .duration_since(std::time::UNIX_EPOCH)
                .ok()?;
            (meta.is_file() && !name.starts_with('.')).then_some(Print {
                name,
                path: path.to_str()?.to_owned(),
                size: meta.len(),
                time: i64::try_from(time.as_secs()).ok()?,
            })
        })
        .collect();
    found.sort_by_key(|p| std::cmp::Reverse(p.time));
    found.truncate(SHOWN);
    found
}

/// Says on the Wi-Fi that the printer is there.
fn announce(
    interface: &str,
    address: SocketAddr,
    name: &str,
    uuid: &str,
) -> Result<ServiceDaemon, Fault> {
    let id = uuid.trim_start_matches("urn:uuid:");
    let formats = [ipp::PDF, ipp::PWG, ipp::URF].join(",");
    let urf = ipp::URF_SAYS.join(",");
    let product = format!("({})", ipp::MODEL);
    let says = [
        ("txtvers", "1"),
        ("qtotal", "1"),
        ("rp", "ipp/print"),
        ("ty", name),
        ("product", product.as_str()),
        ("pdl", formats.as_str()),
        ("URF", urf.as_str()),
        ("Color", "T"),
        ("Duplex", "F"),
        ("kind", "document"),
        ("PaperMax", "legal-A4"),
        ("UUID", id),
        ("priority", "50"),
    ];
    let mdns = ServiceDaemon::new()?;
    mdns.disable_interface(IfKind::All)?;
    mdns.enable_interface(IfKind::Name(interface.to_owned()))?;
    // `_universal` is what Apple's computers look for.
    let service = ServiceInfo::new(
        "_universal._sub._ipp._tcp.local.",
        name,
        &format!("sable-{}.local.", id.get(..8).unwrap_or("print")),
        address.ip(),
        address.port(),
        &says[..],
    )?;
    mdns.register(service)?;
    Ok(mdns)
}

fn uuid() -> Result<String, Fault> {
    let mut settings: Settings = service::load(FILE);
    if settings.uuid.is_empty() {
        let new = fs::read_to_string("/proc/sys/kernel/random/uuid")?;
        settings.uuid = format!("urn:uuid:{}", new.trim());
        service::save(FILE, &settings)?;
    }
    Ok(settings.uuid)
}

/// Answers computers with `printer`, keeping what they print in `folder`.
fn answer(
    shared: Shared,
    printer: Printer,
    folder: PathBuf,
    tell: fn(Result<String, String>),
) -> Arc<server::Answer> {
    let started = Instant::now();
    // One document at a time; others wait their turn.
    let printer = Mutex::new(printer);
    Arc::new(move |asked, document| {
        let up = i32::try_from(started.elapsed().as_secs())
            .unwrap_or(i32::MAX)
            .max(1);
        let mut printer = printer.lock().unwrap_or_else(PoisonError::into_inner);
        printer.answer(asked, up, &mut |job, _| {
            lock(&shared).coming = Some(job.to_owned());
            let kept = keep(&folder, job, document);
            let mut inner = lock(&shared);
            inner.coming = None;
            if let Some(on) = &mut inner.on {
                on.last = Instant::now();
            }
            drop(inner);
            let saved = kept.is_ok();
            tell(kept.map_err(|e| {
                marathon_rt::log::warn("sabled", format_args!("print: {e}"));
                job.to_owned()
            }));
            saved
        })
    })
}

fn tell(kept: Result<String, String>) {
    let (title, body) = match kept {
        Ok(name) => ("Printed to the phone", name),
        Err(job) => ("A print was not kept", job),
    };
    if let Err(e) = async_io::block_on(notify::show("printtogo", "transfer", title, &body)) {
        marathon_rt::log::warn("sabled", format_args!("print: {e}"));
    }
}

fn turn_on(shared: &Shared) -> Result<(), Off> {
    let (interface, ip) = wifi().ok_or(Off::Wifi)?;
    let start = || -> Result<On, Fault> {
        let (name, uuid) = (name(), uuid()?);
        let printer = Printer::new(
            name.clone(),
            format!("ipp://{ip}:{PORT}/ipp/print"),
            uuid.clone(),
        );
        let server = Server::start(
            SocketAddr::new(ip, PORT),
            answer(Arc::clone(shared), printer, folder(), tell),
        )?;
        let mdns = announce(&interface, server.address(), &name, &uuid)?;
        Ok(On {
            server,
            mdns,
            last: Instant::now(),
        })
    };
    let on = start().map_err(|e| {
        marathon_rt::log::warn("sabled", format_args!("print: {e}"));
        Off::Fault
    })?;
    lock(shared).on = Some(on);
    Ok(())
}

fn turn_off(shared: &Shared, why: Off) {
    let on = {
        let mut inner = lock(shared);
        inner.off = why;
        inner.on.take()
    };
    if let Some(on) = on {
        // Computers are told it went, rather than left to find out.
        if let Ok(done) = on.mdns.shutdown() {
            done.recv_timeout(Duration::from_secs(2)).ok();
        }
    }
}

/// Why it should not stay on, if so.
fn over(shared: &Shared) -> Option<Off> {
    let inner = lock(shared);
    let on = inner.on.as_ref()?;
    if wifi().map(|(_, ip)| ip) != Some(on.server.address().ip()) {
        return Some(Off::Wifi);
    }
    (inner.coming.is_none() && on.last.elapsed() >= IDLE).then_some(Off::Idle)
}

struct PrintToGo(Shared);

#[interface(name = "org.sableos.Print1")]
impl PrintToGo {
    /// Whether it is on, and what was printed, as JSON.
    async fn state(&self) -> fdo::Result<String> {
        service::used();
        let shared = Arc::clone(&self.0);
        blocking::unblock(move || {
            let prints = prints();
            let inner = lock(&shared);
            serde_json::to_string(&Said {
                on: inner.on.is_some(),
                off: inner.off,
                name: name(),
                left: inner.on.as_ref().map_or(0, |on| {
                    IDLE.saturating_sub(on.last.elapsed())
                        .as_secs()
                        .div_ceil(60)
                }),
                coming: inner.coming.clone(),
                prints,
            })
        })
        .await
        .map_err(failed)
    }

    async fn turn(&self, on: bool) {
        service::used();
        let shared = Arc::clone(&self.0);
        blocking::unblock(move || {
            turn_off(&shared, Off::Owner);
            if on {
                if let Err(why) = turn_on(&shared) {
                    lock(&shared).off = why;
                }
            }
        })
        .await;
    }

    async fn remove(&self, name: String) -> fdo::Result<()> {
        service::used();
        if name.contains('/') || name.starts_with('.') {
            return Err(fdo::Error::InvalidArgs("not a print".into()));
        }
        blocking::unblock(move || fs::remove_file(folder().join(name)))
            .await
            .map_err(failed)
    }
}

pub async fn serve() -> Result<(), Fault> {
    let shared = Shared::default();
    let watched = Arc::clone(&shared);
    let watch = async move {
        loop {
            Timer::after(Duration::from_secs(15)).await;
            let shared = Arc::clone(&watched);
            blocking::unblock(move || {
                if lock(&shared).on.is_some() {
                    service::used();
                }
                if let Some(why) = over(&shared) {
                    turn_off(&shared, why);
                }
            })
            .await;
        }
    };
    futures_lite::future::or(service::serve("Print", PrintToGo(shared)), watch).await
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;
    use jiff::civil::date;
    use std::io::Write as _;
    use std::net::TcpStream;

    #[test]
    fn files_are_named_after_the_job_and_the_time() {
        let now = date(2026, 12, 23)
            .at(13, 5, 0, 0)
            .to_zoned(jiff::tz::TimeZone::UTC)
            .unwrap();
        for (job, file) in [
            ("Boarding pass", "Boarding pass 2026-12-23 1305"),
            ("C:\\Users\\me\\Tax: 2026?.docx", "Tax 2026 2026-12-23 1305"),
            ("../../.bashrc", "bashrc 2026-12-23 1305"),
            ("v1.2 plan", "v1.2 plan 2026-12-23 1305"),
            (" / ", "Print 2026-12-23 1305"),
        ] {
            assert_eq!(file_name(job, &now), file);
        }
    }

    fn post(address: SocketAddr, body: &[u8], chunked: bool) -> ipp::Message {
        let mut stream = TcpStream::connect(address).unwrap();
        let head = "POST /ipp/print HTTP/1.1\r\nHost: x\r\nContent-Type: application/ipp\r\nConnection: close\r\n";
        if chunked {
            write!(
                stream,
                "{head}Expect: 100-continue\r\nTransfer-Encoding: chunked\r\n\r\n"
            )
            .unwrap();
            for chunk in body.chunks(700) {
                write!(stream, "{:x}\r\n", chunk.len()).unwrap();
                stream.write_all(chunk).unwrap();
                stream.write_all(b"\r\n").unwrap();
            }
            stream.write_all(b"0\r\n\r\n").unwrap();
        } else {
            write!(stream, "{head}Content-Length: {}\r\n\r\n", body.len()).unwrap();
            stream.write_all(body).unwrap();
        }
        let mut said = Vec::new();
        stream.read_to_end(&mut said).unwrap();
        // The last head's end is where the message starts.
        let at = said
            .windows(4)
            .enumerate()
            .filter(|(_, w)| w == b"\r\n\r\n")
            .map(|(i, _)| i + 4);
        let at = if chunked {
            at.take(2).last()
        } else {
            at.take(1).last()
        }
        .unwrap();
        ipp::Message::read(&mut &said[at..]).unwrap()
    }

    #[test]
    fn what_a_computer_prints_is_kept() {
        let dir = tempfile::tempdir().unwrap();
        let printer = Printer::new(
            "P".into(),
            "ipp://127.0.0.1/ipp/print".into(),
            "urn:uuid:1".into(),
        );
        let answer = answer(Shared::default(), printer, dir.path().join("kept"), |_| {});
        let server = Server::start("127.0.0.1:0".parse().unwrap(), answer).unwrap();
        let ask = |document: &[u8]| {
            let mut wire = ipp::tests::request(2, vec![]).to_bytes();
            wire.extend(document);
            wire
        };
        let pdf = [b"%PDF-1.7\n".as_slice(), &[b'x'; 5000]].concat();
        assert_eq!(
            post(server.address(), &ask(&pdf), true).code,
            ipp::status::OK
        );
        let pages = raster::tests::pwg(4, 1, 8, &[0, 3, 0x40]);
        assert_eq!(
            post(server.address(), &ask(&pages), false).code,
            ipp::status::OK
        );
        assert_eq!(
            post(server.address(), &ask(b"PK no document"), false).code,
            ipp::status::INTERNAL
        );
        let mut kept: Vec<_> = fs::read_dir(dir.path().join("kept"))
            .unwrap()
            .map(|e| e.unwrap().path())
            .collect();
        kept.sort_by_key(|p| p.metadata().unwrap().len());
        assert_eq!(kept.len(), 2, "{kept:?}");
        assert_eq!(fs::read(&kept[1]).unwrap(), pdf);
        assert!(fs::read(&kept[0]).unwrap().starts_with(b"%PDF-1.4"));

        // Off is off.
        let address = server.address();
        drop(server);
        std::thread::sleep(Duration::from_millis(100));
        assert!(TcpStream::connect(address).is_err());
    }
}
