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

void main() {
  // The painter type is private, so read its public fields dynamically via the
  // CustomPaint located by the stable 'phase-progress-ring' key (same approach
  // as app_test.dart's ring test).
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

  testWidgets('ring gradient is reversed for release and not for contraction', (
    tester,
  ) async {
    final platform = FakeWorkout();
    await tester.pumpWidget(RepBreathApp(platform: platform));
    await tester.pumpAndSettle();
    await tester.tap(find.text('운동 시작'));
    await tester.pumpAndSettle();

    // Contraction: arc active with progress, gradient NOT reversed.
    platform.state.value = const WorkoutState(
      status: WorkoutStatus.running,
      count: 1,
      phase: 'contraction',
      phaseSeconds: 2,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(ringProgress(tester), greaterThan(0));
    expect(ringReversed(tester), isFalse);

    // Release: switching phase flips the gradient flag to reversed while the
    // arc is again active — this is the observable proxy for shouldRepaint
    // reacting to the flag on a contraction↔release transition.
    platform.state.value = const WorkoutState(
      status: WorkoutStatus.running,
      count: 1,
      phase: 'release',
      phaseSeconds: 2,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(ringProgress(tester), greaterThan(0));
    expect(ringReversed(tester), isTrue);
  });
}
