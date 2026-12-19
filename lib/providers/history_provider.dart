import 'dart:convert';
import 'dart:math' as math;

import 'package:aqloss/models/track.dart';
import 'package:aqloss/plugins/plugin_api.dart';
import 'package:aqloss/plugins/plugin_registry.dart';
import 'package:aqloss/services/loved_sync.dart';
import 'package:aqloss/services/preferences_store.dart';
import 'package:flutter_riverpod/legacy.dart';

const _kHistoryKey = 'aqloss_play_history';
const _kLovedKey = 'aqloss_loved_tracks';
const _kMaxHistory = 500;

/// Calculates the minimum listened duration required for a playback to count
/// as a play. This follows the duration-relative threshold:
///
///   p = sqrt(0.5 / L)
///   s = L * p
///
/// where [lengthSecs] is the track length in seconds and the returned value
/// [s] is also in seconds. Unknown or invalid durations have no duration-based
/// threshold. The clamp keeps sub-half-second tracks playable in full.
double historySkipDurationSecs(double lengthSecs) {
  if (!lengthSecs.isFinite || lengthSecs <= 0) return 0;

  final percentToSkip = math.sqrt(0.5 / lengthSecs);
  final skipDuration = lengthSecs * percentToSkip;
  if (!skipDuration.isFinite) return lengthSecs;
  return skipDuration.clamp(0.0, lengthSecs).toDouble();
}

class HistoryEntry {
  final Track track;
  final DateTime playedAt;
  final int? playNumber;
  final double? listenedSeconds;
  final double? percentPlayed;
  final bool skipped;

  const HistoryEntry({
    required this.track,
    required this.playedAt,
    this.playNumber,
    this.listenedSeconds,
    this.percentPlayed,
    this.skipped = false,
  });

  HistoryEntry copyWith({
    int? playNumber,
    double? listenedSeconds,
    double? percentPlayed,
    bool? skipped,
    bool clearPlayNumber = false,
  }) => HistoryEntry(
    track: track,
    playedAt: playedAt,
    playNumber: clearPlayNumber ? null : (playNumber ?? this.playNumber),
    listenedSeconds: listenedSeconds ?? this.listenedSeconds,
    percentPlayed: percentPlayed ?? this.percentPlayed,
    skipped: skipped ?? this.skipped,
  );

  Map<String, dynamic> toJson() => {
    'track': track.toJson(),
    'playedAt': playedAt.toIso8601String(),
    'playNumber': playNumber,
    'listenedSeconds': listenedSeconds,
    'percentPlayed': percentPlayed,
    'skipped': skipped,
  };

  factory HistoryEntry.fromJson(Map<String, dynamic> json) {
    final playNumber = json['playNumber'];
    final listenedSeconds = json['listenedSeconds'];
    final percentPlayed = json['percentPlayed'];
    final skipped = json['skipped'];
    return HistoryEntry(
      track: Track.fromJson(json['track'] as Map<String, dynamic>),
      playedAt: DateTime.parse(json['playedAt'] as String),
      playNumber: playNumber is num && playNumber.toInt() > 0
          ? playNumber.toInt()
          : null,
      listenedSeconds: listenedSeconds is num
          ? listenedSeconds.toDouble().clamp(0.0, double.infinity).toDouble()
          : null,
      percentPlayed: percentPlayed is num
          ? percentPlayed.toDouble().clamp(0.0, 100.0).toDouble()
          : null,
      skipped: skipped == true,
    );
  }
}

class HistoryState {
  final List<HistoryEntry> entries;
  final Set<String> lovedPaths;
  final bool loaded;

  const HistoryState({
    this.entries = const [],
    this.lovedPaths = const {},
    this.loaded = false,
  });

  bool isLoved(Track t) => lovedPaths.contains(t.path);

  List<HistoryEntry> get today {
    final now = DateTime.now();
    return entries
        .where(
          (e) =>
              e.playedAt.year == now.year &&
              e.playedAt.month == now.month &&
              e.playedAt.day == now.day,
        )
        .toList();
  }

  List<HistoryEntry> get thisWeek {
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    return entries.where((e) => e.playedAt.isAfter(cutoff)).toList();
  }

  List<String> get lovedPathList => List.unmodifiable(lovedPaths.toList());

  int playCount(String path) =>
      entries.where((e) => e.track.path == path && !e.skipped).length;

  int skippedCount(String path) =>
      entries.where((e) => e.track.path == path && e.skipped).length;

  int latestPlayNumber(String path) {
    var latest = 0;
    for (final entry in entries) {
      if (entry.track.path == path &&
          !entry.skipped &&
          (entry.playNumber ?? 0) > latest) {
        latest = entry.playNumber!;
      }
    }
    return latest;
  }

  double? averagePercentPlayed(String path) {
    var total = 0.0;
    var count = 0;
    for (final entry in entries) {
      if (entry.track.path != path ||
          entry.skipped ||
          entry.percentPlayed == null) {
        continue;
      }
      total += entry.percentPlayed!;
      count++;
    }
    return count == 0 ? null : total / count;
  }

  String? averagePercentLabel(String path) {
    final average = averagePercentPlayed(path);
    return average == null ? null : '${average.round()}%';
  }

  String libraryStatsLabel(Track track) {
    final duration = track.duration.inSeconds.clamp(0, 1 << 31);
    final minutes = (duration ~/ 60).toString().padLeft(2, '0');
    final seconds = (duration % 60).toString().padLeft(2, '0');
    final average = averagePercentLabel(track.path) ?? '?%';
    return '$average · ${playCount(track.path)}x $minutes:$seconds';
  }

  List<MapEntry<String, int>> topTracks({int limit = 10}) {
    final counts = <String, int>{};
    for (final e in entries) {
      if (e.skipped) continue;
      counts[e.track.path] = (counts[e.track.path] ?? 0) + 1;
    }
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted.take(limit).toList();
  }

  int get uniqueTracksPlayed => entries
      .where((entry) => !entry.skipped)
      .map((entry) => entry.track.path)
      .toSet()
      .length;

  Duration get totalListeningTime {
    final totalSeconds = entries.fold<double>(
      0,
      (sum, entry) => sum + (entry.listenedSeconds ?? 0),
    );
    return Duration(milliseconds: (totalSeconds * 1000).round());
  }

  HistoryState copyWith({
    List<HistoryEntry>? entries,
    Set<String>? lovedPaths,
    bool? loaded,
  }) => HistoryState(
    entries: entries ?? this.entries,
    lovedPaths: lovedPaths ?? this.lovedPaths,
    loaded: loaded ?? this.loaded,
  );
}

class HistoryNotifier extends StateNotifier<HistoryState> {
  late final Future<void> _loaded;

  HistoryNotifier() : super(const HistoryState()) {
    _loaded = _load();
  }

  Future<void> ensureLoaded() => _loaded;

  Future<void> _load() async {
    final preferences = await AqlossPreferences.getInstance();
    final rawHistory = preferences.getStringList(_kHistoryKey) ?? [];
    final parsedEntries = rawHistory
        .map((value) {
          try {
            return HistoryEntry.fromJson(
              jsonDecode(value) as Map<String, dynamic>,
            );
          } catch (_) {
            return null;
          }
        })
        .whereType<HistoryEntry>()
        .toList();

    // Older history entries did not store their per-track play ordinal.
    // Rebuild it from oldest to newest so existing history remains useful.
    final entries = List<HistoryEntry>.from(parsedEntries);
    final latestByPath = <String, int>{};
    var migratedOrdinals = false;
    for (var i = entries.length - 1; i >= 0; i--) {
      final entry = entries[i];
      if (entry.skipped) {
        if (entry.playNumber != null) {
          entries[i] = entry.copyWith(clearPlayNumber: true);
          migratedOrdinals = true;
        }
        continue;
      }
      final previous = latestByPath[entry.track.path] ?? 0;
      final number = entry.playNumber ?? previous + 1;
      if (entry.playNumber == null) {
        entries[i] = entry.copyWith(playNumber: number);
        migratedOrdinals = true;
      }
      if (number > previous) latestByPath[entry.track.path] = number;
    }

    final lovedPaths = <String>{};
    final rawLoved = preferences.getString(_kLovedKey);
    if (rawLoved != null) {
      try {
        lovedPaths.addAll(
          (jsonDecode(rawLoved) as List<dynamic>).cast<String>(),
        );
      } catch (_) {}
    }

    state = state.copyWith(
      entries: entries,
      lovedPaths: lovedPaths,
      loaded: true,
    );
    if (migratedOrdinals) {
      await preferences.setStringList(
        _kHistoryKey,
        entries.map((entry) => jsonEncode(entry.toJson())).toList(),
      );
    }
  }

  Future<void> _saveHistory() async {
    await ensureLoaded();
    final preferences = await AqlossPreferences.getInstance();
    await preferences.setStringList(
      _kHistoryKey,
      state.entries.map((entry) => jsonEncode(entry.toJson())).toList(),
    );
  }

  Future<void> _saveLoved() async {
    await ensureLoaded();
    final preferences = await AqlossPreferences.getInstance();
    await preferences.setString(
      _kLovedKey,
      jsonEncode(state.lovedPaths.toList()),
    );
  }

  Future<bool> recordPlay(
    Track track, {
    required double listenedSeconds,
    required DateTime playedAt,
  }) async {
    await ensureLoaded();
    final listened = listenedSeconds.isFinite
        ? listenedSeconds.clamp(0.0, double.infinity).toDouble()
        : 0.0;
    final duration = track.durationSecs;
    final skipDuration = historySkipDurationSecs(duration);
    final skipped = listened <= 0 || listened < skipDuration;
    final percentPlayed = duration.isFinite && duration > 0
        ? (listened / duration * 100).clamp(0.0, 100.0).toDouble()
        : null;
    final entry = HistoryEntry(
      track: track,
      playedAt: playedAt,
      playNumber: skipped ? null : state.latestPlayNumber(track.path) + 1,
      listenedSeconds: listened,
      percentPlayed: percentPlayed,
      skipped: skipped,
    );

    final updated = [entry, ...state.entries];
    if (updated.length > _kMaxHistory) {
      updated.removeRange(_kMaxHistory, updated.length);
    }
    state = state.copyWith(entries: updated);
    await _saveHistory();
    // The event is always recorded. The return value indicates whether it
    // counted as a play, preserving the old method's threshold result.
    return !skipped;
  }

  Future<void> clearHistory() async {
    await ensureLoaded();
    state = state.copyWith(entries: []);
    await _saveHistory();
  }

  Future<void> clearLovedSongs({Iterable<Track> tracks = const []}) async {
    await ensureLoaded();
    if (state.lovedPaths.isEmpty) return;
    final previouslyLoved = state.lovedPaths;
    state = state.copyWith(lovedPaths: <String>{});
    await _saveLoved();

    // Keep configured loved-track services in sync for songs that are still
    // present in the library. Missing files are still cleared locally above.
    for (final track in tracks) {
      if (!previouslyLoved.contains(track.path)) continue;
      PluginRegistry.instance.dispatchTrackLoved(
        TrackLovedEvent(track: track, loved: false),
      );
      LovedSync.push(track, loved: false);
    }
  }

  Future<bool> toggleLove(Track track) async {
    await ensureLoaded();
    final loved = Set<String>.from(state.lovedPaths);
    final wasLoved = loved.contains(track.path);
    if (wasLoved) {
      loved.remove(track.path);
    } else {
      loved.add(track.path);
    }
    state = state.copyWith(lovedPaths: loved);
    await _saveLoved();
    PluginRegistry.instance.dispatchTrackLoved(
      TrackLovedEvent(track: track, loved: !wasLoved),
    );
    LovedSync.push(track, loved: !wasLoved);
    return !wasLoved;
  }

  Future<void> setLoved(Track track, {required bool loved}) async {
    await ensureLoaded();
    final set = Set<String>.from(state.lovedPaths);
    final wasLoved = set.contains(track.path);
    if (loved) {
      set.add(track.path);
    } else {
      set.remove(track.path);
    }
    state = state.copyWith(lovedPaths: set);
    await _saveLoved();
    if (wasLoved != loved) {
      PluginRegistry.instance.dispatchTrackLoved(
        TrackLovedEvent(track: track, loved: loved),
      );
      LovedSync.push(track, loved: loved);
    }
  }

  Future<void> importLoved(List<String> paths) async {
    await ensureLoaded();
    final set = Set<String>.from(state.lovedPaths)..addAll(paths);
    state = state.copyWith(lovedPaths: set);
    await _saveLoved();
  }
}

final historyProvider = StateNotifierProvider<HistoryNotifier, HistoryState>(
  (ref) => HistoryNotifier(),
);
