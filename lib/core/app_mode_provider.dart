import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../pendrive/pendrive_service.dart';

enum AppMode { checking, cloud, local }

/// Mode-switching rules (as decided):
/// 1. Cloud chalta rehta hai hamesha, chahe internet ho ya na ho — cloud ke
///    andar ka player (SyncService/PlaylistNotifier) khud offline cache se
///    play karta rehta hai. Isliye yahan internet status se mode NAHI badalte.
/// 2. Pendrive mode SIRF tab activate hota hai jab (a) screen CMS par
///    activate ho chuki ho AUR (b) ek connected USB drive par "PD" folder
///    mile. Activation ke bina pendrive kabhi engage nahi hota — isse pehli
///    setup ke waqt activation screen hamesha dikhti hai, USB lagi ho tab bhi.
/// 3. Ek baar pendrive mode me chale jaane ke baad, wahi chalta rehta hai —
///    chahe USB nikal bhi jaye, jab tak CMS par naya content na aa jaye.
///    (Halka background version-check chalta rehta hai pendrive mode me.)
/// 4. Jaise hi CMS par naya content detect hota hai (playlist version server
///    par badal chuka hai), turant wapas cloud mode par shift ho jate hain —
///    internet aane ka wait nahi karte, seedha content-change par react karte hain.
class AppModeNotifier extends StateNotifier<AppMode> {
  AppModeNotifier() : super(AppMode.checking) {
    _init();
  }

  final PendriveService _pendriveService = PendriveService();

  Timer? _usbTimer;
  Timer? _cmsCheckTimer;
  String? _lastLocalUsbPath;

  static const _usbPollInterval = Duration(seconds: 4);
  static const _cmsCheckInterval = Duration(seconds: 15);

  Future<void> _init() async {
    // PRIORITY: app start hote hi hamesha pehle CLOUD mode chalta hai —
    // chahe USB pehle se lagi ho. Isse setup/activation screen hamesha
    // pehle milti hai. Pendrive par switch sirf USB watcher ke through,
    // startup ke thodi der baad hota hai (agar PD folder mile to).
    state = AppMode.cloud;

    _startUsbWatcher();
    _startCmsWatcher();
  }

  /// Har kuch second me USB drive check karta hai (PD folder ke saath).
  /// Sirf CLOUD -> LOCAL transition yahan se hoti hai (naya USB milne par),
  /// aur SIRF tab jab screen CMS par activate ho chuki ho — pehli setup ke
  /// waqt (activation abhi baaki ho) USB lagi bhi ho to bhi hum pendrive
  /// mode par switch nahi karte, taaki activation screen hamesha milti rahe.
  /// LOCAL -> CLOUD transition sirf CMS content change se hoti hai (rule 3/4),
  /// USB nikalne se nahi — isliye yahan USB-removed case ko ignore karte hain.
  void _startUsbWatcher() {
    _usbTimer?.cancel();
    _usbTimer = Timer.periodic(_usbPollInterval, (_) async {
      final isActivated = await _isScreenActivated();
      if (!isActivated) return; // pehle CMS setup complete hone do

      final activeUsbPath = await _getActiveUsbWithPDFolder();

      if (activeUsbPath == null) {
        // No USB with PD folder connected. Clear cache so re-plugging triggers it again.
        _lastLocalUsbPath = null;
        return;
      }

      if (state == AppMode.local) {
        // Already in local mode, update our track of what USB is connected.
        _lastLocalUsbPath = activeUsbPath;
        return;
      }

      // If in cloud mode and a new USB connection is detected:
      if (activeUsbPath != _lastLocalUsbPath) {
        _lastLocalUsbPath = activeUsbPath;
        state = AppMode.local;
      }
    });
  }

  Future<bool> _isScreenActivated() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool('is_activated') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<String?> _getActiveUsbWithPDFolder() async {
    if (kIsWeb) return null;
    try {
      final roots = await _pendriveService.detectPendrives();
      for (final root in roots) {
        final pdPath = await _pendriveService.locatePDFolder(root);
        if (pdPath != null) return root;
      }
    } catch (_) {}
    return null;
  }

  /// Jab pendrive mode chal raha ho, tab bhi background me halka sa CMS
  /// version-check karte rehna hai — taaki jaise hi CMS me naya content
  /// add ho, turant cloud mode par wapas shift ho jaye.
  void _startCmsWatcher() {
    _cmsCheckTimer?.cancel();
    _cmsCheckTimer = Timer.periodic(_cmsCheckInterval, (_) async {
      if (state != AppMode.local) return; // sirf pendrive mode me relevant
      final changed = await _hasNewCmsContent();
      if (changed && state == AppMode.local) {
        state = AppMode.cloud;
      }
    });
  }

  /// Screen ke activation details (screen_id) aur locally saved playlist
  /// version ke against server se check karta hai ki koi naya version
  /// available hai ya nahi. Agar screen activate hi nahi hai, ya internet
  /// nahi hai, to chup chaap false return kar deta hai (pendrive mode me
  /// hi rehne dete hain).
  Future<bool> _hasNewCmsContent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final isActivated = prefs.getBool('is_activated') ?? false;
      if (!isActivated) return false;

      final screenId = prefs.getString('screen_id') ?? '';
      if (screenId.isEmpty) return false;

      final localVersion = prefs.getInt('playlist_version') ?? 0;
      final syncUrl = Uri.parse(
        'https://viewsys.co.in/api/player/sync?screen_id=$screenId&version=$localVersion',
      );
      final response = await http
          .get(syncUrl, headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map) {
          final serverVersion = data['version'] as int? ?? localVersion;
          return serverVersion > localVersion;
        }
      }
    } catch (_) {
      // No internet ya server unreachable — pendrive mode me hi rehne do.
    }
    return false;
  }

  @override
  void dispose() {
    _usbTimer?.cancel();
    _cmsCheckTimer?.cancel();
    super.dispose();
  }
}

final appModeProvider = StateNotifierProvider<AppModeNotifier, AppMode>((ref) {
  return AppModeNotifier();
});
