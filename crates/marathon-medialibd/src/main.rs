//! Marathon's photo and video library: `org.marathonos.MediaLibrary` on the
//! session bus, serving `MediaLibrary1` where the shell served it. Scans
//! and thumbnails run off the bus's thread; Pictures is watched for new
//! files. The shell admits each caller (`Permissions1.Admit`).

mod library;

use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::process::ExitCode;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use async_io::Timer;
use marathon_rt::daemon::{admit, shell_cache, shell_data, Shared};
use marathon_rt::{io, log};
use zbus::message::Header;
use zbus::object_server::SignalEmitter;
use zbus::{fdo, interface, Connection};
use zbus::{ObjectPath, Variant as Value};

use library::Library;

const BUS_NAME: &str = "org.marathonos.MediaLibrary";
const PATH: &str = "/org/marathonos/Shell/MediaLibrary";

#[derive(Default)]
struct Progress {
    scanning: bool,
    percent: i32,
    pending: Option<ScanRequest>,
}

#[derive(Debug)]
enum ScanRequest {
    Full,
    Paths(HashSet<PathBuf>),
}

impl ScanRequest {
    fn merge(self, other: Self) -> Self {
        match (self, other) {
            (Self::Paths(mut a), Self::Paths(b)) => {
                a.extend(b);
                if a.len() > 512 {
                    Self::Full
                } else {
                    Self::Paths(a)
                }
            }
            _ => Self::Full,
        }
    }
}

#[derive(Clone)]
struct Core {
    bus: Connection,
    library: Shared<Library>,
    progress: Shared<Progress>,
}

fn pictures() -> Option<PathBuf> {
    dirs::picture_dir().or_else(|| dirs::home_dir().map(|h| h.join("Pictures")))
}

fn roots() -> Vec<PathBuf> {
    let mut roots: Vec<PathBuf> = pictures().into_iter().collect();
    for dir in &roots {
        std::fs::create_dir_all(dir).ok();
    }
    roots.extend(
        dirs::home_dir()
            .map(|h| h.join("DCIM"))
            .filter(|d| d.is_dir()),
    );
    roots
}

impl Core {
    fn emitter(&self) -> SignalEmitter<'static> {
        SignalEmitter::from_parts(
            self.bus.clone(),
            ObjectPath::from_static_str_unchecked(PATH),
        )
    }

    async fn show(&self, scanning: Option<bool>, percent: i32) {
        self.progress
            .with(move |p| {
                p.scanning = scanning.unwrap_or(p.scanning);
                p.percent = percent;
            })
            .await;
        let e = self.emitter();
        if let Some(scanning) = scanning {
            MediaLibrary::scanning_changed(&e, scanning).await.ok();
        }
        MediaLibrary::scan_progress_changed(&e, percent).await.ok();
    }

    /// Coalesce requests arriving during a scan instead of dropping them.
    async fn scan(&self, request: ScanRequest) {
        let Some(mut request) = self
            .progress
            .with(move |p| {
                if p.scanning {
                    p.pending = Some(match p.pending.take() {
                        Some(previous) => previous.merge(request),
                        None => request,
                    });
                    None
                } else {
                    p.scanning = true;
                    Some(request)
                }
            })
            .await
        else {
            return;
        };
        self.show(Some(true), 0).await;
        loop {
            self.scan_once(request).await;
            let next = self
                .progress
                .with(|p| {
                    let next = p.pending.take();
                    if next.is_none() {
                        p.scanning = false;
                        p.percent = 100;
                    }
                    next
                })
                .await;
            match next {
                Some(pending) => request = pending,
                None => break,
            }
        }
        let e = self.emitter();
        MediaLibrary::scanning_changed(&e, false).await.ok();
        MediaLibrary::scan_progress_changed(&e, 100).await.ok();
    }

    async fn scan_once(&self, request: ScanRequest) {
        let todo = match request {
            ScanRequest::Full => {
                let found = blocking::unblock(|| library::walk(&roots())).await;
                self.library.with(move |l| l.reconcile(found)).await
            }
            ScanRequest::Paths(paths) => {
                self.library
                    .with(move |l| l.reconcile_paths(paths.into_iter().collect()))
                    .await
            }
        }
        .unwrap_or_else(|e| {
            log::warn("MediaLibrary", format_args!("cannot read the library: {e}"));
            Vec::new()
        });
        // Newest captures first, particularly when restoring a large library.
        let mut todo = todo;
        todo.sort_by_key(|f| std::cmp::Reverse(f.timestamp()));
        let e = self.emitter();
        let total = todo.len();
        // Index the complete batch before any thumbnail work. Publish one
        // library change immediately, even if all thumbnails are pending.
        for file in &todo {
            let path = (*file).clone();
            match self.library.with(move |l| l.index(&path)).await {
                Ok(true) => {
                    MediaLibrary::new_media_added(&e, file.path()).await.ok();
                }
                Ok(false) => {}
                Err(err) => log::warn("MediaLibrary", format_args!("cannot index media: {err}")),
            }
        }
        MediaLibrary::albums_changed(&e).await.ok();
        MediaLibrary::library_changed(&e).await.ok();
        let (dir, size) = self.library.with(|l| (l.thumbnails.clone(), l.size)).await;
        for (done, file) in todo.into_iter().enumerate() {
            let source = file.clone();
            let dir = dir.clone();
            // The Shared<Library> lock is not held during decode or FFmpeg.
            let completion =
                blocking::unblock(move || library::complete_media(&source, &dir, size)).await;
            if let Err(err) = self
                .library
                .with(move |l| l.complete(&file, &completion))
                .await
            {
                log::warn("MediaLibrary", format_args!("cannot complete media: {err}"));
            }
            // Update recent thumbnails quickly, then batch older ones.
            if done == 0 || done % 8 == 7 || done + 1 == total {
                MediaLibrary::library_changed(&e).await.ok();
                self.show(None, i32::try_from((done + 1) * 100 / total).unwrap_or(100))
                    .await;
            }
            // Only one background thumbnail at a time; let the phone breathe.
            Timer::after(Duration::from_millis(50)).await;
            // New captures get priority over an older thumbnail backlog.
            if done + 1 < total
                && self
                    .progress
                    .with(|p| {
                        if p.pending.is_some() {
                            p.pending = Some(ScanRequest::Full);
                            true
                        } else {
                            false
                        }
                    })
                    .await
            {
                break;
            }
        }
        let (photos, videos) = self
            .library
            .with(|l| (l.count("photo"), l.count("video")))
            .await;
        MediaLibrary::albums_changed(&e).await.ok();
        MediaLibrary::scan_complete(&e, photos, videos).await.ok();
        MediaLibrary::library_changed(&e).await.ok();
    }
}

struct MediaLibrary(Core);

impl MediaLibrary {
    async fn admit(&self, h: &Header<'_>) -> fdo::Result<()> {
        admit(&self.0.bus, h, "MediaLibrary", &["storage"]).await
    }

    async fn rows(
        &self,
        h: &Header<'_>,
        kind: &'static str,
        album: Option<String>,
    ) -> fdo::Result<Vec<Value<'static>>> {
        self.admit(h).await?;
        let rows = self
            .0
            .library
            .with(move |l| l.items(kind, album.as_deref()))
            .await
            .map_err(|e| fdo::Error::Failed(e.to_string()))?;
        Ok(rows.into_iter().map(Value::from).collect())
    }

    fn start_scan(&self) {
        let core = self.0.clone();
        io::spawn(async move { core.scan(ScanRequest::Full).await });
    }
}

#[interface(name = "org.marathonos.Shell.MediaLibrary1")]
impl MediaLibrary {
    async fn albums(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<Vec<Value<'static>>> {
        self.admit(&h).await?;
        let rows = self
            .0
            .library
            .with(|l| l.albums())
            .await
            .map_err(|e| fdo::Error::Failed(e.to_string()))?;
        Ok(rows.into_iter().map(Value::from).collect())
    }

    async fn is_scanning(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<bool> {
        self.admit(&h).await?;
        Ok(self.0.progress.with(|p| p.scanning).await)
    }

    async fn scan_progress(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<i32> {
        self.admit(&h).await?;
        Ok(self.0.progress.with(|p| p.percent).await)
    }

    async fn photo_count(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<i32> {
        self.admit(&h).await?;
        Ok(self.0.library.with(|l| l.count("photo")).await)
    }

    async fn video_count(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<i32> {
        self.admit(&h).await?;
        Ok(self.0.library.with(|l| l.count("video")).await)
    }

    async fn scan_library(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        self.admit(&h).await?;
        self.start_scan();
        Ok(())
    }

    async fn scan_library_async(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        self.admit(&h).await?;
        self.start_scan();
        Ok(())
    }

    async fn get_photos(
        &self,
        #[zbus(header)] h: Header<'_>,
        album_id: String,
    ) -> fdo::Result<Vec<Value<'static>>> {
        self.rows(&h, "photo", Some(album_id)).await
    }

    async fn get_all_photos(
        &self,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<Vec<Value<'static>>> {
        self.rows(&h, "photo", None).await
    }

    async fn get_videos(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<Vec<Value<'static>>> {
        self.rows(&h, "video", None).await
    }

    async fn generate_thumbnail(
        &self,
        #[zbus(header)] h: Header<'_>,
        file_path: String,
    ) -> fdo::Result<String> {
        self.admit(&h).await?;
        let path = file_path
            .strip_prefix("file://")
            .unwrap_or(&file_path)
            .to_owned();
        let (dir, size) = self
            .0
            .library
            .with(|l| (l.thumbnails.clone(), l.size))
            .await;
        Ok(
            blocking::unblock(move || library::thumbnail(&path, &dir, size))
                .await
                .unwrap_or_default(),
        )
    }

    async fn delete_media(&self, #[zbus(header)] h: Header<'_>, media_id: i32) -> fdo::Result<()> {
        self.admit(&h).await?;
        if self
            .0
            .library
            .with(move |l| l.delete(media_id))
            .await
            .map_err(|e| fdo::Error::Failed(e.to_string()))?
        {
            let e = self.0.emitter();
            Self::albums_changed(&e).await?;
            Self::library_changed(&e).await?;
        }
        Ok(())
    }

    #[zbus(signal)]
    async fn albums_changed(e: &SignalEmitter<'_>) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn scanning_changed(e: &SignalEmitter<'_>, scanning: bool) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn scan_complete(
        e: &SignalEmitter<'_>,
        photo_count: i32,
        video_count: i32,
    ) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn new_media_added(e: &SignalEmitter<'_>, path: &str) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn library_changed(e: &SignalEmitter<'_>) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn scan_progress_changed(e: &SignalEmitter<'_>, progress: i32) -> zbus::Result<()>;
}

/// Register every existing media subdirectory, without following symlinks.
fn media_watches(
    inotify: &mut inotify::Inotify,
) -> std::io::Result<HashMap<inotify::WatchDescriptor, PathBuf>> {
    use inotify::WatchMask;
    let mask = WatchMask::CREATE
        | WatchMask::DELETE
        | WatchMask::MOVED_FROM
        | WatchMask::MOVED_TO
        | WatchMask::CLOSE_WRITE
        | WatchMask::DELETE_SELF
        | WatchMask::MOVE_SELF
        | WatchMask::ONLYDIR
        | WatchMask::DONT_FOLLOW;
    let mut watched = HashMap::new();
    for root in roots() {
        for dir in walkdir::WalkDir::new(root)
            .into_iter()
            .flatten()
            .filter(|e| e.file_type().is_dir())
        {
            let wd = inotify.watches().add(dir.path(), mask)?;
            watched.insert(wd, dir.into_path());
        }
    }
    Ok(watched)
}

/// Watch finalized media writes, moves and deletes. Normal captures only
/// touch their own database rows. Directory changes and overflow recover
/// with a full scan and a fresh watch tree.
fn follow(
    tx: &async_channel::Sender<()>,
    pending: &Mutex<Option<ScanRequest>>,
) -> std::io::Result<()> {
    use inotify::{EventMask, Inotify};
    let mut inotify = Inotify::init()?;
    let mut watched = media_watches(&mut inotify)?;
    let mut buffer = [0; 4096];
    loop {
        let mut full = false;
        let mut paths = HashSet::new();
        for event in inotify.read_events_blocking(&mut buffer)? {
            if event
                .mask
                .intersects(EventMask::Q_OVERFLOW | EventMask::DELETE_SELF | EventMask::MOVE_SELF)
                || (event.mask.contains(EventMask::ISDIR)
                    && event.mask.intersects(
                        EventMask::CREATE
                            | EventMask::DELETE
                            | EventMask::MOVED_FROM
                            | EventMask::MOVED_TO,
                    ))
            {
                full = true;
            } else if event.mask.intersects(
                EventMask::CLOSE_WRITE
                    | EventMask::MOVED_TO
                    | EventMask::MOVED_FROM
                    | EventMask::DELETE,
            ) {
                if let (Some(dir), Some(name)) = (watched.get(&event.wd), event.name) {
                    let path = dir.join(name);
                    if library::is_media_path(&path) {
                        paths.insert(path);
                    }
                }
            }
        }
        if full {
            inotify = Inotify::init()?;
            watched = media_watches(&mut inotify)?;
        }
        let request = if full {
            ScanRequest::Full
        } else if paths.is_empty() {
            continue;
        } else {
            ScanRequest::Paths(paths)
        };
        if let Ok(mut queued) = pending.lock() {
            *queued = Some(match queued.take() {
                Some(previous) => previous.merge(request),
                None => request,
            });
        }
        // One wake signal suffices; paths are merged in the mailbox, so
        // a full signal channel cannot lose a file event.
        tx.try_send(()).ok();
    }
}

/// Coalesce file activity for a short, bounded time without polling.
async fn watch(core: Core) {
    let (tx, rx) = async_channel::bounded::<()>(1);
    let pending = Arc::new(Mutex::new(None::<ScanRequest>));
    let mailbox = Arc::clone(&pending);
    let watcher = std::thread::Builder::new()
        .name("pictures-watch".into())
        .spawn(move || {
            if let Err(e) = follow(&tx, &mailbox) {
                log::warn(
                    "MediaLibrary",
                    format_args!("stopped watching media folders: {e}"),
                );
            }
        });
    if let Err(e) = watcher {
        return log::warn(
            "MediaLibrary",
            format_args!("cannot watch media folders: {e}"),
        );
    }
    while rx.recv().await.is_ok() {
        // A fixed 350ms batch also lets Camera finish writing its poster.
        Timer::after(Duration::from_millis(350)).await;
        let request = pending.lock().ok().and_then(|mut p| p.take());
        if let Some(request) = request {
            let scan = core.clone();
            io::spawn(async move { scan.scan(request).await });
        }
    }
}

async fn run() -> Result<(), Box<dyn std::error::Error>> {
    let size = std::env::var("MARATHON_THUMBNAIL_SIZE")
        .ok()
        .and_then(|s| s.parse().ok())
        .filter(|s| *s > 0)
        .unwrap_or(768);
    let library = Library::open(
        &shell_data().join("marathon/medialibrary.db"),
        shell_cache().join("marathon/thumbnails"),
        size,
    )?;
    let bus = io::session_bus().await?;
    let core = Core {
        bus: bus.clone(),
        library: Shared::new(library),
        progress: Shared::new(Progress::default()),
    };
    bus.object_server()
        .at(PATH, MediaLibrary(core.clone()))
        .await?;
    bus.request_name(BUS_NAME).await?;
    watch(core).await;
    std::future::pending().await
}

fn main() -> ExitCode {
    match async_io::block_on(run()) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            log::warn("marathon-medialibd", e);
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pending_paths_coalesce_without_losing_a_capture() {
        let first = PathBuf::from("/pictures/Marathon/VID_1.mp4");
        let second = PathBuf::from("/pictures/Marathon/VID_2.mp4");
        let merged = ScanRequest::Paths(HashSet::from([first.clone()]))
            .merge(ScanRequest::Paths(HashSet::from([second.clone()])));
        assert!(
            matches!(merged, ScanRequest::Paths(paths) if paths == HashSet::from([first, second]))
        );
        assert!(matches!(
            ScanRequest::Paths(HashSet::new()).merge(ScanRequest::Full),
            ScanRequest::Full
        ));
    }
}
