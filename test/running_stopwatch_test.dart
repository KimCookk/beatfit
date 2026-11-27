import 'package:flutter_test/flutter_test.dart';
import 'package:rep_breath/running_stopwatch.dart';
import 'package:rep_breath/session_plan.dart';

void main() {
  late Duration clock;
  late RunningStopwatch watch;

  setUp(() {
    clock = Duration.zero;
    watch = RunningStopwatch(now: () => clock);
  });

  void advance(int seconds) => clock += Duration(seconds: seconds);

  test('counts only in phase states', () {
    watch.onState(SessionState.countdown);
    advance(5);
    expect(watch.elapsed, Duration.zero);
    watch.onState(SessionState.transition);
    advance(1);
    expect(watch.elapsed, Duration.zero);
    watch.onState(SessionState.firstPhase);
    advance(3);
    expect(watch.elapsed, const Duration(seconds: 3));
  });

  test('pauses and resumes', () {
    watch.onState(SessionState.firstPhase);
    advance(3);
    watch.onState(SessionState.paused);
    advance(10);
    expect(watch.elapsed, const Duration(seconds: 3));
    watch.onState(SessionState.firstPhase);
    advance(2);
    expect(watch.elapsed, const Duration(seconds: 5));
  });

  test('repeated phase snapshots do not restart or double count', () {
    watch.onState(SessionState.firstPhase);
    advance(2);
    watch.onState(SessionState.firstPhase);
    advance(2);
    expect(watch.elapsed, const Duration(seconds: 4));
  });

  test('secondPhase and repCompleted keep counting', () {
    watch.onState(SessionState.secondPhase);
    advance(1);
    watch.onState(SessionState.repCompleted);
    advance(1);
    expect(watch.elapsed, const Duration(seconds: 2));
  });

  test('resets after stop and starts again from zero', () {
    watch.onState(SessionState.firstPhase);
    advance(3);
    watch.onState(SessionState.stopped);
    expect(watch.elapsed, Duration.zero);
    watch.onState(SessionState.firstPhase);
    advance(1);
    expect(watch.elapsed, const Duration(seconds: 1));
  });

  test('error and idle also reset', () {
    for (final end in [SessionState.error, SessionState.idle]) {
      watch.onState(SessionState.firstPhase);
      advance(4);
      watch.onState(end);
      expect(watch.elapsed, Duration.zero, reason: end.name);
    }
  });

  test('reset() clears even while running', () {
    watch.onState(SessionState.firstPhase);
    advance(3);
    watch.reset();
    expect(watch.elapsed, Duration.zero);
  });

  test('format', () {
    String f(int s) => RunningStopwatch.format(Duration(seconds: s));
    expect(f(0), '00:00');
    expect(f(65), '01:05');
    expect(f(59 * 60 + 59), '59:59');
    expect(f(3600), '1:00:00');
    expect(f(3725), '1:02:05');
  });
}
