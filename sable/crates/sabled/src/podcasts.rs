//! `org.sableos.Podcasts`: the shows the owner follows, their episodes and
//! where the owner is in each. Shows are found in Apple's public directory,
//! which needs no account; everything else comes from the show itself.

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, PoisonError};

use jiff::Timestamp;
use marathon_rt::daemon::Shared;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use zbus::{fdo, interface};

use crate::reader::markup;
use crate::service::{self, failed};
use crate::{web, Fault};

const FILE: &str = "podcasts.json";
const DIRECTORY: &str = "https://itunes.apple.com/search?media=podcast&limit=40&term=";
/// Episodes kept of a show, the newest.
const KEPT: usize = 300;
/// The longest episode saved, in bytes.
const LARGEST: u64 = 2 << 30;
/// Shows looked at again when they were last read this long ago, in seconds.
const STALE: i64 = 3600;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
struct Episode {
    /// The feed's own name for it.
    id: String,
    title: String,
    /// When it came out, in seconds since the epoch.
    date: i64,
    /// How long it is, in seconds; 0 when the feed does not say.
    length: u32,
    url: String,
    notes: String,
    /// The file it was saved in, or "".
    file: String,
    /// Where the owner is, in seconds.
    place: u32,
    heard: bool,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
struct Show {
    name: String,
    author: String,
    art: String,
    about: String,
    checked: i64,
    /// Why it could not be read the last time, or "".
    fault: String,
    /// The newest first.
    episodes: Vec<Episode>,
}

type Shows = BTreeMap<String, Show>;

#[derive(Serialize)]
struct Listed<'a> {
    feed: &'a str,
    name: &'a str,
    author: &'a str,
    art: &'a str,
    fault: &'a str,
    /// Episodes not heard.
    new: usize,
    latest: i64,
}

#[derive(Serialize)]
struct Told<'a> {
    feed: &'a str,
    show: &'a str,
    art: &'a str,
    /// How much of it has come in, in percent; -1 when it is not being saved.
    saving: i32,
    #[serde(flatten)]
    episode: &'a Episode,
}

#[derive(Debug, PartialEq, Serialize)]
struct Found {
    feed: String,
    name: String,
    author: String,
    art: String,
}

/// "1:02:03", "62:03" or "3723" in seconds.
fn seconds(text: &str) -> u32 {
    text.trim().split(':').fold(0_u32, |sum, part| {
        let whole = part.split('.').next().unwrap_or_default();
        sum.saturating_mul(60)
            .saturating_add(whole.trim().parse().unwrap_or(0))
    })
}

/// HTML as plain paragraphs.
fn words(html: &str) -> String {
    let text: Vec<String> = markup::blocks(html)
        .iter()
        .map(|b| markup::plain(&b.text))
        .filter(|t| !t.trim().is_empty())
        .collect();
    let mut text = text.join("\n");
    if let Some((end, _)) = text.char_indices().nth(4000) {
        text.truncate(end);
        text.push('…');
    }
    text
}

fn read(feed: &str) -> Result<Show, Fault> {
    let document = web::xml(feed)?;
    let channel = web::children(document.root_element(), "channel")
        .next()
        .ok_or("this is not a podcast")?;
    // Both "image" with a "url" in it, and iTunes's with an address.
    let art = |node: roxmltree::Node<'_, '_>| {
        web::children(node, "image")
            .find_map(|i| i.attribute("href").map(str::to_owned))
            .or_else(|| {
                web::children(node, "image")
                    .map(|i| web::said(i, "url"))
                    .find(|u| !u.is_empty())
            })
            .unwrap_or_default()
    };
    let mut episodes: Vec<Episode> = web::children(channel, "item")
        .filter_map(|item| {
            let url = web::children(item, "enclosure")
                .find(|e| !e.attribute("type").unwrap_or_default().starts_with("image"))?
                .attribute("url")?
                .trim()
                .to_owned();
            let guid = web::said(item, "guid");
            let date = web::said(item, "pubDate");
            let notes = ["description", "encoded", "summary"]
                .into_iter()
                .map(|n| web::said(item, n))
                .max_by_key(String::len)
                .unwrap_or_default();
            Some(Episode {
                id: if guid.is_empty() { url.clone() } else { guid },
                title: words(&web::said(item, "title")).replace('\n', " "),
                date: jiff::fmt::rfc2822::DateTimeParser::new()
                    .relaxed_weekday(true)
                    .parse_timestamp(date.as_str())
                    .map_or(0, Timestamp::as_second),
                length: seconds(&web::said(item, "duration")),
                url,
                notes: words(&notes),
                ..Episode::default()
            })
        })
        .collect();
    episodes.sort_by_key(|e| std::cmp::Reverse(e.date));
    Ok(Show {
        name: web::said(channel, "title"),
        author: web::said(channel, "author"),
        art: art(channel),
        about: words(&web::said(channel, "description")),
        checked: Timestamp::now().as_second(),
        fault: String::new(),
        episodes,
    })
}

impl Show {
    /// What a feed says now, with what the owner did with its episodes. Of a
    /// show followed just now only the newest episode counts as new.
    fn update(&mut self, mut now: Self) {
        let first = self.checked == 0;
        for (n, episode) in now.episodes.iter_mut().enumerate() {
            match self.episodes.iter().find(|e| e.id == episode.id) {
                Some(old) => {
                    episode.file.clone_from(&old.file);
                    (episode.place, episode.heard) = (old.place, old.heard);
                    if episode.length == 0 {
                        episode.length = old.length;
                    }
                }
                None => episode.heard = first && n > 0,
            }
        }
        now.episodes.truncate(KEPT);
        // One that was saved stays when the feed drops it.
        let gone: Vec<Episode> = self
            .episodes
            .iter()
            .filter(|e| !e.file.is_empty() && now.episodes.iter().all(|n| n.id != e.id))
            .cloned()
            .collect();
        now.episodes.extend(gone);
        *self = now;
    }

    fn episode(&mut self, id: &str) -> Option<&mut Episode> {
        self.episodes.iter_mut().find(|e| e.id == id)
    }
}

/// Apple's answer.
fn found(json: &str) -> Result<Vec<Found>, Fault> {
    let answer: Value = serde_json::from_str(json)?;
    let text = |v: &Value, key: &str| v[key].as_str().unwrap_or_default().to_owned();
    Ok(answer["results"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|show| Found {
            feed: text(show, "feedUrl"),
            name: text(show, "collectionName"),
            author: text(show, "artistName"),
            art: text(show, "artworkUrl100"),
        })
        .filter(|f| !f.feed.is_empty())
        .collect())
}

fn show<'a>(shows: &'a mut Shows, feed: &str) -> Result<&'a mut Show, Fault> {
    shows
        .get_mut(feed)
        .ok_or_else(|| "this show is not followed".into())
}

/// The folder of a show's saved episodes. It is in Music, which the Media
/// app sees.
fn folder(name: &str) -> PathBuf {
    service::folder("MUSIC", "Music")
        .join("Podcasts")
        .join(web::file_name(name))
}

/// The file an episode is saved in, one that is not there.
fn file(folder: &Path, episode: &Episode) -> PathBuf {
    let address = episode.url.split(['?', '#']).next().unwrap_or_default();
    let ending = Path::new(address)
        .extension()
        .and_then(|e| e.to_str())
        .map(str::to_ascii_lowercase)
        .filter(|e| ["mp3", "m4a", "aac", "ogg", "opus", "mp4", "m4b"].contains(&e.as_str()))
        .unwrap_or_else(|| "mp3".into());
    let name = web::file_name(&episode.title);
    (1..1000)
        .map(|n| match n {
            1 => folder.join(format!("{name}.{ending}")),
            n => folder.join(format!("{name} {n}.{ending}")),
        })
        .find(|p| !p.exists())
        .unwrap_or_default()
}

/// What is being saved: the feed, the episode and how much, in percent. One
/// that is taken out stops.
type Saving = Arc<Mutex<BTreeMap<(String, String), i32>>>;

struct Podcasts {
    shows: Shared<Shows>,
    saving: Saving,
    reading: Arc<AtomicBool>,
}

impl Podcasts {
    async fn with<R: Send + 'static>(
        &self,
        job: impl FnOnce(&mut Shows) -> Result<R, Fault> + Send + 'static,
    ) -> fdo::Result<R> {
        service::used();
        self.shows.with(move |s| job(s).map_err(failed)).await
    }

    async fn change<R: Send + 'static>(
        &self,
        job: impl FnOnce(&mut Shows) -> Result<R, Fault> + Send + 'static,
    ) -> fdo::Result<R> {
        self.with(move |shows| {
            let answer = job(shows)?;
            service::save(FILE, shows)?;
            Ok(answer)
        })
        .await
    }

    /// Reads these feeds again, one after another.
    async fn read_again(shows: Shared<Shows>, feeds: Vec<String>) -> Result<(), Fault> {
        for feed in feeds {
            service::used();
            let address = feed.clone();
            let now = blocking::unblock(move || read(&web::text(&address)?)).await;
            shows
                .with(move |shows| {
                    // It may have been left in the meantime.
                    let Some(show) = shows.get_mut(&feed) else {
                        return Ok(());
                    };
                    match now {
                        Ok(now) => show.update(now),
                        Err(e) => show.fault = e.to_string(),
                    }
                    service::save(FILE, shows)
                })
                .await?;
        }
        Ok(())
    }
}

fn percent(done: u64, whole: u64) -> i32 {
    i32::try_from((done * 100).checked_div(whole).unwrap_or(0).min(99)).unwrap_or(0)
}

#[interface(name = "org.sableos.Podcasts1")]
impl Podcasts {
    /// The shows followed as a JSON list, the one with the newest episode
    /// first.
    async fn shows(&self) -> fdo::Result<String> {
        self.with(|shows| {
            let mut listed: Vec<Listed<'_>> = shows
                .iter()
                .map(|(feed, show)| Listed {
                    feed,
                    name: &show.name,
                    author: &show.author,
                    art: &show.art,
                    fault: &show.fault,
                    new: show.episodes.iter().filter(|e| !e.heard).count(),
                    latest: show.episodes.first().map_or(0, |e| e.date),
                })
                .collect();
            listed.sort_by_key(|l| std::cmp::Reverse(l.latest));
            Ok(serde_json::to_string(&listed)?)
        })
        .await
    }

    /// The episodes of a show, or with "" those of all shows that are not
    /// heard, as a JSON list, the newest first.
    async fn episodes(&self, feed: String) -> fdo::Result<String> {
        let saving = self
            .saving
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone();
        self.with(move |shows| {
            let mut told: Vec<Told<'_>> = shows
                .iter()
                .filter(|(f, _)| feed.is_empty() || **f == feed)
                .flat_map(|(feed, show)| {
                    let saving = &saving;
                    show.episodes.iter().map(move |episode| Told {
                        feed,
                        show: &show.name,
                        art: &show.art,
                        saving: saving
                            .get(&(feed.clone(), episode.id.clone()))
                            .copied()
                            .unwrap_or(-1),
                        episode,
                    })
                })
                .filter(|t| !feed.is_empty() || !t.episode.heard)
                .collect();
            told.sort_by_key(|t| std::cmp::Reverse(t.episode.date));
            told.truncate(KEPT);
            Ok(serde_json::to_string(&told)?)
        })
        .await
    }

    /// Shows with these words, as a JSON list; or the show at an address.
    async fn search(&self, words: String) -> fdo::Result<String> {
        service::used();
        blocking::unblock(move || {
            let words = words.trim();
            let shows = if words.contains("://") {
                let show = read(&web::text(words)?)?;
                vec![Found {
                    feed: words.to_owned(),
                    name: show.name,
                    author: show.author,
                    art: show.art,
                }]
            } else {
                found(&web::text(&format!("{DIRECTORY}{}", web::query(words)))?)?
            };
            Ok::<_, Fault>(serde_json::to_string(&shows)?)
        })
        .await
        .map_err(failed)
    }

    /// Follows the show at `feed`, once it can be read.
    async fn follow(&self, feed: String) -> fdo::Result<()> {
        service::used();
        let address = feed.clone();
        let now = blocking::unblock(move || read(&web::text(&address)?))
            .await
            .map_err(failed)?;
        self.change(move |shows| {
            shows.entry(feed).or_default().update(now);
            Ok(())
        })
        .await
    }

    /// Follows it no more. What was saved of it goes too.
    async fn leave(&self, feed: String) -> fdo::Result<()> {
        self.saving
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .retain(|(f, _), _| *f != feed);
        self.change(move |shows| {
            for episode in shows.remove(&feed).unwrap_or_default().episodes {
                if !episode.file.is_empty() {
                    std::fs::remove_file(&episode.file).ok();
                }
            }
            Ok(())
        })
        .await
    }

    /// Looks for new episodes: of every show with `all`, else of those not
    /// looked at for an hour. Whether it is looking; `busy` tells when it is
    /// done.
    async fn refresh(&self, all: bool) -> fdo::Result<bool> {
        let before = Timestamp::now().as_second() - STALE;
        let feeds = self
            .with(move |shows| {
                Ok(shows
                    .iter()
                    .filter(|(_, s)| all || s.checked < before)
                    .map(|(feed, _)| feed.clone())
                    .collect::<Vec<_>>())
            })
            .await?;
        if feeds.is_empty() || self.reading.swap(true, Ordering::AcqRel) {
            return Ok(self.reading.load(Ordering::Acquire));
        }
        let (shows, reading) = (self.shows.clone(), Arc::clone(&self.reading));
        std::thread::spawn(move || {
            if let Err(e) = async_io::block_on(Self::read_again(shows, feeds)) {
                marathon_rt::log::warn("podcasts", format_args!("{e}"));
            }
            reading.store(false, Ordering::Release);
        });
        Ok(true)
    }

    /// Whether shows are being read or episodes saved.
    fn busy(&self) -> bool {
        self.reading.load(Ordering::Acquire)
            || !self
                .saving
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .is_empty()
    }

    /// Saves an episode on the phone; `episodes` tells how far it is.
    async fn save(&self, feed: String, id: String) -> fdo::Result<()> {
        let key = (feed.clone(), id.clone());
        let (episode, folder) = self
            .with(move |shows| {
                let show = show(shows, &feed)?;
                let folder = folder(&show.name);
                Ok((show.episode(&id).ok_or("no such episode")?.clone(), folder))
            })
            .await?;
        if !episode.file.is_empty() && Path::new(&episode.file).exists() {
            return Ok(());
        }
        if self
            .saving
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .insert(key.clone(), 0)
            .is_some()
        {
            return Ok(());
        }
        let (shows, saving) = (self.shows.clone(), Arc::clone(&self.saving));
        std::thread::spawn(move || {
            let to = file(&folder, &episode);
            let whole = web::size(&episode.url);
            let saved = web::download(&episode.url, &to, LARGEST, |done| {
                service::used();
                let mut saving = saving.lock().unwrap_or_else(PoisonError::into_inner);
                match saving.get_mut(&key) {
                    Some(now) => {
                        *now = percent(done, whole);
                        false
                    }
                    None => true,
                }
            });
            let (feed, id) = key.clone();
            let kept = saved.and_then(|()| {
                async_io::block_on(shows.with(move |shows| {
                    let episode = show(shows, &feed)?.episode(&id).ok_or("no such episode")?;
                    episode.file = to.to_string_lossy().into_owned();
                    service::save(FILE, shows)
                }))
            });
            if let Err(e) = kept {
                marathon_rt::log::warn("podcasts", format_args!("not saved: {e}"));
            }
            saving
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .remove(&key);
        });
        Ok(())
    }

    /// Deletes an episode's file, or stops saving it.
    async fn drop_file(&self, feed: String, id: String) -> fdo::Result<()> {
        self.saving
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .remove(&(feed.clone(), id.clone()));
        self.change(move |shows| {
            let episode = show(shows, &feed)?.episode(&id).ok_or("no such episode")?;
            let file = std::mem::take(&mut episode.file);
            if !file.is_empty() {
                std::fs::remove_file(file).ok();
            }
            Ok(())
        })
        .await
    }

    /// Where the owner is in an episode, in seconds, how long it is, and
    /// whether it is heard.
    async fn keep(
        &self,
        feed: String,
        id: String,
        place: u32,
        length: u32,
        heard: bool,
    ) -> fdo::Result<()> {
        self.change(move |shows| {
            let episode = show(shows, &feed)?.episode(&id).ok_or("no such episode")?;
            (episode.place, episode.heard) = (place, heard);
            if length > 0 {
                episode.length = length;
            }
            Ok(())
        })
        .await
    }
}

pub async fn serve() -> Result<(), Fault> {
    let shows = blocking::unblock(|| service::load::<Shows>(FILE)).await;
    service::serve(
        "Podcasts",
        Podcasts {
            shows: Shared::new(shows),
            saving: Saving::default(),
            reading: Arc::default(),
        },
    )
    .await
}

#[cfg(test)]
mod tests {
    use super::*;

    const FEED: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" version="2.0"><channel>
<title>Harbour Tales</title><itunes:author>Ann Example</itunes:author>
<image><url>https://pod.example/plain.jpg</url></image>
<itunes:image href="https://pod.example/art.jpg"/>
<item><title>One &amp; only</title><guid isPermaLink="false">a1</guid>
<pubDate>Mon, 07 Dec 2026 08:00:00 GMT</pubDate><itunes:duration>1:02:03</itunes:duration>
<enclosure url="https://pod.example/1.mp3?x=1" type="audio/mpeg" length="5"/>
<description><![CDATA[<p>First <b>words</b>.</p><p>More.</p>]]></description></item>
<item><title>Two</title><pubDate>Mon, 14 Dec 2026 08:00:00 -0500</pubDate>
<itunes:duration>754</itunes:duration>
<enclosure url="https://pod.example/2.m4a" type="audio/x-m4a"/></item>
<item><title>Only words</title><guid>c3</guid></item>
</channel></rss>"#;

    fn feed() -> Show {
        read(FEED).unwrap_or_default()
    }

    #[test]
    fn reads_a_feed() {
        let show = feed();
        assert_eq!(show.name, "Harbour Tales");
        assert_eq!(show.author, "Ann Example");
        assert_eq!(show.art, "https://pod.example/art.jpg");
        let told: Vec<_> = show
            .episodes
            .iter()
            .map(|e| (e.id.as_str(), e.title.as_str(), e.length))
            .collect();
        assert_eq!(
            told,
            [
                ("https://pod.example/2.m4a", "Two", 754),
                ("a1", "One & only", 3723)
            ]
        );
        assert_eq!(show.episodes[1].date, 1_796_630_400);
        assert_eq!(show.episodes[1].notes, "First words.\nMore.");
        assert!(read("<html/>").is_err());
    }

    #[test]
    fn what_the_owner_did_stays() {
        let mut show = Show::default();
        show.update(feed());
        // Only the newest is new.
        assert_eq!(
            show.episodes.iter().map(|e| e.heard).collect::<Vec<_>>(),
            [false, true]
        );
        if let Some(e) = show.episode("a1") {
            (e.place, e.heard, e.file) = (90, false, "/m/1.mp3".into());
        }
        show.update(feed());
        assert_eq!(
            (show.episodes[1].place, show.episodes[1].heard),
            (90, false)
        );
        // The feed drops both: the saved one stays.
        show.update(Show {
            checked: 1,
            ..Show::default()
        });
        assert_eq!(show.episodes.len(), 1);
        assert_eq!(show.episodes[0].id, "a1");
    }

    #[test]
    fn reads_the_directory() {
        let shows = found(
            r#"{"resultCount":2,"results":[
            {"collectionName":"Harbour Tales","artistName":"Ann","feedUrl":"https://pod.example/f","artworkUrl100":"a"},
            {"collectionName":"No feed"}]}"#,
        );
        assert!(shows.is_ok_and(|s| s.len() == 1 && s[0].name == "Harbour Tales"));
    }

    #[test]
    fn files_are_named_after_the_episode() {
        let episode = &feed().episodes[1];
        assert_eq!(
            file(Path::new("/none"), episode),
            Path::new("/none/One & only.mp3")
        );
        assert_eq!(percent(50, 200), 25);
        assert_eq!(percent(50, 0), 0);
    }
}
