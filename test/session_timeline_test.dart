import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/exercise.dart';
import 'package:rep_breath/session_plan.dart';

import 'support/session_timeline.dart';

SessionPlan _plan({
  String exerciseId = 'bicepCurl',
  int tenths = 10,
  int? first,
  int? second,
  int countdown = 5,
  bool reminder = false,
  bool isPreview = false,
}) {
  var cfg = ExerciseSessionConfiguration(
    exerciseId: exerciseId,
    beatIntervalTenths: tenths,
    countdownSeconds: countdown,
    reminderEnabled: reminder,
  );
  if (first != null || second != null) {
    cfg = cfg.withPhaseBeats(first: first, second: second);
  }
  return buildPlan(
    ExerciseRepository.byId(exerciseId),
    cfg,
    isPreview: isPreview,
  );
}

List<int> _durations(SessionPlan plan) => [
  for (final p in plan.phases)
    phaseDurationMs(plan.beatIntervalSeconds, p.beatCount),
];

void main() {
  group('phase duration = beatInterval × beatCount', () {
    test('TC-1: 1.0 s, 1/2 beats', () {
      final plan = _plan(first: 1, second: 2);
      expect(_durations(plan), [1000, 2000]);
      expect(tickOffsetsMs(plan.beatIntervalSeconds, 1), [0]);
      expect(tickOffsetsMs(plan.beatIntervalSeconds, 2), [0, 1000]);
      expect(repDurationMs(plan), 3000);
    });

    test('TC-2: 0.5 s, 2/3 beats', () {
      final plan = _plan(tenths: 5, first: 2, second: 3);
      expect(_durations(plan), [1000, 1500]);
      expect(tickOffsetsMs(plan.beatIntervalSeconds, 2), [0, 500]);
      expect(tickOffsetsMs(plan.beatIntervalSeconds, 3), [0, 500, 1000]);
      expect(repDurationMs(plan), 2500);
    });

    test('spec §3/§10/§25: 0.8 s', () {
      final plan = _plan(tenths: 8, first: 1, second: 2);
      expect(_durations(plan), [800, 1600]);
      expect(phaseDurationMs(0.8, 3), 2400);
      expect(tickOffsetsMs(0.8, 3), [0, 800, 1600]);
    });

    test('TC-11: interval 1.0 → 0.7 keeps the 1:2 ratio', () {
      final normal = _plan();
      expect(_durations(normal), [1000, 2000]);
      final faster = _plan(tenths: 7);
      expect(_durations(faster), [700, 1400]);
    });
  });

  group('start sequence (spec §14–16)', () {
    final t = workoutTransitionInterval.inMilliseconds;

    test('transition interval is 1000 ms', () {
      expect(t, 1000);
    });

    test('reminder ON, countdown 5', () {
      expect(startSequenceForPlan(_plan(reminder: true)), [
        const StartStage.reminder(),
        const StartStage.transition(TransitionType.afterReminder, 1000),
        const StartStage.countdown(5000),
        const StartStage.transition(TransitionType.beforeWorkout, 1000),
      ]);
    });

    test('reminder OFF, countdown 5 (no leading transition)', () {
      expect(startSequenceForPlan(_plan()), [
        const StartStage.countdown(5000),
        const StartStage.transition(TransitionType.beforeWorkout, 1000),
      ]);
    });

    test('reminder ON, countdown 0 (one transition, no numbers)', () {
      expect(startSequenceForPlan(_plan(reminder: true, countdown: 0)), [
        const StartStage.reminder(),
        const StartStage.transition(TransitionType.beforeWorkout, 1000),
      ]);
    });

    test('reminder OFF, countdown 0', () {
      expect(startSequenceForPlan(_plan(countdown: 0)), [
        const StartStage.transition(TransitionType.beforeWorkout, 1000),
      ]);
    });

    test(
      'empty reminderMessages with reminderEnabled true is treated as OFF',
      () {
        final plan = _plan(reminder: true);
        final emptyText = SessionPlan(
          beatIntervalSeconds: plan.beatIntervalSeconds,
          countdownSeconds: plan.countdownSeconds,
          phases: plan.phases,
          breathingCueEnabled: plan.breathingCueEnabled,
          reminderEnabled: true,
          reminderMessages: const [],
          isPreview: false,
          transitionIntervalSeconds: plan.transitionIntervalSeconds,
        );
        expect(startSequenceForPlan(emptyText), [
          const StartStage.countdown(5000),
          const StartStage.transition(TransitionType.beforeWorkout, 1000),
        ]);
      },
    );

    test('preview has no start stages', () {
      expect(startSequenceForPlan(_plan(reminder: true, isPreview: true)), []);
    });
  });

  group('start flow on real catalog plans (spec test cases 31–34)', () {
    test('31: chest press, reminder ON, countdown 5', () {
      final plan = _plan(exerciseId: 'chestPress', reminder: true);
      expect(plan.reminderMessages, hasLength(3));
      expect(startSequenceForPlan(plan), [
        const StartStage.reminder(),
        const StartStage.transition(TransitionType.afterReminder, 1000),
        const StartStage.countdown(5000),
        const StartStage.transition(TransitionType.beforeWorkout, 1000),
      ]);
      expect(plan.phases.first.displayName, '밀기');
    });

    test('32: chest press, reminder OFF, countdown 5', () {
      final stages = startSequenceForPlan(_plan(exerciseId: 'chestPress'));
      expect(stages, [
        const StartStage.countdown(5000),
        const StartStage.transition(TransitionType.beforeWorkout, 1000),
      ]);
      expect(
        stages.where((s) => s.transitionType == TransitionType.afterReminder),
        isEmpty,
      );
    });

    test('33: chest press, reminder ON, countdown 0', () {
      final plan = _plan(
        exerciseId: 'chestPress',
        reminder: true,
        countdown: 0,
      );
      expect(startSequenceForPlan(plan), [
        const StartStage.reminder(),
        const StartStage.transition(TransitionType.beforeWorkout, 1000),
      ]);
    });

    test('34: chest press, reminder OFF, countdown 0', () {
      final plan = _plan(exerciseId: 'chestPress', countdown: 0);
      expect(startSequenceForPlan(plan), [
        const StartStage.transition(TransitionType.beforeWorkout, 1000),
      ]);
    });

    test('squat, reminder ON, countdown 5 then breathingPreparation', () {
      final plan = _plan(exerciseId: 'squat', reminder: true);
      expect(plan.reminderMessages, hasLength(4));
      expect(startSequenceForPlan(plan), [
        const StartStage.reminder(),
        const StartStage.transition(TransitionType.afterReminder, 1000),
        const StartStage.countdown(5000),
        const StartStage.transition(TransitionType.beforeWorkout, 1000),
      ]);
      expect(plan.phases.first.type, PhaseType.breathingPreparation);
    });
  });
}
