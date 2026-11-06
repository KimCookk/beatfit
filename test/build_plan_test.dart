import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/exercise.dart';
import 'package:rep_breath/session_plan.dart';

void main() {
  group('buildPlan — BicepCurl (spec §23)', () {
    test('default config produces the spec §23 SessionPlan', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'bicepCurl',
        reminderEnabled: true,
      );
      final plan = buildPlan(ExerciseRepository.byId('bicepCurl'), cfg);

      expect(plan.beatIntervalSeconds, 1.0);
      expect(plan.countdownSeconds, 5);
      expect(plan.transitionIntervalSeconds, 1.0);
      expect(plan.breathingCueEnabled, isTrue);
      expect(plan.phases.length, 2);

      final curl = plan.phases[0];
      expect(curl.id, 'active');
      expect(curl.type, PhaseType.active);
      expect(curl.displayName, '팔 접기');
      expect(curl.beatCount, 1);
      expect(curl.breathingCue, BreathingCue.exhale);
      expect(curl.metronomeTickSource, 'tick_active');
      expect(curl.completesRep, isFalse);

      final lower = plan.phases[1];
      expect(lower.id, 'return');
      expect(lower.type, PhaseType.returnMovement);
      expect(lower.displayName, '팔 내리기');
      expect(lower.beatCount, 2);
      expect(lower.breathingCue, BreathingCue.inhale);
      expect(lower.metronomeTickSource, 'tick_return');
      expect(lower.completesRep, isTrue);
    });

    test('user beats and interval flow into the plan', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'bicepCurl',
        beatIntervalTenths: 7,
        countdownSeconds: 0,
      ).withPhaseBeats(first: 2, second: 4);
      final plan = buildPlan(ExerciseRepository.byId('bicepCurl'), cfg);
      expect(plan.beatIntervalSeconds, 0.7);
      expect(plan.countdownSeconds, 0);
      expect(plan.phases.map((p) => p.beatCount).toList(), [2, 4]);
    });
  });

  group('buildPlan — Squat (bracing as data)', () {
    test(
      'produces [bracing 2 @1.0 inhale, active 3 none, return 1 exhale]',
      () {
        final cfg = ExerciseSessionConfiguration(exerciseId: 'squat');
        final plan = buildPlan(ExerciseRepository.byId('squat'), cfg);

        expect(plan.phases.map((p) => p.id).toList(), [
          'bracing',
          'active',
          'return',
        ]);
        expect(plan.phases.map((p) => p.type).toList(), [
          PhaseType.breathingPreparation,
          PhaseType.active,
          PhaseType.returnMovement,
        ]);
        expect(plan.phases.map((p) => p.beatCount).toList(), [2, 3, 1]);
        expect(plan.phases.map((p) => p.breathingCue).toList(), [
          BreathingCue.inhale,
          BreathingCue.none,
          BreathingCue.exhale,
        ]);
        expect(plan.phases.map((p) => p.displayName).toList(), [
          '숨 들이쉬기 준비',
          '내려가기',
          '올라오기',
        ]);
        expect(plan.phases.map((p) => p.guidanceText).toList(), [
          '준비',
          '내려가기',
          '올라오기',
        ]);
        // Metronome still ticks through the silent descend phase.
        expect(plan.phases[1].metronomeTickSource, 'tick_active');
        expect(plan.phases.map((p) => p.completesRep).toList(), [
          false,
          false,
          true,
        ]);
      },
    );

    test('guidance texts follow the template for all exercises', () {
      for (final e in ExerciseRepository.items) {
        final plan = buildPlan(
          e,
          ExerciseSessionConfiguration(exerciseId: e.id),
        );
        expect(plan.phases.map((p) => p.guidanceText).toList(), [
          for (final p in e.breathingPattern.template) p.guidanceText,
        ]);
      }
    });
    test('guidanceCueEnabled follows the config, preview included', () {
      final e = ExerciseRepository.byId('chestPress');
      final on = ExerciseSessionConfiguration(exerciseId: e.id);
      final off = on.copyWith(guidanceCueEnabled: false);
      expect(buildPlan(e, on).guidanceCueEnabled, isTrue);
      expect(buildPlan(e, off).guidanceCueEnabled, isFalse);
      expect(buildPlan(e, off, isPreview: true).guidanceCueEnabled, isFalse);
      expect(buildPlan(e, on, isPreview: true).guidanceCueEnabled, isTrue);
    });
    test('bracing beats are ceil(2.0 s / interval)', () {
      final expected = {5: 4, 7: 3, 10: 2, 15: 2, 20: 1};
      expected.forEach((tenths, beats) {
        final cfg = ExerciseSessionConfiguration(
          exerciseId: 'squat',
          beatIntervalTenths: tenths,
        );
        final plan = buildPlan(ExerciseRepository.byId('squat'), cfg);
        expect(plan.phases[0].beatCount, beats, reason: 'tenths $tenths');
      });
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
          firstPhaseBeats: 2,
          secondPhaseBeats: 3,
        ),
      );
      final plan = buildPlan(throwaway, ExerciseSessionConfiguration());

      expect(plan.phases.first.displayName, '가동');
      expect(plan.phases.last.displayName, '복귀');
      expect(throwaway.defaultBeats, const PhaseBeats(2, 3));
      // Serializes without any exercise id leaking into the wire shape.
      final wire = plan.toMap();
      final phases = wire['phases'] as List;
      expect((phases.first as Map).containsKey('type'), isTrue);
      expect(wire.containsKey('exerciseId'), isFalse);
    });
  });

  group('buildPlan — preview', () {
    test('preview sends no reminderMessages and sets the flag', () {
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
      expect(plan.reminderMessages, isEmpty);
      // reminderEnabled still reflects the config choice.
      expect(plan.reminderEnabled, isTrue);
    });

    test('non-preview with reminder ships the cue texts in order', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'chestPress',
        reminderEnabled: true,
      );
      final plan = buildPlan(ExerciseRepository.byId('chestPress'), cfg);
      expect(plan.reminderMessages, [
        '등을 패드에 붙이고, 귀와 어깨 사이를 멀게 만들어주세요.',
        '손목과 팔꿈치가 밀어내는 방향으로 자연스럽게 이어지게 해주세요.',
        '손으로 밀기보다 팔꿈치로 앞쪽 벽을 밀어낸다고 생각해주세요.',
      ]);
    });

    test('squat with reminder ships its 4 cue texts in order', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'squat',
        reminderEnabled: true,
      );
      final plan = buildPlan(ExerciseRepository.byId('squat'), cfg);
      expect(plan.reminderMessages, [
        '발바닥 전체로 바닥을 단단하게 누르고 서주세요.',
        '숨을 들이마시고 배 주변을 단단하게 만들어 몸통을 고정해주세요.',
        '내려갈 때 무릎은 발끝이 향하는 방향을 따라 움직여주세요.',
        '올라올 때 엉덩이를 먼저 들어 올리기보다 머리를 천장 쪽으로 올린다고 생각해주세요.',
      ]);
    });

    test('reminder OFF ships an empty reminderMessages list', () {
      final cfg = ExerciseSessionConfiguration(exerciseId: 'chestPress');
      final plan = buildPlan(ExerciseRepository.byId('chestPress'), cfg);
      expect(plan.reminderEnabled, isFalse);
      expect(plan.reminderMessages, isEmpty);
    });
  });

  group('buildPlan — extreme configs stay in range', () {
    test('clamped configs never yield out-of-range plan values', () {
      final extremes = [
        ExerciseSessionConfiguration(
          exerciseId: 'squat',
          beatIntervalSeconds: double.nan,
          countdownSeconds: -3,
          phaseBeatCounts: const {'squat': PhaseBeats(-1, 99)},
        ),
        ExerciseSessionConfiguration(
          exerciseId: 'squat',
          beatIntervalTenths: 0,
          countdownSeconds: 99,
          phaseBeatCounts: const {'squat': PhaseBeats(99, 0)},
        ),
        ExerciseSessionConfiguration(
          exerciseId: 'bicepCurl',
          beatIntervalSeconds: 1e9,
        ),
      ];
      for (final cfg in extremes) {
        final plan = buildPlan(ExerciseRepository.byId(cfg.exerciseId), cfg);
        expect(plan.beatIntervalSeconds, inInclusiveRange(0.5, 2.0));
        expect(plan.countdownSeconds, inInclusiveRange(0, 15));
        expect(plan.transitionIntervalSeconds, 1.0);
        for (final p in plan.phases) {
          expect(p.beatCount, inInclusiveRange(1, 5));
        }
      }
    });
  });
}
