import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:http/http.dart' as http;

class ConnectivityService {
  ConnectivityService._internal();
  static final ConnectivityService instance = ConnectivityService._internal();

  final _controller = StreamController<bool>.broadcast();
  Stream<bool> get onStatusChange => _controller.stream;

  Timer? _periodicTimer;
  StreamSubscription? _connectivitySub;

  // ISKO APNE ACTUAL CMS SERVER KE HALKE ENDPOINT SE REPLACE KARO
  static const String _pingUrl = 'https://viewsys.co.in';

  void start() {
    // 1. Jab bhi network interface change ho
    _connectivitySub = Connectivity().onConnectivityChanged.listen((_) {
      _checkRealInternet();
    });

    // 2. Har 8 second me bhi khud check karte raho
    _periodicTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      _checkRealInternet();
    });

    // 3. App start hote hi ek baar turant check karo
    _checkRealInternet();
  }

  Future<void> _checkRealInternet() async {
    try {
      final response = await http
          .get(Uri.parse(_pingUrl))
          .timeout(const Duration(seconds: 4));
      _controller.add(response.statusCode == 200);
    } catch (_) {
      _controller.add(false);
    }
  }

  void dispose() {
    _connectivitySub?.cancel();
    _periodicTimer?.cancel();
    _controller.close();
  }
}