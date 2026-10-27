import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/main.dart';
import 'package:rep_breath/ui/session_screen.dart';
import 'package:rep_breath/workout.dart';

class FakeWorkout extends WorkoutPlatform {
  @override
  final ValueNotifier<WorkoutState> state = ValueNotifier(const WorkoutState());
  WorkoutSettings saved = const WorkoutSettings();
  @override
  Future<WorkoutSettings> loadSettings() async => saved;
  @override
  Future<void> saveSettings(WorkoutSettings settings) async => saved = settings;
  @override
  Future<void> start(WorkoutSettings settings, {bool preview = false}) async {
    state.value = WorkoutState(status: WorkoutStatus.running, preview: preview);
  }

  @override
  Future<void> pause() async =>
      state.value = const WorkoutState(status: WorkoutStatus.paused);
  @override
  Future<void> resume() async =>
      state.value = const WorkoutState(status: WorkoutStatus.preparing);
  @override
  Future<void> stop() async => state.value = const WorkoutState();
}

/// Use a tall viewport so the settings ListView lays out without the default
/// 800x600 harness obscuring list items (the same reason the pre-existing
/// settings-viewport tests mis-hit-test).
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
  testWidgets('mode toggle defaults to 준비 모드 and switches on tap', (
    tester,
  ) async {
    useTallViewport(tester);
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();

    // Default selection is preparation mode.
    expect(platform.saved.mode, WorkoutMode.preparation);

    Semantics modeSemantics(String label) => tester
        .widgetList<Semantics>(
          find.ancestor(of: find.text(label), matching: find.byType(Semantics)),
        )
        .firstWhere((s) => s.properties.inMutuallyExclusiveGroup == true);

    // The toggle uses the same semantics treatment as the 시작 순서 segment.
    expect(modeSemantics('준비 모드').properties.selected, isTrue);
    expect(modeSemantics('리마인더 모드').properties.selected, isFalse);
    expect(modeSemantics('준비 모드').properties.inMutuallyExclusiveGroup, isTrue);

    // 45px+ tap target, matching the start-order toggle.
    final box = find.ancestor(
      of: find.text('리마인더 모드'),
      matching: find.byType(ConstrainedBox),
    );
    expect(
      tester.widget<ConstrainedBox>(box.first).constraints.minHeight,
      greaterThanOrEqualTo(45),
    );

    await tapVisible(tester, '리마인더 모드');
    expect(platform.saved.mode, WorkoutMode.reminder);
    expect(modeSemantics('리마인더 모드').properties.selected, isTrue);
    expect(modeSemantics('준비 모드').properties.selected, isFalse);
  });

  testWidgets(
    'exercise dropdown is disabled in prep mode, enabled in reminder',
    (tester) async {
      useTallViewport(tester);
      final platform = FakeWorkout();
      await tester.pumpWidget(RepBreathApp(platform: platform));
      await tester.pumpAndSettle();

      DropdownButton<String> dropdown() => tester
          .widget<DropdownButton<String>>(find.byType(DropdownButton<String>));

      // Three items driven by the catalog.
      expect(dropdown().items!.length, 3);

      // Disabled (onChanged == null) in preparation mode.
      expect(dropdown().onChanged, isNull);

      await tapVisible(tester, '리마인더 모드');
      // Enabled in reminder mode.
      expect(dropdown().onChanged, isNotNull);

      // The three display names are available on the menu items.
      expect(dropdown().items!.map((i) => i.value).toList(), [
        'ex1',
        'ex2',
        'ex3',
      ]);
    },
  );

  testWidgets('guidance phase renders a minimal label with no ring or number', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RepSessionScreen(
            state: const WorkoutState(
              status: WorkoutStatus.preparing,
              phase: 'guidance',
              remaining: 0,
            ),
            busy: false,
            exerciseName: '운동1',
            onPauseOrResume: () {},
            onStop: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('운동1'), findsOneWidget);
    expect(find.text('자세를 준비하세요'), findsOneWidget);
    expect(find.byKey(const ValueKey('workout-count')), findsNothing);
    expect(find.byKey(const ValueKey('phase-progress-ring')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
