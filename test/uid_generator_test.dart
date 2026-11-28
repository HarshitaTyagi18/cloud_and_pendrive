import 'package:flutter_test/flutter_test.dart';
import 'package:cloud_and_pendrive/cloud/utils/uid_generator.dart';

void main() {
  group('UidGenerator tests', () {
    test('generateUid should return a 16-character numeric string matching timestamp format', () {
      final uid = UidGenerator.generateUid();
      
      // Verify length is exactly 16
      expect(uid.length, equals(16));
      
      // Verify it consists only of digits
      final digitRegExp = RegExp(r'^\d{16}$');
      expect(digitRegExp.hasMatch(uid), isTrue);

      // Verify the parts correspond to a valid date/time representation
      final year = int.parse(uid.substring(0, 4));
      final month = int.parse(uid.substring(4, 6));
      final day = int.parse(uid.substring(6, 8));
      final hour = int.parse(uid.substring(8, 10));
      final minute = int.parse(uid.substring(10, 12));
      final second = int.parse(uid.substring(12, 14));
      final millisecond = int.parse(uid.substring(14, 16));

      expect(year, greaterThanOrEqualTo(2026));
      expect(month, anyOf(List.generate(12, (i) => i + 1)));
      expect(day, anyOf(List.generate(31, (i) => i + 1)));
      expect(hour, anyOf(List.generate(24, (i) => i)));
      expect(minute, anyOf(List.generate(60, (i) => i)));
      expect(second, anyOf(List.generate(60, (i) => i)));
      expect(millisecond, anyOf(List.generate(100, (i) => i)));
    });

    test('generateUid should produce unique values when called sequentially', () async {
      final uid1 = UidGenerator.generateUid();
      // Introduce a tiny delay to allow the millisecond/timestamp to increment
      await Future.delayed(const Duration(milliseconds: 15));
      final uid2 = UidGenerator.generateUid();

      expect(uid1, isNot(equals(uid2)));
    });
  });
}
