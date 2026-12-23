//! What a POP3 account keeps: the server has one folder and no flags, so
//! the folders, what is read and where a message was moved are the phone's.

use std::collections::HashSet;

use rusqlite::{params, OptionalExtension};

use super::Store;

pub(super) const TABLE: &str = "CREATE TABLE IF NOT EXISTS pop
    (account INTEGER, uidl TEXT, uid INTEGER, PRIMARY KEY (account, uidl));";

pub const INBOX: &str = "INBOX";
const SENT: &str = "Sent";

impl Store {
    pub fn pop_folders(&mut self, account: i64) -> rusqlite::Result<()> {
        self.set_folders(
            account,
            &[
                (INBOX.to_owned(), "inbox"),
                (SENT.to_owned(), "sent"),
                ("Archive".to_owned(), "archive"),
                ("Trash".to_owned(), "trash"),
            ],
        )
    }

    /// The server's names (UIDL) for the messages the phone has had, those
    /// since deleted here included. Names the server dropped are forgotten,
    /// their messages stay.
    pub fn pop_known(
        &mut self,
        account: i64,
        server: &HashSet<String>,
    ) -> rusqlite::Result<HashSet<String>> {
        let tx = self.db.transaction()?;
        let all: HashSet<String> = {
            let mut q = tx.prepare("SELECT uidl FROM pop WHERE account = ?1")?;
            let rows = q
                .query_map([account], |r| r.get(0))?
                .collect::<rusqlite::Result<_>>()?;
            rows
        };
        for gone in all.difference(server) {
            tx.execute(
                "DELETE FROM pop WHERE account = ?1 AND uidl = ?2",
                params![account, gone],
            )?;
        }
        tx.commit()?;
        Ok(all)
    }

    fn pop_next(&self, account: i64) -> rusqlite::Result<u32> {
        self.db.query_row(
            "SELECT 1 + MAX((SELECT COALESCE(MAX(uid), 0) FROM pop WHERE account = ?1),
                            (SELECT COALESCE(MAX(uid), 0) FROM messages WHERE account = ?1))",
            [account],
            |r| r.get(0),
        )
    }

    /// A message from the server into the Inbox; its id.
    pub fn pop_insert(
        &self,
        account: i64,
        uidl: &str,
        raw: &[u8],
    ) -> rusqlite::Result<Option<i64>> {
        let uid = self.pop_next(account)?;
        let id = self.insert(account, INBOX, uid, false, raw)?;
        self.db.execute(
            "INSERT OR REPLACE INTO pop (account, uidl, uid) VALUES (?1, ?2, ?3)",
            params![account, uidl, uid],
        )?;
        Ok(id)
    }

    /// The server's name for a message, while it has it.
    pub fn pop_name(&self, account: i64, uid: u32) -> rusqlite::Result<Option<String>> {
        self.db
            .query_row(
                "SELECT uidl FROM pop WHERE account = ?1 AND uid = ?2",
                params![account, uid],
                |r| r.get(0),
            )
            .optional()
    }

    pub fn pop_sent(&self, account: i64, raw: &[u8]) -> rusqlite::Result<()> {
        let uid = self.pop_next(account)?;
        self.insert(account, SENT, uid, true, raw)?;
        self.pop_count(account)
    }

    pub fn pop_move(&self, account: i64, id: i64, to: &str) -> rusqlite::Result<()> {
        self.db.execute(
            "UPDATE messages SET folder = ?2 WHERE id = ?1",
            params![id, to],
        )?;
        self.pop_count(account)
    }

    /// The folders' counts, from the messages here.
    pub fn pop_count(&self, account: i64) -> rusqlite::Result<()> {
        self.db
            .execute(
                "UPDATE folders SET
                     total = (SELECT COUNT(*) FROM messages m
                              WHERE m.account = folders.account AND m.folder = folders.path),
                     unread = (SELECT COUNT(*) FROM messages m
                               WHERE m.account = folders.account AND m.folder = folders.path AND NOT m.seen)
                 WHERE account = ?1",
                [account],
            )
            .map(drop)
    }
}
