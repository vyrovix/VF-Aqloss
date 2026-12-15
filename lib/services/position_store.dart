import 'dart:async';
import 'dart:convert';

import 'package:aqloss/util/track_positions.dart';
import 'package:aqloss/services/preferences_store.dart';

const _kPositions = 'aqloss_track_positions';
const _kSession = 'aqloss_playback_session';
const _kListeningProgress = 'aqloss_listening_progress';

class ListeningProgress {
  static const resumePositionToleranceSecs = 3.0;

  final String trackPath;
  final DateTime playedAt;
  final double listenedSeconds;
  final double positionSecs;

  const ListeningProgress({
    required this.trackPath,
    required this.playedAt,
    required this.listenedSeconds,
    required this.positionSecs,
  });

  Map<String, dynamic> toJson() => {
    'trackPath': trackPath,
    'playedAt': playedAt.toIso8601String(),
    'listenedSeconds': listenedSeconds,
    'positionSecs': positionSecs,
  };

  bool matchesResume(String path, double positionSecs) =>
      trackPath == path &&
      (this.positionSecs - positionSecs).abs() <=
          resumePositionToleranceSecs;

  static ListeningProgress? fromJson(Map<String, dynamic> json) {
    final path = json['trackPath'];
    final playedAt = json['playedAt'];
    final listenedSeconds = json['listenedSeconds'];
    final positionSecs = json['positionSecs'];
    if (path is! String ||
        path.isEmpty ||
        playedAt is! String ||
        listenedSeconds is! num ||
        positionSecs is! num) {
      return null;
    }

    try {
      return ListeningProgress(
        trackPath: path,
        playedAt: DateTime.parse(playedAt),
        listenedSeconds: listenedSeconds
            .toDouble()
            .clamp(0.0, double.infinity)
            .toDouble(),
        positionSecs: positionSecs
            .toDouble()
            .clamp(0.0, double.infinity)
            .toDouble(),
      );
    } catch (_) {
      return null;
    }
  }
}

class PlaybackSession {
  final List<String> paths;
  final int index;
  final double positionSecs;
  final int loopMode;
  final bool shuffle;

  const PlaybackSession({
    required this.paths,
    required this.index,
    required this.positionSecs,
    required this.loopMode,
    required this.shuffle,
  });

  Map<String, dynamic> toJson() => {
    'paths': paths,
    'index': index,
    'position': positionSecs,
    'loop': loopMode,
    'shuffle': shuffle,
  };

  static PlaybackSession? fromJson(Map<String, dynamic> json) {
    final raw = json['paths'];
    if (raw is! List) return null;
    final paths = raw.whereType<String>().toList();
    if (paths.isEmpty) return null;
    return PlaybackSession(
      paths: paths,
      index: (json['index'] as num?)?.toInt() ?? 0,
      positionSecs: (json['position'] as num?)?.toDouble() ?? 0,
      loopMode: (json['loop'] as num?)?.toInt() ?? 0,
      shuffle: json['shuffle'] == true,
    );
  }
}

class PositionStore {
  PositionStore();
  static final PositionStore instance = PositionStore();

  Map<String, double> _positions = {};
  PlaybackSession? _session;
  ListeningProgress? _listeningProgress;
  Future<void>? _loading;
  bool _loaded = false;
  DateTime? _lastWrite;

  PlaybackSession? get session => _session;
  ListeningProgress? get listeningProgress => _listeningProgress;

  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await AqlossPreferences.getInstance();
      final raw = prefs.getString(_kPositions);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _positions = {
            for (final e in decoded.entries)
              if (e.value is num) e.key.toString(): (e.value as num).toDouble(),
          };
        }
      }
      final sessionRaw = prefs.getString(_kSession);
      if (sessionRaw != null && sessionRaw.isNotEmpty) {
        final decoded = jsonDecode(sessionRaw);
        if (decoded is Map) {
          _session = PlaybackSession.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      }
      final listeningRaw = prefs.getString(_kListeningProgress);
      if (listeningRaw != null && listeningRaw.isNotEmpty) {
        final decoded = jsonDecode(listeningRaw);
        if (decoded is Map) {
          _listeningProgress = ListeningProgress.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      }
    } catch (_) {}
    _loaded = true;
  }

  double? resumeSecs(String path, double duration) {
    final saved = _positions[path];
    if (saved == null) return null;
    return resumePositionSecs(saved, duration);
  }

  void remember(
    String path,
    double secs,
    double duration, {
    bool force = false,
  }) {
    if (!_loaded) return;
    if (!shouldSavePosition(secs, duration)) {
      if (_positions.remove(path) != null) unawaited(_flushPositions());
      return;
    }
    _positions = upsertPosition(_positions, path, secs);
    if (!force &&
        _lastWrite != null &&
        DateTime.now().difference(_lastWrite!) < const Duration(seconds: 5)) {
      return;
    }
    unawaited(_flushPositions());
  }

  void clearPath(String path) {
    if (_positions.remove(path) != null) unawaited(_flushPositions());
  }

  Future<void> saveSession(PlaybackSession session) async {
    _session = session;
    try {
      final prefs = await AqlossPreferences.getInstance();
      await prefs.setString(_kSession, jsonEncode(session.toJson()));
    } catch (_) {}
  }

  Future<void> saveListeningProgress(ListeningProgress progress) async {
    await ensureLoaded();
    _listeningProgress = progress;
    try {
      final prefs = await AqlossPreferences.getInstance();
      await prefs.setString(
        _kListeningProgress,
        jsonEncode(progress.toJson()),
      );
    } catch (_) {}
  }

  Future<void> clearListeningProgress() async {
    await ensureLoaded();
    _listeningProgress = null;
    try {
      final prefs = await AqlossPreferences.getInstance();
      await prefs.remove(_kListeningProgress);
    } catch (_) {}
  }

  Future<void> clearListeningProgressForOtherTrack(String trackPath) async {
    await ensureLoaded();
    if (_listeningProgress != null &&
        _listeningProgress!.trackPath != trackPath) {
      await clearListeningProgress();
    }
  }

  Future<void> _flushPositions() async {
    _lastWrite = DateTime.now();
    try {
      final prefs = await AqlossPreferences.getInstance();
      await prefs.setString(_kPositions, jsonEncode(_positions));
    } catch (_) {}
  }
}
