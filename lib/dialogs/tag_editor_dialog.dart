
import 'dart:async';

import 'package:audiotags/audiotags.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/local_audio_scanner.dart';
import '../services/app_state_controller.dart';
import '../ui/shared/fast_artwork_widget.dart';
import '../utils/album_art_policy.dart';
import '../utils/cover_art_utils.dart';
import '../utils/filename_tag_parser.dart';
import '../utils/tag_write_access.dart';


class TagEditorDialog extends StatefulWidget {
  final SongModel song;
  final VoidCallback onSaved;
  final ValueChanged<SongModel>? onSongUpdated;
  final Future<void> Function(Future<void> Function())?
  runWithPlaybackSuspended;

  const TagEditorDialog({
    super.key,
    required this.song,
    required this.onSaved,
    this.onSongUpdated,
    this.runWithPlaybackSuspended,
  });

  @override
  State<TagEditorDialog> createState() => _TagEditorDialogState();
}

class _TagEditorDialogState extends State<TagEditorDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _artistController;
  late final TextEditingController _albumController;
  late final TextEditingController _albumArtistController;
  late final TextEditingController _composerController;
  late final TextEditingController _lyricistController;
  late final TextEditingController _yearController;
  late final TextEditingController _genreController;
  late final TextEditingController _trackController;
  late final TextEditingController _trackTotalController;
  late final TextEditingController _discNumberController;
  late final TextEditingController _discTotalController;

  bool _isSaving = false;

  Uint8List? _newCoverBytes;
  MimeType? _newCoverMime;
  bool _removeCoverRequested = false;

  bool _matchesString(String? actual, String expected) {
    final expectedTrimmed = expected.trim();
    final actualTrimmed = (actual ?? '').trim();
    if (expectedTrimmed.isEmpty) return actualTrimmed.isEmpty;
    return actualTrimmed == expectedTrimmed;
  }

  bool _matchesInt(int? actual, int? expected) {
    if (expected == null) return actual == null || actual == 0;
    return actual == expected;
  }

  int? _normalizeYear(int? value) {
    if (value == null || value <= 0) return null;
    return value;
  }

  int? _normalizeTrack(int? value) {
    if (value == null || value <= 0) return null;
    if (value >= 1000) {
      final track = value % 1000;
      return track > 0 ? track : null;
    }
    return value;
  }

  bool _matchesTrack(int? actual, int? expected) {
    if (expected == null) return actual == null || actual == 0;
    if (actual == expected) return true;
    if (actual != null && actual >= 1000 && actual % 1000 == expected) {
      return true;
    }
    return false;
  }

  Future<void> _scanMedia(String path) async {
    if (kIsWeb) return;
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await OnAudioQuery().scanMedia(path).timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.song.title);
    _artistController = TextEditingController(text: widget.song.artist ?? '');
    _albumController = TextEditingController(text: widget.song.album ?? '');
    _albumArtistController = TextEditingController();
    _composerController = TextEditingController(text: widget.song.composer ?? '');
    _lyricistController = TextEditingController();
    _yearController = TextEditingController();
    _genreController = TextEditingController(text: widget.song.genre ?? '');
    _trackController = TextEditingController();
    _trackTotalController = TextEditingController();
    _discNumberController = TextEditingController();
    _discTotalController = TextEditingController();

    _loadExtraTags();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _artistController.dispose();
    _albumController.dispose();
    _albumArtistController.dispose();
    _composerController.dispose();
    _lyricistController.dispose();
    _yearController.dispose();
    _genreController.dispose();
    _trackController.dispose();
    _trackTotalController.dispose();
    _discNumberController.dispose();
    _discTotalController.dispose();
    super.dispose();
  }

  MimeType _detectMimeType(Uint8List bytes, String? name) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return MimeType.jpeg;
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return MimeType.png;
    }
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return MimeType.gif;
    }
    if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return MimeType.bmp;
    }
    final lower = (name ?? '').toLowerCase();
    if (lower.endsWith('.png')) return MimeType.png;
    if (lower.endsWith('.gif')) return MimeType.gif;
    if (lower.endsWith('.bmp')) return MimeType.bmp;
    if (lower.endsWith('.tif') || lower.endsWith('.tiff')) return MimeType.tiff;
    return MimeType.jpeg;
  }

  Future<void> _pickCoverArt() async {
    if (kIsWeb) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cover editing is not supported on web builds.'),
        ),
      );
      return;
    }

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: true,
        allowMultiple: false,
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not read image bytes. Try a smaller image.'),
          ),
        );
        return;
      }

      final mime = _detectMimeType(bytes, file.name);
      final compressed = await compressCoverArtIfNeeded(bytes);
      if (!mounted) return;
      setState(() {
        _newCoverBytes = compressed;
        _newCoverMime = mime;
        _removeCoverRequested = false;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to pick cover image: $e')));
    }
  }

  Future<void> _loadExtraTags() async {
    try {
      final tag = await AudioTags.read(widget.song.data);
      final id3TextFrames = await readMp3Id3TextFrames(
        widget.song.data,
        ['TCOM', 'TEXT'],
      );
      if (!mounted) return;

      setState(() {
        if (tag != null) {
          final title = (tag.title ?? '').trim();
          if (title.isNotEmpty) _titleController.text = title;

          final artist = (tag.trackArtist ?? '').trim();
          if (artist.isNotEmpty) _artistController.text = artist;

          final album = (tag.album ?? '').trim();
          if (album.isNotEmpty) _albumController.text = album;

          final genre = (tag.genre ?? '').trim();
          if (genre.isNotEmpty) _genreController.text = genre;

          _albumArtistController.text = (tag.albumArtist ?? '').trim();
          final year = _normalizeYear(tag.year);
          final track = _normalizeTrack(tag.trackNumber);
          final trackTotal = _normalizeTrack(tag.trackTotal);
          final disc = _normalizeTrack(tag.discNumber);
          final discTotal = _normalizeTrack(tag.discTotal);

          _yearController.text = year?.toString() ?? '';
          _trackController.text = track?.toString() ?? '';
          _trackTotalController.text = trackTotal?.toString() ?? '';
          _discNumberController.text = disc?.toString() ?? '';
          _discTotalController.text = discTotal?.toString() ?? '';
        }

        final tcom = id3TextFrames['TCOM'];
        if (tcom != null && tcom.isNotEmpty && _composerController.text.isEmpty) {
          _composerController.text = tcom;
        }

        final text = id3TextFrames['TEXT'];
        if (text != null && text.isNotEmpty) {
          _lyricistController.text = text;
        }
      });
    } catch (_) {}
  }

  Future<void> _saveTags() async {
    final ok = await ensureTagWriteAccess(context, widget.song.data);
    if (!ok) return;

    setState(() => _isSaving = true);
    try {
      final run = widget.runWithPlaybackSuspended;

      Future<void> doSave() async {
        final existingTag = await AudioTags.read(widget.song.data);

        final expectedTitle = _titleController.text.trim();
        final expectedArtist = _artistController.text.trim();
        final expectedAlbum = _albumController.text.trim();
        final expectedAlbumArtist = _albumArtistController.text.trim();
        final expectedComposer = _composerController.text.trim();
        final expectedLyricist = _lyricistController.text.trim();
        final expectedGenre = _genreController.text.trim();
        final expectedYear = _normalizeYear(
          int.tryParse(_yearController.text.trim()),
        );
        final expectedTrack = _normalizeTrack(
          int.tryParse(_trackController.text.trim()),
        );
        final expectedTrackTotal = _normalizeTrack(
          int.tryParse(_trackTotalController.text.trim()),
        );
        final expectedDiscNumber = _normalizeTrack(
          int.tryParse(_discNumberController.text.trim()),
        );
        final expectedDiscTotal = _normalizeTrack(
          int.tryParse(_discTotalController.text.trim()),
        );

        // Cover art handling: replace/update the front cover picture.
        var pictures = existingTag?.pictures ?? const <Picture>[];
        final newCover = _newCoverBytes;
        final removeCover = _removeCoverRequested;

        if (removeCover || (newCover != null && newCover.isNotEmpty)) {
          pictures = pictures
              .where((p) => p.pictureType != PictureType.coverFront)
              .toList(growable: true);
        }

        if (!removeCover && newCover != null && newCover.isNotEmpty) {
          final mime = _newCoverMime ?? _detectMimeType(newCover, null);
          pictures.insert(
            0,
            Picture(
              pictureType: PictureType.coverFront,
              mimeType: mime,
              bytes: newCover,
            ),
          );
          // Do NOT write a folder-level cover.jpg on single-song edits: in flat
          // or untagged folders (like /Download), MediaStore would assign that
          // cover.jpg to every other song in the directory.
        }

        final tag = Tag(
          title: expectedTitle,
          trackArtist: expectedArtist,
          album: expectedAlbum,
          albumArtist: expectedAlbumArtist,
          year: expectedYear,
          genre: expectedGenre,
          trackNumber: expectedTrack,
          trackTotal: expectedTrackTotal,
          discNumber: expectedDiscNumber,
          discTotal: expectedDiscTotal,
          lyrics: existingTag?.lyrics,
          duration: existingTag?.duration,
          pictures: pictures,
          bpm: existingTag?.bpm,
        );

        await writeTagsSafelyWithBackup(
          widget.song.data,
          tag,
          composer: expectedComposer,
          lyricist: expectedLyricist,
          verify: () async {
            final verify = await AudioTags.read(widget.song.data);
            final okTitle = _matchesString(verify?.title, expectedTitle);
            final okArtist = _matchesString(
              verify?.trackArtist,
              expectedArtist,
            );
            final okAlbum = _matchesString(verify?.album, expectedAlbum);
            final okAlbumArtist = _matchesString(
              verify?.albumArtist,
              expectedAlbumArtist,
            );
            final okGenre = _matchesString(verify?.genre, expectedGenre);
            final okYear = _matchesInt(verify?.year, expectedYear);
            final okTrack = _matchesTrack(verify?.trackNumber, expectedTrack);
            final okDisc = _matchesTrack(verify?.discNumber, expectedDiscNumber);

            final coverRequested =
                _newCoverBytes != null && _newCoverBytes!.isNotEmpty;
            final coverRemoved = _removeCoverRequested;
            final verifyPictures = verify?.pictures ?? const <Picture>[];
            final hasCoverFront = verifyPictures.any(
              (p) =>
                  p.pictureType == PictureType.coverFront && p.bytes.isNotEmpty,
            );
            final coverOk =
                (coverRequested ? hasCoverFront : true) &&
                (coverRemoved ? !hasCoverFront : true);

            return okTitle &&
                okArtist &&
                okAlbum &&
                okAlbumArtist &&
                okGenre &&
                okYear &&
                okTrack &&
                okDisc &&
                coverOk;
          },
        );

        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          unawaited(_scanMedia(widget.song.data));
        }
      }

      if (run != null) {
        await run(doSave);
      } else {
        await doSave();
      }

      if (!mounted) return;

      // Construct the updated SongModel for instantaneous in-memory UI updates.
      final expectedTitle = _titleController.text.trim();
      final expectedArtist = _artistController.text.trim();
      final expectedAlbum = _albumController.text.trim();
      final expectedAlbumArtist = _albumArtistController.text.trim();
      final expectedComposer = _composerController.text.trim();
      final expectedGenre = _genreController.text.trim();
      final expectedYear = _normalizeYear(int.tryParse(_yearController.text.trim()));
      final expectedTrack = _normalizeTrack(int.tryParse(_trackController.text.trim()));
      final expectedTrackTotal = _normalizeTrack(int.tryParse(_trackTotalController.text.trim()));
      final expectedDisc = _normalizeTrack(int.tryParse(_discNumberController.text.trim()));
      final expectedDiscTotal = _normalizeTrack(int.tryParse(_discTotalController.text.trim()));

      final updatedMap = Map<dynamic, dynamic>.from(widget.song.getMap);
      final originalAdded = AppStateController.instance.dateAddedForSong(widget.song);
      if (originalAdded > 0) {
        updatedMap['date_added'] = originalAdded;
        AppStateController.instance.lockSongDateAdded(widget.song.data, widget.song.id, originalAdded);
      }
      if (expectedTitle.isNotEmpty) updatedMap['title'] = expectedTitle;
      if (expectedArtist.isNotEmpty) updatedMap['artist'] = expectedArtist;
      if (expectedAlbum.isNotEmpty) updatedMap['album'] = expectedAlbum;
      if (expectedAlbumArtist.isNotEmpty) updatedMap['album_artist'] = expectedAlbumArtist;
      if (expectedComposer.isNotEmpty) updatedMap['composer'] = expectedComposer;
      if (expectedGenre.isNotEmpty) updatedMap['genre'] = expectedGenre;
      if (expectedYear != null && expectedYear > 0) updatedMap['year'] = expectedYear;
      if (expectedTrack != null && expectedTrack > 0) {
        updatedMap['track'] = (expectedDisc != null && expectedDisc > 0)
            ? expectedDisc * 1000 + expectedTrack
            : expectedTrack;
        updatedMap['cd_track_number'] = (expectedTrackTotal != null && expectedTrackTotal > 0)
            ? '$expectedTrack/$expectedTrackTotal'
            : '$expectedTrack';
      }
      if (expectedTrackTotal != null && expectedTrackTotal > 0) {
        updatedMap['track_total'] = expectedTrackTotal;
      }
      if (expectedDisc != null && expectedDisc > 0) {
        updatedMap['disc_number'] = (expectedDiscTotal != null && expectedDiscTotal > 0)
            ? '$expectedDisc/$expectedDiscTotal'
            : '$expectedDisc';
      }
      if (expectedDiscTotal != null && expectedDiscTotal > 0) {
        updatedMap['disc_total'] = expectedDiscTotal;
      }

      final updatedSong = SongModel(updatedMap);
      final isTrustedAlbum = AlbumArtPolicy.isTrustedAlbum(updatedSong);
      final safeAlbumId =
          isTrustedAlbum && (updatedSong.albumId ?? 0) > 0 ? updatedSong.albumId : null;

      // Register path and trust state with scanner so untagged/dump-folder tracks
      // never poison shared synthetic albumIds.
      LocalAudioScanner.instance.registerSongPath(updatedSong.id, updatedSong.data);
      LocalAudioScanner.instance.registerSongTrust(updatedSong.id, isTrustedAlbum);
      if (safeAlbumId != null) {
        LocalAudioScanner.instance.registerAlbumRepresentativePath(
          safeAlbumId,
          updatedSong.data,
        );
      }

      // Update in-memory artwork cache immediately (only propagate to ALBUM cache
      // when the song belongs to a genuine tagged album).
      if (_removeCoverRequested) {
        evictArtworkCache(updatedSong.id, type: ArtworkType.AUDIO);
        if (safeAlbumId != null) {
          evictArtworkCache(safeAlbumId, type: ArtworkType.ALBUM);
        }
      } else if (_newCoverBytes != null && _newCoverBytes!.isNotEmpty) {
        updateArtworkCache(
          updatedSong.id,
          _newCoverBytes,
          albumId: safeAlbumId,
        );
      }

      final cs = Theme.of(context).colorScheme;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.pop(context, true);

      widget.onSongUpdated?.call(updatedSong);
      widget.onSaved();

      messenger?.showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(Icons.check_circle_rounded, color: cs.primary, size: 20),
              const SizedBox(width: 12),
              const Text('Tags saved successfully'),
            ],
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final cs = Theme.of(context).colorScheme;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: cs.errorContainer,
          content: Row(
            children: [
              Icon(Icons.error_outline_rounded, color: cs.onErrorContainer, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Failed to save tags: $e',
                  style: TextStyle(color: cs.onErrorContainer),
                ),
              ),
            ],
          ),
          action: SnackBarAction(
            label: 'Settings',
            textColor: cs.onErrorContainer,
            onPressed: openAppSettings,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bgColor = cs.surface;
    // Make the header use the same background so the top bar matches the page.
    final headerBgColor = bgColor;
    final textColor = cs.onSurface;
    final textColorSecondary = cs.onSurfaceVariant;
    final textColorTertiary = cs.onSurfaceVariant.withValues(alpha: 0.72);

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400, maxHeight: 600),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: headerBgColor,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(20),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.edit_rounded, color: textColorSecondary),
                  const SizedBox(width: 12),
                  Text(
                    'Edit Tags',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: textColor,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Infer tags from filename',
                    icon: Icon(Icons.auto_fix_high_rounded, color: cs.primary),
                    onPressed: _isSaving
                        ? null
                        : () {
                            final parsed = FilenameTagParser.parse(widget.song.data);
                            if (!parsed.hasAny) return;
                            HapticFeedback.selectionClick();
                            setState(() {
                              if (parsed.title != null && parsed.title!.isNotEmpty) {
                                _titleController.text = parsed.title!;
                              }
                              if (parsed.artist != null && parsed.artist!.isNotEmpty) {
                                _artistController.text = parsed.artist!;
                              }
                              if (parsed.album != null && parsed.album!.isNotEmpty) {
                                _albumController.text = parsed.album!;
                              }
                              if (parsed.trackNumber != null && parsed.trackNumber! > 0) {
                                _trackController.text = parsed.trackNumber.toString();
                              }
                            });
                            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                              const SnackBar(
                                content: Text('Filled tags from filename'),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                          },
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: textColorTertiary),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            width: 74,
                            height: 74,
                            color: cs.surfaceContainerHighest,
                            child: _removeCoverRequested
                                ? Icon(
                                    Icons.image_rounded,
                                    color: textColorSecondary,
                                  )
                                : (_newCoverBytes != null
                                    ? Image.memory(
                                        _newCoverBytes!,
                                        fit: BoxFit.cover,
                                      )
                                    : FastArtworkWidget(
                                        id: widget.song.id,
                                        type: ArtworkType.AUDIO,
                                        width: 74,
                                        height: 74,
                                        keepOldArtwork: false,
                                        artworkFit: BoxFit.cover,
                                        nullArtworkWidget: Icon(
                                          Icons.image_rounded,
                                          color: textColorSecondary,
                                        ),
                                      )),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Cover Art',
                                style: TextStyle(
                                  color: textColor,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              if (_removeCoverRequested ||
                                  _newCoverBytes != null)
                                Text(
                                  _removeCoverRequested
                                      ? 'Will remove embedded artwork'
                                      : 'New cover selected (will embed into file)',
                                  style: TextStyle(
                                    color: textColorSecondary,
                                    fontSize: 12,
                                  ),
                                ),
                              const SizedBox(height: 10),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    OutlinedButton.icon(
                                      onPressed: _isSaving
                                          ? null
                                          : _pickCoverArt,
                                      icon: const Icon(
                                        Icons.photo_library_rounded,
                                        size: 18,
                                      ),
                                      label: const Text('Change cover'),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: textColorSecondary,
                                        side: BorderSide(
                                          color: cs.outlineVariant,
                                        ),
                                      ),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: _isSaving
                                          ? null
                                          : () {
                                              setState(() {
                                                _newCoverBytes = null;
                                                _newCoverMime = null;
                                                _removeCoverRequested = true;
                                              });
                                            },
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 18,
                                      ),
                                      label: const Text('Remove'),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: cs.error,
                                        side: BorderSide(
                                          color: cs.outlineVariant,
                                        ),
                                      ),
                                    ),
                                    if (_removeCoverRequested ||
                                        _newCoverBytes != null)
                                      TextButton(
                                        onPressed: _isSaving
                                            ? null
                                            : () {
                                                setState(() {
                                                  _newCoverBytes = null;
                                                  _newCoverMime = null;
                                                  _removeCoverRequested = false;
                                                });
                                              },
                                        child: const Text('Use embedded'),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    _buildTextField(
                      _titleController,
                      'Title',
                      Icons.music_note_rounded,
                      context,
                    ),
                    _buildTextField(
                      _artistController,
                      'Artist',
                      Icons.person_rounded,
                      context,
                    ),
                    _buildTextField(
                      _albumController,
                      'Album',
                      Icons.album_rounded,
                      context,
                    ),
                    _buildTextField(
                      _albumArtistController,
                      'Album Artist',
                      Icons.people_rounded,
                      context,
                    ),
                    _buildTextField(
                      _composerController,
                      'Composer',
                      Icons.architecture_rounded,
                      context,
                    ),
                    _buildTextField(
                      _lyricistController,
                      'Lyricist',
                      Icons.history_edu_rounded,
                      context,
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: _buildTextField(
                            _yearController,
                            'Year',
                            Icons.calendar_today_rounded,
                            context,
                            keyboardType: TextInputType.number,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _buildTextField(
                            _genreController,
                            'Genre',
                            Icons.category_rounded,
                            context,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: _buildTextField(
                            _trackController,
                            'Track #',
                            Icons.tag_rounded,
                            context,
                            keyboardType: TextInputType.number,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _buildTextField(
                            _trackTotalController,
                            'Total Tracks',
                            Icons.tag_rounded,
                            context,
                            keyboardType: TextInputType.number,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: _buildTextField(
                            _discNumberController,
                            'Disc #',
                            Icons.album_outlined,
                            context,
                            keyboardType: TextInputType.number,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _buildTextField(
                            _discTotalController,
                            'Total Discs',
                            Icons.album_outlined,
                            context,
                            keyboardType: TextInputType.number,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: textColorSecondary,
                        side: BorderSide(color: cs.outlineVariant),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _isSaving ? null : _saveTags,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: _isSaving
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: cs.onPrimary,
                              ),
                            )
                          : const Text('Save'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTextField(
    TextEditingController controller,
    String label,
    IconData icon,
    BuildContext context, {
    TextInputType? keyboardType,
  }) {
    final cs = Theme.of(context).colorScheme;
    final textColor = cs.onSurface;
    final labelColor = cs.onSurfaceVariant;
    final iconColor = cs.onSurfaceVariant.withValues(alpha: 0.75);

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        style: TextStyle(color: textColor),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(color: labelColor),
          prefixIcon: Icon(icon, color: iconColor, size: 20),
          // Inherit filled, fillColor, and expressive rounded borders from app_theme.dart
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
        ),
      ),
    );
  }
}
