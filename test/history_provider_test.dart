import 'dart:convert';
import 'dart:math' as math;

import 'package:aqloss/models/track.dart';
import 'package:aqloss/providers/history_provider.dart';
import 'package:aqloss/services/preferences_store.dart';
import 'package:flutter_test/flutter_test.dart';

Track _track({String path = '/music/song.flac', double duration = 100}) =>
    Track(
      path: path,
      title: 'Song',
      artist: 'Artist',
      durationSecs: duration,
      sampleRate: 44100,
      channels: 2,
      format: 'FLAC',
      fileSizeBytes: 1024,
    );

void main() {
  setUp(() {
    AqlossPreferences.setMockInitialValues({});
  });

  test(
    'accepted plays retain their ordinal and average across restarts',
    () async {
      final track = _track(duration: 100);
      final notifier = HistoryNotifier();
      await notifier.ensureLoaded();

      for (final seconds in [25.0, 50.0, 75.0]) {
        await notifier.recordPlay(
          track,
          listenedSeconds: seconds,
          playedAt: DateTime.utc(
            2026,
            12,
            14,
            12,
          ).add(Duration(seconds: seconds.toInt())),
        );
      }

      expect(notifier.state.entries.map((entry) => entry.playNumber).toList(), [
        3,
        2,
        1,
      ]);
      expect(notifier.state.averagePercentPlayed(track.path), 50);
      expect(notifier.state.libraryStatsLabel(track), '50% · 3x 01:40');

      final restarted = HistoryNotifier();
      await restarted.ensureLoaded();
      expect(
        restarted.state.entries.map((entry) => entry.playNumber).toList(),
        [3, 2, 1],
      );
      expect(restarted.state.playCount(track.path), 3);
      expect(restarted.state.averagePercentPlayed(track.path), 50);
    },
  );

  test('plays with unknown duration omit the percent label', () async {
    final track = _track(duration: 0);
    final notifier = HistoryNotifier();
    await notifier.ensureLoaded();

    expect(notifier.state.averagePercentLabel(track.path), isNull);
    expect(notifier.state.libraryStatsLabel(track), '?% · 0x 00:00');

    await notifier.recordPlay(
      track,
      listenedSeconds: 1,
      playedAt: DateTime.now(),
    );

    expect(notifier.state.averagePercentLabel(track.path), isNull);
    expect(notifier.state.libraryStatsLabel(track), '?% · 1x 00:00');
  });

  test('legacy entries receive chronological play ordinals', () async {
    final track = _track();
    final older = DateTime.utc(2026, 12, 12);
    final middle = DateTime.utc(2026, 12, 13);
    final newest = DateTime.utc(2026, 12, 14);

    AqlossPreferences.setMockInitialValues({
      'aqloss_play_history': [
        jsonEncode({
          'track': track.toJson(),
          'playedAt': newest.toIso8601String(),
        }),
        jsonEncode({
          'track': track.toJson(),
          'playedAt': middle.toIso8601String(),
        }),
        jsonEncode({
          'track': track.toJson(),
          'playedAt': older.toIso8601String(),
        }),
      ],
    });

    final notifier = HistoryNotifier();
    await notifier.ensureLoaded();

    expect(notifier.state.entries.map((entry) => entry.playNumber).toList(), [
      3,
      2,
      1,
    ]);
    final preferences = await AqlossPreferences.getInstance();
    final stored = preferences.getStringList('aqloss_play_history')!;
    expect(
      stored
          .map((value) => jsonDecode(value) as Map<String, dynamic>)
          .map((entry) => entry['playNumber'])
          .toList(),
      [3, 2, 1],
    );
  });

  test(
    'duration-relative threshold records skips without counting plays',
    () async {
      final track = _track(duration: 100);
      final now = DateTime.now();
      final notifier = HistoryNotifier();
      await notifier.ensureLoaded();

      final skipped = await notifier.recordPlay(
        track,
        listenedSeconds: 4.99,
        playedAt: now,
      );
      expect(skipped, isFalse);
      expect(notifier.state.entries, hasLength(1));
      expect(notifier.state.today, hasLength(1));
      expect(notifier.state.thisWeek, hasLength(1));
      expect(notifier.state.entries.single.skipped, isTrue);
      expect(notifier.state.entries.single.playNumber, isNull);
      expect(notifier.state.entries.single.percentPlayed, closeTo(4.99, 1e-9));
      expect(notifier.state.playCount(track.path), 0);
      expect(notifier.state.skippedCount(track.path), 1);
      expect(notifier.state.averagePercentPlayed(track.path), isNull);
      expect(notifier.state.latestPlayNumber(track.path), 0);

      final counted = await notifier.recordPlay(
        track,
        listenedSeconds: 80,
        playedAt: now.add(const Duration(seconds: 1)),
      );
      expect(counted, isTrue);
      expect(notifier.state.entries, hasLength(2));
      expect(notifier.state.entries.first.skipped, isFalse);
      expect(notifier.state.playCount(track.path), 1);
      expect(notifier.state.skippedCount(track.path), 1);
      expect(notifier.state.entries.first.percentPlayed, 80);
      expect(notifier.state.entries.first.playNumber, 1);
      expect(notifier.state.averagePercentPlayed(track.path), 80);
      expect(notifier.state.libraryStatsLabel(track), '80% · 1x 01:40');
      expect(notifier.state.topTracks().single.value, 1);
      expect(notifier.state.uniqueTracksPlayed, 1);

      await notifier.recordPlay(
        track,
        listenedSeconds: 4,
        playedAt: now.add(const Duration(seconds: 2)),
      );
      expect(notifier.state.playCount(track.path), 1);
      expect(notifier.state.skippedCount(track.path), 2);
      expect(notifier.state.latestPlayNumber(track.path), 1);

      await notifier.recordPlay(
        track,
        listenedSeconds: 90,
        playedAt: now.add(const Duration(seconds: 3)),
      );
      expect(notifier.state.playCount(track.path), 2);
      expect(notifier.state.skippedCount(track.path), 2);
      expect(notifier.state.entries.first.playNumber, 2);
      expect(notifier.state.averagePercentPlayed(track.path), 85);

      final restarted = HistoryNotifier();
      await restarted.ensureLoaded();
      expect(restarted.state.playCount(track.path), 2);
      expect(restarted.state.skippedCount(track.path), 2);
      expect(restarted.state.entries.where((entry) => entry.skipped).length, 2);
      expect(
        restarted.state.entries
            .where((entry) => entry.skipped)
            .every((entry) => entry.playNumber == null),
        isTrue,
      );
    },
  );

  test('short tracks use the duration-relative skip threshold', () async {
    final track = _track(duration: 2);
    final notifier = HistoryNotifier();
    await notifier.ensureLoaded();

    expect(historySkipDurationSecs(2), closeTo(1, 1e-12));
    expect(
      await notifier.recordPlay(
        track,
        listenedSeconds: 2,
        playedAt: DateTime.now(),
      ),
      isTrue,
    );
    expect(notifier.state.playCount(track.path), 1);
    expect(notifier.state.skippedCount(track.path), 0);

    // The raw formula is longer than a track shorter than 0.5 seconds.
    // Clamping it to the full track length still lets a complete listen count.
    final tinyTrack = _track(path: '/music/tiny.flac', duration: 0.1);
    expect(historySkipDurationSecs(tinyTrack.durationSecs), 0.1);
    expect(
      await notifier.recordPlay(
        tinyTrack,
        listenedSeconds: 0.1,
        playedAt: DateTime.now(),
      ),
      isTrue,
    );
    expect(notifier.state.playCount(tinyTrack.path), 1);
    expect(notifier.state.skippedCount(tinyTrack.path), 0);
  });

  test('skip threshold follows p = sqrt(0.5 / L), s = L * p', () {
    expect(historySkipDurationSecs(100), closeTo(math.sqrt(50), 1e-12));
    expect(historySkipDurationSecs(2), closeTo(1, 1e-12));
    expect(historySkipDurationSecs(0.1), closeTo(0.1, 1e-12));
    expect(historySkipDurationSecs(0), 0);
    expect(historySkipDurationSecs(double.nan), 0);
    expect(historySkipDurationSecs(double.infinity), 0);
  });

  test(
    'skipped history entries do not consume play ordinals on reload',
    () async {
      final track = _track();
      final playedAt = DateTime.utc(2026, 12, 14, 12);
      AqlossPreferences.setMockInitialValues({
        'aqloss_play_history': [
          jsonEncode({
            'track': track.toJson(),
            'playedAt': playedAt.add(const Duration(days: 2)).toIso8601String(),
            'skipped': true,
            'playNumber': 2,
          }),
          jsonEncode({
            'track': track.toJson(),
            'playedAt': playedAt.add(const Duration(days: 1)).toIso8601String(),
          }),
        ],
      });

      final notifier = HistoryNotifier();
      await notifier.ensureLoaded();

      expect(notifier.state.entries.map((entry) => entry.skipped).toList(), [
        true,
        false,
      ]);
      expect(notifier.state.entries.map((entry) => entry.playNumber).toList(), [
        null,
        1,
      ]);
      expect(notifier.state.playCount(track.path), 1);
      expect(notifier.state.skippedCount(track.path), 1);
    },
  );

  test(
    'clearing history preserves loved songs and clears all history stats',
    () async {
      final track = _track();
      final notifier = HistoryNotifier();
      await notifier.ensureLoaded();
      await notifier.importLoved([track.path]);
      await notifier.recordPlay(
        track,
        listenedSeconds: 80,
        playedAt: DateTime.now(),
      );
      await notifier.recordPlay(
        track,
        listenedSeconds: 4,
        playedAt: DateTime.now().add(const Duration(seconds: 1)),
      );

      await notifier.clearHistory();

      expect(notifier.state.entries, isEmpty);
      expect(notifier.state.playCount(track.path), 0);
      expect(notifier.state.skippedCount(track.path), 0);
      expect(notifier.state.averagePercentPlayed(track.path), isNull);
      expect(notifier.state.uniqueTracksPlayed, 0);
      expect(notifier.state.totalListeningTime, Duration.zero);
      expect(notifier.state.isLoved(track), isTrue);
    },
  );

  test(
    'clearing loved songs leaves history and play statistics intact',
    () async {
      final track = _track();
      final notifier = HistoryNotifier();
      await notifier.ensureLoaded();
      await notifier.importLoved([track.path]);
      await notifier.recordPlay(
        track,
        listenedSeconds: 80,
        playedAt: DateTime.now(),
      );
      await notifier.recordPlay(
        track,
        listenedSeconds: 4,
        playedAt: DateTime.now().add(const Duration(seconds: 1)),
      );

      await notifier.clearLovedSongs();

      expect(notifier.state.lovedPaths, isEmpty);
      expect(notifier.state.entries, hasLength(2));
      expect(notifier.state.playCount(track.path), 1);
      expect(notifier.state.skippedCount(track.path), 1);
      expect(notifier.state.averagePercentPlayed(track.path), 80);
    },
  );
}
