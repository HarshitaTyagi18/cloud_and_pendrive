import 'package:flutter/material.dart';
import '../widgets/logo.dart';
import 'orientation_screen.dart';

/// A splash screen with a white background and centered logo.
/// Automatically transitions directly to [OrientationScreen].
class TheLocadsSplashScreen extends StatefulWidget {
  const TheLocadsSplashScreen({super.key});

  @override
  State<TheLocadsSplashScreen> createState() => _TheLocadsSplashScreenState();
}

class _TheLocadsSplashScreenState extends State<TheLocadsSplashScreen> {
  @override
  void initState() {
    super.initState();
    _navigateToHome();
  }

  void _navigateToHome() async {
    await Future.delayed(const Duration(seconds: 3));
    if (mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (context) => const OrientationScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Center(
          child: TheLocadsLogo(
            fontSize: 48.0,
          ),
        ),
      ),
    );
  }
}
