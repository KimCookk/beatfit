import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/main.dart';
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

/// A short, phone-sized viewport (iPhone 17 Pro class) where the settings
/// content overflows the fold so the scroll affordance is exercised.
void useShortViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// A viewport tall enough that the settings content fits without scrolling.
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

/// The opacity of the bottom scroll fade (the second [AnimatedOpacity] in the
/// settings Stack; the first is the top fade).
double bottomFadeOpacity(WidgetTester tester) {
  final fades = tester
      .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
      .toList();
  return fades.last.opacity;
}

double topFadeOpacity(WidgetTester tester) {
  final fades = tester
      .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
      .toList();
  return fades.first.opacity;
}

ScrollController listController(WidgetTester tester) =>
    tester.widget<ListView>(find.byType(ListView)).controller!;

void main() {
  testWidgets(
    'scrollable short viewport shows bottom fade, scrolled-to-end hides it',
    (tester) async {
      useShortViewport(tester);
      await tester.pumpWidget(RepBreathApp(platform: FakeWorkout()));
      await tester.pumpAndSettle();

      // Content overflows: the bottom fade hints there is more below, and the
      // top fade is hidden because we start at the top.
      expect(bottomFadeOpacity(tester), 1);
      expect(topFadeOpacity(tester), 0);

      // Scrolling to the very end removes the bottom fade and reveals the top.
      final controller = listController(tester);
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(bottomFadeOpacity(tester), 0);
      expect(topFadeOpacity(tester), 1);
    },
  );

  testWidgets('tall viewport that does not scroll hides both fades', (
    tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(RepBreathApp(platform: FakeWorkout()));
    await tester.pumpAndSettle();

    final controller = listController(tester);
    expect(
      controller.position.maxScrollExtent,
      0,
      reason: 'content fits, so the list is not scrollable',
    );
    expect(bottomFadeOpacity(tester), 0);
    expect(topFadeOpacity(tester), 0);
  });

  testWidgets(
    'switching to reminder mode scrolls the exercise dropdown into view',
    (tester) async {
      useShortViewport(tester);
      await tester.pumpWidget(RepBreathApp(platform: FakeWorkout()));
      await tester.pumpAndSettle();

      await tapVisible(tester, '리마인더 모드');

      // The dropdown is now within the visible viewport (above the fold).
      final dropdownRect = tester.getRect(find.byType(DropdownButton<String>));
      final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
      expect(dropdownRect.bottom, lessThanOrEqualTo(screen.height));
      expect(dropdownRect.top, greaterThanOrEqualTo(0));
    },
  );

  testWidgets('start button stays visible above the last item in both modes', (
    tester,
  ) async {
    useShortViewport(tester);
    await tester.pumpWidget(RepBreathApp(platform: FakeWorkout()));
    await tester.pumpAndSettle();

    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;

    Rect startRect() => tester.getRect(find.text('운동 시작'));

    // Preparation mode: the fixed footer button is fully on-screen.
    expect(startRect().bottom, lessThanOrEqualTo(screen.height + 0.5));
    expect(startRect().top, greaterThanOrEqualTo(0));

    // Reminder mode (longer content): still fully on-screen, not clipped.
    await tapVisible(tester, '리마인더 모드');
    expect(startRect().bottom, lessThanOrEqualTo(screen.height + 0.5));
    expect(startRect().top, greaterThanOrEqualTo(0));

    // The dropdown (last interactive item in reminder mode) does not sit
    // under the footer button.
    final dropdownRect = tester.getRect(find.byType(DropdownButton<String>));
    expect(dropdownRect.bottom, lessThanOrEqualTo(startRect().top + 0.5));
  });
}
