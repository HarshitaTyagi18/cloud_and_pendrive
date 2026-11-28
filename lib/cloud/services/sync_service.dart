import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_phoenix/flutter_phoenix.dart';
import 'package:flutter/services.dart';
import '../providers/player_provider.dart';
import '../models/media_item.dart';
import '../models/ticker_item.dart';
import 'screenshot_service.dart';

class SyncService {
  static final SyncService instance = SyncService._init();
  SyncService._init();

  Timer? _timer;
  bool _isSyncing = false;
  bool _isFirstSync = true;
  bool _forceSyncOnStartup = true;
  WidgetRef? _ref;

  /// Starts the synchronization scheduler with a delay to allow activation preferences to load.
  void start(WidgetRef ref) {
    _ref = ref;
    _timer?.cancel();
    _scheduleNextSync(const Duration(milliseconds: 600));
  }

  void _scheduleNextSync(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, () async {
      await _performSync();

      final activeRef = _ref;
      if (activeRef != null && activeRef.context.mounted) {
        final state = activeRef.read(activationProvider);
        if (state.isActivated) {
          final interval = state.syncInterval > 0 ? state.syncInterval : 10;
          _scheduleNextSync(Duration(seconds: interval));
        }
      }
    });
  }

  /// Cancels sync scheduler execution.
  void stop() {
    _timer?.cancel();
    _timer = null;
    _isFirstSync = true;
    _forceSyncOnStartup = true;
  }

  Future<void> _performSync() async {
    // Avoid double syncing if an operation is still in progress
    if (_isSyncing) return;

    final activeRef = _ref;
    if (activeRef == null || !activeRef.context.mounted) return;

    final actState = activeRef.read(activationProvider);
    print(
      'Sync check called. Activated: ${actState.isActivated}, Device Code: ${actState.deviceCode}, Screen ID: ${actState.screenId}',
    );
    if (!actState.isActivated) return;

    if (_isFirstSync) {
      _isFirstSync = false;
      try {
        await activeRef.read(activationProvider.notifier).refreshActivationDetails();
      } catch (e) {
        print('Initial activation refresh failed: $e');
      }
    }

    if (kIsWeb || (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST'))) {
      // Bypass network sync in Web demo mode or widget test mode
      final currentRef = _ref;
      if (currentRef != null && currentRef.context.mounted) {
        currentRef.read(playlistProvider.notifier).setOnlineStatus(true);
        currentRef.read(playlistProvider.notifier).markInitialized();
      }
      return;
    }

    _isSyncing = true;
    final screenId = actState.screenId;

    try {
      final prefs = await SharedPreferences.getInstance();
      final localVersion = prefs.getInt('playlist_version') ?? 0;
      print(
        'Sync check initiated: Screen ID: $screenId, Local playlist version: $localVersion',
      );

      await _runSyncPing(screenId, localVersion);
      // Always fetch schedule on every sync cycle to ensure changes in CMS take effect immediately
      await _runScheduleSync(screenId);
      _forceSyncOnStartup = false;
    } catch (e) {
      print('Sync loop global exception: $e');
      final currentRef = _ref;
      if (currentRef != null && currentRef.context.mounted) {
        currentRef.read(playlistProvider.notifier).setOnlineStatus(false);
      }
    } finally {
      _isSyncing = false;
      final currentRef = _ref;
      if (currentRef != null && currentRef.context.mounted) {
        currentRef.read(playlistProvider.notifier).markInitialized();
      }
    }
  }

  Future<bool> _runSyncPing(String screenId, int localVersion) async {
    bool versionChanged = false;
    try {
      final syncUrl = Uri.parse(
        'https://viewsys.co.in/api/player/sync?screen_id=$screenId&version=$localVersion',
      );

      final response = await http.get(
        syncUrl,
        headers: {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 15));

      final currentRef = _ref;
      if (currentRef == null || !currentRef.context.mounted) return false;

      currentRef.read(playlistProvider.notifier).setOnlineStatus(true);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map) {
          final serverVersion = data['version'] is int
              ? data['version'] as int
              : int.tryParse(data['version']?.toString() ?? '') ?? localVersion;
          versionChanged = serverVersion > localVersion;
          final takeScreenshot = data['take_screenshot'] == true ||
              data['take_screenshot'] == 'true' ||
              data['take_screenshot'] == 1;
          final orientation = data['orientation']?.toString();
          final restartFlag = data['restart'] == true ||
              data['restart'] == 'true' ||
              data['restart'] == 1;

          final currentRefAfterFetch = _ref;
          if (currentRefAfterFetch == null || !currentRefAfterFetch.context.mounted) return false;

          // Update orientation layout parameters dynamically
          if (orientation != null && orientation.isNotEmpty) {
            final currentActState = currentRefAfterFetch.read(activationProvider);
            if (currentActState.orientation != orientation) {
              await currentRefAfterFetch
                  .read(activationProvider.notifier)
                  .updateOrientation(orientation);
            }
          }

          // Update layout dynamically
          String? layout = data['layout_type']?.toString() ?? data['layout']?.toString();
          if (layout == null && data['data'] is Map) {
            layout = (data['data'] as Map)['layout_type']?.toString() ?? (data['data'] as Map)['layout']?.toString();
          }
          if (layout == null && data['cluster'] is Map) {
            layout = (data['cluster'] as Map)['layout_type']?.toString() ?? (data['cluster'] as Map)['layout']?.toString();
          }

          // TODO: Confirm exactly which JSON key the backend uses for the sidebar URL and remove the fallback defensive parsing here
          String? parsedSidebarUrl = data['menu_url']?.toString() ?? data['sidebar_url']?.toString() ?? data['webview_url']?.toString() ?? data['cms_url']?.toString();
          if (parsedSidebarUrl == null && data['data'] is Map) {
            final inner = data['data'] as Map;
            parsedSidebarUrl = inner['menu_url']?.toString() ?? inner['sidebar_url']?.toString() ?? inner['webview_url']?.toString() ?? inner['cms_url']?.toString();
          }
          if (parsedSidebarUrl == null && data['cluster'] is Map) {
            final inner = data['cluster'] as Map;
            parsedSidebarUrl = inner['menu_url']?.toString() ?? inner['sidebar_url']?.toString() ?? inner['webview_url']?.toString() ?? inner['cms_url']?.toString();
          }

          // TODO: Confirm exactly which JSON keys the backend uses for triple layout URLs
          String? parsedCenterUrl = data['center_url']?.toString() ?? data['triple_center_url']?.toString() ?? data['webview_center_url']?.toString();
          String? parsedRightUrl = data['right_url']?.toString() ?? data['triple_right_url']?.toString() ?? data['webview_right_url']?.toString();
          if (parsedCenterUrl == null && data['data'] is Map) {
            final inner = data['data'] as Map;
            parsedCenterUrl = inner['center_url']?.toString() ?? inner['triple_center_url']?.toString() ?? inner['webview_center_url']?.toString();
          }
          if (parsedRightUrl == null && data['data'] is Map) {
            final inner = data['data'] as Map;
            parsedRightUrl = inner['right_url']?.toString() ?? inner['triple_right_url']?.toString() ?? inner['webview_right_url']?.toString();
          }
          if (parsedCenterUrl == null && data['cluster'] is Map) {
            final inner = data['cluster'] as Map;
            parsedCenterUrl = inner['center_url']?.toString() ?? inner['triple_center_url']?.toString() ?? inner['webview_center_url']?.toString();
          }
          if (parsedRightUrl == null && data['cluster'] is Map) {
            final inner = data['cluster'] as Map;
            parsedRightUrl = inner['right_url']?.toString() ?? inner['triple_right_url']?.toString() ?? inner['webview_right_url']?.toString();
          }

          // TODO: Confirm exactly which JSON key the backend uses for four_grid layout URLs
          String? parsedTopRightUrl = data['top_right_url']?.toString() ?? data['grid_top_right_url']?.toString() ?? data['zone2_url']?.toString();
          String? parsedBottomLeftUrl = data['bottom_left_url']?.toString() ?? data['grid_bottom_left_url']?.toString() ?? data['zone3_url']?.toString();
          String? parsedBottomRightUrl = data['bottom_right_url']?.toString() ?? data['grid_bottom_right_url']?.toString() ?? data['zone4_url']?.toString();
          if (parsedTopRightUrl == null && data['data'] is Map) {
            final inner = data['data'] as Map;
            parsedTopRightUrl = inner['top_right_url']?.toString() ?? inner['grid_top_right_url']?.toString() ?? inner['zone2_url']?.toString();
            parsedBottomLeftUrl = inner['bottom_left_url']?.toString() ?? inner['grid_bottom_left_url']?.toString() ?? inner['zone3_url']?.toString();
            parsedBottomRightUrl = inner['bottom_right_url']?.toString() ?? inner['grid_bottom_right_url']?.toString() ?? inner['zone4_url']?.toString();
          }
          if (parsedTopRightUrl == null && data['cluster'] is Map) {
            final inner = data['cluster'] as Map;
            parsedTopRightUrl = inner['top_right_url']?.toString() ?? inner['grid_top_right_url']?.toString() ?? inner['zone2_url']?.toString();
            parsedBottomLeftUrl = inner['bottom_left_url']?.toString() ?? inner['grid_bottom_left_url']?.toString() ?? inner['zone3_url']?.toString();
          }

          final currentActState = currentRefAfterFetch.read(activationProvider);
          final finalLayoutToSave = layout ?? currentActState.layout;
          final finalSidebarUrlToSave = MediaItem.normalizeMediaUrl(
            parsedSidebarUrl ?? currentActState.sidebarUrl ?? 'https://viewsys.co.in/clusters',
          );
          final finalCenterUrlToSave = MediaItem.normalizeMediaUrl(
            parsedCenterUrl ?? currentActState.centerUrl ?? 'https://viewsys.co.in/clusters',
          );
          final finalRightUrlToSave = MediaItem.normalizeMediaUrl(
            parsedRightUrl ?? currentActState.rightUrl ?? 'https://viewsys.co.in/clusters',
          );
          final finalTopRightUrlToSave = MediaItem.normalizeMediaUrl(
            parsedTopRightUrl ?? currentActState.topRightUrl ?? 'https://viewsys.co.in/clusters',
          );
          final finalBottomLeftUrlToSave = MediaItem.normalizeMediaUrl(
            parsedBottomLeftUrl ?? currentActState.bottomLeftUrl ?? 'https://viewsys.co.in/clusters',
          );
          final finalBottomRightUrlToSave = MediaItem.normalizeMediaUrl(
            parsedBottomRightUrl ?? currentActState.bottomRightUrl ?? 'https://viewsys.co.in/clusters',
          );

          if (currentActState.layout != finalLayoutToSave || 
              currentActState.sidebarUrl != finalSidebarUrlToSave || 
              currentActState.centerUrl != finalCenterUrlToSave || 
              currentActState.rightUrl != finalRightUrlToSave ||
              currentActState.topRightUrl != finalTopRightUrlToSave ||
              currentActState.bottomLeftUrl != finalBottomLeftUrlToSave ||
              currentActState.bottomRightUrl != finalBottomRightUrlToSave) {
            await currentRefAfterFetch.read(activationProvider.notifier).updateLayout(
              finalLayoutToSave, 
              sidebarUrl: finalSidebarUrlToSave, 
              centerUrl: finalCenterUrlToSave, 
              rightUrl: finalRightUrlToSave,
              topRightUrl: finalTopRightUrlToSave,
              bottomLeftUrl: finalBottomLeftUrlToSave,
              bottomRightUrl: finalBottomRightUrlToSave,
            );
          }

          final activeLayout = finalLayoutToSave;
          dynamic tickersData = _extractTextForLayout(data as Map<String, dynamic>, activeLayout);

          if (tickersData != null) {
            final List<TickerItem> parsedTickers = [];
            if (tickersData is List) {
              for (final item in tickersData) {
                if (item is Map) {
                  parsedTickers.add(TickerItem.fromJson(Map<String, dynamic>.from(item)));
                } else if (item != null) {
                  parsedTickers.add(TickerItem(
                    id: parsedTickers.length + 1,
                    text: item.toString(),
                  ));
                }
              }
            } else if (tickersData is Map) {
              parsedTickers.add(TickerItem.fromJson(Map<String, dynamic>.from(tickersData)));
            } else {
              parsedTickers.add(TickerItem(
                id: 1,
                text: tickersData.toString(),
              ));
            }

            if (parsedTickers.isNotEmpty) {
              print('Parsed ${parsedTickers.length} ticker items from sync successfully: ${parsedTickers.map((e) => e.text).join(", ")}');
              await currentRefAfterFetch.read(tickersProvider.notifier).updateTickers(parsedTickers);
            }
          }



          // Capture screen if requested
          if (takeScreenshot) {
            await ScreenshotService.captureAndUpload(screenId);
          }

          // Handle software restarts (reloads cached lists)
          if (restartFlag) {
            print('Remote restart command received. Triggering native restart...');
            try {
              const MethodChannel('app_control').invokeMethod('restart');
            } catch (e) {
              print('Remote restart exception: $e');
            }
          }

          // Update local version tracker
          final prefs = await SharedPreferences.getInstance();
          await prefs.setInt('playlist_version', serverVersion);
        }
      } else {
        print('Sync check returned error status: ${response.statusCode}');
        if (response.statusCode == 422 ||
            response.statusCode == 401 ||
            response.statusCode == 400) {
          try {
            final data = jsonDecode(response.body);
            final isInvalidScreen =
                data is Map &&
                (data['message']?.toString().toLowerCase().contains(
                          'invalid',
                        ) ==
                    true ||
                    data['errors']?.toString().toLowerCase().contains(
                          'screen_id',
                        ) ==
                    true);

            if (isInvalidScreen) {
              print('Screen ID $screenId is reported invalid by server. Attempting to refresh activation...');
              final success = await currentRef
                  .read(activationProvider.notifier)
                  .refreshActivationDetails();
              if (success) {
                print('Activation details refreshed successfully.');
              } else {
                print('Failed to refresh activation, disconnecting screen...');
                await currentRef.read(activationProvider.notifier).disconnect();
              }
            }
          } catch (e) {
            print('Failed to parse sync error response: $e');
          }
        }
      }
    } catch (e) {
      print('Sync ping connection failure: $e');
      final currentRef = _ref;
      if (currentRef != null && currentRef.context.mounted) {
        currentRef.read(playlistProvider.notifier).setOnlineStatus(false);
      }
    }
    return versionChanged;
  }

  Future<void> _runScheduleSync(String screenId) async {
    print('Fetching playlist schedule for Screen ID: $screenId...');
    try {
      final scheduleUrl = Uri.parse(
        'https://viewsys.co.in/api/player/schedule?screen_id=$screenId',
      );

      final response = await http.get(
        scheduleUrl,
        headers: {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 15));

      final currentRef = _ref;
      if (currentRef == null || !currentRef.context.mounted) return;

      if (response.statusCode == 200) {
        currentRef.read(playlistProvider.notifier).setOnlineStatus(true);
        print('Raw schedule API response: ${response.body}');
        final data = jsonDecode(response.body);
        
        if (data is Map) {
          String? layout = data['layout_type']?.toString() ?? data['layout']?.toString();
          if (layout == null && data['data'] is Map) {
            layout = (data['data'] as Map)['layout_type']?.toString() ?? (data['data'] as Map)['layout']?.toString();
          }
          if (layout == null && data['cluster'] is Map) {
            layout = (data['cluster'] as Map)['layout_type']?.toString() ?? (data['cluster'] as Map)['layout']?.toString();
          }

          // TODO: Confirm exactly which JSON key the backend uses for the sidebar URL and remove the fallback defensive parsing here
          String? parsedSidebarUrl = data['menu_url']?.toString() ?? data['sidebar_url']?.toString() ?? data['webview_url']?.toString() ?? data['cms_url']?.toString();
          if (parsedSidebarUrl == null && data['data'] is Map) {
            final inner = data['data'] as Map;
            parsedSidebarUrl = inner['menu_url']?.toString() ?? inner['sidebar_url']?.toString() ?? inner['webview_url']?.toString() ?? inner['cms_url']?.toString();
          }
          if (parsedSidebarUrl == null && data['cluster'] is Map) {
            final inner = data['cluster'] as Map;
            parsedSidebarUrl = inner['menu_url']?.toString() ?? inner['sidebar_url']?.toString() ?? inner['webview_url']?.toString() ?? inner['cms_url']?.toString();
          }

          // TODO: Confirm exactly which JSON keys the backend uses for triple layout URLs
          String? parsedCenterUrl = data['center_url']?.toString() ?? data['triple_center_url']?.toString() ?? data['webview_center_url']?.toString();
          String? parsedRightUrl = data['right_url']?.toString() ?? data['triple_right_url']?.toString() ?? data['webview_right_url']?.toString();
          if (parsedCenterUrl == null && data['data'] is Map) {
            final inner = data['data'] as Map;
            parsedCenterUrl = inner['center_url']?.toString() ?? inner['triple_center_url']?.toString() ?? inner['webview_center_url']?.toString();
          }
          if (parsedRightUrl == null && data['data'] is Map) {
            final inner = data['data'] as Map;
            parsedRightUrl = inner['right_url']?.toString() ?? inner['triple_right_url']?.toString() ?? inner['webview_right_url']?.toString();
          }
          if (parsedCenterUrl == null && data['cluster'] is Map) {
            final inner = data['cluster'] as Map;
            parsedCenterUrl = inner['center_url']?.toString() ?? inner['triple_center_url']?.toString() ?? inner['webview_center_url']?.toString();
          }
          if (parsedRightUrl == null && data['cluster'] is Map) {
            final inner = data['cluster'] as Map;
            parsedRightUrl = inner['right_url']?.toString() ?? inner['triple_right_url']?.toString() ?? inner['webview_right_url']?.toString();
          }

          // TODO: Confirm exactly which JSON key the backend uses for four_grid layout URLs
          String? parsedTopRightUrl = data['top_right_url']?.toString() ?? data['grid_top_right_url']?.toString() ?? data['zone2_url']?.toString();
          String? parsedBottomLeftUrl = data['bottom_left_url']?.toString() ?? data['grid_bottom_left_url']?.toString() ?? data['zone3_url']?.toString();
          String? parsedBottomRightUrl = data['bottom_right_url']?.toString() ?? data['grid_bottom_right_url']?.toString() ?? data['zone4_url']?.toString();
          if (parsedTopRightUrl == null && data['data'] is Map) {
            final inner = data['data'] as Map;
            parsedTopRightUrl = inner['top_right_url']?.toString() ?? inner['grid_top_right_url']?.toString() ?? inner['zone2_url']?.toString();
            parsedBottomLeftUrl = inner['bottom_left_url']?.toString() ?? inner['grid_bottom_left_url']?.toString() ?? inner['zone3_url']?.toString();
            parsedBottomRightUrl = inner['bottom_right_url']?.toString() ?? inner['grid_bottom_right_url']?.toString() ?? inner['zone4_url']?.toString();
          }
          if (parsedTopRightUrl == null && data['cluster'] is Map) {
            final inner = data['cluster'] as Map;
            parsedTopRightUrl = inner['top_right_url']?.toString() ?? inner['grid_top_right_url']?.toString() ?? inner['zone2_url']?.toString();
            parsedBottomLeftUrl = inner['bottom_left_url']?.toString() ?? inner['grid_bottom_left_url']?.toString() ?? inner['zone3_url']?.toString();
            parsedBottomRightUrl = inner['bottom_right_url']?.toString() ?? inner['grid_bottom_right_url']?.toString() ?? inner['zone4_url']?.toString();
          }

          final currentActState = currentRef.read(activationProvider);
          final finalLayoutToSave = layout ?? currentActState.layout;
          final finalSidebarUrlToSave = MediaItem.normalizeMediaUrl(
            parsedSidebarUrl ?? currentActState.sidebarUrl ?? 'https://viewsys.co.in/clusters',
          );
          final finalCenterUrlToSave = MediaItem.normalizeMediaUrl(
            parsedCenterUrl ?? currentActState.centerUrl ?? 'https://viewsys.co.in/clusters',
          );
          final finalRightUrlToSave = MediaItem.normalizeMediaUrl(
            parsedRightUrl ?? currentActState.rightUrl ?? 'https://viewsys.co.in/clusters',
          );
          final finalTopRightUrlToSave = MediaItem.normalizeMediaUrl(
            parsedTopRightUrl ?? currentActState.topRightUrl ?? 'https://viewsys.co.in/clusters',
          );
          final finalBottomLeftUrlToSave = MediaItem.normalizeMediaUrl(
            parsedBottomLeftUrl ?? currentActState.bottomLeftUrl ?? 'https://viewsys.co.in/clusters',
          );
          final finalBottomRightUrlToSave = MediaItem.normalizeMediaUrl(
            parsedBottomRightUrl ?? currentActState.bottomRightUrl ?? 'https://viewsys.co.in/clusters',
          );

          if (currentActState.layout != finalLayoutToSave || 
              currentActState.sidebarUrl != finalSidebarUrlToSave || 
              currentActState.centerUrl != finalCenterUrlToSave || 
              currentActState.rightUrl != finalRightUrlToSave ||
              currentActState.topRightUrl != finalTopRightUrlToSave ||
              currentActState.bottomLeftUrl != finalBottomLeftUrlToSave ||
              currentActState.bottomRightUrl != finalBottomRightUrlToSave) {
            await currentRef.read(activationProvider.notifier).updateLayout(
              finalLayoutToSave, 
              sidebarUrl: finalSidebarUrlToSave, 
              centerUrl: finalCenterUrlToSave, 
              rightUrl: finalRightUrlToSave,
              topRightUrl: finalTopRightUrlToSave,
              bottomLeftUrl: finalBottomLeftUrlToSave,
              bottomRightUrl: finalBottomRightUrlToSave,
            );
          }

          final activeLayout = finalLayoutToSave;
          dynamic tickersData = _extractTextForLayout(data as Map<String, dynamic>, activeLayout);

          if (tickersData != null) {
            final List<TickerItem> parsedTickers = [];
            if (tickersData is List) {
              for (final item in tickersData) {
                if (item is Map) {
                  parsedTickers.add(TickerItem.fromJson(Map<String, dynamic>.from(item)));
                } else if (item != null) {
                  parsedTickers.add(TickerItem(
                    id: parsedTickers.length + 1,
                    text: item.toString(),
                  ));
                }
              }
            } else if (tickersData is Map) {
              parsedTickers.add(TickerItem.fromJson(Map<String, dynamic>.from(tickersData)));
            } else {
              parsedTickers.add(TickerItem(
                id: 1,
                text: tickersData.toString(),
              ));
            }

            if (parsedTickers.isNotEmpty) {
              print('Parsed ${parsedTickers.length} ticker items successfully: ${parsedTickers.map((e) => e.text).join(", ")}');
              await currentRef.read(tickersProvider.notifier).updateTickers(parsedTickers);
            }
          }
        }

        bool looksLikeMediaMap(Map m) {
          return m.containsKey('url') ||
              m.containsKey('media_url') ||
              m.containsKey('file_url') ||
              m.containsKey('file_path') ||
              m.containsKey('media') ||
              m.containsKey('path') ||
              m.containsKey('content_url') ||
              m.containsKey('image_url') ||
              m.containsKey('video_url') ||
              m.containsKey('file') ||
              m.containsKey('src');
        }

        List<dynamic> extractPlaylist(dynamic root) {
          if (root == null) return [];
          if (root is List) {
            if (root.isEmpty) return [];
            // Check if root is directly a list of media item maps
            if (root.first is Map && looksLikeMediaMap(root.first as Map)) {
              return root;
            }
            // If list of schedules or playlists, aggregate items from all elements
            final List<dynamic> combined = [];
            for (var elem in root) {
              final nested = extractPlaylist(elem);
              if (nested.isNotEmpty) {
                combined.addAll(nested);
              }
            }
            return combined.isNotEmpty ? combined : root;
          }
          if (root is Map) {
            final mapRoot = root as Map<String, dynamic>;
            const candidates = [
              'playlist',
              'playlist_items',
              'items',
              'media_items',
              'media',
              'contents',
              'content',
              'media_list',
              'files',
              'schedule',
              'schedules',
            ];
            for (final key in candidates) {
              if (mapRoot.containsKey(key) && mapRoot[key] != null) {
                final val = mapRoot[key];
                if (val is List && val.isNotEmpty) {
                  if (val.first is Map && looksLikeMediaMap(val.first as Map)) {
                    return val;
                  }
                  final nested = extractPlaylist(val);
                  if (nested.isNotEmpty) return nested;
                  return val;
                } else if (val is Map) {
                  final nested = extractPlaylist(val);
                  if (nested.isNotEmpty) return nested;
                }
              }
            }
            if (mapRoot.containsKey('data') && mapRoot['data'] != null) {
              final nested = extractPlaylist(mapRoot['data']);
              if (nested.isNotEmpty) return nested;
            }
            if (mapRoot.containsKey('cluster') && mapRoot['cluster'] != null) {
              final nested = extractPlaylist(mapRoot['cluster']);
              if (nested.isNotEmpty) return nested;
            }
          }
          return [];
        }

        final List<dynamic> playlistData = extractPlaylist(data);

        final List<MediaItem> items = playlistData
            .whereType<Map>()
            .map((json) => MediaItem.fromJson(Map<String, dynamic>.from(json)))
            .where((item) => item.url.isNotEmpty)
            .toList();

        print('Parsed ${items.length} valid media items from schedule.');

        // Update playlist in memory and SQLite
        await currentRef.read(playlistProvider.notifier).updatePlaylist(items);
      } else {
        print(
          'Schedule fetch returned error status: ${response.statusCode}, Body: ${response.body}',
        );
      }
    } catch (e) {
      print('Schedule synchronization failed: $e');
    }
  }

  dynamic _extractTextForLayout(Map<String, dynamic> data, String layout) {
    dynamic extract(Map<String, dynamic> map, String layoutType) {
      if (layoutType == 'header') {
        return map['header_text'] ?? map['headerText'];
      } else {
        return map['ticker_type'] ?? 
               map['tickerType'] ?? 
               map['tickers'] ?? 
               map['ticker'] ?? 
               map['ticker_text'] ?? 
               map['tickerText'] ?? 
               map['tickers_text'];
      }
    }

    dynamic textData = extract(data, layout);
    if (textData == null && data['data'] is Map) {
      textData = extract(data['data'] as Map<String, dynamic>, layout);
    }
    if (textData == null && data['cluster'] is Map) {
      textData = extract(data['cluster'] as Map<String, dynamic>, layout);
    }
    return textData;
  }
}
