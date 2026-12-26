import 'package:flutter_test/flutter_test.dart';
import 'package:readflow/services/book_path_resolver.dart';

void main() {
  tearDown(() {
    BookPathResolver.setDocsDirPathForTesting(null);
  });

  group('BookPathResolver — iOS sandbox UUID migration', () {
    const oldIosDocs =
        '/var/mobile/Containers/Data/Application/11111111-AAAA-BBBB-CCCC-222222222222/Documents';
    const newIosDocs =
        '/var/mobile/Containers/Data/Application/99999999-DDDD-EEEE-FFFF-888888888888/Documents';

    test('toStoredPath converts current iOS sandbox path to relative books path', () {
      const fullPath = '$oldIosDocs/books/1700000000_dac_nhan_tam.pdf';
      expect(
        BookPathResolver.toStoredPath(fullPath, oldIosDocs),
        'books/1700000000_dac_nhan_tam.pdf',
      );
    });

    test('toStoredPath converts legacy iOS path with rotated UUID to relative path', () {
      const legacyPath = '$oldIosDocs/books/1700000000_story.pdf';
      expect(
        BookPathResolver.toStoredPath(legacyPath, newIosDocs),
        'books/1700000000_story.pdf',
      );
    });

    test('resolvePath resolves relative books path against new iOS container UUID', () {
      expect(
        BookPathResolver.resolvePath('books/1700000000_story.pdf', newIosDocs),
        '$newIosDocs/books/1700000000_story.pdf',
      );
    });

    test('resolvePath transparently repairs legacy iOS absolute path with old UUID', () {
      const legacyPath = '$oldIosDocs/books/1700000000_story.pdf';
      expect(
        BookPathResolver.resolvePath(legacyPath, newIosDocs),
        '$newIosDocs/books/1700000000_story.pdf',
      );
    });

    test('handles trailing slash on docsDirPath', () {
      const fullPath = '$oldIosDocs/books/sample.pdf';
      expect(
        BookPathResolver.toStoredPath(fullPath, '$oldIosDocs/'),
        'books/sample.pdf',
      );
      expect(
        BookPathResolver.resolvePath('books/sample.pdf', '$newIosDocs/'),
        '$newIosDocs/books/sample.pdf',
      );
    });
  });

  group('BookPathResolver — Android app_flutter paths', () {
    const androidDocs = '/data/user/0/com.readflow.app/app_flutter';

    test('toStoredPath strips Android docsDirPath into relative POSIX path', () {
      const fullPath = '$androidDocs/books/1700_book.pdf';
      expect(
        BookPathResolver.toStoredPath(fullPath, androidDocs),
        'books/1700_book.pdf',
      );
    });

    test('resolvePath joins relative path onto Android docsDirPath', () {
      expect(
        BookPathResolver.resolvePath('books/1700_book.pdf', androidDocs),
        '$androidDocs/books/1700_book.pdf',
      );
    });

    test('does not falsely match sibling directory with shared prefix', () {
      const siblingPath =
          '/data/user/0/com.readflow.app/app_flutter_backup/books/1700_book.pdf';
      expect(
        BookPathResolver.toStoredPath(siblingPath, androidDocs),
        siblingPath,
      );
      expect(
        BookPathResolver.resolvePath(siblingPath, androidDocs),
        siblingPath,
      );
    });
  });

  group('BookPathResolver — Windows separators & legacy Windows paths', () {
    const winDocs = r'C:\Users\meth\Documents';
    const otherWinDocs = r'D:\AppData\Documents';

    test('toStoredPath normalizes Windows path under docsDirPath to POSIX relative', () {
      const fullPath = r'C:\Users\meth\Documents\books\1700_vn.pdf';
      expect(
        BookPathResolver.toStoredPath(fullPath, winDocs),
        'books/1700_vn.pdf',
      );
    });

    test('toStoredPath matches Windows docsDirPath case-insensitively', () {
      const fullPath = r'c:\users\meth\documents\books\1700_vn.pdf';
      expect(
        BookPathResolver.toStoredPath(fullPath, winDocs),
        'books/1700_vn.pdf',
      );
    });

    test('toStoredPath converts legacy Windows \\Documents\\books\\ path', () {
      const legacyPath = r'C:\OldUser\Documents\books\1700_vn.pdf';
      expect(
        BookPathResolver.toStoredPath(legacyPath, otherWinDocs),
        'books/1700_vn.pdf',
      );
    });

    test('resolvePath resolves relative and legacy Windows paths using Windows separators', () {
      expect(
        BookPathResolver.resolvePath('books/1700_vn.pdf', winDocs),
        r'C:\Users\meth\Documents\books\1700_vn.pdf',
      );
      expect(
        BookPathResolver.resolvePath(r'books\1700_vn.pdf', winDocs),
        r'C:\Users\meth\Documents\books\1700_vn.pdf',
      );
      expect(
        BookPathResolver.resolvePath(
          r'C:\OldUser\Documents\books\1700_vn.pdf',
          otherWinDocs,
        ),
        r'D:\AppData\Documents\books\1700_vn.pdf',
      );
    });
  });

  group('BookPathResolver — relative, nested, external & edge paths', () {
    const docsDir = '/data/user/0/com.readflow/app_flutter';

    test('normalizes already-relative paths', () {
      expect(
        BookPathResolver.toStoredPath('books/file.pdf', docsDir),
        'books/file.pdf',
      );
      expect(
        BookPathResolver.toStoredPath(r'books\sub\file.pdf', docsDir),
        'books/sub/file.pdf',
      );
      expect(
        BookPathResolver.resolvePath('books/sub/file.pdf', docsDir),
        '$docsDir/books/sub/file.pdf',
      );
    });

    test('leaves unrelated external paths untouched', () {
      const externalPosix = '/storage/emulated/0/Download/sample.pdf';
      const externalWin = r'E:\Downloads\sample.pdf';

      expect(
        BookPathResolver.toStoredPath(externalPosix, docsDir),
        externalPosix,
      );
      expect(
        BookPathResolver.resolvePath(externalPosix, docsDir),
        externalPosix,
      );
      expect(
        BookPathResolver.toStoredPath(externalWin, r'C:\Users\meth\Documents'),
        externalWin,
      );
      expect(
        BookPathResolver.resolvePath(externalWin, r'C:\Users\meth\Documents'),
        externalWin,
      );
    });

    test('handles empty path and rejects traversal in legacy marker', () {
      expect(BookPathResolver.toStoredPath('', docsDir), '');
      expect(BookPathResolver.resolvePath('', docsDir), '');

      const traversal = '/var/mobile/Documents/books/../../etc/passwd';
      expect(
        BookPathResolver.extractLegacyBooksRelativePath(traversal),
        isNull,
      );
    });

    test('getDocsDirPath uses cached override from setDocsDirPathForTesting', () async {
      BookPathResolver.setDocsDirPathForTesting('/mock/docs');
      expect(await BookPathResolver.getDocsDirPath(), '/mock/docs');
    });
  });
}
