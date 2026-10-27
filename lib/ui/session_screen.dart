import 'package:flutter/material.dart';

import '../workout.dart';
import 'rep_theme.dart';

class RepSessionScreen extends StatelessWidget {
  const RepSessionScreen({
    required this.state,
    required this.busy,
    required this.onPauseOrResume,
    required this.onStop,
    super.key,
  });

  final WorkoutState state;
  final bool busy;
  final VoidCallback onPauseOrResume;
  final VoidCallback onStop;

  bool get _paused => state.status == WorkoutStatus.paused;
  bool get _preparing => state.status == WorkoutStatus.preparing;
  bool get _release => state.phase == 'release';
  // Preparation context covers both an active preparation countdown and a pause
  // that happened during preparation, so the prep screen presentation persists.
  bool get _inPreparationContext =>
      _preparing || (_paused && state.phase == 'preparation');
  String get _assetState => _inPreparationContext
      ? 'preparation'
      : _paused
      ? 'paused'
      : _release
      ? 'release'
      : 'contraction';

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final scale = (constraints.maxWidth / 390).clamp(0.65, 1.25);
            final glowWidth = switch (_assetState) {
              'contraction' => 296.0,
              'preparation' => 388.0,
              _ => 390.0,
            };
            final glowHeight = switch (_assetState) {
              'contraction' => 296.0,
              'preparation' => 388.0,
              'release' => 472.0,
              _ => 404.0,
            };
            return Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                // z 최하단: 진행 fill
                Positioned.fill(
                  child: _PhaseProgressFill(
                    active:
                        !_paused &&
                        !_inPreparationContext &&
                        (_assetState == 'contraction' ||
                            _assetState == 'release'),
                    color: _release
                        ? RepTheme.releaseFill
                        : RepTheme.contractionFill,
                    phaseKey: '${state.phase}-${state.count}',
                    duration: Duration(
                      milliseconds: (state.phaseSeconds * 1000).round().clamp(
                        300,
                        60000,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: (constraints.maxWidth - glowWidth * scale) / 2,
                  top:
                      constraints.maxHeight *
                          (_inPreparationContext || _paused ? 0.489 : 0.474) -
                      glowHeight * scale / 2,
                  width: glowWidth * scale,
                  height: glowHeight * scale,
                  child: IgnorePointer(
                    child: Image.asset(
                      'assets/design/${_assetState}_glow.png',
                      fit: BoxFit.fill,
                      excludeFromSemantics: true,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
                Positioned.fill(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: (constraints.maxHeight - 32).clamp(
                          0,
                          double.infinity,
                        ),
                      ),
                      child: Center(child: _phaseView(constraints.maxWidth)),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 2),
            child: Row(
              children: [
                Expanded(
                  child: RepActionButton(
                    label: _paused ? '재개' : '일시정지',
                    symbol: _paused ? '▶' : 'Ⅱ',
                    primary: _paused,
                    onPressed: busy ? null : onPauseOrResume,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: RepActionButton(
                    label: '정지',
                    symbol: '■',
                    onPressed: busy ? null : onStop,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ],
  );

  /// Shared layout for every phase: a top label row, one large tabular
  /// number, and a bottom helper line. Preparation, contraction, release and
  /// the paused state differ only in label text/colour, the counted value,
  /// the unit suffix and the helper copy.
  Widget _phaseView(double width) {
    if (_inPreparationContext) {
      final pausedPrep = _paused; // paused within the preparation context
      return _PhaseLayout(
        width: width,
        dotAsset: null,
        label: '준비',
        labelColor: RepTheme.accent,
        value: state.remaining > 0 ? '${state.remaining}' : '…',
        semanticsLabel: pausedPrep
            ? '준비 일시정지, 남은 ${state.remaining}초'
            : '준비 ${state.remaining}초',
        unit: '초',
        helper: pausedPrep ? '일시정지 · 재개하면 이어서 시작해요' : '초 후 시작',
      );
    }
    return _PhaseLayout(
      width: width,
      dotAsset: 'assets/design/${_assetState}_dot.png',
      label: _paused
          ? '운동 멈춤'
          : _release
          ? '이완 · 들이쉬기'
          : '수축 · 내쉬기',
      labelColor: RepTheme.foreground,
      value: '${state.count}',
      semanticsLabel: '안내 횟수 ${state.count}회',
      unit: '회',
      helper: _paused
          ? '호흡을 고르고 준비하세요'
          : _release
          ? '숨을 들이쉬며 힘을 풀어요'
          : '천천히 힘을 주세요',
    );
  }
}

/// One unified phase presentation reused by preparation, contraction, release
/// and the paused state. Keeps the numeric focal point, tabular figures and
/// large-text handling identical across phases.
class _PhaseLayout extends StatelessWidget {
  const _PhaseLayout({
    required this.width,
    required this.dotAsset,
    required this.label,
    required this.labelColor,
    required this.value,
    required this.semanticsLabel,
    required this.unit,
    required this.helper,
  });

  final double width;
  final String? dotAsset;
  final String label;
  final Color labelColor;
  final String value;
  final String semanticsLabel;
  final String unit;
  final String helper;

  @override
  Widget build(BuildContext context) {
    final labelRow = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (dotAsset != null) ...[
            Image.asset(
              dotAsset!,
              width: 8,
              height: 8,
              excludeFromSemantics: true,
              gaplessPlayback: true,
            ),
            const SizedBox(width: 14),
          ],
          Flexible(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: labelColor,
              ),
            ),
          ),
        ],
      ),
    );

    final number = SizedBox(
      height: 170,
      width: double.infinity,
      child: Stack(
        children: [
          Center(
            child: Semantics(
              label: semanticsLabel,
              excludeSemantics: true,
              child: SizedBox(
                width: width * 0.6,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    value,
                    key: const ValueKey('workout-count'),
                    style: const TextStyle(
                      fontSize: 140,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: width * 0.805,
            right: 22,
            bottom: 24,
            child: Text(
              unit,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                color: RepTheme.muted,
              ),
            ),
          ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          labelRow,
          const SizedBox(height: 36),
          number,
          const SizedBox(height: 32),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Text(
              helper,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: RepTheme.muted),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bottom-to-top progress fill behind the phase layout for contraction and
/// release. Owns its own [AnimationController] so the session screen can stay
/// stateless. Restarts from 0% whenever a new active [phaseKey] arrives and
/// stays transparent while inactive (preparation, pause, starting gap).
class _PhaseProgressFill extends StatefulWidget {
  const _PhaseProgressFill({
    required this.active,
    required this.color,
    required this.phaseKey,
    required this.duration,
  });

  final bool active;
  final Color color;
  final String phaseKey;
  final Duration duration;

  @override
  State<_PhaseProgressFill> createState() => _PhaseProgressFillState();
}

class _PhaseProgressFillState extends State<_PhaseProgressFill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      _controller
        ..duration = widget.duration
        ..reset()
        ..forward();
    }
  }

  @override
  void didUpdateWidget(covariant _PhaseProgressFill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active &&
        (widget.phaseKey != oldWidget.phaseKey || !oldWidget.active)) {
      _controller
        ..duration = widget.duration
        ..reset()
        ..forward();
    } else if (!widget.active) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => Align(
        alignment: Alignment.bottomCenter,
        child: FractionallySizedBox(
          widthFactor: 1,
          heightFactor: widget.active ? _controller.value : 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [
                  widget.color.withValues(alpha: 0),
                  widget.color.withValues(alpha: RepTheme.fillMaxOpacity),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
