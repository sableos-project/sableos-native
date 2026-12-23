//! The little of HTTP/1.1 that IPP goes over, on the phone's own Wi-Fi
//! address: nothing reaches it from the mobile network.

use std::io::{self, BufRead, BufReader, BufWriter, Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Arc;
use std::time::Duration;

use super::ipp::Message;

/// Computers served at a time.
const MOST: usize = 4;
const WAIT: Duration = Duration::from_secs(60);
const LINE: u64 = 8192;
const LINES: usize = 100;

/// Answers a message; the document that follows it is still to be read.
pub type Answer = dyn Fn(&Message, &mut dyn Read) -> Message + Send + Sync;

/// Listens until it is dropped.
pub struct Server {
    address: SocketAddr,
    stopped: Arc<AtomicBool>,
}

impl Server {
    pub fn start(address: SocketAddr, answer: Arc<Answer>) -> io::Result<Self> {
        let listener = TcpListener::bind(address)?;
        let address = listener.local_addr()?;
        let stopped = Arc::new(AtomicBool::new(false));
        let stop = Arc::clone(&stopped);
        std::thread::spawn(move || {
            let busy = Arc::new(AtomicUsize::new(0));
            for client in listener.incoming() {
                if stop.load(Ordering::Relaxed) {
                    return;
                }
                let Ok(client) = client else { continue };
                if busy.fetch_add(1, Ordering::Relaxed) >= MOST {
                    // It asks again.
                    busy.fetch_sub(1, Ordering::Relaxed);
                    continue;
                }
                let (answer, busy, stop) =
                    (Arc::clone(&answer), Arc::clone(&busy), Arc::clone(&stop));
                std::thread::spawn(move || {
                    // A computer that goes away mid-print is its own affair.
                    serve(&client, &answer, &stop).ok();
                    busy.fetch_sub(1, Ordering::Relaxed);
                });
            }
        });
        Ok(Self { address, stopped })
    }

    pub fn address(&self) -> SocketAddr {
        self.address
    }
}

impl Drop for Server {
    fn drop(&mut self) {
        self.stopped.store(true, Ordering::Relaxed);
        // The listener waits for a call: this is one.
        TcpStream::connect_timeout(&self.address, Duration::from_secs(1)).ok();
    }
}

fn bad(what: &str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, what.to_owned())
}

fn line(input: &mut impl BufRead) -> io::Result<String> {
    let mut line = Vec::new();
    input.by_ref().take(LINE).read_until(b'\n', &mut line)?;
    if line.pop() != Some(b'\n') {
        return Err(bad("a line without an end"));
    }
    if line.last() == Some(&b'\r') {
        line.pop();
    }
    Ok(String::from_utf8_lossy(&line).into_owned())
}

struct Head {
    method: String,
    path: String,
    fields: Vec<(String, String)>,
}

impl Head {
    /// The next request's, `None` once the computer has no more.
    fn read(input: &mut impl BufRead) -> io::Result<Option<Self>> {
        if input.fill_buf()?.is_empty() {
            return Ok(None);
        }
        let first = line(input)?;
        let mut words = first.split(' ');
        let (Some(method), Some(path), Some(_)) = (words.next(), words.next(), words.next()) else {
            return Err(bad("not a request"));
        };
        let mut fields = Vec::new();
        loop {
            let line = line(input)?;
            if line.is_empty() {
                break;
            }
            if fields.len() == LINES {
                return Err(bad("too many fields"));
            }
            if let Some((name, value)) = line.split_once(':') {
                fields.push((name.trim().to_ascii_lowercase(), value.trim().to_owned()));
            }
        }
        Ok(Some(Self {
            method: method.to_owned(),
            path: path.split('?').next().unwrap_or_default().to_owned(),
            fields,
        }))
    }

    fn field(&self, name: &str) -> &str {
        self.fields
            .iter()
            .find(|(n, _)| n == name)
            .map_or("", |(_, v)| v)
    }
}

/// A request's body, as long as its head says or in chunks.
struct Body<'a, R> {
    input: &'a mut R,
    left: u64,
    chunks: bool,
}

impl<'a, R: BufRead> Body<'a, R> {
    fn new(input: &'a mut R, head: &Head) -> io::Result<Self> {
        let chunks = head
            .field("transfer-encoding")
            .to_ascii_lowercase()
            .contains("chunked");
        let length = head.field("content-length");
        let left = match length {
            _ if chunks => 0,
            "" => 0,
            n => n
                .parse()
                .map_err(|_not_one| bad("a length that is no number"))?,
        };
        Ok(Self {
            input,
            left,
            chunks,
        })
    }
}

impl<R: BufRead> Read for Body<'_, R> {
    fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
        if self.left == 0 && self.chunks && !buffer.is_empty() {
            let size = line(self.input)?;
            let size = size.split(';').next().unwrap_or_default().trim();
            self.left =
                u64::from_str_radix(size, 16).map_err(|_not_one| bad("a chunk of no size"))?;
            if self.left == 0 {
                self.chunks = false;
                while !line(self.input)?.is_empty() {}
            }
        }
        if self.left == 0 || buffer.is_empty() {
            return Ok(0);
        }
        let most = buffer
            .len()
            .min(usize::try_from(self.left).unwrap_or(usize::MAX));
        let n = self.input.read(&mut buffer[..most])?;
        if n == 0 {
            return Err(io::ErrorKind::UnexpectedEof.into());
        }
        self.left -= n as u64;
        if self.left == 0 && self.chunks {
            line(self.input)?;
        }
        Ok(n)
    }
}

fn serve(client: &TcpStream, answer: &Arc<Answer>, stop: &AtomicBool) -> io::Result<()> {
    client.set_read_timeout(Some(WAIT))?;
    client.set_write_timeout(Some(WAIT))?;
    client.set_nodelay(true)?;
    let mut input = BufReader::with_capacity(64 << 10, client);
    let mut output = BufWriter::new(client);
    while let Some(head) = Head::read(&mut input)? {
        if stop.load(Ordering::Relaxed) {
            return Ok(());
        }
        if head.field("expect").eq_ignore_ascii_case("100-continue") {
            output.write_all(b"HTTP/1.1 100 Continue\r\n\r\n")?;
            output.flush()?;
        }
        let mut body = Body::new(&mut input, &head)?;
        let ours = matches!(head.path.as_str(), "/" | "/ipp/print");
        let (status, kind, said) = match head.method.as_str() {
            "POST" if ours && head.field("content-type").starts_with("application/ipp") => {
                let asked = Message::read(&mut body)?;
                (
                    "200 OK",
                    "application/ipp",
                    answer(&asked, &mut body).to_bytes(),
                )
            }
            "GET" | "HEAD" => ("200 OK", "text/plain", b"Sable Print To Go\n".to_vec()),
            "POST" => ("400 Bad Request", "text/plain", Vec::new()),
            _ => ("405 Method Not Allowed", "text/plain", Vec::new()),
        };
        // The next request starts where this one's body ends.
        io::copy(&mut body, &mut io::sink())?;
        let last = head.field("connection").eq_ignore_ascii_case("close");
        write!(
            output,
            "HTTP/1.1 {status}\r\nContent-Type: {kind}\r\nContent-Length: {}\r\nConnection: {}\r\nServer: Sable Print To Go\r\n\r\n",
            said.len(),
            if last { "close" } else { "keep-alive" }
        )?;
        if head.method != "HEAD" {
            output.write_all(&said)?;
        }
        output.flush()?;
        if last {
            break;
        }
    }
    Ok(())
}
