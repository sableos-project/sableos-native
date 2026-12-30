//! `medialibrary.db`: the photos and videos under Pictures and DCIM, by
//! album (the folder they are in), with a thumbnail for each.

use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::UNIX_EPOCH;

use image::imageops::FilterType;
use image::{DynamicImage, ImageDecoder, ImageReader};
use rusqlite::{params, Connection, OptionalExtension};
use zbus::Variant as Value;

pub type Row = std::collections::HashMap<&'static str, Value<'static>>;

static THUMB_SEQUENCE: AtomicU64 = AtomicU64::new(0);

const PHOTOS: &[&str] = &["jpg", "jpeg", "png", "gif", "bmp", "webp", "heic", "heif"];
const VIDEOS: &[&str] = &["mp4", "mov", "avi", "mkv", "webm", "m4v", "3gp"];

fn kind(path: &Path) -> Option<&'static str> {
    let ext = path.extension()?.to_str()?.to_ascii_lowercase();
    if PHOTOS.contains(&ext.as_str()) {
        Some("photo")
    } else if VIDEOS.contains(&ext.as_str()) {
        Some("video")
    } else {
        None
    }
}

pub fn is_media_path(path: &Path) -> bool {
    kind(path).is_some()
}

fn album(path: &Path) -> String {
    match path
        .parent()
        .and_then(Path::file_name)
        .and_then(|n| n.to_str())
    {
        None | Some("" | "Pictures" | "DCIM") => "Camera Roll".to_owned(),
        Some(name) => name.to_owned(),
    }
}

fn url(path: &str) -> String {
    if path.is_empty() {
        String::new()
    } else {
        format!("file://{path}")
    }
}

/// A file found by a scan.
#[derive(Clone)]
pub struct Found {
    path: String,
    kind: &'static str,
    timestamp: i64,
}

impl Found {
    pub fn path(&self) -> &str {
        &self.path
    }

    pub fn timestamp(&self) -> i64 {
        self.timestamp
    }

    fn from_path(path: &Path) -> Option<Self> {
        let kind = kind(path)?;
        let metadata = fs::symlink_metadata(path).ok()?;
        if !metadata.is_file() || metadata.len() == 0 {
            return None;
        }
        let modified = metadata.modified().ok()?.duration_since(UNIX_EPOCH).ok()?;
        Some(Self {
            path: path.to_str()?.to_owned(),
            kind,
            timestamp: i64::try_from(modified.as_millis()).ok()?,
        })
    }
}

/// The media files under `roots`.
pub fn walk(roots: &[PathBuf]) -> Vec<Found> {
    roots
        .iter()
        .flat_map(|root| walkdir::WalkDir::new(root).into_iter().flatten())
        .filter(|e| e.file_type().is_file())
        .filter_map(|e| Found::from_path(e.path()))
        .collect()
}

/// The camera's poster is in its own sandbox cache, not the gallery's.
/// Reuse only a fresh, regular JPEG for a camera-generated capture. Copy
/// it into the media cache so Gallery never needs access to Camera's cache.
fn camera_poster(source: &Path, pictures: &Path, cache: &Path) -> Option<PathBuf> {
    if source.parent()? != pictures.join("Marathon").as_path() {
        return None;
    }
    let stem = source.file_stem()?.to_str()?;
    let id = stem.strip_prefix("VID_")?;
    if id.is_empty()
        || !id.bytes().all(|c| c.is_ascii_digit())
        || source.extension()?.to_str()? != "mp4"
    {
        return None;
    }
    let poster = cache
        .join("marathon-apps/camera/posters")
        .join(format!("{stem}.jpg"));
    // Pool spares use a shared system-app cache. Fall back to this only
    // for a known Camera capture, and still enforce freshness and size.
    let poster = if poster.is_file() {
        poster
    } else {
        cache
            .join("marathon-apps/.spare/posters")
            .join(format!("{stem}.jpg"))
    };
    let metadata = fs::symlink_metadata(&poster).ok()?;
    if !metadata.is_file()
        || metadata.len() == 0
        || metadata.modified().ok()? < fs::metadata(source).ok()?.modified().ok()?
    {
        return None;
    }
    // The poster is generated at 512px by Camera; do not decode an arbitrary
    // large replacement file in the media service.
    if metadata.len() > 2 * 1024 * 1024 {
        return None;
    }
    let (width, height) = image::image_dimensions(&poster).ok()?;
    (width > 0 && height > 0 && width <= 512 && height <= 512).then_some(poster)
}

/// Where `source`'s thumbnail is kept: by a hash of its path.
fn thumb_path(source: &str, dir: &Path, size: u32, ext: &str) -> PathBuf {
    let hash = source.bytes().fold(0xcbf2_9ce4_8422_2325_u64, |h, b| {
        (h ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3)
    });
    dir.join(format!("{hash:016x}_thumb_v3_{size}.{ext}"))
}

/// A picture scaled to fit `size`, as PNG for PNGs and screenshots, else
/// JPEG.
pub fn thumbnail(source: &str, dir: &Path, size: u32) -> Option<String> {
    let path = Path::new(source);
    let png = path
        .extension()
        .is_some_and(|e| e.eq_ignore_ascii_case("png"))
        || source.to_lowercase().contains("/screenshots/")
        || path
            .file_stem()
            .is_some_and(|s| s.to_string_lossy().to_lowercase().contains("screenshot"));
    let thumb = thumb_path(source, dir, size, if png { "png" } else { "jpg" });
    if fs::metadata(&thumb).is_ok_and(|m| m.len() > 0) {
        return Some(thumb.to_string_lossy().into_owned());
    }
    let mut decoder = ImageReader::open(path)
        .ok()?
        .with_guessed_format()
        .ok()?
        .into_decoder()
        .ok()?;
    let orientation = decoder.orientation().ok()?;
    let mut image = DynamicImage::from_decoder(decoder).ok()?;
    image.apply_orientation(orientation);
    let image = image.resize(size, size, FilterType::Triangle);
    fs::create_dir_all(dir).ok()?;
    let temp = thumb.with_extension(format!(
        "{}.{}.tmp",
        std::process::id(),
        THUMB_SEQUENCE.fetch_add(1, Ordering::Relaxed)
    ));
    let saved = if png {
        image.save_with_format(&temp, image::ImageFormat::Png)
    } else {
        let mut file = fs::File::create(&temp).ok()?;
        DynamicImage::ImageRgb8(image.to_rgb8()).write_with_encoder(
            image::codecs::jpeg::JpegEncoder::new_with_quality(&mut file, 92),
        )
    };
    if saved.is_ok() && fs::rename(&temp, &thumb).is_ok() {
        Some(thumb.to_string_lossy().into_owned())
    } else {
        fs::remove_file(&temp).ok();
        None
    }
}

/// Prefer the saved camera poster; imported videos use a bounded-thread
/// ffmpeg extraction. Publish only a complete image, never a partial file.
pub fn video_thumbnail(source: &str, dir: &Path, size: u32) -> Option<String> {
    let thumb = thumb_path(source, dir, size, "jpg");
    let made = || fs::metadata(&thumb).is_ok_and(|m| m.len() > 0);
    if made() {
        return Some(thumb.to_string_lossy().into_owned());
    }
    fs::create_dir_all(dir).ok()?;
    let temporary = thumb.with_extension("pending.jpg");
    let pictures = dirs::picture_dir().or_else(|| dirs::home_dir().map(|h| h.join("Pictures")));
    let cache = dirs::cache_dir().or_else(|| dirs::home_dir().map(|h| h.join(".cache")));
    if let (Some(pictures), Some(cache)) = (pictures, cache) {
        if let Some(poster) = camera_poster(Path::new(source), &pictures, &cache) {
            if fs::copy(poster, &temporary).is_ok() && fs::rename(&temporary, &thumb).is_ok() {
                return Some(thumb.to_string_lossy().into_owned());
            }
        }
    }
    let scale = format!("scale={size}:{size}:force_original_aspect_ratio=decrease");
    for seek in ["1", "0"] {
        let ran = Command::new("timeout")
            .args(["15", "ffmpeg"])
            .args([
                "-nostdin",
                "-loglevel",
                "error",
                "-y",
                "-threads",
                "1",
                "-ss",
                seek,
                "-i",
                source,
                "-filter_threads",
                "1",
            ])
            .args([
                "-frames:v",
                "1",
                "-vf",
                &scale,
                "-threads",
                "1",
                "-q:v",
                "3",
                "-update",
                "1",
            ])
            .arg(&temporary)
            .stdin(Stdio::null())
            .status()
            .is_ok_and(|s| s.success());
        if ran
            && fs::metadata(&temporary).is_ok_and(|m| m.len() > 0)
            && fs::rename(&temporary, &thumb).is_ok()
        {
            break;
        }
        fs::remove_file(&temporary).ok();
    }
    fs::remove_file(&temporary).ok();
    made().then(|| thumb.to_string_lossy().into_owned())
}

/// Image processing is intentionally outside the library lock.
pub struct Completion {
    width: u32,
    height: u32,
    thumb: String,
}

pub fn complete_media(f: &Found, dir: &Path, size: u32) -> Completion {
    let (width, height) = if f.kind == "photo" {
        image::image_dimensions(&f.path).unwrap_or_default()
    } else {
        (0, 0)
    };
    let thumb = if f.kind == "photo" {
        thumbnail(&f.path, dir, size)
    } else {
        video_thumbnail(&f.path, dir, size)
    }
    .unwrap_or_default();
    Completion {
        width,
        height,
        thumb,
    }
}

pub struct Library {
    db: Connection,
    pub thumbnails: PathBuf,
    pub size: u32,
}

impl Library {
    pub fn open(db: &Path, thumbnails: PathBuf, size: u32) -> rusqlite::Result<Self> {
        if let Some(dir) = db.parent() {
            fs::create_dir_all(dir).ok();
        }
        let db = Connection::open(db)?;
        db.execute_batch(
            "PRAGMA journal_mode = WAL;
             CREATE TABLE IF NOT EXISTS media (id INTEGER PRIMARY KEY AUTOINCREMENT,
                 path TEXT NOT NULL UNIQUE, type TEXT NOT NULL, album TEXT, timestamp INTEGER NOT NULL,
                 width INTEGER DEFAULT 0, height INTEGER DEFAULT 0, thumbnail_path TEXT);",
        )?;
        Ok(Self {
            db,
            thumbnails,
            size,
        })
    }

    /// The files a scan found that the library does not have, and the
    /// ones without a thumbnail; files gone since are dropped.
    pub fn reconcile(&self, found: Vec<Found>) -> rusqlite::Result<Vec<Found>> {
        let known: HashSet<String> = self
            .db
            .prepare("SELECT path FROM media")?
            .query_map([], |r| r.get(0))?
            .collect::<rusqlite::Result<_>>()?;
        let present: HashSet<&str> = found.iter().map(|f| f.path.as_str()).collect();
        for gone in known.iter().filter(|p| !present.contains(p.as_str())) {
            self.db
                .execute("DELETE FROM media WHERE path = ?", [gone])?;
        }
        let unthumbed: HashSet<String> = self
            .db
            .prepare("SELECT path FROM media WHERE IFNULL(thumbnail_path, '') = ''")?
            .query_map([], |r| r.get(0))?
            .collect::<rusqlite::Result<_>>()?;
        Ok(found
            .into_iter()
            .filter(|f| !known.contains(&f.path) || unthumbed.contains(&f.path))
            .collect())
    }

    /// Reconcile only finalized media paths from the watcher. Do not
    /// remove anything on an inaccessible or still-being-written path.
    pub fn reconcile_paths(&self, paths: Vec<PathBuf>) -> rusqlite::Result<Vec<Found>> {
        let mut todo = Vec::new();
        for path in paths {
            if let Some(f) = Found::from_path(&path) {
                let known: Option<String> = self
                    .db
                    .query_row(
                        "SELECT IFNULL(thumbnail_path, '') FROM media WHERE path = ?",
                        [&f.path],
                        |r| r.get(0),
                    )
                    .optional()?;
                if known.is_none_or(|thumb| thumb.is_empty()) {
                    todo.push(f);
                }
            } else if kind(&path).is_some()
                && fs::symlink_metadata(&path)
                    .is_err_and(|e| e.kind() == std::io::ErrorKind::NotFound)
            {
                self.db.execute(
                    "DELETE FROM media WHERE path = ?",
                    params![path.to_string_lossy().into_owned()],
                )?;
            }
        }
        Ok(todo)
    }

    /// Publish a row before decoding, so an unthumbed item is selectable.
    pub fn index(&self, f: &Found) -> rusqlite::Result<bool> {
        let added = self.db.execute(
            "INSERT OR IGNORE INTO media (path, type, album, timestamp, width, height, thumbnail_path) VALUES (?, ?, ?, ?, 0, 0, '')",
            params![f.path, f.kind, album(Path::new(&f.path)), f.timestamp],
        )? > 0;
        if !added {
            // A full scan may have seen this path before its writer closed.
            self.db.execute(
                "UPDATE media SET timestamp = ? WHERE path = ? AND IFNULL(thumbnail_path, '') = ''",
                params![f.timestamp, f.path],
            )?;
        }
        Ok(added)
    }

    /// Only update the existing row. A delete during a thumbnail job must
    /// never resurrect the removed media.
    pub fn complete(&self, f: &Found, result: &Completion) -> rusqlite::Result<bool> {
        Ok(self.db.execute(
            "UPDATE media SET width = ?, height = ?, thumbnail_path = ? WHERE path = ? AND timestamp = ?",
            params![result.width, result.height, result.thumb, f.path, f.timestamp],
        )? > 0)
    }

    pub fn albums(&self) -> rusqlite::Result<Vec<Row>> {
        let mut query = self.db.prepare(
            "SELECT album, COUNT(*), MIN(path), MAX(timestamp) AS last FROM media WHERE type = 'photo'
             GROUP BY album ORDER BY last DESC",
        )?;
        let rows = query.query_map([], |r| {
            let id: String = r.get::<_, Option<String>>(0)?.unwrap_or_default();
            Ok(Row::from([
                (
                    "name",
                    Value::from(if id.is_empty() {
                        "All Photos".to_owned()
                    } else {
                        id.clone()
                    }),
                ),
                ("id", Value::from(id)),
                ("photoCount", Value::from(r.get::<_, i32>(1)?)),
                ("coverPath", Value::from(r.get::<_, String>(2)?)),
                ("lastModified", Value::from(r.get::<_, i64>(3)?)),
            ]))
        })?;
        rows.collect()
    }

    pub fn count(&self, kind: &str) -> i32 {
        self.db
            .query_row("SELECT COUNT(*) FROM media WHERE type = ?", [kind], |r| {
                r.get(0)
            })
            .unwrap_or_default()
    }

    /// Photos (of `album`, or all with their album) or videos, newest first.
    pub fn items(&self, kind: &str, album: Option<&str>) -> rusqlite::Result<Vec<Row>> {
        let mut query = self.db.prepare(
            "SELECT id, path, IFNULL(thumbnail_path, ''), width, height, timestamp, IFNULL(album, '') FROM media
             WHERE type = ?1 AND (?2 IS NULL OR album = ?2) ORDER BY timestamp DESC",
        )?;
        let rows = query.query_map(params![kind, album], |r| {
            let mut row = Row::from([
                ("id", Value::from(r.get::<_, i32>(0)?)),
                ("path", Value::from(url(&r.get::<_, String>(1)?))),
                ("thumbnailPath", Value::from(url(&r.get::<_, String>(2)?))),
                ("timestamp", Value::from(r.get::<_, i64>(5)?)),
            ]);
            if kind == "photo" {
                row.insert("width", Value::from(r.get::<_, i32>(3)?));
                row.insert("height", Value::from(r.get::<_, i32>(4)?));
                if album.is_none() {
                    row.insert("album", Value::from(r.get::<_, String>(6)?));
                }
            }
            Ok(row)
        })?;
        rows.collect()
    }

    /// Deletes the file, its thumbnail and its row.
    pub fn delete(&self, id: i32) -> rusqlite::Result<bool> {
        let found: Option<(String, Option<String>)> = self
            .db
            .query_row(
                "SELECT path, thumbnail_path FROM media WHERE id = ?",
                [id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()?;
        let Some((path, thumb)) = found else {
            return Ok(false);
        };
        fs::remove_file(path).ok();
        if let Some(thumb) = thumb.filter(|t| !t.is_empty()) {
            fs::remove_file(thumb).ok();
        }
        Ok(self.db.execute("DELETE FROM media WHERE id = ?", [id])? > 0)
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    #[test]
    fn a_scan_finds_albums_thumbnails_and_what_went() {
        let dir = tempfile::tempdir().unwrap();
        let pictures = dir.path().join("Pictures");
        fs::create_dir_all(pictures.join("Trip")).unwrap();
        image::RgbImage::new(1200, 800)
            .save(pictures.join("a.jpg"))
            .unwrap();
        image::RgbImage::new(64, 64)
            .save(pictures.join("Trip/b.png"))
            .unwrap();
        fs::write(pictures.join("Trip/notes.txt"), "x").unwrap();
        let lib =
            Library::open(&dir.path().join("media.db"), dir.path().join("thumbs"), 256).unwrap();
        let new = lib
            .reconcile(walk(std::slice::from_ref(&pictures)))
            .unwrap();
        assert_eq!(new.len(), 2);
        for f in &new {
            assert!(lib.index(f).unwrap());
            let result = complete_media(f, &lib.thumbnails, lib.size);
            assert!(lib.complete(f, &result).unwrap());
        }
        let albums: Vec<String> = lib
            .albums()
            .unwrap()
            .iter()
            .map(|a| String::try_from(a["id"].try_clone().unwrap()).unwrap())
            .collect();
        assert_eq!(albums.len(), 2);
        assert!(albums.contains(&"Camera Roll".to_owned()) && albums.contains(&"Trip".to_owned()));
        let roll = lib.items("photo", Some("Camera Roll")).unwrap();
        assert_eq!(roll[0]["width"], Value::from(1200));
        let thumb = String::try_from(roll[0]["thumbnailPath"].try_clone().unwrap()).unwrap();
        assert!(
            thumb.starts_with("file://")
                && Path::new(&thumb).extension().is_some_and(|e| e == "jpg")
        );
        assert_eq!(
            image::image_dimensions(thumb.trim_start_matches("file://")).unwrap(),
            (256, 171)
        );
        assert_eq!(
            lib.reconcile(walk(std::slice::from_ref(&pictures)))
                .unwrap()
                .len(),
            0
        );
        fs::remove_file(pictures.join("a.jpg")).unwrap();
        lib.reconcile(walk(&[pictures])).unwrap();
        assert_eq!(lib.count("photo"), 1);
    }
    #[test]
    fn finalized_capture_is_indexed_before_thumbnail_and_delete_is_not_undone() {
        let dir = tempfile::tempdir().unwrap();
        let pictures = dir.path().join("Pictures/Marathon");
        fs::create_dir_all(&pictures).unwrap();
        let video = pictures.join("VID_123.mp4");
        fs::write(&video, b"test media").unwrap();
        let lib =
            Library::open(&dir.path().join("media.db"), dir.path().join("thumbs"), 256).unwrap();
        let new = lib.reconcile_paths(vec![video.clone()]).unwrap();
        assert_eq!(new.len(), 1);
        assert!(lib.index(&new[0]).unwrap());
        assert_eq!(lib.count("video"), 1);
        let rows = lib.items("video", None).unwrap();
        assert_eq!(rows[0]["thumbnailPath"], Value::from(String::new()));
        fs::remove_file(&video).unwrap();
        assert!(lib.reconcile_paths(vec![video]).unwrap().is_empty());
        assert_eq!(lib.count("video"), 0);
        let result = Completion {
            width: 0,
            height: 0,
            thumb: "poster.jpg".to_owned(),
        };
        assert!(!lib.complete(&new[0], &result).unwrap());
        assert_eq!(lib.count("video"), 0);
    }

    #[test]
    fn camera_poster_is_scoped_to_camera_captures() {
        let dir = tempfile::tempdir().unwrap();
        let pictures = dir.path().join("Pictures");
        let cache = dir.path().join("cache");
        let capture = pictures.join("Marathon/VID_123.mp4");
        let poster = cache.join("marathon-apps/camera/posters/VID_123.jpg");
        fs::create_dir_all(capture.parent().unwrap()).unwrap();
        fs::create_dir_all(poster.parent().unwrap()).unwrap();
        fs::write(&capture, b"test media").unwrap();
        image::RgbImage::new(64, 64).save(&poster).unwrap();
        assert_eq!(camera_poster(&capture, &pictures, &cache), Some(poster));
        assert!(camera_poster(&pictures.join("VID_123.mp4"), &pictures, &cache).is_none());
        assert!(camera_poster(
            &pictures.join("Marathon/VID_example.mp4"),
            &pictures,
            &cache
        )
        .is_none());
    }
}
