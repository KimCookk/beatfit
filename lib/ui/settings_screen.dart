import 'package:flutter/material.dart';

import '../workout.dart';
import 'rep_theme.dart';

class RepSettingsScreen extends StatefulWidget {
  const RepSettingsScreen({
    required this.settings,
    required this.busy,
    required this.preview,
    required this.onChange,
    required this.onStart,
    required this.onPreview,
    required this.onReload,
    this.error,
    super.key,
  });

  final WorkoutSettings settings;
  final bool busy;
  final bool preview;
  final String? error;
  final ValueChanged<WorkoutSettings> onChange;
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
  final GlobalKey _dropdownKey = GlobalKey();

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
    // Reveal the exercise dropdown when the user switches into reminder mode;
    // do not force-scroll when returning to preparation.
    if (oldWidget.settings.mode != widget.settings.mode &&
        widget.settings.mode == WorkoutMode.reminder) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final context = _dropdownKey.currentContext;
        if (!mounted || context == null) return;
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
          alignment: 1,
        );
      });
    }
    // Content height can change between modes/errors; re-measure the edges.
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
  Widget build(BuildContext context) => Center(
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
                      '나만의 템포를\n만들어 보세요.',
                      style: TextStyle(
                        fontSize: 38,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                        letterSpacing: -1.5,
                      ),
                    ),
                    const SizedBox(height: 24),
                    const Divider(),
                    _TimeSetting(
                      label: '준비시간',
                      hint: '운동 시작 전',
                      value: widget.settings.preparation,
                      min: 0,
                      max: 30,
                      enabled: !widget.busy,
                      format: (t) => '$t 초',
                      onChange: (v) => widget.onChange(
                        widget.settings.copyWith(preparation: v),
                      ),
                    ),
                    _TimeSetting(
                      label: '수축시간',
                      hint: '힘을 주는 구간',
                      value: widget.settings.contractionHalf,
                      min: 2,
                      max: 10,
                      enabled: !widget.busy,
                      format: _formatHalf,
                      onChange: (v) => widget.onChange(
                        widget.settings.copyWith(contractionHalf: v),
                      ),
                    ),
                    _TimeSetting(
                      label: '이완시간',
                      hint: '힘을 푸는 구간',
                      value: widget.settings.releaseHalf,
                      min: 2,
                      max: 16,
                      enabled: !widget.busy,
                      format: _formatHalf,
                      onChange: (v) => widget.onChange(
                        widget.settings.copyWith(releaseHalf: v),
                      ),
                    ),
                    const SizedBox(height: 30),
                    const Text(
                      '시작 순서',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: RepTheme.muted,
                      ),
                    ),
                    const SizedBox(height: 12),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: RepTheme.panel,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Row(
                          children: [
                            _order(true, '수축 먼저'),
                            const SizedBox(width: 4),
                            _order(false, '이완 먼저'),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 30),
                    const Text(
                      '모드',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: RepTheme.muted,
                      ),
                    ),
                    const SizedBox(height: 12),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: RepTheme.panel,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Row(
                          children: [
                            _mode(WorkoutMode.preparation, '준비 모드'),
                            const SizedBox(width: 4),
                            _mode(WorkoutMode.reminder, '리마인더 모드'),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DecoratedBox(
                      key: _dropdownKey,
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
                            value: widget.settings.exerciseId,
                            dropdownColor: RepTheme.panel,
                            iconEnabledColor: RepTheme.muted,
                            iconDisabledColor: RepTheme.muted,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: RepTheme.foreground,
                            ),
                            items: [
                              for (final exercise in ExerciseCatalog.items)
                                DropdownMenuItem<String>(
                                  value: exercise.id,
                                  child: Text(
                                    exercise.displayName,
                                    style: const TextStyle(
                                      color: RepTheme.foreground,
                                    ),
                                  ),
                                ),
                            ],
                            onChanged:
                                (widget.settings.mode == WorkoutMode.reminder &&
                                    !widget.busy)
                                ? (id) => widget.onChange(
                                    widget.settings.copyWith(exerciseId: id!),
                                  )
                                : null,
                          ),
                        ),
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
                        label: Text(widget.preview ? '미리 듣기 정지' : '한 번 미리 듣기'),
                        style: TextButton.styleFrom(
                          foregroundColor: RepTheme.muted,
                          minimumSize: const Size(44, 44),
                          textStyle: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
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

  Widget _order(bool value, String label) => Expanded(
    child: Semantics(
      selected: widget.settings.contractionFirst == value,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: widget.settings.contractionFirst == value
            ? RepTheme.selected
            : Colors.transparent,
        borderRadius: BorderRadius.circular(11),
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          onTap: widget.busy
              ? null
              : () => widget.onChange(
                  widget.settings.copyWith(contractionFirst: value),
                ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 45),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: widget.settings.contractionFirst == value
                      ? RepTheme.foreground
                      : RepTheme.muted,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _mode(WorkoutMode value, String label) => Expanded(
    child: Semantics(
      selected: widget.settings.mode == value,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: widget.settings.mode == value
            ? RepTheme.selected
            : Colors.transparent,
        borderRadius: BorderRadius.circular(11),
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          onTap: widget.busy
              ? null
              : () => widget.onChange(widget.settings.copyWith(mode: value)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 45),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: widget.settings.mode == value
                      ? RepTheme.foreground
                      : RepTheme.muted,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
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

String _formatHalf(int halfTicks) {
  final seconds = halfTicks / 2; // 정수 또는 x.5
  final text = seconds == seconds.roundToDouble()
      ? seconds.toStringAsFixed(0) // "1" (불필요한 .0 제거)
      : seconds.toStringAsFixed(1); // "1.5"
  return '$text 초';
}

class _TimeSetting extends StatelessWidget {
  const _TimeSetting({
    required this.label,
    required this.hint,
    required this.value,
    required this.min,
    required this.max,
    required this.enabled,
    required this.format,
    required this.onChange,
  });
  final String label;
  final String hint;
  final int value;
  final int min;
  final int max;
  final bool enabled;
  final String Function(int tick) format;
  final ValueChanged<int> onChange;

  @override
  Widget build(BuildContext context) => DecoratedBox(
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
                  const SizedBox(height: 6),
                  Text(
                    hint,
                    style: const TextStyle(fontSize: 11, color: RepTheme.muted),
                  ),
                ],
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
                      '$label 시간 줄이기',
                      enabled && value > min ? () => onChange(value - 1) : null,
                    ),
                    Expanded(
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
                    _step(
                      '＋',
                      '$label 시간 늘리기',
                      enabled && value < max ? () => onChange(value + 1) : null,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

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
