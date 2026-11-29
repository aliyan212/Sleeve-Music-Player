import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/playback_controller.dart';
import '../utils/format_utils.dart';
import '../utils/lyrics.dart';
import '../utils/tag_write_access.dart';

enum _LyricsEditorMode { rawText, wordSyncStudio }

class _SyncLineDraft {
  final List<String> words;
  final List<int?> wordStartMs;
  int? lineEndMs;

  _SyncLineDraft(this.words)
      : wordStartMs = List<int?>.filled(words.length, null);

  bool get isComplete =>
      words.isNotEmpty && wordStartMs.every((ms) => ms != null);

  String toEnhancedLrc() {
    if (words.isEmpty) return '';
    final firstMs = wordStartMs.firstWhere((e) => e != null, orElse: () => null);
    if (firstMs == null) return words.join(' ');

    final sb = StringBuffer();
    sb.write(LyricsHelper.formatTimestamp(firstMs, angleBrackets: false));
    for (int i = 0; i < words.length; i++) {
      final ms = wordStartMs[i];
      if (ms != null) {
        sb.write(LyricsHelper.formatTimestamp(ms, angleBrackets: true));
      }
      sb.write(words[i]);
      if (i + 1 < words.length) sb.write(' ');
    }
    if (lineEndMs != null && lineEndMs! > firstMs) {
      sb.write(LyricsHelper.formatTimestamp(lineEndMs!, angleBrackets: true));
    }
    return sb.toString();
  }
}

class LyricsEditorDialog extends StatefulWidget {
  final SongModel song;
  final String? currentLyrics;
  final VoidCallback onSaved;
  final void Function(String lyrics)? onLyricsSaved;
  final Future<void> Function(Future<void> Function())?
  runWithPlaybackSuspended;

  const LyricsEditorDialog({
    super.key,
    required this.song,
    this.currentLyrics,
    required this.onSaved,
    this.onLyricsSaved,
    this.runWithPlaybackSuspended,
  });

  @override
  State<LyricsEditorDialog> createState() => _LyricsEditorDialogState();
}

class _LyricsEditorDialogState extends State<LyricsEditorDialog> {
  late final TextEditingController _lyricsController;

  bool _isSaving = false;
  bool _isSynced = false;
  bool _isWordSynced = false;
  _LyricsEditorMode _mode = _LyricsEditorMode.rawText;

  // Tap-to-Sync Studio state
  List<_SyncLineDraft> _studioLines = [];
  int _cursorLine = 0;
  int _cursorWord = 0;
  bool _lineByLineMode = false;
  bool _slowMode = false;
  final List<({int line, int word, int? prevEnd})> _undoStack = [];
  final ScrollController _studioScrollController = ScrollController();

  static const int _quickShiftMs = 250;

  @override
  void initState() {
    super.initState();
    final initial = widget.currentLyrics ?? '';
    _lyricsController = TextEditingController(text: initial);
    _refreshSyncFlags(initial);

    if (initial.isEmpty) {
      _loadExistingLyrics();
    }
  }

  void _refreshSyncFlags(String text) {
    _isSynced = text.isNotEmpty && LyricsHelper.isLRC(text);
    _isWordSynced = text.isNotEmpty && LyricsHelper.isWordSyncedLRC(text);
  }

  Future<void> _loadExistingLyrics() async {
    final l = await LyricsHelper.getLyrics(widget.song.data);
    if (l != null && l.isNotEmpty && mounted) {
      setState(() {
        _lyricsController.text = l;
        _refreshSyncFlags(l);
      });
    }
  }

  @override
  void dispose() {
    if (_slowMode) {
      playbackController.player.setSpeed(1.0);
    }
    _lyricsController.dispose();
    _studioScrollController.dispose();
    super.dispose();
  }

  Future<void> _importLyricsFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['lrc', 'ttml', 'txt'],
        withData: kIsWeb,
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.first;
      String? content;
      if (picked.bytes != null) {
        content = String.fromCharCodes(picked.bytes!);
      } else if (picked.path != null) {
        content = await File(picked.path!).readAsString();
      }
      if (content == null || content.trim().isEmpty || !mounted) return;
      setState(() {
        _lyricsController.text = content!.trim();
        _refreshSyncFlags(_lyricsController.text);
        _mode = _LyricsEditorMode.rawText;
      });
      HapticFeedback.selectionClick();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to import lyrics file: $e')),
      );
    }
  }

  void _enterStudioMode() {
    final raw = _lyricsController.text.trim();
    if (raw.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Paste or type lyrics first, then open Tap-to-Sync Studio.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Parse existing lines (stripping timestamps cleanly) into word drafts
    final doc = LyricsHelper.parseDocument(raw);
    final drafts = <_SyncLineDraft>[];

    if (doc.isSynced && doc.lines.isNotEmpty) {
      for (final line in doc.lines) {
        final tokens = line.content
            .trim()
            .split(RegExp(r'\s+'))
            .where((t) => t.isNotEmpty)
            .toList();
        if (tokens.isEmpty) continue;
        final draft = _SyncLineDraft(tokens);
        if (line.hasWordTimings && line.words.length == tokens.length) {
          for (int i = 0; i < tokens.length; i++) {
            draft.wordStartMs[i] = line.words[i].startMs;
          }
          draft.lineEndMs = line.endTime?.inMilliseconds;
        }
        drafts.add(draft);
      }
    } else {
      for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
        final cleaned = rawLine
            .replaceAll(RegExp(r'\[[^\]]*\]'), '')
            .replaceAll(RegExp(r'<[^>]*>'), '')
            .trim();
        if (cleaned.isEmpty) continue;
        final tokens = cleaned
            .split(RegExp(r'\s+'))
            .where((t) => t.isNotEmpty)
            .toList();
        if (tokens.isNotEmpty) {
          drafts.add(_SyncLineDraft(tokens));
        }
      }
    }

    if (drafts.isEmpty) return;

    setState(() {
      _studioLines = drafts;
      _cursorLine = 0;
      _cursorWord = 0;
      _undoStack.clear();
      _mode = _LyricsEditorMode.wordSyncStudio;
    });
  }

  void _applyStudioToEditor({bool switchBack = true}) {
    final lrc = _studioLines
        .map((d) => d.toEnhancedLrc())
        .where((s) => s.trim().isNotEmpty)
        .join('\n');
    setState(() {
      _lyricsController.text = lrc;
      _refreshSyncFlags(lrc);
      if (switchBack) {
        _mode = _LyricsEditorMode.rawText;
      }
    });
  }

  void _stampCurrentToken() {
    if (_cursorLine >= _studioLines.length) return;
    final nowMs = playbackController.player.position.inMilliseconds;
    final draft = _studioLines[_cursorLine];
    HapticFeedback.lightImpact();

    setState(() {
      if (_lineByLineMode) {
        _undoStack.add((line: _cursorLine, word: 0, prevEnd: draft.lineEndMs));
        draft.wordStartMs[0] = nowMs;
        for (int i = 1; i < draft.wordStartMs.length; i++) {
          draft.wordStartMs[i] = null;
        }
        _cursorLine = (_cursorLine + 1).clamp(0, _studioLines.length);
        _cursorWord = 0;
      } else {
        _undoStack.add((
          line: _cursorLine,
          word: _cursorWord,
          prevEnd: draft.lineEndMs,
        ));
        draft.wordStartMs[_cursorWord] = nowMs;
        if (_cursorWord + 1 < draft.words.length) {
          _cursorWord++;
        } else {
          _cursorLine = (_cursorLine + 1).clamp(0, _studioLines.length);
          _cursorWord = 0;
        }
      }
    });
  }

  void _stampLineEnd() {
    final targetLine = _cursorWord == 0 && _cursorLine > 0
        ? _cursorLine - 1
        : _cursorLine;
    if (targetLine < 0 || targetLine >= _studioLines.length) return;
    final nowMs = playbackController.player.position.inMilliseconds;
    HapticFeedback.selectionClick();
    setState(() {
      _studioLines[targetLine].lineEndMs = nowMs;
    });
  }

  void _undoLastStamp() {
    if (_undoStack.isEmpty) return;
    final last = _undoStack.removeLast();
    HapticFeedback.selectionClick();
    setState(() {
      _cursorLine = last.line;
      _cursorWord = last.word;
      _studioLines[last.line].wordStartMs[last.word] = null;
      _studioLines[last.line].lineEndMs = last.prevEnd;
    });
    // Rewind 2 seconds so the user can immediately re-stamp on beat!
    final cur = playbackController.player.position;
    final rewindTo = cur > const Duration(seconds: 2)
        ? cur - const Duration(seconds: 2)
        : Duration.zero;
    playbackController.player.seek(rewindTo);
  }

  Future<void> _saveLyrics() async {
    if (_mode == _LyricsEditorMode.wordSyncStudio) {
      _applyStudioToEditor(switchBack: false);
    }

    final ok = await ensureTagWriteAccess(context, widget.song.data);
    if (!ok) return;

    setState(() => _isSaving = true);
    try {
      final run = widget.runWithPlaybackSuspended;
      final expectedLyrics = _lyricsController.text.trim();

      Future<void> doSave() async {
        await LyricsHelper.saveLyrics(widget.song.data, expectedLyrics);
      }

      if (run != null) {
        await run(doSave);
      } else {
        await doSave();
      }

      if (!mounted) return;
      final cs = Theme.of(context).colorScheme;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.pop(context, true);

      widget.onLyricsSaved?.call(expectedLyrics);
      widget.onSaved();

      messenger?.showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(Icons.check_circle_rounded, color: cs.primary, size: 20),
              const SizedBox(width: 12),
              const Text('Lyrics saved successfully'),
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
                  'Failed to save lyrics: $e',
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

  void _insertTimestamp({bool wordTag = false}) {
    final selection = _lyricsController.selection;
    final text = _lyricsController.text;
    final start = selection.start >= 0 ? selection.start : text.length;
    final end = selection.end >= 0 ? selection.end : text.length;

    final nowMs = playbackController.player.position.inMilliseconds;
    final timestamp = LyricsHelper.formatTimestamp(
      nowMs,
      angleBrackets: wordTag,
    );
    final newText = text.replaceRange(start, end, timestamp);

    _lyricsController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(
        offset: start + timestamp.length,
      ),
    );
    setState(() => _refreshSyncFlags(newText));
  }

  void _shiftTimingsByMs(int offsetMs) {
    if (!_isSynced) {
      final cs = Theme.of(context).colorScheme;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(
                Icons.info_outline_rounded,
                color: cs.onTertiaryContainer,
                size: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Timing shift works for synced (LRC) lyrics only',
                  style: TextStyle(color: cs.onTertiaryContainer),
                ),
              ),
            ],
          ),
          backgroundColor: cs.tertiaryContainer,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final text = _lyricsController.text;
    final shifted = LyricsHelper.shiftLrcTimings(text, offsetMs);

    _lyricsController.value = _lyricsController.value.copyWith(
      text: shifted,
      selection: TextSelection.collapsed(offset: shifted.length),
      composing: TextRange.empty,
    );

    HapticFeedback.selectionClick();
    setState(() => _refreshSyncFlags(shifted));
  }

  Future<void> _showCustomShiftDialog() async {
    if (!_isSynced) {
      final cs = Theme.of(context).colorScheme;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(
                Icons.info_outline_rounded,
                color: cs.onTertiaryContainer,
                size: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Timing shift works for synced (LRC) lyrics only',
                  style: TextStyle(color: cs.onTertiaryContainer),
                ),
              ),
            ],
          ),
          backgroundColor: cs.tertiaryContainer,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final controller = TextEditingController(text: '0.25');
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? Colors.white : Colors.black87;
    final textColorSecondary = isDark ? Colors.white70 : Colors.black54;
    final fillColor = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.04);

    final result = await showDialog<double>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Shift lyric timings'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Shifts both line [mm:ss.xxx] and word <mm:ss.xxx> tags. Example: -0.25',
                style: TextStyle(color: textColorSecondary),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                style: TextStyle(color: textColor),
                decoration: InputDecoration(
                  hintText: '0.25',
                  filled: true,
                  fillColor: fillColor,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final raw = controller.text.trim().replaceAll(',', '.');
                final seconds = double.tryParse(raw);
                Navigator.pop(ctx, seconds);
              },
              child: const Text('Apply'),
            ),
          ],
        );
      },
    );

    if (result == null) return;

    final offsetMs = (result * 1000).round();
    if (offsetMs == 0) return;
    _shiftTimingsByMs(offsetMs);
  }

  Widget _buildStudioView(ColorScheme cs) {
    final player = playbackController.player;
    final isDone = _cursorLine >= _studioLines.length;

    return Column(
      children: [
        // Compact live playback transport bar for tapping on-beat
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          color: cs.surfaceContainerHigh,
          child: Row(
            children: [
              IconButton.filledTonal(
                tooltip: 'Rewind 3s',
                icon: const Icon(Icons.replay_5_rounded, size: 20),
                onPressed: () {
                  final cur = player.position;
                  final target = cur > const Duration(seconds: 3)
                      ? cur - const Duration(seconds: 3)
                      : Duration.zero;
                  player.seek(target);
                },
              ),
              const SizedBox(width: 6),
              StreamBuilder<PlayerState>(
                stream: player.playerStateStream,
                builder: (context, snap) {
                  final playing = (snap.data?.playing ?? player.playing) &&
                      (snap.data?.processingState ?? player.processingState) !=
                          ProcessingState.completed;
                  return IconButton.filled(
                    tooltip: playing ? 'Pause' : 'Play',
                    icon: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    ),
                    onPressed: () => playing ? player.pause() : player.play(),
                  );
                },
              ),
              const SizedBox(width: 8),
              StreamBuilder<Duration>(
                stream: player.positionStream,
                builder: (context, snap) {
                  final pos = snap.data ?? player.position;
                  return Text(
                    formatTime(pos.inMilliseconds),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: cs.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  );
                },
              ),
              const Spacer(),
              FilterChip(
                label: Text(_slowMode ? '0.75×' : '1.0×'),
                selected: _slowMode,
                onSelected: (v) {
                  setState(() => _slowMode = v);
                  player.setSpeed(v ? 0.75 : 1.0);
                },
              ),
              const SizedBox(width: 6),
              FilterChip(
                label: Text(_lineByLineMode ? 'Line' : 'Word'),
                selected: !_lineByLineMode,
                onSelected: (isWord) {
                  setState(() {
                    _lineByLineMode = !isWord;
                    _cursorWord = 0;
                  });
                },
              ),
            ],
          ),
        ),

        // Interactive tappable token list
        Expanded(
          child: ListView.builder(
            controller: _studioScrollController,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            itemCount: _studioLines.length,
            itemBuilder: (context, lineIdx) {
              final draft = _studioLines[lineIdx];
              final isCurrentLine = lineIdx == _cursorLine;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isCurrentLine
                      ? cs.primaryContainer.withValues(alpha: 0.25)
                      : cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isCurrentLine
                        ? cs.primary
                        : cs.outlineVariant.withValues(alpha: 0.35),
                    width: isCurrentLine ? 1.5 : 1,
                  ),
                ),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: List.generate(draft.words.length, (wIdx) {
                    final stamped = draft.wordStartMs[wIdx] != null;
                    final isTarget = isCurrentLine &&
                        (_lineByLineMode ? wIdx == 0 : wIdx == _cursorWord);
                    return GestureDetector(
                      onTap: () {
                        setState(() {
                          _cursorLine = lineIdx;
                          _cursorWord = _lineByLineMode ? 0 : wIdx;
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: isTarget
                              ? cs.primary
                              : stamped
                                  ? cs.secondaryContainer
                                  : cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          draft.words[wIdx],
                          style: TextStyle(
                            color: isTarget
                                ? cs.onPrimary
                                : stamped
                                    ? cs.onSecondaryContainer
                                    : cs.onSurfaceVariant,
                            fontWeight:
                                isTarget || stamped ? FontWeight.w700 : FontWeight.w500,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              );
            },
          ),
        ),

        // Bottom Tap-to-Sync thumb deck
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            border: Border(
              top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.3)),
            ),
          ),
          child: Row(
            children: [
              IconButton.outlined(
                tooltip: 'Undo & Rewind 2s',
                onPressed: _undoStack.isEmpty ? null : _undoLastStamp,
                icon: const Icon(Icons.undo_rounded),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: 'Mark Line End',
                onPressed: _stampLineEnd,
                icon: const Icon(Icons.stop_circle_outlined),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: isDone ? null : _stampCurrentToken,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  icon: const Icon(Icons.touch_app_rounded),
                  label: Text(
                    isDone
                        ? 'All Synced!'
                        : (_lineByLineMode
                            ? 'STAMP LINE (${_cursorLine + 1}/${_studioLines.length})'
                            : 'STAMP "${_studioLines[_cursorLine].words[_cursorWord]}"'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final keyboardOpen = MediaQuery.of(context).viewInsets.bottom > 0.0;

    final bgColor = cs.surface;
    final headerBgColor = bgColor;
    final subHeaderBgColor = cs.surfaceContainerLow;
    final textColor = cs.onSurface;
    final textColorSecondary = cs.onSurfaceVariant;
    final textColorTertiary = cs.onSurfaceVariant.withValues(alpha: 0.72);
    final textAreaBg = cs.surfaceContainerLow;
    final textAreaBorder = cs.outlineVariant.withValues(alpha: 0.45);

    return Dialog.fullscreen(
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          backgroundColor: headerBgColor,
          elevation: 0,
          scrolledUnderElevation: 0,
          automaticallyImplyLeading: false,
          titleSpacing: 16,
          title: Row(
            children: [
              Icon(Icons.lyrics_rounded, color: textColorSecondary),
              const SizedBox(width: 12),
              Text(
                'Edit Lyrics',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: textColor,
                ),
              ),
            ],
          ),
          actions: [
            if (_isSynced)
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                    color: _isWordSynced
                        ? cs.primaryContainer
                        : cs.secondaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _isWordSynced ? 'WORD SYNC' : 'SYNCED',
                    style: TextStyle(
                      color: _isWordSynced
                          ? cs.onPrimaryContainer
                          : cs.onSecondaryContainer,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            IconButton(
              icon: Icon(Icons.close, color: textColorTertiary),
              onPressed: () => Navigator.pop(context),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              // Mode switcher + toolbar
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: keyboardOpen && !isLandscape ? 6 : 8,
                ),
                color: subHeaderBgColor,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.song.title,
                            style: TextStyle(
                              color: textColorSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                        const SizedBox(width: 8),
                        SegmentedButton<_LyricsEditorMode>(
                          segments: const [
                            ButtonSegment(
                              value: _LyricsEditorMode.rawText,
                              icon: Icon(Icons.text_fields_rounded, size: 16),
                              label: Text('Text'),
                            ),
                            ButtonSegment(
                              value: _LyricsEditorMode.wordSyncStudio,
                              icon: Icon(Icons.touch_app_rounded, size: 16),
                              label: Text('Sync Studio'),
                            ),
                          ],
                          selected: {_mode},
                          showSelectedIcon: false,
                          style: SegmentedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          onSelectionChanged: (selection) {
                            final next = selection.first;
                            if (next == _mode) return;
                            if (next == _LyricsEditorMode.wordSyncStudio) {
                              _enterStudioMode();
                            } else {
                              _applyStudioToEditor(switchBack: true);
                            }
                          },
                        ),
                      ],
                    ),
                    if (_mode == _LyricsEditorMode.rawText) ...[
                      const SizedBox(height: 4),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton.icon(
                              onPressed: _importLyricsFile,
                              icon: const Icon(Icons.file_open_outlined, size: 18),
                              label: const Text('Import .lrc/.ttml'),
                              style: TextButton.styleFrom(
                                foregroundColor: cs.primary,
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () => _insertTimestamp(wordTag: false),
                              icon: const Icon(Icons.timer_outlined, size: 18),
                              label: const Text('[Line]'),
                              style: TextButton.styleFrom(
                                foregroundColor: textColorTertiary,
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () => _insertTimestamp(wordTag: true),
                              icon: const Icon(Icons.bolt_rounded, size: 18),
                              label: const Text('<Word>'),
                              style: TextButton.styleFrom(
                                foregroundColor: textColorTertiary,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Shift -0.25s',
                              onPressed: _isSynced
                                  ? () => _shiftTimingsByMs(-_quickShiftMs)
                                  : null,
                              icon: Icon(
                                Icons.remove_circle_outline_rounded,
                                color: textColorTertiary,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Shift +0.25s',
                              onPressed: _isSynced
                                  ? () => _shiftTimingsByMs(_quickShiftMs)
                                  : null,
                              icon: Icon(
                                Icons.add_circle_outline_rounded,
                                color: textColorTertiary,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Custom shift…',
                              onPressed: _isSynced
                                  ? _showCustomShiftDialog
                                  : null,
                              icon: Icon(
                                Icons.tune_rounded,
                                color: textColorTertiary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              if (_mode == _LyricsEditorMode.wordSyncStudio)
                Expanded(child: _buildStudioView(cs))
              else
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: textAreaBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: textAreaBorder),
                    ),
                    child: TextField(
                      controller: _lyricsController,
                      maxLines: null,
                      expands: true,
                      style: TextStyle(
                        color: textColor,
                        fontSize: 15,
                        height: 1.55,
                      ),
                      decoration: InputDecoration(
                        hintText:
                            'Enter lyrics here...\n\nLine-synced LRC:\n[00:12.345]First line\n\nWord-by-word Enhanced LRC:\n[00:12.345]<00:12.345>First <00:12.800>line<00:13.400>',
                        hintStyle: TextStyle(
                          color: textColorTertiary.withValues(alpha: 0.5),
                        ),
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.all(16),
                      ),
                      onChanged: (text) {
                        final prevSynced = _isSynced;
                        final prevWord = _isWordSynced;
                        _refreshSyncFlags(text);
                        if (prevSynced != _isSynced || prevWord != _isWordSynced) {
                          setState(() {});
                        }
                      },
                    ),
                  ),
                ),

              SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    keyboardOpen && !isLandscape ? 8 : 12,
                    16,
                    16,
                  ),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: () {
                          _lyricsController.clear();
                          setState(() {
                            _isSynced = false;
                            _isWordSynced = false;
                            _mode = _LyricsEditorMode.rawText;
                          });
                        },
                        style: TextButton.styleFrom(
                          foregroundColor: cs.error,
                        ),
                        child: const Text('Clear'),
                      ),
                      const Spacer(),
                      OutlinedButton(
                        onPressed: () => Navigator.pop(context),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: textColorSecondary,
                          side: BorderSide(color: cs.outlineVariant),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                        ),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        onPressed: _isSaving ? null : _saveLyrics,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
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
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
