import 'dart:async';
import 'package:flutter/material.dart';
import '../../models/book.dart';
import '../../models/bookmark.dart';
import '../../models/outline_item.dart';
import '../../models/pdf_page_content.dart';
import '../../models/reader_settings.dart';
import '../../services/database_helper.dart';
import '../../services/pdf_service.dart';
import '../../services/settings_service.dart';
import '../../services/tts_service.dart';
import '../common/tts_player_bar.dart';
import 'dialogs/table_of_contents_dialog.dart';
import 'widgets/original_pdf_view.dart';
import 'widgets/reader_bottom_bar.dart';
import 'widgets/reader_paragraph.dart';
import 'widgets/reader_top_bar.dart';

class ReaderScreen extends StatefulWidget {
  final Book book;

  const ReaderScreen({super.key, required this.book});

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen>
    with WidgetsBindingObserver {
  static const _controlsAnimation = Duration(milliseconds: 200);
  static const _continuousCenterKey = ValueKey('continuous-center');

  late int _currentPage;
  late int _continuousAnchorPage;
  late int _lastPersistedPage;
  int _continuousScrollEpoch = 0;
  bool _wasContinuousVisible = false;
  bool _controlsVisible = true;
  bool _isTogglingBookmark = false;
  int _programmaticScrollCount = 0;
  int? _lastFollowedTtsPage;
  String? _lastShownTtsError;

  final Map<int, PdfPageContent> _pages = {};
  final Set<int> _loadingPages = {};
  final Map<int, GlobalKey> _continuousPageKeys = {};
  List<Bookmark> _bookmarks = [];
  List<OutlineItem> _outline = [];

  final ScrollController _singlePageScrollController = ScrollController();
  final ScrollController _continuousScrollController = ScrollController();

  int get _bookId => widget.book.id ?? 0;
  int get _pageCount => widget.book.pageCount > 0 ? widget.book.pageCount : 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentPage = widget.book.lastReadPage.clamp(0, _pageCount - 1);
    _continuousAnchorPage = _currentPage;
    _lastPersistedPage = _currentPage;
    final initialSettings = SettingsService.instance.settings.value;
    _wasContinuousVisible =
        initialSettings.viewMode == ViewMode.reflow &&
        initialSettings.isContinuousScroll;

    _loadPage(_currentPage);
    _loadPage(_currentPage + 1);
    _loadBookmarksAndOutline();

    SettingsService.instance.settings.addListener(_onSettingsChanged);
    // Follow the page TTS is reading.
    TtsService.instance.state.addListener(_onTtsStateChanged);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SettingsService.instance.settings.removeListener(_onSettingsChanged);
    TtsService.instance.state.removeListener(_onTtsStateChanged);
    _persistCurrentPageIfDirty();
    // Stop TTS scoped to this book (even if cold-init is still in flight).
    unawaited(TtsService.instance.stop(bookId: widget.book.id));
    unawaited(PdfService.instance.releaseDocument(filePath: widget.book.filePath));
    _singlePageScrollController.dispose();
    _continuousScrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      // Flush unsaved continuous-scroll progress; keep TTS running for
      // background audiobook playback.
      _persistCurrentPageIfDirty();
    } else if (state == AppLifecycleState.detached) {
      _persistCurrentPageIfDirty();
      unawaited(TtsService.instance.stop(bookId: widget.book.id));
    }
  }

  void _persistCurrentPageIfDirty() {
    if (_bookId <= 0 || _currentPage == _lastPersistedPage) return;
    _lastPersistedPage = _currentPage;
    unawaited(
      DatabaseHelper.instance
          .updateProgress(_bookId, _currentPage)
          .catchError((Object _) => 0),
    );
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    final settings = SettingsService.instance.settings.value;
    final isContinuousVisible =
        settings.viewMode == ViewMode.reflow && settings.isContinuousScroll;
    if (isContinuousVisible && !_wasContinuousVisible) {
      setState(() {
        _continuousAnchorPage = _currentPage;
        _continuousScrollEpoch++;
        _continuousPageKeys.clear();
      });
    }
    _wasContinuousVisible = isContinuousVisible;
  }

  void _onTtsStateChanged() {
    if (!mounted) return;
    final tts = TtsService.instance.state.value;

    final err = tts.errorMessage;
    if (err != null && err.isNotEmpty) {
      if (err != _lastShownTtsError) {
        _lastShownTtsError = err;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(err)));
      }
    } else {
      _lastShownTtsError = null;
    }

    if (!tts.isActive || tts.bookId != widget.book.id) {
      _lastFollowedTtsPage = null;
      return;
    }

    if (tts.currentPage != _lastFollowedTtsPage) {
      _lastFollowedTtsPage = tts.currentPage;
      _lastPersistedPage = tts.currentPage;
      if (tts.currentPage != _currentPage) {
        // TtsService already persisted this position.
        _changePage(
          tts.currentPage,
          persist: false,
          preferSmoothScroll: true,
          fromTts: true,
        );
      }
    }
  }

  Future<void> _loadBookmarksAndOutline() async {
    final bookmarksFuture = DatabaseHelper.instance
        .getBookmarks(_bookId)
        .catchError((Object _) => <Bookmark>[]);
    final outlineFuture = PdfService.instance
        .getOutline(widget.book.filePath)
        .catchError((Object _) => <OutlineItem>[]);
    final bookmarks = await bookmarksFuture;
    final outline = await outlineFuture;
    if (!mounted) return;
    setState(() {
      _bookmarks = bookmarks;
      _outline = outline;
    });
  }

  /// Loads a page's text unless it is already loaded or loading. Does not call
  /// setState synchronously, so it is safe to call while building.
  Future<void> _loadPage(int pageIndex) async {
    if (pageIndex < 0 || pageIndex >= _pageCount) return;
    if (_pages.containsKey(pageIndex) || !_loadingPages.add(pageIndex)) return;

    try {
      final content = await PdfService.instance.loadPageContent(
        bookId: _bookId,
        filePath: widget.book.filePath,
        pageIndex: pageIndex,
        totalPages: _pageCount,
      );
      if (mounted) setState(() => _pages[pageIndex] = content);
    } catch (_) {
      if (mounted) {
        setState(() {
          _pages[pageIndex] = PdfPageContent(
            pageIndex: pageIndex,
            paragraphs: const ['Không thể đọc nội dung trang này.'],
            isError: true,
          );
        });
      }
    } finally {
      _loadingPages.remove(pageIndex);
    }
  }

  void _retryPage(int pageIndex) {
    setState(() {
      _pages.remove(pageIndex);
    });
    _loadPage(pageIndex);
  }

  void _changePage(
    int newPage, {
    bool persist = true,
    bool preferSmoothScroll = false,
    bool fromTts = false,
  }) {
    if (newPage < 0 || newPage >= _pageCount || newPage == _currentPage) return;

    final settings = SettingsService.instance.settings.value;
    final isContinuousVisible =
        settings.viewMode == ViewMode.reflow && settings.isContinuousScroll;

    if (isContinuousVisible) {
      final targetCtx = _continuousPageKeys[newPage]?.currentContext;
      if (preferSmoothScroll && targetCtx != null) {
        setState(() => _currentPage = newPage);
        _programmaticScrollCount++;
        unawaited(
          Scrollable.ensureVisible(
            targetCtx,
            duration: const Duration(milliseconds: 250),
            alignment: 0.08,
          ).whenComplete(() {
            if (_programmaticScrollCount > 0) _programmaticScrollCount--;
          }),
        );
      } else {
        setState(() {
          _currentPage = newPage;
          _continuousAnchorPage = newPage;
          _continuousScrollEpoch++;
          _continuousPageKeys.clear();
        });
      }
    } else {
      setState(() => _currentPage = newPage);
    }

    if (persist) {
      _persistCurrentPageIfDirty();
    } else {
      _lastPersistedPage = newPage;
    }

    if (!fromTts) {
      final tts = TtsService.instance.state.value;
      if (tts.isActive && tts.bookId == widget.book.id) {
        if (tts.isPlaying) {
          _lastFollowedTtsPage = newPage;
          unawaited(
            TtsService.instance.startReading(
              book: widget.book,
              startPage: newPage,
              startParagraph: 0,
            ),
          );
        } else {
          _lastFollowedTtsPage = null;
          unawaited(TtsService.instance.stop(bookId: widget.book.id));
        }
      }
    }

    if (settings.viewMode == ViewMode.reflow) {
      _loadPage(newPage);
      _loadPage(newPage + 1);
    }

    if (_singlePageScrollController.hasClients) {
      _singlePageScrollController.jumpTo(0);
    }
  }

  Future<void> _reloadBookmarks() async {
    final bookmarks = await DatabaseHelper.instance.getBookmarks(_bookId);
    if (mounted) setState(() => _bookmarks = bookmarks);
  }

  Future<void> _toggleBookmark() async {
    if (_isTogglingBookmark) return;
    _isTogglingBookmark = true;
    try {
      final existing =
          _bookmarks.where((b) => b.pageIndex == _currentPage).toList();

      if (existing.isNotEmpty) {
        for (final bookmark in existing) {
          if (bookmark.id != null) {
            await DatabaseHelper.instance.deleteBookmark(bookmark.id!);
          }
        }
      } else {
        await DatabaseHelper.instance.insertBookmark(Bookmark(
          bookId: _bookId,
          pageIndex: _currentPage,
          title: 'Trang ${_currentPage + 1}',
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ));
      }

      await _reloadBookmarks();
    } finally {
      _isTogglingBookmark = false;
    }
  }

  void _toggleTts() {
    final tts = TtsService.instance.state.value;
    if (tts.isPlaying && tts.bookId == widget.book.id) {
      TtsService.instance.pause();
    } else if (tts.isPaused && tts.bookId == widget.book.id) {
      TtsService.instance.resume();
    } else {
      _lastFollowedTtsPage = _currentPage;
      TtsService.instance.startReading(
        book: widget.book,
        startPage: _currentPage,
        startParagraph: 0,
      );
    }
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
  }

  void _toggleViewMode() {
    final settings = SettingsService.instance.settings.value;
    final next = settings.viewMode == ViewMode.reflow
        ? ViewMode.originalPage
        : ViewMode.reflow;
    SettingsService.instance.update(settings.copyWith(viewMode: next));
  }

  void _openContents() {
    showDialog(
      context: context,
      builder: (_) => TableOfContentsDialog(
        outline: _outline,
        bookmarks: _bookmarks,
        currentPage: _currentPage,
        totalPages: _pageCount,
        onSelectPage: _changePage,
        onDeleteBookmark: (id) async {
          await DatabaseHelper.instance.deleteBookmark(id);
          await _reloadBookmarks();
        },
      ),
    );
  }

  Widget _buildBottomClearance({
    required double defaultHeight,
    required double ttsHeight,
  }) {
    return ValueListenableBuilder<TtsState>(
      valueListenable: TtsService.instance.state,
      builder: (context, tts, _) {
        final isTtsForThisBook = tts.isActive && tts.bookId == widget.book.id;
        return SizedBox(height: isTtsForThisBook ? ttsHeight : defaultHeight);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isBookmarked = _bookmarks.any((b) => b.pageIndex == _currentPage);

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _persistCurrentPageIfDirty();
          unawaited(TtsService.instance.stop(bookId: widget.book.id));
        }
      },
      child: ValueListenableBuilder<ReaderSettings>(
        valueListenable: SettingsService.instance.settings,
        builder: (context, settings, _) {
          return Scaffold(
            backgroundColor: settings.backgroundColor,
            body: Stack(
              children: [
                // 1. Reading canvas
                Positioned.fill(child: _buildCanvas(settings)),

                // 2. Top app bar
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    ignoring: !_controlsVisible,
                    child: ExcludeSemantics(
                      excluding: !_controlsVisible,
                      child: AnimatedSlide(
                        duration: _controlsAnimation,
                        curve: Curves.easeOut,
                        offset: _controlsVisible
                            ? Offset.zero
                            : const Offset(0, -1.2),
                        child: ReaderTopBar(
                          title: widget.book.title,
                          bookId: widget.book.id,
                          viewMode: settings.viewMode,
                          isBookmarked: isBookmarked,
                          onBack: () {
                            _persistCurrentPageIfDirty();
                            unawaited(
                              TtsService.instance.stop(bookId: widget.book.id),
                            );
                            Navigator.pop(context);
                          },
                          onToggleViewMode: _toggleViewMode,
                          onToggleTts: _toggleTts,
                          onToggleBookmark: _toggleBookmark,
                          onOpenContents: _openContents,
                        ),
                      ),
                    ),
                  ),
                ),

                // 3. Bottom control bar, replaced by the player while TTS is active
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: ValueListenableBuilder<TtsState>(
                    valueListenable: TtsService.instance.state,
                    builder: (context, tts, child) {
                      final isTtsForThisBook =
                          tts.isActive && tts.bookId == widget.book.id;
                      final showBottomBar =
                          _controlsVisible && !isTtsForThisBook;
                      return IgnorePointer(
                        ignoring: !showBottomBar,
                        child: ExcludeSemantics(
                          excluding: !showBottomBar,
                          child: AnimatedSlide(
                            duration: _controlsAnimation,
                            curve: Curves.easeOut,
                            offset: showBottomBar
                                ? Offset.zero
                                : const Offset(0, 1.2),
                            child: child!,
                          ),
                        ),
                      );
                    },
                    child: ReaderBottomBar(
                      currentPage: _currentPage,
                      pageCount: _pageCount,
                      settings: settings,
                      onToggleViewMode: _toggleViewMode,
                    ),
                  ),
                ),

                // 4. Floating TTS player bar
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: ValueListenableBuilder<TtsState>(
                    valueListenable: TtsService.instance.state,
                    builder: (context, tts, _) {
                      return TtsPlayerBar(
                        state: tts,
                        bookId: widget.book.id,
                        onTogglePlay: _toggleTts,
                        onPrevious: TtsService.instance.previousParagraph,
                        onNext: TtsService.instance.nextParagraph,
                        onStop: () =>
                            TtsService.instance.stop(bookId: widget.book.id),
                        onSetSpeed: TtsService.instance.setSpeechRate,
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildCanvas(ReaderSettings settings) {
    if (settings.viewMode == ViewMode.originalPage) {
      return GestureDetector(
        onTap: _toggleControls,
        child: OriginalPdfView(
          filePath: widget.book.filePath,
          currentPage: _currentPage,
          onPageChanged: _changePage,
        ),
      );
    }
    return settings.isContinuousScroll
        ? _buildContinuousReflowView(settings)
        : _buildSinglePageReflowView(settings);
  }

  // --- Single page: horizontal swipe, tap zones on the left and right edges ---
  Widget _buildSinglePageReflowView(ReaderSettings settings) {
    final page = _pages[_currentPage];
    if (page == null) _loadPage(_currentPage);

    final hintStyle = TextStyle(
      fontSize: 11,
      color: settings.textColor.withValues(alpha: 0.5),
    );

    return GestureDetector(
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity;
        if (velocity == null) return;
        if (velocity < -100) {
          _changePage(_currentPage + 1); // Swipe left -> next
        } else if (velocity > 100) {
          _changePage(_currentPage - 1); // Swipe right -> previous
        }
      },
      onTapUp: (details) {
        final screenWidth = MediaQuery.sizeOf(context).width;
        final x = details.globalPosition.dx;
        if (x < screenWidth * 0.22) {
          _changePage(_currentPage - 1);
        } else if (x > screenWidth * 0.78) {
          _changePage(_currentPage + 1);
        } else {
          _toggleControls();
        }
      },
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: settings.horizontalPadding.toDouble(),
          ),
          child: Column(
            children: [
              const SizedBox(height: 56), // Space for the top bar
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Trang ${_currentPage + 1} / $_pageCount', style: hintStyle),
                  Text('Vuốt ngang để sang trang', style: hintStyle),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: page == null
                    ? const Center(child: CircularProgressIndicator())
                    : page.isError || page.paragraphs.isEmpty
                        ? ListView(
                            controller: _singlePageScrollController,
                            children: [
                              _buildEmptyOrErrorNotice(
                                pageIndex: _currentPage,
                                page: page,
                                textColor: settings.textColor,
                              ),
                              _buildEndOfPageCard(settings.textColor),
                            ],
                          )
                        : ListView.builder(
                            controller: _singlePageScrollController,
                            itemCount: page.paragraphs.length + 1,
                            itemBuilder: (context, index) {
                              if (index == page.paragraphs.length) {
                                return _buildEndOfPageCard(settings.textColor);
                              }
                              return ReaderParagraph(
                                text: page.paragraphs[index],
                                bookId: widget.book.id,
                                pageIndex: _currentPage,
                                paragraphIndex: index,
                                settings: settings,
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyOrErrorNotice({
    required int pageIndex,
    required PdfPageContent page,
    required Color textColor,
  }) {
    final isError = page.isError;
    final String message;
    if (!isError) {
      message = 'Trang này không có văn bản (trang trống hoặc trang ảnh).';
    } else if (page.paragraphs.isNotEmpty &&
        page.paragraphs.first != 'Không thể đọc nội dung trang này.') {
      message = page.paragraphs.first;
    } else {
      message = 'Không thể đọc nội dung trang ${pageIndex + 1}.';
    }

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: textColor.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: textColor.withValues(alpha: 0.75), fontSize: 14),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            alignment: WrapAlignment.center,
            children: [
              if (isError)
                FilledButton.tonalIcon(
                  onPressed: () => _retryPage(pageIndex),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Thử lại'),
                ),
              TextButton.icon(
                onPressed: _toggleViewMode,
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
                label: const Text('Xem trang gốc PDF'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEndOfPageCard(Color textColor) {
    if (_currentPage >= _pageCount - 1) {
      return _buildBottomClearance(defaultHeight: 80, ttsHeight: 180);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 20),
          child: InkWell(
            onTap: () => _changePage(_currentPage + 1),
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: textColor.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'Hết trang ${_currentPage + 1} • Sang Trang ${_currentPage + 2}',
                    style: TextStyle(
                      color: textColor,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.arrow_forward_rounded, color: textColor, size: 18),
                ],
              ),
            ),
          ),
        ),
        _buildBottomClearance(defaultHeight: 80, ttsHeight: 180),
      ],
    );
  }

  // --- Continuous vertical scroll: bidirectional around _continuousAnchorPage ---
  Widget _buildContinuousReflowView(ReaderSettings settings) {
    final anchor = _continuousAnchorPage.clamp(0, _pageCount - 1);

    return GestureDetector(
      onTap: _toggleControls,
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: settings.horizontalPadding.toDouble(),
          ),
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) => _handleContinuousScroll(notification),
            child: CustomScrollView(
              key: ValueKey('continuous-$anchor-$_continuousScrollEpoch'),
              controller: _continuousScrollController,
              center: _continuousCenterKey,
              anchor: anchor > 0 ? 0.08 : 0.0,
              slivers: [
                if (anchor > 0)
                  SliverList.builder(
                    itemCount: anchor,
                    itemBuilder: (context, index) {
                      final pageIndex = anchor - 1 - index;
                      return _buildContinuousPageItem(pageIndex, settings);
                    },
                  ),
                SliverList.builder(
                  key: _continuousCenterKey,
                  itemCount: _pageCount - anchor,
                  itemBuilder: (context, index) {
                    final pageIndex = anchor + index;
                    return _buildContinuousPageItem(pageIndex, settings);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContinuousPageItem(int pageIndex, ReaderSettings settings) {
    final page = _pages[pageIndex];
    if (page == null) _loadPage(pageIndex);
    final key = _continuousPageKeys[pageIndex] ??= GlobalKey();

    return Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pageIndex == 0) const SizedBox(height: 52),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Center(
            child: Text(
              '─── Trang ${pageIndex + 1} / $_pageCount ───',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: settings.textColor.withValues(alpha: 0.5),
              ),
            ),
          ),
        ),
        if (page == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (page.isError || page.paragraphs.isEmpty)
          _buildEmptyOrErrorNotice(
            pageIndex: pageIndex,
            page: page,
            textColor: settings.textColor,
          )
        else
          for (final (index, text) in page.paragraphs.indexed)
            ReaderParagraph(
              text: text,
              bookId: widget.book.id,
              pageIndex: pageIndex,
              paragraphIndex: index,
              settings: settings,
            ),
        if (pageIndex == _pageCount - 1)
          _buildBottomClearance(defaultHeight: 100, ttsHeight: 200),
      ],
    );
  }

  bool _handleContinuousScroll(ScrollNotification notification) {
    if (_programmaticScrollCount > 0) return false;
    if (notification is! ScrollUpdateNotification &&
        notification is! ScrollEndNotification) {
      return false;
    }

    final topLimit = MediaQuery.paddingOf(context).top + 120;
    int? activePage;
    double bestDistance = double.infinity;

    for (final entry in _continuousPageKeys.entries) {
      final ctx = entry.value.currentContext;
      if (ctx == null) continue;
      final renderBox = ctx.findRenderObject();
      if (renderBox is! RenderBox || !renderBox.attached || !renderBox.hasSize) {
        continue;
      }
      final top = renderBox.localToGlobal(Offset.zero).dy;
      final bottom = top + renderBox.size.height;
      if (bottom < topLimit - 40) continue;
      final distance = (top - topLimit).abs();
      if (top <= topLimit && bottom >= topLimit) {
        activePage = entry.key;
        break;
      }
      if (distance < bestDistance) {
        bestDistance = distance;
        activePage = entry.key;
      }
    }

    if (activePage != null && activePage != _currentPage) {
      setState(() => _currentPage = activePage!);
      if (notification is ScrollEndNotification) {
        _persistCurrentPageIfDirty();
      }
    } else if (notification is ScrollEndNotification) {
      _persistCurrentPageIfDirty();
    }
    return false;
  }
}
