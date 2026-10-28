import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/exercise.dart';
import 'package:rep_breath/session_plan.dart';
import 'package:rep_breath/workout.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('configuration clamps corrupt numeric values and discards old keys', () {
    final cfg = ExerciseSessionConfiguration.fromMap({
      'firstPhaseDuration': 100,
      'secondPhaseDuration': 0,
      // Old half-second / mode / order keys have no clean migration.
      'contractionHalf': 3,
      'releaseHalf': 7,
      'contractionFirst': false,
      'mode': 'reminder',
      'preparation': 9,
    });
    expect(cfg.firstPhaseDuration, 10); // 100 → clamp max 10
    expect(cfg.secondPhaseDuration, 1); // 0 → clamp min 1
    expect(cfg.exerciseId, 'chestPress'); // first, old keys ignored
    expect(cfg.reminderEnabled, isFalse);
    expect(cfg.breathingCueEnabled, isTrue);
  });

  test('a new installation starts with the agreed defaults', () {
    final cfg = ExerciseSessionConfiguration.fromMap({});
    expect(cfg.toMap(), {
      'exerciseId': 'chestPress',
      'firstPhaseDuration': 2,
      'secondPhaseDuration': 3,
      'reminderEnabled': false,
      'breathingCueEnabled': true,
    });
  });

  test('configuration survives a fromMap/toMap round-trip', () {
    final cfg = ExerciseSessionConfiguration(
      exerciseId: 'latPulldown',
      firstPhaseDuration: 4,
      secondPhaseDuration: 6,
      reminderEnabled: true,
      breathingCueEnabled: false,
    );
    final restored = ExerciseSessionConfiguration.fromMap(cfg.toMap());
    expect(restored.exerciseId, 'latPulldown');
    expect(restored.firstPhaseDuration, 4);
    expect(restored.secondPhaseDuration, 6);
    expect(restored.reminderEnabled, isTrue);
    expect(restored.breathingCueEnabled, isFalse);
    expect(restored.toMap(), cfg.toMap());
  });

  test('copyWith updates fields independently', () {
    final cfg = ExerciseSessionConfiguration();
    final picked = cfg.copyWith(exerciseId: 'squat', reminderEnabled: true);
    expect(picked.exerciseId, 'squat');
    expect(picked.reminderEnabled, isTrue);
    expect(picked.firstPhaseDuration, cfg.firstPhaseDuration);
    expect(picked.breathingCueEnabled, cfg.breathingCueEnabled);
  });

  test('exercise repository holds exactly the seven MVP exercises', () {
    expect(ExerciseRepository.items.length, 7);
    expect(ExerciseRepository.items.map((e) => e.name).toList(), [
      '체스트 프레스',
      '랫 풀다운',
      '숄더 프레스',
      '레그 프레스',
      '레그 컬',
      '바이셉 컬',
      '스쿼트',
    ]);
    expect(ExerciseRepository.byId('bogus').id, 'chestPress');
    expect(ExerciseRepository.resolveId(null), 'chestPress');
    expect(ExerciseRepository.resolveId('latPulldown'), 'latPulldown');
  });

  test('buildPlan(ChestPress, 2s/3s) matches the §1.2 wire shape', () {
    final cfg = ExerciseSessionConfiguration(
      exerciseId: 'chestPress',
      firstPhaseDuration: 2,
      secondPhaseDuration: 3,
    );
    final plan = buildPlan(ExerciseRepository.byId('chestPress'), cfg);
    expect(plan.phases.length, 2);
    expect(plan.phases[0].type, PhaseType.active);
    expect(plan.phases[0].durationSeconds, 2);
    expect(plan.phases[0].breathingCue, BreathingCue.exhale);
    expect(plan.phases[0].displayLabel, '밀기');
    expect(plan.phases[0].completesRep, isFalse);
    expect(plan.phases[1].type, PhaseType.returnMovement);
    expect(plan.phases[1].durationSeconds, 3);
    expect(plan.phases[1].breathingCue, BreathingCue.inhale);
    expect(plan.phases[1].displayLabel, '돌아오기');
    expect(plan.phases[1].completesRep, isTrue);
    // Total phase time is 5s; the breathing Cue length is never added.
    final total = plan.phases.fold<int>(0, (s, p) => s + p.durationSeconds);
    expect(total, 5);
  });

  test(
    'buildPlan resolves reminder text only when enabled and not preview',
    () {
      final exercise = ExerciseRepository.byId('chestPress');
      final on = ExerciseSessionConfiguration(reminderEnabled: true);
      final off = ExerciseSessionConfiguration(reminderEnabled: false);
      expect(buildPlan(exercise, on).reminderVoiceText, isNotNull);
      expect(buildPlan(exercise, off).reminderVoiceText, isNull);
      expect(
        buildPlan(exercise, on, isPreview: true).reminderVoiceText,
        isNull,
      );
      expect(buildPlan(exercise, on, isPreview: true).isPreview, isTrue);
    },
  );

  test('SessionSnapshot.fromMap decodes every field', () {
    final snapshot = SessionSnapshot.fromMap({
      'state': 'firstPhase',
      'repCount': 7,
      'currentPhaseLabel': '밀기',
      'currentPhaseType': 'active',
      'remainingSecondsInPhase': 1,
      'phaseDurationSeconds': 2,
      'isPreview': false,
    });
    expect(snapshot.state, SessionState.firstPhase);
    expect(snapshot.repCount, 7);
    expect(snapshot.currentPhaseLabel, '밀기');
    expect(snapshot.currentPhaseType, PhaseType.active);
    expect(snapshot.remainingSecondsInPhase, 1);
    expect(snapshot.phaseDurationSeconds, 2);
    expect(snapshot.message, isNull);
  });

  test(
    'SessionSnapshot.fromMap decodes terminal states and missing fields',
    () {
      final unsupported = SessionSnapshot.fromMap({
        'state': 'unsupported',
        'message': 'iOS 전용 기능이에요. iOS 기기에서 사용해주세요.',
      });
      expect(unsupported.state, SessionState.unsupported);
      expect(unsupported.message, 'iOS 전용 기능이에요. iOS 기기에서 사용해주세요.');
      expect(unsupported.currentPhaseType, isNull);

      final completed = SessionSnapshot.fromMap({'state': 'completed'});
      expect(completed.state, SessionState.completed);

      // Missing optionals tolerate to defaults; unknown state → idle.
      final empty = SessionSnapshot.fromMap({});
      expect(empty.state, SessionState.idle);
      expect(empty.repCount, 0);
      expect(empty.currentPhaseLabel, '');
      expect(empty.currentPhaseType, isNull);
    },
  );

  group('start serializes the plan under the "plan" key', () {
    const channel = MethodChannel('rep_breath/control');
    final platform = NativeWorkoutPlatform();
    Map<Object?, Object?>? lastStart;

    setUp(() {
      lastStart = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'start') {
              lastStart = call.arguments as Map<Object?, Object?>;
            }
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('reminder-enabled plan carries the resolved voice text', () async {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'chestPress',
        reminderEnabled: true,
      );
      final plan = buildPlan(ExerciseRepository.byId('chestPress'), cfg);
      await platform.start(plan);
      final sent = lastStart!['plan'] as Map<Object?, Object?>;
      expect(sent['reminderEnabled'], isTrue);
      expect(sent['reminderVoiceText'], isNotNull);
      expect((sent['phases'] as List).length, 2);
    });

    test('preview plan omits the voice text and flags isPreview', () async {
      final cfg = ExerciseSessionConfiguration(reminderEnabled: true);
      final plan = buildPlan(
        ExerciseRepository.byId('chestPress'),
        cfg,
        isPreview: true,
      );
      await platform.start(plan);
      final sent = lastStart!['plan'] as Map<Object?, Object?>;
      expect(sent['reminderVoiceText'], isNull);
      expect(sent['isPreview'], isTrue);
    });
  });
}
