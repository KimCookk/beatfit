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

  /// Catalog default beat count of an adjustable phase.
  final int? defaultBeatCount;
}

/// One reminder sentence (spec §26). `id` is stable content identity for a
/// future pre-recorded/i18n implementation (spec §25); `text` is the exact
/// Korean sentence spoken and shown. Pure data — no audio knowledge.
@immutable
class ReminderCue {
  const ReminderCue({required this.id, required this.text});

  final String id; // snake_case, e.g. 'lat_pulldown_setup_chest'
  final String text; // verbatim spec §10–16 sentence

  @override
  bool operator ==(Object other) =>
      other is ReminderCue && other.id == id && other.text == text;

  @override
  int get hashCode => Object.hash(id, text);

  @override
  String toString() => 'ReminderCue($id)';
}

/// Per-exercise beat counts of the adjustable phases (design §1.3). [prep] is
/// the breathingPreparation ratio; it only matters for exercises whose pattern
/// has a preparation phase and defaults to [defaultPrep] otherwise.
@immutable
class PhaseBeats {
  const PhaseBeats(this.first, this.second, [this.prep = defaultPrep]);
  static const defaultPrep = 2;
  final int first;
  final int second;
  final int prep;
  @override
  bool operator ==(Object other) =>
      other is PhaseBeats &&
      other.first == first &&
      other.second == second &&
      other.prep == prep;
  @override
  int get hashCode => Object.hash(first, second, prep);
  @override
  String toString() => 'PhaseBeats($first, $second, $prep)';
}

/// The ordered phase template for an exercise, expressed purely as data
/// (design §3.1, AC-14.2/AC-5.1). `standard` is the two-phase
/// active→returnMovement cycle; `bracing` adds a leading breathingPreparation
/// phase (squat). No code branches on exercise id — the pattern carries the
/// difference.
@immutable
class BreathingPattern {
  const BreathingPattern._(this.template, {this.isCadence = false});

  /// Single-phase pattern for cadence exercises (running): one silent tick per
  /// plan loop, no rep counting. The tick interval comes from the cadence.
  BreathingPattern.cadence({required String label})
    : this._(<ExercisePhase>[
        ExercisePhase(
          id: 'active',
          type: PhaseType.active,
          displayName: label,
          breathingCue: BreathingCue.none,
          defaultBeatCount: 1,
        ),
      ], isCadence: true);

  /// True for cadence patterns; their template has exactly one phase, so the
  /// second-phase getters below must not be used.
  final bool isCadence;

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
    int prepBeats = PhaseBeats.defaultPrep,
  }) : this._(<ExercisePhase>[
         ExercisePhase(
           id: 'bracing',
           type: PhaseType.breathingPreparation,
           displayName: preparationLabel,
           breathingCue: BreathingCue.inhale,
           defaultBeatCount: prepBeats,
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

  /// The breathingPreparation phase, or null when the pattern has none.
  ExercisePhase? get preparationPhase {
    for (final p in template) {
      if (p.type == PhaseType.breathingPreparation) return p;
    }
    return null;
  }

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
    this.reminders = const <ReminderCue>[],
  });

  final String id; // 'chestPress', 'latPulldown', …
  final String name; // Korean display name for settings/session header
  final BreathingPattern breathingPattern;

  /// Reminder cues in spoken order: 1 자세 세팅, 2 안정 포인트, 3 움직임
  /// 이미지 Cue, 4 추가 사항 (spec §6). Empty means no reminder content.
  final List<ReminderCue> reminders;

  /// Cue texts in spoken order; what `buildPlan` ships (spec §24).
  List<String> get reminderMessages =>
      List.unmodifiable([for (final c in reminders) c.text]);

  /// Action-language label of the first (active) phase, read from the template.
  String get firstPhaseLabel => breathingPattern.firstNonPrepPhase.displayName;

  /// Action-language label of the second (returnMovement) phase, read from the
  /// template.
  String get secondPhaseLabel =>
      isCadence ? '' : breathingPattern.secondNonPrepPhase.displayName;

  /// True for cadence exercises (running): metronome ticks at a cadence, no
  /// reps and no breathing cues.
  bool get isCadence => breathingPattern.isCadence;

  /// Catalog default beats of the two adjustable phases, read from the
  /// template (single source of truth, design §1.4).
  PhaseBeats get defaultBeats => isCadence
      ? const PhaseBeats(1, 1)
      : PhaseBeats(
          breathingPattern.firstNonPrepPhase.defaultBeatCount ?? 1,
          breathingPattern.secondNonPrepPhase.defaultBeatCount ?? 1,
          breathingPattern.preparationPhase?.defaultBeatCount ??
              PhaseBeats.defaultPrep,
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
      reminders: const [
        ReminderCue(
          id: 'chest_press_back_on_pad',
          text: '등을 패드에 붙이고, 귀와 어깨 사이를 멀게 만들어주세요.',
        ),
        ReminderCue(
          id: 'chest_press_wrist_elbow_line',
          text: '손목과 팔꿈치가 밀어내는 방향으로 자연스럽게 이어지게 해주세요.',
        ),
        ReminderCue(
          id: 'chest_press_elbow_push_wall',
          text: '손으로 밀기보다 팔꿈치로 앞쪽 벽을 밀어낸다고 생각해주세요.',
        ),
      ],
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
      reminders: const [
        ReminderCue(
          id: 'lat_pulldown_setup_chest',
          text: '허벅지를 패드에 고정하고 가슴을 살짝 들어주세요.',
        ),
        ReminderCue(
          id: 'lat_pulldown_shoulders_down',
          text: '어깨는 으쓱하지 않도록 귀에서 멀리 내려주세요.',
        ),
        ReminderCue(
          id: 'lat_pulldown_elbows_down',
          text: '손잡이를 당기기보다 팔꿈치를 바닥이나 바지 뒷주머니 쪽으로 끌어내린다고 생각해주세요.',
        ),
      ],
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
      reminders: const [
        ReminderCue(
          id: 'shoulder_press_brace_core',
          text: '엉덩이와 등을 패드에 붙이고 배에 힘을 주세요.',
        ),
        ReminderCue(
          id: 'shoulder_press_ribs_down',
          text: '허리가 과하게 꺾이지 않도록 갈비뼈가 앞으로 들리지 않게 유지해주세요.',
        ),
        ReminderCue(
          id: 'shoulder_press_push_ceiling',
          text: '덤벨이나 손잡이를 들어 올리기보다 천장을 밀어낸다고 생각해주세요.',
        ),
      ],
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
      reminders: const [
        ReminderCue(
          id: 'leg_press_hips_on_pad',
          text: '엉덩이와 허리를 패드에 안정적으로 붙여주세요.',
        ),
        ReminderCue(
          id: 'leg_press_feet_knees',
          text: '발바닥 전체가 발판에서 떨어지지 않게 하고, 무릎은 발끝 방향으로 움직여주세요.',
        ),
        ReminderCue(
          id: 'leg_press_push_plate',
          text: '발판을 멀리 보내기보다 발바닥으로 발판을 강하게 밀어낸다고 생각해주세요.',
        ),
      ],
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
      reminders: const [
        ReminderCue(
          id: 'leg_curl_knee_axis',
          text: '무릎 위치를 머신의 회전축과 맞추고 몸을 패드에 고정해주세요.',
        ),
        ReminderCue(
          id: 'leg_curl_hips_down',
          text: '다리를 접을 때 허벅지와 엉덩이가 패드에서 들리지 않게 해주세요.',
        ),
        ReminderCue(
          id: 'leg_curl_heels_to_glutes',
          text: '발로 패드를 당기기보다 뒤꿈치를 엉덩이 쪽으로 가져온다고 생각해주세요.',
        ),
      ],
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
      reminders: const [
        ReminderCue(
          id: 'bicep_curl_elbows_fixed',
          text: '몸통을 세우고 팔꿈치를 몸 옆에 편안하게 고정해주세요.',
        ),
        ReminderCue(
          id: 'bicep_curl_wrist_neutral',
          text: '손목은 꺾지 않고 팔꿈치가 앞뒤로 움직이지 않게 해주세요.',
        ),
        ReminderCue(
          id: 'bicep_curl_forearm_curl',
          text: '손으로 무게를 들어 올리기보다 팔꿈치를 접어서 아래팔을 끌어올린다고 생각해주세요.',
        ),
      ],
    ),
    Exercise(
      id: 'squat',
      name: '스쿼트',
      breathingPattern: BreathingPattern.bracing(
        preparationLabel: '숨 들이쉬기 준비',
        descendLabel: '내려가기',
        ascendLabel: '올라오기',
        descendBeats: 3,
        ascendBeats: 1,
      ),
      reminders: const [
        ReminderCue(
          id: 'squat_foot_pressure',
          text: '발바닥 전체로 바닥을 단단하게 누르고 서주세요.',
        ),
        ReminderCue(
          id: 'squat_bracing',
          text: '숨을 들이마시고 배 주변을 단단하게 만들어 몸통을 고정해주세요.',
        ),
        ReminderCue(
          id: 'squat_knee_direction',
          text: '내려갈 때 무릎은 발끝이 향하는 방향을 따라 움직여주세요.',
        ),
        ReminderCue(
          id: 'squat_head_up',
          text: '올라올 때 엉덩이를 먼저 들어 올리기보다 머리를 천장 쪽으로 올린다고 생각해주세요.',
        ),
      ],
    ),
    Exercise(
      id: 'running',
      name: '러닝',
      breathingPattern: BreathingPattern.cadence(label: '러닝'),
    ),
  ];

  static Exercise get first => items.first;

  static Exercise byId(String id) =>
      items.firstWhere((e) => e.id == id, orElse: () => first);

  static String resolveId(String? id) =>
      items.any((e) => e.id == id) ? id! : first.id;
}

/// Running cadence presets in steps per minute (both feet). The metronome ticks
/// once per two steps (one foot), so the tick interval is `120 / cadence` s.
abstract final class RunningCadence {
  static const presets = [160, 165, 170, 175, 180];
  static const defaultSpm = 170;
  static const min = 100;
  static const max = 220;

  /// Seconds between ticks for [spm] steps/min, one tick per two steps.
  static double tickIntervalSeconds(int spm) => 120 / spm;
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
    int runningCadence = RunningCadence.defaultSpm,
  }) : exerciseId = ExerciseRepository.resolveId(exerciseId),
       beatIntervalTenths =
           (beatIntervalTenths ??
                   (beatIntervalSeconds.isFinite
                       ? (beatIntervalSeconds.clamp(0.0, 100.0) * 10).round()
                       : 10))
               .clamp(beatIntervalMinTenths, beatIntervalMaxTenths),
       phaseBeatCounts = _sanitizeBeats(phaseBeatCounts),
       countdownSeconds = countdownSeconds.clamp(countdownMin, countdownMax),
       runningCadence = runningCadence.clamp(
         RunningCadence.min,
         RunningCadence.max,
       );

  final String exerciseId;

  /// Canonical rhythm interval in tenths of a second, 5..20.
  final int beatIntervalTenths;

  /// Per-exercise beat overrides; unmodifiable, known ids only, clamped 1..5.
  final Map<String, PhaseBeats> phaseBeatCounts;

  /// User start countdown in seconds, 0..15 (0 = no countdown).
  final int countdownSeconds;
  final bool reminderEnabled;
  final bool breathingCueEnabled;

  /// Running cadence in steps per minute, 100..220 (presets 160..180).
  final int runningCadence;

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
  int get prepPhaseBeatCount => phaseBeats.prep;

  static int _clampBeat(int v) => v.clamp(beatCountMin, beatCountMax);

  static Map<String, PhaseBeats> _sanitizeBeats(Map<String, PhaseBeats> raw) {
    final out = <String, PhaseBeats>{};
    raw.forEach((id, beats) {
      if (ExerciseRepository.items.any((e) => e.id == id)) {
        out[id] = PhaseBeats(
          _clampBeat(beats.first),
          _clampBeat(beats.second),
          _clampBeat(beats.prep),
        );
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
        // Two entries = pre-prep-ratio installs; the prep ratio defaults to 2.
        if (key is! String ||
            value is! List ||
            (value.length != 2 && value.length != 3)) {
          return;
        }
        final first = _intOrNull(value[0]);
        final second = _intOrNull(value[1]);
        final prep = value.length == 3
            ? _intOrNull(value[2])
            : PhaseBeats.defaultPrep;
        if (first == null || second == null || prep == null) return;
        beats[key] = PhaseBeats(first, second, prep);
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
      runningCadence:
          _intOrNull(values['runningCadence']) ?? RunningCadence.defaultSpm,
    );
  }

  Map<String, Object> toMap() => {
    'exerciseId': exerciseId,
    'beatIntervalSeconds': beatIntervalSeconds,
    'phaseBeatCounts': {
      for (final e in phaseBeatCounts.entries)
        e.key: [e.value.first, e.value.second, e.value.prep],
    },
    'countdownSeconds': countdownSeconds,
    'reminderEnabled': reminderEnabled,
    'breathingCueEnabled': breathingCueEnabled,
    'runningCadence': runningCadence,
  };

  ExerciseSessionConfiguration copyWith({
    String? exerciseId,
    int? beatIntervalTenths,
    int? countdownSeconds,
    bool? reminderEnabled,
    bool? breathingCueEnabled,
    int? runningCadence,
  }) => ExerciseSessionConfiguration(
    exerciseId: exerciseId ?? this.exerciseId,
    beatIntervalTenths: beatIntervalTenths ?? this.beatIntervalTenths,
    phaseBeatCounts: phaseBeatCounts,
    countdownSeconds: countdownSeconds ?? this.countdownSeconds,
    reminderEnabled: reminderEnabled ?? this.reminderEnabled,
    breathingCueEnabled: breathingCueEnabled ?? this.breathingCueEnabled,
    runningCadence: runningCadence ?? this.runningCadence,
  );

  /// Sets the beat counts of the CURRENTLY SELECTED exercise only.
  ExerciseSessionConfiguration withPhaseBeats({
    int? first,
    int? second,
    int? prep,
  }) {
    final current = phaseBeats;
    return ExerciseSessionConfiguration(
      exerciseId: exerciseId,
      beatIntervalTenths: beatIntervalTenths,
      phaseBeatCounts: {
        ...phaseBeatCounts,
        exerciseId: PhaseBeats(
          first ?? current.first,
          second ?? current.second,
          prep ?? current.prep,
        ),
      },
      countdownSeconds: countdownSeconds,
      reminderEnabled: reminderEnabled,
      breathingCueEnabled: breathingCueEnabled,
      runningCadence: runningCadence,
    );
  }
}
