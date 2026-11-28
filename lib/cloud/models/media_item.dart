import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;

class MediaItem {
  final int id;
  final String url;
  final String type; // 'image' or 'video'
  final int duration; // in seconds
  final int order;
  final String? localPath; // For cached offline storage
  final ScheduleConfig? schedule;
  final bool? isLandscape; // For dynamic rotation caching

  MediaItem({
    required this.id,
    required this.url,
    required this.type,
    required this.duration,
    required this.order,
    this.localPath,
    this.schedule,
    this.isLandscape,
  });

  MediaItem copyWith({
    int? id,
    String? url,
    String? type,
    int? duration,
    int? order,
    String? localPath,
    bool clearLocalPath = false,
    ScheduleConfig? schedule,
    bool? isLandscape,
  }) {
    return MediaItem(
      id: id ?? this.id,
      url: url ?? this.url,
      type: type ?? this.type,
      duration: duration ?? this.duration,
      order: order ?? this.order,
      localPath: clearLocalPath ? null : (localPath ?? this.localPath),
      schedule: schedule ?? this.schedule,
      isLandscape: isLandscape ?? this.isLandscape,
    );
  }

  static const List<String> _urlKeys = [
    'url',
    'media_url',
    'file_url',
    'file_path',
    'path',
    'content_url',
    'image_url',
    'video_url',
    'media',
    'file',
    'src',
  ];

  static const Set<String> _videoExtensions = {
    '.mp4',
    '.mov',
    '.mkv',
    '.webm',
    '.avi',
    '.3gp',
    '.m4v',
    '.ts',
    '.m3u8',
  };

  static const Set<String> _loopbackHosts = {
    'localhost',
    '127.0.0.1',
    '0.0.0.0',
    '::1',
  };

  /// Normalizes relative, protocol-relative, HTTP viewsys, and misconfigured
  /// loopback (`localhost` / `127.0.0.1`) CMS URLs to `https://viewsys.co.in`.
  static String normalizeMediaUrl(String rawUrl) {
    var url = rawUrl.trim();
    if (url.isEmpty) return '';

    if (url.startsWith('//')) {
      url = 'https:$url';
    } else if (!url.startsWith('http://') && !url.startsWith('https://')) {
      const baseUrl = 'https://viewsys.co.in';
      final cleanUrl = url.startsWith('/') ? url : '/$url';
      url = '$baseUrl$cleanUrl';
    }

    url = url.replaceAll(' ', '%20');

    final parsed = Uri.tryParse(url);
    if (parsed != null && _loopbackHosts.contains(parsed.host.toLowerCase())) {
      final path = parsed.path.startsWith('/') ? parsed.path : '/${parsed.path}';
      final query = parsed.hasQuery ? '?${parsed.query}' : '';
      return 'https://viewsys.co.in$path$query';
    }

    // Only upgrade viewsys.co.in to https, preserve other HTTP endpoints
    if (url.startsWith('http://viewsys.co.in')) {
      url = url.replaceFirst('http://viewsys.co.in', 'https://viewsys.co.in');
    }
    return url;
  }

  factory MediaItem.fromJson(Map<String, dynamic> rawJson) {
    // Unwrap nested media/file/content maps when CMS wraps media metadata inside a child object
    Map<String, dynamic> json = rawJson;
    for (final nestedKey in const ['media', 'file', 'content', 'asset']) {
      final nested = rawJson[nestedKey];
      if (nested is Map) {
        json = {
          ...Map<String, dynamic>.from(nested),
          ...rawJson,
        };
        break;
      }
    }

    // Look for the first non-empty string URL under all common CMS field names
    String rawUrl = '';
    for (final key in _urlKeys) {
      final rawVal = json[key];
      if (rawVal is Map || rawVal is List) continue;
      final candidate = rawVal?.toString().trim() ?? '';
      if (candidate.isNotEmpty && candidate.toLowerCase() != 'null') {
        rawUrl = candidate;
        break;
      }
    }

    final url = normalizeMediaUrl(rawUrl);

    int parsedId = int.tryParse(json['id']?.toString() ?? json['media_id']?.toString() ?? '') ?? 0;
    if (parsedId == 0 && url.isNotEmpty) {
      parsedId = url.hashCode.abs();
    }

    // Auto-detect type if not provided or vague
    String rawType = json['type']?.toString() ??
                     json['media_type']?.toString() ??
                     json['file_type']?.toString() ??
                     json['mime_type']?.toString() ??
                     '';
    rawType = rawType.trim().toLowerCase();

    final parsedPath = (Uri.tryParse(url)?.path ?? url).toLowerCase();
    final bool hasVideoType = rawType.contains('video') ||
        rawType == 'mp4' ||
        rawType == 'mov' ||
        rawType == 'mkv' ||
        rawType == 'webm';
    final bool hasVideoExt = _videoExtensions.any(parsedPath.endsWith);
    final String type = (hasVideoType || hasVideoExt) ? 'video' : 'image';

    int parsedDuration = int.tryParse(
      json['duration']?.toString() ??
      json['play_time']?.toString() ??
      json['time']?.toString() ??
      json['display_time']?.toString() ??
      '',
    ) ?? 10;
    if (parsedDuration <= 0) {
      parsedDuration = 10;
    }
    final orderStr = json['order']?.toString() ??
                     json['sort_order']?.toString() ??
                     json['sequence']?.toString() ??
                     json['position']?.toString() ??
                     '';
    final parsedOrder = int.tryParse(orderStr) ?? 0;

    ScheduleConfig? scheduleConfig;
    if (json['schedule'] is Map) {
      scheduleConfig = ScheduleConfig.fromJson(json['schedule'] as Map<String, dynamic>);
    } else if (json['start_datetime'] != null || json['start_time'] != null || json['from_date'] != null) {
      scheduleConfig = ScheduleConfig.fromJson(json);
    }

    return MediaItem(
      id: parsedId,
      url: url,
      type: type,
      duration: parsedDuration,
      order: parsedOrder,
      localPath: json['local_path'] as String?,
      schedule: scheduleConfig,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'url': url,
      'type': type,
      'duration': duration,
      'order': order,
      'local_path': localPath,
      'schedule': schedule?.toJson(),
    };
  }

  /// Checks if the media file is downloaded and cached locally on disk.
  bool isLocallyAvailable() {
    if (kIsWeb) return true;
    if (localPath == null || localPath!.isEmpty) return false;
    try {
      final file = File(localPath!);
      return file.existsSync() && file.lengthSync() > 0;
    } catch (_) {
      return false;
    }
  }

  /// Determines if this media item should be displayed right now based on its schedule and connectivity.
  bool isValidNow(DateTime now, {bool isOnline = true, bool ignoreSchedule = false}) {
    // Only block video if OFFLINE and not downloaded locally (when online, video can stream immediately)
    if (type == 'video' && !isLocallyAvailable() && !isOnline) {
      return false;
    }

    // If offline, the item must be locally cached to be displayed
    if (!isOnline && !isLocallyAvailable()) {
      return false;
    }

    if (ignoreSchedule) return true;

    final sched = schedule;
    if (sched == null) return true; // No schedule implies persistent fallback execution

    // Check date-time range boundaries
    if (sched.startDatetime != null && now.isBefore(sched.startDatetime!)) {
      return false;
    }
    if (sched.endDatetime != null && now.isAfter(sched.endDatetime!)) {
      return false;
    }

    // Check specific days of the week restriction (1 = Monday, 7 = Sunday)
    if (sched.daysOfWeek != null && sched.daysOfWeek!.isNotEmpty) {
      if (!sched.daysOfWeek!.contains(now.weekday)) {
        return false;
      }
    }

    return true;
  }
}

class ScheduleConfig {
  final DateTime? startDatetime;
  final DateTime? endDatetime;
  final List<int>? daysOfWeek;
  final String type; // e.g., 'broadcast'
  final int priority;

  ScheduleConfig({
    this.startDatetime,
    this.endDatetime,
    this.daysOfWeek,
    required this.type,
    required this.priority,
  });

  factory ScheduleConfig.fromJson(Map<String, dynamic> json) {
    DateTime? start;
    final rawStart = json['start_datetime'] ?? json['start_time'] ?? json['start_date'] ?? json['from_date'] ?? json['start_at'];
    if (rawStart != null) {
      start = DateTime.tryParse(rawStart.toString());
    }
    DateTime? end;
    final rawEnd = json['end_datetime'] ?? json['end_time'] ?? json['end_date'] ?? json['to_date'] ?? json['end_at'];
    if (rawEnd != null) {
      end = DateTime.tryParse(rawEnd.toString());
    }

    List<int>? days;
    if (json['days_of_week'] != null) {
      try {
        final rawDays = json['days_of_week'];
        if (rawDays is List) {
          days = rawDays
              .map((e) => int.tryParse(e.toString()))
              .whereType<int>()
              .toList();
        } else if (rawDays is String) {
          final cleanStr = rawDays.replaceAll('[', '').replaceAll(']', '').trim();
          if (cleanStr.isNotEmpty) {
            days = cleanStr
                .split(',')
                .map((e) => int.tryParse(e.trim()))
                .whereType<int>()
                .toList();
          }
        }
      } catch (e) {
        print('Error parsing days_of_week in ScheduleConfig: $e');
      }
    }

    final parsedPriority = int.tryParse(json['priority']?.toString() ?? '') ?? 1;

    return ScheduleConfig(
      startDatetime: start,
      endDatetime: end,
      daysOfWeek: days,
      type: json['type'] as String? ?? 'broadcast',
      priority: parsedPriority,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'start_datetime': startDatetime?.toIso8601String(),
      'end_datetime': endDatetime?.toIso8601String(),
      'days_of_week': daysOfWeek,
      'type': type,
      'priority': priority,
    };
  }
}
