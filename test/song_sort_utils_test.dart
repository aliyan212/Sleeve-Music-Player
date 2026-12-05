import 'package:flutter_test/flutter_test.dart';
import 'package:on_audio_query/on_audio_query.dart';

import 'package:music_player/data/models/sort_mode.dart';
import 'package:music_player/services/playback_controller.dart';
import 'package:music_player/utils/song_sort_utils.dart';

SongModel _song({
  required int id,
  required String title,
  String artist = 'Radiohead',
  String albumArtist = 'Radiohead',
  String album = 'In Rainbows',
  int year = 2007,
  int? track,
  String? cdTrackNumber,
  String? discNumber,
}) {
  return SongModel(<dynamic, dynamic>{
    '_id': id,
    '_data': '/storage/emulated/0/Music/$id.flac',
    'title': title,
    'artist': artist,
    'album_artist': albumArtist,
    'album': album,
    'album_id': 10,
    'year': year,
    'track': track,
    'cd_track_number': cdTrackNumber,
    'disc_number': discNumber,
    'duration': 200000,
  });
}

void main() {
  group('Disc & Track total parsing and Album Artist / Year sorting', () {
    test('normalizes missing disc and 1/1 disc identically and prefers cd_track_number', () {
      final plainTrack1 = _song(id: 1, title: 'Track 1', track: 1);
      final withTotalsTrack2 = _song(
        id: 2,
        title: 'Track 2',
        track: 0, // MediaStore failed to parse "2/10" into integer TRACK
        cdTrackNumber: '2/10',
        discNumber: '1/1',
      );
      final encodedTrack3 = _song(
        id: 3,
        title: 'Track 3',
        track: 1003,
        discNumber: '1/1',
      );
      final malformedTrack4 = _song(
        id: 4,
        title: 'Track 4',
        track: 12004, // Bogus >50 disc encoding from corrupted scanner
        cdTrackNumber: '4/10',
        discNumber: '1/2',
      );
      final plainTrack5 = _song(id: 5, title: 'Track 5', track: 5);

      expect(discFromSong(plainTrack1), 1);
      expect(discFromSong(withTotalsTrack2), 1);
      expect(discFromSong(encodedTrack3), 1);
      expect(discFromSong(malformedTrack4), 1);

      expect(trackFromSong(plainTrack1), 1);
      expect(trackFromSong(withTotalsTrack2), 2);
      expect(trackFromSong(encodedTrack3), 3);
      expect(trackFromSong(malformedTrack4), 4);
      expect(trackFromSong(plainTrack5), 5);

      final list = [
        plainTrack5,
        malformedTrack4,
        withTotalsTrack2,
        encodedTrack3,
        plainTrack1,
      ]..sort(compareDiscAndTrack);

      expect(list.map((s) => s.id).toList(), [1, 2, 3, 4, 5]);
    });

    test('Album Artist / Year keeps songs with disc/track totals in proper album/track order', () async {
      final controller = PlaybackController();
      addTearDown(controller.player.dispose);

      final s1 = _song(id: 1, title: '15 Step', track: 1, year: 2007);
      final s2WithTotals = _song(
        id: 2,
        title: 'Bodysnatchers',
        track: 0,
        cdTrackNumber: '2/10',
        discNumber: '1/1',
        year: 2007,
      );
      final s3 = _song(id: 3, title: 'Nude', track: 3, year: 2007);
      final laterAlbum = _song(
        id: 4,
        title: 'Burn the Witch',
        album: 'A Moon Shaped Pool',
        track: 1,
        year: 2016,
      );

      controller.songs = [laterAlbum, s3, s2WithTotals, s1];
      await controller.applySort(SortMode.albumArtistYearAsc, forceBuildPlaylist: true);

      expect(controller.songs.map((s) => s.id).toList(), [1, 2, 3, 4]);
    });
  });
}

