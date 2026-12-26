//! `BackScreen`: the small screen some phones have on the back. The shell
//! says what is on it, and a process of its own (`--back-screen`,
//! shell/src/services/backscreen.cpp) draws it while it is lit: a line of
//! JSON on its stdin for each change, and a line on its stdout for each tap.
//! Its end turns the screen off.
//!
//! `MARATHON_BACK_SCREEN` names the KMS configuration of that screen for Qt's
//! linuxfb, `MARATHON_BACK_TOUCH` its touch; without the first there is none.

use std::io::{BufRead as _, BufReader, Write as _};
use std::os::unix::process::CommandExt as _;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{self, Receiver, Sender};
use std::time::{Duration, Instant};

use cxx_qt::{CxxQtThread, Threading};
use cxx_qt_lib::QString;

use crate::log;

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

        /// A touch: "tap", or a button's name.
        #[qsignal]
        fn touched(self: Pin<&mut BackScreen>, what: &QString);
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
}

struct Screen {
    /// For Qt's linuxfb.
    config: PathBuf,
    /// Its display device.
    card: PathBuf,
    touch: Option<PathBuf>,
}

impl Screen {
    fn find() -> Option<Self> {
        let config = PathBuf::from(std::env::var_os("MARATHON_BACK_SCREEN")?);
        let card = device(&std::fs::read_to_string(&config).ok()?)?;
        card.exists().then(|| Self {
            config,
            card,
            touch: std::env::var_os("MARATHON_BACK_TOUCH").map(PathBuf::from),
        })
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
        match self.touch.as_ref().filter(|t| t.exists()) {
            Some(touch) => command.env(
                "QT_QPA_GENERIC_PLUGINS",
                format!("evdevtouch:{}", touch.display()),
            ),
            None => command.env_remove("QT_QPA_GENERIC_PLUGINS"),
        };
        // The terminal's signals are the shell's.
        command.process_group(0);
        Some(command)
    }

    fn set_brightness(&self, level: u8) -> std::io::Result<()> {
        let card = std::fs::canonicalize(&self.card)?;
        let name = card.file_name().unwrap_or_default();
        let device = Path::new("/sys/class/drm").join(name).join("device");
        std::fs::write(device.join("brightness"), level.to_string())
    }
}

/// The "device" of a KMS configuration.
fn device(config: &str) -> Option<PathBuf> {
    let config: serde_json::Value = serde_json::from_str(config).ok()?;
    Some(PathBuf::from(config.get("device")?.as_str()?))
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
        let (state, touches) = pipes.ok_or_else(|| std::io::Error::other("no pipes"))?;
        let qt = qt.clone();
        std::thread::Builder::new()
            .name("back-touches".into())
            .spawn(move || {
                for what in BufReader::new(touches).lines().map_while(Result::ok) {
                    let told = qt.queue(move |obj| obj.touched(&QString::from(&what)));
                    if told.is_err() {
                        return;
                    }
                }
            })?;
        Ok(Self { child, state })
    }

    fn show(&mut self, state: &str) -> std::io::Result<()> {
        self.state.write_all(state.as_bytes())?;
        self.state.write_all(b"\n")?;
        self.state.flush()
    }

    /// It turns the screen off as it ends, which takes it a moment.
    fn stop(mut self) {
        drop(self.state);
        let end = Instant::now() + Duration::from_secs(3);
        while Instant::now() < end {
            if !matches!(self.child.try_wait(), Ok(None)) {
                return;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        log::warn("back_screen", "its drawer did not end");
        self.child.kill().ok();
        self.child.wait().ok();
    }
}

fn run(screen: &Screen, orders: &Receiver<Order>, qt: &CxxQtThread<BackScreen>) {
    let mut drawer: Option<Drawer> = None;
    while let Ok(order) = orders.recv() {
        match order {
            Order::Show(state) => {
                if let Some(ended) = drawer.take_if(|d| !matches!(d.child.try_wait(), Ok(None))) {
                    log::warn("back_screen", "its drawer ended by itself");
                    ended.stop();
                }
                let shown = match &mut drawer {
                    Some(drawer) => drawer.show(&state),
                    None => Drawer::start(screen, qt).and_then(|mut started| {
                        let shown = started.show(&state);
                        drawer = Some(started);
                        shown
                    }),
                };
                if let Err(e) = shown {
                    log::warn("back_screen", e);
                }
            }
            Order::Hide => {
                if let Some(drawer) = drawer.take() {
                    drawer.stop();
                }
            }
            Order::Brightness(level) => {
                if let Err(e) = screen.set_brightness(level) {
                    log::warn("back_screen", format_args!("brightness: {e}"));
                }
            }
        }
    }
}

impl cxx_qt::Initialize for BackScreen {
    fn initialize(mut self: Pin<&mut Self>) {
        use cxx_qt::CxxQtType as _;

        let Some(screen) = Screen::find() else {
            return;
        };
        let qt = self.qt_thread();
        let (tx, rx) = mpsc::channel();
        let thread = std::thread::Builder::new().name("back-screen".into());
        match thread.spawn(move || run(&screen, &rx, &qt)) {
            Ok(_) => {
                let mut rust = self.as_mut().rust_mut();
                rust.available = true;
                rust.orders = Some(tx);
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

    use super::device;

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
