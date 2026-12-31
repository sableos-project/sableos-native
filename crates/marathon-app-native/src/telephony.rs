//! `Telephony`: the shell's Telephony1, voice calls, and marathon-telephonyd's
//! Ussd1, carrier codes such as `*100#`.

use std::pin::Pin;

use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::{QList, QMap, QMapPair_QString_QVariant, QString, QStringList, QVariant};
use futures_lite::StreamExt;

use crate::shell::{allowed, answers, maps, relay, Service, State};
use marathon_rt::io;

#[cxx_qt::bridge(namespace = "marathon::platform")]
pub mod qobject {
    #[namespace = ""]
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
        include!("cxx-qt-lib/qlist.h");
        type QList_QVariant = cxx_qt_lib::QList<cxx_qt_lib::QVariant>;
        include!("cxx-qt-lib/qstringlist.h");
        type QStringList = cxx_qt_lib::QStringList;
    }

    extern "RustQt" {
        #[qobject]
        #[qproperty(QString, call_state, cxx_name = "callState", READ, NOTIFY = call_state_changed)]
        #[qproperty(bool, has_modem, cxx_name = "hasModem", READ, NOTIFY = modem_changed)]
        #[qproperty(QString, active_number, cxx_name = "activeNumber", READ, NOTIFY = active_number_changed)]
        /// Every call there is, the one in front first, as JSON:
        /// `[{number, state, incoming, answeredMs}]`.
        #[qproperty(QString, calls, READ, NOTIFY = calls_changed)]
        /// Each SIM in the phone: maps of slot and operator.
        #[qproperty(QList_QVariant, sims, READ, NOTIFY = sims_changed)]
        /// The SIM slot for calls and for texts, 0 to ask every time; the one
        /// for data; and the one of the call there is, else 0.
        #[qproperty(i32, calls_sim, cxx_name = "callsSim", READ, NOTIFY = sims_changed)]
        #[qproperty(i32, texts_sim, cxx_name = "textsSim", READ, NOTIFY = sims_changed)]
        #[qproperty(i32, data_sim, cxx_name = "dataSim", READ, NOTIFY = sims_changed)]
        #[qproperty(i32, call_sim, cxx_name = "callSim", READ, NOTIFY = sims_changed)]
        /// Each SIM slot after loadCards(): maps of slot, present, number,
        /// carrier, iccid and imei. For the Phone app only.
        #[qproperty(QList_QVariant, cards, READ, NOTIFY = cards_changed)]
        type Telephony = super::TelephonyRust;

        #[qsignal]
        #[cxx_name = "callsChanged"]
        fn calls_changed(self: Pin<&mut Self>);
        /// Holding, swapping or joining was refused.
        #[qsignal]
        #[cxx_name = "callActionFailed"]
        fn call_action_failed(self: Pin<&mut Self>);
        #[qsignal]
        #[cxx_name = "cardsChanged"]
        fn cards_changed(self: Pin<&mut Self>);
        /// What callers ring with, and what there is to choose, as JSON. For
        /// Phone and Contacts.
        #[qinvokable]
        fn rings(self: &Telephony) -> QString;
        /// Keeps a ringtone and vibration for "person", with their numbers,
        /// "favourites", "unknown" or "all", for the SIM in a slot, 0 for
        /// either; answers as `rings`.
        #[qinvokable]
        #[cxx_name = "setRing"]
        fn set_ring(
            self: &Telephony,
            group: &QString,
            numbers: &QStringList,
            slot: i32,
            tone: &QString,
            vibration: &QString,
        ) -> QString;
        /// Plays a ringtone or a vibration; "" and "" end it.
        #[qinvokable]
        #[cxx_name = "previewRing"]
        fn preview_ring(self: &Telephony, tone: &QString, vibration: &QString);
        #[qinvokable]
        #[cxx_name = "loadCards"]
        fn load_cards(self: &Telephony);

        #[qsignal]
        #[cxx_name = "simsChanged"]
        fn sims_changed(self: Pin<&mut Self>);
        /// Sets the SIM slot calls go by, from Phone, or texts, from Messages;
        /// 0 to ask every time.
        #[qinvokable]
        #[cxx_name = "chooseSim"]
        fn choose_sim(self: &Telephony, slot: i32);
        /// Dials with the SIM in a slot, 0 for the one calls go by.
        #[qinvokable]
        #[cxx_name = "dialFrom"]
        fn dial_from(self: &Telephony, number: &QString, slot: i32);

        #[qsignal]
        #[cxx_name = "callStateChanged"]
        fn call_state_changed(self: Pin<&mut Self>, state: &QString);
        #[qsignal]
        #[cxx_name = "modemChanged"]
        fn modem_changed(self: Pin<&mut Self>, has_modem: bool);
        #[qsignal]
        #[cxx_name = "activeNumberChanged"]
        fn active_number_changed(self: Pin<&mut Self>, number: &QString);
        #[qsignal]
        #[cxx_name = "incomingCall"]
        fn incoming_call(self: Pin<&mut Self>, number: &QString);
        #[qsignal]
        #[cxx_name = "callFailed"]
        fn call_failed(self: Pin<&mut Self>, reason: &QString);

        #[qinvokable]
        fn dial(self: &Telephony, number: &QString);
        #[qinvokable]
        #[cxx_name = "dialEmergency"]
        fn dial_emergency(self: &Telephony, number: &QString);
        /// A USSD code's reply; `waiting` when the network asks for an answer.
        #[qsignal]
        #[cxx_name = "ussdReply"]
        fn ussd_reply(self: Pin<&mut Self>, text: &QString, waiting: bool);
        /// A USSD code that failed, in the modem's words.
        #[qsignal]
        #[cxx_name = "ussdFailed"]
        fn ussd_failed(self: Pin<&mut Self>, reason: &QString);

        /// Sends a USSD code such as `*100#` to the network, with the SIM in a
        /// slot, 0 for the one calls go by.
        #[qinvokable]
        #[cxx_name = "sendUssd"]
        fn send_ussd(self: &Telephony, code: &QString, slot: i32);
        /// Answers the network's USSD question.
        #[qinvokable]
        #[cxx_name = "respondUssd"]
        fn respond_ussd(self: &Telephony, text: &QString);
        #[qinvokable]
        #[cxx_name = "cancelUssd"]
        fn cancel_ussd(self: &Telephony);
        #[qinvokable]
        fn answer(self: &Telephony);
        #[qinvokable]
        fn hangup(self: &Telephony);
        /// Holds the call, takes it back, or swaps it with the one on hold.
        #[qinvokable]
        #[cxx_name = "holdCall"]
        fn hold_call(self: &Telephony);
        #[qinvokable]
        #[cxx_name = "mergeCalls"]
        fn merge_calls(self: &Telephony);
        #[qinvokable]
        #[cxx_name = "sendDTMF"]
        fn send_dtmf(self: &Telephony, digit: &QString);
        #[qinvokable]
        #[cxx_name = "simulateIncomingCall"]
        fn simulate_incoming_call(self: &Telephony, number: &QString);
        #[qinvokable]
        #[cxx_name = "simulateCallStateChange"]
        fn simulate_call_state_change(self: &Telephony, state: &QString);
        #[qinvokable]
        #[cxx_name = "setSpeakerphone"]
        fn set_speakerphone(self: &Telephony, on: bool);
        #[qinvokable]
        #[cxx_name = "setCallMuted"]
        fn set_call_muted(self: &Telephony, muted: bool);
        #[qinvokable]
        #[cxx_name = "isSpeakerphoneOn"]
        fn is_speakerphone_on(self: &Telephony) -> bool;
        #[qinvokable]
        #[cxx_name = "isCallMuted"]
        fn is_call_muted(self: &Telephony) -> bool;
    }

    impl cxx_qt::Threading for Telephony {}
    impl cxx_qt::Initialize for Telephony {}
}

use qobject::Telephony;

const TELEPHONY: Service = Service::shell("Telephony");
const USSD: Service = Service::on("org.marathonos.Telephony", "Ussd");

#[derive(Default)]
pub struct TelephonyRust {
    call_state: QString,
    has_modem: bool,
    active_number: QString,
    calls: QString,
    sims: QList<QVariant>,
    calls_sim: i32,
    texts_sim: i32,
    data_sim: i32,
    call_sim: i32,
    cards: QList<QVariant>,
}

/// Each SIM's slot, operator, name, color, what its card is known as, its
/// service and whether it is on a mobile network; the SIM for calls, texts and
/// data; the SIM of the call there is.
type Sims = (
    Vec<(i32, String, String, i32, String, String, bool)>,
    i32,
    i32,
    i32,
    i32,
);

type Qt = cxx_qt::CxxQtThread<Telephony>;

impl cxx_qt::Initialize for Telephony {
    fn initialize(self: Pin<&mut Self>) {
        let qt = self.qt_thread();
        relay(
            qt.clone(),
            TELEPHONY,
            "CallStateChanged",
            |obj, (s,): (String,)| show_state(obj, &s),
        );
        relay(
            qt.clone(),
            TELEPHONY,
            "ModemChanged",
            |obj, (m,): (bool,)| show_modem(obj, m),
        );
        relay(
            qt.clone(),
            TELEPHONY,
            "ActiveNumberChanged",
            |obj, (n,): (String,)| show_number(obj, &n),
        );
        relay(
            qt.clone(),
            TELEPHONY,
            "SimsChanged",
            |obj, sims: (Sims,)| {
                show_sims(obj, &sims.0);
            },
        );
        relay(
            qt.clone(),
            TELEPHONY,
            "IncomingCall",
            |obj, (n,): (String,)| obj.incoming_call(&QString::from(&n)),
        );
        relay(
            qt.clone(),
            TELEPHONY,
            "CallsChanged",
            |obj, (c,): (String,)| show_calls(obj, &c),
        );
        relay(qt.clone(), TELEPHONY, "CallActionFailed", |obj, ()| {
            obj.call_action_failed();
        });
        relay(
            qt.clone(),
            TELEPHONY,
            "CallFailed",
            |obj, (r,): (String,)| obj.call_failed(&QString::from(&r)),
        );
        io::spawn(async move {
            let mut asked = false;
            refresh(&qt, &mut asked).await;
            if let Ok(grants) = answers("PermissionGranted", "telephony").await {
                let mut grants = std::pin::pin!(grants);
                while grants.next().await.is_some() {
                    refresh(&qt, &mut asked).await;
                }
            }
        });
    }
}

async fn refresh(qt: &Qt, asked: &mut bool) {
    if !allowed("telephony", asked).await.unwrap_or(false) {
        return;
    }
    let state = TELEPHONY.ask::<_, String>("CallState", &()).await;
    let modem = TELEPHONY.ask::<_, bool>("HasModem", &()).await;
    let number = TELEPHONY.ask::<_, String>("ActiveNumber", &()).await;
    let calls = TELEPHONY.ask::<_, String>("Calls", &()).await;
    let sims = TELEPHONY.ask::<_, Sims>("Sims", &()).await;
    qt.queue(move |mut obj| {
        if let Ok(c) = calls {
            show_calls(obj.as_mut(), &c);
        }
        if let Ok(sims) = sims {
            show_sims(obj.as_mut(), &sims);
        }
        if let Ok(s) = state {
            show_state(obj.as_mut(), &s);
        }
        if let Ok(m) = modem {
            show_modem(obj.as_mut(), m);
        }
        if let Ok(n) = number {
            show_number(obj, &n);
        }
    })
    .ok();
}

fn show_state(mut obj: Pin<&mut Telephony>, state: &str) {
    let state = QString::from(state);
    if obj.call_state != state {
        obj.as_mut().rust_mut().call_state = state.clone();
        obj.call_state_changed(&state);
    }
}

fn show_calls(mut obj: Pin<&mut Telephony>, calls: &str) {
    let calls = QString::from(calls);
    if obj.calls != calls {
        obj.as_mut().rust_mut().calls = calls;
        obj.calls_changed();
    }
}

fn show_modem(mut obj: Pin<&mut Telephony>, has_modem: bool) {
    if obj.has_modem != has_modem {
        obj.as_mut().rust_mut().has_modem = has_modem;
        obj.modem_changed(has_modem);
    }
}

fn show_number(mut obj: Pin<&mut Telephony>, number: &str) {
    let number = QString::from(number);
    if obj.active_number != number {
        obj.as_mut().rust_mut().active_number = number.clone();
        obj.active_number_changed(&number);
    }
}

fn show_sims(mut obj: Pin<&mut Telephony>, (sims, calls, texts, data, call): &Sims) {
    let list = sims
        .iter()
        .map(|(slot, operator, name, color, card, service, registered)| {
            let mut map = QMap::<QMapPair_QString_QVariant>::default();
            map.insert(QString::from("slot"), QVariant::from(slot));
            map.insert(
                QString::from("operator"),
                QVariant::from(&QString::from(operator.as_str())),
            );
            map.insert(
                QString::from("name"),
                QVariant::from(&QString::from(name.as_str())),
            );
            map.insert(QString::from("color"), QVariant::from(color));
            map.insert(
                QString::from("card"),
                QVariant::from(&QString::from(card.as_str())),
            );
            map.insert(
                QString::from("service"),
                QVariant::from(&QString::from(service.as_str())),
            );
            map.insert(QString::from("registered"), QVariant::from(registered));
            QVariant::from(&map)
        })
        .collect();
    let mut rust = obj.as_mut().rust_mut();
    rust.sims = list;
    rust.calls_sim = *calls;
    rust.texts_sim = *texts;
    rust.data_sim = *data;
    rust.call_sim = *call;
    obj.sims_changed();
}

impl Telephony {
    crate::shell::calls! { TELEPHONY;
        answer() => "Answer";
        hangup() => "Hangup";
        hold_call() => "HoldCall";
        merge_calls() => "MergeCalls";
        set_speakerphone(on: bool) => "SetSpeakerphone";
        set_call_muted(muted: bool) => "SetCallMuted";
        dial(number: &QString) => "Dial";
        dial_from(number: &QString, slot: i32) => "DialFrom";
        preview_ring(tone: &QString, vibration: &QString) => "PreviewRing";
        choose_sim(slot: i32) => "ChooseSim";
        send_dtmf(digit: &QString) => "SendDTMF";
        simulate_incoming_call(number: &QString) => "SimulateIncomingCall";
        simulate_call_state_change(state: &QString) => "SimulateCallStateChange";
    }
    crate::shell::asks! { TELEPHONY;
        is_speakerphone_on() -> bool => "IsSpeakerphoneOn";
        is_call_muted() -> bool => "IsCallMuted";
        rings() -> QString => "Rings";
        set_ring(group: &QString, numbers: &QStringList, slot: i32, tone: &QString, vibration: &QString) -> QString => "SetRing";
    }

    fn dial_emergency(&self, number: &QString) {
        self.dial(number);
    }

    fn load_cards(&self) {
        let qt = self.qt_thread();
        io::spawn(async move {
            let Ok(cards) = TELEPHONY.ask::<_, Vec<State>>("Cards", &()).await else {
                return;
            };
            qt.queue(move |mut obj| {
                obj.as_mut().rust_mut().cards = maps(&cards);
                obj.cards_changed();
            })
            .ok();
        });
    }

    fn ussd<B>(&self, method: &'static str, body: B)
    where
        B: serde::Serialize + zbus::DynamicType + Send + Sync + 'static,
    {
        let qt = self.qt_thread();
        io::spawn(async move {
            let reply = USSD.ask::<_, (String, bool)>(method, &body).await;
            qt.queue(move |obj| match reply {
                Ok((text, waiting)) => obj.ussd_reply(&QString::from(&text), waiting),
                Err(e) => obj.ussd_failed(&QString::from(&crate::shell::message(&e))),
            })
            .ok();
        });
    }

    fn send_ussd(&self, code: &QString, slot: i32) {
        let code = code.to_string();
        if slot == 0 {
            self.ussd("Initiate", (code,));
        } else {
            self.ussd("InitiateFrom", (code, slot));
        }
    }

    fn respond_ussd(&self, text: &QString) {
        self.ussd("Respond", (text.to_string(),));
    }

    fn cancel_ussd(&self) {
        USSD.call("Cancel", ());
    }
}
