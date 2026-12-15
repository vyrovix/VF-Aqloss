import 'package:aqloss/util/listening_progress.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('counts ordinary forward playback progress', () {
    expect(
      listeningPositionDelta(
        previousPositionSecs: 10,
        positionSecs: 10.5,
        isSeeking: false,
        skipSilenceActive: false,
      ),
      0.5,
    );
  });

  test('counts a multi-second Skip Silence timeline jump', () {
    expect(
      listeningPositionDelta(
        previousPositionSecs: 97,
        positionSecs: 100,
        isSeeking: false,
        skipSilenceActive: true,
      ),
      3,
    );
  });

  test('does not count a large discontinuity when Skip Silence is off', () {
    expect(
      listeningPositionDelta(
        previousPositionSecs: 10,
        positionSecs: 13,
        isSeeking: false,
        skipSilenceActive: false,
      ),
      0,
    );
  });

  test('never credits a user-initiated seek', () {
    expect(
      listeningPositionDelta(
        previousPositionSecs: 10,
        positionSecs: 90,
        isSeeking: true,
        skipSilenceActive: true,
      ),
      0,
    );
  });

  test('ignores backwards, repeated, and non-finite positions', () {
    for (final position in [9.0, 10.0, double.nan, double.infinity]) {
      expect(
        listeningPositionDelta(
          previousPositionSecs: 10,
          positionSecs: position,
          isSeeking: false,
          skipSilenceActive: true,
        ),
        0,
      );
    }
  });
}
