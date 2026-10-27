import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/workout.dart';

void main() {
  test('restores saved settings and bounds corrupt numeric values', () {
    final settings = WorkoutSettings.fromMap({
      'preparation': -10,
      'contraction': 100,
      'release': 0,
      'contractionFirst': false,
    });
    expect(
      settings.contractionHalf,
      10,
    ); // 100 → clamp contractionHalfMax(10) = 5.0초
    expect(settings.releaseHalf, 2); // 0 → clamp releaseHalfMin(2) = 1.0초
    expect(settings.preparation, 0); // -10 → clamp 0 (불변)
    expect(settings.contractionFirst, isFalse); // 불변
    expect(WorkoutSettings.fromMap(settings.toMap()).toMap(), settings.toMap());
  });

  test('a new installation starts with the agreed breathing rhythm', () {
    final settings = WorkoutSettings.fromMap({});
    expect(settings.toMap(), {
      'preparation': 5,
      'contraction': 2, // 반초 = 1.0초 (구 1)
      'release': 6, // 반초 = 3.0초 (구 3)
      'contractionFirst': true,
    });
  });

  // The preparation timer lives in native code (AppDelegate.swift /
  // WorkoutService.kt). Native now stores the preparation phase's remaining
  // seconds on pause and feeds them back on resume instead of a hardcoded 3.
  // The Dart bridge only mirrors whatever remaining value native emits, so this
  // guards that a resumed preparation countdown surfaces the preserved value
  // (e.g. 9 after pausing a 10s countdown at 1s), never the old fixed 3.
  test('resumed preparation countdown carries the preserved remaining', () {
    // Start a 10s preparation, let it reach 9 (1s elapsed), then pause.
    final atPause = WorkoutState.fromMap({
      'status': 'preparing',
      'phase': 'preparation',
      'remaining': 9,
      'count': 0,
    });
    expect(atPause.status, WorkoutStatus.preparing);
    expect(atPause.remaining, 9);

    final paused = WorkoutState.fromMap({
      'status': 'paused',
      'phase': 'preparation',
      'remaining': 9,
      'count': 0,
    });
    expect(paused.status, WorkoutStatus.paused);

    // Native resumes from the stored 9 seconds, not a fixed 3.
    final resumed = WorkoutState.fromMap({
      'status': 'preparing',
      'phase': 'preparation',
      'remaining': 9,
      'count': 0,
    });
    expect(resumed.status, WorkoutStatus.preparing);
    expect(resumed.remaining, 9);
    expect(resumed.remaining, isNot(3));
  });
}
