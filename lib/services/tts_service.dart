import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import '../models/book.dart';
import 'database_helper.dart';
import 'pdf_service.dart';

class TtsState {
  static const Object _unset = Object();

  final bool isPlaying;
  final bool isPaused;
  final int? bookId;
  final int currentPage;
  final int currentParagraphIndex;
  final int totalPages;
  final double speechRate;
  final String currentText;
  final String? errorMessage;

  const TtsState({
    this.isPlaying = false,
    this.isPaused = false,
    this.bookId,
    this.currentPage = 0,
    this.currentParagraphIndex = 0,
    this.totalPages = 1,
    this.speechRate = 1.0,
    this.currentText = '',
    this.errorMessage,
  });

  /// True while a reading session exists, playing or paused.
  bool get isActive => isPlaying || isPaused;

  TtsState copyWith({
    bool? isPlaying,
    bool? isPaused,
    Object? bookId = _unset,
    int? currentPage,
    int? currentParagraphIndex,
    int? totalPages,
    double? speechRate,
    String? currentText,
    Object? errorMessage = _unset,
  }) {
    return TtsState(
      isPlaying: isPlaying ?? this.isPlaying,
      isPaused: isPaused ?? this.isPaused,
      bookId: identical(bookId, _unset) ? this.bookId : bookId as int?,
      currentPage: currentPage ?? this.currentPage,
      currentParagraphIndex:
          currentParagraphIndex ?? this.currentParagraphIndex,
      totalPages: totalPages ?? this.totalPages,
      speechRate: speechRate ?? this.speechRate,
      currentText: currentText ?? this.currentText,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
    );
  }
}

class TtsService {
  static final TtsService instance = TtsService._init();
  static const int _maxConsecutiveBlankPages = 50;
  static const double minSpeechRate = 0.5;
  static const double maxSpeechRate = 2.0;

  final FlutterTts _flutterTts = FlutterTts();
  final ValueNotifier<TtsState> state = ValueNotifier(const TtsState());

  Book? _currentBook;
  List<String> _currentParagraphs = const [];
  List<String> _currentChunks = const [];
  int _currentChunkIndex = 0;
  Future<void>? _initialization;

  // Monotonically incremented synchronously before every state transition so
  // stale page loads, cold-init completions, and late onComplete callbacks are
  // ignored.
  int _positionVersion = 0;
  int _activeUtteranceToken = 0;
  int _pendingInternalCancels = 0;

  TtsService._init();

  /// Clamps a user-facing speech rate into `[0.5, 2.0]` (defaulting to `1.0`
  /// when non-finite).
  @visibleForTesting
  static double clampSpeechRate(double rate) {
    if (!rate.isFinite) return 1.0;
    return rate.clamp(minSpeechRate, maxSpeechRate).toDouble();
  }

  /// Maps user-facing speech rate (`0.5x..2.0x`) to the platform engine rate:
  /// - Android (`flutter_tts` multiplies by 2.0): linear `rate * 0.5` (`0.25..1.0`).
  /// - iOS (`AVSpeechUtterance.rate`, non-linear around 0.5): piecewise linear
  ///   `0.5x -> 0.35`, `1.0x -> 0.50`, `2.0x -> 0.65`.
  @visibleForTesting
  static double engineRateForPlatform(
    double userRate, {
    required bool isIOS,
  }) {
    final clamped = clampSpeechRate(userRate);
    if (isIOS) {
      if (clamped <= 1.0) {
        return (0.35 + (clamped - 0.5) * 0.30).clamp(0.2, 1.0).toDouble();
      }
      return (0.50 + (clamped - 1.0) * 0.15).clamp(0.2, 1.0).toDouble();
    }
    return (clamped * 0.5).clamp(0.2, 1.0).toDouble();
  }

  /// Splits [text] into speech-safe chunks of at most [maxLength] UTF-16 code
  /// units, preferring sentence/clause/whitespace boundaries and never splitting
  /// a UTF-16 surrogate pair.
  @visibleForTesting
  static List<String> chunkTextForSpeech(String text, {int maxLength = 3500}) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const [];
    final limit = maxLength < 1 ? 1 : maxLength;
    if (trimmed.length <= limit) return [trimmed];

    final chunks = <String>[];
    var start = 0;
    final total = trimmed.length;

    while (start < total) {
      // Skip leading whitespace for subsequent chunks.
      while (start < total && _isWhitespace(trimmed.codeUnitAt(start))) {
        start++;
      }
      if (start >= total) break;

      final remaining = total - start;
      if (remaining <= limit) {
        final tail = trimmed.substring(start).trim();
        if (tail.isNotEmpty) chunks.add(tail);
        break;
      }

      var end = start + limit;
      final split = _findSplitPoint(trimmed, start, end);
      if (split > start) {
        end = split;
      } else {
        // Avoid cutting in the middle of a UTF-16 surrogate pair.
        final lastUnit = trimmed.codeUnitAt(end - 1);
        if (lastUnit >= 0xD800 && lastUnit <= 0xDBFF && end - 1 > start) {
          end--;
        }
      }

      final piece = trimmed.substring(start, end).trim();
      if (piece.isNotEmpty) {
        chunks.add(piece);
      }
      start = end;
    }

    return chunks;
  }

  static int _findSplitPoint(String text, int start, int maxEnd) {
    final minPreferred = start + ((maxEnd - start) ~/ 3);

    // 1. Prefer sentence-ending punctuation (optionally followed by closing quotes/brackets).
    for (var i = maxEnd - 1; i >= minPreferred; i--) {
      final ch = text.codeUnitAt(i);
      if (ch == 0x0A /* \n */) return i + 1;
      if (_isSentenceEnd(ch)) {
        var splitEnd = i + 1;
        while (splitEnd < maxEnd && _isClosingQuote(text.codeUnitAt(splitEnd))) {
          splitEnd++;
        }
        if (splitEnd == text.length ||
            splitEnd < maxEnd && _isWhitespace(text.codeUnitAt(splitEnd)) ||
            splitEnd == maxEnd &&
                (maxEnd == text.length ||
                    _isWhitespace(text.codeUnitAt(maxEnd)))) {
          return splitEnd;
        }
      }
    }

    // 2. Clause punctuation followed by whitespace.
    for (var i = maxEnd - 1; i >= minPreferred; i--) {
      final ch = text.codeUnitAt(i);
      if (_isClausePunctuation(ch)) {
        final next = i + 1;
        if (next == text.length ||
            (next < text.length && _isWhitespace(text.codeUnitAt(next)))) {
          return next;
        }
      }
    }

    // 3. Any whitespace boundary within the window.
    for (var i = maxEnd - 1; i > start; i--) {
      if (_isWhitespace(text.codeUnitAt(i))) {
        return i;
      }
    }

    return -1;
  }

  static bool _isWhitespace(int codeUnit) =>
      codeUnit == 0x20 ||
      codeUnit == 0x09 ||
      codeUnit == 0x0A ||
      codeUnit == 0x0D ||
      codeUnit == 0x00A0;

  static bool _isSentenceEnd(int codeUnit) =>
      codeUnit == 0x2E /* . */ ||
      codeUnit == 0x21 /* ! */ ||
      codeUnit == 0x3F /* ? */ ||
      codeUnit == 0x2026 /* … */;

  static bool _isClausePunctuation(int codeUnit) =>
      codeUnit == 0x3B /* ; */ ||
      codeUnit == 0x3A /* : */ ||
      codeUnit == 0x2C /* , */ ||
      codeUnit == 0x2014 /* — */ ||
      codeUnit == 0x2013 /* – */;

  static bool _isClosingQuote(int codeUnit) =>
      codeUnit == 0x22 /* " */ ||
      codeUnit == 0x27 /* ' */ ||
      codeUnit == 0x29 /* ) */ ||
      codeUnit == 0x5D /* ] */ ||
      codeUnit == 0x201D /* ” */ ||
      codeUnit == 0x2019 /* ’ */ ||
      codeUnit == 0x00BB /* » */;

  double _engineRate(double userRate) =>
      engineRateForPlatform(userRate, isIOS: !kIsWeb && Platform.isIOS);

  Future<void> _ensureInitialized() {
    return _initialization ??= _configureTts().catchError((Object error) {
      _initialization = null;
      throw error;
    });
  }

  Future<void> _configureTts() async {
    if (!kIsWeb && Platform.isIOS) {
      try {
        await _flutterTts.setSharedInstance(true);
        await _flutterTts.setIosAudioCategory(
          IosTextToSpeechAudioCategory.playback,
          [
            IosTextToSpeechAudioCategoryOptions.allowBluetooth,
            IosTextToSpeechAudioCategoryOptions.allowBluetoothA2DP,
          ],
          IosTextToSpeechAudioMode.spokenAudio,
        );
      } catch (_) {}
    }

    try {
      final res = await _flutterTts.setLanguage('vi-VN');
      if (res != 1) {
        await _flutterTts.setLanguage('vi');
      }
    } catch (_) {
      try {
        await _flutterTts.setLanguage('vi');
      } catch (_) {}
    }

    await _flutterTts.setPitch(1.0);
    await _flutterTts.setSpeechRate(_engineRate(state.value.speechRate));

    _flutterTts.setCompletionHandler(_onParagraphCompleted);
    _flutterTts.setCancelHandler(_onSpeechCancelled);
    _flutterTts.setErrorHandler(_onSpeechError);
  }

  Future<void> startReading({
    required Book book,
    required int startPage,
    int startParagraph = 0,
  }) async {
    final wasSpeaking = _activeUtteranceToken != 0;
    final version = ++_positionVersion;
    _activeUtteranceToken = 0;
    if (wasSpeaking) _pendingInternalCancels++;

    _currentBook = book;
    _currentParagraphs = const [];
    _currentChunks = const [];
    _currentChunkIndex = 0;

    final totalPages = book.pageCount > 0 ? book.pageCount : 1;
    final clampedPage = startPage.clamp(0, totalPages - 1);
    final safeParagraph = startParagraph < 0 ? 0 : startParagraph;

    state.value = state.value.copyWith(
      isPlaying: true,
      isPaused: false,
      bookId: book.id,
      currentPage: clampedPage,
      currentParagraphIndex: safeParagraph,
      totalPages: totalPages,
      currentText: '',
      errorMessage: null,
    );

    try {
      await _ensureInitialized();
      if (version != _positionVersion) return;
      await _flutterTts.stop();
    } catch (e) {
      _handlePlatformError('Không thể khởi tạo giọng đọc: $e', version);
      return;
    }
    if (version != _positionVersion) return;

    await _goToPage(
      clampedPage,
      paragraph: safeParagraph,
      expectedVersion: version,
    );
  }

  /// Moves the reading position to [page] and speaks from [paragraph].
  /// When [backward] is false, blank/image-only pages are skipped forward;
  /// when [backward] is true, they are skipped backward and speech starts at
  /// the last paragraph of the discovered page.
  Future<void> _goToPage(
    int page, {
    int paragraph = 0,
    bool backward = false,
    int? expectedVersion,
  }) async {
    final book = _currentBook;
    if (book == null) return;
    final version = expectedVersion ?? ++_positionVersion;
    if (version != _positionVersion) return;

    if (book.pageCount <= 0) {
      await _stopWithError('Không tìm thấy văn bản để đọc.', version);
      return;
    }

    if (backward && page < 0) {
      await stop();
      return;
    }
    if (!backward && page >= book.pageCount) {
      await stop();
      return;
    }

    final bookId = book.id ?? 0;
    var targetPage = page.clamp(0, book.pageCount - 1);
    var targetParagraph = paragraph < 0 ? 0 : paragraph;
    var blankPagesScanned = 0;
    List<String> paragraphs;

    while (true) {
      if (backward ? targetPage < 0 : targetPage >= book.pageCount) {
        if (blankPagesScanned > 0 && _currentParagraphs.isEmpty) {
          await _stopWithError('Không tìm thấy văn bản để đọc.', version);
        } else {
          await stop();
        }
        return;
      }

      final content = await PdfService.instance.loadPageContent(
        bookId: bookId,
        filePath: book.filePath,
        pageIndex: targetPage,
        totalPages: book.pageCount,
      );
      if (version != _positionVersion) return;

      if (content.isError) {
        final message = content.paragraphs.isNotEmpty
            ? content.paragraphs.first
            : 'Không thể đọc nội dung trang này.';
        await _stopWithError(message, version);
        return;
      }

      paragraphs = content.paragraphs;
      if (paragraphs.isNotEmpty) break;

      blankPagesScanned++;
      if (blankPagesScanned >= _maxConsecutiveBlankPages) {
        await _stopWithError(
          'Không tìm thấy văn bản trong $_maxConsecutiveBlankPages trang liên tiếp.',
          version,
        );
        return;
      }
      targetPage += backward ? -1 : 1;
      targetParagraph = 0;
    }

    final index = backward
        ? paragraphs.length - 1
        : targetParagraph.clamp(0, paragraphs.length - 1);
    _currentParagraphs = paragraphs;
    _currentChunks = const [];
    _currentChunkIndex = 0;

    state.value = state.value.copyWith(
      currentPage: targetPage,
      currentParagraphIndex: index,
      currentText: paragraphs[index],
      errorMessage: null,
    );
    unawaited(
      DatabaseHelper.instance
          .updateProgress(bookId, targetPage)
          .catchError((Object _) => 0),
    );

    await _speakCurrent(version);
  }

  void _goToParagraph(int index) {
    _currentChunks = const [];
    _currentChunkIndex = 0;
    state.value = state.value.copyWith(
      currentParagraphIndex: index,
      currentText: _currentParagraphs[index],
      errorMessage: null,
    );
  }

  Future<void> _speakCurrent(int version) async {
    if (version != _positionVersion || !state.value.isPlaying) return;

    final index = state.value.currentParagraphIndex;
    if (index < 0 || index >= _currentParagraphs.length) return;

    _currentChunks = chunkTextForSpeech(_currentParagraphs[index]);
    _currentChunkIndex = 0;
    if (_currentChunks.isEmpty) {
      if (_hasNext) {
        await _advance(version);
      } else {
        await stop();
      }
      return;
    }

    await _speakCurrentChunk(version);
  }

  Future<void> _speakCurrentChunk(int version) async {
    if (version != _positionVersion || !state.value.isPlaying) return;
    if (_currentChunkIndex < 0 || _currentChunkIndex >= _currentChunks.length) {
      return;
    }

    _activeUtteranceToken = version;
    try {
      await _flutterTts.speak(
        _currentChunks[_currentChunkIndex],
        focus: !kIsWeb && Platform.isAndroid,
      );
    } catch (e) {
      _handlePlatformError('Không thể phát giọng đọc: $e', version);
    }
  }

  void _onParagraphCompleted() {
    final token = _activeUtteranceToken;
    if (token == 0 || token != _positionVersion || !state.value.isPlaying) {
      return;
    }
    _activeUtteranceToken = 0;
    _pendingInternalCancels = 0;

    if (_currentChunkIndex + 1 < _currentChunks.length) {
      _currentChunkIndex++;
      unawaited(_speakCurrentChunk(token));
    } else if (_hasNext) {
      unawaited(_advance(token));
    } else {
      // End of the whole book.
      unawaited(stop());
    }
  }

  void _onSpeechCancelled() {
    if (!state.value.isPlaying) return;
    if (_pendingInternalCancels > 0) {
      _pendingInternalCancels--;
      return;
    }
    _positionVersion++;
    _activeUtteranceToken = 0;
    state.value = state.value.copyWith(
      isPlaying: false,
      isPaused: _currentBook != null,
    );
  }

  void _onSpeechError(dynamic msg) {
    if (kDebugMode) print('TTS error: $msg');
    if (!state.value.isPlaying) return;
    _positionVersion++;
    _activeUtteranceToken = 0;
    _pendingInternalCancels = 0;
    state.value = state.value.copyWith(
      isPlaying: false,
      isPaused: false,
      currentText: '',
      errorMessage: 'Lỗi giọng đọc: $msg',
    );
  }

  void _handlePlatformError(String message, int expectedVersion) {
    if (expectedVersion != _positionVersion) return;
    _positionVersion++;
    _activeUtteranceToken = 0;
    _pendingInternalCancels = 0;
    state.value = state.value.copyWith(
      isPlaying: false,
      isPaused: false,
      currentText: '',
      errorMessage: message,
    );
  }

  Future<void> _stopWithError(String message, int expectedVersion) async {
    if (expectedVersion != _positionVersion) return;
    _positionVersion++;
    _activeUtteranceToken = 0;
    _pendingInternalCancels = 0;
    state.value = state.value.copyWith(
      isPlaying: false,
      isPaused: false,
      currentText: '',
      errorMessage: message,
    );
    try {
      await _flutterTts.stop();
    } catch (_) {}
  }

  bool get _hasNext {
    final book = _currentBook;
    if (book == null) return false;
    return state.value.currentParagraphIndex + 1 < _currentParagraphs.length ||
        state.value.currentPage + 1 < book.pageCount;
  }

  bool get _hasPrevious =>
      _currentBook != null &&
      (state.value.currentParagraphIndex > 0 || state.value.currentPage > 0);

  /// Moves to the next paragraph, or to the next page after the last one.
  Future<void> _advance(int expectedVersion) async {
    if (expectedVersion != _positionVersion) return;
    final next = state.value.currentParagraphIndex + 1;
    if (next < _currentParagraphs.length) {
      _goToParagraph(next);
      await _speakCurrent(expectedVersion);
    } else {
      await _goToPage(
        state.value.currentPage + 1,
        expectedVersion: expectedVersion,
      );
    }
  }

  Future<void> pause() async {
    if (!state.value.isPlaying) return;
    _positionVersion++;
    _activeUtteranceToken = 0;
    _pendingInternalCancels = 0;
    state.value = state.value.copyWith(
      isPlaying: false,
      isPaused: true,
    );
    try {
      await _flutterTts.stop();
    } catch (_) {}
  }

  Future<void> resume() async {
    if (_currentBook == null || !state.value.isPaused) return;
    final version = ++_positionVersion;
    _activeUtteranceToken = 0;
    state.value = state.value.copyWith(
      isPlaying: true,
      isPaused: false,
      errorMessage: null,
    );
    try {
      await _ensureInitialized();
    } catch (e) {
      _handlePlatformError('Không thể khởi tạo giọng đọc: $e', version);
      return;
    }
    if (version != _positionVersion) return;

    if (_currentParagraphs.isEmpty) {
      await _goToPage(
        state.value.currentPage,
        paragraph: state.value.currentParagraphIndex,
        expectedVersion: version,
      );
    } else {
      await _speakCurrent(version);
    }
  }

  /// Stops playback. When [bookId] is provided and a different book is active,
  /// this is a no-op so disposing an old reader cannot stop a newer book's TTS.
  Future<void> stop({int? bookId}) async {
    final activeBookId = state.value.bookId;
    if (bookId != null && activeBookId != null && activeBookId != bookId) {
      return;
    }
    _positionVersion++;
    _activeUtteranceToken = 0;
    _pendingInternalCancels = 0;
    _currentBook = null;
    _currentParagraphs = const [];
    _currentChunks = const [];
    _currentChunkIndex = 0;
    state.value = state.value.copyWith(
      isPlaying: false,
      isPaused: false,
      bookId: null,
      currentText: '',
      errorMessage: null,
    );
    try {
      await _flutterTts.stop();
    } catch (_) {}
  }

  Future<void> nextParagraph() async {
    if (!_hasNext) return;
    final wasSpeaking = _activeUtteranceToken != 0;
    final version = ++_positionVersion;
    _activeUtteranceToken = 0;
    if (wasSpeaking) _pendingInternalCancels++;
    try {
      await _flutterTts.stop();
    } catch (_) {}
    if (version != _positionVersion) return;
    await _advance(version);
  }

  Future<void> previousParagraph() async {
    if (!_hasPrevious) return;
    final wasSpeaking = _activeUtteranceToken != 0;
    final version = ++_positionVersion;
    _activeUtteranceToken = 0;
    if (wasSpeaking) _pendingInternalCancels++;
    try {
      await _flutterTts.stop();
    } catch (_) {}
    if (version != _positionVersion) return;

    final previous = state.value.currentParagraphIndex - 1;
    if (previous >= 0 && previous < _currentParagraphs.length) {
      _goToParagraph(previous);
      await _speakCurrent(version);
    } else {
      await _goToPage(
        state.value.currentPage - 1,
        backward: true,
        expectedVersion: version,
      );
    }
  }

  Future<void> setSpeechRate(double rate) async {
    final clamped = clampSpeechRate(rate);
    final wasPlaying = state.value.isPlaying;
    final wasSpeaking = _activeUtteranceToken != 0;
    final version = wasPlaying ? ++_positionVersion : _positionVersion;
    if (wasPlaying) _activeUtteranceToken = 0;

    state.value = state.value.copyWith(speechRate: clamped);
    try {
      await _ensureInitialized();
      await _flutterTts.setSpeechRate(_engineRate(clamped));
    } catch (_) {
      return;
    }

    if (wasPlaying) {
      if (version != _positionVersion || !state.value.isPlaying) return;
      if (wasSpeaking) _pendingInternalCancels++;
      try {
        await _flutterTts.stop();
      } catch (_) {}
      if (version != _positionVersion || !state.value.isPlaying) return;
      await _speakCurrent(version);
    }
  }
}
