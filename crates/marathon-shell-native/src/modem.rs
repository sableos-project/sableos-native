//! `Modem`: the modem's state for the status bar, Quick Settings
//! and the emergency-call affordances, mobile data, network modes and cell
//! broadcasts. One `ModemManager` object cache on the I/O thread: the managed
//! objects give every interface's properties at once, and the modem's
//! `PropertiesChanged` carries each change, so nothing is read again.
//!
//! A phone with two SIMs has two of `ModemManager`'s modems. The one whose SIM
//! is for mobile data is the modem everywhere here; the other has its signal,
//! calls and texts.

use crate::i18n::fl;
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::pin::Pin;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

/// The least time between two modem views for the UI.
const VIEW_GAP: Duration = Duration::from_millis(250);
/// The least time between two starts of mobile data on registration.
const DATA_RETRY_GAP: Duration = Duration::from_secs(60);
/// How long the radio stays on after an emergency call, for a callback.
const EMERGENCY_HOLD: Duration = Duration::from_mins(5);
/// The longest an emergency call waits for the radio to come on.
const WAKE_TIMEOUT: Duration = Duration::from_secs(30);
/// The phone's own modem software that could not be kept, one part a line
/// (modem, ims, gnss); written before the shell starts (q25-stock-copy).
const FIRMWARE_MISSING: &str = "/run/marathon-modem-firmware-missing";

use async_channel::{Receiver, Sender};
use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::{QList, QMap, QMapPair_QString_QVariant, QString, QStringList, QVariant};
use futures_lite::{future, stream, StreamExt};
use zbus::fdo::{DBusProxy, ObjectManagerProxy, PropertiesProxy};
use zbus::message::Header;
use zbus::message::Type as MessageType;
use zbus::{fdo, MatchRule, MessageStream};
use zbus::{OwnedObjectPath, OwnedVariant as OwnedValue, Variant as Value};

use crate::call_rules::{self, Verdict};
use crate::cards::Tone;
use crate::data_backoff::{self, activation_failed, Backoff};
use crate::ipc::{self, value, State};
use crate::network::{
    new_uuid, DeviceProxy, NmProxy, NmSettingsProxy, SavedConnectionProxy, Settings,
};
use crate::sim_hours::{self, Hours};
use crate::{io, log, ring_rules};
use marathon_rt::sims::{self, Choice};
use marathon_rt::wifi_calling;

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
        include!("cxx-qt-lib/qstringlist.h");
        type QStringList = cxx_qt_lib::QStringList;
        include!("cxx-qt-lib/qlist.h");
        type QList_QVariant = cxx_qt_lib::QList<cxx_qt_lib::QVariant>;
        include!("cxx-qt-lib/qmap.h");
        type QMap_QString_QVariant = cxx_qt_lib::QMap<cxx_qt_lib::QMapPair_QString_QVariant>;
    }

    extern "RustQt" {
        #[qobject]
        #[qproperty(bool, available, READ, NOTIFY)]
        #[qproperty(bool, modem_available, cxx_name = "modemAvailable", READ, NOTIFY)]
        #[qproperty(bool, modem_enabled, cxx_name = "modemEnabled", READ, NOTIFY)]
        #[qproperty(i32, signal_strength, cxx_name = "signalStrength", READ, NOTIFY)]
        #[qproperty(bool, registered, READ, NOTIFY)]
        #[qproperty(QString, operator_name, cxx_name = "operatorName", READ, NOTIFY)]
        #[qproperty(QString, network_type, cxx_name = "networkType", READ, NOTIFY)]
        #[qproperty(bool, roaming, READ, NOTIFY)]
        #[qproperty(bool, sim_present, cxx_name = "simPresent", READ, NOTIFY)]
        #[qproperty(bool, data_enabled, cxx_name = "dataEnabled", READ, NOTIFY)]
        /// Mobile data is up, not only on its way.
        #[qproperty(bool, data_connected, cxx_name = "dataConnected", READ, NOTIFY)]
        /// Mobile data stopped dialling after failing again and again.
        #[qproperty(bool, data_failed, cxx_name = "dataFailed", READ, NOTIFY)]
        #[qproperty(bool, data_roaming_allowed, cxx_name = "dataRoamingAllowed", READ, WRITE = set_data_roaming_allowed, NOTIFY)]
        #[qproperty(QList_QVariant, supported_modes, cxx_name = "supportedModes", READ, NOTIFY = modes_changed)]
        #[qproperty(u32, current_modes, cxx_name = "allowedModes", READ, NOTIFY)]
        #[qproperty(bool, emergency_only, cxx_name = "emergencyOnly", READ, NOTIFY)]
        #[qproperty(
            QStringList,
            sim_emergency_numbers,
            cxx_name = "simEmergencyNumbers",
            READ,
            NOTIFY
        )]
        /// Cell broadcasts not yet acknowledged, newest last.
        #[qproperty(
            QList_QVariant,
            active_broadcasts,
            cxx_name = "activeBroadcasts",
            READ,
            NOTIFY
        )]
        /// "idle", "dialing", "ringing", "incoming", "active", "held",
        /// "waiting" or "terminated".
        #[qproperty(QString, call_state, cxx_name = "callState", READ, NOTIFY = call_state_changed)]
        #[qproperty(QString, active_number, cxx_name = "activeNumber", READ, NOTIFY = active_number_changed)]
        /// The modem can make calls.
        #[qproperty(bool, has_modem, cxx_name = "hasModem", READ, NOTIFY = modem_changed)]
        /// SableOS: every call there is, the one in front first, as JSON:
        /// `[{number, state, incoming, answeredMs}]`.
        #[qproperty(QString, calls, READ, NOTIFY = calls_changed)]
        /// The call's audio: on the loudspeaker; the microphone muted.
        #[qproperty(bool, speakerphone, READ, NOTIFY = call_audio_changed)]
        #[qproperty(bool, call_muted, cxx_name = "callMuted", READ, NOTIFY = call_audio_changed)]
        /// Each SIM in the phone, by slot: maps of `slot`, `operator`,
        /// `registered`, `strength`, `networkType`, `name` and `color`.
        #[qproperty(QList_QVariant, sims, READ, NOTIFY = sims_changed)]
        /// The SIM for calls, for a text to someone new and for mobile data.
        #[qproperty(i32, calls_sim, cxx_name = "callsSim", READ, NOTIFY = sims_changed)]
        #[qproperty(i32, texts_sim, cxx_name = "textsSim", READ, NOTIFY = sims_changed)]
        #[qproperty(i32, data_sim, cxx_name = "dataSim", READ, NOTIFY = sims_changed)]
        /// The SIM of the call there is, 0 with none or before it is known.
        #[qproperty(i32, call_sim, cxx_name = "callSim", READ, NOTIFY = sims_changed)]
        type Modem = super::ModemRust;

        #[qsignal]
        #[cxx_name = "callsChanged"]
        fn calls_changed(self: Pin<&mut Self>);
        /// Another call comes in while one is up.
        #[qsignal]
        #[cxx_name = "waitingCall"]
        fn waiting_call(self: Pin<&mut Self>, number: &QString);
        /// The modem or the network refused to hold, swap or join.
        #[qsignal]
        #[cxx_name = "callActionFailed"]
        fn call_action_failed(self: Pin<&mut Self>);
        /// Holds the call, takes it back, or swaps it with the one on hold.
        #[qinvokable]
        #[cxx_name = "holdCall"]
        fn hold_call(self: &Modem);
        /// Answers the waiting call; the one in front ends or goes on hold.
        #[qinvokable]
        #[cxx_name = "answerWaiting"]
        fn answer_waiting(self: Pin<&mut Modem>, end_current: bool);
        #[qinvokable]
        #[cxx_name = "declineWaiting"]
        fn decline_waiting(self: Pin<&mut Modem>);
        /// Joins the call on hold to the one in front.
        #[qinvokable]
        #[cxx_name = "mergeCalls"]
        fn merge_calls(self: &Modem);
        #[qsignal]
        #[cxx_name = "simsChanged"]
        fn sims_changed(self: Pin<&mut Self>);
        /// `kind`: "calls", "texts" or "data".
        #[qinvokable]
        #[cxx_name = "setSimFor"]
        fn set_sim_for(self: Pin<&mut Modem>, kind: &QString, slot: i32);
        /// What the person calls the SIM in `slot`, and its color.
        #[qinvokable]
        #[cxx_name = "setSimLabel"]
        fn name_sim(self: Pin<&mut Modem>, slot: i32, name: &QString, color: i32);
        /// Keeps the SIM in a slot to its home network, or lets it roam.
        #[qinvokable]
        #[cxx_name = "setSimHome"]
        fn set_sim_home(self: Pin<&mut Modem>, slot: i32, home: bool);
        /// Whether the SIM in a slot may use mobile data while it roams.
        #[qinvokable]
        #[cxx_name = "setSimRoaming"]
        fn set_sim_roaming(self: Pin<&mut Modem>, slot: i32, allowed: bool);
        /// Lets the SIM in a slot take calls and texts over Wi-Fi ("wifi") or
        /// over the other SIM's mobile data ("sim") while it has no network.
        #[qinvokable]
        #[cxx_name = "setSimWay"]
        fn set_sim_way(self: Pin<&mut Modem>, slot: i32, way: &QString, on: bool);
        /// Switches the SIM in `slot` off or on.
        #[qinvokable]
        #[cxx_name = "setSimOff"]
        fn set_sim_off(self: Pin<&mut Modem>, slot: i32, off: bool);
        /// Dials with one SIM; 0 for the one calls go by.
        #[qinvokable]
        #[cxx_name = "dialFrom"]
        fn dial_from(self: Pin<&mut Modem>, number: &QString, slot: i32);

        #[qsignal]
        #[cxx_name = "callAudioChanged"]
        fn call_audio_changed(self: Pin<&mut Self>);
        #[qinvokable]
        #[cxx_name = "setSpeakerphone"]
        fn set_speakerphone(self: Pin<&mut Modem>, on: bool);
        #[qinvokable]
        #[cxx_name = "setCallMuted"]
        fn set_call_muted(self: Pin<&mut Modem>, muted: bool);

        #[qsignal]
        #[cxx_name = "callStateChanged"]
        fn call_state_changed(self: Pin<&mut Self>, state: &QString);
        #[qsignal]
        #[cxx_name = "activeNumberChanged"]
        fn active_number_changed(self: Pin<&mut Self>, number: &QString);
        #[qsignal]
        #[cxx_name = "modemChanged"]
        fn modem_changed(self: Pin<&mut Self>, has_modem: bool);
        #[qsignal]
        #[cxx_name = "incomingCall"]
        fn incoming_call(self: Pin<&mut Self>, number: &QString);
        #[qsignal]
        #[cxx_name = "callFailed"]
        fn call_failed(self: Pin<&mut Self>, reason: &QString);
        /// `kind`: "incoming", "outgoing", "missed", "rejected" or "blocked".
        #[qsignal]
        #[cxx_name = "callEnded"]
        fn call_ended(
            self: Pin<&mut Self>,
            number: &QString,
            kind: &QString,
            started_ms: i64,
            duration_seconds: i32,
            sim: i32,
        );

        #[qinvokable]
        fn dial(self: Pin<&mut Modem>, number: &QString);
        /// Dials after an audit line that lands whatever the modem does.
        #[qinvokable]
        #[cxx_name = "dialEmergency"]
        fn dial_emergency(self: Pin<&mut Modem>, number: &QString);
        #[qinvokable]
        fn answer(self: Pin<&mut Modem>);
        #[qinvokable]
        fn hangup(self: Pin<&mut Modem>);
        #[qinvokable]
        #[cxx_name = "sendDTMF"]
        fn send_dtmf(self: &Modem, digit: &QString);
        /// The Phone app's rules for who may ring, as `call_rules` reads them.
        #[qinvokable]
        #[cxx_name = "setCallRules"]
        fn set_call_rules(self: &Modem, json: &QString);
        /// Whether a caller is to be shown without a sound.
        #[qinvokable]
        #[cxx_name = "isQuietCaller"]
        fn is_quiet_caller(self: &Modem, number: &QString) -> bool;
        /// The ringtone a call from this number to `callSim` has, "" for the
        /// phone's, and how it vibrates while it rings: vibrate, pause, … in ms.
        #[qinvokable]
        #[cxx_name = "ringTone"]
        fn ring_tone(self: &Modem, number: &QString) -> QString;
        /// The sound of a text to the SIM in `slot`, "" for the phone's.
        #[qinvokable]
        #[cxx_name = "textTone"]
        fn text_tone(self: &Modem, slot: i32) -> QString;
        #[qinvokable]
        #[cxx_name = "ringVibration"]
        fn ring_vibration(self: &Modem, number: &QString) -> QList_QVariant;
        /// Whether texts from this number are to come without a notification.
        #[qinvokable]
        #[cxx_name = "isBlockedSender"]
        fn is_blocked_sender(self: &Modem, number: &QString) -> bool;
        #[qinvokable]
        #[cxx_name = "simulateIncomingCall"]
        fn simulate_incoming_call(self: Pin<&mut Modem>, number: &QString);
        #[qinvokable]
        #[cxx_name = "simulateCallStateChange"]
        fn simulate_call_state_change(self: Pin<&mut Modem>, state: &QString);

        #[qsignal]
        #[cxx_name = "modesChanged"]
        fn modes_changed(self: Pin<&mut Self>);
        #[qsignal]
        #[cxx_name = "broadcastReceived"]
        fn broadcast_received(self: Pin<&mut Self>, broadcast: &QMap_QString_QVariant);

        #[cxx_name = "setDataRoamingAllowed"]
        fn set_data_roaming_allowed(self: Pin<&mut Modem>, allowed: bool);
        #[qinvokable]
        fn enable(self: &Modem);
        #[qinvokable]
        fn disable(self: &Modem);
        #[qinvokable]
        #[cxx_name = "enableData"]
        fn enable_data(self: Pin<&mut Modem>);
        #[qinvokable]
        #[cxx_name = "disableData"]
        fn disable_data(self: Pin<&mut Modem>);
        /// One of `supportedModes`, each a ModemManager `MMModemMode` mask.
        #[qinvokable]
        #[cxx_name = "setAllowedModes"]
        fn set_allowed_modes(self: &Modem, allowed: u32);
        #[qinvokable]
        fn acknowledge(self: Pin<&mut Modem>, path: &QString);
    }

    impl cxx_qt::Threading for Modem {}
    impl cxx_qt::Initialize for Modem {}
}

use qobject::Modem;

#[derive(Default)]
#[allow(clippy::struct_excessive_bools, reason = "the QML properties")]
pub struct ModemRust {
    available: bool,
    modem_available: bool,
    modem_enabled: bool,
    signal_strength: i32,
    registered: bool,
    operator_name: QString,
    network_type: QString,
    roaming: bool,
    sim_present: bool,
    data_enabled: bool,
    data_connected: bool,
    data_failed: bool,
    data_roaming_allowed: bool,
    /// Of the SIM that mobile data goes by now.
    data_iccid: String,
    supported_modes: QList<QVariant>,
    current_modes: u32,
    emergency_only: bool,
    sim_emergency_numbers: QStringList,
    active_broadcasts: QList<QVariant>,
    broadcasts: Vec<Broadcast>,
    call_state: QString,
    active_number: QString,
    has_modem: bool,
    speakerphone: bool,
    call_muted: bool,
    sims: QList<QVariant>,
    lines: Vec<Line>,
    calls_sim: i32,
    texts_sim: i32,
    data_sim: i32,
    call_sim: i32,
    call: Option<String>,
    logged: Option<LoggedCall>,
    /// A second call: waiting, on hold, or joined to the first.
    other: Option<OtherCall>,
    calls: QString,
    actor: Option<Sender<Command>>,
    firmware_missing: Vec<String>,
}

/// The call being logged for the history: who, which way, when.
struct LoggedCall {
    number: String,
    incoming: bool,
    started_ms: i64,
    answered_ms: Option<i64>,
    rejected: bool,
    /// Ended by the owner's rules.
    blocked: bool,
}

/// The call that is not in front.
struct OtherCall {
    path: Option<String>,
    number: String,
    state: String,
    logged: Option<LoggedCall>,
}

/// Whether the other call is the one spoken with now: the modem took it up
/// and left the one in front.
fn changes_places(front: &str, other: &str) -> bool {
    other == "active" && front != "active"
}

/// One call as QML reads it.
fn call_json(number: &str, state: &str, logged: Option<&LoggedCall>) -> serde_json::Value {
    serde_json::json!({
        "number": number,
        "state": state,
        "incoming": logged.is_some_and(|l| l.incoming),
        "answeredMs": logged.and_then(|l| l.answered_ms).unwrap_or(0),
    })
}

/// `ModemManager`'s `MMCallState`; a deleted call (None) is over.
fn state_name(state: Option<u32>) -> &'static str {
    match state {
        None => "idle",
        Some(1) => "dialing",
        Some(2) => "ringing",
        Some(3) => "incoming",
        Some(4) => "active",
        Some(5) => "held",
        Some(6) => "waiting",
        Some(7) => "terminated",
        Some(_) => "unknown",
    }
}

fn over(state: &str) -> bool {
    matches!(state, "idle" | "terminated")
}

impl LoggedCall {
    fn ringing(number: &str) -> Self {
        Self {
            number: number.to_owned(),
            incoming: true,
            started_ms: now_ms(),
            answered_ms: None,
            rejected: false,
            blocked: false,
        }
    }

    /// Follows a call's state: an outgoing call is logged from its dialing,
    /// answered or not.
    fn track(logged: &mut Option<Self>, state: &str, number: &str, now: i64) {
        if !matches!(state, "dialing" | "ringing" | "active") {
            return;
        }
        let call = logged.get_or_insert_with(|| Self {
            number: number.to_owned(),
            incoming: false,
            started_ms: now,
            answered_ms: None,
            rejected: false,
            blocked: false,
        });
        if state == "active" {
            call.answered_ms.get_or_insert(now);
        }
    }

    fn kind(&self) -> &'static str {
        if self.blocked {
            return "blocked";
        }
        match (self.incoming, self.answered_ms, self.rejected) {
            (true, None, true) => "rejected",
            (true, None, false) => "missed",
            (true, Some(_), _) => "incoming",
            (false, _, _) => "outgoing",
        }
    }

    fn duration(&self, now: i64) -> i32 {
        self.answered_ms
            .map_or(0, |at| i32::try_from((now - at) / 1000).unwrap_or(0))
    }
}

const SIMULATED_CALL: &str = "/org/freedesktop/ModemManager1/Call/simulate";
const SIMULATED_WAITING: &str = "/org/freedesktop/ModemManager1/Call/simulate_waiting";

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| i64::try_from(d.as_millis()).unwrap_or(0))
}

enum Command {
    Enable(bool),
    Data(bool, bool),
    /// A retry after failed activations, of the backoff's generation.
    DataRetry(u32),
    /// Data roaming allowed: written to the profile at once.
    Roaming(bool),
    /// The modes for the SIM in a slot, 0 for the one mobile data goes by.
    Modes(u32, i32),
    /// The number and the SIM's slot, 0 for the one calls go by.
    Dial(String, i32),
    /// Another SIM for mobile data.
    DataSim,
    /// The SIM in a slot switched off (false) or on.
    SimPower(i32, bool),
    /// The SIM in a slot kept to its home network (true) or let to roam.
    Home(i32, bool),
    /// Powers the radio on for an emergency call to the number, then dials it.
    Wake(String),
    /// The emergency hold may have run out.
    HoldOver,
    Call(String, CallAction),
    /// Ends every call the modem has, tracked or not.
    HangupAll,
    /// Active calls on hold, or ended with `true`; then the waiting call, or
    /// else the one on hold, is taken up.
    Next(bool),
    Inhibit(bool),
    /// What a SIM may use besides its own network has changed.
    Ways,
}

enum CallAction {
    Accept,
    Hangup,
    /// Joins this call, on hold, to the active one.
    Join,
    Dtmf(String),
}

/// Sets a property and emits its change signal if it changed.
static QT: std::sync::OnceLock<cxx_qt::CxxQtThread<Modem>> = std::sync::OnceLock::new();

/// Dials, from another of the shell's Rust objects.
pub(crate) fn dial(number: &str) {
    let number = QString::from(number);
    if let Some(qt) = QT.get() {
        qt.queue(move |obj| obj.dial(&number)).ok();
    }
}

impl cxx_qt::Initialize for Modem {
    fn initialize(mut self: Pin<&mut Self>) {
        QT.set(self.qt_thread()).ok();
        sim_hours::start(self.qt_thread());
        let (tx, rx) = async_channel::bounded(16);
        let qt = self.qt_thread();
        io::each_system_bus(move |_| run(qt.clone(), rx.clone()));
        let mut rust = self.as_mut().rust_mut();
        rust.actor = Some(tx);
        let choice = Choice::load();
        (rust.calls_sim, rust.texts_sim, rust.data_sim) = (choice.calls, choice.texts, choice.data);
        rust.call_state = QString::from("idle");
        rust.calls = QString::from("[]");
        rust.firmware_missing = firmware_missing(FIRMWARE_MISSING);
        let push = |obj: Pin<&mut Self>| ipc::signal("Modem", "StateChanged", (state(&obj),));
        self.as_mut().on_modem_available_changed(push).release();
        self.as_mut().on_modem_enabled_changed(push).release();
        self.as_mut().on_sim_present_changed(push).release();
        self.as_mut().on_registered_changed(push).release();
        self.as_mut().on_operator_name_changed(push).release();
        self.as_mut().on_signal_strength_changed(push).release();
        self.as_mut().on_network_type_changed(push).release();
        self.as_mut().on_roaming_changed(push).release();
        self.as_mut().on_data_enabled_changed(push).release();
        self.as_mut().on_data_connected_changed(push).release();
        self.as_mut().on_data_failed_changed(push).release();
        self.as_mut()
            .on_data_roaming_allowed_changed(push)
            .release();
        self.as_mut().on_modes_changed(push).release();
        self.as_mut()
            .on_sims_changed(|obj| {
                ipc::signal("Modem", "StateChanged", (state(&obj),));
                ipc::signal("Telephony", "SimsChanged", (lines(&obj),));
            })
            .release();
        self.as_mut()
            .on_call_state_changed(|_, s| {
                ipc::signal("Telephony", "CallStateChanged", (s.to_string(),));
            })
            .release();
        self.as_mut()
            .on_incoming_call(|_, n| ipc::signal("Telephony", "IncomingCall", (n.to_string(),)))
            .release();
        self.as_mut()
            .on_calls_changed(|obj| {
                ipc::signal("Telephony", "CallsChanged", (obj.calls.to_string(),));
            })
            .release();
        self.as_mut()
            .on_call_action_failed(|_| ipc::signal("Telephony", "CallActionFailed", ()))
            .release();
        self.as_mut()
            .on_call_failed(|_, r| ipc::signal("Telephony", "CallFailed", (r.to_string(),)))
            .release();
        self.as_mut()
            .on_modem_changed(|_, m| ipc::signal("Telephony", "ModemChanged", (m,)))
            .release();
        self.as_mut()
            .on_active_number_changed(|_, n| {
                ipc::signal("Telephony", "ActiveNumberChanged", (n.to_string(),));
            })
            .release();
        ipc::export(
            "Modem",
            Modem1 {
                qt: self.qt_thread(),
            },
        );
        ipc::export(
            "Telephony",
            Telephony1 {
                qt: self.qt_thread(),
            },
        );
    }
}

impl Modem {
    fn send(&self, command: Command) {
        if !self.modem_available {
            return;
        }
        if let Some(actor) = &self.actor {
            actor.try_send(command).ok();
        }
    }

    fn command(&self, command: Command) {
        if let Some(actor) = &self.actor {
            actor.try_send(command).ok();
        }
    }

    fn dial(self: Pin<&mut Self>, number: &QString) {
        let emergency = is_emergency(&number.to_string());
        if emergency {
            call_rules::emergency_called(now_ms());
        }
        self.place(number, emergency, 0);
    }

    fn dial_from(self: Pin<&mut Self>, number: &QString, slot: i32) {
        // Any network carries an emergency call.
        if is_emergency(&number.to_string()) {
            self.dial(number);
        } else {
            self.place(number, false, slot);
        }
    }

    fn name_sim(self: Pin<&mut Self>, slot: i32, name: &QString, color: i32) {
        self.set_sim_label(slot, &name.to_string(), color);
    }

    fn set_sim_for(mut self: Pin<&mut Self>, kind: &QString, slot: i32) {
        let mut choice = Choice::load();
        let kind = kind.to_string();
        if !choice.set(&kind, slot) {
            return;
        }
        if let Err(e) = choice.save() {
            log::warn("modem", format_args!("the SIM for {kind} is not kept: {e}"));
        }
        if self.as_mut().settle_sims() {
            self.as_mut().sims_changed();
        }
        if kind == "data" || kind == "failover" {
            self.as_mut().relabel();
            self.command(Command::DataSim);
        }
    }

    /// The SIM for each use, by what is chosen and which SIMs there are;
    /// whether that is another than before. The choice itself stays, for when
    /// a SIM is back.
    fn settle_sims(mut self: Pin<&mut Self>) -> bool {
        let choice = Choice::load();
        let usable: Vec<i32> = self
            .lines
            .iter()
            .filter(|l| !l.off)
            .map(|l| l.slot)
            .collect();
        let settle = |slot| sims::settle(slot, &usable);
        let now = (
            settle(choice.calls),
            settle(choice.texts),
            settle(choice.data),
        );
        let mut rust = self.as_mut().rust_mut();
        let changed = (rust.calls_sim, rust.texts_sim, rust.data_sim) != now;
        (rust.calls_sim, rust.texts_sim, rust.data_sim) = now;
        changed
    }

    /// Switches the SIM in `slot` off or on. Not the one for mobile data, nor
    /// the only one.
    fn set_sim_off(mut self: Pin<&mut Self>, slot: i32, off: bool) {
        if off && self.lines.len() < 2 {
            return;
        }
        let mut choice = Choice::load();
        if !choice.set("off", if off { slot } else { 0 }) {
            return;
        }
        if let Err(e) = choice.save() {
            log::warn("modem", format_args!("the SIM's switch is not kept: {e}"));
        }
        self.as_mut().relabel();
        self.command(Command::SimPower(slot, !off));
        self.command(Command::Ways);
    }

    /// What its home network is, the actor knows.
    fn set_sim_home(self: Pin<&mut Self>, slot: i32, home: bool) {
        self.send(Command::Home(slot, home));
    }

    /// Keeps whether the SIM in `slot` may use mobile data while it roams.
    fn set_sim_roaming(mut self: Pin<&mut Self>, slot: i32, allowed: bool) {
        let Some(line) = self.lines.iter().find(|l| l.slot == slot) else {
            return;
        };
        let iccid = line.iccid.clone();
        if !iccid.is_empty() {
            if let Err(e) = crate::cards::give_roaming(&iccid, allowed) {
                log::warn("modem", format_args!("data roaming is not kept: {e}"));
            }
            self.as_mut().relabel();
        }
        // The profile of mobile data has it for the SIM that data goes by.
        if iccid == self.data_iccid {
            self.roams(allowed);
        }
    }

    /// Keeps whether the SIM in `slot` may take calls and texts over Wi-Fi
    /// ("wifi") or over the other SIM's mobile data ("sim").
    fn set_sim_way(self: Pin<&mut Self>, slot: i32, way: &QString, on: bool) {
        let Some(line) = self
            .lines
            .iter()
            .find(|l| l.slot == slot && !l.iccid.is_empty())
        else {
            return;
        };
        let mut ways = line.ways;
        match way.to_string().as_str() {
            "wifi" => ways.wifi = on,
            "sim" => ways.other = on,
            _ => return,
        }
        if let Err(e) = crate::cards::give_ways(&line.iccid, ways) {
            log::warn(
                "modem",
                format_args!("the SIM's ways to call are not kept: {e}"),
            );
        }
        self.command(Command::Ways);
        self.relabel();
    }

    /// Keeps the hours the SIM in `slot` is on; without them it stays on.
    fn set_sim_hours(self: Pin<&mut Self>, slot: i32, hours: Hours) {
        let Some(line) = self
            .lines
            .iter()
            .find(|l| l.slot == slot && !l.iccid.is_empty())
        else {
            return;
        };
        if !hours.is_sound() {
            return;
        }
        let forgotten = hours.days == 0 && line.hours.days != 0 && line.off;
        if let Err(e) = sim_hours::give(&line.iccid, hours) {
            log::warn("modem", format_args!("the SIM's hours are not kept: {e}"));
            return;
        }
        if forgotten {
            self.set_sim_off(slot, false);
        } else {
            self.relabel();
        }
    }

    /// Turns a SIM on or off as its hours say; false if it can't yet.
    pub(crate) fn by_hours(self: Pin<&mut Self>, iccid: &str, on: bool) -> bool {
        let Some(line) = self.lines.iter().find(|l| l.iccid == iccid) else {
            return false;
        };
        if line.off != on {
            return true;
        }
        let slot = line.slot;
        if !on {
            // The phone keeps one SIM on, and the one for data.
            let last = self.lines.iter().all(|l| l.off || l.slot == slot);
            if last || self.data_sim == slot {
                return true;
            }
            if self.call_state.to_string() != "idle" {
                return false;
            }
        }
        self.set_sim_off(slot, !on);
        true
    }

    /// Keeps a sound of the SIM in `slot`.
    fn set_sim_tone(self: Pin<&mut Self>, slot: i32, of: Tone, tone: &str) {
        let Some(line) = self
            .lines
            .iter()
            .find(|l| l.slot == slot && !l.iccid.is_empty())
        else {
            return;
        };
        if let Err(e) = crate::cards::give_tone(&line.iccid, of, tone) {
            log::warn("modem", format_args!("the SIM's sound is not kept: {e}"));
        }
        self.relabel();
    }

    fn relabel(mut self: Pin<&mut Self>) {
        let mut lines = self.lines.clone();
        label(&mut lines);
        self.as_mut().show_lines(lines);
    }

    fn show_lines(mut self: Pin<&mut Self>, lines: Vec<Line>) {
        if self.lines == lines {
            return;
        }
        let sims = lines.iter().map(|l| QVariant::from(&l.map())).collect();
        let mut rust = self.as_mut().rust_mut();
        rust.sims = sims;
        rust.lines = lines;
        self.as_mut().settle_sims();
        self.as_mut().sims_changed();
    }

    /// Keeps what the person calls the SIM in `slot`.
    fn set_sim_label(self: Pin<&mut Self>, slot: i32, name: &str, color: i32) {
        let Some(line) = self
            .lines
            .iter()
            .find(|l| l.slot == slot && !l.iccid.is_empty())
        else {
            return;
        };
        if let Err(e) = crate::cards::give_label(&line.iccid, name, color) {
            log::warn("modem", format_args!("the SIM's name is not kept: {e}"));
        }
        self.relabel();
    }

    fn set_call_sim(mut self: Pin<&mut Self>, slot: i32) {
        if self.call_sim != slot {
            self.as_mut().rust_mut().call_sim = slot;
            self.sims_changed();
        }
    }

    fn place(mut self: Pin<&mut Self>, number: &QString, emergency: bool, slot: i32) {
        if number.is_empty() {
            return;
        }
        if !self.has_modem {
            return self.call_failed(&QString::from(fl!("modem-none")));
        }
        // A call that is up goes on hold for the new one; the network has
        // room for two. An emergency call takes the place of either.
        if !over(&self.call_state.to_string()) {
            let front = self.call_state.to_string();
            let room = self.other.is_none() && matches!(front.as_str(), "active" | "held");
            if !room && !emergency {
                return self.call_action_failed();
            }
            self.as_mut().end_other();
            if front == "active" {
                self.command(Command::Next(false));
            }
            let mut front = self.as_mut().take_front();
            if front.state == "active" {
                "held".clone_into(&mut front.state);
            }
            self.as_mut().rust_mut().other = Some(front);
            self.as_mut().rust_mut().call_state = QString::from("idle");
        }
        // The call screen opens at once; ModemManager's call states follow.
        self.as_mut().set_active_number(&number.to_string());
        self.as_mut().set_call_state("dialing");
        let number = number.to_string();
        self.command(if emergency {
            Command::Wake(number)
        } else {
            Command::Dial(number, slot)
        });
    }

    /// Dials once the radio is on, unless the call was given up meanwhile.
    fn dial_woken(&self, number: &str) {
        if self.call_state.to_string() == "dialing"
            && self.call.is_none()
            && self.active_number.to_string() == number
        {
            self.command(Command::Dial(number.to_owned(), 0));
        }
    }

    fn dial_emergency(self: Pin<&mut Self>, number: &QString) {
        log::warn(
            "SECURITY",
            format_args!(
                "Emergency dial: number={number} operator={}",
                self.operator_name
            ),
        );
        call_rules::emergency_called(now_ms());
        self.place(number, true, 0);
    }

    fn answer(mut self: Pin<&mut Self>) {
        let Some(call) = self.call.clone() else {
            return;
        };
        if call != SIMULATED_CALL {
            self.command(Command::Call(call, CallAction::Accept));
        }
        self.as_mut().set_call_state("active");
    }

    fn hangup(mut self: Pin<&mut Self>) {
        // Joined calls end together.
        if self.other.as_ref().is_some_and(|o| o.state == "active") {
            self.as_mut().end_other();
        }
        // With no call of ours the modem may still have one: end call ends it.
        let Some(call) = self.call.clone() else {
            self.command(Command::HangupAll);
            self.set_call_state("idle");
            return;
        };
        if self.call_state.to_string() == "incoming" {
            if let Some(logged) = &mut self.as_mut().rust_mut().logged {
                logged.rejected = true;
            }
        }
        if call != SIMULATED_CALL {
            self.command(Command::Call(call, CallAction::Hangup));
        }
        self.set_call_state("idle");
    }

    /// The call in front, taken from its place.
    fn take_front(mut self: Pin<&mut Self>) -> OtherCall {
        let (number, state) = (self.active_number.to_string(), self.call_state.to_string());
        let mut rust = self.as_mut().rust_mut();
        OtherCall {
            path: rust.call.take(),
            number,
            state,
            logged: rust.logged.take(),
        }
    }

    /// Puts a call in front, whose state it keeps.
    fn put_front(mut self: Pin<&mut Self>, call: OtherCall) {
        let state = QString::from(call.state.as_str());
        let mut rust = self.as_mut().rust_mut();
        rust.call = call.path;
        rust.logged = call.logged;
        rust.call_state = state.clone();
        self.as_mut().set_active_number(&call.number);
        self.as_mut().call_state_changed(&state);
        self.show_calls();
    }

    fn show_calls(mut self: Pin<&mut Self>) {
        let front = self.call_state.to_string();
        let mut calls = Vec::new();
        if !over(&front) {
            calls.push(call_json(
                &self.active_number.to_string(),
                &front,
                self.logged.as_ref(),
            ));
        }
        if let Some(other) = &self.other {
            calls.push(call_json(
                &other.number,
                &other.state,
                other.logged.as_ref(),
            ));
        }
        let calls = QString::from(serde_json::Value::from(calls).to_string().as_str());
        if self.calls != calls {
            self.as_mut().rust_mut().calls = calls;
            self.calls_changed();
        }
    }

    fn hold_call(&self) {
        self.command(Command::Next(false));
    }

    fn answer_waiting(self: Pin<&mut Self>, end_current: bool) {
        if self.other.as_ref().is_some_and(|o| o.state == "waiting") {
            self.command(Command::Next(end_current));
        }
    }

    fn decline_waiting(mut self: Pin<&mut Self>) {
        if self.other.as_ref().is_none_or(|o| o.state != "waiting") {
            return;
        }
        if let Some(logged) = self
            .as_mut()
            .rust_mut()
            .other
            .as_mut()
            .and_then(|o| o.logged.as_mut())
        {
            logged.rejected = true;
        }
        self.end_other();
    }

    fn merge_calls(&self) {
        let Some(other) = &self.other else { return };
        let held = if other.state == "held" {
            other.path.clone()
        } else {
            self.call.clone()
        };
        if let Some(held) = held {
            self.command(Command::Call(held, CallAction::Join));
        }
    }

    /// Ends the call that is not in front.
    fn end_other(self: Pin<&mut Self>) {
        if let Some(path) = self.other.as_ref().and_then(|o| o.path.clone()) {
            if path != SIMULATED_WAITING {
                self.command(Command::Call(path, CallAction::Hangup));
            }
        }
        self.other_over();
    }

    /// The call that is not in front is over: into the history.
    fn other_over(mut self: Pin<&mut Self>) {
        let Some(other) = self.as_mut().rust_mut().other.take() else {
            return;
        };
        if let Some(call) = other.logged {
            // Both calls are on one SIM.
            let sim = self.call_sim;
            self.as_mut().call_ended(
                &QString::from(call.number.as_str()),
                &QString::from(call.kind()),
                call.started_ms,
                call.duration(now_ms()),
                sim,
            );
        }
        self.show_calls();
    }

    fn other_changed(mut self: Pin<&mut Self>, state: &str) {
        if over(state) {
            return self.other_over();
        }
        let front = self.call_state.to_string();
        if let Some(other) = self.as_mut().rust_mut().other.as_mut() {
            state.clone_into(&mut other.state);
            if state == "active" {
                if let Some(logged) = &mut other.logged {
                    logged.answered_ms.get_or_insert_with(now_ms);
                }
            }
        }
        if changes_places(&front, state) {
            self.as_mut().swap_places();
        }
        self.show_calls();
    }

    fn swap_places(mut self: Pin<&mut Self>) {
        let Some(other) = self.as_mut().rust_mut().other.take() else {
            return;
        };
        let front = self.as_mut().take_front();
        self.as_mut().rust_mut().other = Some(front);
        self.put_front(other);
    }

    fn send_dtmf(&self, digit: &QString) {
        if let (Some(call), true) = (&self.call, self.call_state.to_string() == "active") {
            self.command(Command::Call(
                call.clone(),
                CallAction::Dtmf(digit.to_string()),
            ));
        }
    }

    #[allow(clippy::unused_self, reason = "the QObject's method")]
    fn set_call_rules(&self, json: &QString) {
        if let Err(e) = call_rules::set(&json.to_string()) {
            log::warn("modem", format_args!("call rules: {e}"));
        }
    }

    #[allow(clippy::unused_self, reason = "the QObject's method")]
    fn is_quiet_caller(&self, number: &QString) -> bool {
        call_rules::verdict(&number.to_string(), now_ms()) == Verdict::Quiet
    }

    /// The SIM of the call there is.
    fn call_line(&self) -> Option<&Line> {
        self.lines.iter().find(|l| l.slot == self.call_sim)
    }

    fn ring_tone(&self, number: &QString) -> QString {
        let line = self.call_line();
        let tone = ring_rules::pick(&number.to_string(), line.map_or("", |l| &l.iccid), |tone| {
            std::path::Path::new(&crate::audio::local(tone)).exists()
        })
        .0;
        QString::from(if tone.is_empty() {
            line.map_or("", |l| &l.ringtone)
        } else {
            &tone
        })
    }

    fn text_tone(&self, slot: i32) -> QString {
        let tone = self
            .lines
            .iter()
            .find(|l| l.slot == slot)
            .map_or("", |l| &l.text_tone);
        let there = std::path::Path::new(&crate::audio::local(tone)).exists();
        QString::from(if there { tone } else { "" })
    }

    fn ring_vibration(&self, number: &QString) -> QList<QVariant> {
        let sim = self.call_line().map_or("", |l| &l.iccid);
        let name = ring_rules::pick(&number.to_string(), sim, |_| true).1;
        ring_rules::ringing(ring_rules::vibration(&name))
            .iter()
            .map(QVariant::from)
            .collect()
    }

    /// What Phone and Contacts show of the ringing: the rules, those of a
    /// SIM that is not in the phone left out, and what there is to choose.
    fn rings(&self) -> String {
        let slot = |iccid: &str| {
            if iccid.is_empty() {
                Some(0)
            } else {
                self.lines.iter().find(|l| l.iccid == iccid).map(|l| l.slot)
            }
        };
        let rule = |rule: &ring_rules::Rule| {
            Some(serde_json::json!({
                "group": rule.group,
                "numbers": rule.numbers,
                "slot": slot(&rule.sim)?,
                "tone": rule.tone,
                "vibration": rule.vibration,
            }))
        };
        let sim = |l: &Line| {
            serde_json::json!({
                "slot": l.slot,
                "name": l.name,
                "color": l.color,
                "operator": l.operator,
                "tone": l.ringtone,
            })
        };
        let tones: Vec<_> = QList::<QString>::from(&crate::settings::sounds(&["ringtones"]))
            .iter()
            .map(|path| {
                let path = path.to_string();
                serde_json::json!({ "name": crate::settings::sound_name(&path), "id": path })
            })
            .collect();
        serde_json::json!({
            "rules": ring_rules::rules().iter().filter_map(rule).collect::<Vec<_>>(),
            "sims": self.lines.iter().map(sim).collect::<Vec<_>>(),
            "tones": tones,
            "vibrations": ring_rules::VIBRATIONS.map(|(name, _)| name),
        })
        .to_string()
    }

    /// Keeps what callers ring with; `slot` 0 for either SIM. A SIM's own
    /// ringtone is with what else is kept of it.
    fn set_ring(self: Pin<&mut Self>, mut rule: ring_rules::Rule, slot: i32) {
        if slot != 0 {
            let line = self.lines.iter().find(|l| l.slot == slot);
            let Some(iccid) = line.map(|l| l.iccid.clone()).filter(|i| !i.is_empty()) else {
                return;
            };
            rule.sim = iccid;
        }
        let own = (rule.group == ring_rules::Group::All).then(|| std::mem::take(&mut rule.tone));
        if let Err(e) = ring_rules::keep(rule) {
            log::warn("modem", format_args!("what rings is not kept: {e}"));
        }
        if let (Some(tone), true) = (own, slot != 0) {
            self.set_sim_tone(slot, Tone::Ringtone, &tone);
        }
    }

    #[allow(clippy::unused_self, reason = "the QObject's method")]
    fn is_blocked_sender(&self, number: &QString) -> bool {
        call_rules::sender_blocked(&number.to_string())
    }

    fn simulate_incoming_call(self: Pin<&mut Self>, number: &QString) {
        let path = if self.call.is_some() {
            SIMULATED_WAITING
        } else {
            SIMULATED_CALL
        };
        self.call_added(path.to_owned(), true, &number.to_string(), 1);
    }

    fn simulate_call_state_change(self: Pin<&mut Self>, state: &QString) {
        self.set_call_state(&state.to_string());
    }

    fn set_speakerphone(mut self: Pin<&mut Self>, on: bool) {
        if self.speakerphone != on {
            self.as_mut().rust_mut().speakerphone = on;
            self.as_mut().call_audio_changed();
            route_audio("SetSpeakerphone", on);
        }
    }

    fn set_call_muted(mut self: Pin<&mut Self>, muted: bool) {
        if self.call_muted != muted {
            self.as_mut().rust_mut().call_muted = muted;
            self.as_mut().call_audio_changed();
            route_audio(
                "SetInputMuted",
                muted || crate::privacy::microphone_blocked(),
            );
        }
    }

    fn set_active_number(mut self: Pin<&mut Self>, number: &str) {
        if self.active_number.to_string() != number {
            let number = QString::from(number);
            self.as_mut().rust_mut().active_number = number.clone();
            self.as_mut().active_number_changed(&number);
            self.show_calls();
        }
    }

    /// A call's new state: logged for the history, held against suspend
    /// while it lasts, forgotten when it ends.
    fn set_call_state(mut self: Pin<&mut Self>, state: &str) {
        if self.call_state.to_string() == state {
            return;
        }
        if over(state) && self.other.is_some() {
            return self.front_over();
        }
        let qstate = QString::from(state);
        self.as_mut().rust_mut().call_state = qstate.clone();
        self.as_mut().call_state_changed(&qstate);
        let in_call = matches!(
            state,
            "active"
                | "ringing"
                | "incoming"
                | "dialing"
                | "outgoing"
                | "alerting"
                | "held"
                | "waiting"
        );
        crate::tasks::with(move |t| t.call_active(in_call));
        let ended = matches!(state, "idle" | "terminated");
        if matches!(state, "active" | "dialing" | "incoming") {
            self.command(Command::Inhibit(true));
        } else if ended {
            self.command(Command::Inhibit(false));
        }
        let number = self.active_number.to_string();
        LoggedCall::track(
            &mut self.as_mut().rust_mut().logged,
            state,
            &number,
            now_ms(),
        );
        self.as_mut().show_calls();
        if ended {
            // The next call starts on the earpiece with the microphone open.
            self.as_mut().set_speakerphone(false);
            self.as_mut().set_call_muted(false);
            self.as_mut().rust_mut().call = None;
            let sim = self.call_sim;
            self.as_mut().set_call_sim(0);
            self.as_mut().set_active_number("");
            if let Some(call) = self.as_mut().rust_mut().logged.take() {
                self.call_ended(
                    &QString::from(call.number.as_str()),
                    &QString::from(call.kind()),
                    call.started_ms,
                    call.duration(now_ms()),
                    sim,
                );
            }
        }
    }

    /// The call in front is over and there is another: that one comes to the
    /// front, and rings if nobody has answered it.
    fn front_over(mut self: Pin<&mut Self>) {
        let Some(mut next) = self.as_mut().rust_mut().other.take() else {
            return;
        };
        let ended = self.as_mut().take_front();
        let rings = next.state == "waiting";
        if rings {
            "incoming".clone_into(&mut next.state);
        }
        let number = QString::from(next.number.as_str());
        self.as_mut().put_front(next);
        if rings {
            self.as_mut().incoming_call(&number);
        }
        if let Some(call) = ended.logged {
            let sim = self.call_sim;
            self.call_ended(
                &QString::from(call.number.as_str()),
                &QString::from(call.kind()),
                call.started_ms,
                call.duration(now_ms()),
                sim,
            );
        }
    }

    /// A call on the other SIM while there is one: the network has turned the
    /// caller away already, so it is a missed call and nothing more.
    fn call_missed(mut self: Pin<&mut Self>, number: &str, sim: i32) {
        let kind = match call_rules::verdict(number, now_ms()) {
            Verdict::Block => "blocked",
            _ => "missed",
        };
        self.as_mut().call_ended(
            &QString::from(number),
            &QString::from(kind),
            now_ms(),
            0,
            sim,
        );
    }

    fn call_added(mut self: Pin<&mut Self>, path: String, incoming: bool, number: &str, slot: i32) {
        if incoming && call_rules::verdict(number, now_ms()) == Verdict::Block {
            // Any other call stays as it is.
            if path != SIMULATED_CALL {
                self.command(Command::Call(path, CallAction::Hangup));
            }
            self.call_ended(
                &QString::from(number),
                &QString::from("blocked"),
                now_ms(),
                0,
                slot,
            );
        } else if incoming && !over(&self.call_state.to_string()) {
            if self.call.as_deref() == Some(path.as_str())
                || self
                    .other
                    .as_ref()
                    .is_some_and(|o| o.path.as_deref() == Some(path.as_str()))
            {
                return;
            }
            let logged = LoggedCall::ringing(number);
            if self.other.is_some() {
                // A third call: there is no room for it.
                self.command(Command::Call(path, CallAction::Hangup));
                return self.call_ended(
                    &QString::from(number),
                    &QString::from(logged.kind()),
                    logged.started_ms,
                    0,
                    slot,
                );
            }
            self.as_mut().rust_mut().other = Some(OtherCall {
                path: Some(path),
                number: number.to_owned(),
                state: "waiting".to_owned(),
                logged: Some(logged),
            });
            self.as_mut().show_calls();
            self.waiting_call(&QString::from(number));
        } else if incoming {
            self.as_mut().rust_mut().call = Some(path);
            self.as_mut().rust_mut().logged = Some(LoggedCall::ringing(number));
            self.as_mut().set_active_number(number);
            self.as_mut().set_call_sim(slot);
            self.as_mut().incoming_call(&QString::from(number));
            self.set_call_state("incoming");
        } else if self.call.is_none() {
            // An outgoing call is adopted here whenever CreateCall's reply is late.
            self.as_mut().rust_mut().call = Some(path);
            self.as_mut().set_call_sim(slot);
            if self.active_number.is_empty() {
                self.as_mut().set_active_number(number);
            }
            self.command(Command::Inhibit(true));
        }
    }

    fn call_number(mut self: Pin<&mut Self>, path: &str, number: &str) {
        if self.is_other(path) {
            let blocked = call_rules::verdict(number, now_ms()) == Verdict::Block;
            let mut waits = false;
            if let Some(other) = self.as_mut().rust_mut().other.as_mut() {
                number.clone_into(&mut other.number);
                waits = other.state == "waiting";
                if let Some(logged) = &mut other.logged {
                    number.clone_into(&mut logged.number);
                    logged.blocked = waits && blocked;
                }
            }
            if waits && blocked {
                self.end_other();
            } else {
                self.show_calls();
            }
            return;
        }
        if self.call.as_deref() != Some(path) {
            return;
        }
        if let Some(logged) = self.as_mut().rust_mut().logged.as_mut() {
            number.clone_into(&mut logged.number);
            // The network named the caller late, and the owner blocked them.
            logged.blocked = logged.incoming
                && logged.answered_ms.is_none()
                && call_rules::verdict(number, now_ms()) == Verdict::Block;
        }
        self.as_mut().set_active_number(number);
        if self.logged.as_ref().is_some_and(|l| l.blocked) {
            self.hangup();
        }
    }

    fn is_other(&self, path: &str) -> bool {
        self.other
            .as_ref()
            .is_some_and(|o| o.path.as_deref() == Some(path))
    }

    fn call_changed(mut self: Pin<&mut Self>, path: &str, state: Option<u32>) {
        let state = state_name(state);
        if self.is_other(path) {
            return self.other_changed(state);
        }
        if self.call.as_deref() != Some(path) {
            return;
        }
        self.as_mut().set_call_state(state);
        // The other may have been taken up before this one's hold was heard of.
        if self
            .other
            .as_ref()
            .is_some_and(|o| changes_places(state, &o.state))
        {
            self.swap_places();
        }
    }

    fn enable(&self) {
        self.send(Command::Enable(true));
    }

    fn disable(&self) {
        self.send(Command::Enable(false));
    }

    // Optimistic: the tile answers at once, the modem's state confirms.
    fn enable_data(mut self: Pin<&mut Self>) {
        self.send(Command::Data(true, self.data_roaming_allowed));
        set!(self, data_enabled, data_enabled_changed, true);
    }

    fn disable_data(mut self: Pin<&mut Self>) {
        self.send(Command::Data(false, false));
        set!(self, data_enabled, data_enabled_changed, false);
    }

    fn set_allowed_modes(&self, allowed: u32) {
        self.send(Command::Modes(allowed, 0));
    }

    fn set_sim_modes(&self, slot: i32, allowed: u32) {
        self.send(Command::Modes(allowed, slot));
    }

    /// For the SIM that mobile data goes by.
    fn set_data_roaming_allowed(self: Pin<&mut Self>, allowed: bool) {
        match self.lines.iter().find(|l| l.iccid == self.data_iccid) {
            Some(line) => {
                let slot = line.slot;
                self.set_sim_roaming(slot, allowed);
            }
            None => self.roams(allowed),
        }
    }

    fn roams(mut self: Pin<&mut Self>, allowed: bool) {
        set!(
            self,
            data_roaming_allowed,
            data_roaming_allowed_changed,
            allowed
        );
        self.send(Command::Roaming(allowed));
        if !allowed && self.roaming && self.data_enabled {
            self.disable_data();
        }
    }

    fn acknowledge(mut self: Pin<&mut Self>, path: &QString) {
        let path = path.to_string();
        self.as_mut()
            .rust_mut()
            .broadcasts
            .retain(|b| b.path != path);
        self.publish_broadcasts();
    }

    fn apply(mut self: Pin<&mut Self>, view: &View) {
        set!(self, available, available_changed, view.daemon);
        set!(self, modem_available, modem_available_changed, view.modem);
        set!(self, modem_enabled, modem_enabled_changed, view.enabled);
        set!(self, data_enabled, data_enabled_changed, view.data);
        set!(
            self,
            data_connected,
            data_connected_changed,
            view.data_connected
        );
        set!(self, data_failed, data_failed_changed, view.data_failed);
        set!(
            self,
            signal_strength,
            signal_strength_changed,
            view.strength
        );
        set!(self, registered, registered_changed, view.registered);
        set!(self, roaming, roaming_changed, view.roaming);
        self.as_mut().rust_mut().data_iccid.clone_from(&view.iccid);
        if let Some(allowed) = crate::cards::may_roam(&view.iccid) {
            set!(
                self,
                data_roaming_allowed,
                data_roaming_allowed_changed,
                allowed
            );
        }
        // The profile's home-only is written only when data is switched on,
        // so data started at home would keep running once roaming.
        if self.roaming && self.data_enabled && !self.data_roaming_allowed {
            self.as_mut().disable_data();
        }
        set!(self, sim_present, sim_present_changed, view.sim);
        set!(
            self,
            emergency_only,
            emergency_only_changed,
            view.emergency_only
        );
        if self.has_modem != view.voice {
            self.as_mut().rust_mut().has_modem = view.voice;
            self.as_mut().modem_changed(view.voice);
        }
        if !view.operator.is_empty() {
            set!(
                self,
                operator_name,
                operator_name_changed,
                QString::from(view.operator.as_str())
            );
        }
        set!(
            self,
            network_type,
            network_type_changed,
            QString::from(view.network_type)
        );
        let numbers = QStringList::from(
            &view
                .emergency_numbers
                .iter()
                .map(|n| QString::from(n.as_str()))
                .collect::<QList<QString>>(),
        );
        set!(
            self,
            sim_emergency_numbers,
            sim_emergency_numbers_changed,
            numbers
        );
        let mut lines = view.lines.clone();
        // What a SIM is called is read only as the SIMs change.
        label(&mut lines);
        self.as_mut().show_lines(lines);
        let modes: QList<QVariant> = view.modes.iter().map(QVariant::from).collect();
        let allowed = view.allowed;
        if self.supported_modes != modes || self.current_modes != allowed {
            let mut rust = self.as_mut().rust_mut();
            rust.supported_modes = modes;
            rust.current_modes = allowed;
            self.as_mut().current_modes_changed();
            self.as_mut().modes_changed();
        }
    }

    fn broadcast(mut self: Pin<&mut Self>, broadcast: Broadcast) {
        self.as_mut().broadcast_received(&broadcast.to_map());
        self.as_mut().rust_mut().broadcasts.push(broadcast);
        self.publish_broadcasts();
    }

    fn broadcast_gone(mut self: Pin<&mut Self>, path: &str) {
        self.as_mut()
            .rust_mut()
            .broadcasts
            .retain(|b| b.path != path);
        self.publish_broadcasts();
    }

    fn publish_broadcasts(mut self: Pin<&mut Self>) {
        let list: QList<QVariant> = self
            .broadcasts
            .iter()
            .map(|b| QVariant::from(&b.to_map()))
            .collect();
        set!(self, active_broadcasts, active_broadcasts_changed, list);
    }
}

fn state(modem: &Modem) -> State {
    let supported = modem
        .supported_modes
        .iter()
        .filter_map(QVariant::value::<u32>)
        .map(OwnedValue::from);
    State::from([
        ("available".to_owned(), value(modem.modem_available)),
        ("enabled".to_owned(), value(modem.modem_enabled)),
        ("simPresent".to_owned(), value(modem.sim_present)),
        ("registered".to_owned(), value(modem.registered)),
        (
            "operatorName".to_owned(),
            value(modem.operator_name.to_string()),
        ),
        ("signalStrength".to_owned(), value(modem.signal_strength)),
        (
            "networkType".to_owned(),
            value(modem.network_type.to_string()),
        ),
        ("roaming".to_owned(), value(modem.roaming)),
        ("dataEnabled".to_owned(), value(modem.data_enabled)),
        ("dataConnected".to_owned(), value(modem.data_connected)),
        ("dataFailed".to_owned(), value(modem.data_failed)),
        (
            "dataRoamingAllowed".to_owned(),
            value(modem.data_roaming_allowed),
        ),
        (
            "supportedModes".to_owned(),
            value(supported.collect::<Vec<_>>()),
        ),
        ("allowedModes".to_owned(), value(modem.current_modes)),
        (
            "firmwareMissing".to_owned(),
            value(modem.firmware_missing.clone()),
        ),
        (
            "sims".to_owned(),
            value(modem.lines.iter().map(Line::state).collect::<Vec<_>>()),
        ),
        ("callsSim".to_owned(), value(modem.calls_sim)),
        ("textsSim".to_owned(), value(modem.texts_sim)),
        ("dataSim".to_owned(), value(modem.data_sim)),
    ])
}

/// The parts of the modem software the file at `path` names as missing.
fn firmware_missing(path: &str) -> Vec<String> {
    std::fs::read_to_string(path)
        .unwrap_or_default()
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .map(str::to_owned)
        .collect()
}

/// Gives each SIM the name and color kept for it.
fn label(lines: &mut [Line]) {
    if lines.is_empty() {
        return;
    }
    let labels = crate::cards::labels();
    let choice = Choice::load();
    let off = choice.off;
    let mut tones = crate::cards::tones(Tone::Ringtone);
    let mut text_tones = crate::cards::tones(Tone::Text);
    let homes = crate::cards::homes();
    let ways = crate::cards::ways();
    let roaming = crate::cards::roaming().unwrap_or_default();
    let hours = sim_hours::all();
    for line in lines {
        line.hours = hours.get(&line.iccid).copied().unwrap_or_default();
        line.ways = ways.get(&line.iccid).copied().unwrap_or_default();
        line.home_only = homes.contains_key(&line.iccid);
        line.data_roaming = roaming.get(&line.iccid) == Some(&true);
        line.text_tone = text_tones.remove(&line.iccid).unwrap_or_default();
        line.ringtone = tones.remove(&line.iccid).unwrap_or_default();
        line.off = line.slot == off;
        line.failover = choice.failover == 1;
        (line.color, line.name) = labels.get(&line.iccid).cloned().unwrap_or_default();
    }
}

/// For the Phone app: each SIM's slot and operator, the one calls go by and
/// the one of the call there is.
/// The SIMs for the apps: each one's slot, operator, name, color, what its
/// card is known as, its service and whether it is on a mobile network; the SIM for calls, texts and
/// data, and the one of the call there is.
type Sims = (
    Vec<(i32, String, String, i32, String, String, bool)>,
    i32,
    i32,
    i32,
    i32,
);

fn lines(modem: &Modem) -> Sims {
    let sims = modem.lines.iter().filter(|l| !l.off).map(|l| {
        let card = crate::cards::known_as(&l.iccid);
        (
            l.slot,
            l.operator.clone(),
            l.name.clone(),
            l.color,
            card,
            l.service().to_owned(),
            l.registered,
        )
    });
    (
        sims.collect(),
        modem.calls_sim,
        modem.texts_sim,
        modem.data_sim,
        modem.call_sim,
    )
}

#[derive(Clone)]
struct Modem1 {
    qt: cxx_qt::CxxQtThread<Modem>,
}

#[zbus::interface(name = "org.marathonos.Shell.Modem1")]
impl Modem1 {
    async fn get_state(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<State> {
        ipc::admit(&h, "Modem", &["network", "system"]).await?;
        ipc::on_gui(&self.qt, |obj| state(&obj)).await
    }

    async fn enable_data(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["network", "system"]).await?;
        ipc::on_gui(&self.qt, Modem::enable_data).await
    }

    async fn disable_data(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["network", "system"]).await?;
        ipc::on_gui(&self.qt, Modem::disable_data).await
    }

    async fn set_data_roaming_allowed(
        &self,
        allowed: bool,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["network", "system"]).await?;
        ipc::on_gui(&self.qt, move |obj| obj.set_data_roaming_allowed(allowed)).await
    }

    async fn set_allowed_modes(
        &self,
        allowed: u32,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["network", "system"]).await?;
        ipc::on_gui(&self.qt, move |obj| obj.set_allowed_modes(allowed)).await
    }

    /// `SetAllowedModes` for the SIM in `slot`.
    async fn set_sim_modes(
        &self,
        slot: i32,
        allowed: u32,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["system"]).await?;
        ipc::on_gui(&self.qt, move |obj| obj.set_sim_modes(slot, allowed)).await
    }

    /// Each slot's number, carrier, ICCID and IMEI, for Settings.
    async fn cards(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<Vec<State>> {
        ipc::admit(&h, "Modem", &["system"]).await?;
        cards().await
    }

    /// The number of the SIM in `slot` as the person gives it, "" for the
    /// SIM's own.
    async fn set_number(
        &self,
        slot: i32,
        number: String,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["system"]).await?;
        let bus = io::system_bus()
            .await
            .map_err(|e| fdo::Error::Failed(e.to_string()))?;
        crate::cards::give_number(&bus, slot, &number)
            .await
            .map_err(fdo::Error::Failed)
    }

    /// Switches the SIM in `slot` off or on.
    async fn set_sim_off(
        &self,
        slot: i32,
        off: bool,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["system"]).await?;
        ipc::on_gui(&self.qt, move |obj| obj.set_sim_off(slot, off)).await
    }

    /// Keeps the SIM in `slot` to its home network, or lets it roam.
    async fn set_sim_home(
        &self,
        slot: i32,
        home: bool,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["system"]).await?;
        ipc::on_gui(&self.qt, move |obj| obj.set_sim_home(slot, home)).await
    }

    /// Whether the SIM in `slot` may use mobile data while it roams.
    async fn set_sim_roaming(
        &self,
        slot: i32,
        allowed: bool,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["system"]).await?;
        ipc::on_gui(&self.qt, move |obj| obj.set_sim_roaming(slot, allowed)).await
    }

    /// The hours the SIM in `slot` is on: its days, a bit each from Sunday's
    /// 1, and minutes after midnight. No days: always.
    async fn set_sim_hours(
        &self,
        slot: i32,
        days: i32,
        from: i32,
        to: i32,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["system"]).await?;
        let hours = Hours { days, from, to };
        ipc::on_gui(&self.qt, move |obj| obj.set_sim_hours(slot, hours)).await
    }

    async fn set_sim_way(
        &self,
        slot: i32,
        way: String,
        on: bool,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["system"]).await?;
        ipc::on_gui(&self.qt, move |obj| {
            obj.set_sim_way(slot, &QString::from(way.as_str()), on);
        })
        .await
    }

    /// The ringtone of the SIM in `slot`, "" for the phone's.
    async fn set_sim_ringtone(
        &self,
        slot: i32,
        tone: String,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["system"]).await?;
        ipc::on_gui(&self.qt, move |obj| {
            obj.set_sim_tone(slot, Tone::Ringtone, &tone);
        })
        .await
    }

    /// The sound of a text to the SIM in `slot`, "" for the phone's.
    async fn set_sim_text_tone(
        &self,
        slot: i32,
        tone: String,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["system"]).await?;
        ipc::on_gui(&self.qt, move |obj| {
            obj.set_sim_tone(slot, Tone::Text, &tone);
        })
        .await
    }

    /// The name and color the person gives the SIM in `slot`, "" and 0 for
    /// none.
    async fn set_sim_label(
        &self,
        slot: i32,
        name: String,
        color: i32,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["system"]).await?;
        ipc::on_gui(&self.qt, move |obj| obj.set_sim_label(slot, &name, color)).await
    }

    async fn set_sim_for(
        &self,
        kind: String,
        slot: i32,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["network", "system"]).await?;
        ipc::on_gui(&self.qt, move |obj| {
            obj.set_sim_for(&QString::from(&kind), slot);
        })
        .await
    }

    /// The APN data uses now, the one set ("" for automatic), and the
    /// carrier's (name, apn, user, password) for the SIM.
    #[zbus(name = "GetApn")]
    async fn get_apn(
        &self,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<(String, String, Vec<crate::apn::Suggestion>)> {
        ipc::admit(&h, "Modem", &["network", "system"]).await?;
        let bus = io::system_bus()
            .await
            .map_err(|e| fdo::Error::Failed(e.to_string()))?;
        Ok(crate::apn::read(&bus).await)
    }

    /// "" for automatic: the carrier's attach APN. Mobile data, if on,
    /// comes up again on it as if switched on.
    #[zbus(name = "SetApn")]
    async fn set_apn(
        &self,
        apn: String,
        user: String,
        password: String,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        ipc::admit(&h, "Modem", &["system"]).await?;
        let bus = io::system_bus()
            .await
            .map_err(|e| fdo::Error::Failed(e.to_string()))?;
        let on = crate::apn::set(&bus, apn.trim(), &user, &password)
            .await
            .map_err(|e| fdo::Error::Failed(e.to_string()))?;
        if on {
            ipc::on_gui(&self.qt, Modem::enable_data).await?;
        }
        Ok(())
    }
}

async fn cards() -> fdo::Result<Vec<State>> {
    let bus = io::system_bus()
        .await
        .map_err(|e| fdo::Error::Failed(e.to_string()))?;
    crate::cards::read(&bus)
        .await
        .map_err(|e| fdo::Error::Failed(e.to_string()))
}

/// `WirePlumber`'s call routing follows marathon-audiod's speakerphone.
/// The input's mute once the privacy switch moved: muted while it cuts the
/// microphone, else as the call has it.
pub fn reroute_input() {
    let blocked = crate::privacy::microphone_blocked();
    match QT.get() {
        Some(qt) => {
            qt.queue(move |obj| route_audio("SetInputMuted", obj.call_muted || blocked))
                .ok();
        }
        None => route_audio("SetInputMuted", blocked),
    }
}

fn route_audio(method: &'static str, on: bool) {
    io::spawn(async move {
        let routed = async { crate::audio::call(&io::session_bus().await?, method, &(on,)).await };
        if let Err(e) = routed.await {
            log::warn("modem", format_args!("{method}: {e}"));
        }
    });
}

#[derive(Clone)]
struct Telephony1 {
    qt: cxx_qt::CxxQtThread<Modem>,
}

async fn phone(h: &Header<'_>) -> fdo::Result<()> {
    ipc::admit(h, "Telephony", &["telephony", "phone"])
        .await
        .map(drop)
}

/// Phone and Contacts, which say what a caller rings with.
async fn people(h: &Header<'_>) -> fdo::Result<()> {
    let app = ipc::admit(h, "Telephony", &["telephony", "phone", "contacts"]).await?;
    if matches!(app.as_str(), "phone" | "contacts" | "") {
        Ok(())
    } else {
        Err(fdo::Error::AccessDenied("Only Phone and Contacts".into()))
    }
}

/// The simulated calls: an app with only `telephony` could fake a caller.
async fn test_hook(h: &Header<'_>) -> fdo::Result<()> {
    ipc::admit(h, "Telephony", &["system"]).await.map(drop)
}

#[zbus::interface(name = "org.marathonos.Shell.Telephony1")]
impl Telephony1 {
    async fn call_state(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<String> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, |obj| obj.call_state.to_string()).await
    }

    async fn has_modem(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<bool> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, |obj| obj.has_modem).await
    }

    async fn active_number(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<String> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, |obj| obj.active_number.to_string()).await
    }

    async fn dial(&self, number: String, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, move |obj| obj.dial(&QString::from(&number))).await
    }

    async fn dial_from(
        &self,
        number: String,
        slot: i32,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, move |obj| {
            obj.dial_from(&QString::from(&number), slot);
        })
        .await
    }

    /// Each slot's number, carrier, ICCID and IMEI, which only the Phone app
    /// shows: another with `telephony` is not told who the phone is.
    async fn cards(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<Vec<State>> {
        let app = ipc::admit(&h, "Telephony", &["telephony", "phone"]).await?;
        if !matches!(app.as_str(), "phone" | "") {
            return Err(fdo::Error::AccessDenied("Only the Phone app".into()));
        }
        cards().await
    }

    /// What callers ring with, and what there is to choose, as JSON.
    async fn rings(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<String> {
        people(&h).await?;
        ipc::on_gui(&self.qt, |obj| obj.rings()).await
    }

    /// Keeps the ringtone and vibration, "" for neither, of a group of
    /// callers, or of the person with these numbers, for calls to the SIM in
    /// `slot`, 0 for either; answers as `Rings`.
    async fn set_ring(
        &self,
        group: String,
        numbers: Vec<String>,
        slot: i32,
        tone: String,
        vibration: String,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<String> {
        people(&h).await?;
        let group = ring_rules::Group::named(&group)
            .ok_or_else(|| fdo::Error::InvalidArgs("no such group".into()))?;
        let rule = ring_rules::Rule {
            group,
            numbers,
            sim: String::new(),
            tone,
            vibration,
        };
        ipc::on_gui(&self.qt, move |mut obj| {
            obj.as_mut().set_ring(rule, slot);
            obj.rings()
        })
        .await
    }

    /// Plays a ringtone, or a vibration once; "" and "" end it.
    async fn preview_ring(
        &self,
        tone: String,
        vibration: String,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        people(&h).await?;
        crate::audio::preview(&tone);
        crate::haptics::vibrate_ms(if vibration.is_empty() {
            &[]
        } else {
            ring_rules::vibration(&vibration)
        });
        Ok(())
    }

    async fn sims(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<Sims> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, |obj| lines(&obj)).await
    }

    /// The SIM calls go by, for Phone to set, or texts, for Messages; 0 to
    /// ask every time.
    async fn choose_sim(&self, slot: i32, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        let app = ipc::admit(&h, "Telephony", &["telephony", "phone"]).await?;
        let kind = match app.as_str() {
            "phone" => "calls",
            "messages" => "texts",
            _ => return Err(fdo::Error::AccessDenied("Only Phone and Messages".into())),
        };
        ipc::on_gui(&self.qt, move |obj| {
            obj.set_sim_for(&QString::from(kind), slot);
        })
        .await
    }

    async fn answer(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, Modem::answer).await
    }

    async fn hangup(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, Modem::hangup).await
    }

    /// Every call there is, the one in front first, as `calls` in QML.
    async fn calls(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<String> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, |obj| obj.calls.to_string()).await
    }

    async fn hold_call(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, |obj| obj.hold_call()).await
    }

    async fn answer_waiting(
        &self,
        end_current: bool,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, move |obj| obj.answer_waiting(end_current)).await
    }

    async fn decline_waiting(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, Modem::decline_waiting).await
    }

    async fn merge_calls(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, |obj| obj.merge_calls()).await
    }

    #[zbus(name = "SendDTMF")]
    async fn send_dtmf(&self, digit: String, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, move |obj| obj.send_dtmf(&QString::from(&digit))).await
    }

    async fn set_speakerphone(&self, on: bool, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, move |obj| obj.set_speakerphone(on)).await
    }

    async fn set_call_muted(&self, muted: bool, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, move |obj| obj.set_call_muted(muted)).await
    }

    async fn is_speakerphone_on(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<bool> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, |obj| obj.speakerphone).await
    }

    async fn is_call_muted(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<bool> {
        phone(&h).await?;
        ipc::on_gui(&self.qt, |obj| obj.call_muted).await
    }

    async fn simulate_incoming_call(
        &self,
        number: String,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        test_hook(&h).await?;
        ipc::on_gui(&self.qt, move |obj| {
            obj.simulate_incoming_call(&QString::from(&number));
        })
        .await
    }

    async fn simulate_call_state_change(
        &self,
        state: String,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        test_hook(&h).await?;
        ipc::on_gui(&self.qt, move |obj| {
            obj.simulate_call_state_change(&QString::from(&state));
        })
        .await
    }

    /// An emergency call's radio wake without the call, for testing on a phone.
    async fn simulate_emergency_wake(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        test_hook(&h).await?;
        ipc::on_gui(&self.qt, |obj| obj.command(Command::Wake(String::new()))).await
    }
}

/// The modem as the shell shows it.
#[derive(Default)]
#[allow(clippy::struct_excessive_bools, reason = "the QML properties it sets")]
struct View {
    daemon: bool,
    modem: bool,
    enabled: bool,
    data: bool,
    data_connected: bool,
    data_failed: bool,
    strength: i32,
    registered: bool,
    roaming: bool,
    sim: bool,
    voice: bool,
    emergency_only: bool,
    operator: String,
    network_type: &'static str,
    emergency_numbers: Vec<String>,
    modes: Vec<u32>,
    allowed: u32,
    lines: Vec<Line>,
    /// Of the SIM that mobile data goes by.
    iccid: String,
}

/// A SIM as Settings, the status bar and the Phone app show it.
#[derive(Clone, Debug, PartialEq, Eq)]
#[allow(clippy::struct_excessive_bools, reason = "each a fact of its own")]
struct Line {
    slot: i32,
    /// Of the SIM, by which its name and color are kept; not told.
    iccid: String,
    /// As the person calls it, "" for none, and its color, 0 for none.
    name: String,
    color: i32,
    /// Switched off by the person.
    off: bool,
    /// Whether data may move between the SIMs; of the phone, told with each.
    failover: bool,
    /// Kept to its home network by the person.
    home_only: bool,
    /// May use mobile data while it roams.
    data_roaming: bool,
    /// When it is on, if not always.
    hours: Hours,
    /// May take calls and texts over Wi-Fi, and over the other SIM's data.
    ways: crate::cards::Ways,
    /// Whether this phone has the service for that; of the phone, too.
    has_ways: bool,
    /// Which of them it uses now, "wifi", "sim" or "", and how that goes:
    /// "connecting", "on" or "failed".
    way: String,
    way_state: String,
    /// Its own ringtone, "" for the phone's.
    ringtone: String,
    /// The sound of a text to it, "" for the phone's.
    text_tone: String,
    operator: String,
    registered: bool,
    strength: i32,
    network_type: &'static str,
    roaming: bool,
    /// The modes it can be kept to, and the one it is.
    modes: Vec<u32>,
    allowed: u32,
}

impl Line {
    fn service(&self) -> &str {
        sims::service(self.off, self.registered, &self.way, &self.way_state)
    }

    fn map(&self) -> QMap<QMapPair_QString_QVariant> {
        let mut map = QMap::<QMapPair_QString_QVariant>::default();
        for (key, value) in [
            ("slot", QVariant::from(&self.slot)),
            (
                "operator",
                QVariant::from(&QString::from(self.operator.as_str())),
            ),
            ("registered", QVariant::from(&self.registered)),
            ("service", QVariant::from(&QString::from(self.service()))),
            ("strength", QVariant::from(&self.strength)),
            (
                "networkType",
                QVariant::from(&QString::from(self.network_type)),
            ),
            ("name", QVariant::from(&QString::from(self.name.as_str()))),
            ("color", QVariant::from(&self.color)),
            ("off", QVariant::from(&self.off)),
            ("failover", QVariant::from(&self.failover)),
            ("homeOnly", QVariant::from(&self.home_only)),
            ("dataRoaming", QVariant::from(&self.data_roaming)),
            ("days", QVariant::from(&self.hours.days)),
            ("from", QVariant::from(&self.hours.from)),
            ("to", QVariant::from(&self.hours.to)),
            ("hasWays", QVariant::from(&self.has_ways)),
            ("wifiCalling", QVariant::from(&self.ways.wifi)),
            ("otherCalling", QVariant::from(&self.ways.other)),
            ("way", QVariant::from(&QString::from(self.way.as_str()))),
            (
                "wayState",
                QVariant::from(&QString::from(self.way_state.as_str())),
            ),
            (
                "ringtone",
                QVariant::from(&QString::from(self.ringtone.as_str())),
            ),
            (
                "textTone",
                QVariant::from(&QString::from(self.text_tone.as_str())),
            ),
        ] {
            map.insert(QString::from(key), value);
        }
        map
    }

    fn state(&self) -> State {
        State::from([
            ("slot".to_owned(), value(self.slot)),
            ("operator".to_owned(), value(self.operator.clone())),
            ("registered".to_owned(), value(self.registered)),
            ("service".to_owned(), value(self.service().to_owned())),
            ("strength".to_owned(), value(self.strength)),
            ("networkType".to_owned(), value(self.network_type)),
            ("roaming".to_owned(), value(self.roaming)),
            ("modes".to_owned(), value(self.modes.clone())),
            ("allowed".to_owned(), value(self.allowed)),
            ("name".to_owned(), value(self.name.clone())),
            ("color".to_owned(), value(self.color)),
            ("off".to_owned(), value(self.off)),
            ("failover".to_owned(), value(self.failover)),
            ("homeOnly".to_owned(), value(self.home_only)),
            ("dataRoaming".to_owned(), value(self.data_roaming)),
            ("days".to_owned(), value(self.hours.days)),
            ("from".to_owned(), value(self.hours.from)),
            ("to".to_owned(), value(self.hours.to)),
            ("hasWays".to_owned(), value(self.has_ways)),
            ("wifiCalling".to_owned(), value(self.ways.wifi)),
            ("otherCalling".to_owned(), value(self.ways.other)),
            ("way".to_owned(), value(self.way.clone())),
            ("wayState".to_owned(), value(self.way_state.clone())),
            ("ringtone".to_owned(), value(self.ringtone.clone())),
            ("textTone".to_owned(), value(self.text_tone.clone())),
        ])
    }
}

/// The modem's properties across its interfaces, as `ModemManager` last said.
#[derive(Default)]
#[allow(clippy::struct_excessive_bools, reason = "each a fact of its own")]
struct Snapshot {
    path: Option<OwnedObjectPath>,
    slot: i32,
    /// This modem's signals, followed since it was found. The lock is for
    /// `Sync` alone: only `get_mut` reaches them.
    events: std::sync::Mutex<Option<stream::Boxed<Event>>>,
    voice: bool,
    sim: Option<OwnedObjectPath>,
    state: i32,
    quality: u32,
    rssi: f64,
    access: u32,
    /// When 5G went from beside LTE, for `NR_HOLD` after it.
    nr_lost: Option<Instant>,
    operator: String,
    registration: u32,
    emergency_only: bool,
    emergency_numbers: Vec<String>,
    /// Of the SIM in it, "" with none or one that doesn't say.
    iccid: String,
    /// The carrier's name on that SIM, likewise.
    sim_name: String,
    /// The numbers of its carrier's network and of the one it is in.
    sim_network: String,
    network: String,
    /// The home network it was last told to keep to, and when.
    home_asked: Option<(String, Instant)>,
    supported: Vec<(u32, u32)>,
    current: u32,
    nm_device: Option<OwnedObjectPath>,
    nm_state: u32,
    power: u32,
    failed_reason: u32,
    /// The power state last asked for this modem object.
    power_asked: Option<u32>,
    /// Low power was asked for this modem object.
    radio_off: bool,
    /// Its SIM is switched off, and whether it was asked to disable.
    off: bool,
    disable_asked: bool,
    data_retries: Backoff,
}

// ModemManager's MM_MODEM_MODE_CS: calls, not a choice of data mode.
const CIRCUIT_SWITCHED: u32 = 1;
// MM_MODEM_ACCESS_TECHNOLOGY_LTE and _5GNR
const LTE: u32 = 0x4000;
const NR: u32 = 0x8000;
/// How long the status bar still says 5G once it is LTE alone.
const NR_HOLD: Duration = Duration::from_secs(15);
/// How long before a SIM that roams is told again to keep to its network.
const HOME_AGAIN: Duration = Duration::from_secs(60);
const MODEM_FAILED: i32 = -1;
const MODEM_DISABLED: i32 = 3;
const MODEM_ENABLING: i32 = 5;
// MM_MODEM_STATE_FAILED_REASON_SIM_MISSING
const SIM_MISSING: u32 = 2;
const POWER_LOW: u32 = 2;
const POWER_ON: u32 = 3;
/// The numbers `ModemManager` lets a modem with no SIM call (3GPP TS 22.101).
const NO_SIM_EMERGENCY: [&str; 8] = ["112", "911", "000", "08", "110", "999", "118", "119"];

fn is_emergency(number: &str) -> bool {
    NO_SIM_EMERGENCY.contains(&number.trim())
}

impl Snapshot {
    fn set(&mut self, name: &str, value: &Value<'_>) {
        let owned = || value.try_to_owned().ok();
        match name {
            "State" => self.state = value.downcast_ref().unwrap_or(self.state),
            "PowerState" => self.power = value.downcast_ref().unwrap_or(self.power),
            "StateFailedReason" => {
                self.failed_reason = value.downcast_ref().unwrap_or(self.failed_reason);
            }
            "Sim" => {
                self.sim = owned()
                    .and_then(|v| OwnedObjectPath::try_from(v).ok())
                    .filter(|p| p.as_str() != "/");
            }
            "SignalQuality" => {
                self.quality = owned()
                    .and_then(|v| <(u32, bool)>::try_from(v).ok())
                    .map_or(self.quality, |q| q.0);
            }
            "Rssi" => self.rssi = value.downcast_ref().unwrap_or(self.rssi),
            "AccessTechnologies" => {
                let access = value.downcast_ref().unwrap_or(self.access);
                self.nr_lost = match (access & NR != 0, self.access & NR != 0) {
                    (true, _) => None,
                    (false, true) => Some(Instant::now()),
                    (false, false) => self.nr_lost,
                };
                self.access = access;
            }
            "OperatorName" => {
                self.operator = owned()
                    .and_then(|v| String::try_from(v).ok())
                    .unwrap_or_default();
            }
            "OperatorCode" => {
                self.network = owned()
                    .and_then(|v| String::try_from(v).ok())
                    .unwrap_or_default();
            }
            "RegistrationState" => {
                self.registration = value.downcast_ref().unwrap_or(self.registration);
            }
            "EmergencyOnly" => {
                self.emergency_only = value.downcast_ref().unwrap_or(self.emergency_only);
            }
            "SupportedModes" => {
                self.supported = owned()
                    .and_then(|v| Vec::try_from(v).ok())
                    .unwrap_or_default();
            }
            "CurrentModes" => {
                self.current = owned()
                    .and_then(|v| <(u32, u32)>::try_from(v).ok())
                    .map_or(self.current, |m| m.0 & !CIRCUIT_SWITCHED);
            }
            _ => {}
        }
    }

    fn sim_missing(&self) -> bool {
        self.state == MODEM_FAILED && self.failed_reason == SIM_MISSING
    }

    /// The power the shell gives the modem: low with no SIM to search a
    /// network for, on for an emergency call and once a SIM is back.
    /// Airplane mode is the user's, and a low power the shell didn't set stays.
    fn sim_power(&self, airplane: bool, emergency: bool, ours: bool) -> Option<u32> {
        if airplane {
            None
        } else if emergency {
            Some(POWER_ON)
        } else if self.sim_missing() {
            Some(POWER_LOW)
        } else {
            ours.then_some(POWER_ON)
        }
    }

    /// The network to keep it to: the one it has at home, else its SIM's.
    /// The two differ for a carrier with several numbers.
    fn home(&self) -> Option<&str> {
        let here = (self.registration == 1).then_some(self.network.as_str());
        here.into_iter()
            .chain([self.sim_network.as_str()])
            .find(|number| crate::cards::is_network(number))
    }

    /// The network to ask for so that the SIM keeps to `home`, "" for any;
    /// None with nothing to ask. Asked once each time the modem is enabled,
    /// and again if it roams all the same.
    fn home_wanted(&mut self, home: Option<&str>, now: Instant) -> Option<String> {
        // ModemManager's states: 6 enabled and up.
        if self.state < 6 {
            if home.is_some() {
                self.home_asked = None;
            }
            return None;
        }
        let Some(home) = home else {
            return self.home_asked.take().map(|_| String::new());
        };
        let asked = self.home_asked.as_ref().is_some_and(|(network, at)| {
            network == home && (self.registration != 5 || now.duration_since(*at) < HOME_AGAIN)
        });
        if asked {
            return None;
        }
        self.home_asked = Some((home.to_owned(), now));
        Some(home.to_owned())
    }

    fn nm_changed(&mut self, device: &OwnedObjectPath, state: u32) {
        if self.nm_device.as_ref() == Some(device) {
            self.nm_state = state;
        }
    }

    // Each allowed mask once, widest first.
    fn modes(&self) -> Vec<u32> {
        let mut modes: Vec<u32> = self
            .supported
            .iter()
            .map(|&(allowed, _)| allowed & !CIRCUIT_SWITCHED)
            .collect();
        modes.sort_unstable_by(|a, b| b.cmp(a));
        modes.dedup();
        modes
    }

    // The preferred mode for `allowed`: its fastest, if the modem offers it.
    fn preferred(&self, allowed: u32) -> Option<u32> {
        let choices: Vec<u32> = self
            .supported
            .iter()
            .filter(|(a, _)| a & !CIRCUIT_SWITCHED == allowed)
            .map(|&(_, p)| p)
            .collect();
        let fastest = if allowed == 0 {
            0
        } else {
            1 << allowed.ilog2()
        };
        choices
            .contains(&fastest)
            .then_some(fastest)
            .or_else(|| choices.first().copied())
    }

    fn view(&self, daemon: bool) -> View {
        // ModemManager's states: 6 enabled and up. Data is NetworkManager's
        // device state from prepare (40) to activated (100). 3GPP
        // registration: 1 home, 5 roaming. Signal.Rssi, when something set
        // it up, beats the coarser SignalQuality.
        let strength = if self.rssi == 0.0 {
            i32::try_from(self.quality.min(100)).unwrap_or(0)
        } else {
            #[allow(clippy::cast_possible_truncation, reason = "clamped to 0..=100")]
            let s = ((self.rssi + 100.0) * 2.0).clamp(0.0, 100.0) as i32;
            s
        };
        View {
            daemon,
            modem: self.path.is_some(),
            enabled: self.state >= 6,
            data: (40..=100).contains(&self.nm_state),
            data_connected: self.nm_state == 100,
            data_failed: self.data_retries.stopped(),
            strength,
            registered: matches!(self.registration, 1 | 5),
            roaming: self.registration == 5,
            sim: self.sim.is_some(),
            voice: self.voice,
            emergency_only: self.emergency_only,
            operator: operator_name(
                &self.operator,
                &self.sim_name,
                self.registration == 5,
                crate::apn::carrier_name,
            ),
            network_type: network_type(self.access_shown()),
            emergency_numbers: self.emergency_numbers.clone(),
            modes: self.modes(),
            allowed: self.current,
            lines: Vec::new(),
            iccid: self.iccid.clone(),
        }
    }

    /// As in airplane mode: a call would wait for nothing.
    fn radio_is_off(&self) -> bool {
        self.state < MODEM_ENABLING
    }

    fn registered(&self) -> bool {
        matches!(self.registration, 1 | 5)
    }

    /// The technologies to name: a network adds 5G to LTE and takes it away
    /// again several times a second, so it counts for a while after.
    fn access_shown(&self) -> u32 {
        let held = self.access & LTE != 0 && self.nr_lost.is_some_and(|at| at.elapsed() < NR_HOLD);
        self.access | if held { NR } else { 0 }
    }

    fn line(&self) -> Option<Line> {
        self.sim.as_ref()?;
        let view = self.view(true);
        Some(Line {
            slot: self.slot,
            iccid: self.iccid.clone(),
            name: String::new(),
            color: 0,
            off: false,
            ringtone: String::new(),
            text_tone: String::new(),
            failover: false,
            home_only: false,
            data_roaming: false,
            hours: Hours::default(),
            ways: crate::cards::Ways::default(),
            has_ways: false,
            way: String::new(),
            way_state: String::new(),
            operator: view.operator,
            registered: view.registered,
            strength: view.strength,
            network_type: view.network_type,
            roaming: view.roaming,
            modes: view.modes,
            allowed: view.allowed,
        })
    }
}

/// The phone's modems: one, or one for each SIM slot.
#[derive(Default)]
struct Modems {
    /// The one with the SIM for mobile data, which is the phone's one modem
    /// for all but calls, texts and signal.
    main: Snapshot,
    other: Snapshot,
    /// The calls there are by the modem, and the slot of each.
    calls: BTreeMap<String, i32>,
    internet: Internet,
}

/// What sable-wificalling carries.
#[derive(Default)]
struct Internet {
    service: Option<wifi_calling::WifiCallingProxy<'static>>,
    /// It runs.
    there: bool,
    lines: Vec<wifi_calling::Line>,
    calls: BTreeSet<String>,
}

impl Internet {
    /// Whether calls of the SIM in `slot` go by it.
    fn carries(&self, slot: i32) -> Option<&wifi_calling::WifiCallingProxy<'static>> {
        let service = self.service.as_ref()?;
        wifi_calling::carries(&self.lines, slot).then_some(service)
    }

    /// Whether the SIM in `slot` is to sign in, but has not.
    fn tries(&self, slot: i32) -> bool {
        self.there
            && self
                .lines
                .iter()
                .any(|(of, state, _)| *of == slot && state != "on")
    }

    /// The service while it has calls.
    fn busy(&self) -> Option<&wifi_calling::WifiCallingProxy<'static>> {
        self.service.as_ref().filter(|_| !self.calls.is_empty())
    }

    fn call_changed(&mut self, path: &str, state: Option<u32>) {
        if over(state_name(state)) {
            self.calls.remove(path);
        }
    }
}

impl Modems {
    fn at(&mut self, slot: i32) -> &mut Snapshot {
        if self.other.path.is_some() && self.other.slot == slot {
            &mut self.other
        } else {
            &mut self.main
        }
    }

    /// Makes the one with the SIM for data the main one; whether they changed
    /// places. With no SIM in it, the one that has a SIM.
    fn choose(&mut self, data: i32) -> bool {
        if self.other.path.is_none() {
            return false;
        }
        let rank = |m: &Snapshot| (m.sim.is_none(), m.slot != data, m.slot);
        let changes = rank(&self.other) < rank(&self.main);
        if changes {
            std::mem::swap(&mut self.main, &mut self.other);
        }
        changes
    }

    /// The modem to dial with: that of the SIM asked for, as `sims::settle` has
    /// it. An emergency call goes by one that has a network, whichever.
    fn dials(&self, slot: i32, emergency: bool) -> &Snapshot {
        if self.other.path.is_none() {
            return &self.main;
        }
        let both = [&self.main, &self.other];
        let usable = both.iter().filter(|m| m.sim.is_some() && !m.off);
        let usable: Vec<i32> = usable.map(|m| m.slot).collect();
        let slot = sims::settle(slot, &usable);
        let rank = |m: &Snapshot| (emergency && !m.registered(), m.slot != slot);
        if rank(&self.other) < rank(&self.main) {
            &self.other
        } else {
            &self.main
        }
    }

    /// Whether the SIM in `data` has service, and the slot of another that
    /// could carry it at home.
    fn service(&self, data: i32) -> (bool, Option<i32>) {
        let both = [&self.main, &self.other];
        let served = both.iter().any(|m| m.slot == data && m.registered());
        let spare = both
            .iter()
            .find(|m| m.slot != data && m.sim.is_some() && !m.off && m.registration == 1)
            .map(|m| m.slot);
        (served, spare)
    }

    /// The identifier of the SIM for mobile data, if there are two.
    async fn data_sim(&self, bus: &zbus::Connection) -> Option<String> {
        self.other.sim.as_ref()?;
        properties(bus, self.main.sim.as_ref()?, SIM)
            .await
            .get("SimIdentifier")
            .and_then(text)
            .filter(|id| !id.is_empty())
    }

    fn view(&self, daemon: bool) -> View {
        let mut view = self.main.view(daemon);
        view.voice |= self.other.voice;
        for number in &self.other.emergency_numbers {
            if !view.emergency_numbers.contains(number) {
                view.emergency_numbers.push(number.clone());
            }
        }
        view.lines = [&self.main, &self.other]
            .into_iter()
            .filter_map(Snapshot::line)
            .collect();
        view.lines.sort_by_key(|l| l.slot);
        for line in &mut view.lines {
            line.has_ways = self.internet.there;
        }
        for (slot, state, way) in &self.internet.lines {
            if let Some(line) = view.lines.iter_mut().find(|l| l.slot == *slot) {
                way.clone_into(&mut line.way);
                state.clone_into(&mut line.way_state);
            }
        }
        view
    }
}

/// How long a SIM is without service, or back, before data moves.
const FAILOVER_HOLD: Duration = Duration::from_secs(15);

/// Moves data to the `spare` SIM once the chosen one has had no service for
/// `FAILOVER_HOLD`, and back once it has had service as long; whether it
/// moved. `away` is where it is, `since` when the change began to be wanted.
fn failover(
    now: Instant,
    may: bool,
    served: bool,
    spare: Option<i32>,
    away: &mut Option<i32>,
    since: &mut Option<Instant>,
) -> bool {
    if !may {
        *since = None;
        return away.take().is_some();
    }
    let wanted = if away.is_some() {
        served
    } else {
        !served && spare.is_some()
    };
    if !wanted {
        *since = None;
        return false;
    }
    if now.duration_since(*since.get_or_insert(now)) < FAILOVER_HOLD {
        return false;
    }
    *since = None;
    *away = if away.is_some() { None } else { spare };
    true
}

fn network_type(access: u32) -> &'static str {
    [
        (NR, "5G"),
        (LTE, "LTE"),
        (0x0600, "HSPA+"),
        (0x0100, "HSPA"),
        (0x0020, "UMTS"),
        (0x0010, "EDGE"),
        (0x0002, "GPRS"),
        (0x0001, "GSM"),
    ]
    .iter()
    .find(|(bit, _)| access & bit != 0)
    .map_or("Unknown", |&(_, name)| name)
}

/// An emergency alert, as the overlay reads it.
struct Broadcast {
    path: String,
    text: String,
    channel: u32,
    fields: [(&'static str, u32); 4],
    received_ms: i64,
}

impl Broadcast {
    fn category(&self) -> &'static str {
        match self.channel {
            4370 => "presidential",
            4371..=4378 | 4380..=4395 => "imminent",
            4379 => "amber",
            4396 => "test",
            4352..=4356 => "ETWS",
            _ => "other",
        }
    }

    fn to_map(&self) -> QMap<QMapPair_QString_QVariant> {
        let mut map = QMap::<QMapPair_QString_QVariant>::default();
        let category = self.category();
        map.insert(
            QString::from("path"),
            QVariant::from(&QString::from(self.path.as_str())),
        );
        map.insert(
            QString::from("text"),
            QVariant::from(&QString::from(self.text.as_str())),
        );
        map.insert(QString::from("channelId"), QVariant::from(&self.channel));
        for (key, value) in self.fields {
            map.insert(QString::from(key), QVariant::from(&value));
        }
        map.insert(
            QString::from("category"),
            QVariant::from(&QString::from(category)),
        );
        map.insert(
            QString::from("nonDismissable"),
            QVariant::from(&matches!(category, "presidential" | "ETWS")),
        );
        map.insert(
            QString::from("receivedMsecsSinceEpoch"),
            QVariant::from(&self.received_ms),
        );
        map
    }
}

const MM: &str = "org.freedesktop.ModemManager1";
const MODEM: &str = "org.freedesktop.ModemManager1.Modem";
const CELL_BROADCAST: &str = "org.freedesktop.ModemManager1.Modem.CellBroadcast";
const SIM: &str = "org.freedesktop.ModemManager1.Sim";
const VOICE: &str = "org.freedesktop.ModemManager1.Modem.Voice";
const CALL: &str = "org.freedesktop.ModemManager1.Call";
const NM: &str = "org.freedesktop.NetworkManager";

#[zbus::proxy(
    interface = "org.freedesktop.ModemManager1.Modem",
    default_service = "org.freedesktop.ModemManager1"
)]
trait ManagedModem {
    fn enable(&self, enable: bool) -> zbus::Result<()>;
    fn set_current_modes(&self, modes: &(u32, u32)) -> zbus::Result<()>;
    fn set_power_state(&self, state: u32) -> zbus::Result<()>;
}

#[zbus::proxy(
    interface = "org.freedesktop.ModemManager1.Modem.Modem3gpp",
    default_service = "org.freedesktop.ModemManager1"
)]
trait Modem3gpp {
    fn register(&self, operator_id: &str) -> zbus::Result<()>;
}

type Qt = cxx_qt::CxxQtThread<Modem>;

enum Event {
    Command(Command),
    Closed,
    Objects,
    /// `ModemManager` started again: the same modem path, new signals to follow.
    Restarted,
    /// A modem's properties, by its slot.
    Changed(i32, HashMap<String, OwnedValue>),
    BroadcastAdded(OwnedObjectPath),
    BroadcastGone(OwnedObjectPath),
    /// On the SIM in a slot.
    CallAdded(OwnedObjectPath, i32),
    CallChanged(String, Option<u32>),
    /// The caller's number, which can come after the call does.
    CallNumber(String, String),
    /// sable-wificalling started or stopped.
    WifiThere(bool),
    /// What it has signed in.
    WifiLines(Vec<wifi_calling::Line>),
    /// A call of its: path, slot, whether it comes in, and the number.
    WifiCall(OwnedObjectPath, i32, bool, String),
    NmDevices,
    NmState(OwnedObjectPath, u32),
    /// `NetworkManager`'s WWAN switch, off in airplane mode.
    Wwan(bool),
    /// Time to look again at where data goes, or what the network is called.
    Tick,
}

#[allow(
    clippy::too_many_lines,
    reason = "the modem actor keeps its connection and event-loop state in one task"
)]
async fn run(qt: Qt, commands: Receiver<Command>) {
    let Ok(bus) = io::system_bus().await else {
        return;
    };
    let Ok(manager) = ObjectManagerProxy::builder(&bus)
        .destination(MM)
        .path("/org/freedesktop/ModemManager1")
        .build()
        .await
    else {
        return;
    };
    // The modem coming or going, or ModemManager starting: look again.
    let mut objects = stream::empty().boxed();
    if let (Ok(added), Ok(removed)) = (
        manager.receive_interfaces_added().await,
        manager.receive_interfaces_removed().await,
    ) {
        objects = added
            .map(|_| Event::Objects)
            .or(removed.map(|_| Event::Objects))
            .boxed();
    }
    if let Ok(dbus) = DBusProxy::new(&bus).await {
        if let Ok(owners) = dbus.receive_name_owner_changed_with_args(&[(0, MM)]).await {
            objects = objects.or(owners.map(|_| Event::Restarted)).boxed();
        }
    }
    let mut state = Modems::default();
    objects = objects
        .or(nm_events(&bus).await)
        .or(call_states(&bus).await)
        .or(wifi_events(&mut state.internet).await)
        .boxed();
    let shared = commands
        .map(Event::Command)
        .chain(stream::once(Event::Closed))
        .or(objects);
    let mut shared = std::pin::pin!(shared);
    let mut choice = Choice::load();
    let mut homes = crate::cards::homes();
    let mut call_inhibit: Option<zbus::OwnedFd> = None;
    let mut wwan = match NmProxy::new(&bus).await {
        Ok(nm) => nm.wwan_enabled().await.unwrap_or(true),
        Err(_) => true,
    };
    let mut daemon = discover(&bus, &manager, &qt, &mut state, choice.data).await;
    // The SIM data has moved to while the chosen one has no service, and
    // since when the two have wanted to change.
    let mut away: Option<i32> = None;
    let mut lost: Option<Instant> = None;
    // The UI hears the modem at most every VIEW_GAP: a modem in trouble
    // flips its registration many times a second, and each view re-renders
    // the status bar. A change held back goes out when the gap ends.
    let mut shown: Option<Instant> = None;
    let mut view_held = false;
    let mut was_registered = false;
    let mut data_tried: Option<Instant> = None;
    // The no-SIM low power is the shell's; it outlives the modem object,
    // which ModemManager makes again when a SIM comes.
    let mut sim_low = false;
    let mut sims = None;
    // The radio stays on through an emergency call and until this after it.
    let mut emergency: Option<Instant> = None;
    let mut in_call = false;
    loop {
        follow_off(&bus, &mut state.main, choice.off);
        follow_off(&bus, &mut state.other, choice.off);
        if wwan && !in_call && emergency.is_none() {
            for modem in [&mut state.main, &mut state.other] {
                let home = homes.get(&modem.iccid).map(String::as_str);
                if let Some(network) = modem.home_wanted(home, Instant::now()) {
                    register(&bus, modem.path.clone(), network);
                }
            }
        }
        let may = choice.failover == 1 && wwan && state.other.path.is_some();
        let (served, spare) = state.service(choice.data);
        let moved = failover(Instant::now(), may, served, spare, &mut away, &mut lost);
        if moved && state.choose(away.unwrap_or(choice.data)) {
            log::warn(
                "modem",
                format_args!("mobile data goes by SIM {}", state.main.slot),
            );
            leave_data(&bus, &state.other).await;
            was_registered = false;
            data_tried = None;
        }
        if !wwan {
            radio_off(&bus, &mut state.main);
            radio_off(&bus, &mut state.other);
        }
        for modem in [&mut state.main, &mut state.other] {
            modem.nr_lost.take_if(|at| at.elapsed() >= NR_HOLD);
        }
        if emergency.is_some_and(|until| !in_call && Instant::now() >= until) {
            emergency = None;
        }
        // The radio that the two SIMs share is the first one's to switch off:
        // an empty slot beside a SIM is no reason to.
        if state.other.path.is_none() || state.other.sim.is_none() {
            let main = &mut state.main;
            follow_sim(&bus, main, !wwan, emergency.is_some(), &mut sim_low);
        }
        if state.main.sim.is_some() {
            let home = homes.get(&state.main.iccid).cloned();
            let now = (state.main.sim.clone(), state.other.sim.clone(), home);
            if sims.as_ref() != Some(&now) {
                let sim = state.data_sim(&bus).await;
                let roams = roams(&bus, &qt, &state.main.iccid).await;
                if let Err(e) = data_sim(&bus, sim.as_deref(), now.2.as_deref(), roams).await {
                    log::warn("modem", format_args!("the SIM of mobile data: {e}"));
                }
                sims = Some(now);
            }
        }
        let waits = [
            lost.map(|at| FAILOVER_HOLD.saturating_sub(at.elapsed())),
            state
                .main
                .nr_lost
                .map(|at| NR_HOLD.saturating_sub(at.elapsed())),
            state
                .other
                .nr_lost
                .map(|at| NR_HOLD.saturating_sub(at.elapsed())),
        ];
        let next = async {
            let Modems { main, other, .. } = &mut state;
            let own = future::or(
                modem_event(main.events.get_mut()),
                modem_event(other.events.get_mut()),
            );
            let due = async {
                match waits.into_iter().flatten().min() {
                    Some(wait) => {
                        async_io::Timer::after(wait).await;
                        Some(Event::Tick)
                    }
                    None => future::pending().await,
                }
            };
            future::or(future::or(shared.next(), own), due).await
        };
        let since = |shown: Option<Instant>| shown.map_or(VIEW_GAP, |t| t.elapsed());
        let event = if view_held {
            let wait = VIEW_GAP.saturating_sub(since(shown));
            future::or(async { Some(next.await) }, async {
                async_io::Timer::after(wait).await;
                None
            })
            .await
        } else {
            Some(next.await)
        };
        let Some(event) = event else {
            let view = state.view(daemon);
            qt.queue(move |obj| obj.apply(&view)).ok();
            shown = Some(Instant::now());
            view_held = false;
            continue;
        };
        match event {
            None | Some(Event::Closed) => return,
            Some(Event::Command(Command::Inhibit(hold))) => {
                // A call blocks suspend while it lasts.
                if !hold {
                    call_inhibit = None;
                } else if call_inhibit.is_none() {
                    call_inhibit = inhibit_calls(&bus).await;
                }
                in_call = hold;
                if !hold && emergency.is_some() {
                    emergency = Some(Instant::now() + EMERGENCY_HOLD);
                    hold_over(&qt);
                }
            }
            Some(Event::Command(Command::Wake(number))) => {
                emergency = Some(Instant::now() + EMERGENCY_HOLD);
                hold_over(&qt);
                let dial = {
                    let qt = qt.clone();
                    move || {
                        qt.queue(move |obj| obj.dial_woken(&number)).ok();
                    }
                };
                // Airplane mode is the user's: the call goes as it is.
                let main = &mut state.main;
                let wake = wwan && main.power != POWER_ON;
                match main.path.clone().filter(|_| wake) {
                    Some(path) => {
                        main.power_asked = Some(POWER_ON);
                        set_power(&bus, path, POWER_ON, dial);
                    }
                    None => dial(),
                }
            }
            Some(Event::Command(Command::Data(on, roaming))) => {
                data_retries_reset(&bus, &mut state.main).await;
                // The shell may not know yet that data has moved to another SIM.
                let roaming = crate::cards::may_roam(&state.main.iccid).unwrap_or(roaming);
                // NetworkManager's device state confirms the toggle as it
                // changes; only a refusal resets it here.
                match mobile_data(&bus, &state.main, on, roaming).await {
                    Ok(()) => continue,
                    Err(e) => log::warn("modem", e),
                }
            }
            Some(Event::Command(Command::SimPower(slot, on))) => {
                choice = Choice::load();
                let modem = state.at(slot);
                if on && modem.slot == slot && modem.state == MODEM_DISABLED {
                    enable_modem(&bus, modem.path.clone(), true);
                }
            }
            Some(Event::Command(Command::Home(slot, keep))) => {
                let modem = state.at(slot);
                let home = if keep { modem.home() } else { Some("") };
                if modem.slot != slot || modem.iccid.is_empty() {
                    continue;
                }
                let Some(home) = home else {
                    log::warn("modem", format_args!("SIM {slot} names no home network"));
                    continue;
                };
                if let Err(e) = crate::cards::give_home(&modem.iccid, home) {
                    log::warn("modem", format_args!("the SIM's network is not kept: {e}"));
                }
                homes = crate::cards::homes();
                qt.queue(Modem::relabel).ok();
            }
            Some(Event::Command(Command::DataSim)) => {
                choice = Choice::load();
                (away, lost) = (None, None);
                if state.choose(away.unwrap_or(choice.data)) {
                    leave_data(&bus, &state.other).await;
                    was_registered = false;
                    data_tried = None;
                }
            }
            Some(Event::Tick) => {}
            Some(Event::Command(Command::DataRetry(generation))) => {
                if wwan && state.main.data_retries.due(generation) {
                    if crate::apn::fill_without_attach(&bus).await {
                        log::warn(
                            "modem",
                            "mobile data: no LTE attach PDN, using the carrier's APN",
                        );
                    }
                    if let Err(e) = data_on_register(&bus, &state.main).await {
                        log::warn("modem", format_args!("mobile data retry: {e}"));
                    }
                }
            }
            Some(Event::Command(command)) => {
                if let Err(e) = act(&bus, &state, command, &qt).await {
                    log::warn("modem", e);
                }
            }
            Some(Event::Objects) => {
                daemon =
                    discover(&bus, &manager, &qt, &mut state, away.unwrap_or(choice.data)).await;
            }
            Some(Event::Restarted) => {
                state.main.path = None;
                state.other.path = None;
                daemon =
                    discover(&bus, &manager, &qt, &mut state, away.unwrap_or(choice.data)).await;
            }
            Some(Event::NmDevices) => {
                follow_nm(&bus, &mut state.main).await;
                follow_nm(&bus, &mut state.other).await;
            }
            Some(Event::NmState(path, nm_state)) => {
                let was = state.main.nm_state;
                state.main.nm_changed(&path, nm_state);
                state.other.nm_changed(&path, nm_state);
                if wwan && state.main.nm_device.as_ref() == Some(&path) {
                    data_attempt(&bus, &qt, &mut state.main, was, nm_state).await;
                }
            }
            Some(Event::Wwan(on)) => {
                wwan = on;
                if on {
                    state.main.radio_off = false;
                    state.other.radio_off = false;
                    data_retries_reset(&bus, &mut state.main).await;
                }
            }
            Some(Event::Changed(slot, changed)) => {
                let modem = state.at(slot);
                let sim = modem.sim.clone();
                for (name, value) in &changed {
                    modem.set(name, value);
                }
                if modem.sim != sim {
                    modem.emergency_numbers = emergency_numbers(&bus, modem.sim.as_ref()).await;
                    (modem.iccid, modem.sim_name, modem.sim_network) =
                        card(&bus, modem.sim.as_ref()).await;
                    modem.home_asked = None;
                    if state.choose(away.unwrap_or(choice.data)) {
                        leave_data(&bus, &state.other).await;
                        was_registered = false;
                        data_tried = None;
                    }
                }
            }
            Some(Event::BroadcastAdded(path)) => load_broadcast(&bus, &qt, path).await,
            Some(Event::BroadcastGone(path)) => {
                qt.queue(move |obj| obj.broadcast_gone(path.as_str())).ok();
            }
            Some(Event::CallAdded(path, slot)) => {
                // A call object just exported may not answer yet: ask again
                // before taking a ringing call for one of ours.
                let mut props = properties(&bus, &path, CALL).await;
                for _ in 0..5 {
                    if props.contains_key("Direction") {
                        break;
                    }
                    async_io::Timer::after(Duration::from_millis(100)).await;
                    props = properties(&bus, &path, CALL).await;
                }
                let get = |key: &str| props.get(key).and_then(mm_enum);
                // MMCallState: 0 unknown, 3 ringing in, 6 waiting. An incoming
                // call already answered (one ModemManager adopted) doesn't ring.
                let call_state = get("State");
                let incoming = matches!(call_state, Some(3 | 6))
                    || (get("Direction") == Some(1) && matches!(call_state, None | Some(0)));
                log::warn(
                    "modem",
                    format_args!(
                        "call {path} added, incoming {incoming}, {} properties",
                        props.len()
                    ),
                );
                let mut number = props.get("Number").and_then(text).unwrap_or_default();
                // A rule for hidden callers is not for one the network names
                // a moment after the call.
                let mut waits = if incoming && call_rules::hidden_matters() {
                    10
                } else {
                    0
                };
                while number.is_empty() && waits > 0 {
                    waits -= 1;
                    async_io::Timer::after(Duration::from_millis(100)).await;
                    let named = properties(&bus, &path, CALL).await;
                    number = named.get("Number").and_then(text).unwrap_or_default();
                }
                // Turned away by the network, as the other SIM was in a call.
                if get("Direction") == Some(1) && call_state == Some(7) {
                    qt.queue(move |obj| obj.call_missed(&number, slot)).ok();
                    continue;
                }
                // The state it had before this saw it: a change may have come first.
                let followed = path.to_string();
                state.calls.insert(followed.clone(), slot);
                qt.queue(move |obj| obj.call_added(path.to_string(), incoming, &number, slot))
                    .ok();
                if let Some(state) = call_state.filter(|s| !matches!(s, 0 | 3 | 6)) {
                    qt.queue(move |obj| obj.call_changed(&followed, Some(state)))
                        .ok();
                }
            }
            Some(Event::CallChanged(path, now)) => {
                state.internet.call_changed(&path, now);
                if over(state_name(now)) {
                    state.calls.remove(&path);
                }
                qt.queue(move |obj| obj.call_changed(&path, now)).ok();
            }
            Some(Event::WifiLines(lines)) => state.internet.lines = lines,
            Some(Event::WifiThere(true)) => state.internet.there = true,
            Some(Event::WifiThere(false)) => {
                state.internet.there = false;
                state.internet.lines.clear();
                for path in std::mem::take(&mut state.internet.calls) {
                    qt.queue(move |obj| obj.call_changed(&path, None)).ok();
                }
            }
            Some(Event::WifiCall(path, slot, incoming, number)) => {
                let path = path.to_string();
                state.internet.calls.insert(path.clone());
                // One of ours is told of once the service took it.
                if incoming {
                    qt.queue(move |obj| obj.call_added(path, true, &number, slot))
                        .ok();
                }
            }
            Some(Event::CallNumber(path, number)) => {
                qt.queue(move |obj| obj.call_number(&path, &number)).ok();
            }
        }
        let registered = state.main.registered();
        if registered && !was_registered && wwan && !state.main.data_retries.waiting() {
            // NetworkManager and the shell give up after a few tries; a new
            // registration is a new chance. At most once a minute, for a
            // modem that flaps.
            if data_tried.is_none_or(|t| t.elapsed() >= DATA_RETRY_GAP) {
                data_tried = Some(Instant::now());
                data_retries_reset(&bus, &mut state.main).await;
                if let Err(e) = data_on_register(&bus, &state.main).await {
                    log::warn("modem", format_args!("mobile data on registration: {e}"));
                }
            }
        }
        was_registered = registered;
        if since(shown) < VIEW_GAP {
            view_held = true;
            continue;
        }
        let view = state.view(daemon);
        qt.queue(move |obj| obj.apply(&view)).ok();
        shown = Some(Instant::now());
        view_held = false;
    }
}

/// Finds the modems in `ModemManager`'s objects, taking every interface's
/// properties from the same reply; whether `ModemManager` answered.
async fn discover(
    bus: &zbus::Connection,
    manager: &ObjectManagerProxy<'_>,
    qt: &Qt,
    state: &mut Modems,
    data: i32,
) -> bool {
    let Ok(objects) = manager.get_managed_objects().await else {
        *state = Modems::default();
        return false;
    };
    let mut found: Vec<_> = objects
        .into_iter()
        .filter_map(|(path, interfaces)| {
            let device = interfaces
                .iter()
                .find(|(i, _)| i.as_str() == MODEM)
                .map(|(_, properties)| properties.get("Device").and_then(text))?;
            Some((sims::slot(&device.unwrap_or_default()), path, interfaces))
        })
        .collect();
    found.sort_by(|a, b| (a.0, a.1.as_str()).cmp(&(b.0, b.1.as_str())));
    found.dedup_by_key(|modem| modem.0);
    let mut known = [
        std::mem::take(&mut state.main),
        std::mem::take(&mut state.other),
    ];
    let mut modems = Vec::new();
    for (slot, path, interfaces) in found {
        if let Some(same) = known.iter_mut().find(|m| m.path.as_ref() == Some(&path)) {
            modems.push(std::mem::take(same));
            continue;
        }
        let mut modem = Snapshot {
            path: Some(path.clone()),
            slot,
            voice: interfaces.keys().any(|i| i.as_str() == VOICE),
            ..Snapshot::default()
        };
        for properties in interfaces.values() {
            for (name, value) in properties {
                modem.set(name, value);
            }
        }
        modem.emergency_numbers = emergency_numbers(bus, modem.sim.as_ref()).await;
        (modem.iccid, modem.sim_name, modem.sim_network) = card(bus, modem.sim.as_ref()).await;
        follow_nm(bus, &mut modem).await;
        if modems.is_empty() {
            saved_data(bus, qt).await;
        }
        let broadcasts = interfaces
            .iter()
            .find(|(i, _)| i.as_str() == CELL_BROADCAST)
            .and_then(|(_, p)| p.get("CellBroadcasts"))
            .and_then(|v| Vec::<OwnedObjectPath>::try_from(v.try_clone().ok()?).ok())
            .unwrap_or_default();
        for broadcast in broadcasts {
            load_broadcast(bus, qt, broadcast).await;
        }
        modem.events = Some(modem_events(bus, path, slot).await).into();
        modems.push(modem);
    }
    let mut modems = modems.into_iter();
    state.main = modems.next().unwrap_or_default();
    state.other = modems.next().unwrap_or_default();
    state.choose(data);
    true
}

/// The profile of mobile data: there from the first modem on, its roaming the
/// switch's.
async fn saved_data(bus: &zbus::Connection, qt: &Qt) {
    if let Err(e) = default_data_on(bus).await {
        log::warn("modem", e);
    }
    if let Some((_, settings)) = gsm_profile(bus).await {
        let allowed = roaming_allowed(&settings);
        qt.queue(move |mut obj| {
            set!(
                obj,
                data_roaming_allowed,
                data_roaming_allowed_changed,
                allowed
            );
        })
        .ok();
    }
}

/// The next of a modem's signals; never, without one.
async fn modem_event(
    events: std::sync::LockResult<&mut Option<stream::Boxed<Event>>>,
) -> Option<Event> {
    match events {
        Ok(Some(events)) => events.next().await,
        _ => future::pending().await,
    }
}

/// Mobile data goes to the other SIM: this one's connection ends.
async fn leave_data(bus: &zbus::Connection, modem: &Snapshot) {
    let Some(device) = modem.nm_device.clone() else {
        return;
    };
    if let Err(e) = disconnect(bus, device).await {
        log::warn(
            "modem",
            format_args!("mobile data of SIM {}: {e}", modem.slot),
        );
    }
}

/// Whether the SIM may use mobile data while it roams. What the profile of
/// mobile data said before each SIM had its own is the first one's.
async fn roams(bus: &zbus::Connection, qt: &Qt, iccid: &str) -> Option<bool> {
    if iccid.is_empty() || crate::cards::roaming().is_some() {
        return crate::cards::may_roam(iccid);
    }
    let (_, settings) = gsm_profile(bus).await?;
    let allowed = roaming_allowed(&settings);
    if let Err(e) = crate::cards::give_roaming(iccid, allowed) {
        log::warn("modem", format_args!("data roaming is not kept: {e}"));
    }
    qt.queue(Modem::relabel).ok();
    Some(allowed)
}

/// With two SIMs `NetworkManager` may bring mobile data up on either: the
/// profile is for the one with this identifier, or for any. It names the
/// `home` network too, or `ModemManager` would let the modem choose again, and
/// whether that SIM `roams` with it.
async fn data_sim(
    bus: &zbus::Connection,
    sim: Option<&str>,
    home: Option<&str>,
    roams: Option<bool>,
) -> zbus::Result<()> {
    let Some((path, mut settings)) = gsm_profile(bus).await else {
        return Ok(());
    };
    let mut changed = set_gsm(&mut settings, "sim-id", sim);
    changed |= set_gsm(&mut settings, "network-id", home);
    if let Some(roams) = roams.filter(|to| *to != roaming_allowed(&settings)) {
        set_roaming(&mut settings, roams);
        changed = true;
    }
    if !changed {
        return Ok(());
    }
    save_profile(bus, &path, &settings).await
}

/// Whether that changed the profile.
fn set_gsm(settings: &mut SavedSettings, key: &str, to: Option<&str>) -> bool {
    let gsm = settings.entry("gsm".to_owned()).or_default();
    if gsm.get(key).and_then(text).as_deref() == to {
        return false;
    }
    match to {
        Some(to) => gsm.insert(
            key.to_owned(),
            OwnedValue::from(zbus::Str::from(to.to_owned())),
        ),
        None => gsm.remove(key),
    };
    true
}

// NetworkManager's devices coming and going, each one's state, and its
// WWAN switch.
async fn nm_events(bus: &zbus::Connection) -> stream::Boxed<Event> {
    let mut events = stream::empty().boxed();
    if let Ok(nm) = NmProxy::new(bus).await {
        let wwan = nm
            .receive_wwan_enabled_changed()
            .await
            .then(|change| async move { change.get().await.ok().map(Event::Wwan) })
            .filter_map(|event| event);
        events = nm
            .receive_devices_changed()
            .await
            .map(|_| Event::NmDevices)
            .or(wwan)
            .boxed();
    }
    let states = MatchRule::builder()
        .msg_type(MessageType::Signal)
        .sender(NM)
        .interface("org.freedesktop.NetworkManager.Device")
        .member("StateChanged")
        .path_namespace("/org/freedesktop/NetworkManager/Devices");
    if let Some(states) = signals(bus, states).await {
        let states = states.filter_map(|m| {
            let m = m.ok()?;
            let path = OwnedObjectPath::from(m.header().path()?.clone());
            let (state, _, _): (u32, u32, u32) = m.body().deserialize().ok()?;
            Some(Event::NmState(path, state))
        });
        events = events.or(states).boxed();
    }
    events
}

/// Keeps the modem of a switched-off SIM disabled, asking once each time it
/// comes up.
fn follow_off(bus: &zbus::Connection, state: &mut Snapshot, off: i32) {
    state.off = state.path.is_some() && state.slot == off;
    // ModemManager's states: 3 disabled, 6 enabled and up.
    if !state.off || state.state <= MODEM_DISABLED {
        state.disable_asked = false;
    } else if state.state >= 6 && !state.disable_asked {
        state.disable_asked = true;
        enable_modem(bus, state.path.clone(), false);
    }
}

/// Has a modem register in this network alone, or in any with "".
fn register(bus: &zbus::Connection, path: Option<OwnedObjectPath>, network: String) {
    let Some(path) = path else {
        return;
    };
    let bus = bus.clone();
    io::spawn(async move {
        let set = async {
            Modem3gppProxy::builder(&bus)
                .path(path)
                .build()
                .await?
                .register(&network)
                .await
        };
        if let Err(e) = set.await {
            let to = if network.is_empty() { "any" } else { "home" };
            log::warn("modem", format_args!("registration, {to} network: {e}"));
        }
    });
}

/// Enables or disables a modem off the actor, as it takes seconds to answer.
fn enable_modem(bus: &zbus::Connection, path: Option<OwnedObjectPath>, on: bool) {
    let Some(path) = path else {
        return;
    };
    let bus = bus.clone();
    io::spawn(async move {
        let set = async {
            ManagedModemProxy::builder(&bus)
                .path(path)
                .build()
                .await?
                .enable(on)
                .await
        };
        if let Err(e) = set.await {
            log::warn("modem", format_args!("modem enabled {on}: {e}"));
        }
    });
}

// With WWAN switched off (airplane mode) NetworkManager only disables the
// modem, and ModemManager leaves a disabled modem's radio on. Its enable
// when WWAN is back powers the radio up again.
fn radio_off(bus: &zbus::Connection, state: &mut Snapshot) {
    if state.radio_off || state.state != MODEM_DISABLED || state.power == POWER_LOW {
        return;
    }
    let Some(path) = state.path.clone() else {
        return;
    };
    state.radio_off = true;
    let bus = bus.clone();
    // Off the actor: the modem takes seconds to answer.
    io::spawn(async move {
        let low = async {
            ManagedModemProxy::builder(&bus)
                .path(path)
                .build()
                .await?
                .set_power_state(POWER_LOW)
                .await
        };
        match low.await {
            Ok(()) => log::warn("modem", "radio off: WWAN is switched off"),
            Err(e) => log::warn("modem", format_args!("radio off: {e}")),
        }
    });
}

/// Holds the modem's power where `Snapshot::sim_power` puts it, asking once for each
/// change. `ModemManager` powers a modem on only while disabled or failed.
fn follow_sim(
    bus: &zbus::Connection,
    state: &mut Snapshot,
    airplane: bool,
    emergency: bool,
    sim_low: &mut bool,
) {
    let Some(power) = state.sim_power(airplane, emergency, *sim_low) else {
        return;
    };
    if state.power != power && state.power_asked != Some(power) {
        let Some(path) = state.path.clone() else {
            return;
        };
        if !matches!(state.state, MODEM_FAILED | MODEM_DISABLED) {
            return;
        }
        state.power_asked = Some(power);
        set_power(bus, path, power, || {});
    }
    *sim_low = power == POWER_LOW;
}

/// Asks for a power state off the actor, as the modem takes seconds to
/// answer; `then` runs once it has, or after `WAKE_TIMEOUT`.
fn set_power(
    bus: &zbus::Connection,
    path: OwnedObjectPath,
    power: u32,
    then: impl FnOnce() + Send + 'static,
) {
    let bus = bus.clone();
    io::spawn(async move {
        let set = async {
            ManagedModemProxy::builder(&bus)
                .path(path)
                .build()
                .await?
                .set_power_state(power)
                .await
        };
        let timeout = async {
            async_io::Timer::after(WAKE_TIMEOUT).await;
            None
        };
        match future::or(async { Some(set.await) }, timeout).await {
            Some(Ok(())) => log::warn("modem", format_args!("power state {power}")),
            Some(Err(e)) => log::warn("modem", format_args!("power state {power}: {e}")),
            None => log::warn("modem", format_args!("power state {power}: no answer yet")),
        }
        then();
    });
}

/// Looks again once an emergency hold may have run out.
fn hold_over(qt: &Qt) {
    let qt = qt.clone();
    io::spawn(async move {
        async_io::Timer::after(EMERGENCY_HOLD).await;
        qt.queue(|obj| obj.command(Command::HoldOver)).ok();
    });
}

// NetworkManager's device for the modem, whose udi is the modem's path.
async fn follow_nm(bus: &zbus::Connection, state: &mut Snapshot) {
    state.nm_device = None;
    state.nm_state = 0;
    let (Some(modem), Ok(nm)) = (&state.path, NmProxy::new(bus).await) else {
        return;
    };
    for path in nm.get_devices().await.unwrap_or_default() {
        let Ok(device) = DeviceProxy::builder(bus)
            .path(path.clone())
            .cache_properties(zbus::proxy::CacheProperties::No)
            .build()
            .await
        else {
            continue;
        };
        if device.udi().await.is_ok_and(|udi| udi == modem.as_str()) {
            state.nm_state = device.state().await.unwrap_or(0);
            state.nm_device = Some(path);
            return;
        }
    }
}

// The modem's property changes and its cell broadcasts arriving and going.
async fn modem_events(
    bus: &zbus::Connection,
    path: OwnedObjectPath,
    slot: i32,
) -> stream::Boxed<Event> {
    let mut events = stream::empty().boxed();
    if let Ok(props) = PropertiesProxy::builder(bus)
        .destination(MM)
        .path(path.clone())
        .cache_properties(zbus::proxy::CacheProperties::No)
        .build()
        .await
    {
        if let Ok(changes) = props.receive_properties_changed().await {
            events = changes
                .filter_map(move |signal| {
                    let args = signal.args().ok()?;
                    let changed = args
                        .changed_properties()
                        .iter()
                        .filter_map(|(k, v)| Some(((*k).to_owned(), v.try_to_owned().ok()?)))
                        .collect();
                    Some(Event::Changed(slot, changed))
                })
                .boxed();
        }
    }
    let rule = MatchRule::builder()
        .msg_type(MessageType::Signal)
        .sender(MM)
        .interface(CELL_BROADCAST)
        .path(path.clone());
    if let Some(signals) = signals(bus, rule).await {
        let broadcasts = signals.filter_map(|m| {
            let m = m.ok()?;
            match m.header().member()?.as_str() {
                "Added" => {
                    let (path, received): (OwnedObjectPath, bool) = m.body().deserialize().ok()?;
                    received.then_some(Event::BroadcastAdded(path))
                }
                "Deleted" => Some(Event::BroadcastGone(m.body().deserialize().ok()?)),
                _ => None,
            }
        });
        events = events.or(broadcasts).boxed();
    }
    events.or(call_events(bus, path, slot).await).boxed()
}

// Calls arriving on the modem.
async fn call_events(
    bus: &zbus::Connection,
    modem: OwnedObjectPath,
    slot: i32,
) -> stream::Boxed<Event> {
    let voice = MatchRule::builder()
        .msg_type(MessageType::Signal)
        .sender(MM)
        .interface(VOICE)
        .path(modem);
    let Some(voice) = signals(bus, voice).await else {
        return stream::empty().boxed();
    };
    voice
        .filter_map(move |m| {
            let m = m.ok()?;
            let path: OwnedObjectPath = m.body().deserialize().ok()?;
            match m.header().member()?.as_str() {
                "CallAdded" => Some(Event::CallAdded(path, slot)),
                "CallDeleted" => Some(Event::CallChanged(path.to_string(), None)),
                _ => None,
            }
        })
        .boxed()
}

// Every call's state as it changes, on any modem.
async fn call_states(bus: &zbus::Connection) -> stream::Boxed<Event> {
    let states = MatchRule::builder()
        .msg_type(MessageType::Signal)
        .sender(MM)
        .interface("org.freedesktop.DBus.Properties")
        .path_namespace("/org/freedesktop/ModemManager1/Call");
    let Some(states) = signals(bus, states).await else {
        return stream::empty().boxed();
    };
    states
        .flat_map(|m| {
            let changes = m.ok().and_then(|m| {
                let path = m.header().path()?.to_string();
                let (interface, changed, _): (String, HashMap<String, OwnedValue>, Vec<String>) =
                    m.body().deserialize().ok()?;
                (interface == CALL).then(|| call_change(&path, &changed))
            });
            stream::iter(changes.unwrap_or_default())
        })
        .boxed()
}

/// Ends a call that never got to a network, and says why.
fn not_dialed(qt: &Qt, reason: String) {
    qt.queue(move |mut obj| {
        // A call on hold for this one comes back to the front.
        if obj.call.is_none() && obj.call_state.to_string() == "dialing" {
            obj.as_mut().set_call_state("idle");
        }
        obj.call_failed(&QString::from(reason.as_str()));
    })
    .ok();
}

/// Follows sable-wificalling, where there is one, now and later.
async fn wifi_events(internet: &mut Internet) -> stream::Boxed<Event> {
    let events = async {
        let bus = io::session_bus().await?;
        let service = wifi_calling::WifiCallingProxy::new(&bus).await?;
        let owners = service.inner().receive_owner_changed().await?;
        let lines = service.receive_lines_changed().await?;
        let added = service.receive_call_added().await?;
        let changed = service.receive_call_changed().await?;
        let signed_in = service.lines().await;
        internet.there = signed_in.is_ok();
        internet.lines = signed_in.unwrap_or_default();
        internet.service = Some(service);
        let owners = owners.map(|owner| Event::WifiThere(owner.is_some()));
        let lines = lines.filter_map(|m| Some(Event::WifiLines(m.args().ok()?.lines)));
        let added = added.filter_map(|m| {
            let call = m.args().ok()?;
            let number = call.number.to_owned();
            Some(Event::WifiCall(call.call, call.slot, call.incoming, number))
        });
        let changed = changed.filter_map(|m| {
            let call = m.args().ok()?;
            Some(Event::CallChanged(call.call.to_string(), Some(call.state)))
        });
        zbus::Result::Ok(lines.or(added.or(changed)).or(owners).boxed())
    };
    match events.await {
        Ok(events) => events,
        Err(e) => {
            log::warn("modem", format_args!("Wi-Fi calling is not followed: {e}"));
            stream::empty().boxed()
        }
    }
}

async fn signals(
    bus: &zbus::Connection,
    rule: zbus::match_rule::Builder<'static>,
) -> Option<MessageStream> {
    MessageStream::for_match_rule(rule.build().ok()?, bus, std::num::NonZeroUsize::new(16))
        .await
        .ok()
}

/// A `ModemManager` enum: int32 on the bus for calls (`MMCallState`,
/// `MMCallDirection`), uint32 elsewhere.
fn text(value: &OwnedValue) -> Option<String> {
    String::try_from(value.try_clone().ok()?).ok()
}

/// A call's changed properties as events: its state, and its number once
/// the network has given it (caller ID can follow the call).
fn call_change(path: &str, changed: &HashMap<String, OwnedValue>) -> Vec<Event> {
    let mut events = Vec::new();
    if let Some(number) = changed
        .get("Number")
        .and_then(text)
        .filter(|n| !n.is_empty())
    {
        events.push(Event::CallNumber(path.to_owned(), number));
    }
    if let Some(state) = changed.get("State").and_then(mm_enum) {
        events.push(Event::CallChanged(path.to_owned(), Some(state)));
    }
    events
}

fn mm_enum(value: &OwnedValue) -> Option<u32> {
    u32::try_from(value).ok().or_else(|| {
        i32::try_from(value)
            .ok()
            .and_then(|v| u32::try_from(v).ok())
    })
}

async fn properties(
    bus: &zbus::Connection,
    path: &OwnedObjectPath,
    interface: &'static str,
) -> HashMap<String, OwnedValue> {
    let props = async {
        let props = PropertiesProxy::builder(bus)
            .destination(MM)
            .path(path.clone());
        let props = props
            .cache_properties(zbus::proxy::CacheProperties::No)
            .build()
            .await
            .ok()?;
        props
            .get_all(zbus::names::InterfaceName::try_from(interface).ok()?)
            .await
            .ok()
    };
    props.await.unwrap_or_default()
}

/// A SIM's own number, its carrier's name and the number of its network.
async fn card(bus: &zbus::Connection, sim: Option<&OwnedObjectPath>) -> (String, String, String) {
    let Some(sim) = sim else {
        return Default::default();
    };
    let properties = properties(bus, sim, SIM).await;
    let of = |name: &str| properties.get(name).and_then(text).unwrap_or_default();
    (
        of("SimIdentifier"),
        of("OperatorName"),
        of("OperatorIdentifier"),
    )
}

/// The network's name to show. Some networks tell the modem only their number,
/// such as 310260: then the SIM's name for its own, or the database's.
fn operator_name(
    told: &str,
    sim: &str,
    roaming: bool,
    lookup: impl Fn(&str) -> Option<String>,
) -> String {
    let number = |s: &str| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit());
    if !number(told) {
        return told.to_owned();
    }
    let sim = sim.trim();
    if !roaming && !sim.is_empty() && !number(sim) {
        return sim.to_owned();
    }
    lookup(told).unwrap_or_else(|| told.to_owned())
}

// The SIM's EF_ECC list: readable while it is PIN-locked.
async fn emergency_numbers(bus: &zbus::Connection, sim: Option<&OwnedObjectPath>) -> Vec<String> {
    let Some(sim) = sim else { return Vec::new() };
    properties(bus, sim, SIM)
        .await
        .remove("EmergencyNumbers")
        .and_then(|v| Vec::try_from(v).ok())
        .unwrap_or_default()
}

async fn load_broadcast(bus: &zbus::Connection, qt: &Qt, path: OwnedObjectPath) {
    let props = properties(bus, &path, "org.freedesktop.ModemManager1.CellBroadcast").await;
    let number = |k: &str| {
        props
            .get(k)
            .and_then(|v| u32::try_from(v).ok())
            .unwrap_or(0)
    };
    let broadcast = Broadcast {
        text: props
            .get("Text")
            .and_then(|v| String::try_from(v.try_clone().ok()?).ok())
            .unwrap_or_default(),
        channel: number("ChannelId"),
        fields: [
            ("messageCode", number("MessageCode")),
            ("updateNumber", number("UpdateNumber")),
            ("serial", number("Serial")),
            ("state", number("State")),
        ],
        received_ms: SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_or(0, |d| i64::try_from(d.as_millis()).unwrap_or(0)),
        path: path.to_string(),
    };
    qt.queue(move |obj| obj.broadcast(broadcast)).ok();
}

#[allow(clippy::too_many_lines, reason = "one arm for each command")]
async fn act(
    bus: &zbus::Connection,
    modems: &Modems,
    command: Command,
    qt: &Qt,
) -> zbus::Result<()> {
    let state = &modems.main;
    let Some(path) = state.path.clone() else {
        return Ok(());
    };
    match command {
        Command::Enable(on) => {
            ManagedModemProxy::builder(bus)
                .path(path)
                .build()
                .await?
                .enable(on)
                .await
        }
        Command::Modes(allowed, slot) => {
            let other = &modems.other;
            let modem = if other.path.is_some() && other.slot == slot {
                other
            } else {
                state
            };
            let (Some(path), Some(preferred)) = (&modem.path, modem.preferred(allowed)) else {
                return Ok(());
            };
            ManagedModemProxy::builder(bus)
                .path(path)
                .build()
                .await?
                .set_current_modes(&(allowed, preferred))
                .await
        }
        Command::Dial(number, slot) => {
            let slot = if slot == 0 {
                Choice::load().calls
            } else {
                slot
            };
            let emergency = is_emergency(&number);
            let line = modems.dials(slot, emergency);
            let slot = line.slot;
            let path = line.path.clone().unwrap_or(path);
            // Any network carries an emergency call, and knows where it is.
            let service = modems.internet.carries(slot).filter(|_| !emergency);
            if service.is_none() && !emergency && line.radio_is_off() {
                let reason = if modems.internet.tries(slot) {
                    // Asked for now, the sign-in does not wait for its time.
                    if let Some(service) = &modems.internet.service {
                        service.look().await.ok();
                    }
                    fl!("modem-wifi-not-yet")
                } else {
                    fl!("modem-no-service")
                };
                not_dialed(qt, reason);
                return Ok(());
            }
            let created = match service {
                Some(service) => service.dial(slot, &number).await,
                None => {
                    VoiceProxy::builder(bus)
                        .path(path)
                        .build()
                        .await?
                        .create_call(HashMap::from([("number", Value::from(number.as_str()))]))
                        .await
                }
            };
            let call = match created {
                Ok(call) => call,
                Err(e) => {
                    not_dialed(qt, format!("CreateCall: {e}"));
                    return Err(e);
                }
            };
            let added = call.to_string();
            qt.queue(move |obj| obj.call_added(added, false, &number, slot))
                .ok();
            if service.is_some() {
                return Ok(());
            }
            CallProxy::builder(bus)
                .path(call)
                .build()
                .await?
                .start()
                .await
        }
        Command::Call(call, action) if call.starts_with(wifi_calling::CALLS) => {
            let Some(service) = &modems.internet.service else {
                return Ok(());
            };
            let call = OwnedObjectPath::try_from(call)?;
            match action {
                CallAction::Accept => refused(qt, service.accept(&call).await),
                CallAction::Hangup => service.hangup(&call).await,
                CallAction::Dtmf(digit) => service.send_tone(&call, &digit).await,
                // The carriers' conferences are the modem's alone.
                CallAction::Join => {
                    qt.queue(Modem::call_action_failed).ok();
                    Ok(())
                }
            }
        }
        Command::Call(call, action) => {
            let call = CallProxy::builder(bus).path(call).build().await?;
            match action {
                CallAction::Accept => call.accept().await,
                // A call ModemManager already ended may still be up at the modem.
                CallAction::Hangup => match call.hangup().await {
                    Ok(()) => Ok(()),
                    Err(e) => {
                        log::warn("modem", format_args!("hangup: {e}; ending every call"));
                        hangup_every(bus, modems).await
                    }
                },
                CallAction::Dtmf(digit) => call.send_dtmf(&digit).await,
                CallAction::Join => refused(qt, call.join_multiparty().await),
            }
        }
        Command::HangupAll => {
            if let Some(service) = modems.internet.busy() {
                service.hangup_all().await?;
                if modems.calls.is_empty() {
                    return Ok(());
                }
            }
            hangup_every(bus, modems).await
        }
        Command::Next(end_current) => {
            if let Some(service) = modems.internet.busy() {
                refused(qt, service.next(end_current).await)?;
                if modems.calls.is_empty() {
                    return Ok(());
                }
            }
            // The modem of the SIM that has the calls.
            let slot = modems.calls.values().next();
            let other = modems.other.path.clone();
            let path = other
                .filter(|_| slot == Some(&modems.other.slot))
                .unwrap_or(path);
            let voice = VoiceProxy::builder(bus).path(path).build().await?;
            let taken = if end_current {
                voice.hangup_and_accept().await
            } else {
                voice.hold_and_accept().await
            };
            refused(qt, taken)
        }
        Command::Ways => match &modems.internet.service {
            Some(service) => service.look().await,
            None => Ok(()),
        },
        Command::Roaming(allowed) => data_roaming(bus, allowed).await,
        Command::Data(..)
        | Command::DataSim
        | Command::SimPower(..)
        | Command::Home(..)
        | Command::DataRetry(_)
        | Command::Inhibit(_)
        | Command::Wake(_)
        | Command::HoldOver => Ok(()),
    }
}

/// Tells the person when the modem or the network said no.
fn refused(qt: &Qt, answer: zbus::Result<()>) -> zbus::Result<()> {
    if answer.is_err() {
        qt.queue(Modem::call_action_failed).ok();
    }
    answer
}

async fn hangup_every(bus: &zbus::Connection, modems: &Modems) -> zbus::Result<()> {
    if let Some(other) = modems.other.path.clone() {
        if let Err(e) = hangup_all(bus, other).await {
            log::warn(
                "modem",
                format_args!("hangup on SIM {}: {e}", modems.other.slot),
            );
        }
    }
    match modems.main.path.clone() {
        Some(main) => hangup_all(bus, main).await,
        None => Ok(()),
    }
}

async fn hangup_all(bus: &zbus::Connection, modem: OwnedObjectPath) -> zbus::Result<()> {
    VoiceProxy::builder(bus)
        .path(modem)
        .build()
        .await?
        .hangup_all()
        .await
}

// NetworkManager brings the bearer up through ModemManager and puts its
// addresses and DNS on the ccmni interface. The profile's autoconnect is the
// toggle, so it holds across reboots and modem resets.
async fn mobile_data(
    bus: &zbus::Connection,
    state: &Snapshot,
    on: bool,
    roaming: bool,
) -> zbus::Result<()> {
    let Some(device) = state.nm_device.clone() else {
        return Err(zbus::Error::Failure(
            "NetworkManager has no device for the modem".to_owned(),
        ));
    };
    let nm = NmProxy::new(bus).await?;
    let none = zbus::ObjectPath::from_static_str_unchecked("/");
    if let Some((path, mut settings)) = gsm_profile(bus).await {
        set_data(&mut settings, on, roaming);
        save_profile(bus, &path, &settings).await?;
        if on {
            return nm
                .activate_connection(&path, &device, &none)
                .await
                .map(drop);
        }
    } else if on {
        let uuid = new_uuid();
        return nm
            .add_and_activate_connection(gsm_settings(&uuid, roaming), &device, &none)
            .await
            .map(drop);
    }
    disconnect(bus, device).await
}

async fn disconnect(bus: &zbus::Connection, device: OwnedObjectPath) -> zbus::Result<()> {
    let active = DeviceProxy::builder(bus)
        .path(device)
        .cache_properties(zbus::proxy::CacheProperties::No)
        .build()
        .await?
        .active_connection()
        .await?;
    if active.as_str() == "/" {
        return Ok(());
    }
    NmProxy::new(bus)
        .await?
        .deactivate_connection(&active)
        .await
}

/// Counts a failed activation of mobile data and blocks `NetworkManager`
/// from dialling again on its own (see `data_backoff`); the shell then dials
/// after a growing wait, until it stops. A success unblocks it.
async fn data_attempt(bus: &zbus::Connection, qt: &Qt, state: &mut Snapshot, was: u32, now: u32) {
    let Some(device) = state.nm_device.clone() else {
        return;
    };
    if now == 100 {
        data_retries_reset(bus, state).await;
        return;
    }
    if !activation_failed(was, now) {
        return;
    }
    if let Err(e) = data_backoff::set_autoconnect(bus, device, false).await {
        log::warn("modem", format_args!("mobile data autoconnect: {e}"));
    }
    let Some((wait, generation)) = state.data_retries.failed() else {
        log::warn("modem", "mobile data failed again: stopped trying");
        return;
    };
    log::warn(
        "modem",
        format_args!("mobile data failed: trying again in {}s", wait.as_secs()),
    );
    let qt = qt.clone();
    io::spawn(async move {
        async_io::Timer::after(wait).await;
        qt.queue(move |obj| obj.send(Command::DataRetry(generation)))
            .ok();
    });
}

/// Forgets failed activations and lets `NetworkManager` dial again.
async fn data_retries_reset(bus: &zbus::Connection, state: &mut Snapshot) {
    if !state.data_retries.reset() {
        return;
    }
    if let Some(device) = state.nm_device.clone() {
        if let Err(e) = data_backoff::set_autoconnect(bus, device, true).await {
            log::warn("modem", format_args!("mobile data autoconnect: {e}"));
        }
    }
}

/// Brings mobile data up on the modem that just registered, unless it is up
/// already or was switched off.
async fn data_on_register(bus: &zbus::Connection, state: &Snapshot) -> zbus::Result<()> {
    let Some(device) = state.nm_device.clone() else {
        return Ok(());
    };
    let another = crate::apn::choose(bus).await.unwrap_or_else(|e| {
        log::warn("modem", format_args!("the carrier's APN: {e}"));
        false
    });
    if (40..=100).contains(&state.nm_state) && !another {
        return Ok(());
    }
    let Some((path, settings)) = gsm_profile(bus).await else {
        return Ok(());
    };
    let wanted = settings
        .get("connection")
        .and_then(|c| c.get("autoconnect"))
        .and_then(|v| bool::try_from(v).ok())
        .unwrap_or(true);
    if !wanted {
        return Ok(());
    }
    let none = zbus::ObjectPath::from_static_str_unchecked("/");
    NmProxy::new(bus)
        .await?
        .activate_connection(&path, &device, &none)
        .await
        .map(drop)
}

pub(crate) type SavedSettings = HashMap<String, HashMap<String, OwnedValue>>;

pub(crate) async fn save_profile(
    bus: &zbus::Connection,
    path: &OwnedObjectPath,
    settings: &SavedSettings,
) -> zbus::Result<()> {
    let settings: Settings<'_> = settings
        .iter()
        .map(|(group, props)| {
            let props = props
                .iter()
                .filter_map(|(k, v)| Some((k.as_str(), Value::try_from(v).ok()?)))
                .collect();
            (group.as_str(), props)
        })
        .collect();
    SavedConnectionProxy::builder(bus)
        .path(path.clone())
        .build()
        .await?
        .update(settings)
        .await
}

/// The profile's `home-only` is the data roaming switch, kept where
/// `NetworkManager` reads it, so it holds across restarts and needs no
/// switching data off and on.
async fn data_roaming(bus: &zbus::Connection, allowed: bool) -> zbus::Result<()> {
    let Some((path, mut settings)) = gsm_profile(bus).await else {
        return Ok(());
    };
    set_roaming(&mut settings, allowed);
    save_profile(bus, &path, &settings).await
}

fn set_roaming(settings: &mut SavedSettings, allowed: bool) {
    settings
        .entry("gsm".to_owned())
        .or_default()
        .insert("home-only".to_owned(), OwnedValue::from(!allowed));
}

/// `home-only` defaults to false, and `NetworkManager` leaves defaults out.
fn roaming_allowed(settings: &SavedSettings) -> bool {
    settings
        .get("gsm")
        .and_then(|g| g.get("home-only"))
        .and_then(|v| bool::try_from(v).ok())
        != Some(true)
}

// The first saved gsm profile: Marathon's, or one the person made.
pub(crate) async fn gsm_profile(
    bus: &zbus::Connection,
) -> Option<(OwnedObjectPath, SavedSettings)> {
    let paths = NmSettingsProxy::new(bus)
        .await
        .ok()?
        .list_connections()
        .await
        .ok()?;
    for path in paths {
        let Ok(connection) = SavedConnectionProxy::builder(bus)
            .path(path.clone())
            .build()
            .await
        else {
            continue;
        };
        let Ok(mut settings) = connection.get_settings().await else {
            continue;
        };
        let kind = settings
            .get("connection")
            .and_then(|c| c.get("type"))
            .and_then(|t| String::try_from(t.try_clone().ok()?).ok());
        if kind.as_deref() == Some("gsm") {
            // Update replaces the whole profile, secrets too.
            for (group, secrets) in connection.get_secrets("gsm").await.unwrap_or_default() {
                settings.entry(group).or_default().extend(secrets);
            }
            return Some((path, settings));
        }
    }
    None
}

// Mobile data starts on, as on Android: with no gsm profile yet, save one
// for NetworkManager to bring up once the modem registers.
async fn default_data_on(bus: &zbus::Connection) -> zbus::Result<()> {
    if let Some((path, mut settings)) = gsm_profile(bus).await {
        let connection = settings.entry("connection".to_owned()).or_default();
        let retries = connection.remove("autoconnect-retries").is_some();
        if add_check_route(&mut settings) || retries {
            save_profile(bus, &path, &settings).await?;
        }
        return Ok(());
    }
    let uuid = new_uuid();
    NmSettingsProxy::new(bus)
        .await?
        .add_connection(gsm_settings(&uuid, false))
        .await
        .map(drop)
}

// No APN: ModemManager's mtk-ccci plugin then reuses the LTE attach PDN. An
// APN set on the profile later takes its place.
fn gsm_settings(uuid: &str, roaming: bool) -> Settings<'_> {
    HashMap::from([
        (
            "connection",
            HashMap::from([
                ("type", Value::from("gsm")),
                ("uuid", Value::from(uuid)),
                ("id", Value::from("Mobile data")),
                ("autoconnect", Value::from(true)),
            ]),
        ),
        ("gsm", HashMap::from([("home-only", Value::from(!roaming))])),
        (
            "ipv4",
            HashMap::from([
                ("method", Value::from("auto")),
                ("route-data", Value::from(vec![check_route()])),
            ]),
        ),
        ("ipv6", HashMap::from([("method", Value::from("auto"))])),
    ])
}

// NetworkManager before 1.60 checks connectivity only on a device with a
// global-scope route. A modem without a gateway (MediaTek's ccmni) has only
// a link-scope default, so mobile data stayed LIMITED, 20000 behind even a
// dead Wi-Fi. A global default that is never chosen lets the check run.
fn check_route() -> HashMap<String, OwnedValue> {
    HashMap::from([
        (
            "dest".to_owned(),
            OwnedValue::from(zbus::Str::from("0.0.0.0")),
        ),
        ("prefix".to_owned(), OwnedValue::from(0u32)),
        ("metric".to_owned(), OwnedValue::from(u32::MAX)),
        ("scope".to_owned(), OwnedValue::from(0u8)),
    ])
}

fn is_check_route(route: &HashMap<String, OwnedValue>) -> bool {
    let u32_of = |key: &str| route.get(key).and_then(|v| u32::try_from(v).ok());
    u32_of("prefix") == Some(0) && u32_of("metric") == Some(u32::MAX)
}

// A profile saved before the route gets it; whether it changed.
fn add_check_route(settings: &mut SavedSettings) -> bool {
    let ipv4 = settings.entry("ipv4".to_owned()).or_default();
    let mut routes: Vec<HashMap<String, OwnedValue>> = ipv4
        .get("route-data")
        .and_then(|v| v.try_clone().ok())
        .and_then(|v| v.try_into().ok())
        .unwrap_or_default();
    if routes.iter().any(is_check_route) {
        return false;
    }
    routes.push(check_route());
    let Ok(data) = OwnedValue::try_from(Value::from(routes)) else {
        return false;
    };
    // route-data replaces the legacy "routes" array.
    ipv4.remove("routes");
    ipv4.insert("route-data".to_owned(), data);
    true
}

fn set_data(settings: &mut SavedSettings, on: bool, roaming: bool) {
    let connection = settings.entry("connection".to_owned()).or_default();
    connection.insert("autoconnect".to_owned(), OwnedValue::from(on));
    // Endless retries dial a modem that fails at once many times a second.
    connection.remove("autoconnect-retries");
    if on {
        set_roaming(settings, roaming);
    }
}

async fn inhibit_calls(bus: &zbus::Connection) -> Option<zbus::OwnedFd> {
    let logind = crate::power::LogindProxy::new(bus).await.ok()?;
    match logind
        .inhibit(
            "sleep",
            "marathon-shell",
            "Active call inhibits system suspend",
            "block",
        )
        .await
    {
        Ok(fd) => Some(fd),
        Err(e) => {
            log::warn("modem", format_args!("no call inhibitor: {e}"));
            None
        }
    }
}

#[zbus::proxy(
    interface = "org.freedesktop.ModemManager1.Modem.Voice",
    default_service = "org.freedesktop.ModemManager1"
)]
trait Voice {
    fn create_call(&self, properties: HashMap<&str, Value<'_>>) -> zbus::Result<OwnedObjectPath>;
    fn hangup_all(&self) -> zbus::Result<()>;
    fn hold_and_accept(&self) -> zbus::Result<()>;
    fn hangup_and_accept(&self) -> zbus::Result<()>;
}

#[zbus::proxy(
    interface = "org.freedesktop.ModemManager1.Call",
    default_service = "org.freedesktop.ModemManager1"
)]
trait Call {
    fn start(&self) -> zbus::Result<()>;
    fn accept(&self) -> zbus::Result<()>;
    fn hangup(&self) -> zbus::Result<()>;
    fn send_dtmf(&self, dtmf: &str) -> zbus::Result<()>;
    fn join_multiparty(&self) -> zbus::Result<()>;
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::{
        add_check_route, call_change, call_json, changes_places, firmware_missing, gsm_settings,
        is_check_route, is_emergency, mm_enum, network_type, set_data, set_gsm, state_name, Event,
        LoggedCall, Modems, SavedSettings, Snapshot, POWER_LOW, POWER_ON,
    };

    // A modem in a slot, with a SIM or not, registered or not.
    fn slot(slot: i32, sim: bool, registered: bool) -> Snapshot {
        let path = |p: String| zbus::OwnedObjectPath::try_from(p).ok();
        Snapshot {
            path: path(format!("/modem/{slot}")),
            slot,
            sim: path(format!("/sim/{slot}")).filter(|_| sim),
            registration: u32::from(registered),
            operator: format!("operator {slot}"),
            ..Snapshot::default()
        }
    }

    fn two(first: Snapshot, second: Snapshot) -> Modems {
        Modems {
            main: first,
            other: second,
            ..Modems::default()
        }
    }

    #[test]
    fn a_sims_calls_go_by_the_internet_once_it_is_signed_in() {
        let mut modems = two(slot(1, true, true), slot(2, true, false));
        modems.internet.there = true;
        modems.internet.lines = vec![(2, "connecting".into(), "sim".into())];
        assert!(modems.internet.carries(2).is_none());
        let lines = modems.view(true).lines;
        assert!(lines.iter().all(|l| l.has_ways));
        assert_eq!(
            (lines[0].way.as_str(), lines[1].way_state.as_str()),
            ("", "connecting")
        );
        modems.internet.calls.insert("/c/1".into());
        modems.internet.call_changed("/c/1", Some(5));
        assert_eq!(modems.internet.calls.len(), 1);
        modems.internet.call_changed("/c/1", Some(7));
        assert!(modems.internet.calls.is_empty());
    }

    #[test]
    fn a_sim_is_kept_to_its_home_network() {
        let mut modem = Snapshot {
            state: 8,
            registration: 1,
            network: "310260".to_owned(),
            sim_network: "310240".to_owned(),
            ..Snapshot::default()
        };
        assert_eq!(modem.home(), Some("310260"));
        let start = std::time::Instant::now();
        let later = |s| start + std::time::Duration::from_secs(s);
        assert_eq!(modem.home_wanted(None, start), None);
        let home = Some("310260");
        let ask = home.map(str::to_owned);
        assert_eq!(modem.home_wanted(home, start), ask);
        assert_eq!(modem.home_wanted(home, later(500)), None);
        // It roams all the same: once a minute.
        modem.registration = 5;
        assert_eq!(modem.home_wanted(home, later(59)), None);
        assert_eq!(modem.home_wanted(home, later(60)), ask);
        assert_eq!(modem.home_wanted(home, later(61)), None);
        assert_eq!(modem.home(), Some("310240"));
        // Enabled again after airplane mode, it is asked again.
        modem.state = 3;
        assert_eq!(modem.home_wanted(home, later(62)), None);
        modem.state = 6;
        assert_eq!(modem.home_wanted(home, later(63)), ask);
        assert_eq!(modem.home_wanted(None, later(64)).as_deref(), Some(""));
        assert_eq!(modem.home_wanted(None, later(65)), None);
        modem.sim_network.clear();
        assert_eq!(modem.home(), None);
    }

    #[test]
    fn a_network_is_shown_by_name() {
        let name = |told: &str, sim: &str, roaming| {
            super::operator_name(told, sim, roaming, |number| {
                (number == "310260").then(|| "T-Mobile".to_owned())
            })
        };
        assert_eq!(name("Vodafone", "Lebara", false), "Vodafone");
        assert_eq!(name("310260", "", false), "T-Mobile");
        assert_eq!(name("310260", "Mint", false), "Mint");
        assert_eq!(name("310260", "Vodafone", true), "T-Mobile");
        assert_eq!(name("310260", "310260", false), "T-Mobile");
        assert_eq!(name("99999", "", false), "99999");
        assert_eq!(name("", "Mint", false), "");
    }

    #[test]
    fn data_moves_only_after_a_while_without_service() {
        use super::failover;
        use std::time::{Duration, Instant};

        let start = Instant::now();
        let later = |s| start + Duration::from_secs(s);
        let (mut away, mut since) = (None, None);
        assert!(!failover(
            start,
            true,
            false,
            Some(2),
            &mut away,
            &mut since
        ));
        assert!(!failover(
            later(14),
            true,
            false,
            Some(2),
            &mut away,
            &mut since
        ));
        assert!(failover(
            later(15),
            true,
            false,
            Some(2),
            &mut away,
            &mut since
        ));
        assert_eq!(away, Some(2));
        // Back, but not for a moment's signal.
        assert!(!failover(
            later(20),
            true,
            true,
            None,
            &mut away,
            &mut since
        ));
        assert!(!failover(
            later(25),
            true,
            false,
            None,
            &mut away,
            &mut since
        ));
        assert!(!failover(
            later(30),
            true,
            true,
            None,
            &mut away,
            &mut since
        ));
        assert!(failover(later(45), true, true, None, &mut away, &mut since));
        assert_eq!(away, None);
        // Switched off, a move ends at once.
        away = Some(2);
        assert!(failover(
            later(46),
            false,
            false,
            None,
            &mut away,
            &mut since
        ));
    }

    #[test]
    fn the_sim_for_data_is_the_phones_modem_unless_its_slot_is_empty() {
        let mut both = two(slot(1, true, true), slot(2, true, true));
        assert!(!both.choose(1));
        assert!(both.choose(2));
        assert_eq!((both.main.slot, both.other.slot), (2, 1));
        assert!(!both.choose(2));
        assert_eq!(both.at(1).slot, 1);
        assert_eq!(both.at(2).slot, 2);
        let mut second = two(slot(1, false, false), slot(2, true, true));
        assert!(second.choose(1));
        assert_eq!(second.main.slot, 2);
        let mut one = two(slot(1, false, false), Snapshot::default());
        assert!(!one.choose(2));
        assert_eq!(one.at(2).slot, 1);
    }

    #[test]
    fn a_call_goes_by_the_sim_asked_for_and_an_emergency_by_any_network() {
        let both = two(slot(1, true, true), slot(2, true, false));
        assert_eq!(both.dials(1, false).slot, 1);
        assert_eq!(both.dials(2, false).slot, 2);
        assert_eq!(both.dials(2, true).slot, 1);
        let first = two(slot(1, true, true), slot(2, false, false));
        assert_eq!(first.dials(2, false).slot, 1);
        let one = two(slot(1, false, false), Snapshot::default());
        assert_eq!(one.dials(2, true).slot, 1);
    }

    #[test]
    fn a_sign_in_that_goes_on_is_told_from_none() {
        let line = |slot, state: &str| (slot, state.to_owned(), "wifi".to_owned());
        let mut internet = super::Internet {
            there: true,
            lines: vec![line(1, "on"), line(2, "failed")],
            ..super::Internet::default()
        };
        assert!(!internet.tries(1));
        assert!(internet.tries(2));
        internet.there = false;
        assert!(!internet.tries(2));
        let mut modem = slot(2, true, false);
        modem.state = super::MODEM_DISABLED;
        assert!(modem.radio_is_off());
        modem.state = 7;
        assert!(!modem.radio_is_off());
    }

    #[test]
    fn each_sim_in_the_phone_is_shown_by_slot() {
        let shown = |modems: Modems| -> Vec<(i32, bool)> {
            let view = modems.view(true);
            view.lines.iter().map(|l| (l.slot, l.registered)).collect()
        };
        let both = two(slot(2, true, true), slot(1, true, false));
        assert_eq!(shown(both), [(1, false), (2, true)]);
        assert_eq!(
            shown(two(slot(1, true, true), slot(2, false, false))),
            [(1, true)]
        );
    }

    #[test]
    fn the_data_profile_is_for_one_sim_only_with_two() {
        let mut settings = SavedSettings::new();
        assert!(!set_gsm(&mut settings, "sim-id", None));
        assert!(set_gsm(&mut settings, "sim-id", Some("8901")));
        assert!(!set_gsm(&mut settings, "sim-id", Some("8901")));
        assert!(set_gsm(&mut settings, "sim-id", Some("8902")));
        assert!(set_gsm(&mut settings, "sim-id", None));
        assert!(!settings["gsm"].contains_key("sim-id"));
    }

    #[test]
    fn missing_modem_software_is_read_a_part_a_line() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("missing");
        let path = path.to_str().unwrap();
        assert!(
            firmware_missing(path).is_empty(),
            "no file: nothing missing"
        );
        std::fs::write(path, "ims\ngnss\n\n").unwrap();
        assert_eq!(firmware_missing(path), ["ims", "gnss"]);
    }

    #[test]
    fn a_callers_number_that_comes_after_the_call_is_taken() {
        use std::collections::HashMap;
        let changed =
            |key: &str, value: zbus::Variant<'_>| -> HashMap<String, zbus::OwnedVariant> {
                zbus::OwnedVariant::try_from(value)
                    .ok()
                    .map(|v| (key.to_owned(), v))
                    .into_iter()
                    .collect()
            };
        let events = call_change("/c/1", &changed("Number", zbus::Variant::from("+15550100")));
        assert!(
            matches!(&events[..], [Event::CallNumber(p, n)] if p == "/c/1" && n == "+15550100")
        );
        let events = call_change("/c/1", &changed("State", zbus::Variant::from(4_i32)));
        assert!(matches!(&events[..], [Event::CallChanged(_, Some(4))]));
        let events = call_change("/c/1", &changed("Number", zbus::Variant::from("")));
        assert!(events.is_empty());
    }

    #[test]
    fn an_outgoing_call_is_logged_from_its_dialing_answered_or_not() {
        let mut unanswered = None;
        LoggedCall::track(&mut unanswered, "dialing", "1234", 1_000);
        LoggedCall::track(&mut unanswered, "ringing", "1234", 3_000);
        assert_eq!(
            unanswered.map(|c| (c.kind(), c.started_ms, c.duration(9_000))),
            Some(("outgoing", 1_000, 0))
        );

        let mut answered = None;
        LoggedCall::track(&mut answered, "dialing", "1234", 1_000);
        LoggedCall::track(&mut answered, "active", "1234", 11_000);
        assert_eq!(
            answered.map(|c| (c.kind(), c.started_ms, c.duration(28_000))),
            Some(("outgoing", 1_000, 17))
        );
    }

    #[test]
    fn the_call_taken_up_comes_to_the_front() {
        assert!(changes_places("held", "active"));
        // The network answers the second before the first's hold is heard of.
        assert!(!changes_places("active", "active"));
        assert!(!changes_places("active", "held"));
        assert!(!changes_places("active", "waiting"));
        assert_eq!(state_name(Some(5)), "held");
        assert_eq!(state_name(None), "idle");
    }

    #[test]
    fn a_call_tells_when_it_was_answered() {
        let mut logged = Some(LoggedCall::ringing("+15550100"));
        assert_eq!(
            call_json("+15550100", "waiting", logged.as_ref())["answeredMs"],
            0
        );
        LoggedCall::track(&mut logged, "active", "+15550100", 5_000);
        let shown = call_json("+15550100", "active", logged.as_ref());
        assert_eq!(shown["answeredMs"], 5_000);
        assert_eq!(shown["incoming"], true);
    }

    #[test]
    fn call_enums_read_as_either_width() {
        // ModemManager sends a call's Direction and State as int32.
        assert_eq!(mm_enum(&zbus::OwnedVariant::from(3_i32)), Some(3));
        assert_eq!(mm_enum(&zbus::OwnedVariant::from(4_u32)), Some(4));
        assert_eq!(mm_enum(&zbus::OwnedVariant::from(-1_i32)), None);
    }
    use zbus::Variant as Value;

    #[test]
    fn the_fastest_access_technology_names_the_network() {
        assert_eq!(network_type(0x4000 | 0x0020), "LTE");
        assert_eq!(network_type(0x0400), "HSPA+");
        assert_eq!(network_type(0), "Unknown");
    }

    #[test]
    fn five_g_that_comes_and_goes_beside_lte_is_named_throughout() {
        let mut modem = Snapshot::default();
        let mut on = |access: u32| {
            modem.set("AccessTechnologies", &Value::from(access));
            network_type(modem.access_shown())
        };
        assert_eq!(on(super::LTE), "LTE");
        assert_eq!(on(super::LTE | super::NR), "5G");
        assert_eq!(on(super::LTE), "5G");
        assert_eq!(on(super::LTE), "5G");
        // Out of LTE too, there is none beside it.
        assert_eq!(on(0x0020), "UMTS");
        modem.set("AccessTechnologies", &Value::from(super::LTE));
        modem.nr_lost = std::time::Instant::now().checked_sub(super::NR_HOLD);
        assert_eq!(network_type(modem.access_shown()), "LTE");
    }

    #[test]
    fn modes_are_offered_widest_first_with_their_fastest_preferred() {
        // 2G|3G|4G with 4G or 3G preferred, 2G|3G, and 4G only; CS bit set.
        let state = Snapshot {
            supported: vec![(0b1111, 8), (0b1111, 4), (0b0111, 4), (0b1001, 8)],
            ..Snapshot::default()
        };
        assert_eq!(state.modes(), [0b1110, 0b1000, 0b0110]);
        assert_eq!(state.preferred(0b1110), Some(8));
        assert_eq!(state.preferred(0b0110), Some(4));
        assert_eq!(state.preferred(0b0001), None);
    }

    #[test]
    fn rssi_wins_over_signal_quality() {
        let mut state = Snapshot {
            quality: 40,
            ..Snapshot::default()
        };
        assert_eq!(state.view(true).strength, 40);
        state.rssi = -70.0;
        assert_eq!(state.view(true).strength, 60);
    }

    #[test]
    fn mobile_data_is_on_from_prepare_to_activated() {
        let data = |nm_state| {
            Snapshot {
                nm_state,
                ..Snapshot::default()
            }
            .view(true)
            .data
        };
        assert!(!data(30));
        assert!(data(40));
        assert!(data(100));
        assert!(!data(110));
    }

    #[test]
    fn the_modem_state_and_power_state_are_read() {
        let mut state = Snapshot::default();
        state.set("State", &Value::from(3_i32));
        state.set("PowerState", &Value::from(2_u32));
        assert_eq!((state.state, state.power), (3, 2));
        assert!(!state.view(true).enabled);
        state.set("State", &Value::from(6_i32));
        assert!(state.view(true).enabled);
    }

    #[test]
    fn only_a_missing_sim_is_missing() {
        let mut state = Snapshot::default();
        state.set("State", &Value::from(-1_i32));
        state.set("StateFailedReason", &Value::from(2_u32));
        assert!(state.sim_missing());
        // A SIM that errors, or one that is PIN-locked.
        state.set("StateFailedReason", &Value::from(3_u32));
        assert!(!state.sim_missing());
        state.set("State", &Value::from(2_i32));
        state.set("StateFailedReason", &Value::from(0_u32));
        assert!(!state.sim_missing());
    }

    // A modem that failed for want of a SIM, or one disabled with its SIM in.
    fn modem(sim_missing: bool) -> Snapshot {
        Snapshot {
            state: if sim_missing { -1 } else { 3 },
            failed_reason: if sim_missing { 2 } else { 0 },
            ..Snapshot::default()
        }
    }

    #[test]
    fn with_no_sim_the_radio_is_low_until_an_emergency_call() {
        // (airplane, emergency, low power ours)
        assert_eq!(modem(true).sim_power(false, false, false), Some(POWER_LOW));
        assert_eq!(modem(true).sim_power(false, false, true), Some(POWER_LOW));
        assert_eq!(modem(true).sim_power(false, true, true), Some(POWER_ON));
    }

    #[test]
    fn a_sim_coming_back_powers_the_radio_on_if_the_shell_lowered_it() {
        assert_eq!(modem(false).sim_power(false, false, true), Some(POWER_ON));
        assert_eq!(modem(false).sim_power(false, false, false), None);
    }

    #[test]
    fn airplane_mode_is_left_alone() {
        for (missing, emergency, ours) in [
            (true, false, false),
            (true, true, true),
            (false, false, true),
        ] {
            assert_eq!(modem(missing).sim_power(true, emergency, ours), None);
        }
    }

    #[test]
    fn emergency_numbers_are_those_callable_with_no_sim() {
        for number in ["112", "911", " 999 ", "000", "08", "110", "118", "119"] {
            assert!(is_emergency(number), "{number}");
        }
        for number in ["", "1120", "5551234", "+112"] {
            assert!(!is_emergency(number), "{number}");
        }
    }

    #[test]
    fn the_toggle_is_the_profiles_autoconnect() {
        let mut settings = SavedSettings::new();
        let get = |s: &SavedSettings, group: &str, key: &str| bool::try_from(&s[group][key]).ok();
        set_data(&mut settings, true, false);
        assert_eq!(get(&settings, "connection", "autoconnect"), Some(true));
        assert_eq!(get(&settings, "gsm", "home-only"), Some(true));
        set_data(&mut settings, false, false);
        assert_eq!(get(&settings, "connection", "autoconnect"), Some(false));
        assert_eq!(get(&settings, "gsm", "home-only"), Some(true));
    }

    #[test]
    fn mobile_data_has_one_global_route_for_the_connectivity_check() {
        let mut saved = SavedSettings::new();
        assert!(add_check_route(&mut saved));
        assert!(!add_check_route(&mut saved));
        let routes: Vec<std::collections::HashMap<String, zbus::OwnedVariant>> = saved["ipv4"]
            ["route-data"]
            .try_clone()
            .unwrap()
            .try_into()
            .unwrap();
        assert_eq!(routes.len(), 1);
        assert_eq!(u8::try_from(&routes[0]["scope"]).ok(), Some(0));
        assert!(is_check_route(&routes[0]));
        let new = gsm_settings("uuid", false);
        assert!(new["ipv4"].contains_key("route-data"));
    }

    #[test]
    fn a_new_profile_leaves_the_apn_to_the_modem() {
        let settings = gsm_settings("uuid", true);
        assert_eq!(settings["connection"]["type"], Value::from("gsm"));
        assert_eq!(settings["gsm"]["home-only"], Value::from(false));
        assert!(!settings["gsm"].contains_key("apn"));
    }
}
