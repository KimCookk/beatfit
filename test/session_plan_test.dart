import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/exercise.dart';
import 'package:rep_breath/session_plan.dart';

void main() {
  group('SessionSnapshot.fromMap', () {
    test('decodes every §1.7 field', () {
      final snapshot = SessionSnapshot.fromMap({
        'state': 'secondPhase',
        'repCount': 8,
        'currentPhaseId': 'return',
        'currentPhaseLabel': '팔 내리기',
        'currentPhaseType': 'returnMovement',
        'countdownRemaining': 0,
        'currentBeat': 2,
        'beatTotal': 3,
        'beatIntervalMs': 800,
        'phaseDurationMs': 2400,
        'phaseRemainingMs': 900,
        'phaseStartedAtMs': 1700000000000,
        'phaseEndsAtMs': 1700000002400,
        'isPreview': false,
        'message': null,
      });
      expect(snapshot.state, SessionState.secondPhase);
      expect(snapshot.repCount, 8);
      expect(snapshot.currentPhaseId, 'return');
      expect(snapshot.currentPhaseLabel, '팔 내리기');
      expect(snapshot.currentPhaseType, PhaseType.returnMovement);
      expect(snapshot.transitionType, isNull);
      expect(snapshot.countdownRemaining, 0);
      expect(snapshot.currentBeat, 2);
      expect(snapshot.beatTotal, 3);
      expect(snapshot.beatIntervalMs, 800);
      expect(snapshot.phaseDurationMs, 2400);
      expect(snapshot.phaseRemainingMs, 900);
      expect(snapshot.phaseStartedAtMs, 1700000000000);
      expect(snapshot.phaseEndsAtMs, 1700000002400);
      expect(snapshot.isPreview, isFalse);
      expect(snapshot.message, isNull);
    });

    test('firstPhase timing fields decode exactly (64-bit epoch ms)', () {
      final snapshot = SessionSnapshot.fromMap({
        'state': 'firstPhase',
        'phaseDurationMs': 2000,
        'phaseRemainingMs': 2000,
        'phaseStartedAtMs': 1700000000000,
        'phaseEndsAtMs': 1700000002000,
      });
      expect(snapshot.phaseDurationMs, 2000);
      expect(snapshot.phaseRemainingMs, 2000);
      expect(snapshot.phaseStartedAtMs, 1700000000000);
      expect(snapshot.phaseEndsAtMs, 1700000002000);
    });

    test('transition state decodes with its transitionType', () {
      final after = SessionSnapshot.fromMap({
        'state': 'transition',
        'transitionType': 'afterReminder',
      });
      expect(after.state, SessionState.transition);
      expect(after.transitionType, TransitionType.afterReminder);

      final before = SessionSnapshot.fromMap({
        'state': 'transition',
        'transitionType': 'beforeWorkout',
      });
      expect(before.transitionType, TransitionType.beforeWorkout);

      final unknown = SessionSnapshot.fromMap({
        'state': 'transition',
        'transitionType': 'bogus',
      });
      expect(unknown.transitionType, isNull);
    });

    test('start-stage maps without or with 0 timing fields decode to 0', () {
      for (final state in ['countdown', 'transition', 'reminder']) {
        final maps = [
          {'state': state, 'countdownRemaining': 3},
          {
            'state': state,
            'countdownRemaining': 3,
            'phaseDurationMs': 0,
            'phaseRemainingMs': 0,
            'phaseStartedAtMs': 0,
            'phaseEndsAtMs': 0,
          },
        ];
        for (final map in maps) {
          final s = SessionSnapshot.fromMap(map);
          expect(s.state.name, state);
          expect(s.phaseDurationMs, 0);
          expect(s.phaseRemainingMs, 0);
          expect(s.phaseStartedAtMs, 0);
          expect(s.phaseEndsAtMs, 0);
        }
      }
      final countdown = SessionSnapshot.fromMap({
        'state': 'countdown',
        'countdownRemaining': 4,
      });
      expect(countdown.countdownRemaining, 4);
      expect(countdown.currentBeat, 0);
      expect(countdown.beatTotal, 0);
    });

    test('paused in a phase keeps phaseRemainingMs with epoch 0', () {
      final snapshot = SessionSnapshot.fromMap({
        'state': 'paused',
        'phaseDurationMs': 2000,
        'phaseRemainingMs': 1200,
        'phaseStartedAtMs': 0,
        'phaseEndsAtMs': 0,
      });
      expect(snapshot.state, SessionState.paused);
      expect(snapshot.phaseRemainingMs, 1200);
      expect(snapshot.phaseStartedAtMs, 0);
      expect(snapshot.phaseEndsAtMs, 0);
    });

    test('decodes the terminal unsupported state with a message', () {
      final snapshot = SessionSnapshot.fromMap({
        'state': 'unsupported',
        'message': 'iOS 전용 기능이에요. iOS 기기에서 사용해주세요.',
      });
      expect(snapshot.state, SessionState.unsupported);
      expect(snapshot.message, 'iOS 전용 기능이에요. iOS 기기에서 사용해주세요.');
    });

    test('decodes the completed state', () {
      final snapshot = SessionSnapshot.fromMap({'state': 'completed'});
      expect(snapshot.state, SessionState.completed);
    });

    test('tolerates missing optionals with safe defaults', () {
      final snapshot = SessionSnapshot.fromMap({});
      expect(snapshot.state, SessionState.idle);
      expect(snapshot.repCount, 0);
      expect(snapshot.currentPhaseId, '');
      expect(snapshot.currentPhaseLabel, '');
      expect(snapshot.currentPhaseType, isNull);
      expect(snapshot.transitionType, isNull);
      expect(snapshot.countdownRemaining, 0);
      expect(snapshot.currentBeat, 0);
      expect(snapshot.beatTotal, 0);
      expect(snapshot.beatIntervalMs, 0);
      expect(snapshot.phaseDurationMs, 0);
      expect(snapshot.phaseRemainingMs, 0);
      expect(snapshot.phaseStartedAtMs, 0);
      expect(snapshot.phaseEndsAtMs, 0);
      expect(snapshot.isPreview, isFalse);
      expect(snapshot.message, isNull);
    });

    test('decodes the reminder cue fields', () {
      final s = SessionSnapshot.fromMap({
        'state': 'reminder',
        'reminderCueIndex': 1,
        'reminderCueCount': 3,
        'reminderCueText': 'cue',
      });
      expect(s.reminderCueIndex, 1);
      expect(s.reminderCueCount, 3);
      expect(s.reminderCueText, 'cue');
    });

    test('missing reminder cue fields decode to 0/0/null', () {
      final s = SessionSnapshot.fromMap({'state': 'reminder'});
      expect(s.reminderCueIndex, 0);
      expect(s.reminderCueCount, 0);
      expect(s.reminderCueText, isNull);
    });

    test('a non-string reminderCueText decodes to null', () {
      final s = SessionSnapshot.fromMap({
        'state': 'reminder',
        'reminderCueText': 42,
      });
      expect(s.reminderCueText, isNull);
    });

    test('an unknown state falls back to idle', () {
      final snapshot = SessionSnapshot.fromMap({'state': 'bogus'});
      expect(snapshot.state, SessionState.idle);
    });
  });

  group('SessionPlan wire shape', () {
    test('BicepCurl default serializes to the design §1.6 example', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'bicepCurl',
        reminderEnabled: true,
      );
      final plan = buildPlan(ExerciseRepository.byId('bicepCurl'), cfg);

      expect(plan.toMap(), {
        'beatIntervalSeconds': 1.0,
        'countdownSeconds': 5,
        'transitionIntervalSeconds': 1.0,
        'breathingCueEnabled': true,
        'guidanceCueEnabled': true,
        'reminderEnabled': true,
        'reminderMessages': [
          '몸통을 세우고 팔꿈치를 몸 옆에 편안하게 고정해주세요.',
          '손목은 꺾지 않고 팔꿈치가 앞뒤로 움직이지 않게 해주세요.',
          '손으로 무게를 들어 올리기보다 팔꿈치를 접어서 아래팔을 끌어올린다고 생각해주세요.',
        ],
        'isPreview': false,
        'phases': [
          {
            'id': 'active',
            'type': 'active',
            'displayName': '팔 접기',
            'beatCount': 1,
            'breathingCue': 'exhale',
            'metronomeTickSource': 'tick_active',
            'completesRep': false,
            'guidanceText': '팔 접기',
          },
          {
            'id': 'return',
            'type': 'returnMovement',
            'displayName': '팔 내리기',
            'beatCount': 2,
            'breathingCue': 'inhale',
            'metronomeTickSource': 'tick_return',
            'completesRep': true,
            'guidanceText': '팔 내리기',
          },
        ],
      });
    });

    test('SessionPlan/WorkoutPhase round-trip losslessly (0.7 stays 0.7)', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'squat',
        beatIntervalTenths: 7,
        reminderEnabled: true,
      );
      final plan = buildPlan(ExerciseRepository.byId('squat'), cfg);
      final restored = SessionPlan.fromMap(plan.toMap());
      expect(restored.beatIntervalSeconds, 0.7);
      expect(restored.toMap(), plan.toMap());

      final phase = plan.phases[1];
      final restoredPhase = WorkoutPhase.fromMap(phase.toMap());
      expect(restoredPhase.toMap(), phase.toMap());
    });

    test(
      'guidanceText and guidanceCueEnabled round-trip; absent flag is ON',
      () {
        final cfg = ExerciseSessionConfiguration(
          exerciseId: 'squat',
          guidanceCueEnabled: false,
        );
        final plan = buildPlan(ExerciseRepository.byId('squat'), cfg);
        final restored = SessionPlan.fromMap(plan.toMap());
        expect(restored.guidanceCueEnabled, isFalse);
        expect(restored.phases.map((p) => p.guidanceText).toList(), [
          '준비',
          '내려가기',
          '올라오기',
        ]);
        final wire = plan.toMap()..remove('guidanceCueEnabled');
        expect(SessionPlan.fromMap(wire).guidanceCueEnabled, isTrue);
      },
    );
    test('chest press plan serializes reminderMessages in order', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'chestPress',
        reminderEnabled: true,
      );
      final plan = buildPlan(ExerciseRepository.byId('chestPress'), cfg);
      final wire = plan.toMap();
      expect(wire.keys.toSet(), {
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
      expect(wire.containsKey('reminderVoiceText'), isFalse);
      expect(wire['reminderMessages'], [
        '등을 패드에 붙이고, 귀와 어깨 사이를 멀게 만들어주세요.',
        '손목과 팔꿈치가 밀어내는 방향으로 자연스럽게 이어지게 해주세요.',
        '손으로 밀기보다 팔꿈치로 앞쪽 벽을 밀어낸다고 생각해주세요.',
      ]);
      expect(SessionPlan.fromMap(wire).reminderMessages, [
        '등을 패드에 붙이고, 귀와 어깨 사이를 멀게 만들어주세요.',
        '손목과 팔꿈치가 밀어내는 방향으로 자연스럽게 이어지게 해주세요.',
        '손으로 밀기보다 팔꿈치로 앞쪽 벽을 밀어낸다고 생각해주세요.',
      ]);
    });

    test('squat plan round-trips its 4 reminderMessages in order', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'squat',
        reminderEnabled: true,
      );
      final plan = buildPlan(ExerciseRepository.byId('squat'), cfg);
      expect(plan.toMap()['reminderMessages'], [
        '발바닥 전체로 바닥을 단단하게 누르고 서주세요.',
        '숨을 들이마시고 배 주변을 단단하게 만들어 몸통을 고정해주세요.',
        '내려갈 때 무릎은 발끝이 향하는 방향을 따라 움직여주세요.',
        '올라올 때 엉덩이를 먼저 들어 올리기보다 머리를 천장 쪽으로 올린다고 생각해주세요.',
      ]);
      expect(SessionPlan.fromMap(plan.toMap()).reminderMessages, [
        '발바닥 전체로 바닥을 단단하게 누르고 서주세요.',
        '숨을 들이마시고 배 주변을 단단하게 만들어 몸통을 고정해주세요.',
        '내려갈 때 무릎은 발끝이 향하는 방향을 따라 움직여주세요.',
        '올라올 때 엉덩이를 먼저 들어 올리기보다 머리를 천장 쪽으로 올린다고 생각해주세요.',
      ]);
    });

    test('reminder OFF keeps the reminderMessages key with []', () {
      final cfg = ExerciseSessionConfiguration(exerciseId: 'chestPress');
      final wire = buildPlan(
        ExerciseRepository.byId('chestPress'),
        cfg,
      ).toMap();
      expect(wire.containsKey('reminderMessages'), isTrue);
      expect(wire['reminderMessages'], isEmpty);
    });

    test('fromMap ignores a legacy reminderVoiceText key', () {
      final plan = SessionPlan.fromMap({'reminderVoiceText': 'legacy'});
      expect(plan.reminderMessages, isEmpty);
    });

    test('fromMap is tolerant of missing beatCount and interval', () {
      final plan = SessionPlan.fromMap({
        'phases': [
          {'id': 'active', 'type': 'active'},
        ],
      });
      expect(plan.beatIntervalSeconds, 1.0);
      expect(plan.phases.single.beatCount, 1);
    });
  });
}
