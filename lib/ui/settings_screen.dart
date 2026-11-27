import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../exercise.dart';
import '../session_plan.dart';
import 'rep_theme.dart';

class RepSettingsScreen extends StatefulWidget {
  const RepSettingsScreen({
    required this.config,
    required this.busy,
    required this.preview,
    required this.onChange,
    required this.onStart,
    required this.onPreview,
    required this.onReload,
    this.error,
    super.key,
  });

  final ExerciseSessionConfiguration config;
  final bool busy;
  final bool preview;
  final String? error;
  final ValueChanged<ExerciseSessionConfiguration> onChange;
  final VoidCallback onStart;
  final VoidCallback onPreview;
  final VoidCallback onReload;

  @override
  State<RepSettingsScreen> createState() => _RepSettingsScreenState();
}

class _RepSettingsScreenState extends State<RepSettingsScreen> {
  /// Height of the bottom fade overlay that hints "there is more below".
  static const double _fadeHeight = 40;

  final ScrollController _controller = ScrollController();

  bool _atTop = true;
  bool _atBottom = false;
  bool _scrollable = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void didUpdateWidget(RepSettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Content height can change between exercises/errors; re-measure the edges.
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void dispose() {
    _controller.removeListener(_onScroll);
    _controller.dispose();
    super.dispose();
  }

  void _onScroll() => _measure();

  /// Recompute whether the list is scrollable and whether it sits at an edge,
  /// updating state only when something actually changed.
  void _measure() {
    if (!mounted || !_controller.hasClients) return;
    final position = _controller.position;
    final scrollable = position.maxScrollExtent > 0;
    final atTop = position.pixels <= position.minScrollExtent + 1;
    final atBottom = position.pixels >= position.maxScrollExtent - 1;
    if (scrollable != _scrollable || atTop != _atTop || atBottom != _atBottom) {
      setState(() {
        _scrollable = scrollable;
        _atTop = atTop;
        _atBottom = atBottom;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Action-language labels come from the selected exercise's template phases
    // (finding #12 — getters over the template, not stored duplicates).
    final exercise = ExerciseRepository.byId(widget.config.exerciseId);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                children: [
                  ListView(
                    controller: _controller,
                    padding: const EdgeInsets.fromLTRB(22, 80, 22, 48),
                    children: [
                      const Text(
                        '나만의 운동 리듬을\n만들어 보세요.',
                        style: TextStyle(
                          fontSize: 38,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                          letterSpacing: -1.5,
                        ),
                      ),
                      const SizedBox(height: 30),
                      // Exercise first: it determines the beat labels below.
                      const _SectionHeader('운동 선택'),
                      const SizedBox(height: 12),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: RepTheme.panel,
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 4,
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              value: widget.config.exerciseId,
                              dropdownColor: RepTheme.panel,
                              iconEnabledColor: RepTheme.muted,
                              iconDisabledColor: RepTheme.muted,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: RepTheme.foreground,
                              ),
                              items: [
                                for (final item in ExerciseRepository.items)
                                  DropdownMenuItem<String>(
                                    value: item.id,
                                    child: Text(
                                      item.name,
                                      style: const TextStyle(
                                        color: RepTheme.foreground,
                                      ),
                                    ),
                                  ),
                              ],
                              // Always active — the flow is always exercise-
                              // based (AC-12.2).
                              onChanged: widget.busy
                                  ? null
                                  : (id) => widget.onChange(
                                      widget.config.copyWith(exerciseId: id!),
                                    ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 30),
                      if (exercise.isCadence)
                        _CadenceSetting(
                          cadence: widget.config.runningCadence,
                          enabled: !widget.busy,
                          onChange: (v) => widget.onChange(
                            widget.config.copyWith(runningCadence: v),
                          ),
                        )
                      else ...[
                        const _SectionHeader('운동 리듬'),
                        _StepperSetting(
                          label: '리듬 간격',
                          hint: '비율 1에 해당하는 시간',
                          value: widget.config.beatIntervalTenths,
                          min: ExerciseSessionConfiguration
                              .beatIntervalMinTenths,
                          max: ExerciseSessionConfiguration
                              .beatIntervalMaxTenths,
                          enabled: !widget.busy,
                          format: (t) => '${(t / 10).toStringAsFixed(1)}초',
                          onChange: (v) => widget.onChange(
                            widget.config.copyWith(beatIntervalTenths: v),
                          ),
                        ),
                        const SizedBox(height: 30),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            const Expanded(child: _SectionHeader('동작 비율')),
                            _RatioSummary(
                              exercise: exercise,
                              config: widget.config,
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          '동작 사이의 시간 비율을 정해요',
                          style: TextStyle(fontSize: 11, color: RepTheme.muted),
                        ),
                        if (exercise.breathingPattern.preparationPhase
                            case final prep?)
                          _StepperSetting(
                            label: prep.displayName,
                            tooltip: '${prep.displayName} 비율',
                            value: widget.config.prepPhaseBeatCount,
                            min: ExerciseSessionConfiguration.beatCountMin,
                            max: ExerciseSessionConfiguration.beatCountMax,
                            enabled: !widget.busy,
                            format: (n) => '$n',
                            onChange: (v) => widget.onChange(
                              widget.config.withPhaseBeats(prep: v),
                            ),
                          ),
                        _StepperSetting(
                          label: exercise.firstPhaseLabel,
                          tooltip: '${exercise.firstPhaseLabel} 비율',
                          value: widget.config.firstPhaseBeatCount,
                          min: ExerciseSessionConfiguration.beatCountMin,
                          max: ExerciseSessionConfiguration.beatCountMax,
                          enabled: !widget.busy,
                          format: (n) => '$n',
                          onChange: (v) => widget.onChange(
                            widget.config.withPhaseBeats(first: v),
                          ),
                        ),
                        _StepperSetting(
                          label: exercise.secondPhaseLabel,
                          tooltip: '${exercise.secondPhaseLabel} 비율',
                          value: widget.config.secondPhaseBeatCount,
                          min: ExerciseSessionConfiguration.beatCountMin,
                          max: ExerciseSessionConfiguration.beatCountMax,
                          enabled: !widget.busy,
                          format: (n) => '$n',
                          onChange: (v) => widget.onChange(
                            widget.config.withPhaseBeats(second: v),
                          ),
                        ),
                      ],
                      _StepperSetting(
                        label: '시작 카운트다운',
                        hint: '운동 전에 숫자를 세어 드려요',
                        value: widget.config.countdownSeconds,
                        min: ExerciseSessionConfiguration.countdownMin,
                        max: ExerciseSessionConfiguration.countdownMax,
                        enabled: !widget.busy,
                        format: (n) => '$n초',
                        onChange: (v) => widget.onChange(
                          widget.config.copyWith(countdownSeconds: v),
                        ),
                      ),
                      if (!exercise.isCadence) ...[
                        const SizedBox(height: 30),
                        _ToggleSetting(
                          label: '리마인더',
                          helper: '세트를 시작하기 전에 자세 안내를 들려드려요.',
                          value: widget.config.reminderEnabled,
                          enabled: !widget.busy,
                          onChanged: (v) => widget.onChange(
                            widget.config.copyWith(reminderEnabled: v),
                          ),
                        ),
                        const SizedBox(height: 12),
                        _ToggleSetting(
                          label: '호흡 안내',
                          helper: '동작이 바뀔 때 들이마시고 내쉬는 타이밍을 알려드려요.',
                          value: widget.config.breathingCueEnabled,
                          enabled: !widget.busy,
                          onChanged: (v) => widget.onChange(
                            widget.config.copyWith(breathingCueEnabled: v),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Align(
                          alignment: Alignment.center,
                          child: TextButton.icon(
                            onPressed: widget.busy ? null : widget.onPreview,
                            icon: Icon(
                              widget.preview
                                  ? Icons.stop_rounded
                                  : Icons.volume_up_outlined,
                              size: 17,
                            ),
                            label: Text(
                              widget.preview ? '미리 듣기 정지' : '한 번 미리 듣기',
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: RepTheme.muted,
                              minimumSize: const Size(44, 44),
                              textStyle: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ),
                      ],
                      if (widget.error != null) ...[
                        const SizedBox(height: 12),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            widget.error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: widget.busy ? null : widget.onReload,
                          child: const Text('설정 다시 불러오기'),
                        ),
                      ],
                    ],
                  ),
                  // Top fade: hints there is content scrolled above.
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: _fadeHeight,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 150),
                        opacity: (_scrollable && !_atTop) ? 1 : 0,
                        child: const _ScrollFade(top: true),
                      ),
                    ),
                  ),
                  // Bottom fade: hints there is more content below; disappears
                  // once the user scrolls to the end.
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    height: _fadeHeight,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 150),
                        opacity: (_scrollable && !_atBottom) ? 1 : 0,
                        child: const _ScrollFade(top: false),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 6),
              child: RepActionButton(
                label: widget.busy ? '준비 중' : '운동 시작',
                primary: true,
                height: 62,
                onPressed: widget.busy ? null : widget.onStart,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A subtle background→transparent gradient that fades the scroll edge,
/// hinting there is more content beyond the fold.
class _ScrollFade extends StatelessWidget {
  const _ScrollFade({required this.top});

  final bool top;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: top ? Alignment.topCenter : Alignment.bottomCenter,
        end: top ? Alignment.bottomCenter : Alignment.topCenter,
        colors: [RepTheme.background, RepTheme.background.withValues(alpha: 0)],
      ),
    ),
  );
}

/// A labeled ON/OFF switch row with helper copy, used for the breathing-cue
/// and reminder toggles.
class _ToggleSetting extends StatelessWidget {
  const _ToggleSetting({
    required this.label,
    required this.helper,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final String helper;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: RepTheme.panel,
      borderRadius: BorderRadius.circular(15),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  helper,
                  style: const TextStyle(fontSize: 11, color: RepTheme.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Switch(
            value: value,
            onChanged: enabled ? onChanged : null,
            activeThumbColor: RepTheme.onAccent,
            activeTrackColor: RepTheme.accent,
          ),
        ],
      ),
    ),
  );
}

/// Live summary of the phase ratio and one rep's duration, e.g.
/// '1 : 2 · 1회 3.0초'. Duration comes from [buildPlan] so it includes any
/// per-rep breathingPreparation phase (squat), in integer tenths of a second
/// to avoid floating-point artifacts.
class _RatioSummary extends StatelessWidget {
  const _RatioSummary({required this.exercise, required this.config});

  final Exercise exercise;
  final ExerciseSessionConfiguration config;

  @override
  Widget build(BuildContext context) {
    final plan = buildPlan(exercise, config);
    final ratios = [for (final p in plan.phases) p.beatCount];
    final beats = ratios.fold<int>(0, (sum, n) => sum + n);
    final tenths = config.beatIntervalTenths * beats;
    final seconds = '${tenths ~/ 10}.${tenths % 10}';
    return Flexible(
      child: Semantics(
        container: true,
        label: '비율 ${ratios.join(' 대 ')}, 1회 $seconds초',
        excludeSemantics: true,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '${ratios.join(' : ')} · 1회 $seconds초',
            key: const ValueKey('ratio-summary'),
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: RepTheme.muted,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

/// Section caption (운동 선택 / 운동 리듬 / 동작 비율), announced as a header.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: RepTheme.muted,
      ),
    ),
  );
}

/// An integer −/＋ stepper row. Callers map the int domain to display text via
/// [format] (e.g. tenths of a second → '1.0초', ratio → '2').
class _StepperSetting extends StatelessWidget {
  const _StepperSetting({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.enabled,
    required this.format,
    required this.onChange,
    this.hint,
    this.tooltip,
  });
  final String label;
  final String? hint;
  // Prefix of the −/＋ tooltips (defaults to [label]), e.g. '팔 접기 비율'.
  // Also prefixes the row's semantics label, e.g. '팔 접기 비율 2'.
  final String? tooltip;
  final int value;
  final int min;
  final int max;
  final bool enabled;
  final String Function(int value) format;
  final ValueChanged<int> onChange;

  @override
  Widget build(BuildContext context) {
    final prefix = tooltip ?? label;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: '$prefix ${format(value)}',
      child: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: RepTheme.border)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 86),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Row(
              children: [
                Expanded(
                  child: ExcludeSemantics(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (hint != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            hint!,
                            style: const TextStyle(
                              fontSize: 11,
                              color: RepTheme.muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: RepTheme.panel,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: RepTheme.border),
                  ),
                  child: SizedBox(
                    width: 137,
                    child: Row(
                      children: [
                        _step(
                          '−',
                          '$prefix 줄이기',
                          enabled && value > min
                              ? () => onChange(value - 1)
                              : null,
                        ),
                        Expanded(
                          child: Semantics(
                            button: true,
                            enabled: enabled,
                            excludeSemantics: true,
                            label: '$prefix ${format(value)}, 탭하여 선택',
                            onTap: enabled ? () => _pick(context) : null,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: enabled ? () => _pick(context) : null,
                              child: SizedBox(
                                height: 44,
                                child: Center(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      format(value),
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        _step(
                          '＋',
                          '$prefix 늘리기',
                          enabled && value < max
                              ? () => onChange(value + 1)
                              : null,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pick(BuildContext context) async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: RepTheme.panel,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _WheelSheet(
        title: label,
        value: value,
        min: min,
        max: max,
        format: format,
      ),
    );
    if (picked != null && picked != value) onChange(picked);
  }

  Widget _step(String glyph, String label, VoidCallback? action) => SizedBox(
    width: 44,
    height: 44,
    child: IconButton(
      tooltip: label,
      onPressed: action,
      padding: EdgeInsets.zero,
      icon: Text(
        glyph,
        style: TextStyle(
          fontSize: 20,
          color: action == null
              ? RepTheme.muted.withValues(alpha: 0.3)
              : RepTheme.muted,
        ),
      ),
    ),
  );
}

/// Bottom sheet with a wheel over min..max. Pops the chosen value on 완료;
/// any other dismissal returns null (change discarded).
class _WheelSheet extends StatefulWidget {
  const _WheelSheet({
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.format,
  });

  final String title;
  final int value;
  final int min;
  final int max;
  final String Function(int value) format;

  @override
  State<_WheelSheet> createState() => _WheelSheetState();
}

class _WheelSheetState extends State<_WheelSheet> {
  late int _selected = widget.value;
  late final FixedExtentScrollController _controller =
      FixedExtentScrollController(initialItem: widget.value - widget.min);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            SizedBox(
              height: 200,
              child: CupertinoPicker(
                scrollController: _controller,
                itemExtent: 44,
                looping: false,
                backgroundColor: RepTheme.panel,
                selectionOverlay: DecoratedBox(
                  decoration: BoxDecoration(
                    color: RepTheme.selected.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onSelectedItemChanged: (i) {
                  HapticFeedback.selectionClick();
                  _selected = widget.min + i;
                },
                children: [
                  for (var v = widget.min; v <= widget.max; v++)
                    Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          widget.format(v),
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w600,
                            color: RepTheme.foreground,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            RepActionButton(
              label: '완료',
              primary: true,
              height: 56,
              onPressed: () => Navigator.of(context).pop(_selected),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Running cadence picker: five preset chips (steps/min, both feet) and the
/// resulting tick interval. The metronome ticks once per two steps.
class _CadenceSetting extends StatelessWidget {
  const _CadenceSetting({
    required this.cadence,
    required this.enabled,
    required this.onChange,
  });

  final int cadence;
  final bool enabled;
  final ValueChanged<int> onChange;

  @override
  Widget build(BuildContext context) {
    final interval = RunningCadence.tickIntervalSeconds(cadence);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionHeader('케이던스'),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final spm in RunningCadence.presets)
              Semantics(
                label: '케이던스 $spm 걸음/분',
                selected: spm == cadence,
                excludeSemantics: true,
                child: ChoiceChip(
                  label: Text('$spm'),
                  selected: spm == cadence,
                  showCheckmark: false,
                  onSelected: enabled ? (_) => onChange(spm) : null,
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          '걸음/분 · 한 발 기준 ${interval.toStringAsFixed(2)}초마다 박자가 울려요',
          style: const TextStyle(fontSize: 11, color: RepTheme.muted),
        ),
        const SizedBox(height: 30),
      ],
    );
  }
}
