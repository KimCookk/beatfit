import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

class _WorkoutHomeState extends State<WorkoutHome> {
  WorkoutSettings _settings = const WorkoutSettings();
  bool _loading = true;
  bool _busy = false;
  bool _workout = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.platform.state.addListener(_onState);
    _load();
  }

  @override
  void dispose() {
    widget.platform.state.removeListener(_onState);
    super.dispose();
  }

  void _onState() {
    final state = widget.platform.state.value;
    if (!mounted) return;
    setState(() {
      if (state.status == WorkoutStatus.idle) _workout = false;
      if (state.status == WorkoutStatus.error) {
        _error = state.message ?? '소리를 재생하지 못했어요. 다시 시작해주세요.';
        _workout = false;
      }
      if (!state.preview &&
          {
            WorkoutStatus.running,
            WorkoutStatus.preparing,
            WorkoutStatus.paused,
          }.contains(state.status)) {
        _workout = true;
      }
    });
  }

  Future<void> _load() async {
    try {
      final settings = await widget.platform.loadSettings();
      if (!mounted) return;
      setState(() {
        _settings = settings;
        _loading = false;
        _error = null;
      });
      _onState();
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
    // Stop preview before replacing its audio or editing saved settings.
    await widget.platform.stop();
    await widget.platform.saveSettings(_settings);
    if (mounted) setState(() => _workout = !preview);
    await widget.platform.start(_settings, preview: preview);
  });

  Future<void> _stop() => _perform(() async {
    await widget.platform.stop();
    if (mounted) setState(() => _workout = false);
  });

  Future<void> _change(WorkoutSettings settings) async {
    if (_busy) return;
    if (widget.platform.state.value.preview) await _stop();
    if (!mounted) return;
    setState(() => _settings = settings);
    await _perform(() => widget.platform.saveSettings(settings));
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.platform.state.value;
    return PopScope(
      canPop: !_workout && !state.preview,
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
                ? _workoutView(state)
                : _settingsView(state),
          ),
        ),
      ),
    );
  }

  Widget _settingsView(WorkoutState state) => RepSettingsScreen(
    settings: _settings,
    busy: _busy,
    preview: state.preview,
    error: _error,
    onChange: _change,
    onStart: () => _start(),
    onPreview: state.preview ? _stop : () => _start(preview: true),
    onReload: _load,
  );

  Widget _workoutView(WorkoutState state) => RepSessionScreen(
    state: state,
    busy: _busy,
    exerciseName: ExerciseCatalog.byId(_settings.exerciseId).displayName,
    onPauseOrResume: () => _perform(
      state.status == WorkoutStatus.paused
          ? widget.platform.resume
          : widget.platform.pause,
    ),
    onStop: _stop,
  );
}
