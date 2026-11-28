import 'dart:io';
import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;
import '../models/media_item.dart';

class FileManager {
  static final FileManager instance = FileManager._init();
  final http.Client _client = http.Client();
  final Map<String, Future<String?>> _activeDownloads = {};
  String? _cachedMediaPath;

  FileManager._init();

  /// Produces a stable identifier for a media URL that ignores volatile
  /// query parameters (e.g. signed-URL tokens / expiry timestamps that CMS
  /// backends often rotate on every sync poll). Without this, the same
  /// underlying file would be re-hashed (and therefore re-downloaded from
  /// scratch) on every single sync, since the raw URL string keeps changing
  /// even though the actual media content is identical.
  String _stableUrlKey(String url) {
    final encodedUrl = url.trim().replaceAll(' ', '%20');
    try {
      final uri = Uri.parse(encodedUrl);
      // scheme + host + path only — deliberately drops query string (tokens,
      // expiry, cache-busting params) and fragment.
      return '${uri.scheme}://${uri.host}${uri.path}';
    } catch (_) {
      // Fallback: if URL fails to parse, strip everything from '?' manually.
      final qIndex = encodedUrl.indexOf('?');
      return qIndex == -1 ? encodedUrl : encodedUrl.substring(0, qIndex);
    }
  }

  /// Pre-initializes the cached media directory path synchronously.
  Future<void> initialize() async {
    if (kIsWeb) return;
    try {
      final directory = await getApplicationDocumentsDirectory();
      final dirPath = p.join(directory.path, 'media');
      final dir = Directory(dirPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _cachedMediaPath = dirPath;
    } catch (e) {
      print('FileManager initialization failed: $e');
    }
  }

  Future<String> get _localPath async {
    if (_cachedMediaPath != null) {
      return p.dirname(_cachedMediaPath!);
    }
    final directory = await getApplicationDocumentsDirectory();
    return directory.path;
  }

  Future<Directory> get _mediaDirectory async {
    if (_cachedMediaPath != null) {
      final dir = Directory(_cachedMediaPath!);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    }
    final path = await _localPath;
    final dir = Directory(p.join(path, 'media'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Returns the expected local file path for a given remote URL.
  Future<String> getExpectedLocalPath(
    String url, {
    String? itemType,
  }) async {
    if (_cachedMediaPath == null) {
      await initialize();
    }
    return getExpectedLocalPathSync(url, itemType: itemType);
  }

  /// Returns the expected local file path for a given remote URL (Synchronous).
  String getExpectedLocalPathSync(
    String url, {
    String? itemType,
  }) {
    final mediaPath = _cachedMediaPath ?? '';
    if (mediaPath.isEmpty) {
      return '';
    }
    final dir = Directory(mediaPath);
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    final encodedUrl = url.trim().replaceAll(' ', '%20');
    final uri = Uri.parse(encodedUrl);
    String extension = p.extension(uri.path).toLowerCase();
    const validMediaExts = {
      '.mp4',
      '.mov',
      '.mkv',
      '.webm',
      '.avi',
      '.3gp',
      '.m4v',
      '.jpg',
      '.jpeg',
      '.png',
      '.gif',
      '.webp',
      '.bmp',
    };
    if (extension.isEmpty || !validMediaExts.contains(extension)) {
      if (itemType != null) {
        extension = itemType == 'video' ? '.mp4' : '.jpeg';
      } else {
        extension = url.toLowerCase().contains('.mp4') ? '.mp4' : '.jpeg';
      }
    }
    // Use the stable key (query/token stripped) so a rotated signed-URL
    // token still maps to the SAME cached file instead of triggering a
    // fresh re-download every sync cycle.
    final urlHash = _stableUrlKey(url).hashCode.abs().toString();
    final localFileName = 'media_$urlHash$extension';
    return p.join(mediaPath, localFileName);
  }

  /// Downloads a file from the remote URL and saves it to local disk storage using Dio.
  /// On Web, it bypasses downloading and returns the original URL.
  Future<String?> downloadFile(
    String url,
    int itemId, {
    String? itemType,
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (kIsWeb) {
      return url; // Direct URL streaming fallback on Web
    }

    final encodedUrl = url.trim().replaceAll(' ', '%20');
    final urlHash = _stableUrlKey(url).hashCode.abs().toString();

    // 1. Check if download is already in progress for this exact URL (Synchronous check!)
    if (_activeDownloads.containsKey(urlHash)) {
      print('Download already in progress for URL, waiting: $url');
      return await _activeDownloads[urlHash];
    }

    final completer = Completer<String?>();
    _activeDownloads[urlHash] = completer.future;

    if (_cachedMediaPath == null) {
      await initialize();
    }

    String? localFilePath;
    String? tempFilePath;
    try {
      localFilePath = getExpectedLocalPathSync(url, itemType: itemType);
      tempFilePath = '$localFilePath.tmp';
      final file = File(localFilePath);
      final tempFile = File(tempFilePath);

      // Return path if file is already fully downloaded, non-empty, and not an HTML error page
      if (await file.exists() && await file.length() > 0) {
        if (await _looksLikeHtmlErrorFile(file)) {
          print(
            'Cached file ID $itemId looks like an HTML error page, deleting and re-downloading: $localFilePath',
          );
          await file.delete();
        } else {
          print(
            'Media file ID $itemId already exists locally at: $localFilePath',
          );
          if (onProgress != null) onProgress(1.0);
          completer.complete(localFilePath);
          return localFilePath;
        }
      }

      if (isCancelled?.call() == true) {
        completer.complete(null);
        return null;
      }

      final uri = Uri.parse(encodedUrl);
      print(
        'Downloading media file ID $itemId via single-threaded stream...',
      );
      final downloadedTempPath = await _downloadSingleThreaded(
        uri,
        tempFile,
        -1, // Bypassing HEAD request: totalBytes is determined dynamically from the GET response
        onProgress,
        isCancelled: isCancelled,
      );

      if (isCancelled?.call() == true) {
        completer.complete(null);
        return null;
      }

      if (downloadedTempPath != null) {
        final downloadedTempFile = File(downloadedTempPath);
        if (await downloadedTempFile.exists() &&
            await downloadedTempFile.length() > 0) {
          if (await file.exists()) {
            await file.delete();
          }
          await downloadedTempFile.rename(localFilePath);
          print(
            'Successfully completed download for ID $itemId: $localFilePath',
          );
          completer.complete(localFilePath);
          return localFilePath;
        }
      }
      completer.complete(null);
      return null;
    } catch (e) {
      completer.complete(null);
      print('Media download error for ID $itemId: $e');
      // Clean up partial file on failure if it exists
      try {
        if (tempFilePath != null) {
          final tempFile = File(tempFilePath);
          if (await tempFile.exists()) {
            await tempFile.delete();
          }
        }
      } catch (_) {}
      return null;
    } finally {
      _activeDownloads.remove(urlHash);
    }
  }

  Future<bool> _looksLikeHtmlErrorFile(File file) async {
    try {
      final raf = await file.open();
      try {
        final headerBytes = await raf.read(64);
        return _isHtmlOrJsonPayload(headerBytes);
      } finally {
        await raf.close();
      }
    } catch (_) {
      return false;
    }
  }

  bool _isHtmlOrJsonPayload(List<int> bytes) {
    if (bytes.isEmpty) return false;
    final sample = String.fromCharCodes(bytes.take(64)).trimLeft().toLowerCase();
    return sample.startsWith('<!doctype') ||
        sample.startsWith('<html') ||
        sample.startsWith('<head') ||
        sample.startsWith('{"message"') ||
        sample.startsWith('{"error"');
  }

  Future<String?> _downloadSingleThreaded(
    Uri uri,
    File file,
    int totalBytes,
    void Function(double progress)? onProgress, {
    bool Function()? isCancelled,
  }) async {
    final request = http.Request('GET', uri);
    request.headers['User-Agent'] =
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36';
    final response = await _client
        .send(request)
        .timeout(const Duration(minutes: 5));

    if (response.statusCode == 200) {
      final contentType = (response.headers['content-type'] ?? '').toLowerCase();
      if (contentType.startsWith('text/') ||
          contentType.contains('application/json') ||
          contentType.contains('application/xml')) {
        throw Exception('Unexpected non-media content-type: $contentType');
      }
      final total = totalBytes > 0
          ? totalBytes
          : (response.contentLength ?? -1);
      int received = 0;
      bool checkedMagicBytes = false;

      final sink = file.openWrite();
      int lastPercent = -1;
      try {
        await for (final chunk in response.stream.timeout(
          const Duration(minutes: 5),
        )) {
          if (isCancelled?.call() == true)
            throw Exception('Download cancelled');
          if (!checkedMagicBytes && chunk.isNotEmpty) {
            checkedMagicBytes = true;
            if (_isHtmlOrJsonPayload(chunk)) {
              throw Exception('Server returned HTML/JSON payload instead of media');
            }
          }
          sink.add(chunk);
          received += chunk.length;
          if (total > 0 && onProgress != null) {
            final percent = (received * 100 ~/ total);
            if (percent != lastPercent) {
              lastPercent = percent;
              onProgress(received / total);
            }
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (received == 0) {
        throw Exception('Downloaded empty 0-byte response');
      }
      print('Successfully finished single-threaded download: ${file.path}');
      return file.path;
    } else {
      throw Exception(
        'Failed to download: HTTP Status Code ${response.statusCode}',
      );
    }
  }

  /// Deletes local media files that are no longer referenced in the active playlist.
  Future<void> cleanUnusedFiles(List<MediaItem> activeItems) async {
    if (kIsWeb) return;

    try {
      final dir = await _mediaDirectory;
      final localFiles = dir.listSync();

      // Gather prefixes of files that should remain in cache
      final Set<String> expectedPrefixes = {};
      for (final item in activeItems) {
        final urlHash = _stableUrlKey(item.url).hashCode.abs().toString();
        expectedPrefixes.add('media_$urlHash');
        if (item.localPath != null) {
          expectedPrefixes.add(p.basenameWithoutExtension(item.localPath!));
        }
      }

      // Sweep media folder and delete unreferenced assets
      for (final entity in localFiles) {
        if (entity is File) {
          final name = p.basename(entity.path);
          // Do not delete temporary files as they belong to active downloads
          if (name.endsWith('.tmp')) continue;

          final nameWithoutExt = p.basenameWithoutExtension(entity.path);
          bool isExpected = expectedPrefixes.contains(nameWithoutExt);
          if (!isExpected) {
            for (final prefix in expectedPrefixes) {
              if (nameWithoutExt.startsWith(prefix)) {
                isExpected = true;
                break;
              }
            }
          }
          if (!isExpected) {
            print('Deleting unused cached file: ${entity.path}');
            await entity.delete();
          }
        }
      }
    } catch (e) {
      print('Media cleanup error: $e');
    }
  }

  /// Helper to clear all media files in the folder (e.g. on unlinking).
  Future<void> clearAllCachedMedia() async {
    if (kIsWeb) return;

    try {
      final dir = await _mediaDirectory;
      if (await dir.exists()) {
        await dir.delete(recursive: true);
        await dir.create(recursive: true);
      }
      _cachedMediaPath = dir.path;
    } catch (e) {
      print('Clear cached media error: $e');
    }
  }
}
