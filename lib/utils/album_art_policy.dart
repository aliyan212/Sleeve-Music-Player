import 'dart:io';

import 'package:on_audio_query/on_audio_query.dart';
import 'package:path/path.dart' as p;

/// Policy governing when album-level artwork sharing (sibling borrowing,
/// album cache updates, and folder `cover.jpg` lookups) is safe.
///
/// Prevents untagged tracks living in flat dump folders (such as `/Download`,
/// `/Music`, or `/Telegram Audio`) from inheriting or overwriting another
/// track's artwork, while preserving cohesive sibling artwork borrowing for
/// properly tagged albums.
class AlbumArtPolicy {
  AlbumArtPolicy._();

  static const Set<String> _untaggedAlbumNames = {
    '',
    'unknown',
    'unknown album',
    '<unknown>',
    'none',
    'null',
    'n/a',
    'untitled',
  };

  static const Set<String> _unknownArtistNames = {
    '',
    'unknown',
    'unknown artist',
    '<unknown>',
    'none',
    'null',
  };

  static const Set<String> _genericDumpFolders = {
    'download',
    'downloads',
    'music',
    'audio',
    'songs',
    'mp3',
    'mp3s',
    'tracks',
    'media',
    'documents',
    'bluetooth',
    'telegram',
    'telegram audio',
    'whatsapp audio',
    'whatsapp documents',
    'recordings',
    'voice recorder',
    'soundrecorder',
    'dcim',
    '0',
    'emulated',
    'sdcard',
    'storage',
    'snaptube',
    'newpipe',
    'ytdl',
    'yt-dlp',
    'spotdl',
  };

  static const List<String> _folderCoverNames = [
    'cover.jpg',
    'cover.jpeg',
    'cover.png',
    'folder.jpg',
    'folder.jpeg',
    'folder.png',
    'album.jpg',
    'album.jpeg',
    'album.png',
    'front.jpg',
    'front.jpeg',
    'front.png',
    'artwork.jpg',
    'artwork.png',
  ];

  /// Returns the normalized lowercase parent directory name for [filePath].
  static String parentFolderName(String filePath) {
    if (filePath.isEmpty) return '';
    final normalized = filePath.replaceAll('\\', '/');
    final dir = p.dirname(normalized);
    return p.basename(dir).trim().toLowerCase();
  }

  /// Returns the normalized directory path (forward slashes, no trailing slash).
  static String parentFolderPath(String filePath) {
    if (filePath.isEmpty) return '';
    final normalized = filePath.replaceAll('\\', '/');
    return p.dirname(normalized);
  }

  /// Returns `true` when [folderPath] is a well-known flat/dump folder
  /// (e.g. `Download`, `Music`, `Telegram Audio`) that commonly holds mixed
  /// untagged tracks.
  static bool isGenericDumpFolder(String folderPath) {
    if (folderPath.isEmpty) return true;
    final normalized = folderPath.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
    final name = p.basename(normalized).trim().toLowerCase();
    return name.isEmpty || _genericDumpFolders.contains(name);
  }

  static String _songPath(SongModel song) =>
      (song.getMap['_data'] ?? song.getMap['data'])?.toString() ?? '';

  /// Returns `true` ONLY when [song] belongs to a genuine, explicitly tagged
  /// album rather than an untagged track or Android MediaStore's synthetic
  /// folder-named album (e.g., `album == "Download"`).
  static bool isTrustedAlbum(SongModel song) {
    return isTrustedAlbumMetadata(
      album: song.album,
      artist: song.artist,
      filePath: _songPath(song),
    );
  }

  /// Metadata-only variant of [isTrustedAlbum] for unit testing and pre-save checks.
  static bool isTrustedAlbumMetadata({
    required String? album,
    required String? artist,
    required String filePath,
  }) {
    final albumLower = (album ?? '').trim().toLowerCase();

    // 1. Empty or sentinel album names are never trusted albums.
    if (_untaggedAlbumNames.contains(albumLower)) return false;

    // 2. MediaStore synthesizes the folder name as the album tag when a file
    //    has no album tag (e.g. "Download", "Music", "Telegram Audio").
    if (_genericDumpFolders.contains(albumLower)) return false;

    final folderLower = parentFolderName(filePath);
    final artistLower = (artist ?? '').trim().toLowerCase();
    final hasUnknownArtist = _unknownArtistNames.contains(artistLower);

    // 3. If album name matches the parent folder name AND artist is unknown,
    //    MediaStore almost certainly synthesized the album from the directory.
    if (folderLower.isNotEmpty && albumLower == folderLower && hasUnknownArtist) {
      return false;
    }

    return true;
  }

  /// Whether a song missing embedded artwork is allowed to borrow cover art
  /// from sibling tracks under the same album.
  static bool canBorrowSiblingArtwork(SongModel song) {
    return isTrustedAlbum(song) && (song.albumId ?? 0) > 0;
  }

  /// Returns `true` when [folderPath] is a dedicated single-album directory
  /// (not a generic dump folder, and every known track inside it belongs to
  /// the exact same trusted album).
  static bool isDedicatedAlbumFolder(
    String folderPath,
    Iterable<SongModel> songsInFolder,
  ) {
    if (isGenericDumpFolder(folderPath)) return false;

    final albumKeys = <String>{};
    for (final s in songsInFolder) {
      if (!isTrustedAlbum(s)) return false;
      albumKeys.add((s.album ?? '').trim().toLowerCase());
      if (albumKeys.length > 1) return false;
    }
    return albumKeys.length == 1;
  }

  /// Computes a map of normalized folder paths -> whether each folder is a
  /// dedicated single-album directory safe for `cover.jpg` fallback.
  static Map<String, bool> computeDedicatedAlbumFolders(
    Iterable<SongModel> allSongs,
  ) {
    final byFolder = <String, List<SongModel>>{};
    for (final song in allSongs) {
      final dir = parentFolderPath(_songPath(song));
      if (dir.isEmpty) continue;
      (byFolder[dir] ??= <SongModel>[]).add(song);
    }

    final result = <String, bool>{};
    for (final entry in byFolder.entries) {
      result[entry.key] = isDedicatedAlbumFolder(entry.key, entry.value);
    }
    return result;
  }

  /// Scans generic dump folders present in the user's library for stray
  /// `cover.jpg` / `folder.jpg` files that can contaminate MediaStore artwork.
  static Future<List<File>> findStrayDumpFolderCovers(
    Iterable<SongModel> allSongs,
  ) async {
    final dumpDirs = <String>{};
    for (final song in allSongs) {
      final dir = parentFolderPath(_songPath(song));
      if (dir.isNotEmpty && isGenericDumpFolder(dir)) {
        dumpDirs.add(dir);
      }
    }

    final found = <File>[];
    for (final dirPath in dumpDirs) {
      final dir = Directory(dirPath);
      if (!await dir.exists()) continue;
      for (final name in _folderCoverNames) {
        final candidate = File(p.join(dirPath, name));
        if (await candidate.exists()) {
          found.add(candidate);
        }
      }
    }
    return found;
  }
}
