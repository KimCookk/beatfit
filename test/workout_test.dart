import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/exercise.dart';
import 'package:rep_breath/session_plan.dart';
import 'package:rep_breath/workout.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ExerciseSessionConfiguration', () {
    test('a new installation starts with the agreed defaults', () {
      final cfg = ExerciseSessionConfiguration.fromMap({});
      expect(cfg.exerciseId, 'chestPress');
      expect(cfg.beatIntervalSeconds, 1.0);
      expect(cfg.beatIntervalTenths, 10);
      expect(cfg.firstPhaseBeatCount, 1);
      expect(cfg.secondPhaseBeatCount, 2);
      expect(cfg.countdownSeconds, 5);
      expect(cfg.reminderEnabled, isFalse);
      expect(cfg.breathingCueEnabled, isTrue);
      expect(cfg.guidanceCueEnabled, isTrue);
      expect(cfg.toMap(), {
        'exerciseId': 'chestPress',
        'beatIntervalSeconds': 1.0,
        'phaseBeatCounts': <String, List<int>>{},
        'countdownSeconds': 5,
        'reminderEnabled': false,
        'breathingCueEnabled': true,
        'guidanceCueEnabled': true,
      });
    });
    test('guidanceCueEnabled: absent or non-bool migrates to ON', () {
      expect(ExerciseSessionConfiguration.fromMap({}).guidanceCueEnabled, true);
      for (final bad in <Object?>['x', 0, null]) {
        final cfg = ExerciseSessionConfiguration.fromMap({
          'guidanceCueEnabled': bad,
        });
        expect(cfg.guidanceCueEnabled, isTrue);
      }
    });
    test(
      'guidanceCueEnabled false round-trips and copyWith keeps the rest',
      () {
        final cfg = ExerciseSessionConfiguration(
          exerciseId: 'squat',
          beatIntervalTenths: 7,
          reminderEnabled: true,
          breathingCueEnabled: false,
          guidanceCueEnabled: false,
        );
        final restored = ExerciseSessionConfiguration.fromMap(cfg.toMap());
        expect(restored.guidanceCueEnabled, isFalse);
        expect(restored.toMap(), cfg.toMap());
        final flipped = cfg.copyWith(guidanceCueEnabled: true);
        expect(flipped.guidanceCueEnabled, isTrue);
        expect(
          flipped.copyWith(guidanceCueEnabled: false).toMap(),
          cfg.toMap(),
        );
        expect(cfg.withPhaseBeats(first: 2).guidanceCueEnabled, isFalse);
      },
    );
    test('catalog default beats follow the selected exercise', () {
      final squat = ExerciseSessionConfiguration(exerciseId: 'squat');
      expect(squat.phaseBeats, const PhaseBeats(3, 1));
      expect(squat.firstPhaseBeatCount, 3);
      expect(squat.secondPhaseBeatCount, 1);
    });

    test('interval clamps NaN, 2.05, 0.44 and rounds to tenths', () {
      expect(
        ExerciseSessionConfiguration(
          beatIntervalSeconds: double.nan,
        ).beatIntervalTenths,
        10,
      );
      expect(
        ExerciseSessionConfiguration(
          beatIntervalSeconds: double.infinity,
        ).beatIntervalTenths,
        10,
      );
      expect(
        ExerciseSessionConfiguration(
          beatIntervalSeconds: 2.05,
        ).beatIntervalSeconds,
        2.0,
      );
      expect(
        ExerciseSessionConfiguration(
          beatIntervalSeconds: 0.44,
        ).beatIntervalSeconds,
        0.5,
      );
      expect(
        ExerciseSessionConfiguration(
          beatIntervalSeconds: 0.74,
        ).beatIntervalSeconds,
        0.7,
      );
      expect(
        ExerciseSessionConfiguration(beatIntervalTenths: 99).beatIntervalTenths,
        20,
      );
      expect(
        ExerciseSessionConfiguration(beatIntervalTenths: -3).beatIntervalTenths,
        5,
      );
      // A non-null tenths wins over the double.
      expect(
        ExerciseSessionConfiguration(
          beatIntervalSeconds: 2.0,
          beatIntervalTenths: 7,
        ).beatIntervalTenths,
        7,
      );
    });

    test('beats and countdown clamp -3 and 99', () {
      final low = ExerciseSessionConfiguration(
        exerciseId: 'bicepCurl',
        countdownSeconds: -3,
        phaseBeatCounts: const {'bicepCurl': PhaseBeats(-3, 0)},
      );
      expect(low.countdownSeconds, 0);
      expect(low.phaseBeats, const PhaseBeats(1, 1));

      final high = ExerciseSessionConfiguration(
        exerciseId: 'bicepCurl',
        countdownSeconds: 99,
        phaseBeatCounts: const {'bicepCurl': PhaseBeats(99, 6)},
      );
      expect(high.countdownSeconds, 15);
      expect(high.phaseBeats, const PhaseBeats(5, 5));

      final fromMap = ExerciseSessionConfiguration.fromMap({
        'beatIntervalSeconds': double.nan,
        'countdownSeconds': 99,
        'phaseBeatCounts': {
          'squat': [99, -3],
        },
      });
      expect(fromMap.beatIntervalSeconds, 1.0);
      expect(fromMap.countdownSeconds, 15);
      expect(fromMap.phaseBeatCounts['squat'], const PhaseBeats(5, 1));
    });

    test('countdown 0 is allowed', () {
      expect(
        ExerciseSessionConfiguration(countdownSeconds: 0).countdownSeconds,
        0,
      );
    });

    test('stepping +1 tenth from 0.5 to 2.0 is exact', () {
      var cfg = ExerciseSessionConfiguration(beatIntervalTenths: 5);
      final texts = <String>[];
      while (true) {
        texts.add(cfg.beatIntervalSeconds.toStringAsFixed(1));
        expect(cfg.beatIntervalSeconds * 10, cfg.beatIntervalTenths);
        if (cfg.beatIntervalTenths ==
            ExerciseSessionConfiguration.beatIntervalMaxTenths) {
          break;
        }
        cfg = cfg.copyWith(beatIntervalTenths: cfg.beatIntervalTenths + 1);
      }
      expect(texts, [for (var t = 5; t <= 20; t++) '${t ~/ 10}.${t % 10}']);
      expect(texts.first, '0.5');
      expect(texts.last, '2.0');
    });

    test('per-exercise beats survive an exercise switch', () {
      final chest = ExerciseSessionConfiguration(
        exerciseId: 'chestPress',
      ).withPhaseBeats(first: 1, second: 3);
      final squat = chest.copyWith(exerciseId: 'squat');
      expect(squat.phaseBeats, const PhaseBeats(3, 1)); // catalog default
      final squatEdited = squat.withPhaseBeats(first: 4);
      expect(squatEdited.phaseBeats, const PhaseBeats(4, 1));
      final back = squatEdited.copyWith(exerciseId: 'chestPress');
      expect(back.phaseBeats, const PhaseBeats(1, 3));
    });

    test('phaseBeatCounts is unmodifiable', () {
      final cfg = ExerciseSessionConfiguration().withPhaseBeats(first: 2);
      expect(
        () => cfg.phaseBeatCounts['squat'] = const PhaseBeats(1, 1),
        throwsUnsupportedError,
      );
    });

    test('configuration survives a fromMap/toMap round-trip', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'latPulldown',
        beatIntervalTenths: 7,
        countdownSeconds: 12,
        reminderEnabled: true,
        breathingCueEnabled: false,
      ).withPhaseBeats(first: 2, second: 4);
      final restored = ExerciseSessionConfiguration.fromMap(cfg.toMap());
      expect(restored.exerciseId, 'latPulldown');
      expect(restored.beatIntervalTenths, 7);
      expect(restored.beatIntervalSeconds, 0.7);
      expect(restored.phaseBeats, const PhaseBeats(2, 4));
      expect(restored.countdownSeconds, 12);
      expect(restored.reminderEnabled, isTrue);
      expect(restored.breathingCueEnabled, isFalse);
      expect(restored.toMap(), cfg.toMap());
    });

    test('a map with only old keys yields defaults (migration)', () {
      final cfg = ExerciseSessionConfiguration.fromMap({
        'firstPhaseDuration': 4,
        'secondPhaseDuration': 6,
        'contractionHalf': 3,
        'mode': 'reminder',
      });
      expect(cfg.exerciseId, 'chestPress');
      expect(cfg.beatIntervalSeconds, 1.0);
      expect(cfg.phaseBeats, const PhaseBeats(1, 2));
      expect(cfg.countdownSeconds, 5);
      expect(cfg.reminderEnabled, isFalse);
      expect(cfg.breathingCueEnabled, isTrue);
      expect(cfg.toMap().containsKey('firstPhaseDuration'), isFalse);
      expect(cfg.toMap().containsKey('secondPhaseDuration'), isFalse);
    });

    test(
      'unknown ids and malformed entries in phaseBeatCounts are dropped',
      () {
        final cfg = ExerciseSessionConfiguration.fromMap({
          'phaseBeatCounts': {
            'bogus': [2, 2],
            'squat': [2],
            'legCurl': ['a', 2],
            'bicepCurl': [2, 3],
            7: [1, 1],
          },
        });
        expect(cfg.phaseBeatCounts.keys.toList(), ['bicepCurl']);
        expect(cfg.phaseBeatCounts['bicepCurl'], const PhaseBeats(2, 3));

        final direct = ExerciseSessionConfiguration(
          phaseBeatCounts: const {'bogus': PhaseBeats(2, 2)},
        );
        expect(direct.phaseBeatCounts, isEmpty);
      },
    );

    test('copyWith updates fields independently', () {
      final cfg = ExerciseSessionConfiguration();
      final picked = cfg.copyWith(exerciseId: 'squat', reminderEnabled: true);
      expect(picked.exerciseId, 'squat');
      expect(picked.reminderEnabled, isTrue);
      expect(picked.beatIntervalTenths, cfg.beatIntervalTenths);
      expect(picked.countdownSeconds, cfg.countdownSeconds);
      expect(picked.breathingCueEnabled, cfg.breathingCueEnabled);
    });
  });

  test('exercise repository holds exactly the seven MVP exercises', () {
    expect(ExerciseRepository.items.length, 7);
    expect(ExerciseRepository.items.map((e) => e.name).toList(), [
      '체스트 프레스',
      '랫 풀다운',
      '숄더 프레스',
      '레그 프레스',
      '레그 컬',
      '바이셉 컬',
      '스쿼트',
    ]);
  });

  group('NativeWorkoutPlatform method channel', () {
    const channel = MethodChannel('rep_breath/control');
    final platform = NativeWorkoutPlatform();
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('start sends the §1.6 plan shape under the "plan" key', () async {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'bicepCurl',
        reminderEnabled: true,
      );
      final plan = buildPlan(ExerciseRepository.byId('bicepCurl'), cfg);
      await platform.start(plan);
      expect(calls.single.method, 'start');
      final args = calls.single.arguments as Map<Object?, Object?>;
      final sent = args['plan'] as Map<Object?, Object?>;
      expect(sent.keys.toSet(), {
        'beatIntervalSeconds',
        'countdownSeconds',
        'transitionIntervalSeconds',
        'breathingCueEnabled',
        'guidanceCueEnabled',
        'reminderEnabled',
        'reminderMessages',
        'isPreview',
        'phases',
      });
      expect(sent['beatIntervalSeconds'], 1.0);
      expect(sent['countdownSeconds'], 5);
      expect(sent['transitionIntervalSeconds'], 1.0);
      expect(sent['reminderMessages'], [
        '몸통을 세우고 팔꿈치를 몸 옆에 편안하게 고정해주세요.',
        '손목은 꺾지 않고 팔꿈치가 앞뒤로 움직이지 않게 해주세요.',
        '손으로 무게를 들어 올리기보다 팔꿈치를 접어서 아래팔을 끌어올린다고 생각해주세요.',
      ]);
      final phases = sent['phases'] as List;
      expect(phases.length, 2);
      expect((phases.first as Map).keys.toSet(), {
        'id',
        'type',
        'displayName',
        'beatCount',
        'breathingCue',
        'metronomeTickSource',
        'completesRep',
        'guidanceText',
      });
      expect((phases.first as Map)['beatCount'], 1);
      expect((phases.last as Map)['beatCount'], 2);
    });

    test(
      'preview plan sends no reminder messages and flags isPreview',
      () async {
        final cfg = ExerciseSessionConfiguration(reminderEnabled: true);
        final plan = buildPlan(
          ExerciseRepository.byId('chestPress'),
          cfg,
          isPreview: true,
        );
        await platform.start(plan);
        final sent =
            (calls.single.arguments as Map<Object?, Object?>)['plan']
                as Map<Object?, Object?>;
        expect(sent['reminderMessages'], isEmpty);
        expect(sent['isPreview'], isTrue);
      },
    );

    test('requestSnapshot is invoked with no arguments', () async {
      await platform.requestSnapshot();
      expect(calls.single.method, 'requestSnapshot');
      expect(calls.single.arguments, isNull);
    });
  });
}
