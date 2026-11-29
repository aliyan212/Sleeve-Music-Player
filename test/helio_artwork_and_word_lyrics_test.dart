import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:music_player/services/settings_service.dart';
import 'package:music_player/ui/shared/fast_artwork_widget.dart';
import 'package:music_player/utils/album_art_policy.dart';
import 'package:music_player/utils/filename_tag_parser.dart';
import 'package:music_player/utils/lyrics.dart';

SongModel _makeSong({
  required int id,
  required String path,
  String? album,
  String? artist,
  int? albumId,
}) {
  return SongModel(<dynamic, dynamic>{
    '_id': id,
    '_data': path,
    'title': 'Song $id',
    'artist': artist,
    'album': album,
    'album_id': albumId ?? 100,
    'duration': 180000,
  });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    clearArtworkCache();
  });

  group('AlbumArtPolicy — untagged / Download folder isolation', () {
    test('rejects untagged and synthetic MediaStore dump-folder albums', () {
      final downloadSong = _makeSong(
        id: 1,
        path: '/storage/emulated/0/Download/random_track.mp3',
        album: 'Download',
        artist: '<unknown>',
      );
      final unknownSong = _makeSong(
        id: 2,
        path: '/storage/emulated/0/Music/track2.mp3',
        album: 'Unknown Album',
        artist: 'Some Artist',
      );
      final telegramSong = _makeSong(
        id: 3,
        path: '/storage/emulated/0/Telegram/Telegram Audio/clip.mp3',
        album: 'Telegram Audio',
        artist: 'Artist',
      );
      final synthFolderSong = _makeSong(
        id: 4,
        path: '/storage/emulated/0/MyMix/track.mp3',
        album: 'MyMix',
        artist: '<unknown>',
      );

      expect(AlbumArtPolicy.isTrustedAlbum(downloadSong), isFalse);
      expect(AlbumArtPolicy.canBorrowSiblingArtwork(downloadSong), isFalse);
      expect(AlbumArtPolicy.isTrustedAlbum(unknownSong), isFalse);
      expect(AlbumArtPolicy.isTrustedAlbum(telegramSong), isFalse);
      expect(AlbumArtPolicy.isTrustedAlbum(synthFolderSong), isFalse);
    });

    test('preserves cohesive sibling borrowing for properly tagged albums', () {
      final albumTrack = _makeSong(
        id: 10,
        path: '/storage/emulated/0/Music/Daft Punk/Discovery/01 One More Time.flac',
        album: 'Discovery',
        artist: 'Daft Punk',
        albumId: 555,
      );
      expect(AlbumArtPolicy.isTrustedAlbum(albumTrack), isTrue);
      expect(AlbumArtPolicy.canBorrowSiblingArtwork(albumTrack), isTrue);
    });

    test('isDedicatedAlbumFolder distinguishes album directories from dump folders', () {
      final dumpSongs = [
        _makeSong(
          id: 1,
          path: '/storage/emulated/0/Download/a.mp3',
          album: 'Discovery',
          artist: 'Daft Punk',
        ),
      ];
      expect(
        AlbumArtPolicy.isDedicatedAlbumFolder('/storage/emulated/0/Download', dumpSongs),
        isFalse,
      );

      final albumDirSongs = [
        _makeSong(
          id: 2,
          path: '/storage/emulated/0/Music/Discovery/01.flac',
          album: 'Discovery',
          artist: 'Daft Punk',
        ),
        _makeSong(
          id: 3,
          path: '/storage/emulated/0/Music/Discovery/02.flac',
          album: 'Discovery',
          artist: 'Daft Punk',
        ),
      ];
      expect(
        AlbumArtPolicy.isDedicatedAlbumFolder(
          '/storage/emulated/0/Music/Discovery',
          albumDirSongs,
        ),
        isTrue,
      );

      final mixedDirSongs = [
        ...albumDirSongs,
        _makeSong(
          id: 4,
          path: '/storage/emulated/0/Music/Discovery/other.flac',
          album: 'Random Access Memories',
          artist: 'Daft Punk',
        ),
      ];
      expect(
        AlbumArtPolicy.isDedicatedAlbumFolder(
          '/storage/emulated/0/Music/Discovery',
          mixedDirSongs,
        ),
        isFalse,
      );
    });
  });

  group('FastArtworkWidget — canonical tiers & type-safe eviction', () {
    test('canonicalArtworkSize normalizes arbitrary sizes into 2 tiers', () {
      expect(canonicalArtworkSize(150), equals(kThumbArtworkSize));
      expect(canonicalArtworkSize(220), equals(kThumbArtworkSize));
      expect(canonicalArtworkSize(400), equals(kThumbArtworkSize));
      expect(canonicalArtworkSize(500), equals(kFullArtworkSize));
      expect(canonicalArtworkSize(900), equals(kFullArtworkSize));
    });

    test('evictArtworkCache respects ArtworkType so AUDIO_42 does not evict ALBUM_42', () {
      final audioBytes = Uint8List.fromList([1, 2, 3, 4]);
      final albumBytes = Uint8List.fromList([5, 6, 7, 8]);

      storeCachedArtworkBytesByKey(
        getArtworkKey(42, ArtworkType.AUDIO, kThumbArtworkSize),
        kThumbArtworkSize,
        audioBytes,
      );
      storeCachedArtworkBytesByKey(
        getArtworkKey(42, ArtworkType.ALBUM, kThumbArtworkSize),
        kThumbArtworkSize,
        albumBytes,
      );

      evictArtworkCache(42, type: ArtworkType.AUDIO);

      expect(hasCachedArtworkBytes(42, type: ArtworkType.AUDIO), isFalse);
      expect(hasCachedArtworkBytes(42, type: ArtworkType.ALBUM), isTrue);
    });
  });

  group('LyricsHelper — Enhanced LRC word sync, TTML & timestamp shifting', () {
    test('parses word-by-word Enhanced LRC with explicit end-cap timestamp', () {
      const elrc = '''
[00:12.30]<00:12.30>Hello <00:12.80>world<00:13.40>
[00:15.00]<00:15.00>Sec<00:15.25>ond <00:15.60>line<00:16.20>
''';
      final doc = LyricsHelper.parseDocument(elrc);
      expect(doc.syncMode, equals(LyricsSyncMode.word));
      expect(doc.isWordSynced, isTrue);
      expect(doc.lines.length, equals(2));

      final line0 = doc.lines[0];
      expect(line0.content, equals('Hello world'));
      expect(line0.words.length, equals(2));
      expect(line0.words[0].text, equals('Hello '));
      expect(line0.words[0].startMs, equals(12300));
      expect(line0.words[0].endMs, equals(12800));
      expect(line0.words[1].text, equals('world'));
      expect(line0.words[1].startMs, equals(12800));
      expect(line0.words[1].endMs, equals(13400));

      // Syllable-level tokens preserve zero injected spaces
      final line1 = doc.lines[1];
      expect(line1.content, equals('Second line'));
      expect(line1.words.length, equals(3));
      expect(line1.content.substring(line1.words[0].charStart, line1.words[0].charEnd), 'Sec');
      expect(line1.content.substring(line1.words[1].charStart, line1.words[1].charEnd), 'ond ');
    });

    test('supports multi-timestamp LRC lines, [offset:] header, and translations', () {
      const lrc = '''
[offset:500]
[00:10.00][01:00.00]Chorus line
[00:20.00]Primary lyric
[00:20.00]Translated lyric
''';
      final doc = LyricsHelper.parseDocument(lrc);
      expect(doc.syncMode, equals(LyricsSyncMode.line));
      expect(doc.offsetMs, equals(500));
      expect(doc.lines.length, equals(3));
      // Offset +500 shifts earlier by 500ms
      expect(doc.lines[0].startMs, equals(9500));
      expect(doc.lines[1].startMs, equals(19500));
      expect(doc.lines[1].content, equals('Primary lyric'));
      expect(doc.lines[1].translation, equals('Translated lyric'));
      expect(doc.lines[2].startMs, equals(59500));
    });

    test('parses TTML word-synced document', () {
      const ttml = '''
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
  <body>
    <div>
      <p begin="00:00:05.000" end="00:00:07.500" ttm:agent="v1">
        <span begin="00:00:05.000" end="00:00:06.100">Hello</span>
        <span begin="00:00:06.200" end="00:00:07.500">Sleeve</span>
      </p>
    </div>
  </body>
</tt>
''';
      final doc = LyricsHelper.parseDocument(ttml);
      expect(doc.isWordSynced, isTrue);
      expect(doc.lines.length, equals(1));
      expect(doc.lines.first.content, equals('Hello Sleeve'));
      expect(doc.lines.first.words.length, equals(2));
      expect(doc.lines.first.words[0].startMs, equals(5000));
      expect(doc.lines.first.words[1].endMs, equals(7500));
    });

    test('shiftLrcTimings shifts both line [...] and word <...> timestamps', () {
      const input = '[00:01.000]<00:01.000>One <00:01.500>Two<00:02.000>';
      final shifted = LyricsHelper.shiftLrcTimings(input, 500);
      expect(shifted, equals('[00:01.500]<00:01.500>One <00:02.000>Two<00:02.500>'));

      final clamped = LyricsHelper.shiftLrcTimings(input, -5000);
      expect(clamped, equals('[00:00.000]<00:00.000>One <00:00.000>Two<00:00.000>'));
    });
  });

  group('FilenameTagParser', () {
    test('parses Artist - Title and strips download noise', () {
      final parsed = FilenameTagParser.parse(
        '/storage/emulated/0/Download/Daft Punk - Instant Crush (Official Audio) [320kbps].mp3',
      );
      expect(parsed.artist, equals('Daft Punk'));
      expect(parsed.title, equals('Instant Crush'));
    });

    test('parses leading track number with artist and title', () {
      final parsed = FilenameTagParser.parse(
        '/storage/emulated/0/Music/04. Radiohead - Weird Fishes.flac',
      );
      expect(parsed.trackNumber, equals(4));
      expect(parsed.artist, equals('Radiohead'));
      expect(parsed.title, equals('Weird Fishes'));
    });
  });

  group('SettingsService PerformanceProfile & opt-in audio badge', () {
    test('defaults to smooth profile with audio quality badge opt-in (false)', () async {
      await SettingsService.instance.init();
      expect(SettingsService.instance.performanceProfile, equals(PerformanceProfile.smooth));
      expect(SettingsService.instance.reduceBlur, isTrue);
      expect(SettingsService.instance.disableArtworkPulse, isTrue);
      expect(SettingsService.instance.animateMeshBackground, isTrue);
      expect(SettingsService.instance.showAudioQualityBadge, isFalse);

      await SettingsService.instance.setPerformanceProfile(PerformanceProfile.ultraLite);
      expect(SettingsService.instance.animateMeshBackground, isFalse);

      await SettingsService.instance.setPerformanceProfile(PerformanceProfile.standard);
      expect(SettingsService.instance.reduceBlur, isFalse);
      expect(SettingsService.instance.disableArtworkPulse, isFalse);
    });
  });
}
