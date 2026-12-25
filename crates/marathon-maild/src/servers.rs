//! An address's mail servers, from the list Thunderbird keeps. Only the part
//! after the @ is sent. A company's own domain is not in the list, but its
//! mail often runs at a provider that is: the domain's MX record names it.

use std::time::Duration;

use roxmltree::{Document, Node};

use crate::store::Server;

const LIST: &str = "https://autoconfig.thunderbird.net/v1.1/";
const MX: &str = "https://mx.thunderbird.net/dns/mx/";
/// More than any entry of the list has.
const LONGEST: u64 = 256 * 1024;

type Common = (
    &'static [&'static str],
    &'static str,
    (&'static str, u16, u8),
);

/// In case the list cannot be reached: domains, host of the incoming server,
/// then the outgoing one with its port and security.
const COMMON: &[Common] = &[
    (
        &["aol.com", "aim.com", "love.com", "games.com"],
        "imap.aol.com",
        ("smtp.aol.com", 465, 1),
    ),
    (&["gmx.com"], "imap.gmx.com", ("mail.gmx.com", 587, 2)),
    (
        &["gmx.net", "gmx.de", "gmx.at", "gmx.ch"],
        "imap.gmx.net",
        ("mail.gmx.net", 587, 2),
    ),
    (
        &["mail.com", "email.com", "usa.com", "post.com"],
        "imap.mail.com",
        ("smtp.mail.com", 587, 2),
    ),
    (&["web.de"], "imap.web.de", ("smtp.web.de", 587, 2)),
    (
        &["yandex.com", "yandex.ru", "ya.ru"],
        "imap.yandex.com",
        ("smtp.yandex.com", 465, 1),
    ),
    (
        &["zoho.com", "zohomail.com"],
        "imap.zoho.com",
        ("smtp.zoho.com", 465, 1),
    ),
];

/// Where an address's mail comes in and goes out, and who signs in there.
#[derive(Debug)]
pub struct Found {
    pub incoming: Server,
    pub outgoing: Server,
    pub username: String,
}

/// The servers of an address, or nothing where nobody lists them. Blocks.
pub fn find(email: &str) -> Option<Found> {
    look(email, &fetch)
}

fn look(email: &str, fetch: &dyn Fn(&str) -> Option<String>) -> Option<Found> {
    let (_, domain) = email.trim().rsplit_once('@')?;
    let domain = domain.to_lowercase();
    if !hostname(&domain) {
        return None;
    }
    let listed =
        |of: &str| common(of, email).or_else(|| read(&fetch(&format!("{LIST}{of}"))?, email));
    listed(&domain).or_else(|| {
        let answer = fetch(&format!("{MX}{domain}"))?;
        let host = answer.lines().map(str::trim).find(|l| !l.is_empty())?;
        let host = host.trim_end_matches('.').to_lowercase();
        // `mx1.example.co.uk` is `example.co.uk`'s, `mx.example.com` is
        // `example.com`'s: from the longest name to the shortest.
        let parts: Vec<_> = host.split('.').collect();
        (1..parts.len().saturating_sub(1))
            .map(|from| parts[from..].join("."))
            .filter(|of| hostname(of) && *of != domain)
            .take(3)
            .find_map(|of| listed(&of))
    })
}

fn fetch(address: &str) -> Option<String> {
    let agent = ureq::Agent::config_builder()
        .timeout_global(Some(Duration::from_secs(6)))
        .https_only(true)
        .build()
        .new_agent();
    let mut reply = agent.get(address).call().ok()?;
    reply
        .body_mut()
        .with_config()
        .limit(LONGEST)
        .read_to_string()
        .ok()
}

fn hostname(name: &str) -> bool {
    name.contains('.')
        && name.len() < 254
        && name.split('.').all(|part| {
            !part.is_empty()
                && !part.starts_with('-')
                && part.chars().all(|c| c.is_alphanumeric() || c == '-')
        })
}

fn common(domain: &str, email: &str) -> Option<Found> {
    let (_, incoming, (host, port, security)) = COMMON
        .iter()
        .find(|(domains, ..)| domains.contains(&domain))?;
    Some(Found {
        incoming: Server {
            host: (*incoming).to_owned(),
            port: 993,
            security: 1,
        },
        outgoing: Server {
            host: (*host).to_owned(),
            port: *port,
            security: *security,
        },
        username: email.trim().to_owned(),
    })
}

/// One entry of the list. IMAP before POP3, TLS before STARTTLS, and never a
/// server that takes the password in the clear.
fn read(xml: &str, email: &str) -> Option<Found> {
    let entry = Document::parse(xml).ok()?;
    let servers = |tag: &str, kind: &str| {
        let mut all: Vec<_> = entry
            .descendants()
            .filter(|n| n.has_tag_name(tag) && n.attribute("type") == Some(kind))
            .filter_map(|n| Some((server(n, email)?, n)))
            .collect();
        all.sort_by_key(|(s, _)| s.security);
        all.into_iter().next()
    };
    let (incoming, node) = servers("incomingServer", "imap").or_else(|| {
        let (mut pop, node) = servers("incomingServer", "pop3")?;
        pop.security += 10;
        Some((pop, node))
    })?;
    let (outgoing, _) = servers("outgoingServer", "smtp")?;
    let username =
        child(node, "username").map_or_else(|| email.trim().to_owned(), |name| filled(name, email));
    Some(Found {
        incoming,
        outgoing,
        username,
    })
}

fn server(node: Node, email: &str) -> Option<Server> {
    let host = filled(child(node, "hostname")?, email).to_lowercase();
    let security = match child(node, "socketType")? {
        "SSL" => 1,
        "STARTTLS" => 2,
        _ => return None,
    };
    hostname(&host).then_some(Server {
        host,
        port: child(node, "port")?.parse().ok()?,
        security,
    })
}

fn child<'a>(node: Node<'a, '_>, tag: &str) -> Option<&'a str> {
    let text = node.children().find(|n| n.has_tag_name(tag))?.text()?;
    Some(text.trim())
}

fn filled(text: &str, email: &str) -> String {
    let email = email.trim();
    let (local, domain) = email.rsplit_once('@').unwrap_or((email, ""));
    text.replace("%EMAILADDRESS%", email)
        .replace("%EMAILLOCALPART%", local)
        .replace("%EMAILDOMAIN%", domain)
}

#[cfg(test)]
mod tests {
    use super::*;

    const ENTRY: &str = r#"<?xml version="1.0"?>
<clientConfig version="1.1"><emailProvider id="example.net"><domain>example.net</domain>
<incomingServer type="imap"><hostname>plain.example.net</hostname><port>143</port>
<socketType>plain</socketType><username>%EMAILADDRESS%</username></incomingServer>
<incomingServer type="imap"><hostname>imap.example.net</hostname><port>143</port>
<socketType>STARTTLS</socketType><username>%EMAILADDRESS%</username></incomingServer>
<incomingServer type="imap"><hostname>imap.example.net</hostname><port>993</port>
<socketType>SSL</socketType><username>%EMAILLOCALPART%</username></incomingServer>
<outgoingServer type="smtp"><hostname>smtp.%EMAILDOMAIN%</hostname><port>587</port>
<socketType>STARTTLS</socketType><username>%EMAILADDRESS%</username></outgoingServer>
</emailProvider></clientConfig>"#;

    fn found(email: &str, pages: &[(&str, &str)]) -> Option<(String, String, String)> {
        let f = look(email, &|address| {
            let page = pages.iter().find(|(a, _)| *a == address)?;
            Some(page.1.to_owned())
        })?;
        let said = |s: &Server| format!("{}:{}/{}", s.host, s.port, s.security);
        Some((said(&f.incoming), said(&f.outgoing), f.username))
    }

    fn three(a: &str, b: &str, c: &str) -> (String, String, String) {
        (a.to_owned(), b.to_owned(), c.to_owned())
    }

    #[test]
    fn the_list_gives_the_safest_servers() {
        let page = format!("{LIST}example.net");
        assert_eq!(
            found("Me@Example.net", &[(&page, ENTRY)]),
            Some(three(
                "imap.example.net:993/1",
                "smtp.example.net:587/2",
                "Me"
            ))
        );
        let pop = ENTRY.replace(r#"type="imap""#, r#"type="pop3""#);
        assert_eq!(
            found("me@example.net", &[(&page, &pop)]).map(|f| f.0),
            Some("imap.example.net:993/11".to_owned())
        );
    }

    #[test]
    fn a_password_never_goes_in_the_clear() {
        let page = format!("{LIST}example.net");
        let plain = ENTRY.replace("STARTTLS", "plain").replace("SSL", "plain");
        assert_eq!(found("me@example.net", &[(&page, &plain)]), None);
    }

    #[test]
    fn a_company_is_found_by_where_its_mail_runs() {
        let mx = format!("{MX}firm.example");
        let host = format!("{LIST}example.net");
        assert_eq!(
            found(
                "me@firm.example",
                &[
                    (&mx, "mx1.in.example.net.\nmx2.in.example.net.\n"),
                    (&host, ENTRY)
                ]
            )
            .map(|f| f.0),
            Some("imap.example.net:993/1".to_owned())
        );
        assert_eq!(found("me@firm.example", &[(&mx, "")]), None);
        assert_eq!(found("me@firm.example", &[(&mx, "\nlocalhost\n")]), None);
    }

    #[test]
    fn the_common_ones_need_no_list() {
        assert_eq!(
            found("me@gmx.net", &[]),
            Some(three(
                "imap.gmx.net:993/1",
                "mail.gmx.net:587/2",
                "me@gmx.net"
            ))
        );
    }

    #[test]
    fn what_is_no_domain_is_not_asked_for() {
        for email in ["me", "me@", "me@local", "me@a/../b.c", "me@a..b", "me@-a.b"] {
            let asked = std::cell::Cell::new(false);
            let none = look(email, &|_| {
                asked.set(true);
                None
            });
            assert!(none.is_none() && !asked.get(), "{email}");
        }
    }
}
