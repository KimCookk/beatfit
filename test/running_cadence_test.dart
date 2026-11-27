import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/exercise.dart';

void main() {
  group('running exercise', () {
    test('is the last catalog entry and the only cadence exercise', () {
      final running = ExerciseRepository.byId('running');
      expect(running.name, '러닝');
      expect(running.isCadence, isTrue);
      expect(ExerciseRepository.items.last.id, 'running');
      expect(ExerciseRepository.items.where((e) => e.isCadence).length, 1);
    });

    test('has no reminders and a silent single phase', () {
      final running = ExerciseRepository.byId('running');
      expect(running.reminders, isEmpty);
      expect(running.breathingPattern.template.length, 1);
      expect(running.defaultBeats, const PhaseBeats(1, 1));
      expect(running.secondPhaseLabel, '');
    });
  });

  group('runningCadence setting', () {
    test('defaults to 170', () {
      expect(ExerciseSessionConfiguration().runningCadence, 170);
    });

    test('clamps out-of-range values and keeps presets', () {
      expect(
        ExerciseSessionConfiguration(runningCadence: 0).runningCadence,
        100,
      );
      expect(
        ExerciseSessionConfiguration(runningCadence: 999).runningCadence,
        220,
      );
      for (final spm in RunningCadence.presets) {
        expect(
          ExerciseSessionConfiguration(runningCadence: spm).runningCadence,
          spm,
        );
      }
    });

    test('round-trips through toMap/fromMap', () {
      final cfg = ExerciseSessionConfiguration(runningCadence: 160);
      expect(cfg.toMap()['runningCadence'], 160);
      expect(
        ExerciseSessionConfiguration.fromMap(cfg.toMap()).runningCadence,
        160,
      );
    });

    test('old settings without the key restore 170', () {
      expect(
        ExerciseSessionConfiguration.fromMap({
          'exerciseId': 'squat',
        }).runningCadence,
        170,
      );
      expect(
        ExerciseSessionConfiguration.fromMap({
          'runningCadence': 'x',
        }).runningCadence,
        170,
      );
      expect(
        ExerciseSessionConfiguration.fromMap({
          'runningCadence': double.nan,
        }).runningCadence,
        170,
      );
    });

    test('withPhaseBeats and copyWith preserve the cadence', () {
      final cfg = ExerciseSessionConfiguration(runningCadence: 175);
      expect(cfg.withPhaseBeats(first: 2).runningCadence, 175);
      expect(cfg.copyWith(countdownSeconds: 3).runningCadence, 175);
      expect(cfg.copyWith(runningCadence: 160).runningCadence, 160);
    });
  });
}
