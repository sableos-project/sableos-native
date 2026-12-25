//! `org.sableos.News`: headlines for Cosgrove, from the RSS and Atom feeds
//! the owner chose. Every feed gives the same thing to everyone who asks;
//! what the owner asked about is looked for here, on the phone.

use std::collections::BTreeMap;

use jiff::Timestamp;
use marathon_rt::daemon::Shared;
use serde::{Deserialize, Serialize};
use zbus::{fdo, interface};

use crate::podcasts::words;
use crate::service::{self, failed};
use crate::{web, Fault};

const FEEDS: &str = "news-feeds.json";
const FILE: &str = "news.json";
/// Headlines read this long ago, in seconds, are read again when asked for:
/// afterwards, or first when they are old.
const STALE: i64 = 30 * 60;
const OLD: i64 = 6 * 3600;
/// Not fetched by the timer once nobody asked for this long.
const FORGOTTEN: i64 = 7 * 86_400;
/// Headlines kept of a feed, for this long.
const KEPT: usize = 40;
const NEWS: i64 = 4 * 86_400;
const MOST_FEEDS: usize = 30;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
struct Feed {
    name: String,
    url: String,
}

#[derive(Debug, Serialize, Deserialize)]
struct Feeds(Vec<Feed>);

impl Default for Feeds {
    fn default() -> Self {
        let feed = |name: &str, url: &str| Feed {
            name: name.into(),
            url: url.into(),
        };
        Self(vec![
            feed("NPR", "https://feeds.npr.org/1002/rss.xml"),
            feed(
                "PBS News",
                "https://www.pbs.org/newshour/feeds/rss/headlines",
            ),
            feed("Axios", "https://api.axios.com/feed/"),
            feed("Yahoo News", "https://news.yahoo.com/rss/topstories"),
            feed("TechCrunch", "https://techcrunch.com/feed/"),
            feed(
                "Ars Technica",
                "https://feeds.arstechnica.com/arstechnica/index",
            ),
            feed("Engadget", "https://www.engadget.com/rss.xml"),
            feed("ESPN", "https://www.espn.com/espn/rss/news"),
            feed(
                "Cricinfo",
                "https://www.cricinfo.com/rss/content/story/feeds/0.xml",
            ),
        ])
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
struct Headline {
    title: String,
    url: String,
    about: String,
    source: String,
    /// Seconds since the epoch; 0 when the feed does not say.
    date: i64,
}

#[derive(Debug, Default, Serialize, Deserialize)]
#[serde(default)]
struct Paper {
    fetched: i64,
    asked: i64,
    /// By the feed's address, as each feed orders them.
    headlines: BTreeMap<String, Vec<Headline>>,
}

fn now() -> i64 {
    Timestamp::now().as_second()
}

fn date(text: &str) -> i64 {
    jiff::fmt::rfc2822::DateTimeParser::new()
        .relaxed_weekday(true)
        .parse_timestamp(text)
        .or_else(|_| text.parse::<Timestamp>())
        .map_or(0, Timestamp::as_second)
}

fn line(html: &str) -> String {
    words(html).split_whitespace().collect::<Vec<_>>().join(" ")
}

/// The name a feed gives itself, and its headlines.
fn read(text: &str) -> Result<(String, Vec<Headline>), Fault> {
    let document = web::xml(text)?;
    let root = document.root_element();
    let channel = web::children(root, "channel").next().unwrap_or(root);
    // RSS 1.0 has its items beside the channel, Atom has entries.
    let items: Vec<_> = [(channel, "item"), (root, "item"), (root, "entry")]
        .into_iter()
        .map(|(node, name)| web::children(node, name).collect::<Vec<_>>())
        .find(|items| !items.is_empty())
        .ok_or("this is not a news feed")?;
    let headlines = items
        .into_iter()
        .filter_map(|item| {
            let url = web::children(item, "link")
                .find(|l| l.attribute("rel").is_none_or(|r| r == "alternate"))
                .map(|l| {
                    l.attribute("href")
                        .or_else(|| l.text())
                        .unwrap_or_default()
                        .trim()
                        .to_owned()
                })?;
            let title = line(&web::said(item, "title"));
            let when = ["pubDate", "published", "date", "updated"]
                .into_iter()
                .map(|n| web::said(item, n))
                .find(|d| !d.is_empty())
                .unwrap_or_default();
            let about = ["description", "summary"]
                .into_iter()
                .map(|n| line(&web::said(item, n)))
                .find(|d| !d.is_empty())
                .unwrap_or_default();
            let web = url.starts_with("https://") || url.starts_with("http://");
            (web && !title.is_empty()).then(|| Headline {
                title,
                url,
                about: about.chars().take(400).collect(),
                source: String::new(),
                date: date(&when),
            })
        })
        .take(KEPT)
        .collect();
    Ok((line(&web::said(channel, "title")), headlines))
}

/// Up to `most` headlines, the first of each feed before the second of any,
/// about `about` unless that is empty.
fn pick(feeds: &[Feed], paper: &Paper, about: &str, most: usize, now: i64) -> Vec<Headline> {
    let wanted: Vec<String> = about
        .to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| w.chars().count() > 1 && !["the", "of", "in", "and"].contains(w))
        .map(str::to_owned)
        .collect();
    if !about.is_empty() && wanted.is_empty() {
        return Vec::new();
    }
    let fits = |h: &&Headline| {
        let text = format!("{} {}", h.title, h.about).to_lowercase();
        let said: Vec<&str> = text.split(|c: char| !c.is_alphanumeric()).collect();
        // "Ukraine" is in "Ukrainian" too, "AI" only as a word of its own.
        wanted.iter().all(|w| {
            said.iter()
                .any(|s| *s == w || (w.chars().count() > 3 && s.starts_with(w.as_str())))
        }) && (h.date == 0 || h.date > now - NEWS)
    };
    let mut columns: Vec<_> = feeds
        .iter()
        .filter_map(|f| paper.headlines.get(&f.url).map(|h| (f, h)))
        .map(|(f, h)| h.iter().filter(fits).map(move |h| (f, h)))
        .collect();
    let mut picked: Vec<Headline> = Vec::new();
    loop {
        let row: Vec<_> = columns.iter_mut().filter_map(Iterator::next).collect();
        if row.is_empty() {
            return picked;
        }
        for (feed, headline) in row {
            let same = |p: &Headline| {
                p.url == headline.url || p.title.eq_ignore_ascii_case(&headline.title)
            };
            if !picked.iter().any(same) {
                picked.push(Headline {
                    source: feed.name.clone(),
                    ..headline.clone()
                });
            }
            if picked.len() >= most {
                return picked;
            }
        }
    }
}

/// Reads every feed again, all at once. One that fails keeps what it had.
fn fetch() -> Result<(), Fault> {
    let Feeds(feeds) = service::load(FEEDS);
    let read: Vec<_> = std::thread::scope(|s| {
        #[allow(clippy::needless_collect, reason = "all start before any is waited on")]
        let going: Vec<_> = feeds
            .iter()
            .map(|f| {
                s.spawn(|| {
                    (
                        f.url.clone(),
                        web::page(&f.url).and_then(|t| self::read(&t)),
                    )
                })
            })
            .collect();
        going.into_iter().filter_map(|g| g.join().ok()).collect()
    });
    let mut paper: Paper = service::load(FILE);
    let mut worked = feeds.is_empty();
    for (url, found) in read {
        match found {
            Ok((_, headlines)) => {
                worked = true;
                paper.headlines.insert(url, headlines);
            }
            Err(e) => marathon_rt::log::warn("news", format_args!("{url}: {e}")),
        }
    }
    paper
        .headlines
        .retain(|url, _| feeds.iter().any(|f| f.url == *url));
    if !worked {
        return Err("no feed could be read".into());
    }
    paper.fetched = now();
    service::save(FILE, &paper)
}

/// Run by the timer, so that the headlines are there when asked for.
pub async fn refresh() -> Result<(), Fault> {
    blocking::unblock(|| {
        let paper: Paper = service::load(FILE);
        if now() - paper.asked > FORGOTTEN {
            return Ok(());
        }
        fetch()
    })
    .await
}

struct News(Shared<()>);

impl News {
    /// One at a time: each reads and writes the files.
    async fn with<R: Send + 'static>(
        &self,
        work: impl FnOnce() -> Result<R, Fault> + Send + 'static,
    ) -> fdo::Result<R> {
        service::used();
        self.0
            .with(move |()| work().map_err(|e| e.to_string()))
            .await
            .map_err(failed)
    }
}

#[interface(name = "org.sableos.News1")]
impl News {
    /// Up to `most` headlines, about something unless `about` is empty:
    /// `{"fetched", "headlines": [{"title", "url", "about", "source",
    /// "date"}]}`, `fetched` in seconds since the epoch. Without `online`,
    /// from what the phone has.
    async fn headlines(&self, about: String, most: u32, online: bool) -> fdo::Result<String> {
        let (answer, stale) = self
            .with(move || {
                let mut paper: Paper = service::load(FILE);
                if online && now() - paper.fetched > OLD {
                    // Without a connection, the old ones are still the news.
                    let fetched = fetch();
                    paper = service::load(FILE);
                    if paper.headlines.is_empty() {
                        fetched?;
                    }
                }
                let asked = now();
                paper.asked = asked;
                service::save(FILE, &paper)?;
                let Feeds(feeds) = service::load(FEEDS);
                let most = usize::try_from(most)?.min(50);
                let answer = serde_json::json!({
                    "fetched": paper.fetched,
                    "headlines": pick(&feeds, &paper, about.trim(), most, asked),
                });
                let stale = online && asked - paper.fetched > STALE;
                Ok((answer.to_string(), stale))
            })
            .await?;
        if stale {
            let shared = self.0.clone();
            blocking::unblock(move || {
                async_io::block_on(shared.with(|()| {
                    if let Err(e) = fetch() {
                        marathon_rt::log::warn("news", format_args!("{e}"));
                    }
                }));
            })
            .detach();
        }
        Ok(answer)
    }

    /// The feeds, `[{"name", "url"}]`, in the owner's order.
    async fn feeds(&self) -> fdo::Result<String> {
        self.with(|| Ok(serde_json::to_string(&service::load::<Feeds>(FEEDS))?))
            .await
    }

    /// Adds the feed at `url` once it has been read; its name.
    async fn add(&self, url: String) -> fdo::Result<String> {
        self.with(move || {
            let url = url.trim();
            let url = if url.contains("://") {
                url.to_owned()
            } else {
                format!("https://{url}")
            };
            let Feeds(mut feeds) = service::load(FEEDS);
            if feeds.iter().any(|f| f.url == url) {
                return Err("it is in the list already".into());
            }
            if feeds.len() >= MOST_FEEDS {
                return Err("the list is full".into());
            }
            let (name, headlines) = read(&web::page(&url)?)?;
            let name = if name.is_empty() {
                url.split('/').nth(2).unwrap_or(&url).to_owned()
            } else {
                name.chars().take(60).collect()
            };
            feeds.push(Feed {
                name: name.clone(),
                url: url.clone(),
            });
            service::save(FEEDS, &Feeds(feeds))?;
            let mut paper: Paper = service::load(FILE);
            paper.headlines.insert(url, headlines);
            service::save(FILE, &paper)?;
            Ok(name)
        })
        .await
    }

    async fn remove(&self, url: String) -> fdo::Result<()> {
        self.with(move || {
            let Feeds(mut feeds) = service::load(FEEDS);
            feeds.retain(|f| f.url != url);
            service::save(FEEDS, &Feeds(feeds))
        })
        .await
    }
}

pub async fn serve() -> Result<(), Fault> {
    service::serve("News", News(Shared::new(()))).await
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    const RSS: &str = r#"<?xml version="1.0"?><rss version="2.0"><channel><title>One News</title>
<link>https://one.example/</link>
<item><title>Ukrainian grain &amp; ships</title><link>https://one.example/1</link>
<description>&lt;p&gt;A  port &lt;b&gt;opens&lt;/b&gt;.&lt;/p&gt;</description>
<pubDate>Thu, 24 Dec 2026 18:13:24 -0500</pubDate></item>
<item><title>Snow in Albany</title><link>https://one.example/2</link></item>
<item><title>No address</title></item></channel></rss>"#;

    const ATOM: &str = r#"<feed xmlns="http://www.w3.org/2005/Atom"><title>Two</title>
<entry><title>An aide resigns</title><link rel="self" href="https://two.example/x"/>
<link rel="alternate" href="https://two.example/1"/><updated>2026-12-24T10:00:00Z</updated>
<summary>Said a spokesman.</summary></entry>
<entry><title>snow in Albany</title><link href="https://two.example/2"/></entry></feed>"#;

    #[test]
    fn feeds_of_both_kinds_are_read() {
        let (name, rss) = read(RSS).unwrap();
        assert_eq!((name.as_str(), rss.len()), ("One News", 2));
        assert_eq!(rss[0].title, "Ukrainian grain & ships");
        assert_eq!(rss[0].about, "A port opens.");
        assert_eq!(rss[0].date, date("2026-12-24T23:13:24Z"));
        // As ESPN dates its stories.
        let day = date("Fri, 25 Dec 2026 01:12:30 EST");
        assert_eq!(day, date("2026-12-25T06:12:30Z"));
        let (name, atom) = read(ATOM).unwrap();
        assert_eq!(name, "Two");
        assert_eq!(atom[0].url, "https://two.example/1");
        assert_eq!(atom[0].date, date("2026-12-24T10:00:00Z"));
        assert!(read("<html><body>Hello</body></html>").is_err());
    }

    #[test]
    fn headlines_take_turns_and_can_be_about_something() {
        let feed = |name: &str, url: &str| Feed {
            name: name.into(),
            url: url.into(),
        };
        let feeds = [feed("One", "1"), feed("Two", "2"), feed("Gone", "3")];
        let paper = Paper {
            headlines: BTreeMap::from([
                ("1".into(), read(RSS).unwrap().1),
                ("2".into(), read(ATOM).unwrap().1),
            ]),
            ..Paper::default()
        };
        let day = date("2026-12-25T00:00:00Z");
        let titles = |about: &str, most, now| -> Vec<String> {
            pick(&feeds, &paper, about, most, now)
                .into_iter()
                .map(|h| format!("{}: {}", h.source, h.title))
                .collect()
        };
        assert_eq!(
            titles("", 5, day),
            [
                "One: Ukrainian grain & ships",
                "Two: An aide resigns",
                "One: Snow in Albany"
            ],
            "the same headline once"
        );
        assert_eq!(titles("", 1, day).len(), 1);
        assert_eq!(titles("Ukrain", 5, day).len(), 1);
        assert!(
            titles("AI", 5, day).is_empty(),
            "not in \"aide\" or \"said\""
        );
        assert_eq!(titles("snow Albany", 5, day), ["One: Snow in Albany"]);
        assert_eq!(titles("", 5, day + 10 * 86_400), ["One: Snow in Albany"]);
    }
}
