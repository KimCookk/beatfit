/// Test reference model of native timing — never import from lib/.
///
/// Mirrors the iOS `SessionTimeline` (design §3.1, §11.1) so Dart tests pin
/// the same start-sequence table and beat-grid arithmetic. Holds no runtime
/// state; Flutter never uses this to estimate session position (spec §32).
library;

import 'package:rep_breath/session_plan.dart';

enum StartStageKind { reminder, transition, countdown }

class StartStage {
  const StartStage(this.kind, {this.transitionType, this.durationMs});

  /// Reminder stage; its duration is the speech itself (ends on the last
  /// utterance's completion natively (watchdog-bounded)).
  const StartStage.reminder() : this(StartStageKind.reminder);

  const StartStage.transition(TransitionType type, int durationMs)
    : this(
        StartStageKind.transition,
        transitionType: type,
        durationMs: durationMs,
      );

  const StartStage.countdown(int durationMs)
    : this(StartStageKind.countdown, durationMs: durationMs);

  final StartStageKind kind;
  final TransitionType? transitionType;
  final int? durationMs;

  @override
  bool operator ==(Object other) =>
      other is StartStage &&
      other.kind == kind &&
      other.transitionType == transitionType &&
      other.durationMs == durationMs;

  @override
  int get hashCode => Object.hash(kind, transitionType, durationMs);

  @override
  String toString() => 'StartStage($kind, $transitionType, $durationMs)';
}

/// The start stages run before `phases[0]` (spec §14–16, design §3.1).
List<StartStage> startSequence({
  required bool reminderPresent,
  required int countdownSeconds,
  required int transitionMs,
  required bool isPreview,
}) {
  if (isPreview) return const [];
  final s = <StartStage>[];
  if (reminderPresent) s.add(const StartStage.reminder());
  if (countdownSeconds > 0) {
    if (reminderPresent) {
      s.add(StartStage.transition(TransitionType.afterReminder, transitionMs));
    }
    s.add(StartStage.countdown(countdownSeconds * 1000));
  }
  s.add(StartStage.transition(TransitionType.beforeWorkout, transitionMs));
  return s;
}

/// Start sequence for a real [SessionPlan] (reminder present only when the
/// messages list is non-empty).
List<StartStage> startSequenceForPlan(SessionPlan plan) => startSequence(
  reminderPresent:
      plan.reminderEnabled &&
      !plan.isPreview &&
      plan.reminderMessages.isNotEmpty,
  countdownSeconds: plan.countdownSeconds,
  transitionMs: (plan.transitionIntervalSeconds * 1000).round(),
  isPreview: plan.isPreview,
);

/// Phase Duration = beatIntervalSeconds × beatCount, in whole ms.
int phaseDurationMs(double intervalSeconds, int beats) =>
    (intervalSeconds * 1000).round() * beats;

/// Offsets of the metronome ticks inside one phase, relative to its start.
List<int> tickOffsetsMs(double intervalSeconds, int beats) => [
  for (var k = 0; k < beats; k++) (intervalSeconds * 1000).round() * k,
];

/// Total time of one repetition (sum of all phase durations).
int repDurationMs(SessionPlan plan) => plan.phases.fold(
  0,
  (sum, p) => sum + phaseDurationMs(plan.beatIntervalSeconds, p.beatCount),
);
