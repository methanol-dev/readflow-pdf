import 'package:flutter/material.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import '../../../models/reader_settings.dart';
import '../../../services/settings_service.dart';

class ThemeBottomSheet extends StatelessWidget {
  const ThemeBottomSheet({super.key});

  // Display order of the fixed presets, with their labels.
  static const List<(ReaderThemePreset, String, String)> _presetLabels = [
    (ReaderThemePreset.sepia, 'Giấy vàng (Bảo vệ mắt)', 'Khuyên dùng khi đọc truyện lâu'),
    (ReaderThemePreset.classicWhite, 'Trắng tinh khôi', 'Độ tương phản cao, rõ nét'),
    (ReaderThemePreset.darkNight, 'Đêm tối dịu mắt', 'Giảm chói trong bóng tối'),
    (ReaderThemePreset.amoledBlack, 'Đen tuyền AMOLED', 'Tiết kiệm pin tối đa cho màn hình OLED'),
    (ReaderThemePreset.forestGreen, 'Xanh lá tươi mát', 'Thư giãn thị giác tự nhiên'),
  ];

  // Reader-friendly swatch palette including pure white, warm paper, and dark tones.
  static const List<Color> _customPalette = [
    Colors.white,
    Color(0xFFFBF0D9),
    Color(0xFFF5F5F5),
    Color(0xFFE8F5E9),
    Color(0xFFE3F2FD),
    Color(0xFFFFF8E1),
    Color(0xFFFCE4EC),
    Color(0xFFEEEEEE),
    Color(0xFF5F4B32),
    Color(0xFF1B5E20),
    Color(0xFF0D47A1),
    Color(0xFF4A148C),
    Color(0xFF880E4F),
    Color(0xFFBF360C),
    Color(0xFF424242),
    Color(0xFF263238),
    Color(0xFF1E1E1E),
    Color(0xFF121212),
    Color(0xFFD6D6D6),
    Colors.black,
  ];

  static double _contrastRatio(Color a, Color b) {
    final l1 = a.computeLuminance();
    final l2 = b.computeLuminance();
    final lighter = l1 > l2 ? l1 : l2;
    final darker = l1 > l2 ? l2 : l1;
    return (lighter + 0.05) / (darker + 0.05);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ValueListenableBuilder<ReaderSettings>(
      valueListenable: SettingsService.instance.settings,
      builder: (context, settings, _) {
        final isCustom = settings.themePreset == ReaderThemePreset.custom;

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Màu nền & Bảo vệ mắt',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 16),

                  for (final (preset, title, subtitle) in _presetLabels) ...[
                    _buildPresetItem(
                      context: context,
                      title: title,
                      subtitle: subtitle,
                      bgColor: preset.background!,
                      textColor: preset.text!,
                      isSelected: settings.themePreset == preset,
                      onTap: () {
                        SettingsService.instance.update(
                          SettingsService.instance.settings.value.copyWith(
                            themePreset: preset,
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                  ],
                  const SizedBox(height: 6),

                  // Tùy chỉnh màu tự do
                  OutlinedButton.icon(
                    onPressed: () => _openCustomColorDialog(context),
                    icon: Icon(
                      isCustom ? Icons.check_circle_rounded : Icons.colorize_rounded,
                    ),
                    label: Text(
                      isCustom
                          ? 'Đang dùng màu tùy chỉnh (Chỉnh sửa)'
                          : 'Tùy chỉnh màu nền & chữ riêng',
                    ),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      side: isCustom
                          ? BorderSide(color: theme.colorScheme.primary, width: 2)
                          : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPresetItem({
    required BuildContext context,
    required String title,
    required String subtitle,
    required Color bgColor,
    required Color textColor,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final primary = Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? primary : Colors.grey.withValues(alpha: 0.35),
            width: isSelected ? 2.5 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: textColor,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: textColor.withValues(alpha: 0.75),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            if (isSelected)
              Icon(
                Icons.check_circle_rounded,
                color: primary,
                size: 22,
              ),
          ],
        ),
      ),
    );
  }

  static Widget _wrapLayoutBuilder(
    BuildContext context,
    List<Color> colors,
    PickerItem child,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [for (final color in colors) child(color)],
    );
  }

  static Widget _swatchItemBuilder(
    Color color,
    bool isCurrentColor,
    void Function() changeColor,
  ) {
    final isDark =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark;
    return SizedBox(
      width: 38,
      height: 38,
      child: Material(
        color: color,
        shape: CircleBorder(
          side: BorderSide(
            color: isCurrentColor
                ? (isDark ? Colors.white : Colors.black)
                : Colors.grey.withValues(alpha: 0.45),
            width: isCurrentColor ? 2.5 : 1.0,
          ),
        ),
        child: InkWell(
          onTap: changeColor,
          customBorder: const CircleBorder(),
          child: isCurrentColor
              ? Icon(
                  Icons.check_rounded,
                  size: 20,
                  color: isDark ? Colors.white : Colors.black,
                )
              : null,
        ),
      ),
    );
  }

  void _openCustomColorDialog(BuildContext context) {
    final initial = SettingsService.instance.settings.value;
    var pickerBg = Color(initial.customBgColorHex);
    var pickerText = Color(initial.customTextColorHex);

    showDialog(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final contrast = _contrastRatio(pickerBg, pickerText);
          final isLowContrast = contrast < 3.0;
          final colorScheme = Theme.of(ctx).colorScheme;

          return AlertDialog(
            title: const Text('Chọn màu tùy chỉnh'),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Live sample preview
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: pickerBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: Colors.grey.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Text(
                        'Xem trước: Đọc sách dễ chịu với ReadFlow.',
                        style: TextStyle(
                          color: pickerText,
                          fontSize: 15,
                          height: 1.4,
                        ),
                      ),
                    ),
                    if (isLowContrast) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 18,
                            color: colorScheme.error,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Độ tương phản quá thấp (${contrast.toStringAsFixed(1)}:1). Hãy chọn màu chữ và nền khác nhau rõ hơn.',
                              style: TextStyle(
                                color: colorScheme.error,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 14),
                    const Text(
                      'Màu nền:',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    BlockPicker(
                      pickerColor: pickerBg,
                      availableColors: _customPalette,
                      layoutBuilder: _wrapLayoutBuilder,
                      itemBuilder: _swatchItemBuilder,
                      onColorChanged: (c) => setDialogState(() => pickerBg = c),
                    ),
                    const Divider(height: 24),
                    const Text(
                      'Màu chữ:',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    BlockPicker(
                      pickerColor: pickerText,
                      availableColors: _customPalette,
                      layoutBuilder: _wrapLayoutBuilder,
                      itemBuilder: _swatchItemBuilder,
                      onColorChanged: (c) => setDialogState(() => pickerText = c),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: const Text('Hủy'),
              ),
              FilledButton(
                onPressed: isLowContrast
                    ? null
                    : () {
                        final current = SettingsService.instance.settings.value;
                        SettingsService.instance.update(
                          current.copyWith(
                            themePreset: ReaderThemePreset.custom,
                            customBgColorHex: pickerBg.toARGB32(),
                            customTextColorHex: pickerText.toARGB32(),
                          ),
                        );
                        Navigator.pop(dialogCtx);
                      },
                child: const Text('Áp dụng'),
              ),
            ],
          );
        },
      ),
    );
  }
}
