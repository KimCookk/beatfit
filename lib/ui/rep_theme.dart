import 'package:flutter/material.dart';

/// Shared tokens from the Rep Breath Figma frames (16:3–16:95).
abstract final class RepTheme {
  static const background = Color(0xFF0E100F);
  static const panel = Color(0xFF1B1E1D);
  static const border = Color(0xFF303431);
  static const selected = Color(0xFF343934);
  static const foreground = Color(0xFFF4F5F2);
  static const muted = Color(0xFF949A95);
  static const accent = Color(0xFFC7F24B);
  static const onAccent = Color(0xFF10120F);
  // 링 진행 그라데이션 — 라임 형광 패밀리(accent 0xFFC7F24B 계열). 호 시작(아주 밝은 형광 톤).
  static const ringGradientStart = Color(0xFFEDFFB0);
  // 링 진행 그라데이션 — 라임 형광 패밀리. 호 끝(짙은 올리브 톤)으로 흐르며 진행 표현. 대비 강화.
  static const ringGradientEnd = Color(0xFF5E7D12);
  // 미채운 링 트랙: 다크 배경(0xFF0E100F) 위 은은한 낮은 대비색
  static const ringTrack = Color(0x33FFFFFF);
  // 코어 호(arc) 두께(pt) — 두꺼운 라운드 스트로크
  static const ringStrokeWidth = 16.0;
  // 링 지름(pt) — 큰 숫자 블록을 겹치지 않게 감싸는 그려지는 호의 시각 지름
  static const ringDiameter = 260.0;
  // 네온 글로우 색 — 라임 형광 톤(painter에서 알파 낮춰 적용)
  static const ringGlowColor = Color(0xFFD4FF66);
  // 글로우 블러 sigma(pt) — MaskFilter.blur 의 번짐 세기
  static const ringGlowSigma = 9.0;
  // 글로우 스트로크 두께(pt) — 코어보다 약간 두껍게 해 빛 번짐처럼
  static const ringGlowStrokeWidth = 22.0;
  // 글로우 여유 패딩(pt) — 호스트 박스 확장 + 반경 인셋으로 헤일로 잘림 방지
  static const ringGlowPadding = 18.0;
  // 가운데 원반 방사형 그라데이션 중심색 — panel 보다 살짝 밝게(볼록한 보울 느낌)
  static const ringDiscColorCenter = Color(0xFF24292A);
  // 가운데 원반 방사형 그라데이션 테두리색 — background 보다 어둡게(깊이감)
  static const ringDiscColorEdge = Color(0xFF07090A);
  // 원반 가장자리 하이라이트 링 색 — 낮은 알파의 은은한 밝은 테두리(솟은 입술)
  static const ringDiscHighlight = Color(0x26FFFFFF);
  // 트랙 아래 홈(groove) 그림자 스트로크 — 트랙이 살짝 파여 보이게
  static const ringGrooveColor = Color(0x1A000000);

  static ThemeData get data => ThemeData(
    useMaterial3: true,
    fontFamily: 'Inter',
    brightness: Brightness.dark,
    scaffoldBackgroundColor: background,
    colorScheme: const ColorScheme.dark(
      primary: accent,
      onPrimary: onAccent,
      secondary: accent,
      surface: background,
      onSurface: foreground,
      outline: border,
      error: Color(0xFFFFA59A),
    ),
    textTheme: ThemeData.dark().textTheme.apply(
      fontFamily: 'Inter',
      bodyColor: foreground,
      displayColor: foreground,
    ),
    dividerTheme: const DividerThemeData(color: border, thickness: 1, space: 1),
  );
}

class RepActionButton extends StatelessWidget {
  const RepActionButton({
    required this.label,
    required this.onPressed,
    this.symbol,
    this.primary = false,
    this.height = 66,
    super.key,
  });

  final String label;
  final String? symbol;
  final VoidCallback? onPressed;
  final bool primary;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: primary ? RepTheme.accent : RepTheme.panel,
        foregroundColor: primary ? RepTheme.onAccent : RepTheme.foreground,
        disabledBackgroundColor: primary
            ? RepTheme.accent.withValues(alpha: 0.4)
            : RepTheme.panel,
        disabledForegroundColor: RepTheme.muted,
        minimumSize: Size(0, height),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(19)),
        side: primary
            ? BorderSide.none
            : const BorderSide(color: RepTheme.border),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (symbol != null) ...[
            ExcludeSemantics(child: Text(symbol!)),
            const SizedBox(width: 10),
          ],
          Flexible(child: Text(label, textAlign: TextAlign.center)),
        ],
      ),
    ),
  );
}
