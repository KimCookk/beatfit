import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
  testWidgets(
    'guidance toggle is on by default, after 호흡 안내, changes only itself',
    (tester) async {
      useTallViewport(tester);
      final platform = FakeWorkout();
      await tester.pumpWidget(RepBreathApp(platform: platform));
      await tester.pumpAndSettle();
      expect(platform.saved.guidanceCueEnabled, isTrue);
      expect(find.text('동작이 바뀔 때 "내려가기"처럼 짧게 말로 알려드려요.'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('동작 안내')).dy,
        greaterThan(tester.getTopLeft(find.text('호흡 안내')).dy),
      );
      final before = platform.saved;
      final toggle = find.descendant(
        of: find.ancestor(of: find.text('동작 안내'), matching: find.byType(Row)),
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final saved = platform.saved;
      expect(saved.guidanceCueEnabled, isFalse);
      expect(saved.breathingCueEnabled, before.breathingCueEnabled);
      expect(saved.reminderEnabled, before.reminderEnabled);
      expect(saved.beatIntervalTenths, before.beatIntervalTenths);
      expect(saved.countdownSeconds, before.countdownSeconds);
      expect(saved.exerciseId, before.exerciseId);
    },
  );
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

  group('reminder cue body (exercise-reminders design §6.2)', () {
    const cue = '손목과 팔꿈치가 밀어내는 방향으로 자연스럽게 이어지게 해주세요.';
    const cueSnapshot = SessionSnapshot(
      state: SessionState.reminder,
      reminderCueIndex: 1,
      reminderCueCount: 3,
      reminderCueText: cue,
    );

    Future<void> pumpCue(WidgetTester tester, {double scale = 1.0}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: RepSessionScreen(
                snapshot: cueSnapshot,
                busy: false,
                exerciseName: '체스트 프레스',
                onPauseOrResume: () {},
                onStop: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('renders the current cue and its n / N position', (
      tester,
    ) async {
      await pumpCue(tester);
      final text = tester.widget<Text>(
        find.byKey(const ValueKey('reminder-cue-text')),
      );
      expect(text.data, cue);
      final indicator = tester.widget<Text>(
        find.byKey(const ValueKey('reminder-cue-indicator')),
      );
      expect(indicator.data, '2 / 3');
      expect(find.text('체스트 프레스'), findsOneWidget);
      expect(find.text('자세를 준비하세요'), findsOneWidget);
      expect(find.byKey(const ValueKey('workout-count')), findsNothing);
      expect(find.byKey(const ValueKey('phase-progress-ring')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('large text (2.0) does not overflow', (tester) async {
      await pumpCue(tester, scale: 2.0);
      expect(find.byKey(const ValueKey('reminder-cue-text')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('cue text is not a live region (no double voice)', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpCue(tester);
      SemanticsNode? node = tester.getSemantics(
        find.byKey(const ValueKey('reminder-cue-text')),
      );
      expect(node.label, contains(cue));
      while (node != null) {
        expect(node.getSemanticsData().flagsCollection.isLiveRegion, isFalse);
        node = node.parent;
      }
      handle.dispose();
    });
  });

  Future<void> pumpSession(WidgetTester tester, SessionSnapshot snap) async {
    await tester.pumpWidget(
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
    await tester.pumpAndSettle();
  }

  final preparationGlow = find.byWidgetPredicate(
    (w) =>
        w is Image &&
        w.image is AssetImage &&
        (w.image as AssetImage).assetName.endsWith('preparation_glow.png'),
  );

  for (final (type, helper) in [
    (TransitionType.afterReminder, '곧 카운트다운을 시작해요'),
    (TransitionType.beforeWorkout, '곧 시작해요'),
    (null, '곧 시작해요'),
  ]) {
    testWidgets('transition ($type) shows "$helper" with no ring or number', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpSession(
        tester,
        SessionSnapshot(state: SessionState.transition, transitionType: type),
      );
      expect(find.text('바이셉 컬'), findsOneWidget);
      expect(find.text(helper), findsOneWidget);
      expect(find.bySemanticsLabel(helper), findsWidgets);
      expect(find.byKey(const ValueKey('workout-count')), findsNothing);
      expect(find.byKey(const ValueKey('phase-progress-ring')), findsNothing);
      expect(find.byKey(const ValueKey('beat-indicator')), findsNothing);
      expect(preparationGlow, findsOneWidget);
      expect(tester.takeException(), isNull);
      handle.dispose();
    });
  }

  testWidgets('countdown shows native countdownRemaining', (tester) async {
    await pumpSession(
      tester,
      const SessionSnapshot(
        state: SessionState.countdown,
        countdownRemaining: 4,
      ),
    );
    expect(find.text('4'), findsOneWidget);
    expect(find.text('초 후 시작'), findsOneWidget);
    expect(preparationGlow, findsOneWidget);
    expect(find.byKey(const ValueKey('phase-progress-ring')), findsNothing);
  });

  testWidgets('transition keeps the app in the workout view', (tester) async {
    useTallViewport(tester);
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.transition,
      transitionType: TransitionType.beforeWorkout,
    );
    await tester.pumpAndSettle();
    expect(find.text('곧 시작해요'), findsOneWidget);
    expect(find.text('일시정지'), findsOneWidget);
  });
}
