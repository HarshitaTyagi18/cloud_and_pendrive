import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';
import '../pendrive_service.dart';
import '../widgets/logo.dart';

/// The Orientation Selection screen where users choose their playback layout
/// (Vertical or Horizontal) and the content file from the pendrive to play.
class OrientationScreen extends StatefulWidget {
  const OrientationScreen({super.key});

  @override
  State<OrientationScreen> createState() => _OrientationScreenState();
}

class _OrientationScreenState extends State<OrientationScreen> {
  final PendriveService _pendriveService = PendriveService();
  String? _selectedOrientation; // 'vertical' or 'horizontal'
  bool _isLoading = false;
  List<Map<String, String>> _mediaFiles = [];

  Timer? _usbMonitorTimer;

  // Orientation ek baar select/save hone ke baad, dobara picker UI kabhi
  // nahi dikhana — sirf playback screen ya loading state dikhega.
  bool _orientationLocked = false;

  @override
  void initState() {
    super.initState();
    _initializeApp();
  }

  Future<void> _initializeApp() async {
    // 1. Load cached files
    await _loadMediaFiles();

    // 2. Read saved orientation
    final savedOrientation = await _pendriveService.readSelectedOrientation();
    if (savedOrientation != null && mounted) {
      setState(() {
        _selectedOrientation = savedOrientation;
        _orientationLocked = true;
      });
      _updateDeviceOrientation(savedOrientation);

      // Play local content immediately if files exist
            // Play all available content, regardless of type — orientation only
      // controls the screen lock, not which files are eligible to play.
      if (_mediaFiles.isNotEmpty) {
        _startPlaybackPlaylist(_mediaFiles);
      }

      // Check for USB and run silent background sync
      _runSilentUSBSync();
    }

    // 3. Start normal monitor
    _startUSBMonitor();
  }

  Future<void> _runSilentUSBSync() async {
    final drives = await _pendriveService.detectPendrives();
    if (drives.isEmpty) return;

    String? usbPDPath;
    for (var drive in drives) {
      final pdPath = await _pendriveService.locatePDFolder(drive);
      if (pdPath != null) {
        usbPDPath = pdPath;
        break;
      }
    }

    if (usbPDPath != null) {
      debugPrint('Background USB sync checking from $usbPDPath...');
      final synced = await _pendriveService.syncPDFolder(usbPDPath);
      
      if (mounted) {
        final newPlaylist = synced.map((file) => file.toMap()).toList();
        
        // Check if the playlist actually changed (number of files, file names, paths, or sizes)
        bool hasChanged = _mediaFiles.length != newPlaylist.length;
        if (!hasChanged) {
          for (int i = 0; i < _mediaFiles.length; i++) {
            if (_mediaFiles[i]['name'] != newPlaylist[i]['name'] ||
                _mediaFiles[i]['localPath'] != newPlaylist[i]['localPath'] ||
                _mediaFiles[i]['size'] != newPlaylist[i]['size']) {
              hasChanged = true;
              break;
            }
          }
        }
        
        if (hasChanged) {
          debugPrint('Sync detected changed/deleted USB content (${newPlaylist.length} files). Updating playlist...');
          setState(() {
            _mediaFiles = newPlaylist;
          });
          
          if (_selectedOrientation != null && _mediaFiles.isNotEmpty) {
            Navigator.of(context).popUntil((route) => route.isFirst);
            _startPlaybackPlaylist(_mediaFiles);
          } else if (_selectedOrientation != null && _mediaFiles.isEmpty) {
            Navigator.of(context).popUntil((route) => route.isFirst);
          }
        } else {
          debugPrint('Background sync completed: content unchanged.');
        }
      }
    }
  }

  @override
  void dispose() {
    _usbMonitorTimer?.cancel();
    // Reset to default orientations when leaving this configuration screen
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    super.dispose();
  }

  void _updateDeviceOrientation(String orientation) {
    try {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } catch (_) {}
    if (orientation == 'horizontal') {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
    }
  }

  Future<void> _loadMediaFiles() async {
    setState(() {
      _isLoading = true;
    });

    try {
      final appDocDir = await getApplicationDocumentsDirectory();
      final localPDPath = '${appDocDir.path}${Platform.isWindows ? '\\' : '/'}PD';
      final localPDDir = Directory(localPDPath);

      if (localPDDir.existsSync()) {
        final list = localPDDir.listSync();
        List<Map<String, String>> existingFiles = [];
        for (var entity in list) {
          if (entity is File) {
            try {
              final fileName = entity.path.split(Platform.isWindows ? '\\' : '/').last;
              if (fileName.startsWith('.')) continue; // Skip hidden/system files

              final sizeBytes = entity.lengthSync();
              if (sizeBytes == 0) continue; // Skip empty files

              final localMediaFile = await _pendriveService.buildMediaFile(
                fileName,
                entity.path,
                sizeBytes,
              );

              existingFiles.add(localMediaFile.toMap());
            } catch (fileError) {
              debugPrint('Error reading cache file info for ${entity.path}: $fileError');
            }
          }
        }

        if (existingFiles.isNotEmpty) {
          setState(() {
            _mediaFiles = existingFiles;
            _isLoading = false;
          });
          return;
        }
      }
    } catch (e) {
      debugPrint('Error loading cached files: $e');
    }

    setState(() {
      _mediaFiles = [];
      _isLoading = false;
    });
  }

  void _startUSBMonitor() {
    _usbMonitorTimer?.cancel();
    _usbMonitorTimer = Timer.periodic(const Duration(seconds: 4), (timer) async {
      if (!mounted || _isLoading) return;

      final drives = await _pendriveService.detectPendrives();

      if (drives.isNotEmpty) {
        _runSilentUSBSync();
      }
    });
  }

  Future<void> _startUSBSyncFlow() async {
    setState(() {
      _isLoading = true;
    });

    final hasPermission = await _pendriveService.requestStoragePermission();
    final drives = await _pendriveService.detectPendrives();

    if (drives.isEmpty && !hasPermission) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Storage permissions are required to scan USB drives.'),
            backgroundColor: Colors.redAccent,
          ),
        );
        setState(() {
          _isLoading = false;
        });
      }
      return;
    }

    if (drives.isEmpty) {
      final checkPaths = await _pendriveService.getUSBCheckPaths();
      _showNoUSBDialog(drivesDetected: false, checkPaths: checkPaths);
      return;
    }

    String? usbPDPath;
    for (var drive in drives) {
      final pdPath = await _pendriveService.locatePDFolder(drive);
      if (pdPath != null) {
        usbPDPath = pdPath;
        break;
      }
    }

    if (usbPDPath != null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('USB "PD" folder detected. Copying media locally...'),
          duration: Duration(seconds: 2),
        ),
      );

      final synced = await _pendriveService.syncPDFolder(usbPDPath);
      
      if (!mounted) return;
      setState(() {
        _mediaFiles = synced.map((file) => file.toMap()).toList();
        _isLoading = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Successfully synced ${synced.length} files from USB drive!'),
          backgroundColor: Colors.green.shade700,
        ),
      );

      _autoPlayContent();
    } else {
      final checkPaths = await _pendriveService.getUSBCheckPaths();
      _showNoUSBDialog(drivesDetected: true, detectedRoots: drives, checkPaths: checkPaths);
    }
  }

  void _showNoUSBDialog({
    required bool drivesDetected,
    List<String>? detectedRoots,
    required List<String> checkPaths,
  }) {
    setState(() {
      _isLoading = false;
    });

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Row(
            children: [
              Icon(
                drivesDetected ? Icons.folder_off_rounded : Icons.usb_off_rounded,
                color: Colors.orange,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  drivesDetected ? 'USB Found (No "PD" Folder)' : 'USB Drive Not Detected',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    drivesDetected
                        ? 'We successfully detected a USB storage volume at:\n'
                            '${detectedRoots?.join(', ')}\n\n'
                            'However, it does NOT contain a folder named "PD" (case-insensitive).\n\n'
                            'Please make sure you have created a folder named "PD" on the root of your USB drive, and copied your signage media files (.mp4 or images) inside it.'
                        : 'We could not detect any connected USB drives.\n\n'
                            'Please ensure your USB drive is plugged securely into the device\'s USB port and try again.',
                    style: const TextStyle(fontSize: 14, height: 1.4),
                  ),
                  const SizedBox(height: 16),
                  const Divider(),
                  const SizedBox(height: 12),
                  const Text(
                    'Checked Storage Paths:',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: Colors.black54,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: checkPaths.map((path) => Padding(
                        padding: const EdgeInsets.only(bottom: 6.0),
                        child: Text(
                          '• $path',
                          style: const TextStyle(
                            fontFamily: 'Courier',
                            fontSize: 11,
                            color: Colors.black87,
                          ),
                        ),
                      )).toList(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
              },
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.of(dialogContext).pop();
                setState(() {
                  _isLoading = true;
                });
                final demoFiles = await _pendriveService.generateDemoLocalFiles();
                if (!mounted) return;
                setState(() {
                  _mediaFiles = demoFiles.map((file) => file.toMap()).toList();
                  _isLoading = false;
                });
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Loaded offline demo content.')),
                );
                _autoPlayContent();
              },
              child: const Text('Use Demo Content'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                _startUSBSyncFlow();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1976D2),
                foregroundColor: Colors.white,
              ),
              child: const Text('Retry Scan'),
            ),
          ],
        );
      },
    );
  }

  void _startPlaybackPlaylist(List<Map<String, String>> playlist) async {
    final route = MaterialPageRoute(
      builder: (context) => PlaybackSimulatorScreen(
        playlist: playlist,
        orientation: _selectedOrientation!,
        fileName: playlist[0]['name'] ?? '',
        durationText: playlist[0]['duration'] ?? '0:30',
        localPath: playlist[0]['localPath'],
      ),
    );

    if (_orientationLocked) {
      // Orientation already saved from a previous run — replace this
      // config screen entirely so the picker UI is never reachable again
      // via back button; playback screen becomes the pendrive "home".
      await Navigator.of(context).pushReplacement(route);
    } else {
      await Navigator.of(context).push(route);
    }

    // Re-apply immediate orientation when returning from the simulator
    if (mounted && _selectedOrientation != null) {
      _updateDeviceOrientation(_selectedOrientation!);
    }
  }

    void _autoPlayContent() {
    if (_selectedOrientation == null) return;

    if (_mediaFiles.isNotEmpty) {
      _startPlaybackPlaylist(_mediaFiles);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No media files found to play.'),
          backgroundColor: Colors.orange,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Orientation already saved: never show the picker again. Playback
    // navigation happens via pushReplacement in _initializeApp — this
    // build only briefly renders while that navigation is in flight.
    if (_orientationLocked) {
      if (_mediaFiles.isEmpty) {
        return WillPopScope(
          onWillPop: () async => false,
          child: Scaffold(
            backgroundColor: Colors.black,
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(32.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.usb_rounded, size: 64, color: Colors.blueAccent),
                    const SizedBox(height: 20),
                    const Text(
                      'No Media Files Found in "PD" Folder',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Please connect a USB drive with valid videos or photos inside the "PD" folder.\nThe player will automatically sync and start playback when detected.',
                      style: TextStyle(
                        color: Colors.grey.shade400,
                        fontSize: 14,
                        height: 1.4,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    ElevatedButton.icon(
                      onPressed: () {
                        _startUSBSyncFlow();
                      },
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Scan USB Now'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blueAccent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      return WillPopScope(
        onWillPop: () async => false,
        child: const Scaffold(
          backgroundColor: Colors.black,
          body: Center(
            child: CircularProgressIndicator(color: Colors.white54),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF7F9FB),
            appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0.5,
        toolbarHeight: 72,
        title: const SizedBox(
          height: 60,
          child: FittedBox(
            fit: BoxFit.contain,
            child: TheLocadsLogo(fontSize: 22),
          ),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Configure Playback',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Colors.black87,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              const Text(
                'Choose the screen orientation of this signage player. Sync and playback will start automatically.',
                style: TextStyle(
                  fontSize: 14,
                  color: Colors.grey,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 40),

              // Orientation Section
              const Text(
                'Select Screen Orientation',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Colors.black87,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  // Vertical Card
                  Expanded(
                    child: _OrientationCard(
                      id: 'vertical',
                      title: 'Vertical Mode',
                      subtitle: 'Portrait Signage',
                      icon: Icons.stay_current_portrait_rounded,
                      isSelected: _selectedOrientation == 'vertical',
                      onTap: () async {
                        setState(() {
                          _selectedOrientation = 'vertical';
                        });
                        await _pendriveService.saveSelectedOrientation('vertical');
                        _updateDeviceOrientation('vertical');
                        _startUSBSyncFlow();
                      },
                    ),
                  ),
                  const SizedBox(width: 16),
                  // Horizontal Card
                  Expanded(
                    child: _OrientationCard(
                      id: 'horizontal',
                      title: 'Horizontal Mode',
                      subtitle: 'Landscape Display',
                      icon: Icons.stay_current_landscape_rounded,
                      isSelected: _selectedOrientation == 'horizontal',
                      onTap: () async {
                        setState(() {
                          _selectedOrientation = 'horizontal';
                        });
                        await _pendriveService.saveSelectedOrientation('horizontal');
                        _updateDeviceOrientation('horizontal');
                        _startUSBSyncFlow();
                      },
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 40),
              if (_isLoading)
                const Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 16),
                      Text(
                        'Scanning USB drive and syncing media...',
                        style: TextStyle(color: Colors.grey, fontSize: 14),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OrientationCard extends StatefulWidget {
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;

  const _OrientationCard({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  @override
  State<_OrientationCard> createState() => _OrientationCardState();
}

class _OrientationCardState extends State<_OrientationCard> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final primaryColor = widget.id == 'vertical' ? const Color(0xFFE91E63) : const Color(0xFF1976D2);
    final showActive = widget.isSelected || _isFocused;

    return Focus(
      onFocusChange: (focused) {
        setState(() {
          _isFocused = focused;
        });
      },
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.select ||
             event.logicalKey == LogicalKeyboardKey.enter ||
             event.logicalKey == LogicalKeyboardKey.numpadEnter ||
             event.logicalKey == LogicalKeyboardKey.space)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _isFocused ? Colors.grey.shade100 : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: showActive ? primaryColor : Colors.grey.shade200,
              width: showActive ? 2.5 : 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: showActive ? primaryColor.withAlpha(30) : Colors.black.withAlpha(5),
                blurRadius: showActive ? 12 : 6,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            children: [
              Icon(
                widget.icon,
                size: 48,
                color: showActive ? primaryColor : Colors.grey.shade400,
              ),
              const SizedBox(height: 12),
              Text(
                widget.title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: showActive ? primaryColor : Colors.black87,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                widget.subtitle,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.grey.shade600,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The full-screen playback view that enforces screen rotation, plays real images/videos, or simulates a player.
class PlaybackSimulatorScreen extends StatefulWidget {
  final String fileName;
  final String orientation;
  final String durationText;
  final String? localPath;
  final String? networkUrl;
  final List<Map<String, String>>? playlist;

  const PlaybackSimulatorScreen({
    super.key,
    required this.fileName,
    required this.orientation,
    required this.durationText,
    this.localPath,
    this.networkUrl,
    this.playlist,
  });

  @override
  State<PlaybackSimulatorScreen> createState() => _PlaybackSimulatorScreenState();
}

class _PlaybackSimulatorScreenState extends State<PlaybackSimulatorScreen> with TickerProviderStateMixin {
  AnimationController? _progressController;
  VideoPlayerController? _videoController;

  bool _isRealVideo = false;
  bool _isRealImage = false;
  bool _videoInitialized = false;
  bool _hasMediaError = false;

  int _playlistIndex = 0;
  bool _transitioning = false;

  // Current playing item info
  late String _currentDurationText;
  String? _currentLocalPath;

  @override
  void initState() {
    super.initState();
    _applyOrientationSettings();
    
    if (widget.playlist != null && widget.playlist!.isNotEmpty) {
      _playlistIndex = 0;
      _loadPlaylistItem(_playlistIndex);
    } else {
      _currentDurationText = widget.durationText;
      _currentLocalPath = widget.localPath;
      _checkMediaTypeAndInitialize();
    }
  }

  Future<void> _loadPlaylistItem(int index) async {
    _transitioning = true;

    // Dispose current controllers if any
    if (_videoController != null) {
      await _videoController!.dispose();
      _videoController = null;
    }
    _progressController?.stop();
    _progressController?.dispose();
    _progressController = null;

    final item = widget.playlist![index];
    setState(() {
      _playlistIndex = index;
      _currentDurationText = item['duration'] ?? '0:30';
      _currentLocalPath = item['localPath'];
      _isRealVideo = false;
      _isRealImage = false;
      _videoInitialized = false;
      _hasMediaError = false;
    });

    await _checkMediaTypeAndInitialize();
    _transitioning = false;
  }

  void _nextPlaylistItem() {
    if (_transitioning || widget.playlist == null || widget.playlist!.length <= 1) return;
    _nextPlaylistItemInternal();
  }

  void _nextPlaylistItemInternal() {
    _playlistIndex = (_playlistIndex + 1) % widget.playlist!.length;
    _loadPlaylistItem(_playlistIndex);
  }

  Future<void> _checkMediaTypeAndInitialize() async {
    final path = _currentLocalPath;
    if (path != null) {
      try {
        final file = File(path);
        if (file.existsSync() && file.lengthSync() > 0) {
          final ext = path.split('.').last.toLowerCase();
          const videoExts = {'mp4', 'mkv', 'mov', '3gp', 'webm', 'avi', 'm4v'};
          const imageExts = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic'};

          if (videoExts.contains(ext)) {
            final controller = VideoPlayerController.file(file);
            _videoController = controller;
            try {
              await controller.initialize();
              if (!mounted) {
                await controller.dispose();
                return;
              }
              final isMultiItemPlaylist =
                  widget.playlist != null && widget.playlist!.length > 1;
              await controller.setLooping(!isMultiItemPlaylist);
              await controller.play();

              controller.addListener(() {
                if (!mounted || _transitioning) return;
                if (controller.value.hasError) {
                  if (isMultiItemPlaylist) {
                    _nextPlaylistItem();
                  }
                  return;
                }
                final dur = controller.value.duration;
                final pos = controller.value.position;
                if (isMultiItemPlaylist &&
                    controller.value.isInitialized &&
                    dur > Duration.zero &&
                    (pos >= dur || controller.value.isCompleted)) {
                  _nextPlaylistItem();
                }
              });

              if (mounted) {
                setState(() {
                  _isRealVideo = true;
                  _videoInitialized = true;
                  _hasMediaError = false;
                });
              }
              return;
            } catch (e) {
              debugPrint('Failed to initialize video player: $e');
              await controller.dispose();
              if (_videoController == controller) {
                _videoController = null;
              }
              if (mounted) {
                setState(() {
                  _hasMediaError = true;
                });
              }
            }
          } else if (imageExts.contains(ext)) {
            if (mounted) {
              setState(() {
                _isRealImage = true;
                _hasMediaError = false;
              });
            }
            _startTimerSimulation();
            return;
          }
        }
      } catch (e) {
        debugPrint('Error validating file for media initialization: $e');
      }
    }

    if (mounted && !_isRealVideo && !_isRealImage) {
      setState(() {
        _hasMediaError = true;
      });
    }
    _startTimerSimulation();
  }

  void _startTimerSimulation() {
    _progressController?.stop();
    _progressController?.dispose();
    final totalSecs = _hasMediaError ? 4 : _parseDurationSeconds(_currentDurationText);
    final controller = AnimationController(
      vsync: this,
      duration: Duration(seconds: totalSecs > 0 ? totalSecs : 10),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          if (widget.playlist != null && widget.playlist!.length > 1) {
            _nextPlaylistItem();
          } else if (_hasMediaError) {
            _checkMediaTypeAndInitialize();
          } else {
            _progressController?.reset();
            _progressController?.forward();
          }
        }
      });

    _progressController = controller;
    controller.forward();
  }

  int _parseDurationSeconds(String text) {
    final parts = text.split(':');
    if (parts.length == 2) {
      final minutes = int.tryParse(parts[0]) ?? 0;
      final seconds = int.tryParse(parts[1]) ?? 0;
      return minutes * 60 + seconds;
    }
    return 30; // fallback 30s
  }

  void _applyOrientationSettings() {
    if (widget.orientation == 'horizontal') {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    }
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  void _resetOrientationSettings() {
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  @override
  void dispose() {
    if (_videoController != null) {
      _videoController!.dispose();
    }
    _progressController?.dispose();
    _resetOrientationSettings();
    super.dispose();
  }

  Widget _buildMediaContent() {
    return Container(
      color: Colors.black,
      child: Center(
        child: _isRealVideo && _videoInitialized
            ? AspectRatio(
                aspectRatio: _videoController!.value.aspectRatio,
                child: VideoPlayer(_videoController!),
              )
            : _isRealImage
                ? Image.file(
                    File(_currentLocalPath!),
                    cacheWidth: 1920,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) => const Center(
                      child: Icon(Icons.broken_image_outlined, color: Colors.white38, size: 48),
                    ),
                  )
                : _hasMediaError
                    ? const Center(
                        child: Icon(Icons.error_outline_rounded, color: Colors.white38, size: 48),
                      )
                    : const Center(
                        child: CircularProgressIndicator(
                          color: Colors.white54,
                          strokeWidth: 3,
                        ),
                      ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async => false,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent &&
                (event.logicalKey == LogicalKeyboardKey.goBack ||
                 event.logicalKey == LogicalKeyboardKey.escape ||
                 event.logicalKey == LogicalKeyboardKey.browserBack)) {
              // Consume hardware back button so player does not pop to black screen
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: GestureDetector(
            onDoubleTap: () {
              // Prevent accidental exit
            },
            child: SizedBox.expand(
              child: _buildMediaContent(),
            ),
          ),
        ),
      ),
    );
  }
}
