import 'package:flutter/material.dart';

enum AppBgPreset {
  midnightGray, // 午夜灰（默认）
  pureBlack,    // 纯黑
  cleanWhite,   // 白色
}

class AppPalette {
  final AppBgPreset preset;
  final String label;
  final bool isLight;
  final Color scaffoldBg;
  final Color cardBg;
  final Color cardBg2;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color chartGrid;

  const AppPalette({
    required this.preset,
    required this.label,
    required this.isLight,
    required this.scaffoldBg,
    required this.cardBg,
    required this.cardBg2,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.chartGrid,
  });

  static const AppPalette midnightGray = AppPalette(
    preset: AppBgPreset.midnightGray,
    label: '午夜灰',
    isLight: false,
    scaffoldBg: Color(0xFF0B0E17),
    cardBg: Color(0xFF131722),
    cardBg2: Color(0xFF1C2233),
    border: Color(0xFF23293A),
    textPrimary: Color(0xFFE6EDF3),
    textSecondary: Color(0xFF8C96AD),
    chartGrid: Color(0xFF1E2433),
  );

  static const AppPalette pureBlack = AppPalette(
    preset: AppBgPreset.pureBlack,
    label: '纯黑',
    isLight: false,
    scaffoldBg: Color(0xFF000000),
    cardBg: Color(0xFF0A0A0C),
    cardBg2: Color(0xFF16161A),
    border: Color(0xFF222228),
    textPrimary: Color(0xFFF3F4F6),
    textSecondary: Color(0xFF9CA3AF),
    chartGrid: Color(0xFF18181D),
  );

  static const AppPalette cleanWhite = AppPalette(
    preset: AppBgPreset.cleanWhite,
    label: '白色',
    isLight: true,
    scaffoldBg: Color(0xFFF3F5F9),
    cardBg: Color(0xFFFFFFFF),
    cardBg2: Color(0xFFE9EEF5),
    border: Color(0xFFD5DCE6),
    textPrimary: Color(0xFF111827),
    textSecondary: Color(0xFF64748B),
    chartGrid: Color(0xFFE5EAF2),
  );

  static AppPalette of(AppBgPreset preset) {
    switch (preset) {
      case AppBgPreset.midnightGray:
        return midnightGray;
      case AppBgPreset.pureBlack:
        return pureBlack;
      case AppBgPreset.cleanWhite:
        return cleanWhite;
    }
  }
}
