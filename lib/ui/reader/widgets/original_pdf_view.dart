import 'dart:async';
import 'package:flutter/material.dart';
import 'package:pdfx/pdfx.dart' as px;

/// Renders the original PDF pages with pinch zoom.
///
/// Owns both the native [px.PdfDocument] and [px.PdfControllerPinch], opening
/// the document asynchronously with lifecycle guards and closing it on dispose.
/// [currentPage] is 0-based; pdfx page numbers are 1-based.
class OriginalPdfView extends StatefulWidget {
  final String filePath;
  final int currentPage;
  final ValueChanged<int> onPageChanged;

  const OriginalPdfView({
    super.key,
    required this.filePath,
    required this.currentPage,
    required this.onPageChanged,
  });

  @override
  State<OriginalPdfView> createState() => _OriginalPdfViewState();
}

class _OriginalPdfViewState extends State<OriginalPdfView> {
  px.PdfDocument? _document;
  px.PdfControllerPinch? _controller;
  bool _isLoading = true;
  String? _errorMessage;

  // Monotonic token to discard stale async openFile completions.
  int _loadGeneration = 0;

  // Monotonic token to coordinate programmatic page navigation.
  int _navGeneration = 0;

  // The 0-based page currently shown by the PDF view.
  late int _shownPage;

  // Queued 0-based page jump requested while the document or view was not ready.
  int? _pendingPage;

  // Non-null while a programmatic jump is settling, suppressing intermediate
  // onPageChanged callbacks.
  int? _programmaticTargetPage;

  @override
  void initState() {
    super.initState();
    _shownPage = widget.currentPage;
    unawaited(_openDocument(widget.filePath));
  }

  @override
  void didUpdateWidget(OriginalPdfView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.filePath != oldWidget.filePath) {
      _pendingPage = widget.currentPage;
      _resetAndOpen(widget.filePath);
      return;
    }

    if (widget.currentPage == _shownPage && _pendingPage == null) return;
    if (widget.currentPage == _pendingPage) return;

    unawaited(_navigateToPage(widget.currentPage));
  }

  void _resetAndOpen(String path) {
    final oldController = _controller;
    final oldDoc = _document;
    oldController?.loadingState.removeListener(_onLoadingStateChanged);

    _navGeneration++;
    _programmaticTargetPage = null;
    _controller = null;
    _document = null;
    _isLoading = true;
    _errorMessage = null;

    // Defer controller/document disposal until after PdfViewPinch unmounts.
    if (oldController != null || oldDoc != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        oldController?.dispose();
        if (oldDoc != null) {
          unawaited(oldDoc.close().catchError((Object _) {}));
        }
      });
    }

    unawaited(_openDocument(path));
  }

  Future<void> _openDocument(String path) async {
    final gen = ++_loadGeneration;
    try {
      final doc = await px.PdfDocument.openFile(path);
      if (!mounted || gen != _loadGeneration) {
        unawaited(doc.close().catchError((Object _) {}));
        return;
      }

      final safePageCount = doc.pagesCount > 0 ? doc.pagesCount : 1;
      final initialTarget = (_pendingPage ?? widget.currentPage).clamp(
        0,
        safePageCount - 1,
      );
      _pendingPage = null;
      _shownPage = initialTarget;

      final controller = px.PdfControllerPinch(
        document: Future<px.PdfDocument>.value(doc),
        initialPage: initialTarget + 1,
      );
      controller.loadingState.addListener(_onLoadingStateChanged);

      setState(() {
        _document = doc;
        _controller = controller;
        _isLoading = false;
        _errorMessage = null;
      });
    } catch (_) {
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Không thể mở trang gốc của file PDF này.';
      });
    }
  }

  void _onLoadingStateChanged() {
    final controller = _controller;
    if (!mounted || controller == null) return;
    if (controller.loadingState.value != px.PdfLoadingState.success) return;
    if (_pendingPage == null) return;

    // PdfViewPinch attaches its viewer state after the first layout pass and a
    // zero-delay timer, so flush any queued page jump right after that.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(Duration.zero, () {
        if (!mounted || _controller != controller) return;
        final pending = _pendingPage;
        if (pending != null) {
          _pendingPage = null;
          unawaited(_navigateToPage(pending));
        }
      });
    });
  }

  Future<void> _navigateToPage(int targetPage, {bool allowRetry = true}) async {
    final controller = _controller;
    final doc = _document;
    if (controller == null || doc == null) {
      _pendingPage = targetPage;
      return;
    }
    if (controller.loadingState.value != px.PdfLoadingState.success) {
      _pendingPage = targetPage;
      return;
    }

    final safePageCount = doc.pagesCount > 0 ? doc.pagesCount : 1;
    final clamped = targetPage.clamp(0, safePageCount - 1);
    if (clamped == _shownPage && _programmaticTargetPage == null) return;

    final navGen = ++_navGeneration;
    final isAdjacent = (clamped - _shownPage).abs() <= 1;
    _programmaticTargetPage = clamped;

    try {
      await controller.animateToPage(
        pageNumber: clamped + 1,
        duration: isAdjacent ? const Duration(milliseconds: 200) : Duration.zero,
        curve: Curves.easeInOut,
      );
      if (!mounted || _navGeneration != navGen) return;
      _shownPage = clamped;
    } catch (_) {
      if (!mounted || _navGeneration != navGen) return;
      if (allowRetry) {
        _pendingPage = clamped;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _controller != controller) return;
          final retry = _pendingPage;
          if (retry != null) {
            _pendingPage = null;
            unawaited(_navigateToPage(retry, allowRetry: false));
          }
        });
      }
    } finally {
      if (_navGeneration == navGen) {
        _programmaticTargetPage = null;
      }
    }
  }

  void _retry() {
    setState(() {
      _pendingPage = widget.currentPage;
      _resetAndOpen(widget.filePath);
    });
  }

  @override
  void dispose() {
    _loadGeneration++;
    _navGeneration++;
    _controller?.loadingState.removeListener(_onLoadingStateChanged);
    _controller?.dispose();
    _controller = null;
    final doc = _document;
    _document = null;
    if (doc != null) {
      unawaited(doc.close().catchError((Object _) {}));
    }
    super.dispose();
  }

  Widget _buildErrorState() {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.picture_as_pdf_outlined,
              size: 48,
              color: theme.colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(
              _errorMessage ?? 'Không thể hiển thị trang gốc của file PDF này.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: _retry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Thử lại'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    final controller = _controller;
    if (_errorMessage != null || controller == null) {
      return _buildErrorState();
    }

    return px.PdfViewPinch(
      key: ValueKey(controller),
      controller: controller,
      builders: px.PdfViewPinchBuilders<px.DefaultBuilderOptions>(
        options: const px.DefaultBuilderOptions(),
        documentLoaderBuilder: (_) =>
            const Center(child: CircularProgressIndicator()),
        errorBuilder: (_, _) => _buildErrorState(),
      ),
      onPageChanged: (page) {
        final pageIndex = page - 1;
        if (_programmaticTargetPage != null) {
          if (pageIndex == _programmaticTargetPage) {
            _shownPage = pageIndex;
          }
          return;
        }
        if (pageIndex == _shownPage) return;
        _shownPage = pageIndex;
        widget.onPageChanged(pageIndex);
      },
    );
  }
}
