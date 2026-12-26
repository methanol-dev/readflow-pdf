import 'package:flutter_test/flutter_test.dart';
import 'package:readflow/services/tts_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TtsService.chunkTextForSpeech', () {
    test('returns empty list for empty or whitespace-only text', () {
      expect(TtsService.chunkTextForSpeech(''), isEmpty);
      expect(TtsService.chunkTextForSpeech('   \n\t  '), isEmpty);
    });

    test('returns single trimmed chunk when text fits within maxLength', () {
      expect(
        TtsService.chunkTextForSpeech('  Xin chào thế giới.  ', maxLength: 50),
        equals(['Xin chào thế giới.']),
      );
    });

    test('splits >4000 char Vietnamese text along sentence boundaries', () {
      const sentence =
          'Đây là một câu tiếng Việt có đầy đủ dấu thanh để kiểm thử việc chia đoạn văn dài khi đọc sách nói. ';
      final longText = sentence * 60; // ~6000 chars
      expect(longText.length, greaterThan(4000));

      final chunks = TtsService.chunkTextForSpeech(longText, maxLength: 3500);
      expect(chunks.length, greaterThanOrEqualTo(2));
      for (final chunk in chunks) {
        expect(chunk.length, lessThanOrEqualTo(3500));
        expect(chunk.endsWith('.'), isTrue);
      }
      expect(chunks.join(' '), equals(longText.trim()));
    });

    test('respects Vietnamese punctuation (…, !, ?, closing quotes)', () {
      const text =
          'Anh ấy hỏi: “Bạn có khỏe không?” Tôi đáp: “Rất khỏe…” Rồi chúng tôi đi tiếp! Kết thúc.';
      final chunks = TtsService.chunkTextForSpeech(text, maxLength: 40);
      expect(chunks.length, greaterThan(1));
      for (final chunk in chunks) {
        expect(chunk.length, lessThanOrEqualTo(40));
      }
      expect(chunks.first, 'Anh ấy hỏi: “Bạn có khỏe không?”');
      expect(chunks.join(' '), equals(text));
    });

    test('hard-splits unbroken strings >4000 chars without losing characters', () {
      final token = 'A' * 9000;
      final chunks = TtsService.chunkTextForSpeech(token, maxLength: 3500);
      expect(chunks.map((c) => c.length).toList(), equals([3500, 3500, 2000]));
      expect(chunks.join(), equals(token));
    });

    test('never splits a UTF-16 surrogate pair at maxLength boundary', () {
      // '😀' is 2 UTF-16 code units (\uD83D\uDE00). Put it spanning index 9..10.
      const text = '123456789😀abcdef';
      final chunks = TtsService.chunkTextForSpeech(text, maxLength: 10);
      expect(chunks, equals(['123456789', '😀abcdef']));
    });
  });

  group('TtsService speech rate clamping and platform mapping', () {
    test('clampSpeechRate clamps out-of-range and non-finite values', () {
      expect(TtsService.clampSpeechRate(0.1), 0.5);
      expect(TtsService.clampSpeechRate(0.5), 0.5);
      expect(TtsService.clampSpeechRate(1.25), 1.25);
      expect(TtsService.clampSpeechRate(4.0), 2.0);
      expect(TtsService.clampSpeechRate(double.nan), 1.0);
      expect(TtsService.clampSpeechRate(double.infinity), 1.0);
    });

    test('engineRateForPlatform maps Android linearly (rate * 0.5)', () {
      expect(
        TtsService.engineRateForPlatform(0.5, isIOS: false),
        closeTo(0.25, 1e-9),
      );
      expect(
        TtsService.engineRateForPlatform(1.0, isIOS: false),
        closeTo(0.50, 1e-9),
      );
      expect(
        TtsService.engineRateForPlatform(1.5, isIOS: false),
        closeTo(0.75, 1e-9),
      );
      expect(
        TtsService.engineRateForPlatform(2.0, isIOS: false),
        closeTo(1.00, 1e-9),
      );
    });

    test('engineRateForPlatform calibrates iOS around 0.5 (0.35..0.65)', () {
      expect(
        TtsService.engineRateForPlatform(0.5, isIOS: true),
        closeTo(0.35, 1e-9),
      );
      expect(
        TtsService.engineRateForPlatform(1.0, isIOS: true),
        closeTo(0.50, 1e-9),
      );
      expect(
        TtsService.engineRateForPlatform(1.5, isIOS: true),
        closeTo(0.575, 1e-9),
      );
      expect(
        TtsService.engineRateForPlatform(2.0, isIOS: true),
        closeTo(0.65, 1e-9),
      );
    });
  });

  group('TtsState and scoped stop()', () {
    tearDown(() async {
      await TtsService.instance.stop();
    });

    test('TtsState.copyWith can clear bookId and errorMessage to null', () {
      const state = TtsState(
        isPlaying: true,
        bookId: 7,
        currentPage: 3,
        errorMessage: 'Lỗi',
      );
      expect(state.isActive, isTrue);

      final updated = state.copyWith(currentPage: 4);
      expect(updated.bookId, 7);
      expect(updated.errorMessage, 'Lỗi');

      final cleared = updated.copyWith(
        isPlaying: false,
        bookId: null,
        errorMessage: null,
      );
      expect(cleared.isActive, isFalse);
      expect(cleared.bookId, isNull);
      expect(cleared.errorMessage, isNull);
    });

    test('stop(bookId: other) does not stop a different active book', () async {
      TtsService.instance.state.value = const TtsState(
        isPlaying: true,
        bookId: 10,
        currentText: 'Đang đọc sách 10',
      );

      await TtsService.instance.stop(bookId: 99);
      expect(TtsService.instance.state.value.isPlaying, isTrue);
      expect(TtsService.instance.state.value.bookId, 10);

      await TtsService.instance.stop(bookId: 10);
      expect(TtsService.instance.state.value.isPlaying, isFalse);
      expect(TtsService.instance.state.value.bookId, isNull);
      expect(TtsService.instance.state.value.currentText, isEmpty);
    });
  });
}
