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
    required this.type,
    required this.displayName,
    required this.breathingCue,
  });

  final PhaseType type;
  final String displayName; // action language, e.g. "밀기"
  final BreathingCue breathingCue;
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
  }) : this._(<ExercisePhase>[
         ExercisePhase(
           type: PhaseType.active,
           displayName: firstPhaseLabel,
           breathingCue: BreathingCue.exhale,
         ),
         ExercisePhase(
           type: PhaseType.returnMovement,
           displayName: secondPhaseLabel,
           breathingCue: BreathingCue.inhale,
         ),
       ]);

  /// Three-phase squat pattern: breathingPreparation (inhale) →
  /// active/descend (none) → returnMovement/ascend (exhale).
  BreathingPattern.bracing({
    required String preparationLabel,
    required String descendLabel,
    required String ascendLabel,
  }) : this._(<ExercisePhase>[
         ExercisePhase(
           type: PhaseType.breathingPreparation,
           displayName: preparationLabel,
           breathingCue: BreathingCue.inhale,
         ),
         ExercisePhase(
           type: PhaseType.active,
           displayName: descendLabel,
           breathingCue: BreathingCue.none,
         ),
         ExercisePhase(
           type: PhaseType.returnMovement,
           displayName: ascendLabel,
           breathingCue: BreathingCue.exhale,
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
      ),
      reminderText: '가슴을 펴고 바를 밀어낼 준비를 하세요',
    ),
    Exercise(
      id: 'latPulldown',
      name: '랫 풀다운',
      breathingPattern: BreathingPattern.standard(
        firstPhaseLabel: '당기기',
        secondPhaseLabel: '돌아오기',
      ),
      reminderText: '바를 잡고 끌어내릴 준비를 하세요',
    ),
    Exercise(
      id: 'shoulderPress',
      name: '숄더 프레스',
      breathingPattern: BreathingPattern.standard(
        firstPhaseLabel: '밀어올리기',
        secondPhaseLabel: '내려오기',
      ),
      reminderText: '어깨를 펴고 위로 밀어올릴 준비를 하세요',
    ),
    Exercise(
      id: 'legPress',
      name: '레그 프레스',
      breathingPattern: BreathingPattern.standard(
        firstPhaseLabel: '밀기',
        secondPhaseLabel: '돌아오기',
      ),
      reminderText: '발을 디디고 밀어낼 준비를 하세요',
    ),
    Exercise(
      id: 'legCurl',
      name: '레그 컬',
      breathingPattern: BreathingPattern.standard(
        firstPhaseLabel: '다리 접기',
        secondPhaseLabel: '다리 펴기',
      ),
      reminderText: '다리를 걸고 접을 준비를 하세요',
    ),
    Exercise(
      id: 'bicepCurl',
      name: '바이셉 컬',
      breathingPattern: BreathingPattern.standard(
        firstPhaseLabel: '팔 접기',
        secondPhaseLabel: '팔 내리기',
      ),
      reminderText: '팔을 내리고 들어올릴 준비를 하세요',
    ),
    Exercise(
      id: 'squat',
      name: '스쿼트',
      breathingPattern: BreathingPattern.bracing(
        preparationLabel: '숨 참기 준비',
        descendLabel: '앉기',
        ascendLabel: '일어서기',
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

/// User-chosen session configuration (design §3.4). Integer seconds only; no
/// half-second / mode / order fields remain. Persisted via loadSettings/
/// saveSettings; old persisted keys are discarded to defaults on load.
@immutable
class ExerciseSessionConfiguration {
  ExerciseSessionConfiguration({
    String? exerciseId,
    int firstPhaseDuration = defaultFirstPhaseDuration,
    int secondPhaseDuration = defaultSecondPhaseDuration,
    this.reminderEnabled = false,
    this.breathingCueEnabled = true,
  }) : exerciseId = ExerciseRepository.resolveId(exerciseId),
       firstPhaseDuration = firstPhaseDuration.clamp(
         firstPhaseMin,
         firstPhaseMax,
       ),
       secondPhaseDuration = secondPhaseDuration.clamp(
         secondPhaseMin,
         secondPhaseMax,
       );

  final String exerciseId;
  final int firstPhaseDuration; // integer seconds, clamp 1..10
  final int secondPhaseDuration; // integer seconds, clamp 1..15
  final bool reminderEnabled;
  final bool breathingCueEnabled;

  static const firstPhaseMin = 1;
  static const firstPhaseMax = 10;
  static const secondPhaseMin = 1;
  static const secondPhaseMax = 15;

  static const defaultFirstPhaseDuration = 2;
  static const defaultSecondPhaseDuration = 3;

  /// Decodes a persisted settings map. Old keys (`contractionHalf`,
  /// `releaseHalf`, `contractionFirst`, `mode`, `preparation`) have no clean
  /// migration and are ignored; a map lacking the new keys yields defaults
  /// (design §3.4).
  factory ExerciseSessionConfiguration.fromMap(Map<Object?, Object?> values) {
    return ExerciseSessionConfiguration(
      exerciseId: values['exerciseId'] as String?,
      firstPhaseDuration:
          (values['firstPhaseDuration'] as num?)?.toInt() ??
          defaultFirstPhaseDuration,
      secondPhaseDuration:
          (values['secondPhaseDuration'] as num?)?.toInt() ??
          defaultSecondPhaseDuration,
      reminderEnabled: values['reminderEnabled'] as bool? ?? false,
      breathingCueEnabled: values['breathingCueEnabled'] as bool? ?? true,
    );
  }

  Map<String, Object> toMap() => {
    'exerciseId': exerciseId,
    'firstPhaseDuration': firstPhaseDuration,
    'secondPhaseDuration': secondPhaseDuration,
    'reminderEnabled': reminderEnabled,
    'breathingCueEnabled': breathingCueEnabled,
  };

  ExerciseSessionConfiguration copyWith({
    String? exerciseId,
    int? firstPhaseDuration,
    int? secondPhaseDuration,
    bool? reminderEnabled,
    bool? breathingCueEnabled,
  }) => ExerciseSessionConfiguration(
    exerciseId: exerciseId ?? this.exerciseId,
    firstPhaseDuration: firstPhaseDuration ?? this.firstPhaseDuration,
    secondPhaseDuration: secondPhaseDuration ?? this.secondPhaseDuration,
    reminderEnabled: reminderEnabled ?? this.reminderEnabled,
    breathingCueEnabled: breathingCueEnabled ?? this.breathingCueEnabled,
  );
}
