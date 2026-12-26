import 'package:flutter/material.dart';
import '../../../models/reader_settings.dart';
import '../../../services/settings_service.dart';

class TypographyBottomSheet extends StatelessWidget {
  const TypographyBottomSheet({super.key});

  static const List<(FontFamilyType, String)> _fontLabels = [
    (FontFamilyType.system, 'Mặc định'),
    (FontFamilyType.serif, 'Có chân (Serif)'),
    (FontFamilyType.sansSerif, 'Không chân (Sans)'),
    (FontFamilyType.monospace, 'Đơn cách (Mono)'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ValueListenableBuilder<ReaderSettings>(
      valueListenable: SettingsService.instance.settings,
      builder: (context, settings, _) {
        final safeFontSize = settings.fontSize.clamp(12.0, 34.0);
        final safeLineHeight = settings.lineHeightMultiplier.clamp(1.2, 2.6);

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
                    'Cài đặt hiển thị & Font chữ',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 16),

                  // Cỡ chữ (Font Size)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Cỡ chữ'),
                      Text(
                        '${safeFontSize.toInt()} pt',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  Slider(
                    value: safeFontSize,
                    min: 12.0,
                    max: 34.0,
                    divisions: 22,
                    label: '${safeFontSize.toInt()}',
                    onChanged: (val) {
                      SettingsService.instance.update(settings.copyWith(fontSize: val));
                    },
                  ),

                  // Giãn dòng (Line Height)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Khoảng cách dòng'),
                      Text(
                        '${safeLineHeight.toStringAsFixed(1)}x',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  Slider(
                    value: safeLineHeight,
                    min: 1.2,
                    max: 2.6,
                    divisions: 14,
                    label: safeLineHeight.toStringAsFixed(1),
                    onChanged: (val) {
                      SettingsService.instance.update(settings.copyWith(lineHeightMultiplier: val));
                    },
                  ),

                  // Kiểu font chữ (Font Family)
                  const Text('Kiểu font chữ'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (family, label) in _fontLabels)
                        ChoiceChip(
                          label: Text(label),
                          selected: settings.fontFamily == family,
                          onSelected: (_) {
                            SettingsService.instance.update(settings.copyWith(fontFamily: family));
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Căn đều chữ & Lề
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Căn đều hai bên (Justify)'),
                    value: settings.isJustified,
                    onChanged: (val) {
                      SettingsService.instance.update(settings.copyWith(isJustified: val));
                    },
                  ),

                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Chế độ cuộn dọc liên tục'),
                    subtitle: const Text('Cuộn như trang báo thay vì lật từng trang'),
                    value: settings.isContinuousScroll,
                    onChanged: (val) {
                      SettingsService.instance.update(settings.copyWith(isContinuousScroll: val));
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
