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
    'TC-10: every exercise shows its phase labels and default beats',
    (tester) async {
      useTallViewport(tester);
      final handle = tester.ensureSemantics();
      // Cadence exercises have their own layout (covered in running tests).
      for (final exercise in ExerciseRepository.items.where(
        (e) => !e.isCadence,
      )) {
        final platform = FakeWorkout()
          ..saved = ExerciseSessionConfiguration(exerciseId: exercise.id);
        // A fresh key per exercise so the app reloads the saved config.
        await tester.pumpWidget(
          RepBreathApp(key: ValueKey(exercise.id), platform: platform),
        );
        await tester.pumpAndSettle();
        final beats = exercise.defaultBeats;
        expect(find.text(exercise.firstPhaseLabel), findsOneWidget);
        expect(find.text(exercise.secondPhaseLabel), findsOneWidget);
        expect(
          find.bySemanticsLabel(
            '${exercise.firstPhaseLabel} 비율 ${beats.first}',
          ),
          findsOneWidget,
          reason: exercise.id,
        );
        expect(
          find.bySemanticsLabel(
            '${exercise.secondPhaseLabel} 비율 ${beats.second}',
          ),
          findsOneWidget,
          reason: exercise.id,
        );
        expect(find.textContaining('BPM'), findsNothing);
      }
      // Spec §29: squat 내려가기 3 / 올라오기 1.
      final squat = ExerciseRepository.byId('squat');
      expect(squat.firstPhaseLabel, '내려가기');
      expect(squat.secondPhaseLabel, '올라오기');
      expect(squat.defaultBeats, const PhaseBeats(3, 1));
      expect(find.text('3'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      handle.dispose();
    },
  );

  testWidgets('the start button stays fully visible above the list', (
    tester,
  ) async {
    useShortViewport(tester);
    await tester.pumpWidget(RepBreathApp(platform: FakeWorkout()));
    await tester.pumpAndSettle();

    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    final startRect = tester.getRect(find.text('운동 시작'));
    expect(startRect.bottom, lessThanOrEqualTo(screen.height + 0.5));
    expect(startRect.top, greaterThanOrEqualTo(0));
  });
}
