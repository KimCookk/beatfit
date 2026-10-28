import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/exercise.dart';
import 'package:rep_breath/session_plan.dart';

void main() {
  group('SessionSnapshot.fromMap', () {
    test('decodes every field including a phase type', () {
      final snapshot = SessionSnapshot.fromMap({
        'state': 'firstPhase',
        'repCount': 3,
        'currentPhaseLabel': '밀기',
        'currentPhaseType': 'active',
        'remainingSecondsInPhase': 2,
        'phaseDurationSeconds': 2,
        'isPreview': false,
        'message': null,
      });
      expect(snapshot.state, SessionState.firstPhase);
      expect(snapshot.repCount, 3);
      expect(snapshot.currentPhaseLabel, '밀기');
      expect(snapshot.currentPhaseType, PhaseType.active);
      expect(snapshot.remainingSecondsInPhase, 2);
      expect(snapshot.phaseDurationSeconds, 2);
      expect(snapshot.isPreview, isFalse);
      expect(snapshot.message, isNull);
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
      expect(snapshot.currentPhaseLabel, '');
      expect(snapshot.currentPhaseType, isNull);
      expect(snapshot.remainingSecondsInPhase, 0);
      expect(snapshot.phaseDurationSeconds, 0);
      expect(snapshot.isPreview, isFalse);
      expect(snapshot.message, isNull);
    });

    test('an unknown state falls back to idle', () {
      final snapshot = SessionSnapshot.fromMap({'state': 'bogus'});
      expect(snapshot.state, SessionState.idle);
    });
  });

  group('SessionPlan wire shape', () {
    test('ChestPress 2s/3s serializes to the design §1.2 example', () {
      final cfg = ExerciseSessionConfiguration(
        exerciseId: 'chestPress',
        firstPhaseDuration: 2,
        secondPhaseDuration: 3,
        reminderEnabled: true,
        breathingCueEnabled: true,
      );
      final plan = buildPlan(ExerciseRepository.byId('chestPress'), cfg);

      expect(plan.toMap(), {
        'phases': [
          {
            'type': 'active',
            'durationSeconds': 2,
            'breathingCue': 'exhale',
            'metronomeTickSource': 'tick_active',
            'displayLabel': '밀기',
            'completesRep': false,
          },
          {
            'type': 'returnMovement',
            'durationSeconds': 3,
            'breathingCue': 'inhale',
            'metronomeTickSource': 'tick_return',
            'displayLabel': '돌아오기',
            'completesRep': true,
          },
        ],
        'reminderEnabled': true,
        'reminderVoiceText': '가슴을 펴고 바를 밀어낼 준비를 하세요',
        'breathingCueEnabled': true,
        'countdownSeconds': 5,
        'isPreview': false,
      });
    });

    test('a plan round-trips through toMap/fromMap', () {
      final cfg = ExerciseSessionConfiguration(exerciseId: 'chestPress');
      final plan = buildPlan(ExerciseRepository.byId('chestPress'), cfg);
      final restored = SessionPlan.fromMap(plan.toMap());
      expect(restored.toMap(), plan.toMap());
    });
  });
}
