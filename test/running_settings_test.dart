import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/exercise.dart';
import 'package:rep_breath/main.dart';
import 'package:rep_breath/session_plan.dart';
import 'package:rep_breath/ui/rep_theme.dart';
import 'package:rep_breath/ui/session_screen.dart';
import 'package:rep_breath/workout.dart';

class FakeWorkout implements WorkoutPlatform {
  @override
  final ValueNotifier<SessionSnapshot> snapshot = ValueNotifier(
    const SessionSnapshot(),
  );
  ExerciseSessionConfiguration saved = ExerciseSessionConfiguration();
  SessionPlan? lastPlan;
  @override
  Future<ExerciseSessionConfiguration> loadSettings() async => saved;
  @override
  Future<void> saveSettings(ExerciseSessionConfiguration cfg) async =>
      saved = cfg;
  @override
  Future<void> start(SessionPlan plan) async {
    lastPlan = plan;
    snapshot.value = SessionSnapshot(
      state: SessionState.firstPhase,
      currentPhaseLabel: '러닝',
      currentPhaseType: PhaseType.active,
    );
  }

  @override
  Future<void> pause() async =>
      snapshot.value = const SessionSnapshot(state: SessionState.paused);
  @override
  Future<void> resume() async => snapshot.value = const SessionSnapshot(
    state: SessionState.firstPhase,
    currentPhaseType: PhaseType.active,
  );
  @override
  Future<void> stop() async =>
      snapshot.value = const SessionSnapshot(state: SessionState.stopped);
  @override
  Future<void> requestSnapshot() async {}
}

void tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(1000, 3000);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('running hides rhythm, ratio, toggles and preview', (
    tester,
  ) async {
    tall(tester);
    final platform = FakeWorkout()
      ..saved = ExerciseSessionConfiguration(exerciseId: 'running');
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();

    for (final hidden in ['리듬 간격', '동작 비율', '리마인더', '호흡 안내', '한 번 미리 듣기']) {
      expect(find.text(hidden), findsNothing, reason: hidden);
    }
    expect(find.text('케이던스'), findsOneWidget);
    for (final spm in RunningCadence.presets) {
      expect(find.widgetWithText(ChoiceChip, '$spm'), findsOneWidget);
    }
    expect(find.text('시작 카운트다운'), findsOneWidget);
    expect(find.text('운동 시작'), findsOneWidget);
    expect(find.textContaining('0.71초'), findsOneWidget);
  });

  testWidgets('tapping 175 saves the cadence and updates the helper', (
    tester,
  ) async {
    tall(tester);
    final platform = FakeWorkout()
      ..saved = ExerciseSessionConfiguration(exerciseId: 'running');
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ChoiceChip, '175'));
    await tester.pumpAndSettle();

    expect(platform.saved.runningCadence, 175);
    expect(find.textContaining('0.69초'), findsOneWidget);
  });

  testWidgets('other exercises keep the current layout', (tester) async {
    tall(tester);
    await tester.pumpWidget(RepBreathApp(platform: FakeWorkout()));
    await tester.pumpAndSettle();

    for (final shown in ['리듬 간격', '동작 비율', '리마인더', '호흡 안내', '한 번 미리 듣기']) {
      expect(find.text(shown), findsOneWidget, reason: shown);
    }
    expect(find.text('케이던스'), findsNothing);
  });

  testWidgets('selecting 러닝 in the dropdown switches the layout', (
    tester,
  ) async {
    tall(tester);
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('러닝').last);
    await tester.pumpAndSettle();

    expect(platform.saved.exerciseId, 'running');
    expect(find.text('케이던스'), findsOneWidget);
  });

  group('running session screen', () {
    Widget screen(SessionSnapshot snapshot, {int? spm, Duration? elapsed}) =>
        MaterialApp(
          theme: RepTheme.data,
          home: Scaffold(
            body: RepSessionScreen(
              snapshot: snapshot,
              busy: false,
              onPauseOrResume: () {},
              onStop: () {},
              exerciseName: '러닝',
              cadenceSpm: spm,
              elapsed: elapsed,
            ),
          ),
        );

    testWidgets('shows stopwatch and cadence, no rep count', (tester) async {
      tall(tester);
      await tester.pumpWidget(
        screen(
          const SessionSnapshot(
            state: SessionState.firstPhase,
            currentPhaseType: PhaseType.active,
            repCount: 9,
          ),
          spm: 170,
          elapsed: const Duration(seconds: 65),
        ),
      );
      expect(find.text('01:05'), findsOneWidget);
      expect(find.text('170 걸음/분'), findsOneWidget);
      expect(find.text('러닝'), findsOneWidget);
      expect(find.text('회'), findsNothing);
      expect(find.text('9'), findsNothing);
    });

    testWidgets('paused running shows the frozen time and 러닝 멈춤', (
      tester,
    ) async {
      tall(tester);
      await tester.pumpWidget(
        screen(
          const SessionSnapshot(state: SessionState.paused),
          spm: 160,
          elapsed: const Duration(minutes: 3, seconds: 7),
        ),
      );
      expect(find.text('러닝 멈춤'), findsOneWidget);
      expect(find.text('03:07'), findsOneWidget);
      expect(find.text('160 걸음/분'), findsOneWidget);
    });

    testWidgets('countdown still shows the countdown number', (tester) async {
      tall(tester);
      await tester.pumpWidget(
        screen(
          const SessionSnapshot(
            state: SessionState.countdown,
            countdownRemaining: 4,
          ),
          spm: 170,
          elapsed: Duration.zero,
        ),
      );
      expect(find.text('4'), findsOneWidget);
      expect(find.text('00:00'), findsNothing);
    });

    testWidgets('non-running session still shows the rep count', (
      tester,
    ) async {
      tall(tester);
      await tester.pumpWidget(
        screen(
          const SessionSnapshot(
            state: SessionState.firstPhase,
            currentPhaseType: PhaseType.active,
            currentPhaseLabel: '밀기',
            repCount: 3,
          ),
        ),
      );
      expect(find.text('3'), findsOneWidget);
      expect(find.text('회'), findsOneWidget);
    });
  });

  testWidgets('starting a running session sends a one-phase plan and shows '
      'the stopwatch', (tester) async {
    tall(tester);
    final platform = FakeWorkout()
      ..saved = ExerciseSessionConfiguration(
        exerciseId: 'running',
        runningCadence: 165,
      );
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();

    await tester.tap(find.text('운동 시작'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(platform.lastPlan!.phases.length, 1);
    expect(platform.lastPlan!.beatIntervalSeconds, closeTo(120 / 165, 1e-12));
    expect(find.text('165 걸음/분'), findsOneWidget);
    expect(find.text('00:00'), findsOneWidget);

    await tester.tap(find.text('일시정지'));
    await tester.pump();
    expect(find.text('러닝 멈춤'), findsOneWidget);
    // Leave the session so the periodic ticker is cancelled.
    await platform.stop();
    await tester.pumpAndSettle();
  });
}
