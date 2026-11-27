import 'package:flutter/foundation.dart';

import 'exercise.dart';

/// App-policy gap between the reminder, countdown and first workout phase
/// (spec §13, design §2). Never user-exposed or persisted; shipped to native
/// as `SessionPlan.transitionIntervalSeconds`.
const Duration workoutTransitionInterval = Duration(seconds: 1);

/// The session lifecycle state reported by native (design §1.1). Serialized as
/// the enum's lowercase `name`. `unsupported` is emitted only by the Android
/// stub; `completed` is reserved for a future fixed-rep mode (not reached in
/// MVP) and renders like `stopped`.
enum SessionState {
  idle,
  reminder,
  transition,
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

/// Purpose of a `transition` state, defined by what follows it: the countdown
/// (`afterReminder`) or the first workout phase (`beforeWorkout`) (design §1.1).
enum TransitionType { afterReminder, beforeWorkout }

double _toDouble(Object? v, double fallback) =>
    v is num && v.isFinite ? v.toDouble() : fallback;

/// A single fully-resolved phase shipped to native (design §1.6). Native runs
/// every phase identically and computes `beatIntervalSeconds × beatCount`; it
/// carries no exercise identifier (`id` is a generic position id).
@immutable
class WorkoutPhase {
  const WorkoutPhase({
    required this.id,
    required this.type,
    required this.displayName,
    required this.beatCount,
    required this.breathingCue,
    required this.metronomeTickSource,
    required this.completesRep,
  });

  final String id; // 'active' | 'return' | 'bracing'
  final PhaseType type; // active | returnMovement | breathingPreparation
  final String displayName; // action-language label native echoes back
  final int beatCount; // 1..5
  final BreathingCue breathingCue; // inhale | exhale | hold | none
  final String metronomeTickSource; // asset key, e.g. "tick_active"
  final bool completesRep; // true on the phase that increments the rep count

  Map<String, Object> toMap() => {
    'id': id,
    'type': type.name,
    'displayName': displayName,
    'beatCount': beatCount,
    'breathingCue': breathingCue.name,
    'metronomeTickSource': metronomeTickSource,
    'completesRep': completesRep,
  };

  factory WorkoutPhase.fromMap(Map<Object?, Object?> map) => WorkoutPhase(
    id: map['id'] as String? ?? '',
    type: PhaseType.values.firstWhere(
      (p) => p.name == map['type'],
      orElse: () => PhaseType.active,
    ),
    displayName: map['displayName'] as String? ?? '',
    beatCount: (map['beatCount'] as num?)?.toInt() ?? 1,
    breathingCue: BreathingCue.values.firstWhere(
      (c) => c.name == map['breathingCue'],
      orElse: () => BreathingCue.none,
    ),
    metronomeTickSource: map['metronomeTickSource'] as String? ?? '',
    completesRep: map['completesRep'] as bool? ?? false,
  );
}

/// The full plan handed to native (design §1.6). The executor loops back to
/// `phases[0]` after the last phase; `isPreview` runs the list once then stops.
@immutable
class SessionPlan {
  const SessionPlan({
    required this.beatIntervalSeconds,
    required this.countdownSeconds,
    required this.phases,
    required this.breathingCueEnabled,
    required this.reminderEnabled,
    required this.reminderMessages,
    required this.isPreview,
    required this.transitionIntervalSeconds,
  });

  final double beatIntervalSeconds; // 0.5..2.0, one decimal
  final int countdownSeconds; // 0..15
  final List<WorkoutPhase> phases; // ordered; executor loops to phases[0]
  final bool breathingCueEnabled;
  final bool reminderEnabled;
  final List<String> reminderMessages; // ordered cue texts; [] when OFF/preview
  final bool isPreview;
  final double transitionIntervalSeconds; // app policy (1.0), never user set

  Map<String, Object?> toMap() => {
    'beatIntervalSeconds': beatIntervalSeconds,
    'countdownSeconds': countdownSeconds,
    'transitionIntervalSeconds': transitionIntervalSeconds,
    'breathingCueEnabled': breathingCueEnabled,
    'reminderEnabled': reminderEnabled,
    'reminderMessages': List<String>.of(reminderMessages),
    'isPreview': isPreview,
    'phases': phases.map((p) => p.toMap()).toList(),
  };

  /// Tolerant decoder (tests only; native does the authoritative validation).
  factory SessionPlan.fromMap(Map<Object?, Object?> map) => SessionPlan(
    beatIntervalSeconds: _toDouble(map['beatIntervalSeconds'], 1.0),
    countdownSeconds: (map['countdownSeconds'] as num?)?.toInt() ?? 0,
    phases: ((map['phases'] as List?) ?? const [])
        .map((e) => WorkoutPhase.fromMap(Map<Object?, Object?>.from(e as Map)))
        .toList(),
    breathingCueEnabled: map['breathingCueEnabled'] as bool? ?? false,
    reminderEnabled: map['reminderEnabled'] as bool? ?? false,
    reminderMessages:
        (map['reminderMessages'] as List?)?.whereType<String>().toList() ??
        const [],
    isPreview: map['isPreview'] as bool? ?? false,
    transitionIntervalSeconds: _toDouble(
      map['transitionIntervalSeconds'],
      workoutTransitionInterval.inMilliseconds / 1000,
    ),
  );
}

/// Native → Dart authoritative progress snapshot (design §1.7). Flutter never
/// recomputes progress; it renders these fields directly. All timing fields
/// are optional on decode and default to 0.
@immutable
class SessionSnapshot {
  const SessionSnapshot({
    this.state = SessionState.idle,
    this.repCount = 0,
    this.currentPhaseId = '',
    this.currentPhaseLabel = '',
    this.currentPhaseType,
    this.transitionType,
    this.countdownRemaining = 0,
    this.currentBeat = 0,
    this.beatTotal = 0,
    this.beatIntervalMs = 0,
    this.phaseDurationMs = 0,
    this.phaseRemainingMs = 0,
    this.phaseStartedAtMs = 0,
    this.phaseEndsAtMs = 0,
    this.isPreview = false,
    this.message,
    this.reminderCueIndex = 0,
    this.reminderCueCount = 0,
    this.reminderCueText,
  });

  final SessionState state;
  final int repCount;
  final String currentPhaseId;
  final String currentPhaseLabel;
  final PhaseType? currentPhaseType; // null for lifecycle states with no phase
  final TransitionType? transitionType; // set in `transition` (and paused)
  final int countdownRemaining; // N..1 in `countdown`
  final int currentBeat; // 1-based; only in workout phase states
  final int beatTotal; // phase beatCount; only in workout phase states
  final int beatIntervalMs;
  final int phaseDurationMs;
  final int phaseRemainingMs;
  final int phaseStartedAtMs; // Unix epoch ms
  final int phaseEndsAtMs; // Unix epoch ms
  final bool isPreview;
  final String? message; // Korean error/unsupported string; otherwise null
  final int reminderCueIndex; // 0-based cue being spoken; only in `reminder`
  final int reminderCueCount; // number of cues; only in `reminder`
  final String? reminderCueText; // cue being spoken; only in `reminder`

  /// Decodes a snapshot map, tolerating missing optionals (design §1.7).
  factory SessionSnapshot.fromMap(Map<Object?, Object?> map) {
    final typeName = map['currentPhaseType'] as String?;
    PhaseType? phaseType;
    for (final p in PhaseType.values) {
      if (p.name == typeName) {
        phaseType = p;
        break;
      }
    }
    final transitionName = map['transitionType'] as String?;
    TransitionType? transitionType;
    for (final t in TransitionType.values) {
      if (t.name == transitionName) {
        transitionType = t;
        break;
      }
    }
    int intOf(String key) => (map[key] as num?)?.toInt() ?? 0;
    return SessionSnapshot(
      state: SessionState.values.firstWhere(
        (s) => s.name == map['state'],
        orElse: () => SessionState.idle,
      ),
      repCount: intOf('repCount'),
      currentPhaseId: map['currentPhaseId'] as String? ?? '',
      currentPhaseLabel: map['currentPhaseLabel'] as String? ?? '',
      currentPhaseType: phaseType,
      transitionType: transitionType,
      countdownRemaining: intOf('countdownRemaining'),
      currentBeat: intOf('currentBeat'),
      beatTotal: intOf('beatTotal'),
      beatIntervalMs: intOf('beatIntervalMs'),
      phaseDurationMs: intOf('phaseDurationMs'),
      phaseRemainingMs: intOf('phaseRemainingMs'),
      phaseStartedAtMs: intOf('phaseStartedAtMs'),
      phaseEndsAtMs: intOf('phaseEndsAtMs'),
      isPreview: map['isPreview'] as bool? ?? false,
      message: map['message'] as String?,
      reminderCueIndex: intOf('reminderCueIndex'),
      reminderCueCount: intOf('reminderCueCount'),
      reminderCueText: map['reminderCueText'] is String
          ? map['reminderCueText'] as String
          : null,
    );
  }
}

/// Resolves the metronome tick asset for a phase type (design §3.3):
/// active → tick_active; returnMovement → tick_return; breathingPreparation →
/// '' (no tick, only the breathing cue; native treats it as a silent no-op).
String _tickSourceFor(PhaseType type) => switch (type) {
  PhaseType.active => 'tick_active',
  PhaseType.returnMovement => 'tick_return',
  PhaseType.breathingPreparation => '',
};

/// Converts an [Exercise] + [ExerciseSessionConfiguration] into a fully
/// resolved [SessionPlan] (design §1.6). This is the only place exercise
/// knowledge becomes a plan.
///
/// - Beats: `firstPhaseBeatCount` for the `active` phase, `secondPhaseBeatCount`
///   for the `returnMovement` phase, and `prepPhaseBeatCount` for a
///   `breathingPreparation` phase (user ratio 1..5, default 2). Native owns duration math.
/// - `completesRep` is set on the `returnMovement` phase.
/// - `transitionIntervalSeconds` always comes from [workoutTransitionInterval].
/// - `reminderMessages` is filled only when `reminderEnabled && !isPreview`.
SessionPlan buildPlan(
  Exercise exercise,
  ExerciseSessionConfiguration cfg, {
  bool isPreview = false,
}) {
  if (exercise.isCadence) return _buildCadencePlan(exercise, cfg, isPreview);
  final phases = <WorkoutPhase>[
    for (final phase in exercise.breathingPattern.template)
      WorkoutPhase(
        id: phase.id,
        type: phase.type,
        displayName: phase.displayName,
        beatCount: switch (phase.type) {
          PhaseType.active => cfg.firstPhaseBeatCount,
          PhaseType.returnMovement => cfg.secondPhaseBeatCount,
          PhaseType.breathingPreparation => cfg.prepPhaseBeatCount,
        },
        breathingCue: phase.breathingCue,
        metronomeTickSource: _tickSourceFor(phase.type),
        completesRep: phase.type == PhaseType.returnMovement,
      ),
  ];

  final resolveReminder = cfg.reminderEnabled && !isPreview;

  return SessionPlan(
    beatIntervalSeconds: cfg.beatIntervalSeconds,
    countdownSeconds: cfg.countdownSeconds,
    phases: phases,
    breathingCueEnabled: cfg.breathingCueEnabled,
    reminderEnabled: cfg.reminderEnabled,
    reminderMessages: resolveReminder ? exercise.reminderMessages : const [],
    isPreview: isPreview,
    transitionIntervalSeconds: workoutTransitionInterval.inMilliseconds / 1000,
  );
}

/// Cadence (running) plan: one silent single-beat phase looped by native. The
/// interval is exact (`120 / spm`, one tick per two steps) — never rounded to
/// the 0.1 s grid used by rep exercises. No breathing, reminder or rep speech.
SessionPlan _buildCadencePlan(
  Exercise exercise,
  ExerciseSessionConfiguration cfg,
  bool isPreview,
) {
  final phase = exercise.breathingPattern.firstNonPrepPhase;
  return SessionPlan(
    beatIntervalSeconds: RunningCadence.tickIntervalSeconds(cfg.runningCadence),
    countdownSeconds: cfg.countdownSeconds,
    phases: [
      WorkoutPhase(
        id: phase.id,
        type: phase.type,
        displayName: phase.displayName,
        beatCount: 1,
        breathingCue: BreathingCue.none,
        metronomeTickSource: _tickSourceFor(phase.type),
        completesRep: false,
      ),
    ],
    breathingCueEnabled: false,
    reminderEnabled: false,
    reminderMessages: const [],
    isPreview: isPreview,
    transitionIntervalSeconds: workoutTransitionInterval.inMilliseconds / 1000,
  );
}
