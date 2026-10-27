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
  // 링 진행 그라데이션 — 라임 형광 패밀리(accent 0xFFC7F24B 계열). 호 시작(밝은 톤).
  static const ringGradientStart = Color(0xFFDFFF7A);
  // 링 진행 그라데이션 — 라임 형광 패밀리. 호 끝(짙은 톤)으로 흐르며 진행 표현.
  static const ringGradientEnd = Color(0xFFA6CC2E);
  // 미채운 링 트랙: 다크 배경(0xFF0E100F) 위 은은한 낮은 대비색
  static const ringTrack = Color(0x33FFFFFF);
  // 링 두께(pt)
  static const ringStrokeWidth = 5.0;
  // 링 지름(pt) — 큰 숫자 블록을 겹치지 않게 감싸는 고정 크기
  static const ringDiameter = 260.0;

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
