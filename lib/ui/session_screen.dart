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
    this.exerciseName,
    super.key,
  });

  final WorkoutState state;
  final bool busy;
  final VoidCallback onPauseOrResume;
  final VoidCallback onStop;
  // Selected exercise's display name, used only by the guidance phase label.
  final String? exerciseName;

  bool get _paused => state.status == WorkoutStatus.paused;
  bool get _guidance => state.phase == 'guidance';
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
    if (_guidance) {
      return _PhaseLayout(
        width: width,
        dotAsset: null,
        label: exerciseName ?? '안내',
        labelColor: RepTheme.accent,
        value: '',
        semanticsLabel: '${exerciseName ?? '안내'} 자세를 준비하세요',
        unit: '',
        helper: '자세를 준비하세요',
        showNumber: false,
      );
    }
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
      ringReversed: _release,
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
    this.showNumber = true,
    this.showRing = false,
    this.ringActive = false,
    this.ringReversed = false,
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
  // When false, the number + unit block is omitted entirely (guidance phase).
  final bool showNumber;
  // Progress ring config (contraction/release only). Preparation omits it.
  final bool showRing;
  final bool ringActive;
  // Flip the arc gradient color order to visually distinguish the release
  // (이완) phase from contraction (수축). Harmlessly false everywhere else.
  final bool ringReversed;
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

    // The glow halo bleeds past the drawn 260pt ring, so the host box (and the
    // number slot behind it) is widened by the glow padding on each side to
    // keep the Stack from hard-clipping the bloom.
    const ringBox = RepTheme.ringDiameter + RepTheme.ringGlowPadding * 2;
    final number = SizedBox(
      height: ringBox,
      width: double.infinity,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Ring sits behind the number so it wraps the count without
          // affecting legibility. Preparation omits it entirely.
          if (showRing)
            Center(
              child: SizedBox(
                width: ringBox,
                height: ringBox,
                child: _PhaseProgressRing(
                  active: ringActive,
                  reversed: ringReversed,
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
          showNumber
              ? labelRow
              : Semantics(label: semanticsLabel, child: labelRow),
          if (showNumber) ...[
            const SizedBox(height: 36),
            number,
            const SizedBox(height: 32),
          ] else
            const SizedBox(height: 28),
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
    this.reversed = false,
  });

  final bool active;
  // Draw the arc gradient in reversed color order for the release phase.
  final bool reversed;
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
          reversed: widget.reversed,
        ),
      ),
    ),
  );
}

/// Paints the neon-glow + neumorphic-depth progress dial: a recessed inner
/// disc with a soft radial bowl and an edge-highlight lip, a shallow groove
/// track, and a thick rounded lime arc with a blurred glow halo. The arc
/// starts at 12 o'clock (-π/2), sweeps clockwise, and its sweep gradient flows
/// bright→deep lime along the progress head for contraction; [reversed] (the
/// release phase) swaps the start/end colors so the flow runs deep→bright.
class _RingPainter extends CustomPainter {
  const _RingPainter({required this.progress, this.reversed = false});

  final double progress;
  // When true (release phase), the arc gradient's start/end colors are swapped
  // so the flow direction reverses relative to contraction. Same two lime-
  // family colors, order only.
  final bool reversed;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    // Inset the drawn circle for the glow stroke AND the blur spread (≈3·sigma)
    // so neither the thick stroke nor the halo clips against the box edge.
    final radius =
        (size.shortestSide - RepTheme.ringGlowStrokeWidth) / 2 -
        RepTheme.ringGlowSigma * 3;
    final rect = Rect.fromCircle(center: center, radius: radius);

    // (a) Neumorphic inner disc — sits inside the arc with a small gap.
    final discRadius = radius - RepTheme.ringStrokeWidth - 10;
    if (discRadius > 0) {
      final discRect = Rect.fromCircle(center: center, radius: discRadius);
      // Radial bowl: lighter center → darker rim for a recessed-dial feel.
      final disc = Paint()
        ..style = PaintingStyle.fill
        ..shader = const RadialGradient(
          colors: [RepTheme.ringDiscColorCenter, RepTheme.ringDiscColorEdge],
          stops: [0.0, 1.0],
        ).createShader(discRect);
      canvas.drawCircle(center, discRadius, disc);
      // Soft inner shadow confined to the disc: transparent center → faint
      // black rim deepens the bowl without muddying the number.
      final innerShadow = Paint()
        ..style = PaintingStyle.fill
        ..shader = RadialGradient(
          colors: const [Color(0x00000000), Color(0x40000000)],
          stops: const [0.72, 1.0],
        ).createShader(discRect);
      canvas.drawCircle(center, discRadius, innerShadow);
      // Edge-highlight lip just inside the disc edge — brighter at the top to
      // read as a raised rim catching light.
      final lipRadius = discRadius - 1;
      final lip = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..shader = const SweepGradient(
          colors: [
            RepTheme.ringDiscHighlight,
            Color(0x00FFFFFF),
            Color(0x00FFFFFF),
            RepTheme.ringDiscHighlight,
          ],
          stops: [0.0, 0.3, 0.7, 1.0],
          transform: GradientRotation(-math.pi / 2),
        ).createShader(Rect.fromCircle(center: center, radius: lipRadius));
      canvas.drawCircle(center, lipRadius, lip);
    }

    // (b) Recessed outer track: a wider dark groove under the light track at
    // the arc radius, so the unfilled portion looks gently sunken.
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = RepTheme.ringStrokeWidth + 4
      ..color = RepTheme.ringGrooveColor;
    canvas.drawCircle(center, radius, groove);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = RepTheme.ringStrokeWidth
      ..color = RepTheme.ringTrack;
    canvas.drawCircle(center, radius, track);

    // (c) Progress arc with glow. Skip entirely at 0% so paused/idle shows
    // only the disc + track (the widget test asserts progress == 0 here).
    if (progress <= 0) return;
    const startAngle = -math.pi / 2;
    final sweepAngle = 2 * math.pi * progress.clamp(0.0, 1.0);

    // Glow halo first — blurred, lower-alpha lime bloom slightly thicker than
    // the core, so the crisp arc reads as a glowing light source on top.
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = RepTheme.ringGlowStrokeWidth
      ..strokeCap = StrokeCap.round
      ..color = RepTheme.ringGlowColor.withValues(alpha: 0.55)
      ..maskFilter = const MaskFilter.blur(
        BlurStyle.normal,
        RepTheme.ringGlowSigma,
      );
    canvas.drawArc(rect, startAngle, sweepAngle, false, glow);

    // Crisp core arc — lime-family sweep gradient aligned so its 0.0 stop sits
    // at the arc start (12 o'clock) and flows toward the head as progress grows.
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = RepTheme.ringStrokeWidth
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        colors: reversed
            ? const [RepTheme.ringGradientEnd, RepTheme.ringGradientStart]
            : const [RepTheme.ringGradientStart, RepTheme.ringGradientEnd],
        startAngle: 0,
        endAngle: 2 * math.pi,
        transform: const GradientRotation(-math.pi / 2),
      ).createShader(rect);
    canvas.drawArc(rect, startAngle, sweepAngle, false, arc);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.reversed != reversed;
}
