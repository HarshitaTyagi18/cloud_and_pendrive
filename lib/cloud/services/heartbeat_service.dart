import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_phoenix/flutter_phoenix.dart';
import '../providers/player_provider.dart';
import 'location_service.dart';

class HeartbeatService {
  static final HeartbeatService instance = HeartbeatService._init();
  HeartbeatService._init();

  Timer? _timer;
  WidgetRef? _ref;

  /// Starts the telemetry heartbeat checker executing every 15 seconds.
  void start(WidgetRef ref) {
    _ref = ref;
    _timer?.cancel();
    // Immediate call on activation, then trigger periodically
    _sendHeartbeat();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _sendHeartbeat());
  }

  /// Cancels telemetry heartbeat checker execution.
  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _sendHeartbeat() async {
    final activeRef = _ref;
    if (activeRef == null || !activeRef.context.mounted) return;

    final state = activeRef.read(activationProvider);
    if (!state.isActivated) return;

    final coords = await LocationService.instance.getLocationCoords();
    final screenIdInt = int.tryParse(state.screenId) ?? 0;
    final Map<String, dynamic> bodyData = {
      'screen_id': screenIdInt,
      'app_version': '1.0',
    };
    if (coords != null) {
      bodyData['latitude'] = coords['latitude'];
      bodyData['longitude'] = coords['longitude'];
      print('Heartbeat payload with real GPS coords: lat=${coords['latitude']}, lon=${coords['longitude']}');
    } else {
      print('Heartbeat payload: GPS coords not yet acquired');
    }

    try {
      final url = Uri.parse('https://viewsys.co.in/api/player/heartbeat');
      final response = await http.post(
        url,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode(bodyData),
      );

      if (response.statusCode == 200) {
        print('Heartbeat status ok: ${response.body}');
        try {
          final data = jsonDecode(response.body);
          if (data is Map<String, dynamic>) {
            final shouldReboot = data['reboot'] == true ||
                data['reboot'] == 'true' ||
                data['action'] == 'reboot' ||
                data['command'] == 'reboot';

            if (shouldReboot) {
              print('Reboot command received from CMS. Rebooting application...');
              if (activeRef.context.mounted) {
                Phoenix.rebirth(activeRef.context);
              }
            }
          }
        } catch (e) {
          print('Error parsing heartbeat response: $e');
        }
      } else {
        print('Heartbeat error status: ${response.statusCode}, Body: ${response.body}');
      }
    } catch (e) {
      print('Heartbeat connection failed: $e');
    }
  }
}

