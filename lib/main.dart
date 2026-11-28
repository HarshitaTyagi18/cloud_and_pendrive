import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_phoenix/flutter_phoenix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io';
import 'cloud/services/file_manager.dart';
import 'cloud/services/database_helper.dart';
import 'core/app_mode_provider.dart';
import 'core/memory_manager.dart';
import 'cloud/screens/splash_screen.dart';
import 'cloud/screens/activation_screen.dart';
import 'pendrive/screens/splash_screen.dart' as pendrive_splash;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  // Signage Screen A-Type Stand: Enforce 24/7 fullscreen kiosk mode (hide status and nav bars)
  try {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  } catch (_) {}

  // Initialize adaptive memory manager & OS memory pressure observer
  AppMemoryManager.instance.initialize();

  await FileManager.instance.initialize();
  
  // Run startup diagnostics in the background
  _runDiagnostics();

  runApp(
    Phoenix(
      child: const ProviderScope(
        child: MyApp(),
      ),
    ),
  );
}

Future<void> _runDiagnostics() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    print('=== STARTUP DIAGNOSTICS ===');
    print('is_activated: ${prefs.getBool('is_activated')}');
    print('screen_id: ${prefs.getString('screen_id')}');
    print('activation_code: ${prefs.getString('activation_code')}');
    print('screen_layout: ${prefs.getString('screen_layout')}');
    print('playlist_version: ${prefs.getInt('playlist_version')}');

    final items = await DatabaseHelper.instance.getPlaylist();
    print('DB Items Count: ${items.length}');
    for (var it in items) {
      print('  DB Item: ID: ${it.id}, Type: ${it.type}, localPath: ${it.localPath}, url: ${it.url}');
      if (it.localPath != null) {
        final file = File(it.localPath!);
        final exists = file.existsSync();
        print('    File exists: $exists, length: ${exists ? file.lengthSync() : 0} bytes');
      }
    }
    print('=== END STARTUP DIAGNOSTICS ===');
  } catch (e) {
    print('Diagnostics error: $e');
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      title: 'TheLocads Player',
      debugShowCheckedModeBanner: false,
      home: RootRouter(),
    );
  }
}

/// Ye widget decide karta hai cloud dikhana hai ya pendrive,
/// AppMode provider ke current value ke hisaab se.
class RootRouter extends ConsumerWidget {
  const RootRouter({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(appModeProvider);
    return WillPopScope(
      onWillPop: () async => false,
      child: Material(
        color: Colors.black,
        child: _buildForMode(mode),
      ),
    );
  }

  Widget _buildForMode(AppMode mode) {
    switch (mode) {
      case AppMode.checking:
        return const _CheckingScreen();
      case AppMode.cloud:
        return Navigator(
          key: const ValueKey('cloud_nav'),
          onGenerateRoute: (settings) => MaterialPageRoute(
            builder: (_) => const SplashScreen(nextScreen: ActivationScreen()),
          ),
        );
      case AppMode.local:
        return Navigator(
          key: const ValueKey('local_nav'),
          onGenerateRoute: (settings) => MaterialPageRoute(
            builder: (_) => const pendrive_splash.TheLocadsSplashScreen(),
          ),
        );
    }
  }
}

class _CheckingScreen extends StatelessWidget{
  const _CheckingScreen();

  @override
  Widget build(BuildContext context)
  {
    return const Scaffold(
      backgroundColor: Colors.white,
      body: Center(child: CircularProgressIndicator()),
    );
  }
}