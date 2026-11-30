import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/session_timeline.dart';

/// Shared cross-platform vectors (test/vectors/engine_vectors.json), also run by Kotlin JUnit and
/// Swift XCTest. Dart only mirrors start sequences and phase/beat arithmetic
/// (test/support/session_timeline.dart), so only those groups run here.
List<Map<String, dynamic>> _cases(String group) {
  final root =
      jsonDecode(File('test/vectors/engine_vectors.json').readAsStringSync())
          as Map<String, dynamic>;
  return [for (final c in root[group] as List) c as Map<String, dynamic>];
}

Map<String, Object?> _stageJson(StartStage s) => switch (s.kind) {
  StartStageKind.reminder => {'kind': 'reminder'},
  StartStageKind.transition => {
    'kind': 'transition',
    'type': s.transitionType!.name,
    'durationMs': s.durationMs,
  },
  StartStageKind.countdown => {
    'kind': 'countdown',
    'seconds': s.durationMs! ~/ 1000,
  },
};

void main() {
  test('vector groups are non-empty', () {
    for (final g in ['startSequence', 'phaseDurationMs', 'beatDeadlines']) {
      expect(_cases(g), isNotEmpty, reason: g);
    }
  });

  test('startSequence vectors', () {
    for (final c in _cases('startSequence')) {
      final i = c['input'] as Map<String, dynamic>;
      final actual = startSequence(
        reminderPresent: i['reminderPresent'] as bool,
        countdownSeconds: i['countdownSeconds'] as int,
        transitionMs: i['transitionMs'] as int,
        isPreview: i['isPreview'] as bool,
      ).map(_stageJson).toList();
      expect(actual, c['expected'], reason: c['name'] as String);
    }
  });

  test('phaseDurationMs vectors', () {
    for (final c in _cases('phaseDurationMs')) {
      final i = c['input'] as Map<String, dynamic>;
      expect(
        phaseDurationMs(
          (i['beatIntervalMs'] as int) / 1000,
          i['beatCount'] as int,
        ),
        c['expected'],
        reason: c['name'] as String,
      );
    }
  });

  test('beat deadline vectors (tick offsets relative to the start)', () {
    for (final c in _cases('beatDeadlines')) {
      final i = c['input'] as Map<String, dynamic>;
      final start = i['startNs'] as int;
      final intervalNs = i['intervalNs'] as int;
      expect(intervalNs % 1000000, 0, reason: 'vector intervals are whole ms');
      final offsetsMs = tickOffsetsMs(intervalNs / 1e9, i['beats'] as int);
      final expected = [
        for (final d in c['expected'] as List) ((d as int) - start) ~/ 1000000,
      ];
      expect(offsetsMs, expected, reason: c['name'] as String);
    }
  });
}
