/// Returns the amount of source-timeline progress to add to a listening session.
///
/// Skip Silence can advance the decoder position without adding the discarded
/// samples to the output buffer. Those forward jumps are still part of the
/// track timeline and must count toward completion. Ordinary large jumps remain
/// guarded against unless Skip Silence is active. User-initiated seeks are
/// always excluded and reset the sampling baseline in the player provider.
double listeningPositionDelta({
  required double? previousPositionSecs,
  required double positionSecs,
  required bool isSeeking,
  required bool skipSilenceActive,
  double maxNormalDeltaSecs = 1.5,
}) {
  if (isSeeking ||
      previousPositionSecs == null ||
      !previousPositionSecs.isFinite ||
      !positionSecs.isFinite) {
    return 0.0;
  }

  final delta = positionSecs - previousPositionSecs;
  if (delta <= 0) return 0.0;
  if (!skipSilenceActive && delta > maxNormalDeltaSecs) return 0.0;
  return delta;
}
