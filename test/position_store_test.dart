import 'package:aqloss/services/position_store.dart';
import 'package:aqloss/services/preferences_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    AqlossPreferences.setMockInitialValues({});
  });

  test('listening progress survives an application restart', () async {
    final playedAt = DateTime.utc(2026, 12, 14, 12);
    final progress = ListeningProgress(
      trackPath: '/music/song.flac',
      playedAt: playedAt,
      listenedSeconds: 24,
      positionSecs: 24,
    );

    final store = PositionStore();
    await store.ensureLoaded();
    await store.saveListeningProgress(progress);

    final restartedStore = PositionStore();
    await restartedStore.ensureLoaded();

    expect(restartedStore.listeningProgress?.trackPath, progress.trackPath);
    expect(restartedStore.listeningProgress?.playedAt, playedAt);
    expect(restartedStore.listeningProgress?.listenedSeconds, 24);
    expect(restartedStore.listeningProgress?.positionSecs, 24);
  });

  test('saved listening progress only resumes the matching track position', () {
    final progress = ListeningProgress(
      trackPath: '/music/song.flac',
      playedAt: DateTime.utc(2026, 12, 14, 12),
      listenedSeconds: 24,
      positionSecs: 24,
    );

    expect(progress.matchesResume('/music/song.flac', 25), isTrue);
    expect(progress.matchesResume('/music/song.flac', 28), isFalse);
    expect(progress.matchesResume('/music/other.flac', 24), isFalse);
  });

  test(
    'finishing or changing tracks clears saved listening progress',
    () async {
      final store = PositionStore();
      await store.ensureLoaded();
      await store.saveListeningProgress(
        ListeningProgress(
          trackPath: '/music/song.flac',
          playedAt: DateTime.utc(2026, 12, 14, 12),
          listenedSeconds: 24,
          positionSecs: 24,
        ),
      );

      await store.clearListeningProgressForOtherTrack('/music/other.flac');

      expect(store.listeningProgress, isNull);
      final preferences = await AqlossPreferences.getInstance();
      expect(preferences.getString('aqloss_listening_progress'), isNull);
    },
  );
}
