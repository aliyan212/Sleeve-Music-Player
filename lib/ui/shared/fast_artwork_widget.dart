import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:on_audio_query/on_audio_query.dart';
import '../../data/services/caching_service.dart';
import '../../services/local_audio_scanner.dart';

/// Canonical artwork resolution tiers so all list tiles, album grids, mini-player,
/// and palette computations share a crisp thumbnail cache entry without
/// querying MediaStore at 6+ different sizes.
const int kThumbArtworkSize = 360;
const int kFullArtworkSize = 720;

const int _thumbnailCacheMax = 260;
const int _highResCacheMax = 14;

const MethodChannel _artworkMediaStoreChannel = MethodChannel(
  'com.example.music_player/media_store',
);

/// Maps arbitrary caller-requested sizes into the 2 canonical tiers.
int canonicalArtworkSize(int requestedSize) {
  return requestedSize > 400 ? kFullArtworkSize : kThumbArtworkSize;
}

String getArtworkKey(int id, ArtworkType type, int size) =>
    '${type.name}_${id}_${canonicalArtworkSize(size)}';

LinkedHashMap<String, Uint8List?> artworkCacheForSize(int size) {
  return canonicalArtworkSize(size) > 400 ? highResCache : thumbnailCache;
}

Uint8List? peekCachedArtworkBytesByKey(String key, int size) {
  final cache = artworkCacheForSize(size);
  if (!cache.containsKey(key)) return null;
  final cached = cache.remove(key);
  cache[key] = cached;
  return cached;
}

void storeCachedArtworkBytesByKey(String key, int size, Uint8List? bytes) {
  final canonical = canonicalArtworkSize(size);
  final cache = artworkCacheForSize(canonical);
  final maxEntries = canonical > 400 ? _highResCacheMax : _thumbnailCacheMax;
  cache.remove(key);
  cache[key] = bytes;
  while (cache.length > maxEntries) {
    cache.remove(cache.keys.first);
  }
}

/// Targeted invalidation event so editing 1 track only refreshes the widgets
/// displaying that track/album instead of rebuilding every visible tile.
class ArtworkInvalidationEvent {
  final bool clearAll;
  final int? id;
  final ArtworkType? type;
  final int? albumId;

  const ArtworkInvalidationEvent({
    this.clearAll = false,
    this.id,
    this.type,
    this.albumId,
  });

  bool affects(int widgetId, ArtworkType widgetType, int? fallbackId, ArtworkType? fallbackType) {
    if (clearAll) return true;
    if (id != null && widgetId == id && (type == null || widgetType == type)) {
      return true;
    }
    if (albumId != null && albumId! > 0) {
      if (widgetId == albumId && widgetType == ArtworkType.ALBUM) return true;
      if (fallbackId == albumId && (fallbackType ?? ArtworkType.ALBUM) == ArtworkType.ALBUM) {
        return true;
      }
    }
    return false;
  }
}

final StreamController<ArtworkInvalidationEvent> _artworkInvalidationController =
    StreamController<ArtworkInvalidationEvent>.broadcast();

Stream<ArtworkInvalidationEvent> get artworkInvalidationStream =>
    _artworkInvalidationController.stream;

final ValueNotifier<int> artworkRevisionNotifier = ValueNotifier<int>(0);
final ValueNotifier<ArtworkInvalidationEvent?> _lastInvalidationNotifier =
    ValueNotifier<ArtworkInvalidationEvent?>(null);

void notifyArtworkChanged([ArtworkInvalidationEvent? event]) {
  final resolved = event ?? const ArtworkInvalidationEvent(clearAll: true);
  artworkRevisionNotifier.value++;
  _lastInvalidationNotifier.value = resolved;
  if (!_artworkInvalidationController.isClosed) {
    _artworkInvalidationController.add(resolved);
  }
}

bool _cacheKeyMatches(String key, int id, {ArtworkType? type}) {
  final parts = key.split('_');
  if (parts.length < 2) return false;
  if (parts[1] != id.toString()) return false;
  if (type != null && parts[0] != type.name) return false;
  return true;
}

void evictArtworkCache(int id, {ArtworkType? type}) {
  thumbnailCache.removeWhere((k, _) => _cacheKeyMatches(k, id, type: type));
  highResCache.removeWhere((k, _) => _cacheKeyMatches(k, id, type: type));
  _inFlightArtwork.removeWhere((k, _) => _cacheKeyMatches(k, id, type: type));
  notifyArtworkChanged(ArtworkInvalidationEvent(id: id, type: type));
}

void clearArtworkCache() {
  thumbnailCache.clear();
  highResCache.clear();
  _inFlightArtwork.clear();
  notifyArtworkChanged(const ArtworkInvalidationEvent(clearAll: true));
}

void updateArtworkCache(int id, Uint8List? bytes, {int? albumId}) {
  thumbnailCache.removeWhere(
    (k, _) => _cacheKeyMatches(k, id, type: ArtworkType.AUDIO),
  );
  highResCache.removeWhere(
    (k, _) => _cacheKeyMatches(k, id, type: ArtworkType.AUDIO),
  );
  _inFlightArtwork.removeWhere(
    (k, _) => _cacheKeyMatches(k, id, type: ArtworkType.AUDIO),
  );

  if (albumId != null && albumId > 0) {
    thumbnailCache.removeWhere(
      (k, _) => _cacheKeyMatches(k, albumId, type: ArtworkType.ALBUM),
    );
    highResCache.removeWhere(
      (k, _) => _cacheKeyMatches(k, albumId, type: ArtworkType.ALBUM),
    );
    _inFlightArtwork.removeWhere(
      (k, _) => _cacheKeyMatches(k, albumId, type: ArtworkType.ALBUM),
    );
  }

  if (bytes != null && bytes.isNotEmpty) {
    storeCachedArtworkBytesByKey(
      getArtworkKey(id, ArtworkType.AUDIO, kThumbArtworkSize),
      kThumbArtworkSize,
      bytes,
    );
    storeCachedArtworkBytesByKey(
      getArtworkKey(id, ArtworkType.AUDIO, kFullArtworkSize),
      kFullArtworkSize,
      bytes,
    );
    thumbnailCache['${ArtworkType.AUDIO.name}_$id'] = bytes;
    highResCache['${ArtworkType.AUDIO.name}_$id'] = bytes;
    if (albumId != null && albumId > 0) {
      storeCachedArtworkBytesByKey(
        getArtworkKey(albumId, ArtworkType.ALBUM, kThumbArtworkSize),
        kThumbArtworkSize,
        bytes,
      );
      storeCachedArtworkBytesByKey(
        getArtworkKey(albumId, ArtworkType.ALBUM, kFullArtworkSize),
        kFullArtworkSize,
        bytes,
      );
      thumbnailCache['${ArtworkType.ALBUM.name}_$albumId'] = bytes;
      highResCache['${ArtworkType.ALBUM.name}_$albumId'] = bytes;
    }
  }
  notifyArtworkChanged(
    ArtworkInvalidationEvent(
      id: id,
      type: ArtworkType.AUDIO,
      albumId: albumId,
    ),
  );
}

bool hasCachedArtworkBytes(
  int id, {
  ArtworkType type = ArtworkType.AUDIO,
  int size = kThumbArtworkSize,
}) {
  final canonical = canonicalArtworkSize(size);
  return artworkCacheForSize(canonical)
      .containsKey(getArtworkKey(id, type, canonical));
}

Uint8List? peekCachedArtworkBytes(
  int id, {
  ArtworkType type = ArtworkType.AUDIO,
  int size = kThumbArtworkSize,
}) {
  final canonical = canonicalArtworkSize(size);
  final exact = peekCachedArtworkBytesByKey(
    getArtworkKey(id, type, canonical),
    canonical,
  );
  if (exact != null && exact.isNotEmpty) return exact;

  // Multi-resolution fallback: if requested tier isn't cached yet,
  // immediately return the other tier so there are no blank frames.
  final legacyKey = '${type.name}_$id';
  final thumbLegacy = thumbnailCache[legacyKey];
  if (thumbLegacy != null && thumbLegacy.isNotEmpty) return thumbLegacy;
  final highLegacy = highResCache[legacyKey];
  if (highLegacy != null && highLegacy.isNotEmpty) return highLegacy;

  final altTier = canonical == kThumbArtworkSize
      ? kFullArtworkSize
      : kThumbArtworkSize;
  final other = peekCachedArtworkBytesByKey(
    getArtworkKey(id, type, altTier),
    altTier,
  );
  if (other != null && other.isNotEmpty) return other;

  return null;
}

final Map<String, Future<Uint8List?>> _inFlightArtwork = {};
final Map<String, List<bool Function()?>> _inFlightDemanders = {};
final OnAudioQuery _sharedAudioQuery = OnAudioQuery();

/// LIFO concurrency scheduler capping simultaneous native MediaStore / embedded
/// artwork decodes so rapid fling scrolling never floods the Binder threadpool
/// or stalls the UI/raster threads, prioritizing the newest on-screen tiles.
class _ArtworkLoadQueue {
  static const int _maxConcurrent = 4;
  int _active = 0;
  final List<_QueuedArtworkTask> _pending = <_QueuedArtworkTask>[];

  Future<Uint8List?> schedule(
    Future<Uint8List?> Function() work, {
    bool Function()? isStillNeeded,
  }) {
    final completer = Completer<Uint8List?>();
    _pending.add(_QueuedArtworkTask(work, completer, isStillNeeded));
    _pump();
    return completer.future;
  }

  void _pump() {
    while (_active < _maxConcurrent && _pending.isNotEmpty) {
      // LIFO: serve the most recently visible tiles first during fast scroll.
      final task = _pending.removeLast();
      if (task.isStillNeeded != null && !task.isStillNeeded!()) {
        task.completer.complete(null);
        continue;
      }
      _active++;
      task.work().then(
        (bytes) {
          _active--;
          if (!task.completer.isCompleted) {
            task.completer.complete(bytes);
          }
          _pump();
        },
        onError: (Object err, StackTrace st) {
          _active--;
          if (!task.completer.isCompleted) {
            task.completer.complete(null);
          }
          _pump();
        },
      );
    }
  }
}

class _QueuedArtworkTask {
  final Future<Uint8List?> Function() work;
  final Completer<Uint8List?> completer;
  final bool Function()? isStillNeeded;

  _QueuedArtworkTask(this.work, this.completer, this.isStillNeeded);
}

final _ArtworkLoadQueue _artworkLoadQueue = _ArtworkLoadQueue();

Future<Uint8List?> _extractAndroidEmbeddedArtwork(
  String filePath,
  int maxDimension,
  int quality,
) async {
  try {
    final result = await _artworkMediaStoreChannel.invokeMethod<Uint8List?>(
      'extractEmbeddedArtwork',
      {
        'path': filePath,
        'maxDimension': maxDimension,
        'quality': quality,
      },
    );
    return (result != null && result.isNotEmpty) ? result : null;
  } catch (_) {
    return null;
  }
}

Future<Uint8List?> queryArtworkBytesCached(
  int id, {
  ArtworkType type = ArtworkType.AUDIO,
  int size = kThumbArtworkSize,
  int quality = 80,
  bool Function()? isStillNeeded,
}) async {
  final canonical = canonicalArtworkSize(size);
  final key = getArtworkKey(id, type, canonical);
  if (artworkCacheForSize(canonical).containsKey(key)) {
    return peekCachedArtworkBytesByKey(key, canonical);
  }
  if (_inFlightArtwork.containsKey(key)) {
    (_inFlightDemanders[key] ??= <bool Function()?>[]).add(isStillNeeded);
    return _inFlightArtwork[key];
  }

  final demanders = <bool Function()?>[isStillNeeded];
  _inFlightDemanders[key] = demanders;

  final future = _artworkLoadQueue.schedule(
    isStillNeeded: () {
      // Run if any caller did not supply a cancellation predicate or is still active.
      for (final check in demanders) {
        if (check == null || check()) return true;
      }
      return false;
    },
    () async {
      Uint8List? bytes;

      if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
        bytes = await LocalAudioScanner.instance.getArtworkBytes(id, type: type);
      } else {
        // For untagged / flat-folder tracks on Android (e.g. inside /Download),
        // bypass MediaStore's album_id-shared thumbnail cache and read ONLY the
        // track's own embedded artwork so sibling files in the same dump folder
        // never contaminate each other.
        final isUntrustedAudio =
            type == ArtworkType.AUDIO &&
            !LocalAudioScanner.instance.isSongTrustedAlbum(id);

        if (isUntrustedAudio) {
          final path = LocalAudioScanner.instance.getSongPath(id);
          if (path != null && path.isNotEmpty) {
            bytes = await _extractAndroidEmbeddedArtwork(
              path,
              canonical,
              quality,
            );
          }
          // Fallback to Dart tag reader only if native channel wasn't available
          // (e.g. during unit/widget tests or unsupported containers).
          if (bytes == null && path != null && path.isNotEmpty) {
            bytes = await LocalAudioScanner.instance.getArtworkBytes(
              id,
              type: ArtworkType.AUDIO,
            );
          }
        } else {
          try {
            bytes = await _sharedAudioQuery.queryArtwork(
              id,
              type,
              size: canonical,
              quality: quality,
            );
          } catch (_) {}

          // If Android MediaStore had no artwork, attempt direct embedded/local fallback.
          if (bytes == null || bytes.isEmpty) {
            final path = type == ArtworkType.AUDIO
                ? LocalAudioScanner.instance.getSongPath(id)
                : null;
            if (path != null && path.isNotEmpty) {
              bytes = await _extractAndroidEmbeddedArtwork(
                path,
                canonical,
                quality,
              );
            }
            if (bytes == null || bytes.isEmpty) {
              bytes = await LocalAudioScanner.instance.getArtworkBytes(
                id,
                type: type,
              );
            }
          }
        }
      }

      storeCachedArtworkBytesByKey(key, canonical, bytes);
      _inFlightArtwork.remove(key);
      return bytes;
    },
  );

  _inFlightArtwork[key] = future;
  future.whenComplete(() {
    if (identical(_inFlightArtwork[key], future)) {
      _inFlightArtwork.remove(key);
      _inFlightDemanders.remove(key);
    }
  });
  return future;
}

class FastArtworkWidget extends StatefulWidget {
  final int id;
  final ArtworkType type;
  final int? fallbackId;
  final ArtworkType? fallbackType;
  final double width;
  final double height;
  final Widget nullArtworkWidget;
  final int size;
  final int quality;
  final BoxFit artworkFit;
  final bool keepOldArtwork;
  final bool animateTransition;

  /// When true, renders already-cached bytes synchronously without firing a
  /// network/MediaStore fetch until this flips to false (keeps the widget tree
  /// and `Image` state intact during route opening morphs with zero flash).
  final bool deferFetch;

  const FastArtworkWidget({
    super.key,
    required this.id,
    required this.type,
    this.fallbackId,
    this.fallbackType,
    required this.width,
    required this.height,
    required this.nullArtworkWidget,
    this.size = kThumbArtworkSize,
    this.quality = 90,
    this.artworkFit = BoxFit.cover,
    this.keepOldArtwork = true,
    this.animateTransition = true,
    this.deferFetch = false,
  });

  @override
  State<FastArtworkWidget> createState() => _FastArtworkWidgetState();
}

class _FastArtworkWidgetState extends State<FastArtworkWidget> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _lastInvalidationNotifier.addListener(_onInvalidationChanged);
    _bytes = peekCachedArtworkBytes(
      widget.id,
      type: widget.type,
      size: widget.size,
    );
    if (_bytes == null && canonicalArtworkSize(widget.size) > 400) {
      _bytes = peekCachedArtworkBytes(
        widget.id,
        type: widget.type,
        size: kThumbArtworkSize,
      );
    }
    if (_bytes == null && widget.fallbackId != null && widget.fallbackId! > 0) {
      _bytes = peekCachedArtworkBytes(
        widget.fallbackId!,
        type: widget.fallbackType ?? ArtworkType.ALBUM,
        size: widget.size,
      );
    }
    if (!widget.deferFetch) {
      _fetchArtwork();
    }
  }

  @override
  void dispose() {
    _lastInvalidationNotifier.removeListener(_onInvalidationChanged);
    super.dispose();
  }

  void _onInvalidationChanged() {
    final event = _lastInvalidationNotifier.value;
    if (event == null || !mounted) return;
    if (!event.affects(
      widget.id,
      widget.type,
      widget.fallbackId,
      widget.fallbackType,
    )) {
      return;
    }
    if (!widget.deferFetch) {
      _fetchArtwork();
    }
  }

  @override
  void didUpdateWidget(covariant FastArtworkWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id ||
        oldWidget.type != widget.type ||
        oldWidget.fallbackId != widget.fallbackId ||
        oldWidget.fallbackType != widget.fallbackType ||
        oldWidget.key != widget.key) {
      if (!widget.keepOldArtwork) {
        setState(() => _bytes = null);
      }
      if (!widget.deferFetch) {
        _fetchArtwork();
      }
    } else if (oldWidget.deferFetch && !widget.deferFetch) {
      _fetchArtwork();
    }
  }

  void _fetchArtwork() {
    final key = getArtworkKey(widget.id, widget.type, widget.size);
    if (hasCachedArtworkBytes(
      widget.id,
      type: widget.type,
      size: widget.size,
    )) {
      final cached = peekCachedArtworkBytes(
        widget.id,
        type: widget.type,
        size: widget.size,
      );
      if (cached != null && cached.isNotEmpty) {
        if (!identical(_bytes, cached)) {
          setState(() => _bytes = cached);
        }
        return;
      }
    }

    queryArtworkBytesCached(
      widget.id,
      type: widget.type,
      size: widget.size,
      quality: widget.quality,
      isStillNeeded: () =>
          mounted && getArtworkKey(widget.id, widget.type, widget.size) == key,
    ).then((bytes) {
      if (!mounted) return;
      if (getArtworkKey(widget.id, widget.type, widget.size) != key) return;
      if (bytes != null && bytes.isNotEmpty) {
        if (!identical(_bytes, bytes)) {
          setState(() => _bytes = bytes);
        }
        return;
      }

      // If primary artwork returned no bytes, try sibling/album fallback ONLY if provided.
      if (widget.fallbackId != null && widget.fallbackId! > 0) {
        final fbType = widget.fallbackType ?? ArtworkType.ALBUM;
        final fbKey = getArtworkKey(widget.fallbackId!, fbType, widget.size);
        if (hasCachedArtworkBytes(
          widget.fallbackId!,
          type: fbType,
          size: widget.size,
        )) {
          final fbCached = peekCachedArtworkBytes(
            widget.fallbackId!,
            type: fbType,
            size: widget.size,
          );
          if (fbCached != null && fbCached.isNotEmpty) {
            if (!identical(_bytes, fbCached)) {
              setState(() => _bytes = fbCached);
            }
            return;
          }
        }
        queryArtworkBytesCached(
          widget.fallbackId!,
          type: fbType,
          size: widget.size,
          quality: widget.quality,
          isStillNeeded: () =>
              mounted &&
              widget.fallbackId != null &&
              getArtworkKey(widget.fallbackId!, fbType, widget.size) == fbKey,
        ).then((fbBytes) {
          if (!mounted) return;
          if (getArtworkKey(widget.fallbackId!, fbType, widget.size) != fbKey) {
            return;
          }
          final next = (fbBytes != null && fbBytes.isNotEmpty) ? fbBytes : null;
          if (!identical(_bytes, next)) {
            setState(() => _bytes = next);
          }
        });
      } else if (_bytes != null) {
        setState(() => _bytes = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final Widget currentWidget;
    if (_bytes != null && _bytes!.isNotEmpty) {
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
      final isThumb = canonicalArtworkSize(widget.size) <= kThumbArtworkSize;
      // Decode crisply at device pixel density (with a sharp floor for small
      // tiles and hardware-mipmapped FilterQuality.medium to prevent aliasing).
      final oversample = widget.width <= 80 ? 1.25 : 1.0;
      final rawW = (widget.width * dpr * oversample).round();
      final rawH = (widget.height * dpr * oversample).round();
      final minPx = isThumb ? 200 : 512;
      final maxPx = isThumb ? 480 : 1080;
      final targetCacheWidth = rawW > 0 ? rawW.clamp(minPx, maxPx) : null;
      final targetCacheHeight = rawH > 0 ? rawH.clamp(minPx, maxPx) : null;

      // IMPORTANT: Use a stable key per media item (NOT identityHashCode(_bytes))
      // so upgrading from low-res thumbnail bytes to full-res bytes updates the
      // EXISTING Image State and preserves `gaplessPlayback: true` with ZERO
      // split-second blank flash!
      currentWidget = Image.memory(
        _bytes!,
        key: ValueKey<String>('artwork_${widget.type.name}_${widget.id}'),
        width: widget.width,
        height: widget.height,
        cacheWidth: targetCacheWidth,
        cacheHeight: targetCacheHeight,
        fit: widget.artworkFit,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => widget.nullArtworkWidget,
      );
    } else {
      currentWidget = KeyedSubtree(
        key: const ValueKey<String>('null_artwork'),
        child: widget.nullArtworkWidget,
      );
    }

    if (!widget.animateTransition) {
      return currentWidget;
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 240),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: currentWidget,
    );
  }
}
