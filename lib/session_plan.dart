import 'package:flutter/foundation.dart';

import 'exercise.dart';

/// Fixed, non-user-settable duration of the squat bracing preparation phase
/// (design §2.2/§3.3, finding #8). No settings field or stepper controls it.
const int kBracingPrepSeconds = 2;

/// Fixed "3,2,1"-style countdown length placed before the first phase. Not a
/// user-settable field on [ExerciseSessionConfiguration] (design §3.4); it is a
/// constant here (matching the §1.2 ChestPress wire example's `countdownSeconds`).
const int kCountdownSeconds = 5;

/// The session lifecycle state reported by native (design §1.1). Serialized as
/// the enum's lowercase `name`. `unsupported` is emitted only by the Android
/// stub; `completed` is reserved for a future fixed-rep mode (not reached in
/// MVP) and renders like `stopped`.
enum SessionState {
  idle,
  reminder,
  countdown,
  breathingPreparation,
  firstPhase,
  secondPhase,
  repCompleted,
  paused,
  stopped,
  completed,
  error,
  unsupported,
}

/// A single fully-resolved phase shipped to native (design §1.2). Native runs
/// every phase identically; it carries no exercise identifier.
@immutable
class PlanPhase {
  const PlanPhase({
    required this.type,
    required this.durationSeconds,
    required this.breathingCue,
    required this.metronomeTickSource,
    required this.displayLabel,
    required this.completesRep,
  });

  final PhaseType type; // active | returnMovement | breathingPreparation
  final int durationSeconds; // integer ≥ 1
  final BreathingCue breathingCue; // inhale | exhale | hold | none
  final String metronomeTickSource; // asset key, e.g. "tick_active"
  final String displayLabel; // action-language string native echoes back
  final bool completesRep; // true on the phase that increments the rep count

  Map<String, Object> toMap() => {
    'type': type.name,
    'durationSeconds': durationSeconds,
    'breathingCue': breathingCue.name,
    'metronomeTickSource': metronomeTickSource,
    'displayLabel': displayLabel,
    'completesRep': completesRep,
  };

  factory PlanPhase.fromMap(Map<Object?, Object?> map) => PlanPhase(
    type: PhaseType.values.firstWhere(
      (p) => p.name == map['type'],
      orElse: () => PhaseType.active,
    ),
    durationSeconds: (map['durationSeconds'] as num?)?.toInt() ?? 1,
    breathingCue: BreathingCue.values.firstWhere(
      (c) => c.name == map['breathingCue'],
      orElse: () => BreathingCue.none,
    ),
    metronomeTickSource: map['metronomeTickSource'] as String? ?? '',
    displayLabel: map['displayLabel'] as String? ?? '',
    completesRep: map['completesRep'] as bool? ?? false,
  );
}

/// The full plan handed to native (design §1.2). The executor loops back to
/// `phases[0]` after the last phase; `isPreview` runs the list once then stops.
@immutable
class SessionPlan {
  const SessionPlan({
    required this.phases,
    required this.reminderEnabled,
    required this.reminderVoiceText,
    required this.breathingCueEnabled,
    required this.countdownSeconds,
    required this.isPreview,
  });

  final List<PlanPhase> phases; // ordered; executor loops to phases[0]
  final bool reminderEnabled;
  final String? reminderVoiceText; // Korean; null when reminder OFF or preview
  final bool breathingCueEnabled;
  final int countdownSeconds; // "3,2,1" prep; clamped 0..30
  final bool isPreview;

  Map<String, Object?> toMap() => {
    'phases': phases.map((p) => p.toMap()).toList(),
    'reminderEnabled': reminderEnabled,
    'reminderVoiceText': reminderVoiceText,
    'breathingCueEnabled': breathingCueEnabled,
    'countdownSeconds': countdownSeconds,
    'isPreview': isPreview,
  };

  factory SessionPlan.fromMap(Map<Object?, Object?> map) => SessionPlan(
    phases: ((map['phases'] as List?) ?? const [])
        .map((e) => PlanPhase.fromMap(Map<Object?, Object?>.from(e as Map)))
        .toList(),
    reminderEnabled: map['reminderEnabled'] as bool? ?? false,
    reminderVoiceText: map['reminderVoiceText'] as String?,
    breathingCueEnabled: map['breathingCueEnabled'] as bool? ?? false,
    countdownSeconds: (map['countdownSeconds'] as num?)?.toInt() ?? 0,
    isPreview: map['isPreview'] as bool? ?? false,
  );
}

/// Native → Dart authoritative progress snapshot (design §1.3). Flutter never
/// recomputes progress; it renders these fields directly.
@immutable
class SessionSnapshot {
  const SessionSnapshot({
    this.state = SessionState.idle,
    this.repCount = 0,
    this.currentPhaseLabel = '',
    this.currentPhaseType,
    this.remainingSecondsInPhase = 0,
    this.phaseDurationSeconds = 0,
    this.isPreview = false,
    this.message,
  });

  final SessionState state;
  final int repCount;
  final String currentPhaseLabel;
  final PhaseType? currentPhaseType; // null for lifecycle states with no phase
  final int remainingSecondsInPhase;
  final int phaseDurationSeconds;
  final bool isPreview;
  final String? message; // Korean error/unsupported string; otherwise null

  /// Decodes a snapshot map, tolerating missing optionals (design §1.3).
  factory SessionSnapshot.fromMap(Map<Object?, Object?> map) {
    final typeName = map['currentPhaseType'] as String?;
    PhaseType? phaseType;
    if (typeName != null) {
      for (final p in PhaseType.values) {
        if (p.name == typeName) {
          phaseType = p;
          break;
        }
      }
    }
    return SessionSnapshot(
      state: SessionState.values.firstWhere(
        (s) => s.name == map['state'],
        orElse: () => SessionState.idle,
      ),
      repCount: (map['repCount'] as num?)?.toInt() ?? 0,
      currentPhaseLabel: map['currentPhaseLabel'] as String? ?? '',
      currentPhaseType: phaseType,
      remainingSecondsInPhase:
          (map['remainingSecondsInPhase'] as num?)?.toInt() ?? 0,
      phaseDurationSeconds: (map['phaseDurationSeconds'] as num?)?.toInt() ?? 0,
      isPreview: map['isPreview'] as bool? ?? false,
      message: map['message'] as String?,
    );
  }
}

/// Resolves the metronome tick asset for a phase type (design §3.3):
/// active & breathingPreparation → tick_active; returnMovement → tick_return.
String _tickSourceFor(PhaseType type) =>
    type == PhaseType.returnMovement ? 'tick_return' : 'tick_active';

/// Converts an [Exercise] + [ExerciseSessionConfiguration] into a fully
/// resolved [SessionPlan] (design §3.3). This is the only place exercise
/// knowledge becomes a plan.
///
/// - Durations: `firstPhaseDuration` for the `active` phase, `secondPhaseDuration`
///   for the `returnMovement` phase, and the fixed [kBracingPrepSeconds] for a
///   `breathingPreparation` phase.
/// - `completesRep` is set on the `returnMovement` phase (standard) / the final
///   ascending phase (squat).
/// - `reminderVoiceText` is resolved only when `reminderEnabled && !isPreview`.
SessionPlan buildPlan(
  Exercise exercise,
  ExerciseSessionConfiguration cfg, {
  bool isPreview = false,
}) {
  final template = exercise.breathingPattern.template;
  final phases = <PlanPhase>[];
  for (final phase in template) {
    final int duration;
    switch (phase.type) {
      case PhaseType.active:
        duration = cfg.firstPhaseDuration;
      case PhaseType.returnMovement:
        duration = cfg.secondPhaseDuration;
      case PhaseType.breathingPreparation:
        duration = kBracingPrepSeconds;
    }
    phases.add(
      PlanPhase(
        type: phase.type,
        durationSeconds: duration,
        breathingCue: phase.breathingCue,
        metronomeTickSource: _tickSourceFor(phase.type),
        displayLabel: phase.displayName,
        completesRep: phase.type == PhaseType.returnMovement,
      ),
    );
  }

  final resolveReminder = cfg.reminderEnabled && !isPreview;

  return SessionPlan(
    phases: phases,
    reminderEnabled: cfg.reminderEnabled,
    reminderVoiceText: resolveReminder ? exercise.reminderText : null,
    breathingCueEnabled: cfg.breathingCueEnabled,
    countdownSeconds: kCountdownSeconds.clamp(0, 30),
    isPreview: isPreview,
  );
}
