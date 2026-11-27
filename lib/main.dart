import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'exercise.dart';
import 'running_stopwatch.dart';
import 'session_plan.dart';
import 'ui/rep_theme.dart';
import 'ui/settings_screen.dart';
import 'ui/session_screen.dart';

import 'workout.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(RepBreathApp(platform: NativeWorkoutPlatform()));
}

class RepBreathApp extends StatelessWidget {
  const RepBreathApp({required this.platform, super.key});
  final WorkoutPlatform platform;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Rep Breath',
    debugShowCheckedModeBanner: false,
    theme: RepTheme.data,
    home: WorkoutHome(platform: platform),
  );
}

class WorkoutHome extends StatefulWidget {
  const WorkoutHome({required this.platform, super.key});
  final WorkoutPlatform platform;

  @override
  State<WorkoutHome> createState() => _WorkoutHomeState();
}

/// Session lifecycle states that put the app into the workout (session) view
/// rather than the settings screen (design §5.4).
const _workoutStates = {
  SessionState.reminder,
  SessionState.transition,
  SessionState.countdown,
  SessionState.breathingPreparation,
  SessionState.firstPhase,
  SessionState.secondPhase,
  SessionState.repCompleted,
  SessionState.paused,
};

class _WorkoutHomeState extends State<WorkoutHome> with WidgetsBindingObserver {
  ExerciseSessionConfiguration _config = ExerciseSessionConfiguration();
  bool _loading = true;
  bool _busy = false;
  bool _workout = false;
  String? _error;
  SessionState _lastState = SessionState.idle;
  final _stopwatch = RunningStopwatch();
  Timer? _stopwatchTicker;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.platform.snapshot.addListener(_onSnapshot);
    _load();
  }

  @override
  void dispose() {
    _stopwatchTicker?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.platform.snapshot.removeListener(_onSnapshot);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Native is the source of truth (spec §32); errors are ignored — the next
      // event corrects the UI.
      unawaited(widget.platform.requestSnapshot().catchError((Object _) {}));
    }
  }

  SessionSnapshot get _snapshot => widget.platform.snapshot.value;

  void _onSnapshot() {
    final snapshot = _snapshot;
    if (!mounted) return;
    // Native re-emits its current snapshot on every foreground resume, so the
    // error banner is raised only when the error state is newly entered.
    final enteredError =
        snapshot.state == SessionState.error &&
        _lastState != SessionState.error;
    if (snapshot.state != SessionState.error &&
        _lastState == SessionState.error) {
      _error = null;
    }
    _lastState = snapshot.state;
    _stopwatch.onState(snapshot.state);
    setState(() {
      switch (snapshot.state) {
        case SessionState.idle:
        case SessionState.stopped:
        case SessionState.completed:
          _workout = false;
        case SessionState.error:
          if (enteredError) {
            _error = snapshot.message ?? '소리를 재생하지 못했어요. 다시 시작해주세요.';
          }
          _workout = false;
        case SessionState.unsupported:
          // Terminal: keep the session view so its no-retry card is shown.
          _workout = true;
        default:
          if (!snapshot.isPreview && _workoutStates.contains(snapshot.state)) {
            _workout = true;
          }
      }
    });
  }

  bool get _isRunning => ExerciseRepository.byId(_config.exerciseId).isCadence;

  /// Repaints the running stopwatch while a running session is on screen.
  void _syncStopwatchTicker() {
    final needed = _workout && _isRunning;
    if (needed && _stopwatchTicker == null) {
      _stopwatchTicker = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (mounted) setState(() {});
      });
    } else if (!needed) {
      _stopwatchTicker?.cancel();
      _stopwatchTicker = null;
    }
  }

  Future<void> _load() async {
    try {
      final config = await widget.platform.loadSettings();
      if (!mounted) return;
      setState(() {
        _config = config;
        _loading = false;
        _error = null;
      });
      _onSnapshot();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '설정을 불러오지 못했어요. 다시 불러와주세요.';
      });
    }
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = '오디오를 준비하지 못했어요. 다시 시도해주세요.';
          _workout = false;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _start({bool preview = false}) => _perform(() async {
    // Stop any running preview before replacing its audio or editing settings.
    await widget.platform.stop();
    _stopwatch.reset();
    await widget.platform.saveSettings(_config);
    if (mounted) setState(() => _workout = !preview);
    final exercise = ExerciseRepository.byId(_config.exerciseId);
    final plan = buildPlan(exercise, _config, isPreview: preview);
    await widget.platform.start(plan);
  });

  Future<void> _stop() => _perform(() async {
    await widget.platform.stop();
    if (mounted) setState(() => _workout = false);
  });

  Future<void> _change(ExerciseSessionConfiguration config) async {
    if (_busy) return;
    if (_snapshot.isPreview) await _stop();
    if (!mounted) return;
    setState(() {
      _config = config;
      _busy = true;
      _error = null;
    });
    try {
      await widget.platform.saveSettings(config);
    } catch (_) {
      if (mounted) setState(() => _error = '설정을 저장하지 못했어요. 다시 시도해주세요.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    _syncStopwatchTicker();
    return PopScope(
      canPop: !_workout && !snapshot.isPreview,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _stop();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light.copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: RepTheme.background,
        ),
        child: Scaffold(
          body: SafeArea(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _workout
                ? _workoutView(snapshot)
                : _settingsView(snapshot),
          ),
        ),
      ),
    );
  }

  Widget _settingsView(SessionSnapshot snapshot) => RepSettingsScreen(
    config: _config,
    busy: _busy,
    preview: snapshot.isPreview,
    error: _error,
    onChange: _change,
    onStart: () => _start(),
    onPreview: snapshot.isPreview ? _stop : () => _start(preview: true),
    onReload: _load,
  );

  Widget _workoutView(SessionSnapshot snapshot) => RepSessionScreen(
    snapshot: snapshot,
    busy: _busy,
    exerciseName: ExerciseRepository.byId(_config.exerciseId).name,
    cadenceSpm: _isRunning ? _config.runningCadence : null,
    elapsed: _isRunning ? _stopwatch.elapsed : null,
    onPauseOrResume: () => _perform(
      snapshot.state == SessionState.paused
          ? widget.platform.resume
          : widget.platform.pause,
    ),
    onStop: _stop,
  );
}
