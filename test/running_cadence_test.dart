import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/exercise.dart';
import 'package:rep_breath/session_plan.dart';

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

  group('buildPlan for running', () {
    SessionPlan plan(ExerciseSessionConfiguration cfg) =>
        buildPlan(ExerciseRepository.byId('running'), cfg);

    test('170 spm plans one tick per 0.706 s', () {
      final p = plan(ExerciseSessionConfiguration(exerciseId: 'running'));
      expect(p.beatIntervalSeconds, closeTo(120 / 170, 1e-12));
      expect((p.beatIntervalSeconds * 1000).round(), 706);
    });

    test('every preset maps to 120 / spm', () {
      for (final spm in RunningCadence.presets) {
        final p = plan(
          ExerciseSessionConfiguration(
            exerciseId: 'running',
            runningCadence: spm,
          ),
        );
        expect(
          p.beatIntervalSeconds,
          closeTo(120 / spm, 1e-12),
          reason: '$spm',
        );
      }
      expect(
        plan(
          ExerciseSessionConfiguration(
            exerciseId: 'running',
            runningCadence: 160,
          ),
        ).beatIntervalSeconds,
        0.75,
      );
    });

    test('is one silent tick phase that never counts reps', () {
      final p = plan(ExerciseSessionConfiguration(exerciseId: 'running'));
      expect(p.phases.length, 1);
      final phase = p.phases.single;
      expect(phase.id, 'active');
      expect(phase.type, PhaseType.active);
      expect(phase.displayName, '러닝');
      expect(phase.beatCount, 1);
      expect(phase.breathingCue, BreathingCue.none);
      expect(phase.metronomeTickSource, 'tick_active');
      expect(phase.completesRep, isFalse);
      expect((p.toMap()['phases'] as List).length, 1);
    });

    test(
      'reminder and breathing flags are off even when enabled in config',
      () {
        final p = plan(
          ExerciseSessionConfiguration(
            exerciseId: 'running',
            reminderEnabled: true,
            breathingCueEnabled: true,
            countdownSeconds: 7,
          ),
        );
        expect(p.reminderEnabled, isFalse);
        expect(p.breathingCueEnabled, isFalse);
        expect(p.reminderMessages, isEmpty);
        expect(p.countdownSeconds, 7);
        expect(p.transitionIntervalSeconds, 1.0);
      },
    );
  });
}
