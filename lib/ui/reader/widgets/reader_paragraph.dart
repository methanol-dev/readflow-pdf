import 'package:flutter/material.dart';
import '../../../models/reader_settings.dart';
import '../../../services/tts_service.dart';

/// One reflowed paragraph, highlighted and scrolled into view while TTS speaks it.
class ReaderParagraph extends StatefulWidget {
  final String text;
  final int? bookId;
  final int pageIndex;
  final int paragraphIndex;
  final ReaderSettings settings;

  const ReaderParagraph({
    super.key,
    required this.text,
    required this.bookId,
    required this.pageIndex,
    required this.paragraphIndex,
    required this.settings,
  });

  @override
  State<ReaderParagraph> createState() => _ReaderParagraphState();
}

class _ReaderParagraphState extends State<ReaderParagraph> {
  bool _isSpeaking = false;

  @override
  void initState() {
    super.initState();
    _isSpeaking = _computeIsSpeaking(TtsService.instance.state.value);
    TtsService.instance.state.addListener(_onTtsChanged);
    if (_isSpeaking) {
      _scheduleScrollIntoView();
    }
  }

  @override
  void didUpdateWidget(ReaderParagraph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bookId != widget.bookId ||
        oldWidget.pageIndex != widget.pageIndex ||
        oldWidget.paragraphIndex != widget.paragraphIndex) {
      final next = _computeIsSpeaking(TtsService.instance.state.value);
      if (next != _isSpeaking) {
        _isSpeaking = next;
        if (_isSpeaking) _scheduleScrollIntoView();
      }
    }
  }

  @override
  void dispose() {
    TtsService.instance.state.removeListener(_onTtsChanged);
    super.dispose();
  }

  bool _computeIsSpeaking(TtsState tts) {
    return tts.isActive &&
        tts.bookId == widget.bookId &&
        tts.currentPage == widget.pageIndex &&
        tts.currentParagraphIndex == widget.paragraphIndex;
  }

  void _onTtsChanged() {
    final next = _computeIsSpeaking(TtsService.instance.state.value);
    if (next == _isSpeaking) return;
    setState(() => _isSpeaking = next);
    if (next) {
      _scheduleScrollIntoView();
    }
  }

  void _scheduleScrollIntoView() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isSpeaking) return;
      if (Scrollable.maybeOf(context) == null) return;
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 250),
        alignment: 0.3,
        curve: Curves.easeOut,
      );
    });
  }

  static double _contrastRatio(Color a, Color b) {
    final l1 = a.computeLuminance();
    final l2 = b.computeLuminance();
    final lighter = l1 > l2 ? l1 : l2;
    final darker = l1 > l2 ? l2 : l1;
    return (lighter + 0.05) / (darker + 0.05);
  }

  (Color accent, Color highlightBg, Color highlightText) _resolveHighlightColors(
    ReaderSettings settings,
  ) {
    final bg = settings.backgroundColor;
    final isDarkBg =
        ThemeData.estimateBrightnessForColor(bg) == Brightness.dark;
    final preferredAccent =
        isDarkBg ? const Color(0xFF8AB4F8) : const Color(0xFF1565C0);

    final accent = _contrastRatio(preferredAccent, bg) >= 4.5
        ? preferredAccent
        : _contrastRatio(settings.textColor, bg) >= 4.5
            ? settings.textColor
            : (isDarkBg ? Colors.white : Colors.black);

    final highlightBg = accent.withValues(alpha: isDarkBg ? 0.18 : 0.12);
    final blendedBg = Color.alphaBlend(highlightBg, bg);
    final highlightText = _contrastRatio(accent, blendedBg) >= 4.5
        ? accent
        : _contrastRatio(settings.textColor, blendedBg) >= 4.5
            ? settings.textColor
            : (isDarkBg ? Colors.white : Colors.black);

    return (accent, highlightBg, highlightText);
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final (accent, highlightBg, highlightText) =
        _resolveHighlightColors(settings);

    // Keep padding and border geometry constant so toggling highlight never
    // causes line rewrapping or vertical layout jitter.
    return Container(
      margin: EdgeInsets.only(bottom: settings.fontSize * 0.7),
      padding: const EdgeInsets.fromLTRB(10, 4, 8, 4),
      decoration: BoxDecoration(
        color: _isSpeaking ? highlightBg : Colors.transparent,
        borderRadius: const BorderRadius.horizontal(
          right: Radius.circular(8),
        ),
        border: Border(
          left: BorderSide(
            color: _isSpeaking ? accent : Colors.transparent,
            width: 3,
          ),
        ),
      ),
      child: Text(
        widget.text,
        textAlign: settings.isJustified ? TextAlign.justify : TextAlign.start,
        style: TextStyle(
          color: _isSpeaking ? highlightText : settings.textColor,
          fontSize: settings.fontSize,
          height: settings.lineHeightMultiplier,
          fontFamily: settings.fontFamilyName,
        ),
      ),
    );
  }
}
