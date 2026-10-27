import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Playback mode. `preparation` runs the existing prep-countdown flow; `reminder`
/// first speaks the selected exercise's Korean guidance phrase, then runs the
/// identical prep-countdown flow. Serialized as the enum's `name`.
enum WorkoutMode { preparation, reminder }

/// A single reminder-mode exercise entry. Data-driven so the planned
/// subscription/user-input expansion stays a pure Dart change.
@immutable
class Exercise {
  const Exercise({
    required this.id,
    required this.displayName,
    required this.guidance,
  });

  final String id; // stable wire/storage id, e.g. 'ex1'
  final String displayName; // dropdown label, e.g. '운동1'
  final String guidance; // Korean TTS phrase sent to native, e.g. '운동 1'
}

/// The reminder-mode exercise catalog. Editing [items] is the only change
/// needed to add/remove/rename an exercise.
abstract final class ExerciseCatalog {
  static const items = <Exercise>[
    Exercise(id: 'ex1', displayName: '운동1', guidance: '운동 1'),
    Exercise(id: 'ex2', displayName: '운동2', guidance: '운동 2'),
    Exercise(id: 'ex3', displayName: '운동3', guidance: '운동 3'),
  ];

  static Exercise get first => items.first;

  static Exercise byId(String id) =>
      items.firstWhere((e) => e.id == id, orElse: () => first);

  static String resolveId(String? id) =>
      items.any((e) => e.id == id) ? id! : first.id;
}

@immutable
class WorkoutSettings {
  const WorkoutSettings({
    this.preparation = 5,
    this.contractionHalf = 2,
    this.releaseHalf = 6,
    this.contractionFirst = true,
    this.mode = WorkoutMode.preparation,
    this.exerciseId = 'ex1',
  });

  final int preparation;
  final int contractionHalf; // 수축: 실제초 × 2
  final int releaseHalf; // 이완: 실제초 × 2
  final bool contractionFirst;
  final WorkoutMode mode;
  final String exerciseId;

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
      mode: WorkoutMode.values.firstWhere(
        (m) => m.name == values['mode'],
        orElse: () => WorkoutMode.preparation,
      ),
      exerciseId: ExerciseCatalog.resolveId(values['exerciseId'] as String?),
    );
  }

  Map<String, Object> toMap() => {
    'preparation': preparation,
    'contraction': contractionHalf, // wire key 유지, 값=반초 정수
    'release': releaseHalf,
    'contractionFirst': contractionFirst,
    'mode': mode.name,
    'exerciseId': exerciseId,
  };

  WorkoutSettings copyWith({
    int? preparation,
    int? contractionHalf,
    int? releaseHalf,
    bool? contractionFirst,
    WorkoutMode? mode,
    String? exerciseId,
  }) => WorkoutSettings(
    preparation: preparation ?? this.preparation,
    contractionHalf: contractionHalf ?? this.contractionHalf,
    releaseHalf: releaseHalf ?? this.releaseHalf,
    contractionFirst: contractionFirst ?? this.contractionFirst,
    mode: mode ?? this.mode,
    exerciseId: exerciseId ?? this.exerciseId,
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
  Future<void> start(WorkoutSettings settings, {bool preview = false}) {
    // Guidance is a transient start-only argument (never a persisted settings
    // key), resolved in Dart so the catalog stays Dart-owned. Gated on both
    // reminder mode and non-preview so native never speaks guidance in preview.
    final guidance = (settings.mode == WorkoutMode.reminder && !preview)
        ? ExerciseCatalog.byId(settings.exerciseId).guidance
        : null;
    return _channel.invokeMethod<void>('start', <String, Object>{
      ...settings.toMap(),
      'preview': preview,
      'guidance': ?guidance,
    });
  }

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
