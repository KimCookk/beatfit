import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

@immutable
class WorkoutSettings {
  const WorkoutSettings({
    this.preparation = 5,
    this.contraction = 1,
    this.release = 3,
    this.contractionFirst = true,
  });

  final int preparation;
  final int contraction;
  final int release;
  final bool contractionFirst;

  factory WorkoutSettings.fromMap(Map<Object?, Object?> values) {
    int read(String key, int fallback, int min, int max) =>
        ((values[key] as num?)?.toInt() ?? fallback).clamp(min, max);
    return WorkoutSettings(
      preparation: read('preparation', 5, 0, 30),
      contraction: read('contraction', 1, 1, 5),
      release: read('release', 3, 1, 8),
      contractionFirst: values['contractionFirst'] as bool? ?? true,
    );
  }

  Map<String, Object> toMap() => {
    'preparation': preparation,
    'contraction': contraction,
    'release': release,
    'contractionFirst': contractionFirst,
  };

  WorkoutSettings copyWith({
    int? preparation,
    int? contraction,
    int? release,
    bool? contractionFirst,
  }) => WorkoutSettings(
    preparation: preparation ?? this.preparation,
    contraction: contraction ?? this.contraction,
    release: release ?? this.release,
    contractionFirst: contractionFirst ?? this.contractionFirst,
  );
}

enum WorkoutStatus { idle, preparing, running, paused, error }

@immutable
class WorkoutState {
  const WorkoutState({
    this.status = WorkoutStatus.idle,
    this.preview = false,
    this.count = 0,
    this.phase = '',
    this.remaining = 0,
    this.message,
  });

  factory WorkoutState.fromMap(Map<Object?, Object?> map) => WorkoutState(
    status: WorkoutStatus.values.firstWhere(
      (value) => value.name == map['status'],
      orElse: () => WorkoutStatus.idle,
    ),
    preview: map['preview'] == true,
    count: ((map['count'] as num?)?.toInt() ?? 0).clamp(0, 1 << 31),
    phase: map['phase'] as String? ?? '',
    remaining: ((map['remaining'] as num?)?.toInt() ?? 0).clamp(0, 30),
    message: map['message'] as String?,
  );

  final WorkoutStatus status;
  final bool preview;
  final int count;
  final String phase;
  final int remaining;
  final String? message;
}

abstract class WorkoutPlatform {
  ValueListenable<WorkoutState> get state;
  Future<WorkoutSettings> loadSettings();
  Future<void> saveSettings(WorkoutSettings settings);
  Future<void> start(WorkoutSettings settings, {bool preview = false});
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
}

class NativeWorkoutPlatform implements WorkoutPlatform {
  NativeWorkoutPlatform() {
    _subscription = const EventChannel('rep_breath/events')
        .receiveBroadcastStream()
        .listen(
          (event) => _state.value = WorkoutState.fromMap(
            Map<Object?, Object?>.from(event as Map),
          ),
          onError: (Object error) => _state.value = const WorkoutState(
            status: WorkoutStatus.error,
            message: '오디오 연결을 확인한 뒤 다시 시작해주세요.',
          ),
        );
  }

  static const _channel = MethodChannel('rep_breath/control');
  final _state = ValueNotifier(const WorkoutState());
  late final StreamSubscription<dynamic> _subscription;

  @override
  ValueListenable<WorkoutState> get state => _state;

  @override
  Future<WorkoutSettings> loadSettings() async => WorkoutSettings.fromMap(
    await _channel.invokeMapMethod<Object?, Object?>('loadSettings') ?? {},
  );

  @override
  Future<void> saveSettings(WorkoutSettings settings) =>
      _channel.invokeMethod<void>('saveSettings', settings.toMap());

  @override
  Future<void> start(WorkoutSettings settings, {bool preview = false}) =>
      _channel.invokeMethod<void>('start', {
        ...settings.toMap(),
        'preview': preview,
      });

  @override
  Future<void> pause() => _channel.invokeMethod<void>('pause');

  @override
  Future<void> resume() => _channel.invokeMethod<void>('resume');

  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');

  Future<void> dispose() async {
    await _subscription.cancel();
    _state.dispose();
  }
}
