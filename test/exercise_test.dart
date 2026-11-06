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

    test('carries the spec §8 action-language labels', () {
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
      expect(labels['squat'], ['내려가기', '올라오기']);
    });

    test('carries the spec §8 default beats', () {
      final beats = {
        for (final e in ExerciseRepository.items) e.id: e.defaultBeats,
      };
      expect(beats, {
        'chestPress': const PhaseBeats(1, 2),
        'latPulldown': const PhaseBeats(1, 2),
        'shoulderPress': const PhaseBeats(1, 2),
        'legPress': const PhaseBeats(1, 2),
        'legCurl': const PhaseBeats(1, 2),
        'bicepCurl': const PhaseBeats(1, 2),
        'squat': const PhaseBeats(3, 1),
      });
    });

    test('defaultBeats is derived from the template phases', () {
      for (final e in ExerciseRepository.items) {
        final pattern = e.breathingPattern;
        expect(
          e.defaultBeats,
          PhaseBeats(
            pattern.firstNonPrepPhase.defaultBeatCount!,
            pattern.secondNonPrepPhase.defaultBeatCount!,
          ),
        );
      }
    });

    test('bicep curl uses the standard pattern', () {
      final bicep = ExerciseRepository.byId('bicepCurl');
      expect(bicep.breathingPattern.template.map((p) => p.type).toList(), [
        PhaseType.active,
        PhaseType.returnMovement,
      ]);
      expect(bicep.breathingPattern.template.map((p) => p.id).toList(), [
        'active',
        'return',
      ]);
    });

    test('squat uses the bracing pattern with a preparation phase', () {
      final squat = ExerciseRepository.byId('squat');
      expect(squat.breathingPattern.template.map((p) => p.type).toList(), [
        PhaseType.breathingPreparation,
        PhaseType.active,
        PhaseType.returnMovement,
      ]);
      final prep = squat.breathingPattern.template.first;
      expect(prep.id, 'bracing');
      expect(prep.displayName, '숨 들이쉬기 준비');
      expect(prep.guidanceText, '준비');
      expect(prep.defaultBeatCount, isNull);
    });

    test('every phase has bounded NFC Hangul guidance text; final strings', () {
      final spoken = {
        for (final e in ExerciseRepository.items)
          e.id: [for (final p in e.breathingPattern.template) p.guidanceText],
      };
      expect(spoken, {
        'chestPress': ['밀기', '돌아오기'],
        'latPulldown': ['당기기', '돌아오기'],
        'shoulderPress': ['밀어올리기', '내려오기'],
        'legPress': ['밀기', '돌아오기'],
        'legCurl': ['다리 접기', '다리 펴기'],
        'bicepCurl': ['팔 접기', '팔 내리기'],
        'squat': ['준비', '내려가기', '올라오기'],
      });
      for (final e in ExerciseRepository.items) {
        for (final p in e.breathingPattern.template) {
          expect(p.guidanceText.trim(), p.guidanceText);
          expect(p.guidanceText.isNotEmpty, isTrue);
          expect(p.guidanceText.runes.length, lessThanOrEqualTo(20));
          expect(RegExp(r'^[가-힣 ]+$').hasMatch(p.guidanceText), isTrue);
        }
      }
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
