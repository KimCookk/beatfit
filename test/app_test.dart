import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/main.dart';
import 'package:rep_breath/workout.dart';

class FakeWorkout extends WorkoutPlatform {
  @override
  final ValueNotifier<WorkoutState> state = ValueNotifier(const WorkoutState());
  WorkoutSettings saved = const WorkoutSettings();
  final calls = <String>[];
  bool failStart = false;
  @override
  Future<WorkoutSettings> loadSettings() async => saved;
  @override
  Future<void> saveSettings(WorkoutSettings settings) async => saved = settings;
  @override
  Future<void> start(WorkoutSettings settings, {bool preview = false}) async {
    calls.add(preview ? 'preview' : 'start');
    if (failStart) throw Exception('audio unavailable');
    state.value = WorkoutState(status: WorkoutStatus.running, preview: preview);
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    state.value = const WorkoutState(status: WorkoutStatus.paused);
  }

  @override
  Future<void> resume() async {
    calls.add('resume');
    state.value = const WorkoutState(status: WorkoutStatus.preparing);
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    state.value = const WorkoutState();
  }
}

Future<void> tapVisible(WidgetTester tester, String text) async {
  final finder = find.text(text);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Use a tall viewport so the settings ListView lays out all of its items
/// without the default 800x600 harness pushing controls off-screen (which
/// makes `ensureVisible` + `tap` mis-hit). Mirrors reminder_mode_test.dart.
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
      await tapVisible(tester, '이완 먼저');
      expect(platform.saved.contractionFirst, isFalse);
      await tapVisible(tester, '한 번 미리 듣기');
      expect(find.text('미리 듣기 정지'), findsOneWidget);
      expect(find.text('운동 시작'), findsOneWidget);
      await tapVisible(tester, '운동 시작');
      expect(platform.calls, ['stop', 'preview', 'stop', 'start']);
      expect(find.text('일시정지'), findsOneWidget);
      expect(find.text('운동 시작'), findsNothing);
      // Simulate a phone call or headphone disconnection from the native engine.
      platform.state.value = const WorkoutState(status: WorkoutStatus.paused);
      await tester.pumpAndSettle();
      await tapVisible(tester, '재개');
      expect(platform.calls.last, 'resume');
      await tapVisible(tester, '정지');
      expect(find.text('운동 시작'), findsOneWidget);
      expect(platform.saved.contractionFirst, isFalse);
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
    platform.state.value = const WorkoutState(
      status: WorkoutStatus.preparing,
      remaining: 2,
    );
    await tester.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
    expect(find.text('초 후 시작'), findsOneWidget);
    platform.state.value = const WorkoutState(
      status: WorkoutStatus.running,
      count: 12,
      phase: 'contraction',
    );
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
    expect(find.text('수축 · 내쉬기'), findsOneWidget);
    platform.state.value = const WorkoutState(
      status: WorkoutStatus.running,
      count: 12,
      phase: 'release',
    );
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
    expect(find.text('이완 · 들이쉬기'), findsOneWidget);
    platform.state.value = const WorkoutState(
      status: WorkoutStatus.paused,
      count: 12,
      phase: 'release',
    );
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
    expect(find.text('운동 멈춤'), findsOneWidget);
    expect(find.text('재개'), findsOneWidget);
  });

  testWidgets('pausing during preparation stays on the preparation screen', (
    tester,
  ) async {
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    await tapVisible(tester, '운동 시작');
    platform.state.value = const WorkoutState(
      status: WorkoutStatus.preparing,
      phase: 'preparation',
      remaining: 10,
    );
    await tester.pumpAndSettle();
    expect(find.text('10'), findsOneWidget);
    platform.state.value = const WorkoutState(
      status: WorkoutStatus.paused,
      phase: 'preparation',
      remaining: 9,
    );
    await tester.pumpAndSettle();
    expect(find.text('운동 멈춤'), findsNothing);
    expect(find.text('준비'), findsOneWidget);
    expect(find.text('9'), findsOneWidget);
    expect(find.text('재개'), findsOneWidget);
  });

  testWidgets('contraction stepper advances in 0.5 second increments', (
    tester,
  ) async {
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    // Default contractionHalf = 2 → "1 초" (no trailing .0).
    expect(find.text('1 초'), findsOneWidget);
    expect(find.text('1.0 초'), findsNothing);
    final plus = find.byTooltip('수축시간 시간 늘리기');
    await tester.ensureVisible(plus);
    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(find.text('1.5 초'), findsOneWidget);
    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(find.text('2 초'), findsOneWidget);
    expect(find.text('2.0 초'), findsNothing);
  });

  testWidgets('progress ring is active during contraction and idle otherwise', (
    tester,
  ) async {
    // The ring wraps the phase number as a CustomPaint whose painter progress
    // animates 0 -> 1 only while a contraction/release phase runs. Read the
    // painter's `progress` field dynamically (the painter type is private).
    double ringProgress() {
      final paint = tester.widget<CustomPaint>(
        find.byKey(const ValueKey('phase-progress-ring')),
      );
      return (paint.painter as dynamic).progress as double;
    }

    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    await tapVisible(tester, '운동 시작');
    platform.state.value = const WorkoutState(
      status: WorkoutStatus.running,
      count: 1,
      phase: 'contraction',
      phaseSeconds: 2,
    );
    await tester.pump();
    // Advance into the middle of the 2s animation to catch partial progress.
    await tester.pump(const Duration(seconds: 1));
    expect(ringProgress(), greaterThan(0));

    // Preparation keeps the ring inactive (no progress arc).
    platform.state.value = const WorkoutState(
      status: WorkoutStatus.preparing,
      phase: 'preparation',
      remaining: 3,
      phaseSeconds: 0,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('phase-progress-ring')),
      findsNothing,
      reason: 'preparation uses the number-only layout without a ring',
    );

    // The paused state keeps the ring collapsed to 0%.
    platform.state.value = const WorkoutState(
      status: WorkoutStatus.paused,
      count: 1,
      phase: 'contraction',
      phaseSeconds: 2,
    );
    await tester.pumpAndSettle();
    expect(ringProgress(), 0);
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
