import 'package:shared_preferences/shared_preferences.dart';

class UidGenerator {
  static Future<String>? _initFuture;

  static Future<String> getOrGenerateUid() async {
    _initFuture ??= _getOrGenerateUidImpl();
    return _initFuture!;
  }

  static void resetCache() {
    _initFuture = null;
  }

  static Future<String> _getOrGenerateUidImpl() async {
    final prefs = await SharedPreferences.getInstance();
    String? code = prefs.getString('activation_code');
    if (code == null || code.isEmpty || code.length != 16 || code == '------') {
      code = generateUid();
      await prefs.setString('activation_code', code);
      await prefs.setBool('temp_screen_registered', false);
    }
    return code;
  }

  static String generateUid() {
    final now = DateTime.now();
    final yyyy = now.year.toString().padLeft(4, '0');
    final mm = now.month.toString().padLeft(2, '0');
    final dd = now.day.toString().padLeft(2, '0');
    final hh = now.hour.toString().padLeft(2, '0');
    final min = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    final ms = (now.millisecond ~/ 10).toString().padLeft(2, '0');
    
    return '$yyyy$mm$dd$hh$min$ss$ms';
  }
}
