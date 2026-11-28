import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:video_player/video_player.dart';

/// Metadata for synced media files.
class LocalMediaFile {
  final String name;
  final String localPath;
  final int sizeBytes;
  final String type; // 'vertical', 'horizontal', 'any'
  final String duration;

  LocalMediaFile({
    required this.name,
    required this.localPath,
    required this.sizeBytes,
    required this.type,
    required this.duration,
  });

  Map<String, String> toMap() {
    return {
      'name': name,
      'localPath': localPath,
      'size': '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB',
      'duration': duration,
      'type': type,
    };
  }
}

/// A service class to manage real pendrive / USB drive operations and file synchronization.
class PendriveService {
  /// Scans the operating system to detect connected USB / external storage roots.
  /// Uses path_provider directories to bypass Scoped Storage on Android, fallback scanning common mount paths.
  Future<List<String>> detectPendrives() async {
    debugPrint('Scanning for connected pendrives...');
    List<String> roots = [];

    try {
      if (Platform.isWindows) {
        // Scan standard Windows drive letters D: to Z:
        for (int code = 68; code <= 90; code++) {
          final driveLetter = String.fromCharCode(code);
          final path = '$driveLetter:\\';
          try {
            if (Directory(path).existsSync()) {
              roots.add(path);
            }
          } catch (e) {
            debugPrint('Error checking Windows path $path: $e');
          }
        }
      } else if (Platform.isAndroid) {
        // 1. Check Android app-specific external storage paths to bypass Scoped Storage limitations
        try {
          final externalDirs = await getExternalStorageDirectories();
          if (externalDirs != null) {
            for (var dir in externalDirs) {
              final path = dir.path;
              if (path.contains('/Android/data/')) {
                final parts = path.split('/Android/data/');
                final rootVolume = parts.first;
                if (rootVolume.isNotEmpty && rootVolume != '/storage/emulated/0' && !_isInternalStorage(rootVolume)) {
                  roots.add(rootVolume);
                }
              }
            }
          }
        } catch (e) {
          debugPrint('Error querying external storage directories: $e');
        }

        // 2. Fallback check for common Android mount roots (older APIs or custom STBs)
        final parentRoots = ['/storage', '/mnt/media_rw', '/mnt/usb', '/mnt'];
        final directRoots = [
          '/storage/usbdisk',
          '/mnt/usbdisk',
          '/storage/usbotg',
          '/mnt/usbotg',
          '/storage/usb_storage',
          '/mnt/usb_storage',
          '/mnt/sdcard',
        ];

        // Process parent directories (list their children as potential roots)
        for (var parentPath in parentRoots) {
          try {
            final dir = Directory(parentPath);
            if (dir.existsSync()) {
              final list = dir.listSync();
              for (var entity in list) {
                if (entity is Directory) {
                  final name = entity.path.split('/').last;
                  // Ignore emulated internal storage, system links, etc.
                  if (name != 'emulated' && name != 'self' && name != 'secure' && name != 'shared') {
                    final cleanPath = entity.path;
                    if (!roots.contains(cleanPath) && !_isInternalStorage(cleanPath)) {
                      roots.add(cleanPath);
                    }
                  }
                }
              }
            }
          } catch (e) {
            debugPrint('Error scanning/listing parent directory $parentPath: $e');
          }
        }

        // Process direct roots (add them if they exist and are accessible)
        for (var rootPath in directRoots) {
          try {
            final dir = Directory(rootPath);
            if (dir.existsSync()) {
              if (!roots.contains(rootPath) && !_isInternalStorage(rootPath)) {
                roots.add(rootPath);
              }
            }
          } catch (e) {
            debugPrint('Error checking direct root $rootPath: $e');
          }
        }
      }
    } catch (e) {
      debugPrint('Error detecting storage: $e');
    }

    // Clean up duplicate entries if any
    roots = roots.toSet().toList();

    debugPrint('Detected storage roots: $roots');
    return roots;
  }

  /// Locates the "PD" folder on a detected drive case-insensitively on Android.
  Future<String?> locatePDFolder(String driveRoot) async {
    final separator = Platform.isWindows ? '\\' : '/';
    
    // 1. Check root directory case-sensitive uppercase
    final pdPathUpper = '$driveRoot${driveRoot.endsWith(separator) ? '' : separator}PD';
    try {
      if (Directory(pdPathUpper).existsSync()) {
        return pdPathUpper;
      }
    } catch (e) {
      debugPrint('Error checking existence of $pdPathUpper: $e');
    }

    // 2. Check root directory case-sensitive lowercase
    final pdPathLower = '$driveRoot${driveRoot.endsWith(separator) ? '' : separator}pd';
    try {
      if (Directory(pdPathLower).existsSync()) {
        return pdPathLower;
      }
    } catch (e) {
      debugPrint('Error checking existence of $pdPathLower: $e');
    }

    // 3. On Android, check the app-specific external storage directory on this drive volume (bypasses Scoped Storage)
    if (Platform.isAndroid) {
      try {
        final externalDirs = await getExternalStorageDirectories();
        if (externalDirs != null) {
          for (var dir in externalDirs) {
            // Check if this app-specific directory resides on the scanned driveRoot volume
            if (dir.path.startsWith(driveRoot)) {
              final appPdPathUpper = '${dir.path}${dir.path.endsWith('/') ? '' : '/'}PD';
              if (Directory(appPdPathUpper).existsSync()) {
                debugPrint('Located PD folder in app-specific directory: $appPdPathUpper');
                return appPdPathUpper;
              }
              final appPdPathLower = '${dir.path}${dir.path.endsWith('/') ? '' : '/'}pd';
              if (Directory(appPdPathLower).existsSync()) {
                debugPrint('Located pd folder in app-specific directory: $appPdPathLower');
                return appPdPathLower;
              }
            }
          }
        }
      } catch (e) {
        debugPrint('Error scanning app-specific directories on $driveRoot: $e');
      }
    }

    // 4. Fallback check case-insensitively by listing the drive contents (Linux/Android)
    if (!Platform.isWindows) {
      try {
        final driveDir = Directory(driveRoot);
        if (driveDir.existsSync()) {
          final list = driveDir.listSync();
          for (var entity in list) {
            if (entity is Directory) {
              final dirName = entity.path.split(separator).last;
              if (dirName.toLowerCase() == 'pd') {
                return entity.path;
              }
            }
          }
        }
      } catch (e) {
        debugPrint('Error listing driveRoot $driveRoot (common Scoped Storage permission error): $e');
      }
    }
    
    return null;
  }

  /// Downloads (copies) all files from the USB "PD" folder into the local application document directory.
  /// Automatically cleans up (deletes) any local files that were removed from the USB drive.
  /// Returns a list of synced local files.
  Future<List<LocalMediaFile>> syncPDFolder(String usbPDFolderPath) async {
    debugPrint('Syncing files from $usbPDFolderPath to local sandbox...');
    List<LocalMediaFile> syncedFiles = [];

    try {
      final usbDir = Directory(usbPDFolderPath);
      if (!usbDir.existsSync()) return [];

      // Get local directory in app sandbox: AppDocuments/PD
      final appDocDir = await getApplicationDocumentsDirectory();
      final separator = Platform.isWindows ? '\\' : '/';
      final localPDPath = '${appDocDir.path}${separator}PD';
      final localPDDir = Directory(localPDPath);

      if (!localPDDir.existsSync()) {
        localPDDir.createSync(recursive: true);
      }

      // 1. Scan active files on USB drive
      final usbFiles = usbDir.listSync();
      final Set<String> activeUsbFileNames = {};

      for (var fileEntity in usbFiles) {
        if (fileEntity is File) {
          try {
            final fileName = fileEntity.path.split(separator).last;
            if (fileName.startsWith('.') || fileName.startsWith('~')) continue; // Skip hidden/temp files

            final usbSizeBytes = await fileEntity.length();
            if (usbSizeBytes == 0) continue; // Skip empty files

            activeUsbFileNames.add(fileName);
            final localFileDestination = '$localPDPath$separator$fileName';
            final localFile = File(localFileDestination);

            bool shouldCopy = true;
            if (localFile.existsSync()) {
              final localSizeBytes = await localFile.length();
              final usbModified = await fileEntity.lastModified();
              final localModified = await localFile.lastModified();
              // If size matches and local file is up to date, skip copying
              if (localSizeBytes == usbSizeBytes && !usbModified.isAfter(localModified.add(const Duration(seconds: 2)))) {
                shouldCopy = false;
              }
            }

            if (shouldCopy) {
              debugPrint('Copying/Updating $fileName to local storage ($usbSizeBytes bytes)...');
              await fileEntity.copy(localFileDestination);
            }

            final finalSize = await localFile.length();
            if (finalSize > 0) {
              syncedFiles.add(await buildMediaFile(fileName, localFile.path, finalSize));
            }
          } catch (fileError) {
            debugPrint('Failed to sync file ${fileEntity.path}: $fileError');
          }
        }
      }

      // 2. Remove obsolete local files that were deleted from the USB drive
      if (localPDDir.existsSync()) {
        final localEntities = localPDDir.listSync();
        for (var localEntity in localEntities) {
          if (localEntity is File) {
            final localFileName = localEntity.path.split(separator).last;
            if (localFileName.startsWith('.')) continue;

            if (!activeUsbFileNames.contains(localFileName)) {
              debugPrint('Deleting obsolete/removed file from local storage: $localFileName');
              try {
                localEntity.deleteSync();
              } catch (e) {
                debugPrint('Error deleting removed local file $localFileName: $e');
              }
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Sync failed: $e');
    }

    return syncedFiles;
  }

  /// Builds a [LocalMediaFile], determining orientation from the video's real
  /// dimensions when possible, falling back to filename keywords only if that fails.
  Future<LocalMediaFile> buildMediaFile(String fileName, String localPath, int sizeBytes) async {
    final nameLower = fileName.toLowerCase();
    String? type = await _probeVideoOrientation(localPath, fileName);

    type ??= () {
      if (nameLower.contains('vertical') || nameLower.contains('portrait')) {
        return 'vertical';
      } else if (nameLower.contains('horizontal') || nameLower.contains('landscape')) {
        return 'horizontal';
      }
      return 'any';
    }();

    // Assign mock duration since we do not have a video metadata parser package
    String duration = '0:30';
    if (nameLower.contains('short')) {
      duration = '0:15';
    } else if (nameLower.contains('long')) {
      duration = '2:00';
    }

    return LocalMediaFile(
      name: fileName,
      localPath: localPath,
      sizeBytes: sizeBytes,
      type: type,
      duration: duration,
    );
  }

  /// Reads the real width/height of a video file to determine its orientation.
  /// Returns 'vertical', 'horizontal', or null if it's not a video / can't be probed.
  Future<String?> _probeVideoOrientation(String localPath, String fileName) async {
    final ext = fileName.split('.').last.toLowerCase();
    const videoExts = {'mp4', 'mkv', 'mov', '3gp', 'webm', 'avi', 'm4v'};
    if (!videoExts.contains(ext)) return null;

    VideoPlayerController? controller;
    try {
      controller = VideoPlayerController.file(File(localPath));
      await controller.initialize();
      final size = controller.value.size;
      if (size.width <= 0 || size.height <= 0) return null;
      return size.width >= size.height ? 'horizontal' : 'vertical';
    } catch (e) {
      debugPrint('Could not probe video dimensions for $fileName: $e');
      return null;
    } finally {
      await controller?.dispose();
    }
  }

  /// Fallback/Dummy sync logic to run when no physical USB or PD folder is present.



  /// Fallback/Dummy sync logic to run when no physical USB or PD folder is present.
  /// Generates mock files inside local sandbox so the app is always runnable and fully demoable.
  Future<List<LocalMediaFile>> generateDemoLocalFiles() async {
    debugPrint('Generating dummy demo files in local sandbox...');
    List<LocalMediaFile> syncedFiles = [];

    try {
      final appDocDir = await getApplicationDocumentsDirectory();
      final localPDPath = '${appDocDir.path}${Platform.isWindows ? '\\' : '/'}PD';
      final localPDDir = Directory(localPDPath);

      if (!localPDDir.existsSync()) {
        localPDDir.createSync(recursive: true);
      }

      final demoFilesInfo = [
        {'name': 'retail_promo_vertical.mp4', 'type': 'vertical', 'duration': '0:30', 'size': 44564480},
        {'name': 'store_intro_landscape.mp4', 'type': 'horizontal', 'duration': '2:15', 'size': 123731968},
        {'name': 'summer_sale_portrait.mp4', 'type': 'vertical', 'duration': '0:15', 'size': 29464576},
        {'name': 'brand_marketing_landscape.mp4', 'type': 'horizontal', 'duration': '1:00', 'size': 89554944},
      ];

      for (var fileInfo in demoFilesInfo) {
        final fileName = fileInfo['name'] as String;
        final type = fileInfo['type'] as String;
        final duration = fileInfo['duration'] as String;
        final sizeBytes = fileInfo['size'] as int;

        final localFileDestination = '$localPDPath${Platform.isWindows ? '\\' : '/'}$fileName';
        final file = File(localFileDestination);

        if (!file.existsSync()) {
          // Write dummy bytes to simulate download / sync
          await file.writeAsBytes(List<int>.filled(100, 0));
        }

        syncedFiles.add(LocalMediaFile(
          name: fileName,
          localPath: file.path,
          sizeBytes: sizeBytes,
          type: type,
          duration: duration,
        ));
      }
    } catch (e) {
      debugPrint('Error generating demo files: $e');
    }

    return syncedFiles;
  }

  /// Saves the persistent application mode choice ('cloud' or 'pendrive').
  Future<void> saveSelectedMode(String mode) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/app_mode.txt');
      await file.writeAsString(mode);
      debugPrint('Saved app mode choice: $mode');
    } catch (e) {
      debugPrint('Error saving app mode choice: $e');
    }
  }

  /// Reads the persistent application mode choice. Returns null if not set.
  Future<String?> readSelectedMode() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/app_mode.txt');
      if (file.existsSync()) {
        final content = await file.readAsString();
        return content.trim();
      }
    } catch (e) {
      debugPrint('Error reading app mode choice: $e');
    }
    return null;
  }

  /// Clears the persistent app mode choice.
  Future<void> clearSelectedMode() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/app_mode.txt');
      if (file.existsSync()) {
        await file.delete();
      }
      debugPrint('Cleared app mode choice.');
    } catch (e) {
      debugPrint('Error clearing app mode: $e');
    }
  }

  /// Requests runtime storage permissions. Returns true if granted.
  Future<bool> requestStoragePermission() async {
    if (Platform.isAndroid) {
      // 1. For Android 11+ (API 30), check and request Manage External Storage
      try {
        var status = await Permission.manageExternalStorage.status;
        if (!status.isGranted) {
          status = await Permission.manageExternalStorage.request();
        }
        if (status.isGranted) {
          return true;
        }
      } catch (e) {
        debugPrint('Error requesting manageExternalStorage permission: $e');
      }

      // 2. Android 13+ (API 33+) granular media permissions
      try {
        final videosStatus = await Permission.videos.request();
        final photosStatus = await Permission.photos.request();
        if (videosStatus.isGranted || photosStatus.isGranted) {
          return true;
        }
      } catch (e) {
        debugPrint('Error requesting Android 13+ media permissions: $e');
      }

      // 3. Fallback check for standard storage permissions (Android 12 and below)
      try {
        var status = await Permission.storage.status;
        if (!status.isGranted) {
          status = await Permission.storage.request();
        }
        return status.isGranted;
      } catch (e) {
        debugPrint('Error requesting standard storage permission: $e');
      }
    }
    return true;
  }

  /// Returns the exact list of directory paths that the app checks when searching for a USB drive.
  Future<List<String>> getUSBCheckPaths() async {
    List<String> paths = [];
    if (Platform.isWindows) {
      for (int code = 68; code <= 90; code++) {
        paths.add('${String.fromCharCode(code)}:\\');
      }
    } else if (Platform.isAndroid) {
      // 1. App-specific external storage paths
      try {
        final externalDirs = await getExternalStorageDirectories();
        if (externalDirs != null) {
          for (var dir in externalDirs) {
            final path = dir.path;
            if (path.contains('/Android/data/')) {
              final parts = path.split('/Android/data/');
              final rootVolume = parts.first;
              if (rootVolume.isNotEmpty && rootVolume != '/storage/emulated/0') {
                paths.add('$rootVolume/ (App-Specific External Directory)');
              }
            }
          }
        }
      } catch (_) {}

      // 2. Parent directory search roots
      paths.add('/storage/* (scans all mounted subdirectories)');
      paths.add('/mnt/media_rw/* (scans all mounted subdirectories)');
      paths.add('/mnt/usb/* (scans all mounted subdirectories)');
      paths.add('/mnt/* (scans all mounted subdirectories)');

      // 3. Direct mount roots
      paths.addAll([
        '/storage/usbdisk',
        '/mnt/usbdisk',
        '/storage/usbotg',
        '/mnt/usbotg',
        '/storage/usb_storage',
        '/mnt/usb_storage',
        '/mnt/sdcard',
      ]);
    }
    return paths;
  }

  /// Saves the persistent application orientation choice ('vertical' or 'horizontal').
  Future<void> saveSelectedOrientation(String orientation) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/app_orientation.txt');
      await file.writeAsString(orientation);
      debugPrint('Saved app orientation choice: $orientation');
    } catch (e) {
      debugPrint('Error saving app orientation choice: $e');
    }
  }

  /// Reads the persistent application orientation choice. Returns null if not set.
  Future<String?> readSelectedOrientation() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/app_orientation.txt');
      if (file.existsSync()) {
        final content = await file.readAsString();
        return content.trim();
      }
    } catch (e) {
      debugPrint('Error reading app orientation choice: $e');
    }
    return null;
  }

  /// Programmatic helper to check if a storage path represents internal system storage.
  bool _isInternalStorage(String path) {
    try {
      final resolved = Directory(path).resolveSymbolicLinksSync();
      if (resolved == '/storage/emulated/0' ||
          resolved.startsWith('/storage/emulated') ||
          resolved == '/sdcard' ||
          resolved.startsWith('/storage/self')) {
        return true;
      }
    } catch (_) {}

    final cleanPath = path.toLowerCase();
    if (cleanPath.contains('emulated') ||
        cleanPath == '/storage/self' ||
        cleanPath.startsWith('/storage/self/') ||
        cleanPath == '/sdcard' ||
        cleanPath == '/mnt/sdcard') {
      return true;
    }
    return false;
  }
}
