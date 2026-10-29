import 'package:flutter/foundation.dart';

/// The kind of a phase inside an exercise's repetition cycle. Serialized across
/// the Dart ↔ Native channel as the enum's lowercase `name` (design §1.1).
enum PhaseType { active, returnMovement, breathingPreparation }

/// Breathing instruction attached to a phase. `hold`/`none` are both audibly
/// silent; they differ only in intent (design §1.1). Serialized as `name`.
enum BreathingCue { inhale, exhale, hold, none }

/// One ordered phase of an exercise's breathing pattern template. This is the
/// single source of truth for the phase's action-language label (finding #12).
@immutable
class ExercisePhase {
  const ExercisePhase({
    required this.id,
    required this.type,
    required this.displayName,
    required this.breathingCue,
    this.defaultBeatCount,
  });

  final String id; // 'active' | 'return' | 'bracing' (unique within a plan)
  final PhaseType type;
  final String displayName; // action language, e.g. "밀기"
  final BreathingCue breathingCue;

  /// Catalog default beat count; null for the non-adjustable bracing phase.
  final int? defaultBeatCount;
}

/// Per-exercise beat counts of the two adjustable phases (design §1.3).
@immutable
class PhaseBeats {
  const PhaseBeats(this.first, this.second);

  final int first;
  final int second;

  @override
  bool operator ==(Object other) =>
      other is PhaseBeats && other.first == first && other.second == second;

  @override
  int get hashCode => Object.hash(first, second);

  @override
  String toString() => 'PhaseBeats($first, $second)';
}

/// The ordered phase template for an exercise, expressed purely as data
/// (design §3.1, AC-14.2/AC-5.1). `standard` is the two-phase
/// active→returnMovement cycle; `bracing` adds a leading breathingPreparation
/// phase (squat). No code branches on exercise id — the pattern carries the
/// difference.
@immutable
class BreathingPattern {
  const BreathingPattern._(this.template);

  /// Two-phase pattern: active (exhale) → returnMovement (inhale).
  BreathingPattern.standard({
    required String firstPhaseLabel,
    required String secondPhaseLabel,
    required int firstPhaseBeats,
    required int secondPhaseBeats,
  }) : this._(<ExercisePhase>[
         ExercisePhase(
           id: 'active',
           type: PhaseType.active,
           displayName: firstPhaseLabel,
           breathingCue: BreathingCue.exhale,
           defaultBeatCount: firstPhaseBeats,
         ),
         ExercisePhase(
           id: 'return',
           type: PhaseType.returnMovement,
           displayName: secondPhaseLabel,
           breathingCue: BreathingCue.inhale,
           defaultBeatCount: secondPhaseBeats,
         ),
       ]);

  /// Three-phase squat pattern: breathingPreparation (inhale) →
  /// active/descend (none) → returnMovement/ascend (exhale).
  BreathingPattern.bracing({
    required String preparationLabel,
    required String descendLabel,
    required String ascendLabel,
    required int descendBeats,
    required int ascendBeats,
  }) : this._(<ExercisePhase>[
         ExercisePhase(
           id: 'bracing',
           type: PhaseType.breathingPreparation,
           displayName: preparationLabel,
           breathingCue: BreathingCue.inhale,
         ),
         ExercisePhase(
           id: 'active',
           type: PhaseType.active,
           displayName: descendLabel,
           breathingCue: BreathingCue.none,
           defaultBeatCount: descendBeats,
         ),
         ExercisePhase(
           id: 'return',
           type: PhaseType.returnMovement,
           displayName: ascendLabel,
           breathingCue: BreathingCue.exhale,
           defaultBeatCount: ascendBeats,
         ),
       ]);

  /// Ordered phases that define types, cues, and labels as DATA.
  final List<ExercisePhase> template;

  /// First non-preparation phase (the `active` phase). Source of the first
  /// action-language label.
  ExercisePhase get firstNonPrepPhase =>
      template.firstWhere((p) => p.type != PhaseType.breathingPreparation);

  /// Second non-preparation phase (the `returnMovement` phase). Source of the
  /// second action-language label.
  ExercisePhase get secondNonPrepPhase => template
      .where((p) => p.type != PhaseType.breathingPreparation)
      .elementAt(1);
}

/// A single exercise. The breathing pattern carries the phase order, cues, and
/// action-language labels; the first/second phase labels are DERIVED getters
/// over the template so there is one source of truth (finding #12 — do not
/// also store the labels here).
@immutable
class Exercise {
  const Exercise({
    required this.id,
    required this.name,
    required this.breathingPattern,
    this.reminderText,
  });

  final String id; // 'chestPress', 'latPulldown', …
  final String name; // Korean display name for settings/session header
  final BreathingPattern breathingPattern;
  final String? reminderText; // Korean reminder voice phrase

  /// Action-language label of the first (active) phase, read from the template.
  String get firstPhaseLabel => breathingPattern.firstNonPrepPhase.displayName;

  /// Action-language label of the second (returnMovement) phase, read from the
  /// template.
  String get secondPhaseLabel =>
      breathingPattern.secondNonPrepPhase.displayName;

  /// Catalog default beats of the two adjustable phases, read from the
  /// template (single source of truth, design §1.4).
  PhaseBeats get defaultBeats => PhaseBeats(
    breathingPattern.firstNonPrepPhase.defaultBeatCount ?? 1,
    breathingPattern.secondNonPrepPhase.defaultBeatCount ?? 1,
  );
}

/// The 7-exercise MVP catalog (FR-2, NFR-2). Adding an eighth is a single list
/// entry; nothing branches on id. Replaces the old `ExerciseCatalog`.
abstract final class ExerciseRepository {
  static final items = <Exercise>[
    Exercise(
      id: 'chestPress',
      name: '체스트 프레스',
      breathingPattern: BreathingPattern.standard(
        firstPhaseLabel: '밀기',
        secondPhaseLabel: '돌아오기',
        firstPhaseBeats: 1,
        secondPhaseBeats: 2,
      ),
      reminderText: '가슴을 펴고 바를 밀어낼 준비를 하세요',
    ),
    Exercise(
      id: 'latPulldown',
      name: '랫 풀다운',
      breathingPattern: BreathingPattern.standard(
        firstPhaseLabel: '당기기',
        secondPhaseLabel: '돌아오기',
        firstPhaseBeats: 1,
        secondPhaseBeats: 2,
      ),
      reminderText: '바를 잡고 끌어내릴 준비를 하세요',
    ),
    Exercise(
      id: 'shoulderPress',
      name: '숄더 프레스',
      breathingPattern: BreathingPattern.standard(
        firstPhaseLabel: '밀어올리기',
        secondPhaseLabel: '내려오기',
        firstPhaseBeats: 1,
        secondPhaseBeats: 2,
      ),
      reminderText: '어깨를 펴고 위로 밀어올릴 준비를 하세요',
    ),
    Exercise(
      id: 'legPress',
      name: '레그 프레스',
      breathingPattern: BreathingPattern.standard(
        firstPhaseLabel: '밀기',
        secondPhaseLabel: '돌아오기',
        firstPhaseBeats: 1,
        secondPhaseBeats: 2,
      ),
      reminderText: '발을 디디고 밀어낼 준비를 하세요',
    ),
    Exercise(
      id: 'legCurl',
      name: '레그 컬',
      breathingPattern: BreathingPattern.standard(
        firstPhaseLabel: '다리 접기',
        secondPhaseLabel: '다리 펴기',
        firstPhaseBeats: 1,
        secondPhaseBeats: 2,
      ),
      reminderText: '다리를 걸고 접을 준비를 하세요',
    ),
    Exercise(
      id: 'bicepCurl',
      name: '바이셉 컬',
      breathingPattern: BreathingPattern.standard(
        firstPhaseLabel: '팔 접기',
        secondPhaseLabel: '팔 내리기',
        firstPhaseBeats: 1,
        secondPhaseBeats: 2,
      ),
      reminderText: '팔을 내리고 들어올릴 준비를 하세요',
    ),
    Exercise(
      id: 'squat',
      name: '스쿼트',
      breathingPattern: BreathingPattern.bracing(
        preparationLabel: '숨 참기 준비',
        descendLabel: '내려가기',
        ascendLabel: '올라오기',
        descendBeats: 3,
        ascendBeats: 1,
      ),
      reminderText: '숨을 들이마시고 앉을 준비를 하세요',
    ),
  ];

  static Exercise get first => items.first;

  static Exercise byId(String id) =>
      items.firstWhere((e) => e.id == id, orElse: () => first);

  static String resolveId(String? id) =>
      items.any((e) => e.id == id) ? id! : first.id;
}

/// User-chosen session configuration on the beat grid (design §1.3).
///
/// The rhythm interval is stored canonically as integer tenths of a second
/// (5..20 → 0.5–2.0 s) so 0.1-step changes never accumulate float error.
/// Beat counts are stored per exercise; the interval, countdown and toggles
/// are global. The constructor clamps every value and never throws.
@immutable
class ExerciseSessionConfiguration {
  ExerciseSessionConfiguration({
    String? exerciseId,
    double beatIntervalSeconds = defaultBeatIntervalSeconds,
    int? beatIntervalTenths,
    Map<String, PhaseBeats> phaseBeatCounts = const {},
    int countdownSeconds = defaultCountdownSeconds,
    this.reminderEnabled = false,
    this.breathingCueEnabled = true,
  }) : exerciseId = ExerciseRepository.resolveId(exerciseId),
       beatIntervalTenths =
           (beatIntervalTenths ??
                   (beatIntervalSeconds.isFinite
                       ? (beatIntervalSeconds.clamp(0.0, 100.0) * 10).round()
                       : 10))
               .clamp(beatIntervalMinTenths, beatIntervalMaxTenths),
       phaseBeatCounts = _sanitizeBeats(phaseBeatCounts),
       countdownSeconds = countdownSeconds.clamp(countdownMin, countdownMax);

  final String exerciseId;

  /// Canonical rhythm interval in tenths of a second, 5..20.
  final int beatIntervalTenths;

  /// Per-exercise beat overrides; unmodifiable, known ids only, clamped 1..5.
  final Map<String, PhaseBeats> phaseBeatCounts;

  /// User start countdown in seconds, 0..15 (0 = no countdown).
  final int countdownSeconds;
  final bool reminderEnabled;
  final bool breathingCueEnabled;

  static const beatIntervalMinTenths = 5;
  static const beatIntervalMaxTenths = 20;
  static const defaultBeatIntervalSeconds = 1.0;
  static const beatCountMin = 1;
  static const beatCountMax = 5;
  static const countdownMin = 0;
  static const countdownMax = 15;
  static const defaultCountdownSeconds = 5;

  /// Rhythm interval (리듬 간격) in seconds; exactly what goes into the plan.
  double get beatIntervalSeconds => beatIntervalTenths / 10;

  /// Beats of the selected exercise: user override ?? catalog default.
  PhaseBeats get phaseBeats =>
      phaseBeatCounts[exerciseId] ??
      ExerciseRepository.byId(exerciseId).defaultBeats;

  int get firstPhaseBeatCount => phaseBeats.first; // spec §20 accessor
  int get secondPhaseBeatCount => phaseBeats.second; // spec §20 accessor

  static int _clampBeat(int v) => v.clamp(beatCountMin, beatCountMax);

  static Map<String, PhaseBeats> _sanitizeBeats(Map<String, PhaseBeats> raw) {
    final out = <String, PhaseBeats>{};
    raw.forEach((id, beats) {
      if (ExerciseRepository.items.any((e) => e.id == id)) {
        out[id] = PhaseBeats(_clampBeat(beats.first), _clampBeat(beats.second));
      }
    });
    return Map.unmodifiable(out);
  }

  static int? _intOrNull(Object? v) {
    if (v is! num || !v.isFinite) return null;
    return v.clamp(-1000, 1000).round();
  }

  /// Decodes a persisted settings map tolerantly (design §1.3 table). Old
  /// per-phase seconds keys are ignored (design §7).
  factory ExerciseSessionConfiguration.fromMap(Map<Object?, Object?> values) {
    final interval = values['beatIntervalSeconds'];
    final beats = <String, PhaseBeats>{};
    final rawBeats = values['phaseBeatCounts'];
    if (rawBeats is Map) {
      rawBeats.forEach((key, value) {
        if (key is! String || value is! List || value.length != 2) return;
        final first = _intOrNull(value[0]);
        final second = _intOrNull(value[1]);
        if (first == null || second == null) return;
        beats[key] = PhaseBeats(first, second);
      });
    }
    final exerciseId = values['exerciseId'];
    final reminder = values['reminderEnabled'];
    final cue = values['breathingCueEnabled'];
    return ExerciseSessionConfiguration(
      exerciseId: exerciseId is String ? exerciseId : null,
      beatIntervalSeconds: interval is num
          ? interval.toDouble()
          : defaultBeatIntervalSeconds,
      phaseBeatCounts: beats,
      countdownSeconds:
          _intOrNull(values['countdownSeconds']) ?? defaultCountdownSeconds,
      reminderEnabled: reminder is bool ? reminder : false,
      breathingCueEnabled: cue is bool ? cue : true,
    );
  }

  Map<String, Object> toMap() => {
    'exerciseId': exerciseId,
    'beatIntervalSeconds': beatIntervalSeconds,
    'phaseBeatCounts': {
      for (final e in phaseBeatCounts.entries)
        e.key: [e.value.first, e.value.second],
    },
    'countdownSeconds': countdownSeconds,
    'reminderEnabled': reminderEnabled,
    'breathingCueEnabled': breathingCueEnabled,
  };

  ExerciseSessionConfiguration copyWith({
    String? exerciseId,
    int? beatIntervalTenths,
    int? countdownSeconds,
    bool? reminderEnabled,
    bool? breathingCueEnabled,
  }) => ExerciseSessionConfiguration(
    exerciseId: exerciseId ?? this.exerciseId,
    beatIntervalTenths: beatIntervalTenths ?? this.beatIntervalTenths,
    phaseBeatCounts: phaseBeatCounts,
    countdownSeconds: countdownSeconds ?? this.countdownSeconds,
    reminderEnabled: reminderEnabled ?? this.reminderEnabled,
    breathingCueEnabled: breathingCueEnabled ?? this.breathingCueEnabled,
  );

  /// Sets the beat counts of the CURRENTLY SELECTED exercise only.
  ExerciseSessionConfiguration withPhaseBeats({int? first, int? second}) {
    final current = phaseBeats;
    return ExerciseSessionConfiguration(
      exerciseId: exerciseId,
      beatIntervalTenths: beatIntervalTenths,
      phaseBeatCounts: {
        ...phaseBeatCounts,
        exerciseId: PhaseBeats(
          first ?? current.first,
          second ?? current.second,
        ),
      },
      countdownSeconds: countdownSeconds,
      reminderEnabled: reminderEnabled,
      breathingCueEnabled: breathingCueEnabled,
    );
  }
}
