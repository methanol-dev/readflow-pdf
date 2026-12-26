import 'dart:async';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import '../models/book.dart';
import '../models/bookmark.dart';
import 'book_path_resolver.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static const int maxCachedPages = 2000;
  static const int _pruneTargetPages = 1600;
  static const int _pruneCheckInterval = 50;

  static Database? _database;
  static Future<Database>? _openingDatabase;
  int _cacheWritesSincePrune = 0;

  DatabaseHelper._init();

  Future<Database> get database {
    final existing = _database;
    if (existing != null && existing.isOpen) return Future.value(existing);
    if (existing != null && !existing.isOpen) {
      _database = null;
    }
    return _openingDatabase ??= _initDB('readflow.db').then((db) {
      _database = db;
      return db;
    }).whenComplete(() => _openingDatabase = null);
  }

  Future<void> close() async {
    final opening = _openingDatabase;
    if (opening != null) {
      try {
        await opening;
      } catch (_) {}
    }
    final db = _database;
    _database = null;
    if (db != null && db.isOpen) {
      await db.close();
    }
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 4,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: _createDB,
      onUpgrade: _upgradeDB,
      onDowngrade: onDatabaseDowngradeDelete,
    );
  }

  Future<void> _upgradeDB(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 4) {
      // Clear cached extracted pages (wipes stale or poisoned empty caches).
      await db.delete('page_cache');

      // Migrate legacy absolute paths under `/Documents/books/` (or Windows
      // `\Documents\books\`) to portable relative `books/<filename>` paths.
      final books = await db.query('books', columns: ['id', 'file_path']);
      for (final row in books) {
        final id = row['id'] as int;
        final rawPath = row['file_path'] as String;
        final migrated = BookPathResolver.extractLegacyBooksRelativePath(rawPath);
        if (migrated == null || migrated == rawPath) continue;
        final conflict = await db.query(
          'books',
          columns: ['id'],
          where: 'file_path = ? AND id != ?',
          whereArgs: [migrated, id],
          limit: 1,
        );
        if (conflict.isEmpty) {
          await db.update(
            'books',
            {'file_path': migrated},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      }

      // Deduplicate bookmarks by (book_id, page_index) before adding unique index.
      await db.execute('''
        DELETE FROM bookmarks
        WHERE id NOT IN (
          SELECT MIN(id) FROM bookmarks GROUP BY book_id, page_index
        )
      ''');
      await db.execute('''
        CREATE UNIQUE INDEX IF NOT EXISTS idx_bookmarks_book_page
        ON bookmarks (book_id, page_index)
      ''');
    }
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE books (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        file_path TEXT NOT NULL UNIQUE,
        page_count INTEGER NOT NULL,
        last_read_page INTEGER NOT NULL DEFAULT 0,
        last_read_time INTEGER NOT NULL,
        file_size_bytes INTEGER NOT NULL DEFAULT 0,
        cover_path TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE bookmarks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        book_id INTEGER NOT NULL,
        page_index INTEGER NOT NULL,
        title TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        FOREIGN KEY (book_id) REFERENCES books (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_bookmarks_book_page
      ON bookmarks (book_id, page_index)
    ''');

    await db.execute('''
      CREATE TABLE page_cache (
        book_id INTEGER NOT NULL,
        page_index INTEGER NOT NULL,
        content TEXT NOT NULL,
        PRIMARY KEY (book_id, page_index),
        FOREIGN KEY (book_id) REFERENCES books (id) ON DELETE CASCADE
      )
    ''');
  }

  Future<String> _toStoredPath(String filePath) async {
    final docsDir = await BookPathResolver.getDocsDirPath();
    return BookPathResolver.toStoredPath(filePath, docsDir);
  }

  Book _resolveBookWithDocsDir(Book book, String docsDir) {
    final resolved = BookPathResolver.resolvePath(book.filePath, docsDir);
    return resolved == book.filePath ? book : book.copyWith(filePath: resolved);
  }

  // --- Books ---
  Future<int> insertBook(Book book) async {
    final db = await instance.database;
    final storedPath = await _toStoredPath(book.filePath);
    final data = book.copyWith(filePath: storedPath).toMap();

    // Update-if-exists in a transaction preserves the book's `id` so child
    // bookmarks/page_cache rows are never orphaned or cascade-deleted.
    return db.transaction((txn) async {
      final existingByPath = await txn.query(
        'books',
        columns: ['id'],
        where: 'file_path = ?',
        whereArgs: [storedPath],
        limit: 1,
      );
      if (existingByPath.isNotEmpty) {
        final existingId = existingByPath.first['id'] as int;
        final updateData = Map<String, dynamic>.from(data)..remove('id');
        await txn.update(
          'books',
          updateData,
          where: 'id = ?',
          whereArgs: [existingId],
        );
        return existingId;
      }

      if (book.id != null) {
        final existingById = await txn.query(
          'books',
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [book.id],
          limit: 1,
        );
        if (existingById.isNotEmpty) {
          final updateData = Map<String, dynamic>.from(data)..remove('id');
          await txn.update(
            'books',
            updateData,
            where: 'id = ?',
            whereArgs: [book.id],
          );
          return book.id!;
        }
      }

      return txn.insert('books', data);
    });
  }

  Future<List<Book>> getBooks() async {
    final db = await instance.database;
    final docsDir = await BookPathResolver.getDocsDirPath();
    final result = await db.query('books', orderBy: 'last_read_time DESC');
    return result
        .map((map) => _resolveBookWithDocsDir(Book.fromMap(map), docsDir))
        .toList();
  }

  Future<Book?> getBook(int id) async {
    final db = await instance.database;
    final result = await db.query('books', where: 'id = ?', whereArgs: [id]);
    if (result.isNotEmpty) {
      final docsDir = await BookPathResolver.getDocsDirPath();
      return _resolveBookWithDocsDir(Book.fromMap(result.first), docsDir);
    }
    return null;
  }

  Future<Book?> getBookByPath(String path) async {
    final db = await instance.database;
    final docsDir = await BookPathResolver.getDocsDirPath();
    final storedPath = BookPathResolver.toStoredPath(path, docsDir);
    var result = await db.query(
      'books',
      where: 'file_path = ?',
      whereArgs: [storedPath],
      limit: 1,
    );
    if (result.isEmpty && storedPath != path) {
      result = await db.query(
        'books',
        where: 'file_path = ?',
        whereArgs: [path],
        limit: 1,
      );
    }
    if (result.isNotEmpty) {
      return _resolveBookWithDocsDir(Book.fromMap(result.first), docsDir);
    }
    return null;
  }

  Future<int> updateProgress(int bookId, int pageIndex) async {
    if (bookId <= 0 || pageIndex < 0) return 0;
    final db = await instance.database;
    return await db.update(
      'books',
      {
        'last_read_page': pageIndex,
        'last_read_time': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  Future<int> deleteBook(int id) async {
    final db = await instance.database;
    return db.transaction((txn) async {
      await txn.delete('page_cache', where: 'book_id = ?', whereArgs: [id]);
      await txn.delete('bookmarks', where: 'book_id = ?', whereArgs: [id]);
      return txn.delete('books', where: 'id = ?', whereArgs: [id]);
    });
  }

  // --- Bookmarks ---
  Future<int> insertBookmark(Bookmark bookmark) async {
    if (bookmark.bookId <= 0 || bookmark.pageIndex < 0) return 0;
    final db = await instance.database;
    return await db.insert(
      'bookmarks',
      bookmark.toMap(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<List<Bookmark>> getBookmarks(int bookId) async {
    final db = await instance.database;
    final result = await db.query(
      'bookmarks',
      where: 'book_id = ?',
      whereArgs: [bookId],
      orderBy: 'page_index ASC',
    );
    return result.map((map) => Bookmark.fromMap(map)).toList();
  }

  Future<int> deleteBookmark(int id) async {
    final db = await instance.database;
    return await db.delete('bookmarks', where: 'id = ?', whereArgs: [id]);
  }

  // --- Page Cache ---
  Future<void> cachePage(int bookId, int pageIndex, String content) async {
    if (bookId <= 0 || pageIndex < 0) return;
    final db = await instance.database;
    await db.insert(
      'page_cache',
      {
        'book_id': bookId,
        'page_index': pageIndex,
        'content': content,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await _prunePageCacheIfNeeded(db, bookId);
  }

  Future<void> _prunePageCacheIfNeeded(Database db, int currentBookId) async {
    _cacheWritesSincePrune++;
    if (_cacheWritesSincePrune < _pruneCheckInterval) return;
    _cacheWritesSincePrune = 0;

    final countResult =
        await db.rawQuery('SELECT COUNT(*) AS cnt FROM page_cache');
    final total = Sqflite.firstIntValue(countResult) ?? 0;
    if (total <= maxCachedPages) return;

    final toDelete = total - _pruneTargetPages;
    // Evict oldest rows from other books first, preserving the active book's
    // recently cached pages unless the active book alone exceeds the cap.
    await db.rawDelete(
      '''
      DELETE FROM page_cache
      WHERE rowid IN (
        SELECT rowid FROM page_cache
        ORDER BY CASE WHEN book_id = ? THEN 1 ELSE 0 END ASC, rowid ASC
        LIMIT ?
      )
      ''',
      [currentBookId, toDelete],
    );
  }

  Future<String?> getCachedPage(int bookId, int pageIndex) async {
    if (bookId <= 0 || pageIndex < 0) return null;
    final db = await instance.database;
    final result = await db.query(
      'page_cache',
      columns: ['content'],
      where: 'book_id = ? AND page_index = ?',
      whereArgs: [bookId, pageIndex],
      limit: 1,
    );
    return result.isEmpty ? null : result.first['content'] as String;
  }
}
