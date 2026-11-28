import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:cloud_and_pendrive/cloud/services/location_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    LocationService.instance.resetCache();
  });

  group('LocationService tests', () {
    test('returns cached location if still fresh within cacheDuration', () async {
      final mockData = const LocationData(
        latitude: 28.5759,
        longitude: 77.3345,
        source: 'gps_fresh',
      );

      LocationService.instance.setMockLocation(
        mockData,
        fetchTime: DateTime.now().subtract(const Duration(minutes: 5)),
      );

      // Cache is 5 minutes old (cacheDuration is 15 minutes)
      final coords = await LocationService.instance.getLocationCoords();

      expect(coords, isNotNull);
      expect(coords!['latitude'], equals(28.5759));
      expect(coords['longitude'], equals(77.3345));
    });

    test('re-fetches when cache has expired beyond cacheDuration', () async {
      final mockData = const LocationData(
        latitude: 10.0000,
        longitude: 20.0000,
        source: 'cache_old',
      );

      LocationService.instance.setMockLocation(
        mockData,
        fetchTime: DateTime.now().subtract(const Duration(minutes: 20)),
      );

      final mockClient = MockClient((request) async {
        if (request.url.host.contains('ip-api.com')) {
          return http.Response(
            jsonEncode({
              'status': 'success',
              'lat': 28.6139,
              'lon': 77.2090,
            }),
            200,
          );
        }
        return http.Response('Not Found', 404);
      });

      final loc = await LocationService.instance.getLocation(client: mockClient);

      expect(loc, isNotNull);
      expect(loc!.latitude, equals(28.6139));
      expect(loc.longitude, equals(77.2090));
      expect(loc.source, equals('ip_fallback'));
    });

    test('successfully fetches location via primary IP Geolocation API', () async {
      final mockClient = MockClient((request) async {
        if (request.url.host.contains('ip-api.com')) {
          return http.Response(
            jsonEncode({
              'status': 'success',
              'lat': 12.9716,
              'lon': 77.5946,
              'city': 'Bengaluru',
            }),
            200,
          );
        }
        return http.Response('Not Found', 404);
      });

      final loc = await LocationService.instance.getLocation(client: mockClient);

      expect(loc, isNotNull);
      expect(loc!.latitude, equals(12.9716));
      expect(loc.longitude, equals(77.5946));
      expect(loc.source, equals('ip_fallback'));

      final coords = await LocationService.instance.getLocationCoords();
      expect(coords, isNotNull);
      expect(coords!['latitude'], equals(12.9716));
      expect(coords['longitude'], equals(77.5946));
    });

    test('falls back to secondary IP API when primary fails with error', () async {
      final mockClient = MockClient((request) async {
        if (request.url.host.contains('ip-api.com')) {
          return http.Response('Rate limit exceeded', 429);
        }
        if (request.url.host.contains('ipapi.co')) {
          return http.Response(
            jsonEncode({
              'latitude': 19.0760,
              'longitude': 72.8777,
              'city': 'Mumbai',
            }),
            200,
          );
        }
        return http.Response('Error', 500);
      });

      final loc = await LocationService.instance.getLocation(client: mockClient);

      expect(loc, isNotNull);
      expect(loc!.latitude, equals(19.0760));
      expect(loc.longitude, equals(72.8777));
      expect(loc.source, equals('ip_fallback_secondary'));
    });

    test('gracefully handles complete failure without crashing', () async {
      final mockClient = MockClient((request) async {
        throw Exception('Network unreachable');
      });

      final loc = await LocationService.instance.getLocation(client: mockClient);

      // Should return null gracefully without throwing an uncaught exception
      expect(loc, isNull);
    });

    test('does not return fake IP coordinates by default when hardware location is unavailable', () async {
      // By default without mock client, hardware GPS failure must return null rather than fake ISP location
      final loc = await LocationService.instance.getLocation();
      expect(loc, isNull);
    });

    test('forceRefresh forces re-querying despite valid cache', () async {
      const mockData = LocationData(
        latitude: 28.5759,
        longitude: 77.3345,
        source: 'gps_fresh',
      );
      LocationService.instance.setMockLocation(mockData);

      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'status': 'success',
            'lat': 12.9716,
            'lon': 77.5946,
          }),
          200,
        );
      });

      // Calling with forceRefresh: true should bypass the cached 28.5759 location
      final loc = await LocationService.instance.getLocation(
        client: mockClient,
        forceRefresh: true,
      );
      expect(loc, isNotNull);
      expect(loc!.latitude, equals(12.9716));
    });

    test('toMap converts LocationData correctly', () {
      const data = LocationData(
        latitude: 25.2048,
        longitude: 55.2708,
        source: 'gps_fresh',
      );
      final map = data.toMap();

      expect(map['latitude'], equals(25.2048));
      expect(map['longitude'], equals(55.2708));
    });
  });
}
