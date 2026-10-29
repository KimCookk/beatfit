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

/// Use a tall viewport so the settings ListView lays out without the default
/// 800x600 harness obscuring list items.
void useTallViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> tapVisible(WidgetTester tester, String text) async {
  final finder = find.text(text);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('reminder toggle defaults off and flips on tap', (tester) async {
    useTallViewport(tester);
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();

    // Reminder is OFF by default (§3.4).
    expect(platform.saved.reminderEnabled, isFalse);

    final reminderToggle = find.descendant(
      of: find.ancestor(of: find.text('리마인더'), matching: find.byType(Row)),
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(reminderToggle);
    await tester.tap(reminderToggle);
    await tester.pumpAndSettle();
    expect(platform.saved.reminderEnabled, isTrue);
  });

  testWidgets('breathing toggle shows the exact helper text and is on', (
    tester,
  ) async {
    useTallViewport(tester);
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();

    // Breathing guidance ON by default with the verbatim helper copy.
    expect(platform.saved.breathingCueEnabled, isTrue);
    expect(find.text('동작이 바뀔 때 들이마시고 내쉬는 타이밍을 알려드려요.'), findsOneWidget);

    final breathingToggle = find.descendant(
      of: find.ancestor(of: find.text('호흡 안내'), matching: find.byType(Row)),
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(breathingToggle);
    await tester.tap(breathingToggle);
    await tester.pumpAndSettle();
    expect(platform.saved.breathingCueEnabled, isFalse);
  });

  testWidgets('exercise dropdown is always active with the seven items', (
    tester,
  ) async {
    useTallViewport(tester);
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();

    DropdownButton<String> dropdown() => tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );

    expect(dropdown().items!.length, 7);
    // Always enabled — the flow is always exercise-based.
    expect(dropdown().onChanged, isNotNull);
    expect(dropdown().items!.map((i) => i.value).toList(), [
      'chestPress',
      'latPulldown',
      'shoulderPress',
      'legPress',
      'legCurl',
      'bicepCurl',
      'squat',
    ]);
  });

  testWidgets('reminder phase renders a minimal label with no ring or number', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RepSessionScreen(
            snapshot: const SessionSnapshot(state: SessionState.reminder),
            busy: false,
            exerciseName: '체스트 프레스',
            onPauseOrResume: () {},
            onStop: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('체스트 프레스'), findsOneWidget);
    expect(find.text('자세를 준비하세요'), findsOneWidget);
    expect(find.byKey(const ValueKey('workout-count')), findsNothing);
    expect(find.byKey(const ValueKey('phase-progress-ring')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
