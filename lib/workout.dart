import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'exercise.dart';
import 'session_plan.dart';

/// The stable Dart ↔ Native boundary (design §3.5). `SessionPlan` in,
/// `SessionSnapshot` out, four control methods. A future Dart-runtime
/// implementation can implement the same interface (NFR-5).
abstract class WorkoutPlatform {
  ValueListenable<SessionSnapshot> get snapshot;
  Future<ExerciseSessionConfiguration> loadSettings();
  Future<void> saveSettings(ExerciseSessionConfiguration cfg);
  Future<void> start(SessionPlan plan); // preview is a flag inside the plan
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();

  /// Asks native to re-emit its current snapshot (spec §32 foreground resync).
  Future<void> requestSnapshot();
}

/// Method-channel-backed platform. Serializes the plan under the `plan` key
/// (design §1.2) and decodes snapshots via [SessionSnapshot.fromMap]. Channel
/// names are unchanged.
class NativeWorkoutPlatform implements WorkoutPlatform {
  NativeWorkoutPlatform() {
    _subscription = const EventChannel('rep_breath/events')
        .receiveBroadcastStream()
        .listen(
          (event) => _snapshot.value = SessionSnapshot.fromMap(
            Map<Object?, Object?>.from(event as Map),
          ),
          onError: (Object error) => _snapshot.value = const SessionSnapshot(
            state: SessionState.error,
            message: '오디오 연결을 확인한 뒤 다시 시작해주세요.',
          ),
        );
  }

  static const _channel = MethodChannel('rep_breath/control');
  final _snapshot = ValueNotifier(const SessionSnapshot());
  late final StreamSubscription<dynamic> _subscription;

  @override
  ValueListenable<SessionSnapshot> get snapshot => _snapshot;

  @override
  Future<ExerciseSessionConfiguration> loadSettings() async =>
      ExerciseSessionConfiguration.fromMap(
        await _channel.invokeMapMethod<Object?, Object?>('loadSettings') ?? {},
      );

  @override
  Future<void> saveSettings(ExerciseSessionConfiguration cfg) =>
      _channel.invokeMethod<void>('saveSettings', cfg.toMap());

  @override
  Future<void> start(SessionPlan plan) =>
      _channel.invokeMethod<void>('start', {'plan': plan.toMap()});

  @override
  Future<void> pause() => _channel.invokeMethod<void>('pause');

  @override
  Future<void> resume() => _channel.invokeMethod<void>('resume');

  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');

  @override
  Future<void> requestSnapshot() =>
      _channel.invokeMethod<void>('requestSnapshot');

  Future<void> dispose() async {
    await _subscription.cancel();
    _snapshot.dispose();
  }
}
