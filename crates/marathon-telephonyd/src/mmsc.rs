//! What is said to a carrier's MMS centre: plain HTTP over one SIM's own
//! connection, whichever network the phone's other traffic goes by.

use std::fmt::Write as _;
use std::io::{Read, Write};
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr, UdpSocket};
use std::time::Duration;

use socket2::{Domain, Protocol, Socket, Type};

use crate::wifi;

/// As Android's own messages app says; some centres turn away what they
/// don't know.
const AGENT: &str = "Android MmsLib/1.0";
const MESSAGE: &str = "application/vnd.wap.mms-message";
const DNS_WAIT: Duration = Duration::from_secs(5);
const CONNECT_WAIT: Duration = Duration::from_secs(20);
const TRANSFER_WAIT: Duration = Duration::from_secs(60);
const LARGEST: u64 = 16 * 1024 * 1024;

/// How a centre is reached.
#[derive(Clone, Debug)]
pub enum Route {
    /// Over the SIM's own connection.
    Mobile(Link),
    /// Over the internet, through a tunnel to the carrier's access point.
    Internet { slot: i32, apn: String },
}

impl Route {
    fn connect(&self, host: &str, port: u16) -> Result<Socket, String> {
        let socket = match self {
            Self::Mobile(link) => link.connect(host, port)?,
            Self::Internet { slot, apn } => {
                let bare = host.trim_start_matches('[').trim_end_matches(']');
                async_io::block_on(wifi::reach(*slot, apn, bare, port))
                    .map_err(|e| format!("cannot reach {host} over the internet: {e}"))?
                    .into()
            }
        };
        socket
            .set_read_timeout(Some(TRANSFER_WAIT))
            .and_then(|()| socket.set_write_timeout(Some(TRANSFER_WAIT)))
            .map_err(|e| e.to_string())?;
        Ok(socket)
    }

    fn exchange(
        &self,
        proxy: &str,
        url: &Url,
        body: Option<&[u8]>,
    ) -> Result<(u16, String, Vec<u8>), String> {
        let (host, port) = if proxy.is_empty() {
            (url.host.clone(), url.port)
        } else {
            host_and_port(proxy, 8080).ok_or("not a proxy")?
        };
        let path = if proxy.is_empty() {
            url.path.clone()
        } else {
            format!("http://{}{}", url.authority(), url.path)
        };
        let mut request = format!(
            "{} {path} HTTP/1.1\r\nHost: {}\r\nUser-Agent: {AGENT}\r\nAccept: */*, {MESSAGE}\r\nConnection: close\r\n",
            if body.is_some() { "POST" } else { "GET" },
            url.authority(),
        );
        if let Some(body) = body {
            write!(
                request,
                "Content-Type: {MESSAGE}\r\nContent-Length: {}\r\n",
                body.len()
            )
            .map_err(|e| e.to_string())?;
        }
        request += "\r\n";
        let mut stream = self.connect(&host, port)?;
        let lost = |e: std::io::Error| format!("{host} broke off: {e}");
        stream.write_all(request.as_bytes()).map_err(lost)?;
        stream.write_all(body.unwrap_or_default()).map_err(lost)?;
        let mut answer = Vec::new();
        // Some close hard once all is said.
        let read = stream.take(LARGEST).read_to_end(&mut answer);
        parse(&answer).ok_or_else(|| match read {
            Err(e) => lost(e),
            Ok(_) => format!("{host} gave half an answer"),
        })
    }

    /// Fetches `url`, or sends `body` there: what the centre answers.
    pub fn talk(&self, proxy: &str, url: &str, body: Option<&[u8]>) -> Result<Vec<u8>, Failure> {
        let mut url = Url::parse(url).map_err(Failure::Final)?;
        for _ in 0..4 {
            let (status, moved, answer) =
                self.exchange(proxy, &url, body).map_err(Failure::ForNow)?;
            match status {
                200..=299 => return Ok(answer),
                301 | 302 | 303 | 307 | 308 if body.is_none() => {
                    url = Url::parse(&moved).map_err(Failure::Final)?;
                }
                404 | 410 => return Err(Failure::Final(format!("{}: HTTP {status}", url.host))),
                _ => return Err(Failure::ForNow(format!("{}: HTTP {status}", url.host))),
            }
        }
        Err(Failure::Final(format!(
            "{} sends round in circles",
            url.host
        )))
    }
}

/// A connection of a SIM's.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Link {
    pub interface: String,
    pub dns: Vec<IpAddr>,
    pub v4: bool,
    pub v6: bool,
}

impl Link {
    fn socket(&self, to: &SocketAddr, kind: Type, protocol: Protocol) -> std::io::Result<Socket> {
        let socket = Socket::new(Domain::for_address(*to), kind, Some(protocol))?;
        if !self.interface.is_empty() {
            socket.bind_device(Some(self.interface.as_bytes()))?;
        }
        Ok(socket)
    }

    fn ask(&self, server: IpAddr, name: &str, kind: u16) -> std::io::Result<Vec<IpAddr>> {
        let server = SocketAddr::new(server, 53);
        let socket: UdpSocket = self.socket(&server, Type::DGRAM, Protocol::UDP)?.into();
        socket.set_read_timeout(Some(DNS_WAIT))?;
        socket.connect(server)?;
        let id = std::process::id().to_be_bytes();
        let id = [id[2], id[3]];
        socket.send(&question(id, name, kind))?;
        let mut answer = [0; 4096];
        let length = socket.recv(&mut answer)?;
        Ok(addresses(&answer[..length], id))
    }

    /// The addresses of a host, by the SIM's own name servers: many centres
    /// have a name inside the carrier's network only.
    fn resolve(&self, host: &str) -> Result<Vec<IpAddr>, String> {
        let bare = host.trim_start_matches('[').trim_end_matches(']');
        if let Ok(address) = bare.parse() {
            return Ok(vec![address]);
        }
        let mut last = "no name servers".to_owned();
        for server in &self.dns {
            let kinds = [(self.v4, 1), (self.v6, 28)];
            for (_, kind) in kinds.iter().filter(|(there, _)| *there) {
                match self.ask(*server, host, *kind) {
                    Ok(found) if !found.is_empty() => return Ok(found),
                    Ok(_) => "no address".clone_into(&mut last),
                    Err(e) => last = e.to_string(),
                }
            }
        }
        Err(format!("cannot find {host}: {last}"))
    }

    fn connect(&self, host: &str, port: u16) -> Result<Socket, String> {
        let mut last = String::new();
        for address in self.resolve(host)? {
            let to = SocketAddr::new(address, port);
            let stream = self
                .socket(&to, Type::STREAM, Protocol::TCP)
                .and_then(|socket| {
                    socket.connect_timeout(&to.into(), CONNECT_WAIT)?;
                    Ok(socket)
                });
            match stream {
                Ok(stream) => return Ok(stream),
                Err(e) => last = e.to_string(),
            }
        }
        Err(format!("cannot reach {host}: {last}"))
    }
}

/// Why nothing came of it, and whether another try may do.
#[derive(Debug, PartialEq, Eq)]
pub enum Failure {
    ForNow(String),
    Final(String),
}

#[derive(Debug, PartialEq, Eq)]
struct Url {
    host: String,
    port: u16,
    path: String,
}

fn host_and_port(authority: &str, port: u16) -> Option<(String, u16)> {
    let (host, port) = match authority.rsplit_once(':') {
        Some((host, number)) if !number.ends_with(']') => (host, number.parse().ok()?),
        _ => (authority, port),
    };
    let fits = !host.is_empty()
        && host
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"-_.:[]".contains(&b));
    fits.then(|| (host.to_owned(), port))
}

impl Url {
    fn parse(url: &str) -> Result<Self, String> {
        let wrong = || format!("not an address of an MMS centre: {url:?}");
        let rest = url
            .get(..7)
            .filter(|scheme| scheme.eq_ignore_ascii_case("http://"))
            .and_then(|_| url.get(7..))
            .ok_or_else(wrong)?;
        let at = rest.find(['/', '?']).unwrap_or(rest.len());
        let (authority, path) = rest.split_at(at);
        let (host, port) = host_and_port(authority, 80).ok_or_else(wrong)?;
        // Nothing that would end the request's line.
        if !path.bytes().all(|b| b.is_ascii_graphic()) {
            return Err(wrong());
        }
        let path = if path.starts_with('/') {
            path.to_owned()
        } else {
            format!("/{path}")
        };
        Ok(Self { host, port, path })
    }

    fn authority(&self) -> String {
        if self.port == 80 {
            self.host.clone()
        } else {
            format!("{}:{}", self.host, self.port)
        }
    }
}

/// A DNS query, `kind` 1 for IPv4 and 28 for IPv6.
fn question(id: [u8; 2], name: &str, kind: u16) -> Vec<u8> {
    let mut query = vec![id[0], id[1], 1, 0, 0, 1, 0, 0, 0, 0, 0, 0];
    for label in name.trim_end_matches('.').split('.') {
        let label = &label.as_bytes()[..label.len().min(63)];
        query.push(u8::try_from(label.len()).unwrap_or_default());
        query.extend(label);
    }
    query.push(0);
    query.extend(kind.to_be_bytes());
    query.extend([0, 1]);
    query
}

/// Past a name in a DNS answer.
fn after_name(answer: &[u8], mut at: usize) -> Option<usize> {
    loop {
        match *answer.get(at)? {
            0 => return Some(at + 1),
            0xC0.. => return Some(at + 2),
            length => at += usize::from(length) + 1,
        }
    }
}

/// The addresses in a DNS answer to the query `id`.
fn addresses(answer: &[u8], id: [u8; 2]) -> Vec<IpAddr> {
    let word = |at: usize| Some(u16::from_be_bytes([*answer.get(at)?, *answer.get(at + 1)?]));
    let mut found = Vec::new();
    let mut read = || {
        if answer.get(..2)? != id || word(2)? & 0x8000 == 0 {
            return None;
        }
        let mut at = 12;
        for _ in 0..word(4)? {
            at = after_name(answer, at)? + 4;
        }
        for _ in 0..word(6)? {
            at = after_name(answer, at)?;
            let (kind, length) = (word(at)?, usize::from(word(at + 8)?));
            let data = answer.get(at + 10..at + 10 + length)?;
            if let (1, Ok(v4)) = (kind, <[u8; 4]>::try_from(data)) {
                found.push(IpAddr::V4(Ipv4Addr::from(v4)));
            } else if let (28, Ok(v6)) = (kind, <[u8; 16]>::try_from(data)) {
                found.push(IpAddr::V6(Ipv6Addr::from(v6)));
            }
            at += 10 + length;
        }
        Some(())
    };
    read();
    found
}

/// An HTTP answer's status, its `Location` and its body; None if it is cut.
fn parse(answer: &[u8]) -> Option<(u16, String, Vec<u8>)> {
    let end = answer.windows(4).position(|w| w == b"\r\n\r\n")?;
    let head = std::str::from_utf8(&answer[..end]).ok()?;
    let body = &answer[end + 4..];
    let mut lines = head.split("\r\n");
    let status = lines.next()?.split(' ').nth(1)?.parse().ok()?;
    if status == 100 {
        return parse(body);
    }
    let header = |name: &str| {
        head.split("\r\n").skip(1).find_map(|line| {
            let (key, value) = line.split_once(':')?;
            key.eq_ignore_ascii_case(name).then(|| value.trim())
        })
    };
    let body = if header("Transfer-Encoding").is_some_and(|e| e.eq_ignore_ascii_case("chunked")) {
        chunks(body)?
    } else if let Some(length) = header("Content-Length") {
        body.get(..length.parse().ok()?)?.to_vec()
    } else {
        body.to_vec()
    };
    Some((
        status,
        header("Location").unwrap_or_default().to_owned(),
        body,
    ))
}

fn chunks(mut body: &[u8]) -> Option<Vec<u8>> {
    let mut whole = Vec::new();
    loop {
        let end = body.windows(2).position(|w| w == b"\r\n")?;
        let line = std::str::from_utf8(&body[..end]).ok()?;
        let length = usize::from_str_radix(line.split(';').next()?.trim(), 16).ok()?;
        body = &body[end + 2..];
        if length == 0 {
            return Some(whole);
        }
        whole.extend(body.get(..length)?);
        body = body.get(length.checked_add(2)?..)?;
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    #[test]
    fn an_address_is_taken_apart() {
        let url = Url::parse("HTTP://mms.example.net/mms/wapenc?T=1").unwrap();
        assert_eq!((url.host.as_str(), url.port), ("mms.example.net", 80));
        assert_eq!(url.path, "/mms/wapenc?T=1");
        let url = Url::parse("http://10.0.0.1:8002").unwrap();
        assert_eq!(
            (url.authority().as_str(), url.path.as_str()),
            ("10.0.0.1:8002", "/")
        );
        for wrong in [
            "",
            "file:///etc/passwd",
            "https://mms.example.net/",
            "http://",
            "http://a b/",
            "http://a/\r\nHost: b",
            "http://a:99999/",
        ] {
            assert!(Url::parse(wrong).is_err(), "{wrong:?}");
        }
    }

    #[test]
    fn a_name_server_answers_with_an_alias_and_an_address() {
        let mut answer = question([1, 2], "mms.example.net", 1);
        answer[2] = 0x81;
        answer[7] = 2;
        answer.extend([0xC0, 12, 0, 5, 0, 1, 0, 0, 0, 9, 0, 4, 1, b'a', 0xC0, 16]);
        answer.extend([0xC0, 45, 0, 1, 0, 1, 0, 0, 0, 9, 0, 4, 10, 1, 2, 3]);
        let found = [IpAddr::from([10, 1, 2, 3])];
        assert_eq!(addresses(&answer, [1, 2]), found);
        assert_eq!(addresses(&answer, [1, 3]), [] as [IpAddr; 0]);
        for end in 0..answer.len() {
            assert_eq!(addresses(&answer[..end], [1, 2]), [] as [IpAddr; 0]);
        }
    }

    #[test]
    fn an_answer_is_whole_or_none() {
        let plain = b"HTTP/1.1 200 OK\r\ncontent-length: 3\r\n\r\nabcd";
        assert_eq!(parse(plain), Some((200, String::new(), b"abc".to_vec())));
        assert_eq!(parse(&plain[..plain.len() - 2]), None);
        let chunked =
            b"HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3;x\r\nabc\r\n1\r\nd\r\n0\r\n\r\n";
        assert_eq!(parse(chunked), Some((200, String::new(), b"abcd".to_vec())));
        assert_eq!(parse(&chunked[..chunked.len() - 12]), None);
    }

    /// A centre on this machine that answers each request with the next of
    /// `answers`, and what it was asked.
    fn centre(answers: Vec<&'static [u8]>) -> (String, std::thread::JoinHandle<Vec<String>>) {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap().to_string();
        let asked = std::thread::spawn(move || {
            answers
                .into_iter()
                .map(|answer| {
                    let (mut stream, _) = listener.accept().unwrap();
                    let mut request = Vec::new();
                    let mut buffer = [0; 4096];
                    while !request.ends_with(b"\r\n\r\n") && !request.ends_with(b"BODY") {
                        let length = stream.read(&mut buffer).unwrap();
                        request.extend(&buffer[..length]);
                    }
                    stream.write_all(answer).unwrap();
                    String::from_utf8(request).unwrap()
                })
                .collect()
        });
        (address, asked)
    }

    const HERE: Route = Route::Mobile(Link {
        interface: String::new(),
        dns: Vec::new(),
        v4: true,
        v6: false,
    });

    #[test]
    fn a_message_is_fetched_where_the_centre_sends() {
        let (address, asked) = centre(vec![
            b"HTTP/1.1 302 Found\r\nLocation: http://mms.example/two\r\n\r\n",
            b"HTTP/1.1 200 OK\r\nContent-Length: 3\r\n\r\nMMS",
        ]);
        let got = HERE.talk(&address, "http://mms.example/one", None);
        assert_eq!(got, Ok(b"MMS".to_vec()));
        let asked = asked.join().unwrap();
        assert!(
            asked[0].starts_with("GET http://mms.example/one HTTP/1.1\r\nHost: mms.example\r\n")
        );
        assert!(asked[1].starts_with("GET http://mms.example/two "));
    }

    #[test]
    fn a_message_is_sent_without_a_proxy() {
        let (address, asked) = centre(vec![b"HTTP/1.0 200 OK\r\n\r\nfine"]);
        let got = HERE.talk("", &format!("http://{address}/mms"), Some(b"BODY"));
        assert_eq!(got, Ok(b"fine".to_vec()));
        let asked = asked.join().unwrap();
        assert!(asked[0].starts_with("POST /mms HTTP/1.1\r\n"));
        assert!(asked[0].contains("Content-Length: 4\r\n"));
        assert!(asked[0].contains("Content-Type: application/vnd.wap.mms-message\r\n"));
    }

    #[test]
    fn a_message_that_is_gone_is_not_asked_for_again() {
        let (address, asked) = centre(vec![b"HTTP/1.1 404 Not Found\r\n\r\n"]);
        let got = HERE.talk("", &format!("http://{address}/mms"), None);
        assert!(matches!(got, Err(Failure::Final(_))));
        asked.join().unwrap();
        let got = HERE.talk("", &format!("http://{address}/mms"), None);
        assert!(matches!(got, Err(Failure::ForNow(_))));
    }
}
