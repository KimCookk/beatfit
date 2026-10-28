import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/exercise.dart';
import 'package:rep_breath/session_plan.dart';

void main() {
  group('buildPlan — ChestPress', () {
    test('2s/3s produces the exact §1.2 phases list, 5s rep time', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'chestPress',
        firstPhaseDuration: 2,
        secondPhaseDuration: 3,
        reminderEnabled: true,
        breathingCueEnabled: true,
      );
      final plan = buildPlan(ExerciseRepository.byId('chestPress'), cfg);

      expect(plan.phases.length, 2);

      final active = plan.phases[0];
      expect(active.type, PhaseType.active);
      expect(active.durationSeconds, 2);
      expect(active.breathingCue, BreathingCue.exhale);
      expect(active.metronomeTickSource, 'tick_active');
      expect(active.displayLabel, '밀기');
      expect(active.completesRep, isFalse);

      final ret = plan.phases[1];
      expect(ret.type, PhaseType.returnMovement);
      expect(ret.durationSeconds, 3);
      expect(ret.breathingCue, BreathingCue.inhale);
      expect(ret.metronomeTickSource, 'tick_return');
      expect(ret.displayLabel, '돌아오기');
      expect(ret.completesRep, isTrue);

      // Total rep time is the sum of phase durations only — no Cue length.
      final repTime = plan.phases.fold<int>(0, (s, p) => s + p.durationSeconds);
      expect(repTime, 5);
    });
  });

  group('buildPlan — Squat (bracing as data)', () {
    test('produces the 3-phase bracing list with completesRep on the last', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'squat',
        firstPhaseDuration: 2,
        secondPhaseDuration: 3,
      );
      final plan = buildPlan(ExerciseRepository.byId('squat'), cfg);

      expect(plan.phases.map((p) => p.type).toList(), [
        PhaseType.breathingPreparation,
        PhaseType.active,
        PhaseType.returnMovement,
      ]);
      expect(plan.phases.map((p) => p.breathingCue).toList(), [
        BreathingCue.inhale,
        BreathingCue.none,
        BreathingCue.exhale,
      ]);
      // Preparation duration is the fixed constant, not user-settable.
      expect(plan.phases[0].durationSeconds, kBracingPrepSeconds);
      expect(
        plan.phases[1].durationSeconds,
        2,
      ); // descend == firstPhaseDuration
      expect(
        plan.phases[2].durationSeconds,
        3,
      ); // ascend == secondPhaseDuration

      // Metronome still ticks through the silent descend phase.
      expect(plan.phases[1].metronomeTickSource, 'tick_active');

      expect(plan.phases[0].completesRep, isFalse);
      expect(plan.phases[1].completesRep, isFalse);
      expect(plan.phases[2].completesRep, isTrue);
    });
  });

  group('buildPlan — exercise-agnostic native', () {
    test('a throwaway 8th exercise builds and serializes', () {
      final throwaway = Exercise(
        id: 'throwaway',
        name: '테스트 운동',
        breathingPattern: BreathingPattern.standard(
          firstPhaseLabel: '가동',
          secondPhaseLabel: '복귀',
        ),
      );
      final cfg = ExerciseSessionConfiguration(firstPhaseDuration: 4);
      final plan = buildPlan(throwaway, cfg);

      expect(plan.phases.first.displayLabel, '가동');
      expect(plan.phases.last.displayLabel, '복귀');
      // Serializes without any exercise id leaking into the wire shape.
      final wire = plan.toMap();
      final phases = wire['phases'] as List;
      expect(phases.first, isA<Map>());
      expect((phases.first as Map).containsKey('type'), isTrue);
      expect(wire.containsKey('exerciseId'), isFalse);
    });
  });

  group('ExerciseSessionConfiguration persistence', () {
    test('round-trips through toMap/fromMap', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'squat',
        firstPhaseDuration: 5,
        secondPhaseDuration: 7,
        reminderEnabled: true,
        breathingCueEnabled: false,
      );
      final restored = ExerciseSessionConfiguration.fromMap(cfg.toMap());
      expect(restored.toMap(), cfg.toMap());
    });

    test('discards old persisted keys to defaults', () {
      final cfg = ExerciseSessionConfiguration.fromMap({
        'preparation': 5,
        'contraction': 2,
        'release': 6,
        'contractionFirst': true,
        'mode': 'reminder',
      });
      expect(cfg.exerciseId, 'chestPress');
      expect(cfg.firstPhaseDuration, 2);
      expect(cfg.secondPhaseDuration, 3);
      expect(cfg.reminderEnabled, isFalse);
      expect(cfg.breathingCueEnabled, isTrue);
    });

    test('clamps durations to the Dart-owned bounds', () {
      final cfg = ExerciseSessionConfiguration.fromMap({
        'firstPhaseDuration': 100,
        'secondPhaseDuration': 0,
      });
      expect(cfg.firstPhaseDuration, 10);
      expect(cfg.secondPhaseDuration, 1);
    });
  });

  group('buildPlan — preview', () {
    test('preview nulls reminderVoiceText and sets the flag', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'chestPress',
        reminderEnabled: true,
      );
      final plan = buildPlan(
        ExerciseRepository.byId('chestPress'),
        cfg,
        isPreview: true,
      );
      expect(plan.isPreview, isTrue);
      expect(plan.reminderVoiceText, isNull);
      // reminderEnabled still reflects the config choice.
      expect(plan.reminderEnabled, isTrue);
    });

    test('non-preview with reminder resolves the voice text', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'chestPress',
        reminderEnabled: true,
      );
      final plan = buildPlan(ExerciseRepository.byId('chestPress'), cfg);
      expect(plan.reminderVoiceText, '가슴을 펴고 바를 밀어낼 준비를 하세요');
    });
  });
}
