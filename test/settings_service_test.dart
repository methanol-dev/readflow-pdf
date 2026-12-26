import 'package:flutter_test/flutter_test.dart';
import 'package:readflow/models/reader_settings.dart';
import 'package:readflow/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SettingsService.instance.resetForTesting();
  });

  group('ReaderSettings equality & hashCode', () {
    test('equal settings instances compare equal with identical hashCode', () {
      const a = ReaderSettings(
        fontSize: 20.0,
        lineHeightMultiplier: 1.8,
        fontFamily: FontFamilyType.serif,
        isJustified: false,
        horizontalPadding: 24,
        isContinuousScroll: true,
        viewMode: ViewMode.originalPage,
        themePreset: ReaderThemePreset.custom,
        customBgColorHex: 0xFF112233,
        customTextColorHex: 0xFFEEDDCC,
      );
      const b = ReaderSettings(
        fontSize: 20.0,
        lineHeightMultiplier: 1.8,
        fontFamily: FontFamilyType.serif,
        isJustified: false,
        horizontalPadding: 24,
        isContinuousScroll: true,
        viewMode: ViewMode.originalPage,
        themePreset: ReaderThemePreset.custom,
        customBgColorHex: 0xFF112233,
        customTextColorHex: 0xFFEEDDCC,
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(b.copyWith(fontSize: 21.0))));
      expect(a, isNot(equals(b.copyWith(themePreset: ReaderThemePreset.sepia))));
    });
  });

  group('SettingsService.sanitize', () {
    test('clamps numeric bounds, guards non-finite doubles, masks alpha', () {
      const raw = ReaderSettings(
        fontSize: 999.0,
        lineHeightMultiplier: 0.2,
        horizontalPadding: -10,
        customBgColorHex: 0x00123456,
        customTextColorHex: 0x10ABCDEF,
      );
      final clean = SettingsService.sanitize(raw);
      expect(clean.fontSize, SettingsService.maxFontSize);
      expect(clean.lineHeightMultiplier, SettingsService.minLineHeight);
      expect(clean.horizontalPadding, SettingsService.minHorizontalPadding);
      expect(clean.customBgColorHex, 0xFF123456);
      expect(clean.customTextColorHex, 0xFFABCDEF);

      final nonFinite = SettingsService.sanitize(const ReaderSettings(
        fontSize: double.nan,
        lineHeightMultiplier: double.infinity,
        horizontalPadding: 999,
      ));
      expect(nonFinite.fontSize, 18.0);
      expect(nonFinite.lineHeightMultiplier, 1.7);
      expect(nonFinite.horizontalPadding, SettingsService.maxHorizontalPadding);
    });
  });

  group('SettingsService.init with corrupt & out-of-range SharedPreferences', () {
    test('recovers safely from mismatched types and out-of-bounds values', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'fontSize': 'corrupt-string',
        'lineHeight': true,
        'fontFamily': 999,
        'isJustified': 'not-a-bool',
        'horizontalPadding': -50,
        'isContinuousScroll': 123,
        'viewMode': -7,
        'themePreset': 42,
        'customBgColor': 0x00FFFFFF,
        'customTextColor': 'bad-color',
      });

      await SettingsService.instance.init();
      final s = SettingsService.instance.settings.value;

      expect(s.fontSize, 18.0);
      expect(s.lineHeightMultiplier, 1.7);
      expect(s.fontFamily, FontFamilyType.values.last);
      expect(s.isJustified, isTrue);
      expect(s.horizontalPadding, SettingsService.minHorizontalPadding);
      expect(s.isContinuousScroll, isFalse);
      expect(s.viewMode, ViewMode.values.first);
      expect(s.themePreset, ReaderThemePreset.values.last);
      expect(s.customBgColorHex, 0xFFFFFFFF);
      expect(s.customTextColorHex, 0xFF5F4B32);
    });

    test('clamps valid numeric preferences exceeding allowed ranges', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'fontSize': 120.0,
        'lineHeight': 10.0,
        'horizontalPadding': 200,
      });

      await SettingsService.instance.init();
      final s = SettingsService.instance.settings.value;

      expect(s.fontSize, SettingsService.maxFontSize);
      expect(s.lineHeightMultiplier, SettingsService.maxLineHeight);
      expect(s.horizontalPadding, SettingsService.maxHorizontalPadding);
    });
  });

  group('SettingsService.update serialization', () {
    test('rapid concurrent updates persist the final sanitized value in order', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await SettingsService.instance.init();

      final base = SettingsService.instance.settings.value;
      final futures = <Future<void>>[
        SettingsService.instance.update(base.copyWith(fontSize: 16.0)),
        SettingsService.instance.update(base.copyWith(fontSize: 20.0)),
        SettingsService.instance.update(base.copyWith(fontSize: 24.0)),
        SettingsService.instance.update(
          base.copyWith(
            fontSize: 50.0, // clamped to 36.0
            themePreset: ReaderThemePreset.darkNight,
          ),
        ),
      ];
      await Future.wait(futures);

      expect(
        SettingsService.instance.settings.value.fontSize,
        SettingsService.maxFontSize,
      );

      // Re-init from the same mock SharedPreferences store to confirm disk state.
      SettingsService.instance.resetForTesting();
      await SettingsService.instance.init();
      final reloaded = SettingsService.instance.settings.value;
      expect(reloaded.fontSize, SettingsService.maxFontSize);
      expect(reloaded.themePreset, ReaderThemePreset.darkNight);
    });
  });
}
