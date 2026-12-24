//! Google's calendars, read-only: the sign-in, which calendars an account
//! has, and their events. Google's `CalDAV` takes no password either, and
//! its calendar API writes repeating events out on each of their days.

use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, LazyLock, Mutex, PoisonError};
use std::time::{Duration, Instant};

use oauth2::basic::BasicClient;
use oauth2::{
    AuthUrl, AuthorizationCode, ClientId, ClientSecret, CsrfToken, PkceCodeChallenge, RedirectUrl,
    RefreshToken, RequestTokenError, Scope, TokenResponse, TokenUrl,
};
use serde::Deserialize;
use url::Url;

use crate::accounts::Account;
use crate::events::{Change, Event, Resource, AHEAD, PAST};
use crate::sync::Pulled;
use crate::webdav;

/// An account's `auth_kind`; its secret is the refresh token.
pub const KIND: &str = "google";
/// What the person is told when Google no longer takes the sign-in.
pub const EXPIRED: &str = "google_sign_in_again";

const API: &str = "https://www.googleapis.com/calendar/v3/";
const SCOPES: [&str; 3] = [
    "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
    "https://www.googleapis.com/auth/calendar.events.readonly",
    "https://www.googleapis.com/auth/userinfo.email",
];

/// What Google knows this build by; the same as Mail's.
fn client() -> Option<BasicClient> {
    let setting = |key: &str, built: Option<&str>| {
        std::env::var(key)
            .ok()
            .or_else(|| built.map(str::to_owned))
            .filter(|v| !v.is_empty())
    };
    let id = setting(
        "MARATHON_OAUTH_GOOGLE_CLIENT_ID",
        option_env!("MARATHON_DEFAULT_GOOGLE_CLIENT_ID"),
    )?;
    let secret = setting(
        "MARATHON_OAUTH_GOOGLE_CLIENT_SECRET",
        option_env!("MARATHON_DEFAULT_GOOGLE_CLIENT_SECRET"),
    )?;
    Some(BasicClient::new(ClientId::new(id)).set_client_secret(ClientSecret::new(secret)))
}

pub fn configured() -> bool {
    client().is_some()
}

fn text(e: impl std::fmt::Display) -> String {
    e.to_string()
}

fn http(
    agent: &ureq::Agent,
    request: oauth2::HttpRequest,
) -> Result<oauth2::HttpResponse, ureq::Error> {
    let (parts, mut body) = agent.run(request)?.into_parts();
    Ok(oauth2::HttpResponse::from_parts(parts, body.read_to_vec()?))
}

fn token_url() -> Result<TokenUrl, String> {
    TokenUrl::new("https://oauth2.googleapis.com/token".to_owned()).map_err(text)
}

static TOKENS: LazyLock<Mutex<HashMap<String, (String, Instant)>>> = LazyLock::new(Mutex::default);

/// `Bearer` and an access token, kept until it ends.
fn authorization(agent: &ureq::Agent, account: &str, refresh: &str) -> Result<String, String> {
    let kept = |tokens: &HashMap<String, (String, Instant)>| {
        let (token, until) = tokens.get(account)?;
        (*until > Instant::now()).then(|| format!("Bearer {token}"))
    };
    if let Some(auth) = kept(&TOKENS.lock().unwrap_or_else(PoisonError::into_inner)) {
        return Ok(auth);
    }
    let reply = client()
        .ok_or("oauth_not_configured")?
        .set_token_uri(token_url()?)
        .exchange_refresh_token(&RefreshToken::new(refresh.to_owned()))
        .request(&|r| http(agent, r))
        .map_err(|e| match e {
            // Taken back, or ended.
            RequestTokenError::ServerResponse(_) => EXPIRED.to_owned(),
            other => other.to_string(),
        })?;
    let token = reply.access_token().secret().clone();
    let lasts = reply.expires_in().unwrap_or(Duration::from_mins(30));
    let auth = format!("Bearer {token}");
    TOKENS
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .insert(
            account.to_owned(),
            (
                token,
                Instant::now() + lasts.saturating_sub(Duration::from_mins(2)),
            ),
        );
    Ok(auth)
}

pub struct SignIn {
    pub address: String,
    pub refresh: String,
    /// The account is a company's or a school's.
    pub work: bool,
}

#[derive(Deserialize)]
struct Who {
    email: String,
    /// The Google Workspace it belongs to.
    hd: Option<String>,
}

/// The browser flow: `url` gets the page to open, which comes back to a
/// loopback listener. `cancelled` stops the wait. An error is a code.
pub fn sign_in(
    agent: &ureq::Agent,
    url: impl FnOnce(String),
    cancelled: &Arc<AtomicBool>,
) -> Result<SignIn, String> {
    let client = client().ok_or("oauth_not_configured")?;
    let server = tiny_http::Server::http("127.0.0.1:0").map_err(text)?;
    let port = server.server_addr().to_ip().map_or(0, |a| a.port());
    let client = client
        .set_auth_uri(
            AuthUrl::new("https://accounts.google.com/o/oauth2/v2/auth".to_owned())
                .map_err(text)?,
        )
        .set_token_uri(token_url()?)
        .set_redirect_uri(RedirectUrl::new(format!("http://127.0.0.1:{port}/cb")).map_err(text)?);
    let (challenge, verifier) = PkceCodeChallenge::new_random_sha256();
    let (page, state) = client
        .authorize_url(CsrfToken::new_random)
        .set_pkce_challenge(challenge)
        .add_scopes(SCOPES.map(|s| Scope::new(s.to_owned())))
        .add_extra_param("access_type", "offline")
        .add_extra_param("prompt", "consent select_account")
        .url();
    url(page.to_string());
    let code = loop {
        if cancelled.load(Ordering::Relaxed) {
            return Err("cancelled".to_owned());
        }
        let Ok(Some(request)) = server.recv_timeout(Duration::from_millis(500)) else {
            continue;
        };
        let answer = answer(request.url(), state.secret());
        // The browser may ask for an icon first.
        let said = match &answer {
            None => "",
            Some(Ok(_)) => "Google is signed in. You can close this page.",
            Some(Err(_)) => "Google did not sign in. You can close this page.",
        };
        request.respond(tiny_http::Response::from_string(said)).ok();
        if let Some(answer) = answer {
            break answer?;
        }
    };
    let reply = client
        .exchange_code(AuthorizationCode::new(code))
        .set_pkce_verifier(verifier)
        .request(&|r| http(agent, r))
        .map_err(text)?;
    let refresh = reply
        .refresh_token()
        .ok_or("no refresh token")?
        .secret()
        .clone();
    // On Google's page each permission can be left unticked.
    if reply
        .scopes()
        .is_some_and(|given| !SCOPES[..2].iter().all(|s| given.iter().any(|g| **g == **s)))
    {
        return Err("not_allowed".to_owned());
    }
    let who: Who = serde_json::from_str(&webdav::request(
        agent,
        &format!("Bearer {}", reply.access_token().secret()),
        "GET",
        "https://www.googleapis.com/oauth2/v3/userinfo",
        None,
        None,
    )?)
    .map_err(text)?;
    Ok(SignIn {
        address: who.email,
        refresh,
        work: who.hd.is_some(),
    })
}

/// The code in the address the browser came back to; `None` when it asked
/// for something else.
fn answer(path: &str, state: &str) -> Option<Result<String, String>> {
    let url = Url::parse(&format!("http://127.0.0.1{path}")).ok()?;
    if url.path() != "/cb" {
        return None;
    }
    let query: HashMap<_, _> = url.query_pairs().into_owned().collect();
    if query.get("state").is_none_or(|s| s != state) {
        return Some(Err("the answer is not for this sign-in".to_owned()));
    }
    Some(match (query.get("code"), query.get("error")) {
        (Some(code), _) => Ok(code.clone()),
        // A company's administrator can keep other apps out.
        (None, Some(e)) if e == "admin_policy_enforced" => Err("blocked".to_owned()),
        _ => Err("cancelled".to_owned()),
    })
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Page<T> {
    #[serde(default = "Vec::new")]
    items: Vec<T>,
    next_page_token: Option<String>,
}

/// Every page of a list.
fn list<T: serde::de::DeserializeOwned>(
    agent: &ureq::Agent,
    auth: &str,
    mut url: Url,
) -> Result<Vec<T>, String> {
    let first = url.clone();
    let mut all = Vec::new();
    loop {
        let body = webdav::request(agent, auth, "GET", url.as_str(), None, None)?;
        let page: Page<T> = serde_json::from_str(&body).map_err(text)?;
        all.extend(page.items);
        let Some(next) = page.next_page_token else {
            return Ok(all);
        };
        url = first.clone();
        url.query_pairs_mut().append_pair("pageToken", &next);
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Listed {
    id: String,
    #[serde(default)]
    summary: String,
    /// The name the person gave a calendar that is another's.
    summary_override: Option<String>,
}

/// Where a calendar's events are: its id is an address, with `@` and `#`.
fn events_url(id: &str) -> Option<String> {
    let mut url = Url::parse(API).ok()?;
    url.path_segments_mut()
        .ok()?
        .pop_if_empty()
        .extend(["calendars", id, "events"]);
    Some(url.to_string())
}

/// Fills in the calendars the account has.
pub fn calendars(agent: &ureq::Agent, account: &mut Account, refresh: &str) -> Result<(), String> {
    let auth = authorization(agent, &account.id, refresh)?;
    let url = Url::parse(API)
        .and_then(|u| u.join("users/me/calendarList?maxResults=250"))
        .map_err(text)?;
    named(account, list(agent, &auth, url)?);
    Ok(())
}

fn named(account: &mut Account, listed: Vec<Listed>) {
    account.collections_calendar.clear();
    account.names.clear();
    for calendar in listed {
        let Some(url) = events_url(&calendar.id) else {
            continue;
        };
        let name = calendar.summary_override.unwrap_or(calendar.summary);
        account.names.insert(url.clone(), name);
        account.collections_calendar.push(url);
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", default)]
#[derive(Default)]
struct Entry {
    id: String,
    status: String,
    summary: String,
    description: String,
    location: String,
    start: When,
    end: When,
    attendees: Vec<Attendee>,
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase", default)]
struct When {
    date: Option<jiff::civil::Date>,
    date_time: Option<jiff::Timestamp>,
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase", default)]
struct Attendee {
    #[serde(rename = "self")]
    me: bool,
    response_status: String,
}

impl When {
    /// Its time, a day's as midnight UTC, and whether it is a day.
    fn ms(&self) -> Option<(i64, bool)> {
        if let Some(at) = self.date_time {
            return Some((at.as_millisecond(), false));
        }
        let day = self.date?.to_zoned(jiff::tz::TimeZone::UTC).ok()?;
        Some((day.timestamp().as_millisecond(), true))
    }
}

/// `None` for one that was cancelled, or that the person declined.
fn event(entry: Entry) -> Option<Event> {
    let declined = entry
        .attendees
        .iter()
        .any(|a| a.me && a.response_status == "declined");
    if entry.status == "cancelled" || declined {
        return None;
    }
    let (start_ms, all_day) = entry.start.ms()?;
    Some(Event {
        uid: entry.id,
        summary: entry.summary,
        description: entry.description,
        location: entry.location,
        start_ms,
        end_ms: entry.end.ms().map_or(start_ms, |(ms, _)| ms),
        all_day,
        ..Event::default()
    })
}

/// A calendar's events around today, all of them each time.
pub fn pull(
    agent: &ureq::Agent,
    account: &Account,
    refresh: &str,
    collection: &str,
) -> Result<Pulled, String> {
    let auth = authorization(agent, &account.id, refresh)?;
    let now = jiff::Timestamp::now();
    let day = |days: i64| {
        now.checked_add(jiff::SignedDuration::from_hours(24 * days))
            .map(|t| t.strftime("%Y-%m-%dT00:00:00Z").to_string())
            .map_err(text)
    };
    let mut url = Url::parse(collection).map_err(text)?;
    url.query_pairs_mut()
        .append_pair("singleEvents", "true")
        .append_pair("maxResults", "2500")
        .append_pair("timeMin", &day(-PAST)?)
        .append_pair("timeMax", &day(AHEAD)?);
    Ok(Pulled {
        events: Change {
            resources: resources(list(agent, &auth, url)?),
            full: true,
            ..Change::default()
        },
        ..Pulled::default()
    })
}

fn resources(entries: Vec<Entry>) -> Vec<Resource> {
    entries
        .into_iter()
        .filter_map(event)
        .map(|e| Resource {
            href: e.uid.clone(),
            events: vec![e],
        })
        .collect()
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    #[test]
    fn the_browsers_answer_is_only_taken_for_this_sign_in() {
        assert_eq!(answer("/favicon.ico", "s"), None);
        assert_eq!(
            answer("/cb?state=s&code=4%2Fx", "s"),
            Some(Ok("4/x".into()))
        );
        assert!(matches!(answer("/cb?state=t&code=4", "s"), Some(Err(_))));
        assert_eq!(
            answer("/cb?state=s&error=access_denied", "s"),
            Some(Err("cancelled".into()))
        );
        assert_eq!(
            answer("/cb?state=s&error=admin_policy_enforced", "s"),
            Some(Err("blocked".into()))
        );
    }

    #[test]
    fn calendars_are_kept_by_address_with_the_persons_names() {
        let page: Page<Listed> = serde_json::from_str(
            r#"{"kind":"calendar#calendarList","items":[
                {"id":"me@example.com","summary":"me@example.com","summaryOverride":"Me","primary":true},
                {"id":"en.usa#holiday@group.v.calendar.google.com","summary":"Holidays"}]}"#,
        )
        .unwrap();
        let mut account = Account::default();
        named(&mut account, page.items);
        let [me, holidays] = &account.collections_calendar[..] else {
            unreachable!("two calendars")
        };
        assert_eq!(account.calendar_name(me), "Me");
        assert_eq!(account.calendar_name(holidays), "Holidays");
        assert_eq!(
            holidays,
            "https://www.googleapis.com/calendar/v3/calendars/en.usa%23holiday@group.v.calendar.google.com/events"
        );
    }

    #[test]
    fn events_are_read_but_not_the_cancelled_or_declined() {
        let page: Page<Entry> = serde_json::from_str(
            r#"{"items":[
                {"id":"a_20261020T100000Z","status":"confirmed","summary":"Standup","location":"Room 4",
                 "start":{"dateTime":"2026-10-20T06:00:00-04:00","timeZone":"America/New_York"},
                 "end":{"dateTime":"2026-10-20T06:15:00-04:00"},
                 "attendees":[{"email":"b@x","responseStatus":"declined"},{"self":true,"responseStatus":"accepted"}]},
                {"id":"b","status":"confirmed","summary":"Holiday","start":{"date":"2026-10-21"},"end":{"date":"2026-10-22"}},
                {"id":"c","status":"cancelled"},
                {"id":"d","summary":"No","start":{"date":"2026-10-21"},"end":{"date":"2026-10-22"},
                 "attendees":[{"self":true,"responseStatus":"declined"}]}],
                "nextPageToken":"n"}"#,
        )
        .unwrap();
        assert_eq!(page.next_page_token.as_deref(), Some("n"));
        let found = resources(page.items);
        assert_eq!(found.len(), 2);
        let first = &found[0].events[0];
        assert_eq!(
            (
                first.summary.as_str(),
                first.start_ms,
                first.end_ms,
                first.all_day
            ),
            ("Standup", 1_792_490_400_000, 1_792_491_300_000, false)
        );
        let second = &found[1].events[0];
        assert_eq!(
            (second.start_ms, second.end_ms, second.all_day),
            (1_792_540_800_000, 1_792_627_200_000, true)
        );
    }
}
