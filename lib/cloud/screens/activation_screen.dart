import 'dart:async';
import 'dart:convert';
import '../utils/uid_generator.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/player_provider.dart';
import '../services/location_service.dart';
import 'package:geolocator/geolocator.dart';
import 'player_shell.dart';

class ActivationScreen extends ConsumerStatefulWidget {
  const ActivationScreen({super.key});

  @override
  ConsumerState<ActivationScreen> createState() => _ActivationScreenState();
}

class _ActivationScreenState extends ConsumerState<ActivationScreen>
    with SingleTickerProviderStateMixin {
  String _activationCode = '----------------';
  bool _isTempScreenRegistered = false;
  Timer? _checkerTimer;
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;
  bool _isActivating = false;
  LocationData? _deviceLocation;
  bool _isLocationLoading = false;

  @override
  void initState() {
    super.initState();
    _loadDeviceLocation();
    _initActivationCode();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 4.0, end: 16.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  Future<void> _loadDeviceLocation() async {
    if (!mounted) return;
    setState(() => _isLocationLoading = true);
    try {
      await LocationService.instance.requestPermission();
      final loc = await LocationService.instance.getLocation(forceRefresh: true);
      if (!mounted) return;
      setState(() {
        _deviceLocation = loc;
        _isLocationLoading = false;
      });
      if (loc != null && _activationCode != '----------------') {
        _updateScreenTempLocation(loc);
      }
    } catch (e) {
      debugPrint('ActivationScreen _loadDeviceLocation error: $e');
      if (mounted) {
        setState(() => _isLocationLoading = false);
      }
    }
  }

  Future<void> _updateScreenTempLocation(LocationData loc) async {
    try {
      final tempUrl = Uri.parse('https://viewsys.co.in/api/player/screen-temp');
      await http.post(
        tempUrl,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode({
          'screen_no': _activationCode,
          'device_id': _activationCode,
          'latitude': loc.latitude,
          'longitude': loc.longitude,
        }),
      ).timeout(const Duration(seconds: 8));
      debugPrint('screen-temp location updated: ${loc.latitude}, ${loc.longitude}');
    } catch (_) {}
  }

  Future<void> _handleLocationTap() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        await Geolocator.openLocationSettings();
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      } else if (permission == LocationPermission.deniedForever) {
        await Geolocator.openAppSettings();
        return;
      }
    } catch (e) {
      debugPrint('Location tap error: $e');
    }
    await _loadDeviceLocation();
  }

  @override
  void dispose() {
    _checkerTimer?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _initActivationCode() async {
    final code = await UidGenerator.getOrGenerateUid();
    if (mounted) {
      setState(() {
        _activationCode = code;
        _isTempScreenRegistered = false; // Always register afresh on this session
      });
      _startActivationChecker();
    }
  }

  Future<void> _generateNewCode() async {
    final prefs = await SharedPreferences.getInstance();
    final code = UidGenerator.generateUid();

    await prefs.setString('activation_code', code);
    await prefs.setBool('is_activated', false);
    await prefs.remove('temp_screen_registered');
    UidGenerator.resetCache();

    if (mounted) {
      setState(() {
        _activationCode = code;
        _isTempScreenRegistered = false;
      });
      _checkerTimer?.cancel();
      _startActivationChecker();
    }
  }

  void _startActivationChecker() {
    if (_activationCode == '----------------') return;
    _checkerTimer?.cancel();
    _checkActivationRecursive();
  }

  void _checkActivationRecursive() async {
    if (!mounted || _isActivating) return;

    bool isApiAuthorized = false;
    String screenId = '';
    String companyId = '';
    String orientation = 'landscape';
    String syncInterval = '10';
    String layout = 'fullscreen';

    try {
      // Ping the screen-temp API to register/update the temporary screen on the server
      if (!_isTempScreenRegistered && _activationCode != '----------------') {
        try {
          final coords = await LocationService.instance.getLocationCoords();
          final Map<String, dynamic> bodyData = {
            'screen_no': _activationCode,
            'device_id': _activationCode,
          };
          if (coords != null) {
            bodyData['latitude'] = coords['latitude'];
            bodyData['longitude'] = coords['longitude'];
          }

          final tempUrl = Uri.parse(
            'https://viewsys.co.in/api/player/screen-temp',
          );
          final tempRes = await http.post(
            tempUrl,
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode(bodyData),
          ).timeout(const Duration(seconds: 10));
          debugPrint('ActivationScreen screen-temp status: ${tempRes.statusCode}, body: ${tempRes.body}');
          if (tempRes.statusCode == 200 || tempRes.statusCode == 201) {
            final data = jsonDecode(tempRes.body);
            if (data is Map &&
                (data['success'] == true ||
                    data['success']?.toString().toLowerCase() == 'true')) {
              if (mounted) {
                setState(() {
                  _isTempScreenRegistered = true;
                });
              } else {
                _isTempScreenRegistered = true;
              }
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('temp_screen_registered', true);
              debugPrint('Temporary screen registered successfully.');
            }
          }
        } catch (e) {
          debugPrint('CMS API screen-temp error: $e');
        }
      }

      final url = Uri.parse('https://viewsys.co.in/api/player/login');
      final response = await http.post(
        url,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode({'device_id': _activationCode}),
      ).timeout(const Duration(seconds: 10));

      debugPrint(
        'CMS API check for $_activationCode: Status ${response.statusCode}, Body: ${response.body}',
      );


      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map && data['status'] == 'authorized') {
          isApiAuthorized = true;
          screenId = data['screen_id']?.toString() ?? '';
          companyId = data['company_id']?.toString() ?? '';
          orientation = data['orientation']?.toString() ?? 'landscape';
          syncInterval = data['sync_interval']?.toString() ?? '3';

          layout = data['layout_type']?.toString() ??
              data['layout']?.toString() ??
              'fullscreen';
          layout = layout.trim().toLowerCase();
          if (layout != 'ticker' &&
              layout != 'header' &&
              layout != 'half_split') {
            layout = 'fullscreen';
          }
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('screen_layout', layout);
        }
      }
    } catch (e) {
      debugPrint('CMS API check error: $e');
    }

    if (!mounted || _isActivating) return;

    if (isApiAuthorized) {
      _isActivating = true;
      _checkerTimer?.cancel();
      _checkerTimer = null;

      await ref.read(activationProvider.notifier).activateDevice(
            screenId: screenId,
            companyId: companyId,
            orientation: orientation,
            syncInterval: int.tryParse(syncInterval) ?? 3,
            layout: layout,
          );

      _navigateToDashboard();
      return;
    }

    // Checking local mock/simulation states as secondary fallback
    final prefs = await SharedPreferences.getInstance();
    final isActivated = prefs.getBool('is_activated') ?? false;
    final code = prefs.getString('activation_code') ?? '';

    if (!mounted || _isActivating) return;

    if (isActivated && code == _activationCode) {
      _isActivating = true;
      _checkerTimer?.cancel();
      _checkerTimer = null;

      final sId = prefs.getString('screen_id') ?? '5';
      final cId = prefs.getString('company_id') ?? '1';
      final orient = prefs.getString('orientation') ?? 'landscape';
      final syncInt = prefs.getString('sync_interval') ?? '3';

      await ref.read(activationProvider.notifier).activateDevice(
            screenId: sId,
            companyId: cId,
            orientation: orient,
            syncInterval: int.tryParse(syncInt) ?? 3,
          );
      _navigateToDashboard();
    } else {
      // Polling: call recursively after 2 seconds
      _checkerTimer = Timer(
        const Duration(seconds: 2),
        _checkActivationRecursive,
      );
    }
  }

  void _navigateToDashboard() async {
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    final layout = prefs.getString('screen_layout') ?? 'fullscreen';

    final Widget destination = const PlayerShell();

    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) => destination,
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.95, end: 1.0).animate(
                CurvedAnimation(parent: animation, curve: Curves.easeOutBack),
              ),
              child: child,
            ),
          );
        },
        transitionDuration: const Duration(milliseconds: 800),
      ),
    );
  }

  // Automatic code expiration removed as requested by the user.

  void _copyToClipboard() {
    Clipboard.setData(ClipboardData(text: _activationCode));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle_outline, color: Colors.greenAccent),
            const SizedBox(width: 8),
            Text(
              'Code $_activationCode copied to clipboard!',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ],
        ),
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF1E293B),
        duration: const Duration(seconds: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  void _simulateSuccessfulActivation() async {
    _isActivating = true;
    _checkerTimer?.cancel();
    _checkerTimer = null;

    if (!mounted) return;

    // Show a beautiful loading overlay first to simulate network pairing
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        return Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          child: Container(
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white.withOpacity(0.08)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 50,
                  height: 50,
                  child: CircularProgressIndicator(
                    color: Colors.blueAccent,
                    strokeWidth: 4,
                  ),
                ),
                const SizedBox(height: 24),
                const Text(
                  'Verifying Activation Code...',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Pairing this screen with your merchant account.',
                  style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        );
      },
    );

    // After 2.5 seconds, navigate to home screen. The dialogue is popped, and
    // SharedPreferences is updated cleanly to prevent race conditions.
    Timer(const Duration(milliseconds: 2500), () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('is_activated', true);
      await prefs.setString('activation_code', _activationCode);
      await prefs.setString('screen_id', '5');
      await prefs.setString('company_id', '1');
      await prefs.setString('orientation', 'landscape');
      await prefs.setString('sync_interval', '10');
      await prefs.setString('screen_layout', 'fullscreen');

      if (!mounted) return;
      Navigator.of(context).pop(); // pop dialogue

      await ref.read(activationProvider.notifier).activateDevice(
            screenId: '5',
            companyId: '1',
            orientation: 'landscape',
            syncInterval: 10,
            layout: 'fullscreen',
          );
      _navigateToDashboard();
    });
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async => false,
      child: Scaffold(
        backgroundColor: const Color.fromARGB(255, 0, 0, 0),
        body: Container(
          decoration: const BoxDecoration(
            color: Colors.black,
          ),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 16,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth,
                        maxHeight: constraints.maxHeight,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SizedBox(
                          width: 600,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                          // App Logo Header
                          Image.asset(
                            'assets/images/logo.png',
                            height: 250,
                            width: 250,
                            fit: BoxFit.contain,
                          ),
                          const SizedBox(height: 20),

                          // Title
                          const Text(
                            'Link Your Screen',
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.5,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Display merchant content on this device.',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w400,
                              color: Colors.grey.shade400,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 36),

                          // Steps Instructions
                          Container(
                            padding: const EdgeInsets.all(24),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.03),
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(
                                color: Colors.white.withOpacity(0.06),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildStepRow(
                                  stepNumber: '1',
                                  instruction: 'Go to ',
                                  highlight: 'thelocals.com/activate',
                                  instructionSuffix:
                                      ' on your phone or computer.',
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 12),
                                  child: Divider(
                                    color: Colors.white10,
                                    height: 1,
                                  ),
                                ),
                                _buildStepRow(
                                  stepNumber: '2',
                                  instruction: 'Login and click on ',
                                  highlight: 'Add New Screen',
                                  instructionSuffix: '.',
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 12),
                                  child: Divider(
                                    color: Colors.white10,
                                    height: 1,
                                  ),
                                ),
                                _buildStepRow(
                                  stepNumber: '3',
                                  instruction:
                                      'Enter the 16-digit code shown below.',
                                  highlight: '',
                                  instructionSuffix: '',
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 12),
                                  child: Divider(
                                    color: Colors.white10,
                                    height: 1,
                                  ),
                                ),
                                _buildStepRow(
                                  stepNumber: '4',
                                  instruction: 'Create a ',
                                  highlight: 'cluster',
                                  instructionSuffix: '.',
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 12),
                                  child: Divider(
                                    color: Colors.white10,
                                    height: 1,
                                  ),
                                ),
                                _buildStepRow(
                                  stepNumber: '5',
                                  instruction: 'Create a ',
                                  highlight: 'playlist',
                                  instructionSuffix: '.',
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 12),
                                  child: Divider(
                                    color: Colors.white10,
                                    height: 1,
                                  ),
                                ),
                                _buildStepRow(
                                  stepNumber: '6',
                                  instruction: 'Create a ',
                                  highlight: 'schedule',
                                  instructionSuffix: '.',
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 40),

                          // Animated Activation Code Container
                          AnimatedBuilder(
                            animation: _pulseAnimation,
                            builder: (context, child) {
                              return Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(24),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.blueAccent.withOpacity(0.15),
                                      blurRadius: _pulseAnimation.value,
                                      spreadRadius: _pulseAnimation.value * 0.2,
                                    ),
                                  ],
                                ),
                                child: child,
                              );
                            },
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: _copyToClipboard,
                                borderRadius: BorderRadius.circular(24),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 20,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1E293B),
                                    borderRadius: BorderRadius.circular(24),
                                    border: Border.all(
                                      color: Colors.blueAccent.withOpacity(0.3),
                                      width: 1.5,
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      // Code display
                                      Wrap(
                                        alignment: WrapAlignment.center,
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          _buildCodeGroup(
                                            _activationCode.substring(0, 4),
                                          ),
                                          _buildCodeGroup(
                                            _activationCode.substring(4, 8),
                                          ),
                                          _buildCodeGroup(
                                            _activationCode.substring(8, 12),
                                          ),
                                          _buildCodeGroup(
                                            _activationCode.substring(12, 16),
                                          ),
                                        ],
                                      ),

                                      const SizedBox(height: 14),

                                      // Tap to copy helper text
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            Icons.copy_rounded,
                                            size: 13,
                                            color: Colors.blueAccent.shade100,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            'Tap code to copy',
                                            style: TextStyle(
                                              color: Colors.blueAccent.shade100,
                                              fontSize: 11,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ),

                                      const SizedBox(height: 14),

                                      // Status indicator (recursive checking indicator)
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          SizedBox(
                                            width: 12,
                                            height: 12,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              valueColor:
                                                  AlwaysStoppedAnimation<Color>(
                                                _isTempScreenRegistered
                                                    ? Colors.greenAccent
                                                    : Colors.blueAccent,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Text(
                                            _isTempScreenRegistered
                                                ? 'Screen registered on server. Waiting for activation...'
                                                : 'Registering screen with server...',
                                            style: TextStyle(
                                              color: _isTempScreenRegistered
                                                  ? Colors.greenAccent.shade100
                                                  : Colors.grey.shade400,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ),

                                      const SizedBox(height: 14),
                                      _buildLocationBadge(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ),
  ),
);
  }

  Widget _buildLocationBadge() {
    final hasLoc = _deviceLocation != null;
    return InkWell(
      onTap: _isLocationLoading ? null : _handleLocationTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: hasLoc
                ? const Color(0xFF10B981).withOpacity(0.5)
                : const Color(0xFF38BDF8).withOpacity(0.35),
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.location_on_rounded,
              size: 16,
              color: hasLoc ? const Color(0xFF10B981) : const Color(0xFF38BDF8),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        hasLoc
                            ? _deviceLocation!.displayName
                            : (_isLocationLoading
                                ? 'Fetching device location...'
                                : 'Location not detected (Tap to retry)'),
                        style: TextStyle(
                          color: hasLoc ? Colors.white : Colors.grey.shade300,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (hasLoc) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: _deviceLocation!.source.startsWith('gps')
                                ? Colors.green.withOpacity(0.2)
                                : Colors.blue.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            _deviceLocation!.source.startsWith('gps') ? 'GPS' : 'NET',
                            style: TextStyle(
                              color: _deviceLocation!.source.startsWith('gps')
                                  ? const Color(0xFF34D399)
                                  : const Color(0xFF60A5FA),
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (hasLoc)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        'Lat: ${_deviceLocation!.latitude.toStringAsFixed(4)}, Lon: ${_deviceLocation!.longitude.toStringAsFixed(4)}',
                        style: TextStyle(
                          color: Colors.grey.shade400,
                          fontSize: 10.5,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Padding(
              padding: const EdgeInsets.all(4),
              child: _isLocationLoading
                  ? const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF38BDF8)),
                      ),
                    )
                  : const Icon(
                      Icons.refresh_rounded,
                      size: 15,
                      color: Color(0xFF38BDF8),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStepRow({
    required String stepNumber,
    required String instruction,
    required String highlight,
    required String instructionSuffix,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: Colors.blueAccent.withOpacity(0.15),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.blueAccent.withOpacity(0.3)),
          ),
          child: Center(
            child: Text(
              stepNumber,
              style: const TextStyle(
                color: Colors.blueAccent,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: RichText(
            text: TextSpan(
              style: TextStyle(
                fontSize: 14,
                color: Colors.grey.shade300,
                height: 1.4,
              ),
              children: [
                TextSpan(text: instruction),
                if (highlight.isNotEmpty)
                  TextSpan(
                    text: highlight,
                    style: const TextStyle(
                      color: Colors.blueAccent,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                TextSpan(text: instructionSuffix),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCodeGroup(String digits) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: digits.split('').map((char) {
        return Container(
          width: 24,
          height: 36,
          margin: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.white.withOpacity(0.1)),
          ),
          child: Center(
            child: Text(
              char,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w900,
                color: Colors.white,
                fontFamily: 'monospace',
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}
