import 'dart:collection';
import 'dart:typed_data';

import 'package:aqloss/models/track.dart';
import 'package:aqloss/src/rust/api.dart' as backend;

class MetadataService {
  static const int _maxCachedTracks = 128;
  static const int _maxCacheBytes = 16 * 1024 * 1024;

  static final MetadataService _instance = MetadataService._();
  factory MetadataService() => _instance;
  MetadataService._();

  // Insertion order is used as an LRU queue. This cache is intentionally
  // bounded by both track count and the size of retained artwork bytes.
  final LinkedHashMap<String, Uint8List?> _artCache = LinkedHashMap();
  int _cachedBytes = 0;

  Future<Uint8List?> getAlbumArt(Track track) async {
    if (_artCache.containsKey(track.path)) {
      final cached = _artCache.remove(track.path);
      _artCache[track.path] = cached;
      return cached;
    }

    Uint8List? art;
    try {
      final bytes = await backend.readAlbumArt(path: track.path);
      art = bytes != null ? bytes : null;
    } catch (_) {
      art = null;
    }

    _putCache(track.path, art);
    return art;
  }

  void _putCache(String path, Uint8List? art) {
    if (_artCache.containsKey(path)) {
      final previous = _artCache.remove(path);
      _cachedBytes -= previous?.lengthInBytes ?? 0;
    }

    final size = art?.lengthInBytes ?? 0;
    // A single very large cover should be displayed for this request but not
    // retained in the cache when it cannot fit within the configured budget.
    if (size > _maxCacheBytes) return;

    while (_artCache.length >= _maxCachedTracks ||
        _cachedBytes + size > _maxCacheBytes) {
      if (_artCache.isEmpty) break;
      final oldestKey = _artCache.keys.first;
      final oldest = _artCache.remove(oldestKey);
      _cachedBytes -= oldest?.lengthInBytes ?? 0;
    }

    _artCache[path] = art;
    _cachedBytes += size;
  }

  Future<void> prefetchArt(List<Track> tracks) async {
    for (final track in tracks) {
      if (!_artCache.containsKey(track.path)) {
        await getAlbumArt(track);
      }
    }
  }

  void clearCache() {
    _artCache.clear();
    _cachedBytes = 0;
  }

  static String formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  static String formatFileSize(int bytes) {
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  static String formatSampleRate(int hz) {
    if (hz % 1000 == 0) return '${hz ~/ 1000} kHz';
    return '${(hz / 1000).toStringAsFixed(1)} kHz';
  }
}
