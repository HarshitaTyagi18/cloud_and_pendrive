import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/media_item.dart';
import '../providers/zone_content_provider.dart';
import 'video_player_widget.dart';
import 'shimmer_placeholder.dart';
import 'cms_webview_panel.dart';

class ZoneMediaViewer extends ConsumerStatefulWidget {
  final StateNotifierProvider<ZoneContentNotifier, ZoneContentState> provider;
  final String? fallbackUrl;

  const ZoneMediaViewer({
    super.key,
    required this.provider,
    this.fallbackUrl,
  });

  @override
  ConsumerState<ZoneMediaViewer> createState() => _ZoneMediaViewerState();
}

class _ZoneMediaViewerState extends ConsumerState<ZoneMediaViewer> {
  Timer? _imageTimer;
  int? _scheduledIndex;
  int? _scheduledItemId;

  @override
  void dispose() {
    _imageTimer?.cancel();
    super.dispose();
  }

  void _scheduleNextItem(MediaItem item, int index) {
    if (_scheduledIndex == index &&
        _scheduledItemId == item.id &&
        _imageTimer != null &&
        _imageTimer!.isActive) {
      return;
    }
    _imageTimer?.cancel();
    _scheduledIndex = index;
    _scheduledItemId = item.id;
    final durationSeconds = item.duration > 0 ? item.duration : 10;

    _imageTimer = Timer(Duration(seconds: durationSeconds), () {
      if (mounted) {
        ref.read(widget.provider.notifier).nextItem();
        if (mounted) {
          final currentState = ref.read(widget.provider);
          if (currentState.items.isNotEmpty && currentState.item?.type == 'image') {
            _scheduledIndex = -1;
            _scheduleNextItem(currentState.item!, currentState.currentIndex);
          }
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(widget.provider);

    final item = state.item;
    if (item != null && item.type == 'image') {
      _scheduleNextItem(item, state.currentIndex);
    } else {
      _imageTimer?.cancel();
    }

    if (state.isLoading) {
      return const Center(child: ShimmerPlaceholder());
    }

    if (state.errorMessage != null) {
      if (widget.fallbackUrl != null && widget.fallbackUrl!.isNotEmpty) {
        return CmsWebviewPanel(url: widget.fallbackUrl);
      }
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: Colors.redAccent, size: 40),
            const SizedBox(height: 12),
            const Text(
              'Failed to load zone content',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        ),
      );
    }

    if (item == null) {
      if (widget.fallbackUrl != null && widget.fallbackUrl!.isNotEmpty) {
        return CmsWebviewPanel(url: widget.fallbackUrl);
      }
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.image_not_supported_outlined, color: Colors.white24, size: 40),
            const SizedBox(height: 12),
            const Text(
              'No content configured',
              style: TextStyle(color: Colors.white54, fontSize: 13),
            ),
          ],
        ),
      );
    }

    return _buildMediaView(item, state.items.length);
  }

  Widget _buildMediaView(MediaItem item, int totalItems) {
    if (item.type == 'video') {
      _imageTimer?.cancel();
      return VideoPlayerWidget(
        key: ValueKey('zone_video_${item.id}_${item.url}'),
        item: item,
        forceLoop: totalItems <= 1,
        onComplete: () {
          if (mounted && totalItems > 1) {
            ref.read(widget.provider.notifier).nextItem();
          }
        },
      );
    } else {
      return _buildImageView(item);
    }
  }

  Widget _buildNetworkImageView(MediaItem item) {
    return Image.network(
      item.url,
      headers: kIsWeb
          ? null
          : const {'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'},
      fit: BoxFit.contain,
      width: double.infinity,
      height: double.infinity,
      errorBuilder: (context, error, stackTrace) =>
          _buildErrorPlaceholder('Image failed to stream: $error', url: item.url),
    );
  }

  Widget _buildImageView(MediaItem item) {
    final fileExists = item.localPath != null &&
        item.localPath!.isNotEmpty &&
        !kIsWeb &&
        File(item.localPath!).existsSync() &&
        File(item.localPath!).lengthSync() > 0;

    final Widget imageWidget;
    if (!fileExists) {
      imageWidget = _buildNetworkImageView(item);
    } else {
      imageWidget = Image.file(
        File(item.localPath!),
        fit: BoxFit.contain,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (context, error, stackTrace) {
          try {
            final f = File(item.localPath!);
            if (f.existsSync()) f.deleteSync();
          } catch (_) {}
          if (item.url.isNotEmpty) {
            return _buildNetworkImageView(item);
          }
          return _buildErrorPlaceholder('Cached image failed to read: $error', url: item.localPath);
        },
      );
    }

    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      child: imageWidget,
    );
  }

  Widget _buildErrorPlaceholder(String error, {String? url}) {
    if (widget.fallbackUrl != null && widget.fallbackUrl!.isNotEmpty) {
      return CmsWebviewPanel(url: widget.fallbackUrl!);
    }
    return Container(
      color: Colors.black54,
      padding: const EdgeInsets.all(16),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.broken_image_outlined, color: Colors.white38, size: 30),
            const SizedBox(height: 8),
            Text(
              error,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white38, fontSize: 12),
            ),
            if (url != null && url.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                url,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white24, fontSize: 10),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
