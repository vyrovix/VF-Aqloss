use crate::TrackInfo;
use anyhow::Result;
use image::{ImageFormat, imageops::FilterType};
use lofty::prelude::{Accessor, AudioFile, ItemKey, TaggedFileExt};
use lru::LruCache;
use std::{
    ffi::OsStr,
    io::Cursor,
    num::NonZeroUsize,
    path::{Path, PathBuf},
    sync::Mutex,
};

// LRU cache
const CACHE_SIZE: usize = 128;
const THUMB_CACHE_MAX_BYTES: usize = 16 * 1024 * 1024;
const THUMB_SIZE: u32 = 300;

struct ThumbnailCache {
    entries: LruCache<String, Vec<u8>>,
    bytes: usize,
    max_entries: usize,
    max_bytes: usize,
}

impl ThumbnailCache {
    fn new(max_entries: usize, max_bytes: usize) -> Self {
        Self {
            entries: LruCache::new(NonZeroUsize::new(max_entries.max(1)).unwrap()),
            bytes: 0,
            max_entries: max_entries.max(1),
            max_bytes,
        }
    }

    fn get(&mut self, key: &str) -> Option<Vec<u8>> {
        self.entries.get(key).cloned()
    }

    fn put(&mut self, key: String, value: Vec<u8>) {
        if let Some(previous) = self.entries.pop(&key) {
            self.bytes = self.bytes.saturating_sub(previous.capacity());
        }

        let value_bytes = value.capacity();
        if value_bytes > self.max_bytes {
            return;
        }

        // LruCache evicts by entry count; explicitly evict from the same LRU
        // end until both the item-count and byte budgets can accommodate this
        // thumbnail.
        while self.entries.len() >= self.max_entries
            || self.bytes.saturating_add(value_bytes) > self.max_bytes
        {
            let Some((_, evicted)) = self.entries.pop_lru() else {
                break;
            };
            self.bytes = self.bytes.saturating_sub(evicted.capacity());
        }

        self.bytes = self.bytes.saturating_add(value_bytes);
        self.entries.put(key, value);
    }

    fn remove(&mut self, key: &str) {
        if let Some(removed) = self.entries.pop(key) {
            self.bytes = self.bytes.saturating_sub(removed.capacity());
        }
    }
}

const COVER_STEMS: &[&str] = &[
    "cover",
    "folder",
    "album",
    "albumart",
    "front",
    "albumartsmall",
];

const IMAGE_EXTS: &[&str] = &["jpg", "jpeg", "png", "webp", "bmp", "gif"];

static THUMB_CACHE: std::sync::OnceLock<Mutex<ThumbnailCache>> = std::sync::OnceLock::new();

// Cache the selected cover *path*, not its image bytes. A single cover can be
// several megabytes, so retaining 128 raw covers made memory usage depend on
// the size of every album image visited during a listening session.
static FOLDER_COVER_CACHE: std::sync::OnceLock<Mutex<LruCache<String, Option<PathBuf>>>> =
    std::sync::OnceLock::new();

fn thumb_cache() -> &'static Mutex<ThumbnailCache> {
    THUMB_CACHE.get_or_init(|| {
        Mutex::new(ThumbnailCache::new(CACHE_SIZE, THUMB_CACHE_MAX_BYTES))
    })
}

fn folder_cover_cache() -> &'static Mutex<LruCache<String, Option<PathBuf>>> {
    FOLDER_COVER_CACHE
        .get_or_init(|| Mutex::new(LruCache::new(NonZeroUsize::new(CACHE_SIZE).unwrap())))
}

pub fn read_track_info(path: &str) -> Result<TrackInfo> {
    let tagged = lofty::read_from_path(path)?;
    let props = tagged.properties();
    let tag = tagged.primary_tag();

    let title = tag.and_then(|t| t.title().map(|s| s.into_owned()));
    let artist = tag.and_then(|t| t.artist().map(|s| s.into_owned()));
    let album = tag.and_then(|t| t.album().map(|s| s.into_owned()));
    let album_artist = tag.and_then(|t| t.get_string(ItemKey::AlbumArtist).map(|s| s.to_owned()));
    let track_number = tag.and_then(|t| t.track());

    let duration_secs = props.duration().as_secs_f64();
    let sample_rate = props.sample_rate().unwrap_or(44100);
    let bit_depth = props.bit_depth().map(|b| b as u32);
    let channels = props.channels().unwrap_or(2) as u32;

    let format = Path::new(path)
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("unknown")
        .to_uppercase();

    let file_size_bytes = std::fs::metadata(path)?.len();

    // ReplayGain tags
    let replay_gain_track = tag
        .and_then(|t| t.get_string(ItemKey::ReplayGainTrackGain))
        .and_then(|v| parse_gain_db(v));

    let replay_gain_album = tag
        .and_then(|t| t.get_string(ItemKey::ReplayGainAlbumGain))
        .and_then(|v| parse_gain_db(v));

    Ok(TrackInfo {
        path: path.to_string(),
        title,
        artist,
        album,
        album_artist,
        track_number,
        duration_secs,
        sample_rate,
        bit_depth,
        channels,
        format,
        file_size_bytes,
        replay_gain_track,
        replay_gain_album,
    })
}

fn parse_gain_db(s: &str) -> Option<f64> {
    let trimmed = s
        .trim()
        .trim_end_matches(|c: char| c.is_alphabetic() || c == ' ')
        .trim();
    trimmed.parse::<f64>().ok()
}

// Returns embedded album art bytes, then a cover image from the track folder.
pub fn read_album_art(path: &str) -> Result<Option<Vec<u8>>> {
    if let Ok(tagged) = lofty::read_from_path(path) {
        if let Some(tag) = tagged.primary_tag() {
            if let Some(pic) = tag.pictures().first() {
                return Ok(Some(pic.data().to_vec()));
            }
        }
    }

    Ok(find_local_cover(Path::new(path)))
}

fn find_local_cover(audio_path: &Path) -> Option<Vec<u8>> {
    let dir = audio_path.parent()?;
    let dir_key = dir.to_string_lossy().into_owned();

    let cover_path = {
        let mut cache = folder_cover_cache().lock().unwrap();
        cache.get(&dir_key).cloned()
    }
    .unwrap_or_else(|| {
        let found = find_local_cover_path_uncached(dir);
        folder_cover_cache()
            .lock()
            .unwrap()
            .put(dir_key, found.clone());
        found
    });

    // Read bytes only for the current request. The cache retains paths, not
    // decoded/compressed artwork from every previously visited album folder.
    cover_path.and_then(|path| std::fs::read(path).ok())
}

fn find_local_cover_path_uncached(dir: &Path) -> Option<PathBuf> {
    let entries: Vec<_> = std::fs::read_dir(dir)
        .ok()?
        .filter_map(|e| e.ok())
        .collect();

    for stem in COVER_STEMS {
        if let Some(path) = find_image_with_stem(&entries, stem) {
            return Some(path);
        }
    }

    let mut images: Vec<PathBuf> = entries
        .iter()
        .filter_map(|entry| {
            let path = entry.path();
            if path.is_file() && is_image_file(path.as_path()) {
                Some(path)
            } else {
                None
            }
        })
        .collect();
    images.sort();

    images.into_iter().next()
}

fn find_image_with_stem(entries: &[std::fs::DirEntry], stem: &str) -> Option<PathBuf> {
    for entry in entries {
        let path = entry.path();
        if !path.is_file() || !is_image_file(path.as_path()) {
            continue;
        }
        let file_stem = path.file_stem()?.to_str()?;
        if file_stem.eq_ignore_ascii_case(stem) {
            return Some(path);
        }
    }
    None
}

fn is_image_file(path: &Path) -> bool {
    path.extension()
        .and_then(OsStr::to_str)
        .map(|ext| IMAGE_EXTS.contains(&ext.to_ascii_lowercase().as_str()))
        .unwrap_or(false)
}

// Returns a resized JPEG thumbnail
pub fn read_album_art_thumbnail(path: &str) -> Result<Option<Vec<u8>>> {
    {
        let mut cache = thumb_cache().lock().unwrap();
        if let Some(cached) = cache.get(path) {
            return Ok(Some(cached));
        }
    }

    let raw = match read_album_art(path)? {
        Some(b) => b,
        None => return Ok(None),
    };

    let thumb = make_thumbnail(&raw)?;

    {
        let mut cache = thumb_cache().lock().unwrap();
        cache.put(path.to_string(), thumb.clone());
    }

    Ok(Some(thumb))
}

// Evict a path from the thumbnail cache
pub fn evict_thumbnail_cache(path: &str) {
    thumb_cache().lock().unwrap().remove(path);
}

fn make_thumbnail(raw: &[u8]) -> Result<Vec<u8>> {
    let img = image::load_from_memory(raw)?;
    let (w, h) = (img.width(), img.height());
    let resized = if w > THUMB_SIZE || h > THUMB_SIZE {
        img.resize(THUMB_SIZE, THUMB_SIZE, FilterType::Triangle)
    } else {
        img
    };
    let mut out = Vec::with_capacity(16 * 1024);
    resized.write_to(&mut Cursor::new(&mut out), ImageFormat::Jpeg)?;
    Ok(out)
}

pub fn read_embedded_lyrics(path: &str) -> Result<Option<String>> {
    let tagged = lofty::read_from_path(path)?;
    if let Some(tag) = tagged.primary_tag() {
        if let Some(lyrics) = tag.get_string(ItemKey::Lyrics) {
            let s = lyrics.trim().to_string();
            if !s.is_empty() {
                return Ok(Some(s));
            }
        }
    }
    Ok(None)
}

fn scannable_ext(ext: &str) -> bool {
    matches!(
        ext.to_ascii_lowercase().as_str(),
        "flac" | "wav" | "aiff" | "aif" | "alac" | "m4a" | "mp3" | "ogg" | "opus" | "aac" | "wv"
    )
}

pub fn scan_directory(dir: &str) -> Result<Vec<String>> {
    let root = Path::new(dir);
    if !root.exists() {
        return Ok(Vec::new());
    }
    std::fs::read_dir(root).map_err(|e| anyhow::anyhow!("cannot read {dir}: {e}"))?;

    let mut paths = Vec::new();
    for entry in walkdir::WalkDir::new(dir)
        .follow_links(true)
        .into_iter()
        .filter_map(|e| e.ok())
    {
        let path = entry.path();
        if !path.is_file() {
            continue;
        }
        if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
            if scannable_ext(ext) {
                if let Some(s) = path.to_str() {
                    paths.push(s.to_string());
                }
            }
        }
    }
    paths.sort();
    Ok(paths)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::io::Write;

    fn write_file(path: &Path, bytes: &[u8]) {
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).unwrap();
        }
        let mut file = fs::File::create(path).unwrap();
        file.write_all(bytes).unwrap();
    }

    #[test]
    fn finds_named_cover_case_insensitive() {
        let dir = std::env::temp_dir().join("aqloss_art_named");
        let _ = fs::remove_dir_all(&dir);
        write_file(&dir.join("Cover.JPG"), b"named-cover");
        write_file(&dir.join("track.mp3"), b"dummy");

        let art_path = find_local_cover_path_uncached(&dir).unwrap();
        assert_eq!(art_path, dir.join("Cover.JPG"));
        let art = fs::read(art_path).unwrap();
        assert_eq!(art.as_slice(), b"named-cover");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn scan_missing_dir_is_empty() {
        let missing = std::env::temp_dir().join("aqloss_no_such_scan_dir");
        let _ = fs::remove_dir_all(&missing);
        let paths = scan_directory(missing.to_str().unwrap()).unwrap();
        assert!(paths.is_empty());
    }

    #[test]
    fn scan_unreadable_dir_errors() {
        let dir = std::env::temp_dir().join("aqloss_unreadable_scan");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        write_file(&dir.join("track.flac"), b"dummy");
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&dir, fs::Permissions::from_mode(0o000)).unwrap();
            let res = scan_directory(dir.to_str().unwrap());
            fs::set_permissions(&dir, fs::Permissions::from_mode(0o755)).unwrap();
            let _ = fs::remove_dir_all(&dir);
            if res.is_ok() {
                return;
            }
            assert!(res.is_err());
            return;
        }
        #[cfg(not(unix))]
        {
            let _ = fs::remove_dir_all(&dir);
        }
    }

    #[test]
    fn scan_skips_dsd_keeps_wavpack() {
        assert!(!scannable_ext("dsf"));
        assert!(!scannable_ext("DFF"));
        assert!(scannable_ext("flac"));
        assert!(scannable_ext("WV"));
    }

    #[test]
    fn thumbnail_cache_evicts_oldest_entries_to_respect_byte_budget() {
        let mut cache = ThumbnailCache::new(8, 5);
        cache.put("first".to_string(), vec![1; 2]);
        cache.put("second".to_string(), vec![2; 2]);

        // Refresh first so second becomes the least-recently-used entry.
        assert_eq!(cache.get("first"), Some(vec![1; 2]));
        cache.put("third".to_string(), vec![3; 2]);

        assert!(cache.get("first").is_some());
        assert!(cache.get("second").is_none());
        assert!(cache.get("third").is_some());
        assert_eq!(cache.bytes, 4);

        // An item larger than the cache budget is not retained.
        cache.put("too-large".to_string(), vec![4; 6]);
        assert!(cache.get("too-large").is_none());
        assert_eq!(cache.bytes, 4);

        let mut count_limited = ThumbnailCache::new(2, 100);
        count_limited.put("a".to_string(), vec![1]);
        count_limited.put("b".to_string(), vec![2]);
        assert!(count_limited.get("a").is_some());
        count_limited.put("c".to_string(), vec![3]);
        assert!(count_limited.get("a").is_some());
        assert!(count_limited.get("b").is_none());
        assert!(count_limited.get("c").is_some());
    }

    #[test]
    fn falls_back_to_first_image_in_folder() {
        let dir = std::env::temp_dir().join("aqloss_art_first");
        let _ = fs::remove_dir_all(&dir);
        write_file(&dir.join("zzz.png"), b"later");
        write_file(&dir.join("aaa.png"), b"first");

        let art_path = find_local_cover_path_uncached(&dir).unwrap();
        assert_eq!(art_path, dir.join("aaa.png"));
        let art = fs::read(art_path).unwrap();
        assert_eq!(art.as_slice(), b"first");
        let _ = fs::remove_dir_all(&dir);
    }
}
