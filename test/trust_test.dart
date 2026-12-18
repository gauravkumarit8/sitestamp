import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sitestamp/config.dart';
import 'package:sitestamp/models/stamp_data.dart';
import 'package:sitestamp/services/crash_log.dart';
import 'package:sitestamp/services/feedback.dart';
import 'package:sitestamp/services/location_service.dart';
import 'package:sitestamp/services/stamp_service.dart';

void main() {
  group('trusted time', () {
    final phone = DateTime(2026, 10, 28, 14, 0, 0);
    final gps = DateTime.utc(2026, 10, 28, 9, 0, 0);

    test('uses GPS time when the phone clock is wrong', () {
      final t = LocationService.pickStampTime(
        phone: phone,
        gps: gps,
        mismatch: true,
      );
      expect(t.isAtSameMomentAs(gps), isTrue);
    });

    test('keeps phone time when clocks agree or GPS time is missing', () {
      expect(
        LocationService.pickStampTime(phone: phone, gps: gps, mismatch: false),
        phone,
      );
      expect(
        LocationService.pickStampTime(phone: phone, gps: null, mismatch: true),
        phone,
      );
    });

    test('stamp says GPS time is shown, and it survives save/load', () {
      final data = StampData(
        time: gps.toLocal(),
        memo: '',
        latitude: 26.1,
        longitude: 85.9,
        clockMismatch: true,
        timeFromGps: true,
      );
      expect(data.toLines(),
          contains('WARNING: device clock is wrong - GPS time shown'));
      final back = StampData.fromJson(data.toJson());
      expect(back.timeFromGps, isTrue);
      expect(back.clockMismatch, isTrue);
    });

    test('old saved photos without the flag still load', () {
      final json = StampData(time: phone, memo: '').toJson()..remove('gpsTime');
      expect(StampData.fromJson(json).timeFromGps, isFalse);
    });
  });

  group('EXIF helpers', () {
    test('date format', () {
      expect(StampService.exifDate(DateTime(2026, 1, 5, 9, 7, 3)),
          '2026:01:05 09:07:03');
    });
    test('altitude is a positive rational', () {
      expect(StampService.exifAltitude(52.5), '5250/100');
      expect(StampService.exifAltitude(-3.2), '320/100');
    });
  });

  group('crash log', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('records, reads and clears the last error', () async {
      expect(await CrashLog.last(), '');
      await CrashLog.record(StateError('boom'), StackTrace.current);
      expect(await CrashLog.last(), contains('boom'));
      await CrashLog.clear();
      expect(await CrashLog.last(), '');
    });

    test('long errors are cut so the email stays small', () {
      final text = CrashLog.format('x' * 5000, null, DateTime(2026));
      expect(text.length, lessThanOrEqualTo(1500));
    });

    test('feedback email includes the last error only when there is one', () {
      String body(String err) => buildFeedbackBody(
            androidVersion: 'Android 14',
            isPro: false,
            language: 'en',
            photoSize: 'standard',
            gps: 'no fresh fix',
            placeName: 'off',
            lastError: err,
          );
      expect(body(''), isNot(contains('Last error')));
      expect(body('StateError: boom'), contains('Last error:\nStateError: boom'));
    });
  });

  group('ads safety', () {
    test('test ids are detected (debug/test builds keep ads on for testing)', () {
      expect(kUsingTestAds, isTrue);
      expect(kAdsEnabled, isTrue); // non-release build
    });
  });
}
