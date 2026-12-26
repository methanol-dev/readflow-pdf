import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:syncfusion_flutter_pdf/pdf.dart';

import '../models/outline_item.dart';
import '../models/pdf_page_content.dart';
import 'database_helper.dart';
import 'pdf_page_extractor.dart';
import 'pdf_safe_text_extractor.dart';

class PdfService {
  static final PdfService instance = PdfService._init();
  PdfService._init();

  static const Duration _pageExtractTimeout = Duration(seconds: 4);
  static const Duration _documentTimeout = Duration(seconds: 20);
  static const int maxMemoryCachePages = 60;

  static const String genericErrorMessage =
      'Không thể đọc nội dung trang này.';
  static const String encryptedErrorMessage =
      'Tài liệu PDF này được bảo vệ bằng mật khẩu nên không thể đọc văn bản.';

  // Bounded LRU cache of extracted pages keyed by (bookId, pageIndex).
  final LinkedHashMap<(int, int), PdfPageContent> _memoryCache =
      LinkedHashMap<(int, int), PdfPageContent>();

  // Page loads in flight, so the reader and TTS asking for the same page
  // share one extraction.
  final Map<(int, String, int), Future<PdfPageContent>> _pendingLoads = {};

  // Files where Syncfusion's extractor hung or timed out; subsequent pages skip
  // Syncfusion directly and use the bounded pure-Dart extractor.
  final Set<String> _preferSafeExtractor = {};

  // Monotonic sequence tracking active loads vs releases so a delayed
  // releaseDocument() cannot close a newly opened book and an in-flight
  // _loadUncached cannot repin a document after release.
  int _sessionSeq = 0;
  int _globalReleasedAt = 0;
  final Map<String, int> _pathReleasedAt = {};
  final Map<String, int> _latestLoadSeq = {};

  // Serializes worker requests so one slow page doesn't freeze the UI and
  // timeouts can cleanly kill and respawn the worker isolate.
  _PdfIsolateWorker? _worker;
  Future<void> _workerLock = Future.value();

  @visibleForTesting
  int get memoryCacheLength => _memoryCache.length;

  @visibleForTesting
  bool isCachedInMemory(int bookId, int pageIndex) =>
      _memoryCache.containsKey((bookId, pageIndex));

  @visibleForTesting
  Future<String?> debugOpenDocumentPath() {
    final completer = Completer<String?>();
    _workerLock = _workerLock.then((_) async {
      try {
        final worker = _worker;
        if (worker == null || worker.isDisposed) {
          if (!completer.isCompleted) completer.complete(null);
          return;
        }
        final path = await worker
            .getOpenPath()
            .timeout(const Duration(seconds: 5));
        if (!completer.isCompleted) completer.complete(path);
      } catch (_) {
        if (!completer.isCompleted) completer.complete(null);
      }
    });
    return completer.future;
  }

  void clearMemoryCache() {
    _memoryCache.clear();
  }

  PdfPageContent? _getFromMemoryCache(int bookId, int pageIndex) {
    if (bookId <= 0) return null;
    final key = (bookId, pageIndex);
    final cached = _memoryCache.remove(key);
    if (cached != null) {
      _memoryCache[key] = cached;
    }
    return cached;
  }

  void _putInMemoryCache(int bookId, int pageIndex, PdfPageContent content) {
    if (bookId <= 0) return;
    final key = (bookId, pageIndex);
    _memoryCache.remove(key);
    _memoryCache[key] = content;
    while (_memoryCache.length > maxMemoryCachePages) {
      _memoryCache.remove(_memoryCache.keys.first);
    }
  }

  bool _isDocumentReleased(String filePath) {
    final latestLoad = _latestLoadSeq[filePath] ?? 0;
    return _globalReleasedAt > latestLoad ||
        (_pathReleasedAt[filePath] ?? 0) > latestLoad;
  }

  /// Evicts cached pages for [bookId], clears any safe-extractor memoization
  /// for [filePath], and releases the open document when [filePath] is given.
  Future<void> evictBook(int bookId, {String? filePath}) {
    _memoryCache.removeWhere((key, _) => key.$1 == bookId);
    if (filePath != null) {
      _preferSafeExtractor.remove(filePath);
      return releaseDocument(filePath: filePath);
    }
    return Future.value();
  }

  /// Releases the document held open in the background worker to free memory.
  ///
  /// When [filePath] is provided, only releases if the currently open document
  /// matches [filePath]; when `null`, releases unconditionally.
  Future<void> releaseDocument({String? filePath}) {
    final seq = ++_sessionSeq;
    if (filePath == null) {
      _globalReleasedAt = seq;
    } else {
      _pathReleasedAt[filePath] = seq;
    }
    final completer = Completer<void>();
    _workerLock = _workerLock.then((_) async {
      try {
        final worker = _worker;
        if (worker != null && !worker.isDisposed) {
          await worker
              .release(filePath: filePath)
              .timeout(const Duration(seconds: 5));
        }
      } catch (_) {
        _worker?.kill();
        _worker = null;
      } finally {
        if (!completer.isCompleted) completer.complete();
      }
    });
    return completer.future;
  }

  Future<T> _runInWorker<T>(
    Future<T> Function(_PdfIsolateWorker worker) action, {
    required Duration timeout,
  }) {
    final completer = Completer<T>();
    _workerLock = _workerLock.then((_) async {
      try {
        if (_worker != null && _worker!.isDisposed) {
          _worker!.kill();
          _worker = null;
        }
        final worker = _worker ??= await _PdfIsolateWorker.spawn(timeout: timeout);
        final result = await action(worker).timeout(timeout);
        if (!completer.isCompleted) completer.complete(result);
      } catch (error, stackTrace) {
        if (error is TimeoutException || error is _WorkerCrashedException) {
          _worker?.kill();
          _worker = null;
        }
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      }
    });
    return completer.future;
  }

  Future<int> getPageCount(String filePath) {
    return _runInWorker(
      (worker) => worker.getPageCount(filePath),
      timeout: _documentTimeout,
    );
  }

  Future<List<OutlineItem>> getOutline(String filePath) async {
    try {
      return await _runInWorker(
        (worker) async {
          if (_preferSafeExtractor.contains(filePath)) {
            return const <OutlineItem>[];
          }
          return worker.getOutline(filePath);
        },
        timeout: _documentTimeout,
      );
    } catch (_) {
      return const [];
    }
  }

  Future<PdfPageContent> loadPageContent({
    required int bookId,
    required String filePath,
    required int pageIndex,
    required int totalPages,
  }) {
    if (pageIndex < 0 || pageIndex >= totalPages) {
      return Future.value(
        PdfPageContent(pageIndex: pageIndex, paragraphs: const []),
      );
    }

    _latestLoadSeq[filePath] = ++_sessionSeq;

    // 1. RAM cache
    final cached = _getFromMemoryCache(bookId, pageIndex);
    if (cached != null) return Future.value(cached);

    final key = (bookId, filePath, pageIndex);
    return _pendingLoads[key] ??= _loadUncached(
      bookId: bookId,
      filePath: filePath,
      pageIndex: pageIndex,
      totalPages: totalPages,
    ).whenComplete(() {
      // Block body avoids returning the removed Future (self-await deadlock).
      _pendingLoads.remove(key);
    });
  }

  Future<PdfPageContent> _loadUncached({
    required int bookId,
    required String filePath,
    required int pageIndex,
    required int totalPages,
  }) async {
    // 2. Database cache
    var paragraphs = bookId > 0
        ? await _readCachedParagraphs(bookId, pageIndex)
        : null;
    String? errorMessage;

    // 3. Extract text from the PDF in the background worker
    if (paragraphs == null) {
      if (_isDocumentReleased(filePath)) {
        return PdfPageContent(
          pageIndex: pageIndex,
          paragraphs: const [genericErrorMessage],
          isError: true,
        );
      }
      final extracted = await _extractParagraphs(
        filePath,
        pageIndex,
        totalPages,
      );
      paragraphs = extracted.paragraphs;
      errorMessage = extracted.errorMessage;
      if (paragraphs != null && bookId > 0) {
        unawaited(
          DatabaseHelper.instance
              .cachePage(bookId, pageIndex, jsonEncode(paragraphs))
              .catchError((Object _) {}),
        );
      }
    }

    if (paragraphs == null) {
      return PdfPageContent(
        pageIndex: pageIndex,
        paragraphs: [errorMessage ?? genericErrorMessage],
        isError: true,
      );
    }

    final content = PdfPageContent(
      pageIndex: pageIndex,
      paragraphs: paragraphs,
    );
    _putInMemoryCache(bookId, pageIndex, content);
    return content;
  }

  Future<List<String>?> _readCachedParagraphs(int bookId, int pageIndex) async {
    try {
      final raw = await DatabaseHelper.instance.getCachedPage(bookId, pageIndex);
      if (raw == null) return null;
      return List<String>.from(jsonDecode(raw) as List);
    } catch (_) {
      return null;
    }
  }

  /// Returns `paragraphs: null` (with an optional [errorMessage]) when the
  /// page could not be read.
  Future<({List<String>? paragraphs, String? errorMessage})> _extractParagraphs(
    String filePath,
    int pageIndex,
    int totalPages,
  ) async {
    if (pageIndex < 0 || pageIndex >= totalPages) {
      return (paragraphs: const <String>[], errorMessage: null);
    }
    try {
      final result = await _runInWorker(
        (worker) async {
          if (_isDocumentReleased(filePath)) {
            throw const _DocumentReleasedException();
          }
          return worker.extractPage(
            filePath,
            pageIndex,
            preferSafeOnly: _preferSafeExtractor.contains(filePath),
          );
        },
        timeout: _pageExtractTimeout,
      );
      return (paragraphs: result, errorMessage: null);
    } on _DocumentReleasedException {
      return (paragraphs: null, errorMessage: genericErrorMessage);
    } on PdfEncryptedException {
      return (paragraphs: null, errorMessage: encryptedErrorMessage);
    } on TimeoutException {
      // Syncfusion hung (e.g. inline image / cyclic Form XObject). Remember this
      // file so subsequent pages skip straight to the bounded fallback.
      _preferSafeExtractor.add(filePath);
      if (_isDocumentReleased(filePath)) {
        return (paragraphs: null, errorMessage: genericErrorMessage);
      }
      try {
        final result = await _runInWorker(
          (worker) async {
            if (_isDocumentReleased(filePath)) {
              throw const _DocumentReleasedException();
            }
            return worker.extractPage(
              filePath,
              pageIndex,
              preferSafeOnly: true,
            );
          },
          timeout: _pageExtractTimeout,
        );
        return (paragraphs: result, errorMessage: null);
      } on _DocumentReleasedException {
        return (paragraphs: null, errorMessage: genericErrorMessage);
      } on PdfEncryptedException {
        return (paragraphs: null, errorMessage: encryptedErrorMessage);
      } catch (_) {
        return (paragraphs: null, errorMessage: genericErrorMessage);
      }
    } catch (_) {
      return (paragraphs: null, errorMessage: genericErrorMessage);
    }
  }
}

// ---------------------------------------------------------------------------
// Persistent background worker isolate
// ---------------------------------------------------------------------------

class _DocumentReleasedException implements Exception {
  const _DocumentReleasedException();
}

class _WorkerTaskException implements Exception {
  final String message;
  _WorkerTaskException(this.message);
  @override
  String toString() => message;
}

class _WorkerCrashedException implements Exception {
  final String message;
  _WorkerCrashedException(this.message);
  @override
  String toString() => message;
}

class _PdfIsolateWorker {
  final Isolate _isolate;
  final SendPort _sendPort;
  final ReceivePort _exitPort;
  final ReceivePort _errorPort;
  final Set<ReceivePort> _openReplies = {};
  bool _disposed = false;

  bool get isDisposed => _disposed;

  _PdfIsolateWorker._(
    this._isolate,
    this._sendPort,
    this._exitPort,
    this._errorPort, {
    bool initiallyDisposed = false,
  }) : _disposed = initiallyDisposed {
    if (initiallyDisposed) {
      _exitPort.close();
      _errorPort.close();
    }
  }

  void _markDisposed() {
    _disposed = true;
    for (final reply in _openReplies.toList()) {
      reply.close();
    }
    _openReplies.clear();
    _exitPort.close();
    _errorPort.close();
  }

  static Future<_PdfIsolateWorker> spawn({required Duration timeout}) async {
    final initPort = ReceivePort();
    final exitPort = ReceivePort();
    final errorPort = ReceivePort();
    final sendPortCompleter = Completer<SendPort>();
    var exited = false;
    _PdfIsolateWorker? worker;

    void failStart(Object error) {
      if (!sendPortCompleter.isCompleted) {
        sendPortCompleter.completeError(_WorkerCrashedException(error.toString()));
      }
    }

    initPort.listen((msg) {
      if (msg is SendPort && !sendPortCompleter.isCompleted) {
        sendPortCompleter.complete(msg);
      }
    });
    errorPort.listen((err) {
      exited = true;
      failStart('PDF worker isolate error: $err');
      worker?._markDisposed();
    });
    exitPort.listen((_) {
      exited = true;
      failStart('PDF worker exited before initialization');
      worker?._markDisposed();
    });

    final isolate = await Isolate.spawn(
      _workerEntry,
      initPort.sendPort,
      onExit: exitPort.sendPort,
      onError: errorPort.sendPort,
    );

    try {
      final sendPort = await sendPortCompleter.future.timeout(timeout);
      initPort.close();
      worker = _PdfIsolateWorker._(
        isolate,
        sendPort,
        exitPort,
        errorPort,
        initiallyDisposed: exited,
      );
      return worker;
    } catch (e) {
      initPort.close();
      errorPort.close();
      exitPort.close();
      isolate.kill(priority: Isolate.immediate);
      rethrow;
    }
  }

  Future<Object?> _call(Map<String, Object?> payload) async {
    if (_disposed) {
      throw _WorkerCrashedException('PDF worker already terminated');
    }
    final reply = ReceivePort();
    _openReplies.add(reply);
    payload['reply'] = reply.sendPort;
    _sendPort.send(payload);
    try {
      final response = await reply.first;
      if (response is Map && response.containsKey('error')) {
        if (response['errorType'] == 'encrypted') {
          throw PdfEncryptedException(response['error'].toString());
        }
        throw _WorkerTaskException(response['error'].toString());
      }
      return (response as Map)['result'];
    } on StateError catch (e) {
      throw _WorkerCrashedException(e.message);
    } finally {
      _openReplies.remove(reply);
      reply.close();
    }
  }

  Future<int> getPageCount(String filePath) async {
    final res = await _call({'op': 'pageCount', 'path': filePath});
    return res as int;
  }

  Future<List<OutlineItem>> getOutline(String filePath) async {
    final res = await _call({'op': 'outline', 'path': filePath}) as List;
    return [
      for (final item in res)
        OutlineItem(
          title: (item as List)[0] as String,
          pageIndex: item[1] as int,
        ),
    ];
  }

  Future<List<String>> extractPage(
    String filePath,
    int pageIndex, {
    required bool preferSafeOnly,
  }) async {
    final res = await _call({
      'op': 'extract',
      'path': filePath,
      'page': pageIndex,
      'safeOnly': preferSafeOnly,
    });
    return (res as List).cast<String>();
  }

  Future<void> release({String? filePath}) async {
    if (_disposed) return;
    await _call({'op': 'release', 'path': filePath});
  }

  Future<String?> getOpenPath() async {
    if (_disposed) return null;
    final res = await _call({'op': 'openPath'});
    return res as String?;
  }

  void kill() {
    final wasDisposed = _disposed;
    _markDisposed();
    if (!wasDisposed) {
      _isolate.kill(priority: Isolate.immediate);
    }
  }
}

void _workerEntry(SendPort mainSendPort) {
  final receivePort = ReceivePort();
  mainSendPort.send(receivePort.sendPort);

  String? openPath;
  Uint8List? openBytes;
  PdfDocument? openDoc;
  SafePdfDocument? openSafeDoc;
  bool safeDocParsed = false;

  void closeOpenDoc() {
    try {
      openDoc?.dispose();
    } catch (_) {}
    openDoc = null;
    openBytes = null;
    openPath = null;
    openSafeDoc = null;
    safeDocParsed = false;
  }

  Future<Uint8List> loadBytes(String path) async {
    if (openPath == path && openBytes != null) return openBytes!;
    closeOpenDoc();
    final bytes = await File(path).readAsBytes();
    openPath = path;
    openBytes = bytes;
    return bytes;
  }

  SafePdfDocument? loadSafeDoc(Uint8List bytes) {
    if (!safeDocParsed) {
      safeDocParsed = true;
      openSafeDoc = SafePdfDocument.parse(bytes);
    }
    return openSafeDoc;
  }

  List<String> extractWithSafeDoc(Uint8List bytes, int pageIndex) {
    final safeDoc = loadSafeDoc(bytes);
    if (safeDoc == null) {
      throw const PdfStreamDecodeException('Unable to parse PDF document');
    }
    return safeDoc.extractPageParagraphs(pageIndex);
  }

  Future<PdfDocument?> loadSyncfusionDoc(String path) async {
    final bytes = await loadBytes(path);
    if (openDoc != null) return openDoc;
    try {
      openDoc = PdfDocument(inputBytes: bytes);
      return openDoc;
    } catch (_) {
      return null;
    }
  }

  receivePort.listen((message) async {
    if (message is! Map) return;
    final op = message['op'] as String?;
    final reply = message['reply'] as SendPort;

    try {
      switch (op) {
        case 'openPath':
          reply.send({'result': openPath});
        case 'release':
          final targetPath = message['path'] as String?;
          if (targetPath == null || openPath == targetPath) {
            closeOpenDoc();
          }
          reply.send({'result': null});
        case 'pageCount':
          final path = message['path'] as String;
          final bytes = await loadBytes(path);
          final doc = await loadSyncfusionDoc(path);
          final sfCount = doc?.pages.count ?? 0;
          final safeCount = sfCount > 0 ? sfCount : (loadSafeDoc(bytes)?.pageCount ?? 0);
          reply.send({'result': safeCount});
        case 'outline':
          final path = message['path'] as String;
          final doc = await loadSyncfusionDoc(path);
          final outline = <List<Object>>[];
          if (doc != null && doc.pages.count > 0) {
            final lastPage = doc.pages.count - 1;
            final visited = Set<PdfBookmarkBase>.identity();
            const maxDepth = 16;
            const maxOutlineItems = 2000;

            void collectBookmarks(PdfBookmarkBase parent, int depth) {
              if (depth > maxDepth || outline.length >= maxOutlineItems) return;
              if (!visited.add(parent)) return;
              int count;
              try {
                count = parent.count;
              } catch (_) {
                return;
              }
              for (var i = 0; i < count && outline.length < maxOutlineItems; i++) {
                PdfBookmark bookmark;
                try {
                  bookmark = parent[i];
                } catch (_) {
                  continue;
                }
                try {
                  final destination = bookmark.destination ??
                      bookmark.namedDestination?.destination;
                  if (destination != null) {
                    final pageIndex = doc.pages.indexOf(destination.page);
                    if (pageIndex >= 0 && pageIndex <= lastPage) {
                      final rawTitle = bookmark.title.trim();
                      if (rawTitle.isNotEmpty) {
                        final title = depth > 0
                            ? '${'  ' * depth}$rawTitle'
                            : rawTitle;
                        outline.add([title, pageIndex]);
                      }
                    }
                  }
                } catch (_) {
                  // Isolate malformed individual bookmarks so the rest of
                  // the outline still loads.
                }
                try {
                  if (bookmark.count > 0) {
                    collectBookmarks(bookmark, depth + 1);
                  }
                } catch (_) {}
              }
            }

            collectBookmarks(doc.bookmarks, 0);
          }
          reply.send({'result': outline});
        case 'extract':
          final path = message['path'] as String;
          final pageIndex = message['page'] as int;
          final safeOnly = message['safeOnly'] as bool? ?? false;
          final bytes = await loadBytes(path);

          List<String>? paragraphs;
          PdfDocument? doc;
          if (!safeOnly) {
            doc = await loadSyncfusionDoc(path);
            if (doc != null) {
              try {
                paragraphs = extractPageParagraphs(doc, pageIndex);
              } catch (_) {
                paragraphs = null;
              }
            }
          }

          if (paragraphs == null) {
            // Syncfusion was skipped, failed to open, or threw during
            // extraction: safe extractor is authoritative and must propagate
            // encryption / parse / stream decode errors instead of returning [].
            paragraphs = extractWithSafeDoc(bytes, pageIndex);
          } else if (paragraphs.isEmpty) {
            // Syncfusion succeeded with empty text (could be a blank/scanned
            // page, a page whose inherited resources Syncfusion missed, or a
            // corrupt FlateDecode stream that Syncfusion silently swallowed).
            try {
              final fallback = extractWithSafeDoc(bytes, pageIndex);
              if (fallback.isNotEmpty) {
                paragraphs = fallback;
              }
            } on PdfStreamDecodeException catch (e) {
              // Propagate genuine stream corruption (e.g. corrupt FlateDecode
              // swallowed by Syncfusion); tolerate unsupported-filter-only
              // errors since Syncfusion already decoded the page cleanly.
              if (!e.isUnsupportedFilter) rethrow;
            } on PdfEncryptedException {
              // Syncfusion already decrypted this owner-restricted PDF cleanly;
              // keep its valid empty result.
            }
          }

          reply.send({'result': paragraphs});
        default:
          reply.send({'error': 'Unknown op: $op'});
      }
    } on PdfEncryptedException catch (e) {
      reply.send({'error': e.toString(), 'errorType': 'encrypted'});
    } catch (e) {
      reply.send({'error': e.toString()});
    }
  });
}
