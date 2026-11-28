import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:http/http.dart' as http;
import '../utils/uid_generator.dart';
import '../services/location_service.dart';
import 'activation_screen.dart';
import 'player_shell.dart';

class SplashScreen extends StatefulWidget {
  final Widget? nextScreen;
  final Duration duration;

  const SplashScreen({
    super.key,
    this.nextScreen,
    this.duration = const Duration(milliseconds: 3000),
  });

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _opacityAnimation;
  late Animation<double> _scaleAnimation;
  late Animation<double> _slideAnimation;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );

    _opacityAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.6, curve: Curves.easeIn),
      ),
    );

    _scaleAnimation = Tween<double>(begin: 0.85, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.8, curve: Curves.easeOutBack),
      ),
    );

    _slideAnimation = Tween<double>(begin: 30.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.1, 0.8, curve: Curves.easeOutCubic),
      ),
    );

    _controller.forward();
    _initStartupLocationAndScreen();
    Timer(widget.duration, _navigateToNext);
  }

  Future<void> _initStartupLocationAndScreen() async {
    try {
      await LocationService.instance.requestPermission();
      await LocationService.instance.getLocation(forceRefresh: true);
    } catch (e) {
      debugPrint('SplashScreen location setup error: $e');
    }
    _registerTempScreenIfNeeded();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _navigateToNext() async {
    if (!mounted) return;

    try {
      await LocationService.instance.requestPermission();
    } catch (e) {
      print('Location permission request error: $e');
    }

    if (!mounted) return;

    final prefs = await SharedPreferences.getInstance();
    final isActivated = prefs.getBool('is_activated') ?? false;
    final deviceCode = prefs.getString('activation_code') ?? '';
    final layout = prefs.getString('screen_layout') ?? 'fullscreen';

    if (!mounted) return;

    Widget target;
    if (isActivated && deviceCode.isNotEmpty) {
      target = const PlayerShell();
    } else {
      target = widget.nextScreen ?? const ActivationScreen();
    }

    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) => target,
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(
            opacity: animation,
            child: child,
          );
        },
        transitionDuration: const Duration(milliseconds: 800),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Color.fromARGB(255, 255, 255, 255),

            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              // Animated Content
              Center(
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, child) {
                    return Opacity(
                      opacity: _opacityAnimation.value,
                      child: Transform.translate(
                        offset: Offset(0.0, _slideAnimation.value),
                        child: Transform.scale(
                          scale: _scaleAnimation.value,
                          child: child,
                        ),
                      ),
                    );
                  },
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // Just the logo image
                      Image.asset(
                        'assets/images/logo.png',
                        width: 350,
                        fit: BoxFit.contain,
                      ),
                    ],
                  ),
                ),
              ),
              // Loader / Progress Indicator at the bottom
              Positioned(
                bottom: 48,
                left: 0,
                right: 0,
                child: Center(
                  child: AnimatedBuilder(
                    animation: _controller,
                    builder: (context, child) {
                      // Fade in the loader after the logo starts appearing
                      final loaderOpacity = CurvedAnimation(
                        parent: _controller,
                        curve: const Interval(0.4, 1.0, curve: Curves.easeIn),
                      ).value;
                      return Opacity(
                        opacity: loaderOpacity,
                        child: child,
                      );
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 40,
                          height: 3,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              color: Colors.blue.shade600,
                              backgroundColor: Colors.blue.shade100,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Loading local experiences...',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w400,
                            color: Colors.grey.shade500,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _registerTempScreenIfNeeded() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final isActivated = prefs.getBool('is_activated') ?? false;
      if (isActivated) return;

      final deviceCode = await UidGenerator.getOrGenerateUid();
      if (deviceCode.isEmpty || deviceCode == '------') return;

      final coords = await LocationService.instance.getLocationCoords();
      final Map<String, dynamic> bodyData = {
        'screen_no': deviceCode,
        'device_id': deviceCode,
      };
      if (coords != null) {
        bodyData['latitude'] = coords['latitude'];
        bodyData['longitude'] = coords['longitude'];
      }

      final tempUrl = Uri.parse('https://viewsys.co.in/api/player/screen-temp');
      final tempRes = await http.post(
        tempUrl,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode(bodyData),
      ).timeout(const Duration(seconds: 8));

      debugPrint('SplashScreen screen-temp status: ${tempRes.statusCode}, body: ${tempRes.body}');
      if (tempRes.statusCode == 200 || tempRes.statusCode == 201) {
        final data = jsonDecode(tempRes.body);
        if (data is Map &&
            (data['success'] == true ||
                data['success']?.toString().toLowerCase() == 'true')) {
          await prefs.setBool('temp_screen_registered', true);
          debugPrint('Temporary screen registered from SplashScreen successfully.');
        }
      }
    } catch (e) {
      debugPrint('SplashScreen screen-temp error: $e');
    }
  }
}
