//! `Modem`: the shell's Modem1, the cellular modem and mobile data.

use std::pin::Pin;

use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::{QList, QMap, QMapPair_QString_QVariant, QString, QStringList, QVariant};
use marathon_rt::io;

use crate::shell::{get, maps, mirror, Service, State, Update};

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
        #[qproperty(bool, available, READ, NOTIFY = state_changed)]
        #[qproperty(bool, enabled, READ, NOTIFY = state_changed)]
        #[qproperty(bool, sim_present, cxx_name = "simPresent", READ, NOTIFY = state_changed)]
        #[qproperty(bool, registered, READ, NOTIFY = state_changed)]
        #[qproperty(QString, operator_name, cxx_name = "operatorName", READ, NOTIFY = state_changed)]
        #[qproperty(i32, signal_strength, cxx_name = "signalStrength", READ, NOTIFY = state_changed)]
        #[qproperty(QString, network_type, cxx_name = "networkType", READ, NOTIFY = state_changed)]
        #[qproperty(bool, roaming, READ, NOTIFY = state_changed)]
        #[qproperty(bool, data_enabled, cxx_name = "dataEnabled", READ, NOTIFY = state_changed)]
        #[qproperty(bool, data_connected, cxx_name = "dataConnected", READ, NOTIFY = state_changed)]
        #[qproperty(bool, data_failed, cxx_name = "dataFailed", READ, NOTIFY = state_changed)]
        #[qproperty(bool, data_roaming_allowed, cxx_name = "dataRoamingAllowed", READ, NOTIFY = state_changed)]
        #[qproperty(QList_QVariant, supported_modes, cxx_name = "supportedModes", READ, NOTIFY = state_changed)]
        #[qproperty(u32, mode_mask, cxx_name = "allowedModes", READ, NOTIFY = state_changed)]
        /// The phone's own modem software that is missing: "modem", "ims", "gnss".
        #[qproperty(QStringList, firmware_missing, cxx_name = "firmwareMissing", READ, NOTIFY = state_changed)]
        /// Each SIM in the phone: maps of slot, operator, registered,
        /// strength, networkType, roaming, modes and allowed.
        #[qproperty(QList_QVariant, sims, READ, NOTIFY = state_changed)]
        /// The SIM slot for calls, for a text to someone new and for data.
        #[qproperty(i32, calls_sim, cxx_name = "callsSim", READ, NOTIFY = state_changed)]
        #[qproperty(i32, texts_sim, cxx_name = "textsSim", READ, NOTIFY = state_changed)]
        #[qproperty(i32, data_sim, cxx_name = "dataSim", READ, NOTIFY = state_changed)]
        /// The APN data uses now, after loadApn().
        #[qproperty(QString, apn, READ, NOTIFY = apn_changed)]
        /// The APN set by hand, "" for automatic.
        #[qproperty(QString, custom_apn, cxx_name = "customApn", READ, NOTIFY = apn_changed)]
        /// The carrier's APNs for the SIM: maps of name, apn, user, password.
        #[qproperty(QList_QVariant, carrier_apns, cxx_name = "carrierApns", READ, NOTIFY = apn_changed)]
        /// Each SIM slot after loadCards(): maps of slot, present, number,
        /// carrier, iccid and imei.
        #[qproperty(QList_QVariant, cards, READ, NOTIFY = cards_changed)]
        type Modem = super::ModemRust;

        #[qsignal]
        #[cxx_name = "cardsChanged"]
        fn cards_changed(self: Pin<&mut Self>);
        #[qinvokable]
        #[cxx_name = "loadCards"]
        fn load_cards(self: &Modem);
        /// The number of the SIM in a slot, "" for the SIM's own; reloads.
        #[qinvokable]
        #[cxx_name = "setNumber"]
        fn set_number(self: &Modem, slot: i32, number: &QString);
        /// setAllowedModes for the SIM in a slot.
        #[qinvokable]
        #[cxx_name = "setSimModes"]
        fn set_sim_modes(self: &Modem, slot: i32, allowed: u32);
        /// What the SIM in a slot is called and its color, "" and 0 for none.
        #[qinvokable]
        #[cxx_name = "setSimLabel"]
        fn set_sim_label(self: &Modem, slot: i32, name: &QString, color: i32);
        /// Keeps the SIM in a slot to its home network, or lets it roam.
        #[qinvokable]
        #[cxx_name = "setSimHome"]
        fn set_sim_home(self: &Modem, slot: i32, home: bool);
        /// Whether the SIM in a slot may use mobile data while it roams.
        #[qinvokable]
        #[cxx_name = "setSimRoaming"]
        fn set_sim_roaming(self: &Modem, slot: i32, allowed: bool);
        #[qinvokable]
        #[cxx_name = "setSimOff"]
        fn set_sim_off(self: &Modem, slot: i32, off: bool);
        /// The days it is on, a bit each from Sunday's 1, and minutes after
        /// midnight; no days for always.
        #[qinvokable]
        #[cxx_name = "setSimHours"]
        fn set_sim_hours(self: &Modem, slot: i32, days: i32, from: i32, to: i32);
        /// Lets the SIM in a slot take calls over Wi-Fi ("wifi") or over the
        /// other SIM's mobile data ("sim") while it has no network.
        #[qinvokable]
        #[cxx_name = "setSimWay"]
        fn set_sim_way(self: &Modem, slot: i32, way: &QString, on: bool);
        /// The sound of texts to the SIM in a slot, "" for the phone's.
        #[qinvokable]
        #[cxx_name = "setSimTextTone"]
        fn set_sim_text_tone(self: &Modem, slot: i32, tone: &QString);
        #[qinvokable]
        #[cxx_name = "setSimRingtone"]
        fn set_sim_ringtone(self: &Modem, slot: i32, tone: &QString);

        #[qsignal]
        #[cxx_name = "apnChanged"]
        fn apn_changed(self: Pin<&mut Self>);
        /// setApn's outcome: false when the shell refused the APN.
        #[qsignal]
        #[cxx_name = "apnApplied"]
        fn apn_applied(self: Pin<&mut Self>, applied: bool);
        #[qinvokable]
        #[cxx_name = "loadApn"]
        fn load_apn(self: &Modem);
        /// "" for automatic; reloads once it is applied.
        #[qinvokable]
        #[cxx_name = "setApn"]
        fn set_apn(self: &Modem, apn: &QString, user: &QString, password: &QString);

        #[qsignal]
        #[cxx_name = "stateChanged"]
        fn state_changed(self: Pin<&mut Self>);

        #[qinvokable]
        #[cxx_name = "enableData"]
        fn enable_data(self: &Modem);
        #[qinvokable]
        #[cxx_name = "disableData"]
        fn disable_data(self: &Modem);
        #[qinvokable]
        #[cxx_name = "setDataRoamingAllowed"]
        fn set_data_roaming_allowed(self: &Modem, allowed: bool);
        /// One of `supportedModes`, a ModemManager `MMModemMode` mask.
        #[qinvokable]
        #[cxx_name = "setAllowedModes"]
        fn set_allowed_modes(self: &Modem, allowed: u32);
        /// `kind`: "calls", "texts" or "data".
        #[qinvokable]
        #[cxx_name = "setSimFor"]
        fn set_sim_for(self: &Modem, kind: &QString, slot: i32);
    }

    impl cxx_qt::Threading for Modem {}
    impl cxx_qt::Initialize for Modem {}
}

use qobject::Modem;

const MODEM: Service = Service::shell("Modem");

#[derive(Default)]
#[allow(clippy::struct_excessive_bools, reason = "the QML properties")]
pub struct ModemRust {
    available: bool,
    enabled: bool,
    sim_present: bool,
    registered: bool,
    operator_name: QString,
    signal_strength: i32,
    network_type: QString,
    roaming: bool,
    data_enabled: bool,
    data_connected: bool,
    data_failed: bool,
    data_roaming_allowed: bool,
    supported_modes: QList<QVariant>,
    mode_mask: u32,
    firmware_missing: QStringList,
    sims: QList<QVariant>,
    calls_sim: i32,
    texts_sim: i32,
    data_sim: i32,
    apn: QString,
    custom_apn: QString,
    carrier_apns: QList<QVariant>,
    cards: QList<QVariant>,
}

impl cxx_qt::Initialize for Modem {
    fn initialize(self: Pin<&mut Self>) {
        mirror(self.qt_thread(), MODEM, "network", |mut obj, update| {
            let Update::State(s) = update else { return };
            let mut m = obj.as_mut().rust_mut();
            m.available = get(&s, "available");
            m.enabled = get(&s, "enabled");
            m.sim_present = get(&s, "simPresent");
            m.registered = get(&s, "registered");
            m.operator_name = get(&s, "operatorName");
            m.signal_strength = get(&s, "signalStrength");
            m.network_type = get(&s, "networkType");
            m.roaming = get(&s, "roaming");
            m.data_enabled = get(&s, "dataEnabled");
            m.data_connected = get(&s, "dataConnected");
            m.data_failed = get(&s, "dataFailed");
            m.data_roaming_allowed = get(&s, "dataRoamingAllowed");
            m.supported_modes = get(&s, "supportedModes");
            m.mode_mask = get(&s, "allowedModes");
            m.firmware_missing = get(&s, "firmwareMissing");
            m.sims = get(&s, "sims");
            m.calls_sim = get(&s, "callsSim");
            m.texts_sim = get(&s, "textsSim");
            m.data_sim = get(&s, "dataSim");
            obj.state_changed();
        });
    }
}

impl Modem {
    crate::shell::calls! { MODEM;
        enable_data() => "EnableData";
        disable_data() => "DisableData";
        set_data_roaming_allowed(allowed: bool) => "SetDataRoamingAllowed";
        set_allowed_modes(allowed: u32) => "SetAllowedModes";
        set_sim_for(kind: &QString, slot: i32) => "SetSimFor";
        set_sim_modes(slot: i32, allowed: u32) => "SetSimModes";
        set_sim_label(slot: i32, name: &QString, color: i32) => "SetSimLabel";
        set_sim_home(slot: i32, home: bool) => "SetSimHome";
        set_sim_roaming(slot: i32, allowed: bool) => "SetSimRoaming";
        set_sim_off(slot: i32, off: bool) => "SetSimOff";
        set_sim_hours(slot: i32, days: i32, from: i32, to: i32) => "SetSimHours";
        set_sim_way(slot: i32, way: &QString, on: bool) => "SetSimWay";
        set_sim_text_tone(slot: i32, tone: &QString) => "SetSimTextTone";
        set_sim_ringtone(slot: i32, tone: &QString) => "SetSimRingtone";
    }

    fn load_cards(&self) {
        let qt = self.qt_thread();
        io::spawn(async move {
            let Ok(cards) = MODEM.ask::<_, Vec<State>>("Cards", &()).await else {
                return;
            };
            qt.queue(move |mut obj| {
                obj.as_mut().rust_mut().cards = maps(&cards);
                obj.cards_changed();
            })
            .ok();
        });
    }

    fn set_number(&self, slot: i32, number: &QString) {
        let (qt, body) = (self.qt_thread(), (slot, number.to_string()));
        io::spawn(async move {
            if let Err(e) = MODEM.reply("SetNumber", &body).await {
                marathon_rt::log::warn("modem", format_args!("SetNumber: {e}"));
            }
            qt.queue(|obj| obj.load_cards()).ok();
        });
    }

    fn load_apn(&self) {
        let qt = self.qt_thread();
        io::spawn(async move {
            let Ok((live, custom, carrier)) = MODEM
                .ask::<_, (String, String, Vec<(String, String, String, String)>)>("GetApn", &())
                .await
            else {
                return;
            };
            qt.queue(move |mut obj| {
                let mut list = QList::<QVariant>::default();
                for (name, apn, user, password) in &carrier {
                    let mut map = QMap::<QMapPair_QString_QVariant>::default();
                    for (k, v) in [
                        ("name", name),
                        ("apn", apn),
                        ("user", user),
                        ("password", password),
                    ] {
                        map.insert(QString::from(k), QVariant::from(&QString::from(v.as_str())));
                    }
                    list.append(QVariant::from(&map));
                }
                let mut m = obj.as_mut().rust_mut();
                m.apn = QString::from(&live);
                m.custom_apn = QString::from(&custom);
                m.carrier_apns = list;
                obj.apn_changed();
            })
            .ok();
        });
    }

    fn set_apn(&self, apn: &QString, user: &QString, password: &QString) {
        let qt = self.qt_thread();
        let body = (apn.to_string(), user.to_string(), password.to_string());
        io::spawn(async move {
            let result = MODEM.reply("SetApn", &body).await;
            if let Err(e) = &result {
                marathon_rt::log::warn("modem", format_args!("SetApn: {e}"));
            }
            qt.queue(move |mut obj| {
                obj.load_apn();
                obj.as_mut().apn_applied(result.is_ok());
            })
            .ok();
        });
    }
}
