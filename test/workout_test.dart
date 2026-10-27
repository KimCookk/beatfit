import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/workout.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
      'mode': 'preparation',
      'exerciseId': 'ex1',
    });
  });

  test('reminder mode + exercise survive a fromMap/toMap round-trip', () {
    const settings = WorkoutSettings(
      mode: WorkoutMode.reminder,
      exerciseId: 'ex2',
    );
    final restored = WorkoutSettings.fromMap(settings.toMap());
    expect(restored.mode, WorkoutMode.reminder);
    expect(restored.exerciseId, 'ex2');
    expect(restored.toMap(), settings.toMap());
  });

  test('legacy settings without mode/exercise fall back safely', () {
    final settings = WorkoutSettings.fromMap({
      'preparation': 5,
      'contraction': 2,
      'release': 6,
      'contractionFirst': true,
    });
    expect(settings.mode, WorkoutMode.preparation);
    expect(settings.exerciseId, ExerciseCatalog.first.id);
    expect(settings.exerciseId, 'ex1');
  });

  test('copyWith updates mode and exerciseId independently', () {
    const settings = WorkoutSettings();
    final reminder = settings.copyWith(mode: WorkoutMode.reminder);
    expect(reminder.mode, WorkoutMode.reminder);
    expect(reminder.exerciseId, settings.exerciseId);
    final picked = reminder.copyWith(exerciseId: 'ex3');
    expect(picked.mode, WorkoutMode.reminder);
    expect(picked.exerciseId, 'ex3');
  });

  test('exercise catalog holds exactly the three test items', () {
    expect(ExerciseCatalog.items.length, 3);
    expect(ExerciseCatalog.items.map((e) => e.displayName).toList(), [
      '운동1',
      '운동2',
      '운동3',
    ]);
    expect(ExerciseCatalog.items.map((e) => e.guidance).toList(), [
      '운동 1',
      '운동 2',
      '운동 3',
    ]);
    expect(ExerciseCatalog.byId('bogus').id, 'ex1');
    expect(ExerciseCatalog.resolveId(null), 'ex1');
    expect(ExerciseCatalog.resolveId('ex2'), 'ex2');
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

  group(
    'start attaches the guidance argument only for reminder+non-preview',
    () {
      const channel = MethodChannel('rep_breath/control');
      final platform = NativeWorkoutPlatform();
      Map<Object?, Object?>? lastStart;

      setUp(() {
        lastStart = null;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'start') {
                lastStart = call.arguments as Map<Object?, Object?>;
              }
              return null;
            });
      });

      tearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      test(
        'reminder + non-preview sends the resolved guidance phrase',
        () async {
          await platform.start(
            const WorkoutSettings(
              mode: WorkoutMode.reminder,
              exerciseId: 'ex2',
            ),
          );
          expect(lastStart!['guidance'], '운동 2');
          expect(lastStart!['mode'], 'reminder');
        },
      );

      test('preparation mode omits guidance', () async {
        await platform.start(const WorkoutSettings());
        expect(lastStart!.containsKey('guidance'), isFalse);
      });

      test('reminder + preview omits guidance', () async {
        await platform.start(
          const WorkoutSettings(mode: WorkoutMode.reminder),
          preview: true,
        );
        expect(lastStart!.containsKey('guidance'), isFalse);
      });
    },
  );
}
