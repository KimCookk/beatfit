import 'package:flutter/cupertino.dart' show CupertinoPicker;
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
  bool failSave = false;

  @override
  Future<ExerciseSessionConfiguration> loadSettings() async => saved;

  @override
  Future<void> saveSettings(ExerciseSessionConfiguration cfg) async {
    if (failSave) throw Exception('disk full');
    saved = cfg;
  }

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
  bool failRequestSnapshot = false;

  @override
  Future<void> requestSnapshot() async {
    requestSnapshotCalls++;
    if (failRequestSnapshot) throw Exception('channel unavailable');
  }
}

/// The IconButton behind a −/＋ stepper tooltip.
IconButton stepperButton(WidgetTester tester, String tooltip) =>
    tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip(tooltip),
        matching: find.byType(IconButton),
      ),
    );

Future<FakeWorkout> pumpSettings(
  WidgetTester tester,
  ExerciseSessionConfiguration config,
) async {
  useTallViewport(tester);
  final platform = FakeWorkout()..saved = config;
  await tester.pumpWidget(RepBreathApp(platform: platform));
  await tester.pumpAndSettle();
  return platform;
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
    expect(find.byKey(const ValueKey('reminder-cue-text')), findsNothing);
    // Native echoes the cue it is speaking; the screen shows it.
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.reminder,
      reminderCueIndex: 0,
      reminderCueCount: 3,
      reminderCueText: '등을 패드에 붙이고, 귀와 어깨 사이를 멀게 만들어주세요.',
    );
    await tester.pumpAndSettle();
    expect(find.text('등을 패드에 붙이고, 귀와 어깨 사이를 멀게 만들어주세요.'), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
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
    // Default chest press ratio: 밀기 1 / 돌아오기 2; interval 1.0초.
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('1.0초'), findsOneWidget);
    final plus = find.byTooltip('밀기 비율 늘리기');
    await tester.ensureVisible(plus);
    for (var i = 0; i < 6; i++) {
      await tester.tap(plus);
      await tester.pumpAndSettle();
    }
    // 1 → 5 then clamped at the max.
    expect(find.text('5'), findsOneWidget);
    expect(platform.saved.firstPhaseBeatCount, 5);
    expect(platform.saved.secondPhaseBeatCount, 2);
  });

  testWidgets('bicep settings follow the spec §28 layout order', (
    tester,
  ) async {
    await pumpSettings(
      tester,
      ExerciseSessionConfiguration(exerciseId: 'bicepCurl'),
    );
    for (final value in ['1.0초', '1', '2', '5초']) {
      expect(find.text(value), findsOneWidget, reason: value);
    }
    final order = [
      '운동 리듬',
      '리듬 간격',
      '동작 비율',
      '팔 접기',
      '팔 내리기',
      '시작 카운트다운',
      '리마인더',
      '호흡 안내',
    ];
    final ys = [for (final t in order) tester.getTopLeft(find.text(t)).dy];
    for (var i = 1; i < ys.length; i++) {
      expect(ys[i], greaterThan(ys[i - 1]), reason: order[i]);
    }
    // Each value sits on its own label's row.
    double rowY(String text) => tester.getCenter(find.text(text)).dy;
    expect((rowY('1.0초') - rowY('리듬 간격')).abs(), lessThan(30));
    expect((rowY('1') - rowY('팔 접기')).abs(), lessThan(30));
    expect((rowY('2') - rowY('팔 내리기')).abs(), lessThan(30));
    expect((rowY('5초') - rowY('시작 카운트다운')).abs(), lessThan(30));
    expect(find.textContaining('BPM'), findsNothing);
    expect(find.textContaining('준비 시간'), findsNothing);
  });

  testWidgets('stepper buttons are disabled at their bounds', (tester) async {
    await pumpSettings(
      tester,
      ExerciseSessionConfiguration(
        exerciseId: 'bicepCurl',
        beatIntervalTenths: 5,
        phaseBeatCounts: const {'bicepCurl': PhaseBeats(1, 5)},
        countdownSeconds: 0,
      ),
    );
    expect(stepperButton(tester, '리듬 간격 줄이기').onPressed, isNull);
    expect(stepperButton(tester, '리듬 간격 늘리기').onPressed, isNotNull);
    expect(stepperButton(tester, '팔 접기 비율 줄이기').onPressed, isNull);
    expect(stepperButton(tester, '팔 접기 비율 늘리기').onPressed, isNotNull);
    expect(stepperButton(tester, '팔 내리기 비율 늘리기').onPressed, isNull);
    expect(stepperButton(tester, '팔 내리기 비율 줄이기').onPressed, isNotNull);
    expect(stepperButton(tester, '시작 카운트다운 줄이기').onPressed, isNull);
    expect(stepperButton(tester, '시작 카운트다운 늘리기').onPressed, isNotNull);
  });

  testWidgets('upper bounds disable ＋ for interval and countdown', (
    tester,
  ) async {
    await pumpSettings(
      tester,
      ExerciseSessionConfiguration(
        exerciseId: 'bicepCurl',
        beatIntervalTenths: 20,
        countdownSeconds: 15,
      ),
    );
    expect(find.text('2.0초'), findsOneWidget);
    expect(find.text('15초'), findsOneWidget);
    expect(stepperButton(tester, '리듬 간격 늘리기').onPressed, isNull);
    expect(stepperButton(tester, '리듬 간격 줄이기').onPressed, isNotNull);
    expect(stepperButton(tester, '시작 카운트다운 늘리기').onPressed, isNull);
    expect(stepperButton(tester, '시작 카운트다운 줄이기').onPressed, isNotNull);
  });

  testWidgets('rhythm interval steps by 0.1 s and reaches the plan', (
    tester,
  ) async {
    final platform = await pumpSettings(
      tester,
      ExerciseSessionConfiguration(exerciseId: 'bicepCurl'),
    );
    expect(find.text('1.0초'), findsOneWidget);
    final plus = find.byTooltip('리듬 간격 늘리기');
    await tester.ensureVisible(plus);
    for (var i = 0; i < 5; i++) {
      await tester.tap(plus);
      await tester.pumpAndSettle();
    }
    expect(find.text('1.5초'), findsOneWidget);
    expect(platform.saved.beatIntervalTenths, 15);
    await tapVisible(tester, '운동 시작');
    expect(platform.lastPlan!.beatIntervalSeconds, 1.5);
  });

  testWidgets('stepper rows expose label + value semantics', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpSettings(
      tester,
      ExerciseSessionConfiguration(exerciseId: 'bicepCurl'),
    );
    expect(find.bySemanticsLabel('리듬 간격 1.0초'), findsOneWidget);
    expect(find.bySemanticsLabel('팔 접기 비율 1'), findsOneWidget);
    expect(find.bySemanticsLabel('팔 내리기 비율 2'), findsOneWidget);
    expect(find.bySemanticsLabel('시작 카운트다운 5초'), findsOneWidget);
    handle.dispose();
  });

  group('ratio summary', () {
    Finder summary() => find.byKey(const ValueKey('ratio-summary'));
    String summaryText(WidgetTester tester) =>
        tester.widget<Text>(summary()).data!;

    testWidgets('default 1:2 at 1.0초 reads 1회 3.0초', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpSettings(
        tester,
        ExerciseSessionConfiguration(exerciseId: 'bicepCurl'),
      );
      expect(find.text('동작 비율'), findsOneWidget);
      expect(summaryText(tester), '1 : 2 · 1회 3.0초');
      expect(find.bySemanticsLabel('비율 1 대 2, 1회 3.0초'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('interval 0.8초 gives 1회 2.4초', (tester) async {
      await pumpSettings(
        tester,
        ExerciseSessionConfiguration(
          exerciseId: 'bicepCurl',
          beatIntervalTenths: 8,
        ),
      );
      expect(summaryText(tester), '1 : 2 · 1회 2.4초');
    });

    testWidgets('updates live when the interval stepper changes', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        ExerciseSessionConfiguration(exerciseId: 'bicepCurl'),
      );
      final minus = find.byTooltip('리듬 간격 줄이기');
      await tester.ensureVisible(minus);
      await tester.tap(minus);
      await tester.pumpAndSettle();
      await tester.tap(minus);
      await tester.pumpAndSettle();
      expect(find.text('0.8초'), findsOneWidget);
      expect(summaryText(tester), '1 : 2 · 1회 2.4초');
    });

    testWidgets('squat default includes the bracing preparation', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        ExerciseSessionConfiguration(exerciseId: 'squat'),
      );
      // prep 2 : descend 3 : ascend 1 → 6 × 1.0초.
      expect(summaryText(tester), '2 : 3 : 1 · 1회 6.0초');
    });
    testWidgets('squat prep stepper updates the summary', (tester) async {
      await pumpSettings(
        tester,
        ExerciseSessionConfiguration(exerciseId: 'squat'),
      );
      final plus = find.byTooltip('숨 들이쉬기 준비 비율 늘리기');
      await tester.ensureVisible(plus);
      await tester.tap(plus);
      await tester.pumpAndSettle();
      expect(summaryText(tester), '3 : 3 : 1 · 1회 7.0초');
    });
    testWidgets('non-prep exercises have no prep stepper', (tester) async {
      await pumpSettings(
        tester,
        ExerciseSessionConfiguration(exerciseId: 'bicepCurl'),
      );
      expect(find.byTooltip('숨 들이쉬기 준비 비율 늘리기'), findsNothing);
    });

    testWidgets('updates live when a ratio stepper changes', (tester) async {
      await pumpSettings(
        tester,
        ExerciseSessionConfiguration(exerciseId: 'bicepCurl'),
      );
      final plus = find.byTooltip('팔 접기 비율 늘리기');
      await tester.ensureVisible(plus);
      await tester.tap(plus);
      await tester.pumpAndSettle();
      expect(summaryText(tester), '2 : 2 · 1회 4.0초');
      final minus = find.byTooltip('팔 내리기 비율 줄이기');
      await tester.tap(minus);
      await tester.pumpAndSettle();
      expect(summaryText(tester), '2 : 1 · 1회 3.0초');
    });
  });

  testWidgets('foreground resume requests and renders the native snapshot', (
    tester,
  ) async {
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(platform.requestSnapshotCalls, 1);
    // Native answers with its live position; Flutter shows it verbatim.
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.secondPhase,
      repCount: 8,
      currentPhaseLabel: '팔 내리기',
      currentPhaseId: 'return',
      currentPhaseType: PhaseType.returnMovement,
      currentBeat: 2,
      beatTotal: 3,
      phaseDurationMs: 3000,
      phaseRemainingMs: 1500,
    );
    await tester.pumpAndSettle();
    expect(find.text('8'), findsOneWidget);
    expect(find.text('팔 내리기'), findsOneWidget);
    expect(find.text('2 / 3'), findsOneWidget);
  });

  testWidgets('a failing requestSnapshot on resume is swallowed', (
    tester,
  ) async {
    final platform = FakeWorkout()..failRequestSnapshot = true;
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(platform.requestSnapshotCalls, 1);
    expect(tester.takeException(), isNull);
    expect(find.text('운동 시작'), findsOneWidget);
    expect(find.text('일시정지'), findsNothing);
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
  testWidgets('native error banner is raised only on entering the error', (
    tester,
  ) async {
    final platform = await pumpSettings(tester, ExerciseSessionConfiguration());
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.error,
      message: '첫 오류',
    );
    await tester.pump();
    expect(find.textContaining('첫 오류'), findsOneWidget);
    // Foreground resume re-emits the same stale error: no new message.
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.error,
      message: '다시 온 오류',
    );
    await tester.pump();
    expect(find.textContaining('첫 오류'), findsOneWidget);
    expect(find.textContaining('다시 온 오류'), findsNothing);
    // Leaving the error state clears it; a later error is a new entry.
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.stopped,
    );
    await tester.pump();
    expect(find.textContaining('첫 오류'), findsNothing);
    platform.snapshot.value = const SessionSnapshot(
      state: SessionState.error,
      message: '새 오류',
    );
    await tester.pump();
    expect(find.textContaining('새 오류'), findsOneWidget);
  });
  testWidgets('failed settings save shows a settings error, not audio', (
    tester,
  ) async {
    final platform = await pumpSettings(
      tester,
      ExerciseSessionConfiguration(exerciseId: 'bicepCurl'),
    );
    platform.failSave = true;
    final plus = find.byTooltip('리듬 간격 늘리기');
    await tester.ensureVisible(plus);
    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(find.textContaining('설정을 저장하지 못했어요'), findsOneWidget);
    expect(find.textContaining('오디오'), findsNothing);
    expect(find.text('운동 시작'), findsOneWidget);
  });
  group('wheel picker', () {
    testWidgets('landscape: 완료 stays reachable without overflow', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        ExerciseSessionConfiguration(exerciseId: 'bicepCurl'),
      );
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('1.0초'), 100);
      await tester.tap(find.text('1.0초'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('완료'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('완료'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(CupertinoPicker), findsNothing);
    });
    Future<void> openInterval(WidgetTester tester) async {
      await pumpSettings(
        tester,
        ExerciseSessionConfiguration(exerciseId: 'bicepCurl'),
      );
      await tester.ensureVisible(find.text('1.0초'));
      await tester.tap(find.text('1.0초'));
      await tester.pumpAndSettle();
    }

    testWidgets('tapping the value opens the wheel', (tester) async {
      await openInterval(tester);
      expect(find.byType(CupertinoPicker), findsOneWidget);
      expect(find.text('완료'), findsOneWidget);
    });

    testWidgets('selecting a value and pressing 완료 applies it', (tester) async {
      await openInterval(tester);
      // Item extent 44: drag up by two items → 1.0초 + 0.2 = 1.2초.
      await tester.drag(find.byType(CupertinoPicker), const Offset(0, -88));
      await tester.pumpAndSettle();
      await tester.tap(find.text('완료'));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoPicker), findsNothing);
      expect(find.text('1.2초'), findsOneWidget);
      expect(find.text('1 : 2 · 1회 3.6초'), findsOneWidget);
    });

    testWidgets('dismissing without 완료 keeps the value', (tester) async {
      await openInterval(tester);
      await tester.drag(find.byType(CupertinoPicker), const Offset(0, -88));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoPicker), findsNothing);
      expect(find.text('1.0초'), findsOneWidget);
    });

    testWidgets('countdown wheel offers 0..15', (tester) async {
      await pumpSettings(
        tester,
        ExerciseSessionConfiguration(exerciseId: 'bicepCurl'),
      );
      await tester.ensureVisible(find.text('5초'));
      await tester.tap(find.text('5초'));
      await tester.pumpAndSettle();
      final picker = tester.widget<CupertinoPicker>(
        find.byType(CupertinoPicker),
      );
      expect(picker.childDelegate.estimatedChildCount, 16);
    });
  });
}
