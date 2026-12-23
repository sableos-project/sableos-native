//! POP3 (RFC 1939), for providers without IMAP. Mail is copied to the
//! phone and stays on the server, unless the account says that what is
//! deleted here goes there too.

use std::collections::{HashMap, HashSet};
use std::time::Duration;

use futures_lite::io::{AsyncBufReadExt, AsyncReadExt, BufReader};
use futures_lite::AsyncWriteExt;
use marathon_rt::daemon::Shared;

use crate::imap::{self, Failure, Stream, WHOLE_BELOW, WINDOW};
use crate::store::{Account, Store};

/// How long the server may take over one answer.
const PATIENCE: Duration = Duration::from_mins(2);
/// The longest line kept of an answer that is one line.
const LINE: u64 = 4096;

pub struct Pop(BufReader<Stream>);

impl Pop {
    async fn line(&mut self) -> Result<String, Failure> {
        let mut out = Vec::new();
        let mut limited = (&mut self.0).take(LINE);
        let read = limited.read_until(b'\n', &mut out);
        match marathon_rt::io::timeout(PATIENCE, read).await {
            None => Err(Failure::Offline("the server did not answer".into())),
            Some(Ok(0)) => Err(Failure::Offline("the server closed the connection".into())),
            Some(Ok(_)) => Ok(String::from_utf8_lossy(&out).trim_end().to_owned()),
            Some(Err(e)) => Err(e.into()),
        }
    }

    async fn answer(&mut self) -> Result<String, Failure> {
        let line = self.line().await?;
        match line.strip_prefix("+OK") {
            Some(rest) => Ok(rest.trim().to_owned()),
            None => Err(Failure::Server(
                line.trim_start_matches("-ERR").trim().to_owned(),
            )),
        }
    }

    async fn ask(&mut self, command: &str) -> Result<String, Failure> {
        // A line break in a password would start a command of its own.
        if command.contains(['\r', '\n']) {
            return Err(Failure::Login("not a password for POP3".into()));
        }
        self.0
            .get_mut()
            .write_all(format!("{command}\r\n").as_bytes())
            .await?;
        self.0.get_mut().flush().await?;
        self.answer().await
    }

    /// The lines after an answer, up to the one that is a dot.
    async fn body(&mut self) -> Result<Vec<u8>, Failure> {
        let mut out = Vec::new();
        let read = async {
            loop {
                let start = out.len();
                if self.0.read_until(b'\n', &mut out).await? == 0 {
                    return Err(Failure::Offline("the server closed the connection".into()));
                }
                if out.get(start) == Some(&b'.') {
                    if matches!(out.get(start + 1..), Some(b"\r\n" | b"\n")) {
                        out.truncate(start);
                        return Ok(());
                    }
                    out.remove(start);
                }
            }
        };
        marathon_rt::io::timeout(PATIENCE * 5, read)
            .await
            .unwrap_or_else(|| Err(Failure::Offline("the server did not answer".into())))?;
        Ok(out)
    }

    /// `1 name` lines, by message number.
    async fn listing(&mut self, command: &str) -> Result<Vec<(u32, String)>, Failure> {
        self.ask(command).await?;
        let body = self.body().await?;
        Ok(String::from_utf8_lossy(&body)
            .lines()
            .filter_map(|l| {
                let (n, rest) = l.trim().split_once(' ')?;
                Some((n.parse().ok()?, rest.trim().to_owned()))
            })
            .collect())
    }

    async fn message(&mut self, number: u32, whole: bool) -> Result<Vec<u8>, Failure> {
        self.ask(&if whole {
            format!("RETR {number}")
        } else {
            format!("TOP {number} 0")
        })
        .await?;
        self.body().await
    }

    async fn number(&mut self, name: &str) -> Result<Option<u32>, Failure> {
        let all = self.listing("UIDL").await?;
        Ok(all.into_iter().find(|(_, u)| u == name).map(|(n, _)| n))
    }

    /// Ends the session, which is when what was deleted goes.
    pub async fn quit(mut self) {
        self.ask("QUIT").await.ok();
    }
}

async fn sign_in(account: &Account, secret: &str) -> Result<Pop, Failure> {
    let server = &account.imap;
    let mut plain = imap::tcp(&server.host, server.port).await?;
    let stream = match server.security % 10 {
        1 => imap::wrap(&server.host, plain).await?,
        2 => {
            imap::line(&mut plain).await?;
            plain.write_all(b"STLS\r\n").await?;
            let reply = imap::line(&mut plain).await?;
            if !reply.starts_with("+OK") {
                return Err(Failure::Server(format!("STLS refused: {}", reply.trim())));
            }
            imap::wrap(&server.host, plain).await?
        }
        _ => Stream::Left(plain),
    };
    let mut pop = Pop(BufReader::new(stream));
    if server.security % 10 != 2 {
        pop.answer().await?;
    }
    let refused = |e| match e {
        Failure::Server(m) => Failure::Login(m),
        other => other,
    };
    pop.ask(&format!("USER {}", account.username))
        .await
        .map_err(refused)?;
    pop.ask(&format!("PASS {secret}")).await.map_err(refused)?;
    Ok(pop)
}

pub async fn session(account: &Account) -> Result<Pop, Failure> {
    let secret = crate::secrets::credential(account)
        .await
        .map_err(Failure::Login)?;
    sign_in(account, &secret).await
}

fn stored(e: impl std::fmt::Display) -> Failure {
    Failure::Server(e.to_string())
}

/// What the server has that the phone has not, oldest first, into the
/// Inbox; the ids of what is new since the last time.
pub async fn sync(pop: &mut Pop, store: &Shared<Store>, account: i64) -> Result<Vec<i64>, Failure> {
    store
        .with(move |s| s.pop_folders(account))
        .await
        .map_err(stored)?;
    let names = pop.listing("UIDL").await?;
    let sizes: HashMap<u32, String> = pop.listing("LIST").await?.into_iter().collect();
    let on_server: HashSet<String> = names.iter().map(|(_, u)| u.clone()).collect();
    let known = store
        .with(move |s| s.pop_known(account, &on_server))
        .await
        .map_err(stored)?;
    // A server's messages stand in the order they came. Older ones than the
    // phone has are not news, and a first sync takes only the newest.
    let after = names
        .iter()
        .rposition(|(_, u)| known.contains(u))
        .map_or_else(
            || names.len().saturating_sub(WINDOW as usize),
            |last| last + 1,
        );
    let mut added = Vec::new();
    for (number, name) in names.into_iter().skip(after) {
        let size: u32 = sizes.get(&number).and_then(|s| s.parse().ok()).unwrap_or(0);
        let raw = pop.message(number, size < WHOLE_BELOW).await?;
        let id = store
            .with(move |s| s.pop_insert(account, &name, &raw))
            .await
            .map_err(stored)?;
        added.extend(id);
    }
    store
        .with(move |s| s.pop_count(account))
        .await
        .map_err(stored)?;
    Ok(if known.is_empty() { Vec::new() } else { added })
}

/// The whole message, for one kept only by its headers.
pub async fn whole(pop: &mut Pop, name: &str) -> Result<Vec<u8>, Failure> {
    match pop.number(name).await? {
        Some(n) => pop.message(n, true).await,
        None => Err(Failure::Server("the server no longer has it".into())),
    }
}

/// Gone from the server once the session ends.
pub async fn delete(pop: &mut Pop, name: &str) -> Result<(), Failure> {
    if let Some(n) = pop.number(name).await? {
        pop.ask(&format!("DELE {n}")).await?;
    }
    Ok(())
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::indexing_slicing, reason = "tests")]
mod tests {
    use super::*;
    use std::io::{BufRead, BufReader as Lines, Write};
    use std::net::TcpListener;
    use std::path::Path;
    use std::sync::{Arc, Mutex};

    use crate::store::Server;

    type Box_ = Arc<Mutex<Vec<(String, String)>>>;

    /// A POP3 server with `mail`, name and text, on a port of its own.
    fn serve(mail: &Box_) -> u16 {
        let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let port = listener.local_addr().unwrap().port();
        let mail = Arc::clone(mail);
        std::thread::spawn(move || {
            for socket in listener.incoming() {
                let mut out = socket.unwrap();
                let mut lines = Lines::new(out.try_clone().unwrap()).lines();
                let mut doomed = Vec::new();
                out.write_all(b"+OK ready\r\n").unwrap();
                while let Some(Ok(l)) = lines.next() {
                    let (verb, arg) = l.split_once(' ').unwrap_or((&l, ""));
                    let n = || arg.split(' ').next().unwrap().parse::<usize>().unwrap() - 1;
                    let held = mail.lock().unwrap().clone();
                    let list = |f: &dyn Fn(&(String, String)) -> String| {
                        let rows: Vec<String> = held
                            .iter()
                            .enumerate()
                            .map(|(i, m)| format!("{} {}\r\n", i + 1, f(m)))
                            .collect();
                        format!("+OK\r\n{}.\r\n", rows.concat())
                    };
                    let reply = match verb {
                        "PASS" if arg != "right" => "-ERR no\r\n".to_owned(),
                        "UIDL" => list(&|m| m.0.clone()),
                        "LIST" => list(&|m| m.1.len().to_string()),
                        "RETR" => {
                            format!("+OK\r\n{}\r\n.\r\n", held[n()].1.replace("\r\n.", "\r\n.."))
                        }
                        "DELE" => {
                            doomed.push(held[n()].0.clone());
                            "+OK\r\n".to_owned()
                        }
                        _ => "+OK\r\n".to_owned(),
                    };
                    if verb == "QUIT" {
                        mail.lock().unwrap().retain(|m| !doomed.contains(&m.0));
                    }
                    out.write_all(reply.as_bytes()).unwrap();
                    if verb == "QUIT" {
                        break;
                    }
                }
            }
        });
        port
    }

    fn mail(name: &str) -> (String, String) {
        (
            name.to_owned(),
            format!("From: a@example.com\r\nSubject: {name}\r\n\r\nHello\r\n.dot\r\nbye"),
        )
    }

    fn account(port: u16) -> Account {
        Account {
            id: 1,
            username: "me".into(),
            imap: Server {
                host: "127.0.0.1".into(),
                port,
                security: 10,
            },
            ..Account::default()
        }
    }

    #[test]
    fn mail_comes_once_and_stays_on_the_server() {
        let held: Box_ = Arc::new(Mutex::new(vec![mail("one"), mail("two")]));
        let a = account(serve(&held));
        assert!(a.pop() && !a.deletes_on_server());
        let store = Shared::new(Store::open(Path::new(":memory:")).unwrap());
        async_io::block_on(async {
            let sync = || async {
                let mut pop = sign_in(&a, "right").await.unwrap();
                let fresh = sync(&mut pop, &store, 1).await.unwrap();
                pop.quit().await;
                fresh
            };
            let subjects = |folder: &'static str| {
                let store = &store;
                async move {
                    let rows = store.with(move |s| s.messages(1, folder)).await.unwrap();
                    rows.len()
                }
            };
            // The first sync's mail is not news; what follows is.
            assert_eq!(sync().await, Vec::<i64>::new());
            assert_eq!(subjects("INBOX").await, 2);
            held.lock().unwrap().push(mail("three"));
            let fresh = sync().await;
            assert_eq!(fresh.len(), 1);
            let raw = store.with(move |s| s.raw(fresh[0])).await.unwrap().unwrap();
            let text = String::from_utf8(raw).unwrap();
            assert!(text.contains("\r\n.dot\r\nbye"), "{text}");

            // Moved here, it is not fetched again, nor when the server's
            // older mail goes.
            let id = fresh_id(&store).await;
            store
                .with(move |s| s.pop_move(1, id, "Trash"))
                .await
                .unwrap();
            held.lock().unwrap().remove(0);
            assert_eq!(sync().await, Vec::<i64>::new());
            assert_eq!(subjects("INBOX").await, 2);
            assert_eq!(subjects("Trash").await, 1);
            assert_eq!(held.lock().unwrap().len(), 2);
        });
    }

    async fn fresh_id(store: &Shared<Store>) -> i64 {
        store
            .with(|s| s.messages(1, "INBOX"))
            .await
            .unwrap()
            .iter()
            .map(|m| <&str>::try_from(&m["messageId"]).unwrap().parse().unwrap())
            .max()
            .unwrap()
    }

    #[test]
    fn a_wrong_password_is_a_failed_sign_in() {
        let a = account(serve(&Arc::default()));
        let failed = async_io::block_on(sign_in(&a, "wrong")).err().unwrap();
        assert_eq!(failed.reason(), "login");
        let failed = async_io::block_on(sign_in(&a, "right\r\nDELE 1"))
            .err()
            .unwrap();
        assert_eq!(failed.reason(), "login");
    }

    #[test]
    fn deleting_there_is_by_name() {
        let held: Box_ = Arc::new(Mutex::new(vec![mail("one"), mail("two")]));
        let a = account(serve(&held));
        async_io::block_on(async {
            let mut pop = sign_in(&a, "right").await.unwrap();
            delete(&mut pop, "two").await.unwrap();
            delete(&mut pop, "gone").await.unwrap();
            assert!(whole(&mut pop, "one").await.unwrap().starts_with(b"From:"));
            pop.quit().await;
        });
        assert_eq!(*held.lock().unwrap(), vec![mail("one")]);
    }
}
