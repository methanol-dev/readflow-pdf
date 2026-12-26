import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/reader_settings.dart';

class SettingsService {
  static final SettingsService instance = SettingsService._init();
  final ValueNotifier<ReaderSettings> settings =
      ValueNotifier(const ReaderSettings());

  static const double minFontSize = 12.0;
  static const double maxFontSize = 36.0;
  static const double minLineHeight = 1.0;
  static const double maxLineHeight = 3.0;
  static const int minHorizontalPadding = 0;
  static const int maxHorizontalPadding = 48;

  static const _keyFontSize = 'fontSize';
  static const _keyLineHeight = 'lineHeight';
  static const _keyFontFamily = 'fontFamily';
  static const _keyJustified = 'isJustified';
  static const _keyPadding = 'horizontalPadding';
  static const _keyContinuous = 'isContinuousScroll';
  static const _keyViewMode = 'viewMode';
  static const _keyThemePreset = 'themePreset';
  static const _keyCustomBg = 'customBgColor';
  static const _keyCustomText = 'customTextColor';

  SharedPreferences? _prefs;
  ReaderSettings _lastPersisted = const ReaderSettings();
  Future<void>? _writeLoop;
  bool _hasPendingWrite = false;

  SettingsService._init();

  /// Clamps numeric fields and masks custom colors to opaque ARGB.
  static ReaderSettings sanitize(ReaderSettings raw) {
    const defaults = ReaderSettings();
    final fontSize = raw.fontSize.isFinite
        ? raw.fontSize.clamp(minFontSize, maxFontSize).toDouble()
        : defaults.fontSize;
    final lineHeight = raw.lineHeightMultiplier.isFinite
        ? raw.lineHeightMultiplier.clamp(minLineHeight, maxLineHeight).toDouble()
        : defaults.lineHeightMultiplier;
    final horizontalPadding =
        raw.horizontalPadding.clamp(minHorizontalPadding, maxHorizontalPadding);
    final customBg = (raw.customBgColorHex | 0xFF000000) & 0xFFFFFFFF;
    final customText = (raw.customTextColorHex | 0xFF000000) & 0xFFFFFFFF;

    return ReaderSettings(
      fontSize: fontSize,
      lineHeightMultiplier: lineHeight,
      fontFamily: raw.fontFamily,
      isJustified: raw.isJustified,
      horizontalPadding: horizontalPadding,
      isContinuousScroll: raw.isContinuousScroll,
      viewMode: raw.viewMode,
      themePreset: raw.themePreset,
      customBgColorHex: customBg,
      customTextColorHex: customText,
    );
  }

  Future<void> init() async {
    const defaults = ReaderSettings();
    try {
      final prefs = await SharedPreferences.getInstance();
      _prefs = prefs;

      final fontSize = _readDouble(prefs, _keyFontSize, defaults.fontSize);
      final lineHeight =
          _readDouble(prefs, _keyLineHeight, defaults.lineHeightMultiplier);
      final fontFamilyIndex =
          _readInt(prefs, _keyFontFamily, defaults.fontFamily.index);
      final isJustified =
          _readBool(prefs, _keyJustified, defaults.isJustified);
      final padding =
          _readInt(prefs, _keyPadding, defaults.horizontalPadding);
      final isContinuous =
          _readBool(prefs, _keyContinuous, defaults.isContinuousScroll);
      final viewModeIndex =
          _readInt(prefs, _keyViewMode, defaults.viewMode.index);
      final themePresetIndex =
          _readInt(prefs, _keyThemePreset, defaults.themePreset.index);
      final customBg =
          _readInt(prefs, _keyCustomBg, defaults.customBgColorHex);
      final customText =
          _readInt(prefs, _keyCustomText, defaults.customTextColorHex);

      final loaded = sanitize(ReaderSettings(
        fontSize: fontSize,
        lineHeightMultiplier: lineHeight,
        fontFamily: FontFamilyType.values[
            fontFamilyIndex.clamp(0, FontFamilyType.values.length - 1)],
        isJustified: isJustified,
        horizontalPadding: padding,
        isContinuousScroll: isContinuous,
        viewMode:
            ViewMode.values[viewModeIndex.clamp(0, ViewMode.values.length - 1)],
        themePreset: ReaderThemePreset.values[
            themePresetIndex.clamp(0, ReaderThemePreset.values.length - 1)],
        customBgColorHex: customBg,
        customTextColorHex: customText,
      ));

      settings.value = loaded;
      _lastPersisted = loaded;
    } catch (_) {
      settings.value = defaults;
      _lastPersisted = defaults;
    }
  }

  /// Applies [next] (sanitized) and persists changed fields in a serialized
  /// latest-wins loop so rapid updates cannot commit out of order.
  Future<void> update(ReaderSettings next) {
    final sanitized = sanitize(next);
    settings.value = sanitized;
    _hasPendingWrite = true;
    return _writeLoop ??= _drainWrites().whenComplete(() {
      _writeLoop = null;
    });
  }

  Future<void> _drainWrites() async {
    while (_hasPendingWrite) {
      _hasPendingWrite = false;
      final target = settings.value;
      final prev = _lastPersisted;
      if (target == prev) continue;

      try {
        final prefs = _prefs ??= await SharedPreferences.getInstance();
        if (prev.fontSize != target.fontSize) {
          await prefs.setDouble(_keyFontSize, target.fontSize);
        }
        if (prev.lineHeightMultiplier != target.lineHeightMultiplier) {
          await prefs.setDouble(_keyLineHeight, target.lineHeightMultiplier);
        }
        if (prev.fontFamily != target.fontFamily) {
          await prefs.setInt(_keyFontFamily, target.fontFamily.index);
        }
        if (prev.isJustified != target.isJustified) {
          await prefs.setBool(_keyJustified, target.isJustified);
        }
        if (prev.horizontalPadding != target.horizontalPadding) {
          await prefs.setInt(_keyPadding, target.horizontalPadding);
        }
        if (prev.isContinuousScroll != target.isContinuousScroll) {
          await prefs.setBool(_keyContinuous, target.isContinuousScroll);
        }
        if (prev.viewMode != target.viewMode) {
          await prefs.setInt(_keyViewMode, target.viewMode.index);
        }
        if (prev.themePreset != target.themePreset) {
          await prefs.setInt(_keyThemePreset, target.themePreset.index);
        }
        if (prev.customBgColorHex != target.customBgColorHex) {
          await prefs.setInt(_keyCustomBg, target.customBgColorHex);
        }
        if (prev.customTextColorHex != target.customTextColorHex) {
          await prefs.setInt(_keyCustomText, target.customTextColorHex);
        }
        _lastPersisted = target;
      } catch (_) {
        // Leave _lastPersisted unchanged so a subsequent update retries.
      }
    }
  }

  @visibleForTesting
  void resetForTesting() {
    _prefs = null;
    _writeLoop = null;
    _hasPendingWrite = false;
    const defaults = ReaderSettings();
    settings.value = defaults;
    _lastPersisted = defaults;
  }

  double _readDouble(SharedPreferences prefs, String key, double fallback) {
    try {
      final raw = prefs.get(key);
      if (raw is double) return raw;
      if (raw is int) return raw.toDouble();
      return fallback;
    } catch (_) {
      return fallback;
    }
  }

  int _readInt(SharedPreferences prefs, String key, int fallback) {
    try {
      final raw = prefs.get(key);
      if (raw is int) return raw;
      if (raw is double && raw.isFinite) return raw.round();
      return fallback;
    } catch (_) {
      return fallback;
    }
  }

  bool _readBool(SharedPreferences prefs, String key, bool fallback) {
    try {
      final raw = prefs.get(key);
      if (raw is bool) return raw;
      return fallback;
    } catch (_) {
      return fallback;
    }
  }
}
