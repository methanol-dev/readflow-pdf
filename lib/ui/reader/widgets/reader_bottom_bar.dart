import 'package:flutter/material.dart';
import '../../../models/reader_settings.dart';
import '../../../services/settings_service.dart';
import '../sheets/theme_sheet.dart';
import '../sheets/typography_sheet.dart';

class ReaderBottomBar extends StatelessWidget {
  final int currentPage;
  final int pageCount;
  final ReaderSettings settings;
  final VoidCallback onToggleViewMode;

  const ReaderBottomBar({
    super.key,
    required this.currentPage,
    required this.pageCount,
    required this.settings,
    required this.onToggleViewMode,
  });

  void _showSheet(BuildContext context, Widget sheet) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => sheet,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final safePageCount = pageCount > 0 ? pageCount : 1;
    final safePage = currentPage.clamp(0, safePageCount - 1);
    final percent = ((safePage + 1) * 100 ~/ safePageCount).clamp(0, 100);
    final isReflow = settings.viewMode == ViewMode.reflow;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface.withValues(alpha: 0.98),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 12,
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Trang ${safePage + 1} / $safePageCount',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: colorScheme.primary,
                    ),
                  ),
                  Text(
                    '$percent%',
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton.filledTonal(
                    icon: const Icon(Icons.format_size_rounded),
                    onPressed: isReflow
                        ? () => _showSheet(context, const TypographyBottomSheet())
                        : null,
                    tooltip: isReflow
                        ? 'Cỡ chữ & Font'
                        : 'Chỉ dùng ở chế độ đọc chữ (Reflow)',
                  ),
                  IconButton.filledTonal(
                    icon: const Icon(Icons.color_lens_rounded),
                    onPressed: isReflow
                        ? () => _showSheet(context, const ThemeBottomSheet())
                        : null,
                    tooltip: isReflow
                        ? 'Màu nền & Theme'
                        : 'Chỉ dùng ở chế độ đọc chữ (Reflow)',
                  ),
                  IconButton.filledTonal(
                    icon: const Icon(Icons.layers_rounded),
                    onPressed: onToggleViewMode,
                    tooltip: 'Đổi chế độ xem',
                  ),
                  IconButton.filledTonal(
                    icon: Icon(
                      settings.isContinuousScroll
                          ? Icons.swap_vert_rounded
                          : Icons.swap_horiz_rounded,
                    ),
                    onPressed: isReflow
                        ? () {
                            SettingsService.instance.update(
                              settings.copyWith(
                                isContinuousScroll: !settings.isContinuousScroll,
                              ),
                            );
                          }
                        : null,
                    tooltip: !isReflow
                        ? 'Chỉ dùng ở chế độ đọc chữ (Reflow)'
                        : (settings.isContinuousScroll
                            ? 'Đang cuộn dọc'
                            : 'Đang lật trang'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
