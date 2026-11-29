/// Synchronization granularity of a parsed [LyricsDocument].
enum LyricsSyncMode {
  /// Plain unsynced lyrics.
  none,

  /// Standard line-by-line LRC timestamps.
  line,

  /// Word-by-word or syllable-by-syllable timestamps (Enhanced LRC or TTML).
  word,
}

/// Optional vocal alignment / role for duets and background vocals.
enum LyricVoiceSide {
  left,
  right,
  background,
}

/// A single timed word or syllable token inside a [LyricLine].
class LyricWord {
  final int startMs;
  final int endMs;
  final String text;

  /// Character span inside [LyricLine.content] used by [TextPainter.getBoxesForSelection]
  /// so kerning, ligatures, wrapping, RTL, and CJK rendering remain exact.
  final int charStart;
  final int charEnd;

  const LyricWord({
    required this.startMs,
    required this.endMs,
    required this.text,
    required this.charStart,
    required this.charEnd,
  });

  int get durationMs => (endMs - startMs) > 0 ? (endMs - startMs) : 1;

  /// Returns fill progress in `[0.0, 1.0]` at playback time [nowMs].
  double progressAt(int nowMs) {
    if (nowMs <= startMs) return 0.0;
    if (nowMs >= endMs) return 1.0;
    return (nowMs - startMs) / durationMs;
  }

  LyricWord copyWith({
    int? startMs,
    int? endMs,
    String? text,
    int? charStart,
    int? charEnd,
  }) {
    return LyricWord(
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      text: text ?? this.text,
      charStart: charStart ?? this.charStart,
      charEnd: charEnd ?? this.charEnd,
    );
  }
}

/// A single timed lyric line, optionally carrying per-word timings,
/// an explicit end time, a translation line, and vocal alignment.
class LyricLine {
  final Duration time;
  final String content;
  final Duration? endTime;
  final List<LyricWord> words;
  final String? translation;
  final LyricVoiceSide voice;

  const LyricLine(
    this.time,
    this.content, {
    this.endTime,
    this.words = const <LyricWord>[],
    this.translation,
    this.voice = LyricVoiceSide.left,
  });

  int get startMs => time.inMilliseconds;

  int get endMs {
    if (endTime != null) return endTime!.inMilliseconds;
    if (words.isNotEmpty) return words.last.endMs;
    return startMs + 3000;
  }

  bool get hasWordTimings => words.isNotEmpty;

  LyricLine copyWith({
    Duration? time,
    String? content,
    Duration? endTime,
    List<LyricWord>? words,
    String? translation,
    LyricVoiceSide? voice,
  }) {
    return LyricLine(
      time ?? this.time,
      content ?? this.content,
      endTime: endTime ?? this.endTime,
      words: words ?? this.words,
      translation: translation ?? this.translation,
      voice: voice ?? this.voice,
    );
  }
}

/// Complete parsed lyrics representation with detected sync mode.
class LyricsDocument {
  final List<LyricLine> lines;
  final LyricsSyncMode syncMode;
  final int offsetMs;
  final String rawText;

  const LyricsDocument({
    required this.lines,
    required this.syncMode,
    this.offsetMs = 0,
    required this.rawText,
  });

  bool get isSynced => syncMode != LyricsSyncMode.none && lines.isNotEmpty;
  bool get isWordSynced => syncMode == LyricsSyncMode.word && lines.isNotEmpty;

  static const LyricsDocument empty = LyricsDocument(
    lines: <LyricLine>[],
    syncMode: LyricsSyncMode.none,
    rawText: '',
  );
}
