import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Normalizes and resolves book file paths so app-managed PDFs survive iOS
/// sandbox container UUID changes across app updates and restores.
class BookPathResolver {
  BookPathResolver._();

  static const String _legacyMarker = '/Documents/books/';

  static String? _cachedDocsDirPath;
  static Future<String>? _pendingDocsDirPath;

  /// Returns the application documents directory path (cached after first lookup).
  static Future<String> getDocsDirPath() {
    final cached = _cachedDocsDirPath;
    if (cached != null) return Future.value(cached);
    return _pendingDocsDirPath ??=
        getApplicationDocumentsDirectory().then((dir) {
      _cachedDocsDirPath = dir.path;
      return dir.path;
    }).whenComplete(() => _pendingDocsDirPath = null);
  }

  /// Overrides or clears the cached documents directory path in tests.
  @visibleForTesting
  static void setDocsDirPathForTesting(String? path) {
    _cachedDocsDirPath = path;
    _pendingDocsDirPath = null;
  }

  /// Converts a path under [docsDirPath] or a legacy absolute path containing
  /// `/Documents/books/` (or `\Documents\books\`) into a normalized POSIX
  /// relative path (e.g. `books/<filename>`). Unrelated external paths are
  /// returned unchanged.
  static String toStoredPath(String filePath, String docsDirPath) {
    if (filePath.isEmpty) return filePath;

    final filePosix = _toPosixSlashes(filePath);
    final docsPosix = _stripTrailingSlashes(_toPosixSlashes(docsDirPath));

    // Already relative -> normalize to POSIX relative path.
    if (!_isAbsolutePath(filePath)) {
      return p.posix.normalize(filePosix);
    }

    // Path inside the current documents directory -> strip docsDirPath prefix.
    if (docsPosix.isNotEmpty) {
      final isWindows = _isWindowsPath(docsDirPath) || _isWindowsPath(filePath);
      final prefix = '$docsPosix/';
      final matchesPrefix = isWindows
          ? filePosix.toLowerCase().startsWith(prefix.toLowerCase())
          : filePosix.startsWith(prefix);
      if (matchesPrefix) {
        final rel = filePosix.substring(prefix.length);
        if (rel.isNotEmpty) {
          return p.posix.normalize(rel);
        }
      }
    }

    // Legacy iOS/desktop path containing `/Documents/books/` (e.g. old sandbox UUID).
    final legacyRel = _extractLegacyBooksRelativePath(filePosix);
    if (legacyRel != null) {
      return legacyRel;
    }

    // Unrelated external path: preserve verbatim.
    return filePath;
  }

  /// Resolves a stored path against [docsDirPath].
  /// - Relative paths (e.g. `books/<filename>`) are joined with [docsDirPath].
  /// - Legacy absolute paths containing `/Documents/books/` (or `\Documents\books\`)
  ///   are transparently repaired to `<docsDirPath>/books/<filename>`.
  /// - Unrelated external absolute paths are returned unchanged.
  static String resolvePath(String storedPath, String docsDirPath) {
    if (storedPath.isEmpty) return storedPath;

    final ctx = _contextFor(docsDirPath);

    // Relative stored path -> resolve against docsDirPath.
    if (!_isAbsolutePath(storedPath)) {
      final relPosix = p.posix.normalize(_toPosixSlashes(storedPath));
      return _joinRelative(ctx, docsDirPath, relPosix);
    }

    // Legacy absolute path containing `/Documents/books/` (or `\Documents\books\`).
    final storedPosix = _toPosixSlashes(storedPath);
    final legacyRel = _extractLegacyBooksRelativePath(storedPosix);
    if (legacyRel != null) {
      return _joinRelative(ctx, docsDirPath, legacyRel);
    }

    // Unrelated external absolute path: preserve verbatim.
    return storedPath;
  }

  /// Extracts a normalized `books/<subpath>` relative path if [path] contains
  /// `/Documents/books/` (or `\Documents\books\`), or returns null otherwise.
  static String? extractLegacyBooksRelativePath(String path) =>
      _extractLegacyBooksRelativePath(_toPosixSlashes(path));

  static String? _extractLegacyBooksRelativePath(String posixPath) {
    final idx = posixPath.lastIndexOf(_legacyMarker);
    if (idx < 0) return null;
    final afterDocs = posixPath.substring(idx + '/Documents/'.length);
    final normalized = p.posix.normalize(afterDocs);
    if (!normalized.startsWith('books/') ||
        normalized.length <= 'books/'.length) {
      return null;
    }
    return normalized;
  }

  static String _joinRelative(
    p.Context ctx,
    String docsDirPath,
    String relPosix,
  ) {
    final segments = relPosix.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return docsDirPath;
    return ctx.joinAll([docsDirPath, ...segments]);
  }

  static String _toPosixSlashes(String path) => path.replaceAll('\\', '/');

  static String _stripTrailingSlashes(String path) {
    var end = path.length;
    while (end > 1 && path.codeUnitAt(end - 1) == 0x2F /* '/' */) {
      end--;
    }
    return path.substring(0, end);
  }

  static bool _isWindowsPath(String path) =>
      path.contains('\\') || RegExp(r'^[a-zA-Z]:').hasMatch(path);

  static bool _isAbsolutePath(String path) {
    if (path.startsWith('/') || path.startsWith('\\\\')) return true;
    return RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(path);
  }

  static p.Context _contextFor(String docsDirPath) =>
      _isWindowsPath(docsDirPath) ? p.windows : p.posix;
}
