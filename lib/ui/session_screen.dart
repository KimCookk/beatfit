import 'dart:math' as math;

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
    // Progress ring is contraction/release only. It fills 0 -> 100% over the
    // phase length; preparation, pause and the starting gap stay inactive.
    final ringActive =
        !_paused && (_assetState == 'contraction' || _assetState == 'release');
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
      showRing: true,
      ringActive: ringActive,
      ringPhaseKey: '${state.phase}-${state.count}',
      ringDuration: Duration(
        milliseconds: (state.phaseSeconds * 1000).round().clamp(300, 60000),
      ),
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
    this.showRing = false,
    this.ringActive = false,
    this.ringPhaseKey = '',
    this.ringDuration = Duration.zero,
  });

  final double width;
  final String? dotAsset;
  final String label;
  final Color labelColor;
  final String value;
  final String semanticsLabel;
  final String unit;
  final String helper;
  // Progress ring config (contraction/release only). Preparation omits it.
  final bool showRing;
  final bool ringActive;
  final String ringPhaseKey;
  final Duration ringDuration;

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
      height: 260,
      width: double.infinity,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Ring sits behind the number so it wraps the count without
          // affecting legibility. Preparation omits it entirely.
          if (showRing)
            Center(
              child: SizedBox(
                width: RepTheme.ringDiameter,
                height: RepTheme.ringDiameter,
                child: _PhaseProgressRing(
                  active: ringActive,
                  phaseKey: ringPhaseKey,
                  duration: ringDuration,
                ),
              ),
            ),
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

/// Thin circular progress ring wrapping the phase number for contraction and
/// release. Owns its own [AnimationController] so the session screen can stay
/// stateless. Restarts from 0% whenever a new active [phaseKey] arrives and
/// shows only the track while inactive (preparation, pause, starting gap).
class _PhaseProgressRing extends StatefulWidget {
  const _PhaseProgressRing({
    required this.active,
    required this.phaseKey,
    required this.duration,
  });

  final bool active;
  final String phaseKey;
  final Duration duration;

  @override
  State<_PhaseProgressRing> createState() => _PhaseProgressRingState();
}

class _PhaseProgressRingState extends State<_PhaseProgressRing>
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
  void didUpdateWidget(covariant _PhaseProgressRing oldWidget) {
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
      builder: (context, _) => CustomPaint(
        key: const ValueKey('phase-progress-ring'),
        painter: _RingPainter(
          progress: widget.active ? _controller.value : 0,
          trackColor: RepTheme.ringTrack,
          strokeWidth: RepTheme.ringStrokeWidth,
        ),
      ),
    ),
  );
}

/// Paints a background track circle plus a one-directional progress arc that
/// starts at 12 o'clock (-π/2) and sweeps clockwise.
class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.trackColor,
    required this.strokeWidth,
  });

  final double progress;
  final Color trackColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - strokeWidth) / 2;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = trackColor;
    canvas.drawCircle(center, radius, track);

    if (progress <= 0) return;
    final rect = Rect.fromCircle(center: center, radius: radius);
    // Lime-family sweep gradient aligned so its 0.0 stop sits at the arc start
    // (12 o'clock, -π/2) and flows toward the arc head as progress grows.
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..shader = const SweepGradient(
        colors: [RepTheme.ringGradientStart, RepTheme.ringGradientEnd],
        startAngle: 0,
        endAngle: 2 * math.pi,
        transform: GradientRotation(-math.pi / 2),
      ).createShader(rect);
    const startAngle = -math.pi / 2;
    final sweepAngle = 2 * math.pi * progress.clamp(0.0, 1.0);
    canvas.drawArc(rect, startAngle, sweepAngle, false, arc);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress ||
      old.trackColor != trackColor ||
      old.strokeWidth != strokeWidth;
}
