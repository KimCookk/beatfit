import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

@immutable
class WorkoutSettings {
  const WorkoutSettings({
    this.preparation = 5,
    this.contractionHalf = 2,
    this.releaseHalf = 6,
    this.contractionFirst = true,
  });

  final int preparation;
  final int contractionHalf; // 수축: 실제초 × 2
  final int releaseHalf; // 이완: 실제초 × 2
  final bool contractionFirst;

  // 실제 초(double) 뷰 — UI/표시 전용
  double get contractionSeconds => contractionHalf / 2;
  double get releaseSeconds => releaseHalf / 2;

  // 반초 clamp 경계 (정수 경계 유지, 사이에 .5 허용)
  static const contractionHalfMin = 2; // 1.0초
  static const contractionHalfMax = 10; // 5.0초
  static const releaseHalfMin = 2; // 1.0초
  static const releaseHalfMax = 16; // 8.0초

  factory WorkoutSettings.fromMap(Map<Object?, Object?> values) {
    int readHalf(String key, int fallback, int min, int max) {
      final raw = (values[key] as num?)?.round() ?? fallback;
      return raw.clamp(min, max);
    }

    return WorkoutSettings(
      preparation: (((values['preparation'] as num?)?.toInt() ?? 5)).clamp(
        0,
        30,
      ),
      contractionHalf: readHalf(
        'contraction',
        2,
        contractionHalfMin,
        contractionHalfMax,
      ),
      releaseHalf: readHalf('release', 6, releaseHalfMin, releaseHalfMax),
      contractionFirst: values['contractionFirst'] as bool? ?? true,
    );
  }

  Map<String, Object> toMap() => {
    'preparation': preparation,
    'contraction': contractionHalf, // wire key 유지, 값=반초 정수
    'release': releaseHalf,
    'contractionFirst': contractionFirst,
  };

  WorkoutSettings copyWith({
    int? preparation,
    int? contractionHalf,
    int? releaseHalf,
    bool? contractionFirst,
  }) => WorkoutSettings(
    preparation: preparation ?? this.preparation,
    contractionHalf: contractionHalf ?? this.contractionHalf,
    releaseHalf: releaseHalf ?? this.releaseHalf,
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
    this.phaseSeconds = 0,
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
    phaseSeconds: (map['phaseSeconds'] as num?)?.toDouble() ?? 0,
  );

  final WorkoutStatus status;
  final bool preview;
  final int count;
  final String phase;
  final int remaining;
  final String? message;
  final double phaseSeconds;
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
