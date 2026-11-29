import 'package:path/path.dart' as p;

/// Parsed metadata candidates inferred from an audio filename.
class ParsedFilenameTags {
  final String? title;
  final String? artist;
  final String? album;
  final int? trackNumber;

  const ParsedFilenameTags({
    this.title,
    this.artist,
    this.album,
    this.trackNumber,
  });

  bool get hasAny =>
      (title != null && title!.isNotEmpty) ||
      (artist != null && artist!.isNotEmpty) ||
      (album != null && album!.isNotEmpty) ||
      (trackNumber != null && trackNumber! > 0);
}

/// Smart filename-to-tag parser designed for untagged downloads (e.g. `/Download`).
///
/// Recognizes common naming conventions:
/// - `Artist - Album - 01 - Title.mp3`
/// - `01. Artist - Title.mp3` / `01 - Artist - Title.mp3`
/// - `Artist - Title.mp3`
/// - `01. Title.mp3` / `01 - Title.mp3`
/// Strips common download noise like `(Official Video)`, `[320kbps]`, `_`, etc.
class FilenameTagParser {
  FilenameTagParser._();

  static final RegExp _noiseRegex = RegExp(
    r'[\(\[](?:official\s*(?:music\s*)?(?:video|audio|lyric\s*video)|hd|hq|4k|320\s*kbps|128\s*kbps|flac|mp3|audio|lyrics?)[\)\]]',
    caseSensitive: false,
  );
  static final RegExp _leadingTrackRegex = RegExp(r'^(\d{1,3})\s*[\.\-\)_]\s*(.+)$');

  static String _clean(String raw) {
    var s = raw.replaceAll('_', ' ').replaceAll(_noiseRegex, '').trim();
    s = s.replaceAll(RegExp(r'\s{2,}'), ' ');
    return s.trim();
  }

  static ParsedFilenameTags parse(String filePath) {
    final base = p.basenameWithoutExtension(filePath).trim();
    if (base.isEmpty) return const ParsedFilenameTags();

    var working = _clean(base);
    int? track;

    // 1. Check leading track number: "01. Artist - Title" or "01 - Title"
    final leadMatch = _leadingTrackRegex.firstMatch(working);
    if (leadMatch != null) {
      final parsedTrack = int.tryParse(leadMatch.group(1) ?? '');
      // Avoid misinterpreting a 4-digit year or huge number as track #
      if (parsedTrack != null && parsedTrack > 0 && parsedTrack <= 99) {
        track = parsedTrack;
        working = leadMatch.group(2)!.trim();
      }
    }

    // 2. Split on standard " - " delimiter
    final parts = working
        .split(RegExp(r'\s+[-–—]\s+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    if (parts.length >= 4) {
      // Artist - Album - Track - Title
      final maybeTrack = int.tryParse(parts[2]);
      if (maybeTrack != null && maybeTrack > 0 && maybeTrack <= 99) {
        return ParsedFilenameTags(
          artist: parts[0],
          album: parts[1],
          trackNumber: track ?? maybeTrack,
          title: parts.sublist(3).join(' - '),
        );
      }
      return ParsedFilenameTags(
        artist: parts[0],
        album: parts[1],
        trackNumber: track,
        title: parts.sublist(2).join(' - '),
      );
    }

    if (parts.length == 3) {
      // Check if middle segment is track number: "Artist - 03 - Title"
      final midTrack = int.tryParse(parts[1]);
      if (midTrack != null && midTrack > 0 && midTrack <= 99) {
        return ParsedFilenameTags(
          artist: parts[0],
          trackNumber: track ?? midTrack,
          title: parts[2],
        );
      }
      // Otherwise: "Artist - Album - Title"
      return ParsedFilenameTags(
        artist: parts[0],
        album: parts[1],
        trackNumber: track,
        title: parts[2],
      );
    }

    if (parts.length == 2) {
      // "Artist - Title"
      return ParsedFilenameTags(
        artist: parts[0],
        title: parts[1],
        trackNumber: track,
      );
    }

    return ParsedFilenameTags(
      title: working.isNotEmpty ? working : base,
      trackNumber: track,
    );
  }
}
