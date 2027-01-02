//! sable-wificalling: the calls and texts of a SIM that go over the internet
//! while it has no network of its own (`sable/wificalling`).

use zbus::OwnedObjectPath;

pub const NAME: &str = "org.marathonos.WifiCalling";
/// What the path of each of its calls begins with.
pub const CALLS: &str = "/org/marathonos/WifiCalling/Call/";

/// A SIM's sign-in: its slot; "connecting", "on" or "failed"; and "wifi" or
/// "sim", for the other SIM's mobile data. One that is not to sign in now is
/// not among them.
pub type Line = (i32, String, String);

#[zbus::proxy(
    interface = "org.marathonos.WifiCalling1",
    default_service = "org.marathonos.WifiCalling",
    default_path = "/org/marathonos/WifiCalling"
)]
pub trait WifiCalling {
    fn lines(&self) -> zbus::Result<Vec<Line>>;
    /// Reads again what is chosen for each SIM.
    fn look(&self) -> zbus::Result<()>;
    /// Rings a number and gives the call's path; what becomes of it is told.
    fn dial(&self, slot: i32, number: &str) -> zbus::Result<OwnedObjectPath>;
    fn accept(&self, call: &OwnedObjectPath) -> zbus::Result<()>;
    fn hangup(&self, call: &OwnedObjectPath) -> zbus::Result<()>;
    fn send_tone(&self, call: &OwnedObjectPath, digit: &str) -> zbus::Result<()>;
    /// The active call on hold, or ended; then the other one taken up.
    fn next(&self, end_current: bool) -> zbus::Result<()>;
    fn hangup_all(&self) -> zbus::Result<()>;
    /// Returns once the carrier has the text.
    fn send_text(&self, slot: i32, to: &str, text: &str) -> zbus::Result<()>;
    /// A connection to a server inside the network of the SIM's carrier, by the
    /// access point `apn`.
    fn reach(&self, slot: i32, apn: &str, host: &str, port: u16) -> zbus::Result<zbus::OwnedFd>;

    #[zbus(signal)]
    fn lines_changed(&self, lines: Vec<Line>) -> zbus::Result<()>;
    #[zbus(signal)]
    fn call_added(
        &self,
        call: OwnedObjectPath,
        slot: i32,
        incoming: bool,
        number: &str,
    ) -> zbus::Result<()>;
    /// With `ModemManager`'s number for the state.
    #[zbus(signal)]
    fn call_changed(&self, call: OwnedObjectPath, state: u32) -> zbus::Result<()>;
}

/// Whether the SIM in `slot` is signed in.
pub fn carries(lines: &[Line], slot: i32) -> bool {
    lines
        .iter()
        .any(|(of, state, _)| *of == slot && state == "on")
}
