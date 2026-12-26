import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../models/book.dart';
import '../../services/database_helper.dart';
import '../../services/pdf_service.dart';
import '../reader/reader_screen.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  List<Book> _books = [];
  bool _isLoading = true;
  bool _isImporting = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _loadBooks();
  }

  // The spinner is only shown for the first load; later refreshes swap the
  // list in place.
  Future<void> _loadBooks() async {
    try {
      final books = await DatabaseHelper.instance.getBooks();
      if (mounted) {
        setState(() {
          _books = books;
          _isLoading = false;
          _loadError = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _loadError = 'Không thể tải danh sách thư viện. Vui lòng thử lại.';
        });
      }
    }
  }

  Future<void> _deleteFileQuietly(String? path) async {
    if (path == null) return;
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  Future<Directory> _booksDirectory() async {
    final docsDir = await getApplicationDocumentsDirectory();
    final booksDir = Directory(p.join(docsDir.path, 'books'));
    if (!await booksDir.exists()) {
      await booksDir.create(recursive: true);
    }
    return booksDir;
  }

  Future<Book?> _findExistingBook({
    required String title,
    required int sizeBytes,
  }) async {
    for (final book in _books) {
      if (book.title == title &&
          book.fileSizeBytes == sizeBytes &&
          await File(book.filePath).exists()) {
        return book;
      }
    }
    return null;
  }

  Future<void> _pickAndOpenPdf() async {
    if (_isImporting) return;
    String? copiedDestPath;
    var savedToDb = false;

    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );

      if (files.isEmpty) {
        return;
      }

      if (mounted) setState(() => _isImporting = true);

      final picked = files.first;
      final sourcePath = picked.path;
      final rawName = picked.name;
      final title = rawName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
      final booksDir = await _booksDirectory();
      final safeBase = rawName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final destPath = p.join(
        booksDir.path,
        '${DateTime.now().millisecondsSinceEpoch}_$safeBase',
      );

      final int sizeBytes;
      if (sourcePath != null) {
        final sourceFile = File(sourcePath);
        if (!await sourceFile.exists()) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Không thể tìm thấy file PDF đã chọn')),
            );
          }
          return;
        }
        sizeBytes = await sourceFile.length();
        final existingBook = await _findExistingBook(
          title: title,
          sizeBytes: sizeBytes,
        );
        if (existingBook != null) {
          await _openReader(existingBook);
          return;
        }
        await sourceFile.copy(destPath);
        copiedDestPath = destPath;
      } else {
        // Fallback when the platform picker only provides a content stream/URI.
        copiedDestPath = destPath;
        final sink = File(destPath).openWrite();
        try {
          await sink.addStream(picked.readAsByteStream());
          await sink.flush();
        } finally {
          await sink.close();
        }
        sizeBytes = await File(destPath).length();
        final existingBook = await _findExistingBook(
          title: title,
          sizeBytes: sizeBytes,
        );
        if (existingBook != null) {
          await _deleteFileQuietly(copiedDestPath);
          copiedDestPath = null;
          await _openReader(existingBook);
          return;
        }
      }

      final pageCount = await PdfService.instance.getPageCount(destPath);
      if (pageCount <= 0) {
        await _deleteFileQuietly(copiedDestPath);
        copiedDestPath = null;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('File PDF bị lỗi hoặc không hợp lệ.')),
          );
        }
        return;
      }

      final newBook = Book(
        title: title,
        filePath: destPath,
        pageCount: pageCount,
        lastReadPage: 0,
        lastReadTime: DateTime.now().millisecondsSinceEpoch,
        fileSizeBytes: sizeBytes,
      );

      final id = await DatabaseHelper.instance.insertBook(newBook);
      savedToDb = true;
      final savedBook = newBook.copyWith(id: id);

      await _loadBooks();
      await _openReader(savedBook);
    } catch (e) {
      if (!savedToDb) {
        await _deleteFileQuietly(copiedDestPath);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi khi mở file: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isImporting = false);
    }
  }

  Future<void> _openReader(Book book) async {
    if (!mounted) return;
    if (!await File(book.filePath).exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Không tìm thấy file PDF của sách này trên thiết bị.'),
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    if (_isImporting) setState(() => _isImporting = false);
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ReaderScreen(book: book)),
    );
    _loadBooks();
  }

  void _confirmDelete(Book book) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xác nhận xóa'),
        content: Text('Bạn có chắc chắn muốn xóa "${book.title}" khỏi thư viện?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              if (book.id != null) {
                try {
                  await DatabaseHelper.instance.deleteBook(book.id!);
                  await PdfService.instance.evictBook(
                    book.id!,
                    filePath: book.filePath,
                  );
                  // Delete our managed copy if it lives inside app books storage.
                  try {
                    final booksDir = await _booksDirectory();
                    if (p.isWithin(booksDir.path, book.filePath)) {
                      await _deleteFileQuietly(book.filePath);
                    }
                  } catch (_) {}
                  await _loadBooks();
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Không thể xóa sách: $e')),
                    );
                  }
                }
              }
            },
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'ReadFlow',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
            ),
            Text(
              'Đọc truyện & Sách nói PDF Đa nền tảng',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null && _books.isEmpty
              ? _buildErrorState()
              : _books.isEmpty
                  ? _buildEmptyState()
                  : _buildBookList(),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _isImporting ? null : _pickAndOpenPdf,
        icon: _isImporting
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.add_rounded),
        label: Text(_isImporting ? 'Đang mở...' : 'Mở file PDF'),
      ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 64,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 16),
            Text(
              _loadError ?? 'Không thể tải danh sách thư viện.',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: () {
                setState(() {
                  _isLoading = true;
                  _loadError = null;
                });
                _loadBooks();
              },
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Thử lại'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.auto_stories_rounded,
              size: 80,
              color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 20),
            const Text(
              'Thư viện của bạn đang trống',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'Nhấn nút "Mở file PDF" bên dưới để chọn sách từ điện thoại và bắt đầu trải nghiệm đọc thông minh hoặc nghe sách nói.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBookList() {
    return ListView.builder(
      padding: const EdgeInsets.only(left: 16, right: 16, top: 12, bottom: 90),
      itemCount: _books.length,
      itemBuilder: (context, index) {
        final book = _books[index];
        final pageCount = book.pageCount > 0 ? book.pageCount : 1;
        final safeLastReadPage = book.lastReadPage.clamp(0, pageCount - 1);
        final progress = ((safeLastReadPage + 1) / pageCount).clamp(0.0, 1.0);
        final percent = ((safeLastReadPage + 1) * 100 / pageCount).clamp(0, 100).toInt();

        return Card(
          elevation: 2,
          margin: const EdgeInsets.only(bottom: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: InkWell(
            onTap: () => _openReader(book),
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  // Book icon / badge
                  Container(
                    width: 50,
                    height: 64,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.menu_book_rounded,
                      size: 28,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 14),
                  // Book details
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          book.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Đang đọc trang ${safeLastReadPage + 1} / $pageCount',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, color: Colors.grey),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '$percent%',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: progress,
                          borderRadius: BorderRadius.circular(4),
                          minHeight: 4,
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (val) {
                      if (val == 'delete') {
                        _confirmDelete(book);
                      }
                    },
                    itemBuilder: (ctx) => [
                      const PopupMenuItem(
                        value: 'delete',
                        child: Row(
                          children: [
                            Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 20),
                            SizedBox(width: 8),
                            Text('Xóa khỏi thư viện', style: TextStyle(color: Colors.redAccent)),
                          ],
                        ),
                      ),
                    ],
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
