import 'package:flutter/material.dart';
import '../cloud/services/video_preload_manager.dart';

/// Global memory manager to ensure smooth 24/7 playback across all Android devices
/// ranging from 1GB RAM budget TV boxes to 8GB+ premium panels.
class AppMemoryManager with WidgetsBindingObserver {
  AppMemoryManager._();
  static final AppMemoryManager instance = AppMemoryManager._();

  bool _initialized = false;

  /// Initializes the memory manager and hooks into OS memory pressure callbacks.
  void initialize() {
    if (_initialized) return;
    _initialized = true;

    WidgetsBinding.instance.addObserver(this);
    applyCacheLimits();
    print('[AppMemoryManager] Memory manager initialized with adaptive cache limits.');
  }

  /// Sets safe bounded cache limits for Flutter's image rendering engine.
  void applyCacheLimits() {
    // 25 items max & 25MB max bitmap cache prevents OOM on 1GB RAM devices
    PaintingBinding.instance.imageCache.maximumSize = 25;
    PaintingBinding.instance.imageCache.maximumSizeBytes = 25 * 1024 * 1024;
  }

  /// Called by the Android OS when system RAM is running low.
  @override
  void didHaveMemoryPressure() {
    print('[AppMemoryManager] OS Low Memory Pressure received! Trimming memory caches...');
    trimMemory();
  }

  /// Clears in-memory image and video caches to free RAM immediately.
  void trimMemory() {
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      VideoPreloadManager.instance.clearAll();
      print('[AppMemoryManager] Caches cleared successfully.');
    } catch (e) {
      print('[AppMemoryManager] Error during memory trim: $e');
    }
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _initialized = false;
  }
}
