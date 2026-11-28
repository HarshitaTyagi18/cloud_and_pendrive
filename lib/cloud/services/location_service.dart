import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

/// Represents geographical coordinates with city/region information and provenance.
class LocationData {
  final double latitude;
  final double longitude;
  final String source; // 'gps_fresh', 'gps_network', 'gps_last_known', 'ip_fallback', 'ip_fallback_secondary'
  final String? city;
  final String? state;
  final double? accuracy;

  const LocationData({
    required this.latitude,
    required this.longitude,
    required this.source,
    this.city,
    this.state,
    this.accuracy,
  });

  Map<String, double> toMap() => {
    'latitude': latitude,
    'longitude': longitude,
  };

  /// User-friendly label for UI display (e.g. "Noida, Uttar Pradesh" or "28.5759, 77.3345")
  String get displayName {
    if (city != null && city!.trim().isNotEmpty) {
      if (state != null && state!.trim().isNotEmpty) {
        return '$city, $state';
      }
      return city!;
    }
    return '${latitude.toStringAsFixed(4)}, ${longitude.toStringAsFixed(4)}';
  }

  @override
  String toString() =>
      'LocationData(lat: $latitude, lon: $longitude, source: $source, city: $city, state: $state)';
}

/// Robust location provider for digital signage players.
///
/// Features:
/// 1. Real Hardware GPS & Wi-Fi Network positioning via [Geolocator] with high accuracy.
/// 2. Native Android LocationManager fallback (crucial for TV boxes lacking Google Play Services).
/// 3. Fast last-known OS position retrieval (<50ms).
/// 4. Concurrency protection via Completer so overlapping calls don't return null.
/// 5. Intelligent multi-tier IP fallback so location is ALWAYS available on TV boxes or indoors.
/// 6. 10-minute coordinate caching to optimize battery and avoid redundant hardware calls.
class LocationService {
  static final LocationService instance = LocationService._init();
  LocationService._init();

  LocationData? _cachedLocation;
  DateTime _lastFetchTime = DateTime.fromMillisecondsSinceEpoch(0);
  Completer<LocationData?>? _fetchCompleter;

  /// Cache validity window before querying hardware again (10 minutes).
  Duration cacheDuration = const Duration(minutes: 10);

  /// Exposes current cached location.
  LocationData? get cachedLocation => _cachedLocation;

  /// Allows setting or mocking location data (useful for unit testing).
  @visibleForTesting
  void setMockLocation(LocationData? data, {DateTime? fetchTime}) {
    _cachedLocation = data;
    _lastFetchTime = fetchTime ?? DateTime.now();
  }

  /// Reset cache state for testing.
  @visibleForTesting
  void resetCache() {
    _cachedLocation = null;
    _lastFetchTime = DateTime.fromMillisecondsSinceEpoch(0);
    _fetchCompleter = null;
  }

  /// Request runtime location permissions smoothly on app startup.
  /// Safe on Android TV / Leanback boxes: does not crash if unsupported.
  Future<bool> requestPermission() async {
    try {
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      final granted = permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse;
      debugPrint('LocationService: Permission status: $permission (granted: $granted)');
      return granted;
    } catch (e) {
      debugPrint('LocationService: Permission request error: $e');
      return false;
    }
  }

  /// Convenience method returning a simple Map {'latitude': ..., 'longitude': ...}
  /// suitable for API payloads, or null if completely unavailable.
  Future<Map<String, double>?> getLocationCoords({
    http.Client? client,
    bool forceRefresh = false,
  }) async {
    final loc = await getLocation(
      client: client,
      forceRefresh: forceRefresh,
    );
    return loc?.toMap();
  }

  /// Primary method to retrieve location where the device physically is.
  Future<LocationData?> getLocation({
    http.Client? client,
    bool forceRefresh = false,
  }) async {
    // 1. Return fresh cached location if available
    if (!forceRefresh &&
        _cachedLocation != null &&
        DateTime.now().difference(_lastFetchTime) < cacheDuration) {
      return _cachedLocation;
    }

    // 2. Prevent concurrent overlapping fetches - wait for the ongoing fetch to complete
    if (_fetchCompleter != null) {
      debugPrint('LocationService: Waiting for ongoing location fetch to complete...');
      return await _fetchCompleter!.future;
    }

    final completer = Completer<LocationData?>();
    _fetchCompleter = completer;

    try {
      // 3. Attempt genuine hardware/device location first (GPS satellites, Wi-Fi triangulation)
      final gpsLocation = await _tryGetGpsLocation();
      if (gpsLocation != null) {
        _cachedLocation = gpsLocation;
        _lastFetchTime = DateTime.now();
        debugPrint('LocationService: Genuine device location acquired: $gpsLocation');
        completer.complete(gpsLocation);
        return _cachedLocation;
      }

      // 4. Fallback to IP geolocation when device hardware is unavailable (e.g. Android TV box, indoors)
      final ipLocation = await _tryGetIpLocation(client: client);
      if (ipLocation != null) {
        _cachedLocation = ipLocation;
        _lastFetchTime = DateTime.now();
        debugPrint('LocationService: Fallback IP location acquired: $ipLocation');
        completer.complete(ipLocation);
        return _cachedLocation;
      }

      // Return any existing cached location if both strategies failed
      completer.complete(_cachedLocation);
      return _cachedLocation;
    } catch (e) {
      debugPrint('LocationService: Error during getLocation: $e');
      completer.complete(null);
      return null;
    } finally {
      _fetchCompleter = null;
    }
  }

  /// Attempts to get true GPS and fused network position from device hardware.
  Future<LocationData?> _tryGetGpsLocation() async {
    try {
      // Step A: Fast check for last-known OS position with forceAndroidLocationManager fallback
      Position? lastKnown;
      try {
        lastKnown = await Geolocator.getLastKnownPosition();
        lastKnown ??= await Geolocator.getLastKnownPosition(forceAndroidLocationManager: true);
        if (lastKnown != null) {
          debugPrint(
              'LocationService: Device last known position available: lat=${lastKnown.latitude}, lon=${lastKnown.longitude}');
        }
      } catch (e) {
        debugPrint('LocationService: getLastKnownPosition error: $e');
      }

      // Step B: Check and request permission
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        debugPrint('LocationService: Requesting location permission...');
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        debugPrint('LocationService: Location permission not granted ($permission).');
        if (lastKnown != null) {
          return LocationData(
            latitude: lastKnown.latitude,
            longitude: lastKnown.longitude,
            accuracy: lastKnown.accuracy,
            source: 'gps_last_known',
          );
        }
        return null;
      }

      // Step C: Check if location service is enabled
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        debugPrint('LocationService: Location service (GPS) is disabled on device settings.');
        if (lastKnown != null) {
          return LocationData(
            latitude: lastKnown.latitude,
            longitude: lastKnown.longitude,
            accuracy: lastKnown.accuracy,
            source: 'gps_last_known',
          );
        }
        return null;
      }

      // Step D: Try High-accuracy GPS (Fused Provider) with a 5s timeout
      try {
        final position = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
          timeLimit: const Duration(seconds: 5),
        );
        debugPrint(
            'LocationService: Exact GPS fix acquired: lat=${position.latitude}, lon=${position.longitude}, accuracy=${position.accuracy}m');
        return LocationData(
          latitude: position.latitude,
          longitude: position.longitude,
          accuracy: position.accuracy,
          source: 'gps_fresh',
        );
      } catch (e) {
        debugPrint('LocationService: High accuracy GPS timed out or failed: $e, trying medium accuracy...');
      }

      // Step E: Device network/Wi-Fi positioning (fast, works indoors)
      try {
        final position = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.medium,
          timeLimit: const Duration(seconds: 4),
        );
        debugPrint(
            'LocationService: Medium accuracy device fix acquired: lat=${position.latitude}, lon=${position.longitude}');
        return LocationData(
          latitude: position.latitude,
          longitude: position.longitude,
          accuracy: position.accuracy,
          source: 'gps_network',
        );
      } catch (e) {
        debugPrint('LocationService: Medium accuracy positioning failed: $e');
      }

      // Step F: Try native Android LocationManager directly (for AOSP / Android TV boxes without Google Play Services)
      try {
        final position = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.low,
          forceAndroidLocationManager: true,
          timeLimit: const Duration(seconds: 4),
        );
        debugPrint(
            'LocationService: Native Android LocationManager fix: lat=${position.latitude}, lon=${position.longitude}');
        return LocationData(
          latitude: position.latitude,
          longitude: position.longitude,
          accuracy: position.accuracy,
          source: 'gps_fresh',
        );
      } catch (e) {
        debugPrint('LocationService: Native LocationManager failed: $e');
      }

      // Step G: Use lastKnown position recorded by device OS
      if (lastKnown != null) {
        return LocationData(
          latitude: lastKnown.latitude,
          longitude: lastKnown.longitude,
          accuracy: lastKnown.accuracy,
          source: 'gps_last_known',
        );
      }
    } catch (e) {
      debugPrint('LocationService: Hardware location error: $e');
    }
    return null;
  }

  /// Queries public IP geolocation endpoints as a fallback when device GPS is unavailable.
  Future<LocationData?> _tryGetIpLocation({http.Client? client}) async {
    final httpClient = client ?? http.Client();
    final shouldClose = client == null;

    // 1. Primary HTTPS endpoint: ipwho.is (fast, highly accurate in India, HTTPS)
    try {
      final res = await httpClient
          .get(Uri.parse('https://ipwho.is/'))
          .timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && (data['success'] == true || data['success']?.toString() == 'true')) {
          final lat = (data['latitude'] as num?)?.toDouble();
          final lon = (data['longitude'] as num?)?.toDouble();
          final city = data['city']?.toString();
          final region = data['region']?.toString();
          if (lat != null && lon != null) {
            return LocationData(
              latitude: lat,
              longitude: lon,
              city: city,
              state: region,
              source: 'ip_fallback',
            );
          }
        }
      }
    } catch (e) {
      debugPrint('LocationService: ipwho.is location failed: $e');
    }

    // 2. Secondary endpoint: ip-api.com
    try {
      final res = await httpClient
          .get(Uri.parse('http://ip-api.com/json'))
          .timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['status'] == 'success') {
          final lat = (data['lat'] as num?)?.toDouble();
          final lon = (data['lon'] as num?)?.toDouble();
          final city = data['city']?.toString();
          final region = data['regionName']?.toString();
          if (lat != null && lon != null) {
            return LocationData(
              latitude: lat,
              longitude: lon,
              city: city,
              state: region,
              source: 'ip_fallback',
            );
          }
        }
      }
    } catch (e) {
      debugPrint('LocationService: Primary IP location failed: $e');
    }

    // 3. Tertiary fallback: ipapi.co (HTTPS fallback)
    try {
      final res = await httpClient
          .get(Uri.parse('https://ipapi.co/json/'))
          .timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['latitude'] != null && data['longitude'] != null) {
          final lat = (data['latitude'] as num?)?.toDouble();
          final lon = (data['longitude'] as num?)?.toDouble();
          final city = data['city']?.toString();
          final region = data['region']?.toString();
          if (lat != null && lon != null) {
            return LocationData(
              latitude: lat,
              longitude: lon,
              city: city,
              state: region,
              source: 'ip_fallback_secondary',
            );
          }
        }
      }
    } catch (e) {
      debugPrint('LocationService: Secondary IP location failed: $e');
    } finally {
      if (shouldClose) {
        httpClient.close();
      }
    }

    return null;
  }
}
