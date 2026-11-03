import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../exercise.dart';
import '../session_plan.dart';
import 'rep_theme.dart';

class RepSessionScreen extends StatelessWidget {
  const RepSessionScreen({
    required this.snapshot,
    required this.busy,
    required this.onPauseOrResume,
    required this.onStop,
    this.exerciseName,
    super.key,
  });

  final SessionSnapshot snapshot;
  final bool busy;
  final VoidCallback onPauseOrResume;
  final VoidCallback onStop;
  // Selected exercise's display name, used by the reminder phase label.
  final String? exerciseName;

  SessionState get _state => snapshot.state;
  bool get _paused => _state == SessionState.paused;
  bool get _reminder => _state == SessionState.reminder;
  bool get _countdown => _state == SessionState.countdown;
  bool get _transition => _state == SessionState.transition;
  bool get _unsupported => _state == SessionState.unsupported;
  bool get _error => _state == SessionState.error;

  // The active-phase states that drive the big rep-count + ring layout.
  static const _phaseStates = {
    SessionState.breathingPreparation,
    SessionState.firstPhase,
    SessionState.secondPhase,
    SessionState.repCompleted,
  };

  /// Glow PNG asset lookup keyed by the NEW `currentPhaseType`/lifecycle state.
  ///
  /// LEGACY-INTERNAL UI KEYS (finding #13): the retained filenames
  /// `contraction_glow`/`release_glow`/`preparation_glow`/`paused_glow` are
  /// internal asset names only — the lookup is keyed by the new
  /// `currentPhaseType`, NOT a behavior branch on the old contraction/release
  /// *model*. Do not mistake these names for the old phase strings surviving.
  String get _assetState {
    if (_paused) return 'paused';
    if (_countdown || _reminder || _transition) return 'preparation';
    return snapshot.currentPhaseType == PhaseType.returnMovement
        ? 'release'
        : 'contraction';
  }

  @override
  Widget build(BuildContext context) {
    // Terminal / non-workout lifecycle cards short-circuit the phase layout.
    if (_unsupported) {
      return _TerminalCard(
        message: snapshot.message ?? 'iOS 전용 기능이에요. iOS 기기에서 사용해주세요.',
        onStop: onStop,
      );
    }
    if (_error) {
      return _ErrorCard(
        message: snapshot.message ?? '소리를 재생하지 못했어요. 다시 시작해주세요.',
        onStop: onStop,
      );
    }

    return Column(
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
              final highCtx = _countdown || _reminder || _transition || _paused;
              return Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned(
                    left: (constraints.maxWidth - glowWidth * scale) / 2,
                    top:
                        constraints.maxHeight * (highCtx ? 0.489 : 0.474) -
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
  }

  /// The cue native is speaking now, plus its `n / N` position. No live
  /// region: native TTS already speaks the sentence (no double voice).
  Widget _reminderCueBody(String cue) {
    final index = snapshot.reminderCueIndex;
    final count = snapshot.reminderCueCount;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            container: true,
            child: Text(
              cue,
              key: const ValueKey('reminder-cue-text'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                height: 1.4,
                color: RepTheme.foreground,
              ),
            ),
          ),
          if (count > 0) ...[
            const SizedBox(height: 12),
            Semantics(
              label: '$count개 중 ${index + 1}번째 안내',
              excludeSemantics: true,
              child: Text(
                '${index + 1} / $count',
                key: const ValueKey('reminder-cue-indicator'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: RepTheme.muted,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Shared layout for every phase: a top label row, one large tabular number,
  /// and a bottom helper line. reminder, countdown, the active phases and the
  /// paused state differ only in label text/colour, the counted value, the
  /// unit suffix and the helper copy — all read from [SessionSnapshot].
  Widget _phaseView(double width) {
    if (_reminder) {
      final name = exerciseName ?? '안내';
      final cue = snapshot.reminderCueText;
      return _PhaseLayout(
        body: cue == null || cue.isEmpty ? null : _reminderCueBody(cue),
        width: width,
        dotAsset: null,
        label: name,
        labelColor: RepTheme.accent,
        value: '',
        semanticsLabel: '$name 자세를 준비하세요',
        unit: '',
        helper: '자세를 준비하세요',
        showNumber: false,
      );
    }
    if (_transition) {
      // Native-owned pause between start stages (spec §13). Helper copy
      // depends on which stage follows; no number and no ring.
      final helper = snapshot.transitionType == TransitionType.afterReminder
          ? '곧 카운트다운을 시작해요'
          : '곧 시작해요';
      return _PhaseLayout(
        width: width,
        dotAsset: null,
        label: exerciseName ?? '운동',
        labelColor: RepTheme.accent,
        value: '',
        semanticsLabel: helper,
        unit: '',
        helper: helper,
        showNumber: false,
      );
    }
    if (_countdown) {
      final remaining = snapshot.countdownRemaining;
      return _PhaseLayout(
        width: width,
        dotAsset: null,
        label: '준비',
        labelColor: RepTheme.accent,
        value: remaining > 0 ? '$remaining' : '…',
        semanticsLabel: '준비 $remaining초',
        unit: '초',
        helper: '초 후 시작',
      );
    }
    if (_paused) {
      return _PhaseLayout(
        width: width,
        dotAsset: 'assets/design/paused_dot.png',
        label: '운동 멈춤',
        labelColor: RepTheme.foreground,
        value: '${snapshot.repCount}',
        semanticsLabel: '안내 횟수 ${snapshot.repCount}회',
        unit: '회',
        helper: '호흡을 고르고 준비하세요',
        showRing: snapshot.phaseDurationMs > 0,
        ringActive: false,
        ringReversed: snapshot.currentPhaseType == PhaseType.returnMovement,
        ringPhaseKey: _ringKey,
        ringDuration: _ringDuration,
      );
    }
    // Active phase states ({breathingPreparation, firstPhase, secondPhase,
    // repCompleted}). The big number is repCount; the label is the action-
    // language currentPhaseLabel (never 수축/이완). Ring active in phase states.
    final ringActive =
        _phaseStates.contains(_state) && _state != SessionState.repCompleted;
    final reversed = snapshot.currentPhaseType == PhaseType.returnMovement;
    final label = snapshot.currentPhaseLabel.isNotEmpty
        ? snapshot.currentPhaseLabel
        : (exerciseName ?? '운동');
    return _PhaseLayout(
      width: width,
      dotAsset: 'assets/design/${_assetState}_dot.png',
      label: label,
      labelColor: RepTheme.foreground,
      value: '${snapshot.repCount}',
      semanticsLabel: '안내 횟수 ${snapshot.repCount}회',
      unit: '회',
      helper: '$label에 맞춰 호흡하세요',
      beat: snapshot.beatTotal > 0
          ? (current: snapshot.currentBeat, total: snapshot.beatTotal)
          : null,
      // phaseDurationMs == 0 means native sent no phase timing: no ring.
      showRing: snapshot.phaseDurationMs > 0,
      ringActive: ringActive,
      ringReversed: reversed,
      ringPhaseKey: _ringKey,
      ringDuration: _ringDuration,
      ringInitialProgress: _ringInitialProgress,
    );
  }

  // Restart key: a new rep, state or phase restarts the ring. currentBeat is
  // deliberately excluded so per-beat snapshots don't restart it.
  String get _ringKey =>
      '${_state.name}-${snapshot.repCount}-${snapshot.currentPhaseId}';

  Duration get _ringDuration =>
      Duration(milliseconds: snapshot.phaseDurationMs.clamp(100, 80000));

  /// Where the ring starts, from native's remaining time — so a foreground
  /// resync resumes mid-phase. No Dart timer estimates position.
  double get _ringInitialProgress {
    final duration = snapshot.phaseDurationMs;
    if (duration <= 0) return 0;
    return (1 - snapshot.phaseRemainingMs / duration).clamp(0.0, 1.0);
  }
}

/// A terminal message card (no retry) shown for `unsupported` — a permanently
/// unsupported platform (finding #5). Offers only a way back to settings.
class _TerminalCard extends StatelessWidget {
  const _TerminalCard({required this.message, required this.onStop});

  final String message;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.phonelink_off, size: 48, color: RepTheme.muted),
            const SizedBox(height: 20),
            Semantics(
              liveRegion: true,
              child: Text(
                message,
                key: const ValueKey('unsupported-card'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 24),
            RepActionButton(label: '돌아가기', symbol: '←', onPressed: onStop),
          ],
        ),
      ),
    ),
  );
}

/// The recoverable-error card WITH a retry affordance (stop returns to
/// settings where the user can start again). Distinct from [_TerminalCard].
class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onStop});

  final String message;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Color(0xFFFFA59A)),
            const SizedBox(height: 20),
            Semantics(
              liveRegion: true,
              child: Text(
                message,
                key: const ValueKey('error-card'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 24),
            RepActionButton(label: '다시 시도', symbol: '↻', onPressed: onStop),
          ],
        ),
      ),
    ),
  );
}

/// One unified phase presentation reused by reminder, countdown, the active
/// phases and the paused state. Keeps the numeric focal point, tabular figures
/// and large-text handling identical across phases.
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
    this.ringInitialProgress = 0,
    this.beat,
    this.body,
  });

  final double width;
  final String? dotAsset;
  final String label;
  final Color labelColor;
  final String value;
  final String semanticsLabel;
  final String unit;
  final String helper;
  // When false, the number + unit block is omitted entirely (reminder phase).
  final bool showNumber;
  // Progress ring config (active phases only). countdown/reminder omit it.
  final bool showRing;
  final bool ringActive;
  // Flip the arc gradient color order to visually distinguish the
  // returnMovement phase from the active phase. Harmlessly false elsewhere.
  final bool ringReversed;
  final String ringPhaseKey;
  final Duration ringDuration;
  final double ringInitialProgress;
  // Native's current beat within the phase; null hides the indicator.
  final ({int current, int total})? beat;
  // Optional content between the label and helper when [showNumber] is false
  // (the reminder's current cue). Null keeps the plain spacing.
  final Widget? body;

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
          // affecting legibility. countdown/reminder omit it entirely.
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
                  initialProgress: ringInitialProgress,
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
          ] else if (body case final body?) ...[
            const SizedBox(height: 28),
            body,
            const SizedBox(height: 20),
          ] else
            const SizedBox(height: 28),
          if (beat case final beat?) ...[
            Semantics(
              label: '${beat.total}박 중 ${beat.current}박째',
              excludeSemantics: true,
              child: Text(
                '${beat.current} / ${beat.total}박',
                key: const ValueKey('beat-indicator'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: RepTheme.muted,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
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

/// Thin circular progress ring wrapping the phase number for the active
/// phases. Owns its own [AnimationController] so the session screen can stay
/// stateless. Restarts from [initialProgress] whenever a new active [phaseKey] arrives and
/// shows only the track while inactive (countdown, pause, reminder).
class _PhaseProgressRing extends StatefulWidget {
  const _PhaseProgressRing({
    required this.active,
    required this.phaseKey,
    required this.duration,
    this.reversed = false,
    this.initialProgress = 0,
  });

  final bool active;
  // Draw the arc gradient in reversed color order for the returnMovement phase.
  final bool reversed;
  final String phaseKey;
  final Duration duration;
  // 0..1 start point (mid-phase after a foreground resync).
  final double initialProgress;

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
        ..forward(from: widget.initialProgress);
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
        ..forward(from: widget.initialProgress);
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
/// bright→deep lime along the progress head for the active phase; [reversed]
/// (the returnMovement phase) swaps the start/end colors so the flow runs
/// deep→bright.
class _RingPainter extends CustomPainter {
  const _RingPainter({required this.progress, this.reversed = false});

  final double progress;
  // When true (returnMovement phase), the arc gradient's start/end colors are
  // swapped so the flow direction reverses relative to the active phase. Same
  // two lime-family colors, order only.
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
