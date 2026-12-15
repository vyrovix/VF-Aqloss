import 'dart:convert';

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
          skipAfterSeconds: 0,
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

  test('songs without listening percentages omit the percent label', () async {
    final track = _track(duration: 100);
    final notifier = HistoryNotifier();
    await notifier.ensureLoaded();

    expect(notifier.state.averagePercentLabel(track.path), isNull);
    expect(notifier.state.libraryStatsLabel(track), '0x 01:40');

    await notifier.recordPlay(
      track,
      listenedSeconds: 0,
      playedAt: DateTime.now(),
      skipAfterSeconds: 0,
    );

    // A real play with a zero listen duration is valid when skip filtering is
    // disabled, but it still has a recorded percentage of 0%.
    expect(notifier.state.averagePercentLabel(track.path), '0%');
    expect(notifier.state.libraryStatsLabel(track), '0% · 1x 01:40');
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
    'skipped plays are omitted, while zero disables the threshold',
    () async {
      final track = _track();
      final now = DateTime.now();
      final notifier = HistoryNotifier();
      await notifier.ensureLoaded();

      final skipped = await notifier.recordPlay(
        track,
        listenedSeconds: 4.99,
        playedAt: now,
        skipAfterSeconds: 5,
      );
      expect(skipped, isFalse);
      expect(notifier.state.entries, isEmpty);
      expect(notifier.state.today, isEmpty);
      expect(notifier.state.thisWeek, isEmpty);

      final counted = await notifier.recordPlay(
        track,
        listenedSeconds: 1,
        playedAt: now.add(const Duration(seconds: 1)),
        skipAfterSeconds: 0,
      );
      expect(counted, isTrue);
      expect(notifier.state.playCount(track.path), 1);
      expect(notifier.state.entries.single.percentPlayed, 1);
      expect(notifier.state.entries.single.playNumber, 1);
    },
  );
}
