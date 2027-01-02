//! `BackScreen`: the small screen some phones have on the back. The shell
//! says what is on it, and a process of its own (`--back-screen`,
//! shell/src/services/backscreen.cpp) draws it while it is lit: a line of
//! JSON on its stdin for each change, and a line on its stdout for each tap.
//! Its end turns the screen off. While it is dark, the shell itself can wait
//! for a touch there, for which the touch has power.
//!
//! `MARATHON_BACK_SCREEN` names the KMS configuration of that screen for Qt's
//! linuxfb, `MARATHON_BACK_TOUCH` its touch; without the first there is none.

use std::io::{BufRead as _, BufReader, Error, ErrorKind};
use std::os::fd::{AsFd as _, AsRawFd as _};
use std::os::unix::process::CommandExt as _;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::time::{Duration, Instant};

use cxx_qt::{CxxQtThread, Threading};
use cxx_qt_lib::QString;
use evdev::{AbsoluteAxisCode, EventSummary};

use crate::{io, log};

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        #[qobject]
        #[qproperty(bool, available, READ, CONSTANT)]
        type BackScreen = super::BackScreenRust;

        /// Lights it, with what BackScreenFace.qml takes as its `content`, as
        /// JSON; again with each change.
        #[qinvokable]
        fn show(self: &BackScreen, state: &QString);
        #[qinvokable]
        fn hide(self: &BackScreen);
        /// 1 to 255.
        #[qinvokable]
        #[cxx_name = "setBrightness"]
        fn set_brightness(self: &BackScreen, level: i32);

        /// Whether a touch while it is dark is told of, as "wake".
        #[qinvokable]
        #[cxx_name = "awaitTouch"]
        fn await_touch(self: Pin<&mut BackScreen>, wait: bool);

        /// A touch: "tap", a button's name, or "wake".
        #[qsignal]
        fn touched(self: Pin<&mut BackScreen>, what: &QString);

        /// A failed drawer is not restarted within the current shell session.
        #[qsignal]
        fn failed(self: Pin<&mut BackScreen>);
    }

    impl cxx_qt::Threading for BackScreen {}
    impl cxx_qt::Initialize for BackScreen {}
}

use qobject::BackScreen;

enum Order {
    Show(String),
    Hide,
    Brightness(u8),
}

#[derive(Default)]
pub struct BackScreenRust {
    available: bool,
    orders: Option<Sender<Order>>,
    touch: Option<PathBuf>,
    /// Its end ends the wait for a touch.
    waiting: Option<async_channel::Sender<()>>,
}

struct Screen {
    /// For Qt's linuxfb.
    config: PathBuf,
    /// Its display device.
    card: PathBuf,
}

impl Screen {
    fn find() -> Option<Self> {
        let config = PathBuf::from(std::env::var_os("MARATHON_BACK_SCREEN")?);
        let card = device(&std::fs::read_to_string(&config).ok()?)?;
        card.exists().then_some(Self { config, card })
    }

    fn command(&self) -> Option<Command> {
        let mut command = Command::new(std::env::current_exe().ok()?);
        command
            .arg("--back-screen")
            .env("QT_QPA_PLATFORM", "linuxfb")
            .env("QT_QPA_FB_DRM", "1")
            .env("QT_QPA_EGLFS_KMS_CONFIG", &self.config)
            // The keyboards are the shell's.
            .env("QT_QPA_FB_DISABLE_INPUT", "1")
            .env("QT_QUICK_BACKEND", "software")
            .env("QT_ENABLE_HIGHDPI_SCALING", "0")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped());
        for name in ["QT_SCALE_FACTOR", "QT_SCREEN_SCALE_FACTORS", "QT_FONT_DPI"] {
            command.env_remove(name);
        }
        // R2.7: do not instantiate QEvdevTouchScreenHandlerThread on the
        // rear. The child admits only the dedicated raw reader, on demand.
        command
            .env_remove("QT_QPA_GENERIC_PLUGINS")
            .env_remove("QT_QPA_EVDEV_TOUCHSCREEN_PARAMETERS")
            .env("QT_IM_MODULE", "none");
        // The terminal's signals are the shell's.
        command.process_group(0);
        Some(command)
    }

    fn set_brightness(&self, level: u8) -> std::io::Result<()> {
        let card = std::fs::canonicalize(&self.card)?;
        let name = card.file_name().unwrap_or_default();
        let device = Path::new("/sys/class/drm").join(name).join("device");
        // Never write brightness on the front panel, even if an alias changed.
        if std::fs::canonicalize(device.join("driver"))?
            .file_name()
            .and_then(|name| name.to_str())
            != Some("titan2-rear")
        {
            return Err(Error::new(
                ErrorKind::InvalidInput,
                "not the Titan 2 rear driver",
            ));
        }
        std::fs::write(device.join("brightness"), level.to_string())
    }
}

/// The "device" of a KMS configuration.
fn device(config: &str) -> Option<PathBuf> {
    let config: serde_json::Value = serde_json::from_str(config).ok()?;
    Some(PathBuf::from(config.get("device")?.as_str()?))
}

// A child may die between try_wait and write. Keep SIGPIPE local to this
// worker and bound each write to PIPE_BUF, as the shell's runner pool does.
fn write_line(stdin: &ChildStdin, line: &[u8]) -> std::io::Result<()> {
    // Up to PIPE_BUF a pipe write is atomic: all of it, or EAGAIN.
    if line.len() > libc::PIPE_BUF {
        return Err(Error::new(ErrorKind::InvalidInput, "rear frame too long"));
    }
    let fd = stdin.as_raw_fd();
    // SAFETY: fd is the live pipe `stdin` owns; fcntl keeps nothing.
    let flags = unsafe { libc::fcntl(fd, libc::F_GETFL) };
    // SAFETY: as above, adding O_NONBLOCK to its own flags.
    if flags == -1 || unsafe { libc::fcntl(fd, libc::F_SETFL, flags | libc::O_NONBLOCK) } == -1 {
        return Err(Error::last_os_error());
    }
    // SAFETY: sigset_t is plain data, initialised by sigemptyset.
    let (mut pipe, mut old) = unsafe { (std::mem::zeroed(), std::mem::zeroed()) };
    // SAFETY: both sets are valid, writable sigset_t.
    unsafe {
        libc::sigemptyset(&raw mut pipe);
        libc::sigaddset(&raw mut pipe, libc::SIGPIPE);
    }
    // SAFETY: sets initialized above; mask belongs to the current worker only.
    let mask_status =
        unsafe { libc::pthread_sigmask(libc::SIG_BLOCK, &raw const pipe, &raw mut old) };
    if mask_status != 0 {
        return Err(Error::from_raw_os_error(mask_status));
    }
    let result = loop {
        // SAFETY: line is readable for its length; fd is live.
        let n = unsafe { libc::write(fd, line.as_ptr().cast(), line.len()) };
        if usize::try_from(n).ok() == Some(line.len()) {
            break Ok(());
        }
        let error = if n < 0 {
            Error::last_os_error()
        } else {
            Error::new(ErrorKind::WriteZero, "rear frame cut short")
        };
        if error.kind() != ErrorKind::Interrupted {
            break Err(error);
        }
    };
    if result
        .as_ref()
        .is_err_and(|e| e.kind() == ErrorKind::BrokenPipe)
    {
        let now = libc::timespec {
            tv_sec: 0,
            tv_nsec: 0,
        };
        // SAFETY: takes the SIGPIPE this write raised, if one is pending.
        unsafe { libc::sigtimedwait(&raw const pipe, std::ptr::null_mut(), &raw const now) };
    }
    // SAFETY: old is the mask pthread_sigmask filled above.
    unsafe { libc::pthread_sigmask(libc::SIG_SETMASK, &raw const old, std::ptr::null_mut()) };
    result
}

fn frame(state: &str) -> std::io::Result<Vec<u8>> {
    if state.len() >= libc::PIPE_BUF || state.contains('\n') {
        return Err(Error::new(ErrorKind::InvalidInput, "invalid rear frame"));
    }
    let mut bytes = state.as_bytes().to_vec();
    bytes.push(b'\n');
    Ok(bytes)
}

fn touch_action(action: &str) -> bool {
    matches!(
        action,
        "tap" | "previous" | "next" | "playpause" | "answer" | "decline"
    )
}

struct Drawer {
    child: Child,
    /// Its end is the drawer's.
    state: ChildStdin,
}

impl Drawer {
    fn start(screen: &Screen, qt: &CxxQtThread<BackScreen>) -> std::io::Result<Self> {
        let mut child = screen
            .command()
            .ok_or_else(|| std::io::Error::other("the shell has no path"))?
            .spawn()?;
        let pipes = child.stdin.take().zip(child.stdout.take());
        let Some((state, touches)) = pipes else {
            child.kill().ok();
            child.wait().ok();
            return Err(Error::other("no rear pipes"));
        };
        let qt = qt.clone();
        let reader = std::thread::Builder::new()
            .name("back-touches".into())
            .spawn(move || {
                for what in BufReader::new(touches).lines().map_while(Result::ok) {
                    if touch_action(&what) {
                        let told = qt.queue(move |obj| obj.touched(&QString::from(&what)));
                        if told.is_err() {
                            return;
                        }
                    }
                }
            });
        if let Err(error) = reader {
            drop(state);
            child.kill().ok();
            child.wait().ok();
            return Err(error);
        }
        Ok(Self { child, state })
    }

    fn show(&self, state: &str) -> std::io::Result<()> {
        write_line(&self.state, &frame(state)?)
    }

    /// It turns the screen off as it ends, which takes it a moment.
    fn stop(mut self) -> bool {
        drop(self.state);
        let end = Instant::now() + Duration::from_secs(3);
        while Instant::now() < end {
            match self.child.try_wait() {
                Ok(Some(status)) => return status.success(),
                Ok(None) => std::thread::sleep(Duration::from_millis(20)),
                Err(_) => break,
            }
        }
        log::warn("back_screen", "its drawer did not end");
        self.child.kill().ok();
        self.child.wait().ok();
        false
    }
}

/// A finger that is there as the wait begins is not one that asks for the
/// screen: it may be the hand that holds the phone.
const HELD: Duration = Duration::from_millis(500);

/// Tells of each finger that came down on `path` and is gone again, until
/// dropped: the screen's own process takes no touch with a finger on it.
async fn wake_touches(path: PathBuf, qt: CxxQtThread<BackScreen>) -> std::io::Result<()> {
    // This gives it power, which takes a moment.
    let mut touch = blocking::unblock(move || evdev::Device::open(path)).await?;
    touch.set_nonblocking(true)?;
    let ready = async_io::Async::new(touch.as_fd().try_clone_to_owned()?)?;
    let began = Instant::now();
    let mut down = false;
    loop {
        ready.readable().await?;
        let mut lifted = false;
        match touch.fetch_events() {
            Ok(events) => {
                for finger in events.filter_map(|e| finger(&e.destructure())) {
                    lifted |= down && !finger;
                    down = finger && began.elapsed() > HELD;
                }
            }
            Err(e) if e.kind() == ErrorKind::WouldBlock => {}
            Err(e) => return Err(e),
        }
        if lifted {
            qt.queue(|obj| obj.touched(&QString::from("wake"))).ok();
        }
    }
}

/// Whether a finger came down or is gone, if the event is about that.
fn finger(event: &EventSummary) -> Option<bool> {
    match event {
        EventSummary::AbsoluteAxis(_, AbsoluteAxisCode::ABS_MT_TRACKING_ID, id) => Some(*id >= 0),
        _ => None,
    }
}

#[derive(Default)]
struct SessionGate {
    failed: bool,
}

impl SessionGate {
    fn may_show(&self) -> bool {
        !self.failed
    }

    fn fail(&mut self) {
        self.failed = true;
    }
}

fn brightness(screen: &Screen, level: u8) {
    if let Err(e) = screen.set_brightness(level) {
        log::warn("back_screen", format_args!("brightness: {e}"));
    }
}

fn report_failure(
    screen: &Screen,
    drawer: &mut Option<Drawer>,
    cycle: &mut SessionGate,
    qt: &CxxQtThread<BackScreen>,
) {
    cycle.fail();
    log::warn(
        "back_screen",
        "R2.7 rear renderer failed; disabled until shell restart",
    );
    // Notify the front shell before stopping or touching sysfs: its wake lock
    // must not depend on a child responding or a DRM ioctl finishing.
    qt.queue(qobject::BackScreen::failed).ok();
    if let Some(ended) = drawer.take() {
        // Already in the failure path; there is no second retry.
        ended.stop();
    }
    brightness(screen, 0);
}

fn run(screen: &Screen, orders: &Receiver<Order>, qt: &CxxQtThread<BackScreen>) {
    let mut drawer: Option<Drawer> = None;
    let mut cycle = SessionGate::default();
    let mut level = 127;
    loop {
        // Monitor a live child even when its clock/content is not changing.
        // When dark, block on the channel: no periodic idle wakeups.
        let order = if drawer.is_some() {
            match orders.recv_timeout(Duration::from_millis(500)) {
                Ok(order) => Some(order),
                Err(RecvTimeoutError::Timeout) => None,
                Err(RecvTimeoutError::Disconnected) => break,
            }
        } else {
            let Ok(order) = orders.recv() else {
                break;
            };
            Some(order)
        };
        // An explicit Hide remains a normal teardown, not a renderer failure.
        if !matches!(&order, Some(Order::Hide))
            && drawer
                .as_mut()
                .is_some_and(|d| !matches!(d.child.try_wait(), Ok(None)))
        {
            report_failure(screen, &mut drawer, &mut cycle, qt);
        }
        match order {
            Some(Order::Show(state)) if cycle.may_show() => {
                let shown = if let Some(d) = drawer.as_ref() {
                    d.show(&state)
                } else {
                    Drawer::start(screen, qt).and_then(|started| {
                        let shown = started.show(&state);
                        drawer = Some(started);
                        if shown.is_ok() {
                            brightness(screen, level);
                        }
                        shown
                    })
                };
                if shown.is_err() {
                    report_failure(screen, &mut drawer, &mut cycle, qt);
                }
            }
            Some(Order::Hide) => {
                if let Some(d) = drawer.take() {
                    // Detect a crash during Qt shutdown as well as while lit.
                    if d.stop() {
                        brightness(screen, 0);
                    } else {
                        report_failure(screen, &mut drawer, &mut cycle, qt);
                    }
                }
            }
            Some(Order::Brightness(new_level)) => {
                level = new_level;
                if drawer.is_some() {
                    brightness(screen, level);
                }
            }
            Some(Order::Show(_)) | None => {}
        }
    }
    if let Some(d) = drawer.take() {
        d.stop();
        brightness(screen, 0);
    }
}

impl cxx_qt::Initialize for BackScreen {
    fn initialize(mut self: Pin<&mut Self>) {
        use cxx_qt::CxxQtType as _;

        let Some(screen) = Screen::find() else {
            return;
        };
        let qt = self.qt_thread();
        let touch = std::env::var_os("MARATHON_BACK_TOUCH").map(PathBuf::from);
        let (tx, rx) = mpsc::channel();
        let thread = std::thread::Builder::new().name("back-screen".into());
        match thread.spawn(move || run(&screen, &rx, &qt)) {
            Ok(_) => {
                let mut rust = self.as_mut().rust_mut();
                rust.available = true;
                rust.orders = Some(tx);
                rust.touch = touch;
            }
            Err(e) => log::warn("back_screen", e),
        }
    }
}

impl BackScreen {
    fn order(&self, order: Order) {
        if let Some(orders) = &self.orders {
            orders.send(order).ok();
        }
    }

    fn show(&self, state: &QString) {
        // A line for each: JSON has no line breaks of its own in strings.
        self.order(Order::Show(state.to_string().replace('\n', " ")));
    }

    fn await_touch(mut self: Pin<&mut Self>, wait: bool) {
        use cxx_qt::CxxQtType as _;

        let Some(path) = self.touch.clone().filter(|_| wait) else {
            self.rust_mut().waiting = None;
            return;
        };
        let qt = self.qt_thread();
        let (tx, ended) = async_channel::bounded::<()>(1);
        self.as_mut().rust_mut().waiting = Some(tx);
        io::spawn(async move {
            let end = async {
                ended.recv().await.ok();
                Ok(())
            };
            if let Err(e) = futures_lite::future::or(end, wake_touches(path, qt)).await {
                log::warn("back_screen", format_args!("its touch: {e}"));
            }
        });
    }

    fn hide(&self) {
        self.order(Order::Hide);
    }

    fn set_brightness(&self, level: i32) {
        self.order(Order::Brightness(
            u8::try_from(level.clamp(1, 255)).unwrap_or(u8::MAX),
        ));
    }
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use evdev::{AbsoluteAxisCode, EventType, InputEvent};

    use super::{device, finger, frame, touch_action, write_line, Error, ErrorKind, SessionGate};
    use std::process::{Command, Stdio};

    #[test]
    fn a_finger_comes_and_goes() {
        let event = |code: AbsoluteAxisCode, value| {
            finger(&InputEvent::new(EventType::ABSOLUTE.0, code.0, value).destructure())
        };
        assert_eq!(event(AbsoluteAxisCode::ABS_MT_TRACKING_ID, 0), Some(true));
        assert_eq!(event(AbsoluteAxisCode::ABS_MT_TRACKING_ID, 7), Some(true));
        assert_eq!(event(AbsoluteAxisCode::ABS_MT_TRACKING_ID, -1), Some(false));
        assert_eq!(event(AbsoluteAxisCode::ABS_MT_POSITION_X, 7), None);
    }

    #[test]
    fn dead_rear_child_cannot_signal_kill_the_shell() -> std::io::Result<()> {
        let mut child = Command::new("sh")
            .args(["-c", "exit 0"])
            .stdin(Stdio::piped())
            .spawn()?;
        let stdin = child
            .stdin
            .take()
            .ok_or_else(|| Error::other("no test pipe"))?;
        assert!(child.wait()?.success());
        assert_eq!(
            write_line(&stdin, b"{}\n").err().map(|e| e.kind()),
            Some(ErrorKind::BrokenPipe)
        );
        Ok(())
    }

    #[test]
    fn rear_frame_is_atomic_and_actions_are_allowlisted() {
        assert_eq!(frame("{}").ok().as_deref(), Some(b"{}\n".as_slice()));
        assert!(frame(&"x".repeat(libc::PIPE_BUF)).is_err());
        assert!(frame("one\ntwo").is_err());
        assert!(touch_action("tap"));
        assert!(touch_action("next"));
        assert!(!touch_action("home"));
        assert!(!touch_action("key_E"));
    }

    #[test]
    fn failed_renderer_cannot_restart_within_session() {
        let mut cycle = SessionGate::default();
        assert!(cycle.may_show());
        cycle.fail();
        assert!(!cycle.may_show());
        cycle.fail();
        assert!(!cycle.may_show());
        assert!(SessionGate::default().may_show());
    }

    #[test]
    fn the_device_is_the_configurations() {
        assert_eq!(
            device(r#"{"device":"/dev/dri/back","outputs":[]}"#),
            Some(PathBuf::from("/dev/dri/back"))
        );
        assert_eq!(device(r#"{"outputs":[]}"#), None);
        assert_eq!(device("device"), None);
    }
}
