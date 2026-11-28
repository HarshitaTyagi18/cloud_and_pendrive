import 'package:flutter_test/flutter_test.dart';
import 'package:cloud_and_pendrive/cloud/models/media_item.dart';

void main() {
  group('MediaItem.fromJson', () {
    test('falls back to media_url when url is empty string and encodes spaces', () {
      final item = MediaItem.fromJson({
        'id': 42,
        'url': '   ',
        'media_url': '/uploads/promo banner.png',
        'duration': 15,
      });

      expect(item.id, 42);
      expect(item.url, 'https://viewsys.co.in/uploads/promo%20banner.png');
      expect(item.type, 'image');
      expect(item.duration, 15);
    });

    test('detects video extensions with query params and additional formats', () {
      final m4v = MediaItem.fromJson({
        'id': 1,
        'url': 'https://cdn.example.com/clip.m4v?token=abc',
      });
      final mp4ByType = MediaItem.fromJson({
        'id': 2,
        'url': 'https://cdn.example.com/stream/12345',
        'mime_type': 'video/mp4',
      });

      expect(m4v.type, 'video');
      expect(mp4ByType.type, 'video');
    });

    test('isValidNow allows online uncached media and blocks offline uncached media', () {
      final item = MediaItem(
        id: 10,
        url: 'https://viewsys.co.in/ad.mp4',
        type: 'video',
        duration: 10,
        order: 1,
      );
      final now = DateTime.now();

      expect(item.isValidNow(now, isOnline: true), isTrue);
      expect(item.isValidNow(now, isOnline: false), isFalse);
    });

    test('unwraps nested media map and protocol-relative URLs', () {
      final nested = MediaItem.fromJson({
        'id': 77,
        'media': {
          'url': '//cdn.viewsys.co.in/videos/ad.mp4',
          'type': 'video',
        },
      });

      expect(nested.url, 'https://cdn.viewsys.co.in/videos/ad.mp4');
      expect(nested.type, 'video');
    });

    test('copyWith(clearLocalPath: true) clears localPath', () {
      final item = MediaItem(
        id: 5,
        url: 'https://viewsys.co.in/img.jpg',
        type: 'image',
        duration: 10,
        order: 0,
        localPath: '/tmp/media_5.jpg',
      );

      expect(item.copyWith(localPath: null).localPath, '/tmp/media_5.jpg');
      expect(item.copyWith(clearLocalPath: true).localPath, isNull);
    });

    test('rewrites loopback localhost/127.0.0.1 storage URLs to https://viewsys.co.in', () {
      final localhostItem = MediaItem.fromJson({
        'id': 101,
        'url': 'http://localhost:8000/storage/ads/banner.png?v=1',
      });
      final ipItem = MediaItem.fromJson({
        'id': 102,
        'url': 'http://127.0.0.1/storage/ads/promo.mp4',
      });

      expect(localhostItem.url, 'https://viewsys.co.in/storage/ads/banner.png?v=1');
      expect(localhostItem.type, 'image');
      expect(ipItem.url, 'https://viewsys.co.in/storage/ads/promo.mp4');
      expect(ipItem.type, 'video');
    });
  });
}
