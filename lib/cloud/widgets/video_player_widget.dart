import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';


import '../models/media_item.dart';
import '../providers/player_provider.dart';
import '../services/video_preload_manager.dart';

/// Tracks the number of actively rendering video widgets on screen
class ActiveVideoCountNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void increment() => state++;
  void decrement() => state--;
}

final activeVideoCountProvider =
    NotifierProvider<ActiveVideoCountNotifier, int>(() {
      return ActiveVideoCountNotifier();
    });

class VideoPlayerWidget extends StatelessWidget {
  final MediaItem item;
  final VoidCallback onComplete;
  final VoidCallback? onInitialized;
  final bool forceLoop;

  const VideoPlayerWidget({
    super.key,
    required this.item,
    required this.onComplete,
    this.onInitialized,
    this.forceLoop = false,
  });

  @override
  Widget build(BuildContext context) {
    // Always use the standard flutter video_player plugin
    return FlutterVideoPlayerWidget(
      item: item,
      onComplete: onComplete,
      onInitialized: onInitialized,
      forceLoop: forceLoop,
    );
  }
}

/// A wrapper widget to manage the lifecycle of a flutter video controller safely.
class FlutterVideoPlayerWidget extends ConsumerStatefulWidget {
  final MediaItem item;
  final VoidCallback onComplete;
  final VoidCallback? onInitialized;
  final bool forceLoop;

  const FlutterVideoPlayerWidget({
    super.key,
    required this.item,
    required this.onComplete,
    this.onInitialized,
    this.forceLoop = false,
  });

  @override
  ConsumerState<FlutterVideoPlayerWidget> createState() => _FlutterVideoPlayerWidgetState();
}

class _FlutterVideoPlayerWidgetState extends ConsumerState<FlutterVideoPlayerWidget> {
  static const Map<String, String> _networkHeaders = kIsWeb
      ? {}
      : {'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'};

  final GlobalKey _repaintKey = GlobalKey();
  VideoPlayerController? _controller;
  ActiveVideoCountNotifier? _activeVideoCounter;
  bool _initialized = false;
  bool _hasError = false;
  String? _errorDetail;
  Timer? _fallbackTimer;
  Timer? _retryTimer;
  bool _notifiedReady = false;

  @override
  void initState() {
    super.initState();
    _activeVideoCounter = ref.read(activeVideoCountProvider.notifier);
    Future.microtask(() {
      if (mounted) {
        _activeVideoCounter?.increment();
      }
    });
    VideoFrameRegistry.instance.register(widget.item.id, _repaintKey);
    _initVideo();
  }

  @override
  void didUpdateWidget(FlutterVideoPlayerWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id || oldWidget.item.localPath != widget.item.localPath) {
      VideoFrameRegistry.instance.unregister(oldWidget.item.id);
      VideoFrameRegistry.instance.register(widget.item.id, _repaintKey);
      _fallbackTimer?.cancel();
      _retryTimer?.cancel();
      _controller?.removeListener(_videoListener);
      _controller?.dispose();
      _controller = null;
      _initialized = false;
      _hasError = false;
      _errorDetail = null;
      _notifiedReady = false;
      _initVideo();
      return;
    }
    _updateLoopingState();
  }

  @override
  void dispose() {
    final counter = _activeVideoCounter;
    Future.microtask(() {
      try {
        counter?.decrement();
      } catch (_) {}
    });
    _fallbackTimer?.cancel();
    _retryTimer?.cancel();
    VideoFrameRegistry.instance.unregister(widget.item.id);
    final c = _controller;
    _controller = null;
    c?.removeListener(_videoListener);
    c?.dispose();
    super.dispose();
  }

  void _updateLoopingState() {
    if (_controller == null || !_initialized) return;

    if (widget.forceLoop) {
      if (!_controller!.value.isLooping) {
        _controller!.setLooping(true);
        print(
          '[VideoPlayerWidget] Dynamic looping updated to: true (forceLoop)',
        );
      }
      return;
    }

    final playlistState = ref.read(playlistProvider);
    final items = playlistState.items;
    final now = DateTime.now();
    final validCount = items
        .where((item) => item.isValidNow(now, isOnline: playlistState.isOnline))
        .length;
    final shouldLoop = validCount <= 1;
    if (_controller!.value.isLooping != shouldLoop) {
      _controller!.setLooping(shouldLoop);
      print('[VideoPlayerWidget] Dynamic looping updated to: $shouldLoop');
    }
  }

  Future<void> _initVideo() async {
    try {
      final preloaded = VideoPreloadManager.instance.getAndRemove(
        widget.item.id,
      );

      if (preloaded != null) {
        _controller = preloaded;
        _controller!.addListener(_videoListener);

        if (mounted) {
          setState(() {
            _initialized = _controller!.value.isInitialized;
          });

          if (_controller!.value.isInitialized) {
            _notifiedReady = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) widget.onInitialized?.call();
            });
          } else {
            await _controller!.initialize();
            if (mounted) {
              setState(() {
                _initialized = true;
              });
              _notifiedReady = true;
              widget.onInitialized?.call();
            }
          }

          _updateLoopingState();
          _controller!.play();
        }
      } else {
        final fileExists =
            widget.item.localPath != null &&
            widget.item.localPath!.isNotEmpty &&
            !kIsWeb &&
            File(widget.item.localPath!).existsSync() &&
            File(widget.item.localPath!).lengthSync() > 0;

        final playlistState = ref.read(playlistProvider);

        if (!fileExists && !kIsWeb) {
          if (!playlistState.isOnline) {
            if (mounted) {
              setState(() {
                _hasError = true;
                _errorDetail = 'Offline and video not cached yet';
              });
              _fallbackTimer?.cancel();
              _fallbackTimer = Timer(const Duration(seconds: 4), () {
                if (!mounted) return;
                widget.onComplete();
                _scheduleSingleItemRetry();
              });
            }
            return;
          }

          print(
            '[VideoPlayerWidget] File not cached yet. Streaming from network: ${widget.item.url}',
          );
          _controller = VideoPlayerController.networkUrl(
            Uri.parse(widget.item.url),
            httpHeaders: _networkHeaders,
            videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
          );
        } else {
          if (kIsWeb) {
            _controller = VideoPlayerController.networkUrl(
              Uri.parse(widget.item.url),
              httpHeaders: _networkHeaders,
              videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
            );
          } else {
            _controller = VideoPlayerController.file(
              File(widget.item.localPath!),
              videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
            );
          }
        }

        _controller!.addListener(_videoListener);
        try {
          await _controller!.initialize().timeout(const Duration(seconds: 25));
        } catch (initErr) {
          // If local file init fails, attempt fallback to network streaming before giving up
          if (fileExists && widget.item.url.isNotEmpty && playlistState.isOnline) {
            print('[VideoPlayerWidget] Local file init failed ($initErr), trying network fallback: ${widget.item.url}');
            _controller?.removeListener(_videoListener);
            _controller?.dispose();
            _controller = VideoPlayerController.networkUrl(
              Uri.parse(widget.item.url),
              httpHeaders: _networkHeaders,
              videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
            );
            _controller!.addListener(_videoListener);
            await _controller!.initialize().timeout(const Duration(seconds: 25));
          } else {
            rethrow;
          }
        }

        if (mounted) {
          setState(() {
            _initialized = true;
          });
          _notifiedReady = true;
          widget.onInitialized?.call();

          _updateLoopingState();

          final layout = ref.read(activationProvider).layout;
          final singleZoneLayouts = const ['fullscreen', 'ticker', 'header'];
          final currentActive = ref.read(activeVideoCountProvider);
          final shouldMute = singleZoneLayouts.contains(layout) ? false : currentActive > 1;
          _controller!.setVolume(shouldMute ? 0.0 : 1.0);

          _controller!.play();
        }
      }
    } catch (e) {
      print('Video controller initialization failure: $e');
      
      final playlistState = ref.read(playlistProvider);
      if (widget.item.localPath != null &&
          playlistState.items.any((item) => item.id == widget.item.id)) {
        ref.read(playlistProvider.notifier).handleCorruptVideo(widget.item.id);
      }

      if (mounted) {
        setState(() {
          _hasError = true;
          _errorDetail = e.toString();
        });
        // Schedule fallback to advance; if still mounted after onComplete (single-item playlist/zone), retry playback.
        _fallbackTimer?.cancel();
        _fallbackTimer = Timer(const Duration(seconds: 4), () {
          if (!mounted) return;
          widget.onComplete();
          _scheduleSingleItemRetry();
        });
      }
    }
  }

  void _resetAndRetry() {
    if (!mounted) return;
    _fallbackTimer?.cancel();
    _retryTimer?.cancel();
    _controller?.removeListener(_videoListener);
    _controller?.dispose();
    _controller = null;
    setState(() {
      _initialized = false;
      _hasError = false;
      _errorDetail = null;
      _notifiedReady = false;
    });
    _initVideo();
  }

  void _scheduleSingleItemRetry() {
    _retryTimer?.cancel();
    _retryTimer = Timer(const Duration(seconds: 2), _resetAndRetry);
  }

  void _videoListener() {
    if (_controller == null || !mounted) return;

    if (_controller!.value.hasError) {
      final errDesc = _controller!.value.errorDescription ?? 'Playback error';
      print('Video playback error: $errDesc');
      
      final playlistState = ref.read(playlistProvider);
      if (widget.item.localPath != null &&
          playlistState.items.any((item) => item.id == widget.item.id)) {
        ref.read(playlistProvider.notifier).handleCorruptVideo(widget.item.id);
      }

      _controller!.removeListener(_videoListener);
      if (mounted) {
        setState(() {
          _hasError = true;
          _errorDetail = errDesc;
        });
      }
      widget.onComplete();
      _scheduleSingleItemRetry();
      return;
    }

    // Trigger parent ready callback as backup if not already notified
    if (!_notifiedReady &&
        _controller!.value.isInitialized &&
        _controller!.value.isPlaying) {
      _notifiedReady = true;
      widget.onInitialized?.call();
    }

    // Advance index once video playout finishes (only if it is not looping)
    final position = _controller!.value.position;
    final duration = _controller!.value.duration;
    if (!_controller!.value.isLooping &&
        _controller!.value.isInitialized &&
        (position >= duration || _controller!.value.isCompleted) &&
        duration.inMilliseconds > 0) {
      _controller!.removeListener(_videoListener);
      widget.onComplete();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Dynamic audio muting: if more than 1 video is rendering, mute all.
    ref.listen<int>(activeVideoCountProvider, (previous, next) {
      if (_controller != null && _controller!.value.isInitialized) {
        final layout = ref.read(activationProvider).layout;
        final singleZoneLayouts = const ['fullscreen', 'ticker', 'header'];
        final shouldMute = singleZoneLayouts.contains(layout) ? false : next > 1;
        if ((_controller!.value.volume == 0.0) != shouldMute) {
          _controller!.setVolume(shouldMute ? 0.0 : 1.0);
          print(
            '[VideoPlayerWidget] Mute state updated: $shouldMute (Active videos: $next)',
          );
        }
      }
    });

    ref.listen<PlaylistState>(playlistProvider, (previous, next) {
      if (!_hasError) return;
      final cameOnline = previous?.isOnline == false && next.isOnline;
      final itemMatch = next.items.where((it) => it.id == widget.item.id).toList();
      final becameCached =
          !kIsWeb &&
          itemMatch.isNotEmpty &&
          itemMatch.first.localPath != null &&
          itemMatch.first.localPath!.isNotEmpty &&
          File(itemMatch.first.localPath!).existsSync();
      if (cameOnline || becameCached) {
        _resetAndRetry();
      }
    });

    final activeVideoCount = ref.watch(activeVideoCountProvider);
    final layout = ref.watch(activationProvider).layout;
    final singleZoneLayouts = const ['fullscreen', 'ticker', 'header'];
    final isMuted = singleZoneLayouts.contains(layout) ? false : activeVideoCount > 1;

    if (_controller != null &&
        _controller!.value.isInitialized &&
        (_controller!.value.volume == 0.0) != isMuted) {
      _controller!.setVolume(isMuted ? 0.0 : 1.0);
    }

    if (_hasError) {
      return Container(
        color: Colors.black,
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.videocam_off_rounded, color: Colors.redAccent, size: 42),
              const SizedBox(height: 12),
              const Text(
                'Video failed to play',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  decoration: TextDecoration.none,
                ),
              ),
              if (_errorDetail != null && _errorDetail!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  _errorDetail!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white38,
                    fontSize: 11,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (!_initialized) {
      return Container(
        color: Colors.black,
      );
    }

    final videoWidth = (_controller!.value.size.width > 0) ? _controller!.value.size.width : 1920.0;
    final videoHeight = (_controller!.value.size.height > 0) ? _controller!.value.size.height : 1080.0;
    final double aspectRatio = _controller!.value.aspectRatio > 0
        ? _controller!.value.aspectRatio
        : (videoWidth / videoHeight);

    return Container(
      color: Colors.black,
      width: double.infinity,
      height: double.infinity,
      alignment: Alignment.center,
      child: AspectRatio(
        aspectRatio: aspectRatio,
        child: RepaintBoundary(
          key: _repaintKey,
          child: VideoPlayer(_controller!),
        ),
      ),
    );
  }
}

class VideoFrameRegistry {
  VideoFrameRegistry._();
  static final VideoFrameRegistry instance = VideoFrameRegistry._();
  
  final Map<int, GlobalKey> _keys = {};
  
  void register(int itemId, GlobalKey key) {
    _keys[itemId] = key;
  }
  
  void unregister(int itemId) {
    _keys.remove(itemId);
  }
  
  GlobalKey? keyFor(int itemId) => _keys[itemId];
  
  Future<Map<int, ui.Image>> captureAllFrames() async {
    final Map<int, ui.Image> frames = {};
    for (final entry in _keys.entries) {
      try {
        final boundary = entry.value.currentContext?.findRenderObject() as RenderRepaintBoundary?;
        if (boundary != null) {
          final image = await boundary.toImage(pixelRatio: 1.0);
          frames[entry.key] = image;
        }
      } catch (e) {
        print('Error capturing video frame for ${entry.key}: $e');
      }
    }
    return frames;
  }
}

