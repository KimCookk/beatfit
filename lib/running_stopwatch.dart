import 'session_plan.dart';

/// Elapsed time of a running (cadence) session, counted on the app side from
/// native snapshot states. It runs only while native is in a workout phase
/// state, so the start countdown, transitions and pauses are excluded, and it
/// resets when the session ends. [now] is a monotonic clock (injectable for
/// tests); by default it is backed by a [Stopwatch].
class RunningStopwatch {
  RunningStopwatch({Duration Function()? now}) : _now = now ?? _defaultNow();

  static Duration Function() _defaultNow() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  final Duration Function() _now;
  Duration _accumulated = Duration.zero;
  Duration? _runningSince;

  static const _counting = {
    SessionState.breathingPreparation,
    SessionState.firstPhase,
    SessionState.secondPhase,
    SessionState.repCompleted,
  };

  static const _ending = {
    SessionState.idle,
    SessionState.stopped,
    SessionState.completed,
    SessionState.error,
  };

  /// Total counted time so far.
  Duration get elapsed {
    final since = _runningSince;
    return since == null ? _accumulated : _accumulated + (_now() - since);
  }

  /// Feeds the latest native session state. Repeating a state is harmless.
  void onState(SessionState state) {
    if (_counting.contains(state)) {
      _runningSince ??= _now();
      return;
    }
    final since = _runningSince;
    if (since != null) {
      _accumulated += _now() - since;
      _runningSince = null;
    }
    if (_ending.contains(state)) _accumulated = Duration.zero;
  }

  /// Clears the time and stops counting.
  void reset() {
    _accumulated = Duration.zero;
    _runningSince = null;
  }

  /// `mm:ss` under one hour, `h:mm:ss` from one hour on.
  static String format(Duration d) {
    final total = d.inSeconds < 0 ? 0 : d.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }
}
