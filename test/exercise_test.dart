import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/exercise.dart';

void main() {
  group('ExerciseRepository', () {
    test('holds exactly the 7 MVP exercises', () {
      expect(ExerciseRepository.items.length, 7);
      expect(ExerciseRepository.items.map((e) => e.id).toList(), [
        'chestPress',
        'latPulldown',
        'shoulderPress',
        'legPress',
        'legCurl',
        'bicepCurl',
        'squat',
      ]);
    });

    test('carries the FR-2 action-language labels', () {
      final labels = {
        for (final e in ExerciseRepository.items)
          e.id: [e.firstPhaseLabel, e.secondPhaseLabel],
      };
      expect(labels['chestPress'], ['밀기', '돌아오기']);
      expect(labels['latPulldown'], ['당기기', '돌아오기']);
      expect(labels['shoulderPress'], ['밀어올리기', '내려오기']);
      expect(labels['legPress'], ['밀기', '돌아오기']);
      expect(labels['legCurl'], ['다리 접기', '다리 펴기']);
      expect(labels['bicepCurl'], ['팔 접기', '팔 내리기']);
      // Squat labels are derived from its non-prep phases (descend/ascend).
      expect(labels['squat'], ['앉기', '일어서기']);
    });

    test('bicep curl uses the standard pattern', () {
      final bicep = ExerciseRepository.byId('bicepCurl');
      expect(bicep.breathingPattern.template.map((p) => p.type).toList(), [
        PhaseType.active,
        PhaseType.returnMovement,
      ]);
    });

    test('squat uses the bracing pattern with a preparation phase', () {
      final squat = ExerciseRepository.byId('squat');
      expect(squat.breathingPattern.template.map((p) => p.type).toList(), [
        PhaseType.breathingPreparation,
        PhaseType.active,
        PhaseType.returnMovement,
      ]);
      expect(squat.breathingPattern.template.first.displayName, '숨 참기 준비');
    });

    test(
      'firstPhaseLabel/secondPhaseLabel equal the template displayNames',
      () {
        for (final e in ExerciseRepository.items) {
          expect(
            e.firstPhaseLabel,
            e.breathingPattern.firstNonPrepPhase.displayName,
          );
          expect(
            e.secondPhaseLabel,
            e.breathingPattern.secondNonPrepPhase.displayName,
          );
        }
      },
    );

    test('lookup helpers behave like the old catalog', () {
      expect(ExerciseRepository.first.id, 'chestPress');
      expect(ExerciseRepository.byId('bogus').id, 'chestPress');
      expect(ExerciseRepository.resolveId(null), 'chestPress');
      expect(ExerciseRepository.resolveId('squat'), 'squat');
    });
  });
}
