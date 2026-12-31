//! `Contacts`: the address book as the shell reads it, mirrored from
//! marathon-davd, so a caller's name is found without a round trip.

use std::collections::HashMap;
use std::pin::Pin;

use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::{QMap, QMapPair_QString_QVariant, QString, QVariant};
use futures_lite::StreamExt;
use zbus::OwnedVariant as OwnedValue;
use zbus::{MatchRule, MessageStream};

use crate::{io, log};

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
        include!("cxx-qt-lib/qmap.h");
        type QMap_QString_QVariant = cxx_qt_lib::QMap<cxx_qt_lib::QMapPair_QString_QVariant>;
    }

    extern "RustQt" {
        /// `revision` counts the readings of the address book.
        #[qobject]
        #[qproperty(i32, revision, READ, NOTIFY)]
        type Contacts = super::ContactsRust;

        #[qinvokable]
        #[cxx_name = "getContactByNumber"]
        fn get_contact_by_number(self: &Contacts, number: &QString) -> QMap_QString_QVariant;
        /// The id of the contact that `who`, a number, an address or a full
        /// name, is; 0 for nobody's, or more than one contact's name.
        #[qinvokable]
        #[cxx_name = "personOf"]
        fn person_of(self: &Contacts, who: &QString) -> i32;
        #[qinvokable]
        #[cxx_name = "addContact"]
        fn add_contact(self: &Contacts, name: &QString, phone: &QString, email: &QString);
    }

    impl cxx_qt::Threading for Contacts {}
    impl cxx_qt::Initialize for Contacts {}
}

use qobject::Contacts;

const BUS: &str = "org.marathonos.Dav";
const PATH: &str = "/org/marathonos/Shell/Contacts";
const INTERFACE: &str = "org.marathonos.Shell.Contacts1";

struct Known {
    id: i32,
    name: String,
    phones: Vec<String>,
    emails: Vec<String>,
    favorite: bool,
}

/// `SableOS`: the address book as Command searches it.
static PEOPLE: std::sync::Mutex<Vec<crate::commands::Person>> = std::sync::Mutex::new(Vec::new());

pub(crate) fn people() -> Vec<crate::commands::Person> {
    PEOPLE.lock().map_or_default(|p| p.clone())
}

#[derive(Default)]
pub struct ContactsRust {
    known: Vec<Known>,
    revision: i32,
}

/// Which of `known` a number, a mail address or a full name is.
fn person(known: &[Known], who: &str) -> Option<i32> {
    let who = who.trim();
    if who.is_empty() {
        return None;
    }
    let is_number = who.chars().any(|c| c.is_ascii_digit())
        && who
            .chars()
            .all(|c| c.is_ascii_digit() || " +-().".contains(c));
    let mut found = known.iter().filter(|c| {
        if is_number {
            c.phones
                .iter()
                .any(|p| marathon_rt::daemon::same_number(p, who))
        } else if who.contains('@') {
            c.emails.iter().any(|e| e.trim().eq_ignore_ascii_case(who))
        } else {
            c.name.trim().to_lowercase() == who.to_lowercase()
        }
    });
    let first = found.next()?;
    // Two of one name may be two people; a number two share is the first's,
    // as for a call.
    (is_number || found.next().is_none()).then_some(first.id)
}

async fn read(bus: &zbus::Connection) -> zbus::Result<Vec<Known>> {
    let reply = bus
        .call_method(Some(BUS), PATH, Some(INTERFACE), "GetContacts", &())
        .await?;
    let rows: Vec<OwnedValue> = reply.body().deserialize()?;
    let field = |row: &HashMap<String, OwnedValue>, key: &str| {
        row.get(key)
            .and_then(|v| String::try_from(v.try_clone().ok()?).ok())
            .unwrap_or_default()
    };
    // All of a contact's numbers or addresses, or its one of old.
    let values = |row: &HashMap<String, OwnedValue>, all: &str, one: &str| {
        row.get(all)
            .and_then(|v| Vec::<HashMap<String, OwnedValue>>::try_from(v.try_clone().ok()?).ok())
            .map_or_else(
                || vec![field(row, one)],
                |list| list.iter().map(|e| field(e, "value")).collect(),
            )
    };
    Ok(rows
        .into_iter()
        .filter_map(|row| HashMap::<String, OwnedValue>::try_from(row).ok())
        .map(|row| Known {
            id: row
                .get("id")
                .and_then(|v| i32::try_from(v).ok())
                .unwrap_or_default(),
            name: field(&row, "name"),
            phones: values(&row, "phones", "phone"),
            emails: values(&row, "emails", "email"),
            favorite: row
                .get("favorite")
                .and_then(|v| bool::try_from(v).ok())
                .unwrap_or_default(),
        })
        .collect())
}

impl cxx_qt::Initialize for Contacts {
    fn initialize(self: Pin<&mut Self>) {
        let qt = self.qt_thread();
        io::each_session_bus(move |bus| {
            let qt = qt.clone();
            async move {
                let rule = MatchRule::builder()
                    .msg_type(zbus::message::Type::Signal)
                    .sender(BUS)
                    .interface(INTERFACE)
                    .member("ContactsChanged")
                    .build();
                let changes = match rule {
                    Ok(rule) => MessageStream::for_match_rule(rule, &bus, None).await,
                    Err(e) => Err(e),
                };
                let Ok(changes) = changes else {
                    return log::warn("Contacts", "cannot follow the address book");
                };
                crate::ipc::named().await;
                let mut changes = std::pin::pin!(changes);
                loop {
                    match read(&bus).await {
                        Ok(known) => {
                            let numbers = known.iter().flat_map(|c| c.phones.clone());
                            crate::call_rules::set_contacts(numbers.collect());
                            let callers = known.iter().map(|c| crate::ring_rules::Person {
                                numbers: c.phones.clone(),
                                favourite: c.favorite,
                            });
                            crate::ring_rules::set_people(callers.collect());
                            let given = |v: &[String]| {
                                v.iter().filter(|s| !s.is_empty()).cloned().collect()
                            };
                            if let Ok(mut people) = PEOPLE.lock() {
                                *people = known
                                    .iter()
                                    .map(|c| crate::commands::Person {
                                        name: c.name.clone(),
                                        phones: given(&c.phones),
                                        emails: given(&c.emails),
                                    })
                                    .collect();
                            }
                            qt.queue(move |mut obj| {
                                let mut rust = obj.as_mut().rust_mut();
                                rust.known = known;
                                rust.revision = rust.revision.wrapping_add(1);
                                obj.as_mut().revision_changed();
                            })
                            .ok();
                        }
                        Err(e) => log::warn("Contacts", format_args!("GetContacts: {e}")),
                    }
                    if changes.next().await.is_none() {
                        return;
                    }
                }
            }
        });
    }
}

impl Contacts {
    fn get_contact_by_number(&self, number: &QString) -> QMap<QMapPair_QString_QVariant> {
        let number = number.to_string();
        let mut map = QMap::default();
        let found = self.rust().known.iter().find_map(|c| {
            let phone = c
                .phones
                .iter()
                .find(|p| marathon_rt::daemon::same_number(p, &number))?;
            Some((c, phone))
        });
        if let Some((c, phone)) = found {
            map.insert(QString::from("id"), QVariant::from(&c.id));
            map.insert(
                QString::from("name"),
                QVariant::from(&QString::from(&c.name)),
            );
            map.insert(
                QString::from("phone"),
                QVariant::from(&QString::from(phone)),
            );
        }
        map
    }

    fn person_of(&self, who: &QString) -> i32 {
        person(&self.rust().known, &who.to_string()).unwrap_or_default()
    }

    #[allow(clippy::unused_self, reason = "invokables are the QObject's methods")]
    fn add_contact(&self, name: &QString, phone: &QString, email: &QString) {
        let body = (name.to_string(), phone.to_string(), email.to_string());
        io::spawn(async move {
            let added = match io::session_bus().await {
                Ok(bus) => bus
                    .call_method(Some(BUS), PATH, Some(INTERFACE), "AddContact", &body)
                    .await
                    .map(drop),
                Err(e) => Err(e),
            };
            if let Err(e) = added {
                log::warn("Contacts", format_args!("AddContact: {e}"));
            }
        });
    }
}

#[cfg(test)]
mod tests {
    use super::{person, Known};

    #[test]
    fn a_person_is_known_by_number_address_or_name() {
        let contact = |id, name: &str, phone: &str, email: &str| Known {
            id,
            name: name.to_owned(),
            phones: vec![phone.to_owned()],
            emails: vec![email.to_owned()],
            favorite: false,
        };
        let known = [
            contact(1, "Alex Kim", "+1 415 555 0142", "alex@example.com"),
            contact(2, "Sam", "", ""),
            contact(3, "sam", "", ""),
        ];
        for who in ["(415) 555-0142", "ALEX@example.com", " alex kim "] {
            assert_eq!(person(&known, who), Some(1), "{who}");
        }
        for who in [
            "",
            " ",
            "+",
            "Alex",
            "Sam",
            "alex@example.org",
            "+1 415 555 0143",
        ] {
            assert_eq!(person(&known, who), None, "{who}");
        }
    }
}
