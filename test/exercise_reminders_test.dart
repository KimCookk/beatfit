import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/exercise.dart';

/// Spec §10–16 reminder sentences, character-exact, in spoken order. Texts were
/// extracted from spec.md by `.agents/tasks/exercise-reminders/verify_cues.py`.
const Map<String, List<(String, String)>> expectedCues = {
  'chestPress': [
    ('chest_press_back_on_pad', '등을 패드에 붙이고, 귀와 어깨 사이를 멀게 만들어주세요.'),
    ('chest_press_wrist_elbow_line', '손목과 팔꿈치가 밀어내는 방향으로 자연스럽게 이어지게 해주세요.'),
    ('chest_press_elbow_push_wall', '손으로 밀기보다 팔꿈치로 앞쪽 벽을 밀어낸다고 생각해주세요.'),
  ],
  'latPulldown': [
    ('lat_pulldown_setup_chest', '허벅지를 패드에 고정하고 가슴을 살짝 들어주세요.'),
    ('lat_pulldown_shoulders_down', '어깨는 으쓱하지 않도록 귀에서 멀리 내려주세요.'),
    (
      'lat_pulldown_elbows_down',
      '손잡이를 당기기보다 팔꿈치를 바닥이나 바지 뒷주머니 쪽으로 끌어내린다고 생각해주세요.',
    ),
  ],
  'shoulderPress': [
    ('shoulder_press_brace_core', '엉덩이와 등을 패드에 붙이고 배에 힘을 주세요.'),
    ('shoulder_press_ribs_down', '허리가 과하게 꺾이지 않도록 갈비뼈가 앞으로 들리지 않게 유지해주세요.'),
    ('shoulder_press_push_ceiling', '덤벨이나 손잡이를 들어 올리기보다 천장을 밀어낸다고 생각해주세요.'),
  ],
  'legPress': [
    ('leg_press_hips_on_pad', '엉덩이와 허리를 패드에 안정적으로 붙여주세요.'),
    ('leg_press_feet_knees', '발바닥 전체가 발판에서 떨어지지 않게 하고, 무릎은 발끝 방향으로 움직여주세요.'),
    ('leg_press_push_plate', '발판을 멀리 보내기보다 발바닥으로 발판을 강하게 밀어낸다고 생각해주세요.'),
  ],
  'legCurl': [
    ('leg_curl_knee_axis', '무릎 위치를 머신의 회전축과 맞추고 몸을 패드에 고정해주세요.'),
    ('leg_curl_hips_down', '다리를 접을 때 허벅지와 엉덩이가 패드에서 들리지 않게 해주세요.'),
    ('leg_curl_heels_to_glutes', '발로 패드를 당기기보다 뒤꿈치를 엉덩이 쪽으로 가져온다고 생각해주세요.'),
  ],
  'bicepCurl': [
    ('bicep_curl_elbows_fixed', '몸통을 세우고 팔꿈치를 몸 옆에 편안하게 고정해주세요.'),
    ('bicep_curl_wrist_neutral', '손목은 꺾지 않고 팔꿈치가 앞뒤로 움직이지 않게 해주세요.'),
    (
      'bicep_curl_forearm_curl',
      '손으로 무게를 들어 올리기보다 팔꿈치를 접어서 아래팔을 끌어올린다고 생각해주세요.',
    ),
  ],
  'squat': [
    ('squat_foot_pressure', '발바닥 전체로 바닥을 단단하게 누르고 서주세요.'),
    ('squat_bracing', '숨을 들이마시고 배 주변을 단단하게 만들어 몸통을 고정해주세요.'),
    ('squat_knee_direction', '내려갈 때 무릎은 발끝이 향하는 방향을 따라 움직여주세요.'),
    ('squat_head_up', '올라올 때 엉덩이를 먼저 들어 올리기보다 머리를 천장 쪽으로 올린다고 생각해주세요.'),
  ],
};

void main() {
  group('reminder cue content (spec §10–16)', () {
    test('every catalog exercise has an expected cue list', () {
      expect(
        ExerciseRepository.items
            .where((e) => !e.isCadence)
            .map((e) => e.id)
            .toSet(),
        expectedCues.keys.toSet(),
      );
    });

    for (final entry in expectedCues.entries) {
      test('${entry.key} cues equal the spec verbatim, in order', () {
        expect(ExerciseRepository.byId(entry.key).id, entry.key);
        expect(ExerciseRepository.byId(entry.key).reminders, [
          for (final (id, text) in entry.value) ReminderCue(id: id, text: text),
        ]);
      });
    }

    test('3 cues per exercise, squat exactly 4', () {
      for (final e in ExerciseRepository.items.where((e) => !e.isCadence)) {
        expect(e.reminders.length, inInclusiveRange(3, 4), reason: e.id);
        expect(e.reminders.length, e.id == 'squat' ? 4 : 3, reason: e.id);
      }
    });

    test('cue ids are snake_case and unique across the catalog', () {
      final pattern = RegExp(r'^[a-z]+(_[a-z]+)+$');
      final ids = [
        for (final e in ExerciseRepository.items)
          for (final c in e.reminders) c.id,
      ];
      for (final id in ids) {
        expect(pattern.hasMatch(id), isTrue, reason: id);
      }
      expect(ids.toSet().length, ids.length);
      expect(ids.length, 22);
    });

    test('cue texts are non-blank sentences of at most 120 units', () {
      for (final e in ExerciseRepository.items) {
        for (final c in e.reminders) {
          expect(c.text.trim(), isNotEmpty, reason: c.id);
          expect(c.text.endsWith('.'), isTrue, reason: c.id);
          expect(c.text.length, lessThanOrEqualTo(120), reason: c.id);
        }
      }
    });

    test('reminderMessages mirrors cue texts and is unmodifiable', () {
      for (final e in ExerciseRepository.items) {
        expect(e.reminderMessages, e.reminders.map((c) => c.text).toList());
        expect(() => e.reminderMessages.add('x'), throwsUnsupportedError);
      }
    });
  });

  group('engine separation and old copy (spec §37/§38)', () {
    const oldPlaceholders = [
      '가슴을 펴고 바를 밀어낼 준비를 하세요',
      '바를 잡고 끌어내릴 준비를 하세요',
      '어깨를 펴고 위로 밀어올릴 준비를 하세요',
      '발을 디디고 밀어낼 준비를 하세요',
      '다리를 걸고 접을 준비를 하세요',
      '팔을 내리고 들어올릴 준비를 하세요',
      '숨을 들이마시고 앉을 준비를 하세요',
    ];
    const exerciseIds = [
      'chestPress',
      'latPulldown',
      'shoulderPress',
      'legPress',
      'legCurl',
      'bicepCurl',
      'squat',
    ];

    Iterable<File> sources(String dir, String ext) => Directory(dir)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith(ext));

    test(
      'old placeholder reminder strings are gone from lib, test and ios',
      () {
        final files = [
          ...sources('lib', '.dart'),
          ...sources(
            'test',
            '.dart',
          ).where((f) => !f.path.endsWith('exercise_reminders_test.dart')),
          ...sources('ios/Runner', '.swift'),
          ...sources('ios/RunnerTests', '.swift'),
        ];
        expect(files, isNotEmpty);
        for (final f in files) {
          final text = f.readAsStringSync();
          for (final old in oldPlaceholders) {
            expect(text.contains(old), isFalse, reason: '${f.path}: $old');
          }
        }
      },
    );

    test('AppDelegate.swift holds no cue text, exercise id or legacy key', () {
      final swift = File('ios/Runner/AppDelegate.swift').readAsStringSync();
      for (final cues in expectedCues.values) {
        for (final (_, text) in cues) {
          expect(swift.contains(text), isFalse, reason: text);
        }
      }
      for (final id in exerciseIds) {
        expect(swift.contains(id), isFalse, reason: id);
      }
      expect(swift.contains('reminderVoiceText'), isFalse);
    });
  });
}
