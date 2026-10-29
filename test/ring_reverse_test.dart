import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/exercise.dart';
import 'package:rep_breath/main.dart';
import 'package:rep_breath/session_plan.dart';
import 'package:rep_breath/ui/session_screen.dart';
import 'package:rep_breath/workout.dart';

class FakeWorkout implements WorkoutPlatform {
  @override
  final ValueNotifier<SessionSnapshot> snapshot = ValueNotifier(
    const SessionSnapshot(),
  );
  ExerciseSessionConfiguration saved = ExerciseSessionConfiguration();
  @override
  Future<ExerciseSessionConfiguration> loadSettings() async => saved;
  @override
  Future<void> saveSettings(ExerciseSessionConfiguration cfg) async =>
      saved = cfg;
  @override
  Future<void> start(SessionPlan plan) async =>
      snapshot.value = SessionSnapshot(
        state: plan.isPreview ? SessionState.idle : SessionState.firstPhase,
        isPreview: plan.isPreview,
      );
  @override
  Future<void> pause() async =>
      snapshot.value = const SessionSnapshot(state: SessionState.paused);
  @override
  Future<void> resume() async =>
      snapshot.value = const SessionSnapshot(state: SessionState.firstPhase);
  @override
  Future<void> stop() async =>
      snapshot.value = const SessionSnapshot(state: SessionState.stopped);
  int requestSnapshotCalls = 0;
  @override
  Future<void> requestSnapshot() async => requestSnapshotCalls++;
}

void main() {
  // The painter type is private, so read its public fields dynamically via the
  // CustomPaint located by the stable 'phase-progress-ring' key.
  bool ringReversed(WidgetTester tester) {
    final paint = tester.widget<CustomPaint>(
      find.byKey(const ValueKey('phase-progress-ring')),
    );
    return (paint.painter as dynamic).reversed as bool;
  }

  double ringProgress(WidgetTester tester) {
    final paint = tester.widget<CustomPaint>(
      find.byKey(const ValueKey('phase-progress-ring')),
    );
    return (paint.painter as dynamic).progress as double;
  }

  testWidgets(
    'ring gradient reverses for returnMovement, not for the active phase',
    (tester) async {
      final platform = FakeWorkout();
      await tester.pumpWidget(RepBreathApp(platform: platform));
      await tester.pumpAndSettle();
      await tester.tap(find.text('운동 시작'));
      await tester.pumpAndSettle();

      // Active (first) phase: arc active with progress, gradient NOT reversed.
      platform.snapshot.value = const SessionSnapshot(
        state: SessionState.firstPhase,
        repCount: 1,
        currentPhaseLabel: '밀기',
        currentPhaseType: PhaseType.active,
        phaseDurationMs: 2000,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(ringProgress(tester), greaterThan(0));
      expect(ringReversed(tester), isFalse);

      // returnMovement phase: flips the gradient flag to reversed while the arc
      // is again active.
      platform.snapshot.value = const SessionSnapshot(
        state: SessionState.secondPhase,
        repCount: 1,
        currentPhaseLabel: '돌아오기',
        currentPhaseType: PhaseType.returnMovement,
        phaseDurationMs: 2000,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(ringProgress(tester), greaterThan(0));
      expect(ringReversed(tester), isTrue);
    },
  );

  testWidgets('ring is inactive (0%) in countdown and paused states', (
    tester,
  ) async {
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    await tester.tap(find.text('운동 시작'));
    await tester.pumpAndSettle();

    // countdown uses the number-only layout — no ring at all.
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.countdown,
      countdownRemaining: 3,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phase-progress-ring')), findsNothing);

    // paused keeps the ring collapsed to 0%.
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.paused,
      repCount: 1,
      currentPhaseType: PhaseType.active,
      phaseDurationMs: 2000,
    );
    await tester.pumpAndSettle();
    expect(ringProgress(tester), 0);
  });

  Future<void> pumpSession(WidgetTester tester, SessionSnapshot snap) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RepSessionScreen(
              snapshot: snap,
              busy: false,
              exerciseName: '바이셉 컬',
              onPauseOrResume: () {},
              onStop: () {},
            ),
          ),
        ),
      );

  testWidgets('a 500 ms phase shows an animating ring and the beat line', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpSession(
      tester,
      const SessionSnapshot(
        state: SessionState.secondPhase,
        repCount: 3,
        currentPhaseLabel: '팔 내리기',
        currentPhaseId: 'return',
        currentPhaseType: PhaseType.returnMovement,
        currentBeat: 2,
        beatTotal: 3,
        phaseDurationMs: 500,
        phaseRemainingMs: 500,
      ),
    );
    expect(find.byKey(const ValueKey('phase-progress-ring')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 250));
    expect(ringProgress(tester), closeTo(0.5, 0.05));
    expect(find.byKey(const ValueKey('beat-indicator')), findsOneWidget);
    expect(find.text('2 / 3박'), findsOneWidget);
    expect(find.bySemanticsLabel('3박 중 2박째'), findsOneWidget);
    await tester.pumpAndSettle();
    handle.dispose();
  });

  testWidgets('no ring when phaseDurationMs is 0, no beat line without beats', (
    tester,
  ) async {
    await pumpSession(
      tester,
      const SessionSnapshot(
        state: SessionState.firstPhase,
        currentPhaseLabel: '팔 접기',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phase-progress-ring')), findsNothing);
    expect(find.byKey(const ValueKey('beat-indicator')), findsNothing);
  });

  testWidgets('resync snapshot starts the ring mid-phase', (tester) async {
    await pumpSession(
      tester,
      const SessionSnapshot(
        state: SessionState.secondPhase,
        repCount: 8,
        currentPhaseLabel: '팔 내리기',
        currentPhaseId: 'return',
        currentPhaseType: PhaseType.returnMovement,
        currentBeat: 2,
        beatTotal: 3,
        phaseDurationMs: 3000,
        phaseRemainingMs: 1500,
      ),
    );
    expect(ringProgress(tester), closeTo(0.5, 0.05));
    await tester.pumpAndSettle();
  });

  testWidgets('a per-beat snapshot does not restart the ring', (tester) async {
    SessionSnapshot beat(int n, int remaining) => SessionSnapshot(
      state: SessionState.secondPhase,
      repCount: 1,
      currentPhaseLabel: '팔 내리기',
      currentPhaseId: 'return',
      currentPhaseType: PhaseType.returnMovement,
      currentBeat: n,
      beatTotal: 2,
      phaseDurationMs: 2000,
      phaseRemainingMs: remaining,
    );
    await pumpSession(tester, beat(1, 2000));
    await tester.pump(const Duration(milliseconds: 1200));
    final before = ringProgress(tester);
    await pumpSession(tester, beat(2, 1000));
    await tester.pump();
    expect(ringProgress(tester), greaterThanOrEqualTo(before));
    expect(find.text('2 / 2박'), findsOneWidget);
    await tester.pumpAndSettle();
  });
}
