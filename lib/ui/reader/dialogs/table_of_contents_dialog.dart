import 'dart:async';
import 'package:flutter/material.dart';
import '../../../models/bookmark.dart';
import '../../../models/outline_item.dart';

class TableOfContentsDialog extends StatefulWidget {
  final List<OutlineItem> outline;
  final List<Bookmark> bookmarks;
  final int currentPage;
  final int totalPages;
  final ValueChanged<int> onSelectPage;
  final FutureOr<void> Function(int) onDeleteBookmark;

  const TableOfContentsDialog({
    super.key,
    required this.outline,
    required this.bookmarks,
    required this.currentPage,
    required this.totalPages,
    required this.onSelectPage,
    required this.onDeleteBookmark,
  });

  @override
  State<TableOfContentsDialog> createState() => _TableOfContentsDialogState();
}

class _TableOfContentsDialogState extends State<TableOfContentsDialog> {
  late List<Bookmark> _bookmarks;

  @override
  void initState() {
    super.initState();
    _bookmarks = List<Bookmark>.from(widget.bookmarks);
  }

  @override
  void didUpdateWidget(TableOfContentsDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.bookmarks != oldWidget.bookmarks) {
      _bookmarks = List<Bookmark>.from(widget.bookmarks);
    }
  }

  Future<void> _handleDeleteBookmark(int id) async {
    setState(() {
      _bookmarks.removeWhere((b) => b.id == id);
    });
    await widget.onDeleteBookmark(id);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final dialogHeight = (screenHeight * 0.72).clamp(240.0, 480.0);
    final safeTotalPages = widget.totalPages > 0 ? widget.totalPages : 1;

    return DefaultTabController(
      length: 2,
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 440,
            maxHeight: dialogHeight,
          ),
          child: SizedBox(
            width: double.maxFinite,
            height: dialogHeight,
            child: Column(
              children: [
                const TabBar(
                  tabs: [
                    Tab(icon: Icon(Icons.list_alt_rounded), text: 'Mục lục'),
                    Tab(icon: Icon(Icons.bookmarks_rounded), text: 'Đánh dấu'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      // Tab 1: Outline
                      widget.outline.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  'File PDF này không có mục lục tích hợp sẵn.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            )
                          : ListView.separated(
                              itemCount: widget.outline.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1),
                              itemBuilder: (context, index) {
                                final item = widget.outline[index];
                                final title = item.title;
                                final pageIdx = item.pageIndex;
                                final isCurrent = pageIdx == widget.currentPage;

                                return ListTile(
                                  leading: Container(
                                    constraints: const BoxConstraints(
                                      minWidth: 32,
                                      minHeight: 28,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isCurrent
                                          ? colorScheme.primary
                                          : colorScheme.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Center(
                                      widthFactor: 1,
                                      child: Text(
                                        '${pageIdx + 1}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: isCurrent
                                              ? colorScheme.onPrimary
                                              : colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ),
                                  title: Text(
                                    title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: isCurrent
                                          ? FontWeight.bold
                                          : FontWeight.normal,
                                      color: isCurrent
                                          ? colorScheme.primary
                                          : null,
                                    ),
                                  ),
                                  onTap: () {
                                    Navigator.pop(context);
                                    widget.onSelectPage(pageIdx);
                                  },
                                );
                              },
                            ),

                      // Tab 2: Bookmarks
                      _bookmarks.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  'Chưa có trang nào được đánh dấu.\n(Bấm biểu tượng Bookmark ở góc trên để lưu trang)',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            )
                          : ListView.separated(
                              itemCount: _bookmarks.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1),
                              itemBuilder: (context, index) {
                                final bm = _bookmarks[index];
                                return ListTile(
                                  leading: Icon(
                                    Icons.bookmark_rounded,
                                    color: colorScheme.primary,
                                  ),
                                  title: Text(
                                    bm.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    'Trang ${bm.pageIndex + 1} / $safeTotalPages',
                                  ),
                                  trailing: IconButton(
                                    icon: Icon(
                                      Icons.delete_outline_rounded,
                                      color: colorScheme.error,
                                    ),
                                    tooltip: 'Xóa đánh dấu',
                                    onPressed: bm.id == null
                                        ? null
                                        : () => _handleDeleteBookmark(bm.id!),
                                  ),
                                  onTap: () {
                                    Navigator.pop(context);
                                    widget.onSelectPage(bm.pageIndex);
                                  },
                                );
                              },
                            ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Đóng'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
