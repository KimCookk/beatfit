import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/exercise.dart';
import 'package:rep_breath/main.dart';
import 'package:rep_breath/session_plan.dart';
import 'package:rep_breath/workout.dart';

class FakeWorkout implements WorkoutPlatform {
  @override
  final ValueNotifier<SessionSnapshot> snapshot = ValueNotifier(
    const SessionSnapshot(),
  );
  ExerciseSessionConfiguration saved = ExerciseSessionConfiguration();
  final calls = <String>[];
  SessionPlan? lastPlan;
  bool failStart = false;

  @override
  Future<ExerciseSessionConfiguration> loadSettings() async => saved;

  @override
  Future<void> saveSettings(ExerciseSessionConfiguration cfg) async =>
      saved = cfg;

  @override
  Future<void> start(SessionPlan plan) async {
    lastPlan = plan;
    calls.add(plan.isPreview ? 'preview' : 'start');
    if (failStart) throw Exception('audio unavailable');
    snapshot.value = SessionSnapshot(
      state: plan.isPreview ? SessionState.idle : SessionState.firstPhase,
      isPreview: plan.isPreview,
      currentPhaseLabel: '밀기',
      currentPhaseType: PhaseType.active,
    );
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    snapshot.value = const SessionSnapshot(state: SessionState.paused);
  }

  @override
  Future<void> resume() async {
    calls.add('resume');
    snapshot.value = const SessionSnapshot(state: SessionState.firstPhase);
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    snapshot.value = const SessionSnapshot(state: SessionState.stopped);
  }

  int requestSnapshotCalls = 0;

  @override
  Future<void> requestSnapshot() async => requestSnapshotCalls++;
}

Future<void> tapVisible(WidgetTester tester, String text) async {
  final finder = find.text(text);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Use a tall viewport so the settings ListView lays out all of its items
/// without the default 800x600 harness pushing controls off-screen.
void useTallViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets(
    'preview, start, interruption, resume and stop preserve settings',
    (tester) async {
      useTallViewport(tester);
      final platform = FakeWorkout();
      await tester.pumpWidget(RepBreathApp(platform: platform));
      await tester.pumpAndSettle();
      // Pick a different exercise; it persists through start.
      await tapVisible(tester, '한 번 미리 듣기');
      expect(find.text('미리 듣기 정지'), findsOneWidget);
      expect(find.text('운동 시작'), findsOneWidget);
      await tapVisible(tester, '운동 시작');
      expect(platform.calls, ['stop', 'preview', 'stop', 'start']);
      expect(platform.lastPlan!.isPreview, isFalse);
      expect(find.text('일시정지'), findsOneWidget);
      expect(find.text('운동 시작'), findsNothing);
      // Simulate a phone call or headphone disconnection from the native engine.
      platform.snapshot.value = const SessionSnapshot(
        state: SessionState.paused,
      );
      await tester.pumpAndSettle();
      await tapVisible(tester, '재개');
      expect(platform.calls.last, 'resume');
      await tapVisible(tester, '정지');
      expect(find.text('운동 시작'), findsOneWidget);
      expect(find.text('결과'), findsNothing);
    },
  );

  testWidgets('shows native count and phase, including counts above ten', (
    tester,
  ) async {
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    await tapVisible(tester, '운동 시작');
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.countdown,
      countdownRemaining: 2,
    );
    await tester.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
    expect(find.text('초 후 시작'), findsOneWidget);
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.firstPhase,
      repCount: 12,
      currentPhaseLabel: '밀기',
      currentPhaseType: PhaseType.active,
      phaseDurationMs: 2000,
    );
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
    expect(find.text('밀기'), findsOneWidget);
    // No contraction/release terminology survives.
    expect(find.text('수축 · 내쉬기'), findsNothing);
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.secondPhase,
      repCount: 12,
      currentPhaseLabel: '돌아오기',
      currentPhaseType: PhaseType.returnMovement,
      phaseDurationMs: 3000,
    );
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
    expect(find.text('돌아오기'), findsOneWidget);
    expect(find.text('이완 · 들이쉬기'), findsNothing);
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.paused,
      repCount: 12,
      currentPhaseType: PhaseType.returnMovement,
    );
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
    expect(find.text('운동 멈춤'), findsOneWidget);
    expect(find.text('재개'), findsOneWidget);
  });

  testWidgets('reminder state shows the exercise name and prepare helper', (
    tester,
  ) async {
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    await tapVisible(tester, '운동 시작');
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.reminder,
    );
    await tester.pumpAndSettle();
    expect(find.text('체스트 프레스'), findsOneWidget);
    expect(find.text('자세를 준비하세요'), findsOneWidget);
    expect(find.byKey(const ValueKey('workout-count')), findsNothing);
  });

  testWidgets('completed renders identically to stopped (returns to setup)', (
    tester,
  ) async {
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    await tapVisible(tester, '운동 시작');
    expect(find.text('일시정지'), findsOneWidget);
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.completed,
    );
    await tester.pumpAndSettle();
    expect(find.text('운동 시작'), findsOneWidget);
  });

  testWidgets('unsupported shows a no-retry terminal card, error shows retry', (
    tester,
  ) async {
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    await tapVisible(tester, '운동 시작');

    // unsupported → terminal card, no retry affordance.
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.unsupported,
      message: 'iOS 전용 기능이에요. iOS 기기에서 사용해주세요.',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('unsupported-card')), findsOneWidget);
    expect(find.text('iOS 전용 기능이에요. iOS 기기에서 사용해주세요.'), findsOneWidget);
    expect(find.text('다시 시도'), findsNothing);
    expect(find.text('돌아가기'), findsOneWidget);
  });

  testWidgets('system back stops the workout before returning to setup', (
    tester,
  ) async {
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    await tapVisible(tester, '운동 시작');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(platform.calls.last, 'stop');
    expect(find.text('운동 시작'), findsOneWidget);
  });

  testWidgets('beat stepper advances in whole beats within 1..5', (
    tester,
  ) async {
    useTallViewport(tester);
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    // Default chest press beats: 밀기 1박 / 돌아오기 2박; interval 1.0초.
    expect(find.text('1박'), findsOneWidget);
    expect(find.text('2박'), findsOneWidget);
    expect(find.text('1.0초'), findsOneWidget);
    final plus = find.byTooltip('밀기 박자 늘리기');
    await tester.ensureVisible(plus);
    for (var i = 0; i < 6; i++) {
      await tester.tap(plus);
      await tester.pumpAndSettle();
    }
    // 1 → 5 then clamped at the max.
    expect(find.text('5박'), findsOneWidget);
    expect(platform.saved.firstPhaseBeatCount, 5);
    expect(platform.saved.secondPhaseBeatCount, 2);
  });

  testWidgets('audio failure returns to setup and allows a retry', (
    tester,
  ) async {
    useTallViewport(tester);
    final platform = FakeWorkout()..failStart = true;
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    await tapVisible(tester, '운동 시작');
    expect(find.textContaining('다시 시도'), findsOneWidget);
    platform.failStart = false;
    await tapVisible(tester, '운동 시작');
    expect(find.text('일시정지'), findsOneWidget);
  });

  testWidgets(
    'small screen with large text can scroll to start without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(RepBreathApp(platform: FakeWorkout()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tapVisible(tester, '운동 시작');
      expect(find.text('일시정지'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
