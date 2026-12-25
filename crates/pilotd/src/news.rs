// SPDX-FileCopyrightText: 2026 SableOS contributors
// SPDX-License-Identifier: Apache-2.0

//! Headlines from the RSS feeds the person chose. `org.sableos.News` reads
//! and keeps them; where it is not installed there are none, and the news
//! is a web search as before.

use serde::{Deserialize, Serialize};

const BUS: &str = "org.sableos.News";
const PATH: &str = "/org/sableos/News";
const INTERFACE: &str = "org.sableos.News1";

/// How many are shown at a time: one of each feed there is at first.
pub const SHOWN: u32 = 9;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Headline {
    pub title: String,
    pub url: String,
    pub source: String,
    /// Unix seconds; 0 when the feed does not say.
    #[serde(rename(deserialize = "date"))]
    pub at: i64,
}

#[derive(Deserialize)]
struct Paper {
    headlines: Vec<Headline>,
}

/// The service, over a session bus of its own when there is none yet.
pub struct News(pub Option<zbus::Connection>);

impl News {
    async fn proxy(&self) -> zbus::Result<zbus::Proxy<'static>> {
        let bus = match &self.0 {
            Some(bus) => bus.clone(),
            None => zbus::Connection::session().await?,
        };
        zbus::Proxy::new(&bus, BUS, PATH, INTERFACE).await
    }

    /// Up to [`SHOWN`], about `about` unless it is empty. `online`: the
    /// feeds may be read again when these are old.
    pub async fn headlines(&self, about: &str, online: bool) -> zbus::Result<Vec<Headline>> {
        let text: String = self
            .proxy()
            .await?
            .call("Headlines", &(about, SHOWN, online))
            .await?;
        let paper: Paper =
            serde_json::from_str(&text).map_err(|e| zbus::Error::Failure(e.to_string()))?;
        Ok(paper.headlines)
    }

    /// Opens a headline in the browser, through the shell.
    pub async fn open(&self, url: &str) -> bool {
        match &self.0 {
            Some(session) => crate::onscreen::open_url(session, url).await,
            None => false,
        }
    }

    /// The feeds as JSON, `[{"name", "url"}]`.
    pub async fn feeds(&self) -> zbus::Result<String> {
        self.proxy().await?.call("Feeds", &()).await
    }

    /// Adds a feed once it has been read; its name.
    pub async fn add(&self, url: &str) -> zbus::Result<String> {
        self.proxy().await?.call("Add", &(url,)).await
    }

    pub async fn remove(&self, url: &str) -> zbus::Result<()> {
        self.proxy().await?.call("Remove", &(url,)).await
    }
}

/// Whether the service answered that no feed could be read, not that there
/// is no such service.
pub fn unread(e: &zbus::Error) -> bool {
    match e {
        zbus::Error::MethodError(name, ..) => name.as_str() == "org.freedesktop.DBus.Error.Failed",
        zbus::Error::FDO(e) => matches!(**e, zbus::fdo::Error::Failed(_)),
        _ => false,
    }
}

/// The headlines in words, for speech and the conversation.
pub fn said(headlines: &[Headline]) -> String {
    headlines
        .iter()
        .map(|h| {
            let end = if h.title.ends_with(['.', '?', '!']) {
                ""
            } else {
                "."
            };
            format!("{}: {}{end}", h.source, h.title)
        })
        .collect::<Vec<_>>()
        .join("\n")
}
