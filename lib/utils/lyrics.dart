import 'dart:io';
import 'dart:math' as math;

import 'package:audiotags/audiotags.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../data/models/lyric_models.dart';

export '../data/models/lyric_models.dart';

class LyricsHelper {
  /// Computes companion `.lrc` path matching the audio file name.
  static String getCompanionLrcPath(String audioPath) {
    final dir = p.dirname(audioPath);
    final baseName = p.basenameWithoutExtension(audioPath);
    return p.join(dir, '$baseName.lrc');
  }

  /// Computes companion `.ttml` path (Apple Music / word-by-word XML format).
  static String getCompanionTtmlPath(String audioPath) {
    final dir = p.dirname(audioPath);
    final baseName = p.basenameWithoutExtension(audioPath);
    return p.join(dir, '$baseName.ttml');
  }

  /// Fast retrieval: checks companion `.ttml` first (word-synced), then `.lrc`,
  /// then falls back to embedded audio tag.
  static Future<String?> getLyrics(String path) async {
    // 1. Check companion .ttml file (rich word-by-word format).
    try {
      final ttmlFile = File(getCompanionTtmlPath(path));
      if (await ttmlFile.exists()) {
        final content = await ttmlFile.readAsString();
        if (content.trim().isNotEmpty) {
          return content.trim();
        }
      }
    } catch (_) {}

    // 2. Check companion .lrc file (supports both standard LRC and Enhanced LRC).
    try {
      final lrcFile = File(getCompanionLrcPath(path));
      if (await lrcFile.exists()) {
        final content = await lrcFile.readAsString();
        if (content.trim().isNotEmpty) {
          return content.trim();
        }
      }
    } catch (_) {}

    // 3. Fall back to reading embedded tag.
    return getEmbeddedLyrics(path);
  }

  static Future<String?> getEmbeddedLyrics(String path) async {
    try {
      final tag = await AudioTags.read(path);
      return tag?.lyrics;
    } catch (_) {
      return null;
    }
  }

  /// Saves lyrics to both the companion `.lrc` (or `.ttml`) file and embedded audio tag.
  static Future<void> saveLyrics(String audioPath, String? lyrics) async {
    final trimmed = lyrics?.trim() ?? '';
    final saveAsTtml = trimmed.isNotEmpty && isTTML(trimmed);

    // 1. Write/update companion file.
    try {
      final targetPath = saveAsTtml
          ? getCompanionTtmlPath(audioPath)
          : getCompanionLrcPath(audioPath);
      final file = File(targetPath);
      if (trimmed.isEmpty) {
        if (await file.exists()) await file.delete();
        final altTtml = File(getCompanionTtmlPath(audioPath));
        if (await altTtml.exists()) await altTtml.delete();
      } else {
        await file.writeAsString(trimmed);
      }
    } catch (e) {
      debugPrint('Companion lyrics write warning: $e');
    }

    // 2. Write embedded audio tags.
    try {
      final existingTag = await AudioTags.read(audioPath);
      final newTag = Tag(
        title: existingTag?.title,
        trackArtist: existingTag?.trackArtist,
        album: existingTag?.album,
        albumArtist: existingTag?.albumArtist,
        year: existingTag?.year,
        genre: existingTag?.genre,
        trackNumber: existingTag?.trackNumber,
        trackTotal: existingTag?.trackTotal,
        discNumber: existingTag?.discNumber,
        discTotal: existingTag?.discTotal,
        lyrics: trimmed.isEmpty ? null : trimmed,
        duration: existingTag?.duration,
        pictures: existingTag?.pictures ?? const <Picture>[],
        bpm: existingTag?.bpm,
      );
      await AudioTags.write(audioPath, newTag);
    } catch (e) {
      debugPrint('Embedded lyrics write warning: $e');
    }
  }

  static final RegExp _lineTimestampRegex = RegExp(
    r'\[(\d{1,3}):(\d{2})(?:[\.:](\d{2,3}))?\]',
  );
  static final RegExp _wordTimestampRegex = RegExp(
    r'<(\d{1,3}):(\d{2})(?:[\.:](\d{2,3}))?>',
  );
  static final RegExp _anyTimestampRegex = RegExp(
    r'([\[<])(\d{1,3}):(\d{2})(?:[\.:](\d{2,3}))?([\]>])',
  );
  static final RegExp _offsetTagRegex = RegExp(
    r'^\s*\[offset:\s*([+-]?\d+)\s*\]\s*$',
    caseSensitive: false,
  );

  /// Formats milliseconds into `[mm:ss.xxx]` or `<mm:ss.xxx>`.
  static String formatTimestamp(int ms, {bool angleBrackets = false}) {
    final safe = math.max(0, ms);
    final minutes = safe ~/ 60000;
    final seconds = (safe % 60000) ~/ 1000;
    final millis = safe % 1000;
    final core =
        '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}.'
        '${millis.toString().padLeft(3, '0')}';
    return angleBrackets ? '<$core>' : '[$core]';
  }

  static bool isTTML(String lyrics) {
    final trimmed = lyrics.trimLeft();
    return trimmed.contains('<tt') &&
        trimmed.contains('<p') &&
        trimmed.contains('begin=');
  }

  static bool isWordSyncedLRC(String lyrics) {
    return _wordTimestampRegex.hasMatch(lyrics) || isTTML(lyrics);
  }

  static bool isLRC(String lyrics) =>
      _lineTimestampRegex.hasMatch(lyrics) || isTTML(lyrics);

  static int _parseTimeGroups(String? minStr, String? secStr, String? fracStr) {
    final minutes = int.tryParse(minStr ?? '') ?? 0;
    final seconds = int.tryParse(secStr ?? '') ?? 0;
    final frac = fracStr ?? '000';
    final millis = frac.length == 2
        ? (int.tryParse(frac) ?? 0) * 10
        : (int.tryParse(frac.padRight(3, '0').substring(0, 3)) ?? 0);
    return (minutes * 60000) + (seconds * 1000) + millis;
  }

  /// Shifts all line `[mm:ss.xxx]` AND word `<mm:ss.xxx>` timestamps by [offsetMs].
  /// Negative values shift earlier. Clamps timestamps to >= 0.
  static String shiftLrcTimings(String lrc, int offsetMs) {
    if (lrc.isEmpty || offsetMs == 0) return lrc;

    String shiftToken(Match match) {
      final open = match.group(1) ?? '[';
      final close = match.group(5) ?? ']';
      // Ensure matching bracket pair
      if ((open == '[' && close != ']') || (open == '<' && close != '>')) {
        return match.group(0)!;
      }
      final minutes = int.tryParse(match.group(2) ?? '') ?? 0;
      final seconds = int.tryParse(match.group(3) ?? '') ?? 0;
      final fracRaw = match.group(4);
      final fracLen = fracRaw?.length ?? 3;
      final millis = fracRaw == null
          ? 0
          : (fracLen == 2
              ? (int.tryParse(fracRaw) ?? 0) * 10
              : (int.tryParse(fracRaw.padRight(3, '0').substring(0, 3)) ?? 0));

      final baseMs = (minutes * 60000) + (seconds * 1000) + millis;
      final shiftedMs = math.max(0, baseMs + offsetMs);

      final outMin = shiftedMs ~/ 60000;
      final outSec = (shiftedMs % 60000) ~/ 1000;
      final outMs = shiftedMs % 1000;

      final fracOut = fracLen == 2
          ? (outMs ~/ 10).toString().padLeft(2, '0')
          : outMs.toString().padLeft(3, '0');

      return '$open${outMin.toString().padLeft(2, '0')}:${outSec.toString().padLeft(2, '0')}.$fracOut$close';
    }

    final lines = lrc.split('\n');
    final shiftedLines = lines.map((line) {
      if (!line.contains('[') && !line.contains('<')) return line;
      return line.replaceAllMapped(_anyTimestampRegex, shiftToken);
    }).toList(growable: false);

    return shiftedLines.join('\n');
  }

  /// Parses raw lyrics (TTML, Enhanced LRC word-synced, standard LRC, or plain text)
  /// into a unified [LyricsDocument].
  static LyricsDocument parseDocument(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return LyricsDocument.empty;

    if (isTTML(trimmed)) {
      return _parseTtml(trimmed);
    }
    if (_lineTimestampRegex.hasMatch(trimmed)) {
      return _parseLrcDocument(trimmed);
    }

    return LyricsDocument(
      lines: const <LyricLine>[],
      syncMode: LyricsSyncMode.none,
      rawText: trimmed,
    );
  }

  /// Backward-compatible helper returning parsed [LyricLine]s (now enriched with
  /// [LyricLine.words] when Enhanced LRC or TTML word timestamps are present).
  static List<LyricLine> parseLRC(String lrc) {
    return parseDocument(lrc).lines;
  }

  static LyricsDocument _parseLrcDocument(String lrc) {
    int offsetMs = 0;
    final rawLines = lrc.split(RegExp(r'\r?\n'));

    // 1. Extract optional [offset:+/-ms] header.
    for (final rawLine in rawLines) {
      final om = _offsetTagRegex.firstMatch(rawLine);
      if (om != null) {
        offsetMs = int.tryParse(om.group(1) ?? '') ?? 0;
        break;
      }
    }

    final parsed = <LyricLine>[];
    bool anyWordTimings = false;

    for (final rawLine in rawLines) {
      final lineMatches = _lineTimestampRegex.allMatches(rawLine).toList();
      if (lineMatches.isEmpty) continue;

      // Support multi-timestamp lines: [00:15.00][01:30.00]Chorus text
      final lastLineTagEnd = lineMatches.last.end;
      final body = rawLine.substring(lastLineTagEnd);

      // Parse optional inline <mm:ss.xxx> word/syllable tags.
      final wordMatches = _wordTimestampRegex.allMatches(body).toList();

      for (final lm in lineMatches) {
        final rawLineMs = _parseTimeGroups(lm.group(1), lm.group(2), lm.group(3));
        // Standard LRC spec: positive [offset:] shifts lyrics EARLIER (subtracts from timestamp).
        final lineMs = math.max(0, rawLineMs - offsetMs);

        if (wordMatches.isEmpty) {
          final content = body.trim();
          parsed.add(
            LyricLine(
              Duration(milliseconds: lineMs),
              content,
            ),
          );
          continue;
        }

        // Shift word timestamps relative to multi-timestamp anchor if line had >1 tag.
        final firstLineMs = math.max(
          0,
          _parseTimeGroups(
                lineMatches.first.group(1),
                lineMatches.first.group(2),
                lineMatches.first.group(3),
              ) -
              offsetMs,
        );
        final deltaFromFirst = lineMs - firstLineMs;

        final buffer = StringBuffer();
        final rawTokens = <({int startMs, String text, int charStart, int charEnd})>[];
        int? explicitEndMs;

        // Preserve any leading text before the first <...> tag.
        final leadingText = body.substring(0, wordMatches.first.start);
        if (leadingText.trim().isNotEmpty) {
          final cleanLead = leadingText.trimLeft();
          final cs = buffer.length;
          buffer.write(cleanLead);
          rawTokens.add((
            startMs: lineMs,
            text: cleanLead,
            charStart: cs,
            charEnd: buffer.length,
          ));
        }

        for (int i = 0; i < wordMatches.length; i++) {
          final wm = wordMatches[i];
          final wMs = math.max(
            0,
            _parseTimeGroups(wm.group(1), wm.group(2), wm.group(3)) -
                offsetMs +
                deltaFromFirst,
          );
          final textEnd =
              (i + 1 < wordMatches.length) ? wordMatches[i + 1].start : body.length;
          var tokenText = body.substring(wm.end, textEnd);

          // Trailing empty end-cap tag (e.g. `<00:13.40>` at end of line)
          if (i == wordMatches.length - 1 && tokenText.trim().isEmpty) {
            explicitEndMs = wMs;
            break;
          }

          // Trim only outer newline/trailing spaces on final token
          if (i == wordMatches.length - 1) {
            tokenText = tokenText.trimRight();
          }
          if (rawTokens.isEmpty) {
            tokenText = tokenText.trimLeft();
          }
          if (tokenText.isEmpty) continue;

          final cs = buffer.length;
          buffer.write(tokenText);
          rawTokens.add((
            startMs: wMs,
            text: tokenText,
            charStart: cs,
            charEnd: buffer.length,
          ));
        }

        final fullContent = buffer.toString().trimRight();
        if (rawTokens.isEmpty) {
          parsed.add(LyricLine(Duration(milliseconds: lineMs), fullContent));
          continue;
        }

        anyWordTimings = true;
        final words = <LyricWord>[];
        for (int i = 0; i < rawTokens.length; i++) {
          final cur = rawTokens[i];
          int endMs;
          if (i + 1 < rawTokens.length) {
            endMs = math.max(cur.startMs + 40, rawTokens[i + 1].startMs);
          } else if (explicitEndMs != null && explicitEndMs > cur.startMs) {
            endMs = explicitEndMs;
          } else {
            // Temporary estimate; refined once all lines are sorted.
            endMs = cur.startMs + 650;
          }
          final clampedEndChar = cur.charEnd.clamp(0, fullContent.length);
          final clampedStartChar = cur.charStart.clamp(0, clampedEndChar);
          words.add(
            LyricWord(
              startMs: cur.startMs,
              endMs: endMs,
              text: cur.text,
              charStart: clampedStartChar,
              charEnd: clampedEndChar,
            ),
          );
        }

        parsed.add(
          LyricLine(
            Duration(milliseconds: math.min(lineMs, words.first.startMs)),
            fullContent,
            endTime: explicitEndMs != null
                ? Duration(milliseconds: explicitEndMs)
                : null,
            words: words,
          ),
        );
      }
    }

    parsed.sort((a, b) => a.time.compareTo(b.time));

    // Merge consecutive lines that share the exact same timestamp as primary + translation
    // (common in bilingual .lrc files) and finalize natural line/word end times.
    final merged = <LyricLine>[];
    for (final line in parsed) {
      if (merged.isNotEmpty &&
          merged.last.startMs == line.startMs &&
          merged.last.content.isNotEmpty &&
          line.content.isNotEmpty &&
          merged.last.translation == null &&
          !line.hasWordTimings) {
        merged[merged.length - 1] = merged.last.copyWith(
          translation: line.content,
        );
      } else {
        merged.add(line);
      }
    }

    final finalized = _finalizeEndTimes(merged);
    return LyricsDocument(
      lines: finalized,
      syncMode: finalized.isEmpty
          ? LyricsSyncMode.none
          : (anyWordTimings ? LyricsSyncMode.word : LyricsSyncMode.line),
      offsetMs: offsetMs,
      rawText: lrc,
    );
  }

  /// Parses TTML (`.ttml`, Apple Music / LyricsPlus XML format) with `<p>` lines
  /// and `<span begin="..." end="...">` word timings.
  static LyricsDocument _parseTtml(String ttml) {
    final pRegex = RegExp(
      r'<p\b([^>]*)>([\s\S]*?)</p>',
      caseSensitive: false,
    );
    final spanRegex = RegExp(
      r'<span\b([^>]*)>([\s\S]*?)</span>',
      caseSensitive: false,
    );
    final attrRegex = RegExp(r'([\w:-]+)\s*=\s*"([^"]*)"');

    Map<String, String> parseAttrs(String raw) {
      final out = <String, String>{};
      for (final m in attrRegex.allMatches(raw)) {
        out[m.group(1)!.toLowerCase()] = m.group(2)!;
      }
      return out;
    }

    String decodeEntities(String s) {
      return s
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&#39;', "'")
          .replaceAll('&apos;', "'");
    }

    String stripTags(String s) =>
        decodeEntities(s.replaceAll(RegExp(r'<[^>]+>'), ''));

    final lines = <LyricLine>[];
    bool anyWordTimings = false;

    for (final pm in pRegex.allMatches(ttml)) {
      final attrs = parseAttrs(pm.group(1) ?? '');
      final body = pm.group(2) ?? '';
      final startMs = _parseTtmlClock(attrs['begin']);
      if (startMs == null) continue;
      final endMs = _parseTtmlClock(attrs['end']);

      final agent = attrs['ttm:agent'] ?? '';
      final voice = agent.endsWith('2')
          ? LyricVoiceSide.right
          : LyricVoiceSide.left;

      final spanMatches = spanRegex.allMatches(body).toList();
      final timedSpans = <({int startMs, int endMs, String text})>[];

      for (final sm in spanMatches) {
        final sAttrs = parseAttrs(sm.group(1) ?? '');
        final role = sAttrs['ttm:role'] ?? '';
        if (role == 'x-translation' || role == 'x-roman') continue;
        final ws = _parseTtmlClock(sAttrs['begin']);
        final we = _parseTtmlClock(sAttrs['end']);
        final txt = stripTags(sm.group(2) ?? '');
        if (ws != null && txt.isNotEmpty) {
          timedSpans.add((
            startMs: ws,
            endMs: we ?? (ws + 450),
            text: txt,
          ));
        }
      }

      if (timedSpans.isEmpty) {
        final content = stripTags(body).replaceAll(RegExp(r'\s+'), ' ').trim();
        lines.add(
          LyricLine(
            Duration(milliseconds: startMs),
            content,
            endTime: endMs != null ? Duration(milliseconds: endMs) : null,
            voice: voice,
          ),
        );
        continue;
      }

      anyWordTimings = true;
      final buffer = StringBuffer();
      final words = <LyricWord>[];
      for (int i = 0; i < timedSpans.length; i++) {
        final sp = timedSpans[i];
        // Insert single space between adjacent TTML word spans when neither carries one
        if (i > 0 &&
            !buffer.toString().endsWith(' ') &&
            !sp.text.startsWith(' ')) {
          buffer.write(' ');
        }
        final cs = buffer.length;
        buffer.write(sp.text);
        words.add(
          LyricWord(
            startMs: sp.startMs,
            endMs: math.max(sp.startMs + 40, sp.endMs),
            text: sp.text,
            charStart: cs,
            charEnd: buffer.length,
          ),
        );
      }

      lines.add(
        LyricLine(
          Duration(milliseconds: startMs),
          buffer.toString().trim(),
          endTime: endMs != null
              ? Duration(milliseconds: endMs)
              : Duration(milliseconds: words.last.endMs),
          words: words,
          voice: voice,
        ),
      );
    }

    lines.sort((a, b) => a.time.compareTo(b.time));
    final finalized = _finalizeEndTimes(lines);
    return LyricsDocument(
      lines: finalized,
      syncMode: finalized.isEmpty
          ? LyricsSyncMode.none
          : (anyWordTimings ? LyricsSyncMode.word : LyricsSyncMode.line),
      rawText: ttml,
    );
  }

  /// Parses TTML clock values: `hh:mm:ss.xxx`, `mm:ss.xxx`, `ss.xxx`, or `12.3s`.
  static int? _parseTtmlClock(String? raw) {
    if (raw == null) return null;
    final s = raw.trim();
    if (s.isEmpty) return null;

    if (s.endsWith('ms')) {
      return double.tryParse(s.substring(0, s.length - 2))?.round();
    }
    if (s.endsWith('s')) {
      final sec = double.tryParse(s.substring(0, s.length - 1));
      return sec != null ? (sec * 1000).round() : null;
    }

    final parts = s.split(':');
    if (parts.length == 3) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final sec = double.tryParse(parts[2]) ?? 0.0;
      return ((h * 3600 + m * 60) * 1000) + (sec * 1000).round();
    } else if (parts.length == 2) {
      final m = int.tryParse(parts[0]) ?? 0;
      final sec = double.tryParse(parts[1]) ?? 0.0;
      return (m * 60000) + (sec * 1000).round();
    } else if (parts.length == 1) {
      final sec = double.tryParse(parts[0]);
      return sec != null ? (sec * 1000).round() : null;
    }
    return null;
  }

  /// Refines implicit line end times and final-word end times using the next line's
  /// start timestamp, clamped to avoid stretching the final word across long instrumental breaks.
  static List<LyricLine> _finalizeEndTimes(List<LyricLine> sorted) {
    if (sorted.isEmpty) return const <LyricLine>[];
    final out = <LyricLine>[];

    for (int i = 0; i < sorted.length; i++) {
      final line = sorted[i];
      final nextStart = (i + 1 < sorted.length) ? sorted[i + 1].startMs : null;

      if (line.words.isEmpty) {
        final inferredEnd = line.endTime?.inMilliseconds ??
            (nextStart != null
                ? math.min(nextStart, line.startMs + 8000)
                : line.startMs + 4000);
        out.add(
          line.copyWith(
            endTime: Duration(milliseconds: math.max(line.startMs + 100, inferredEnd)),
          ),
        );
        continue;
      }

      // If last word did not have an explicit end-cap, clamp it cleanly before next line.
      final words = List<LyricWord>.from(line.words);
      final lastWord = words.last;
      int finalEndMs;
      if (line.endTime != null) {
        finalEndMs = math.max(lastWord.startMs + 80, line.endTime!.inMilliseconds);
      } else if (nextStart != null && nextStart > lastWord.startMs) {
        final gap = nextStart - lastWord.startMs;
        // Clamp natural final-word duration to at most 2.4s so long instrumental
        // breaks don't crawl across the last word.
        finalEndMs = lastWord.startMs + math.min(gap, 2400);
      } else {
        finalEndMs = lastWord.startMs + 900;
      }

      words[words.length - 1] = lastWord.copyWith(endMs: finalEndMs);
      out.add(
        line.copyWith(
          endTime: Duration(milliseconds: finalEndMs),
          words: words,
        ),
      );
    }

    return out;
  }
}
