import 'stamp_style.dart';

/// Above this GPS accuracy radius (metres) the stamp prints a warning.
const double kLowAccuracyMeters = 100;

/// Everything that gets printed on the photo. Pure Dart so it is unit-testable.
class StampData {
  const StampData({
    required this.time,
    required this.memo,
    this.latitude,
    this.longitude,
    this.altitude,
    this.accuracy,
    this.isMocked = false,
    this.address,
    this.branding = false,
    this.project = '',
    this.locationMode = StampLocationMode.both,
    this.company = '',
    this.reference = '',
    this.inspector = '',
    this.clockMismatch = false,
    this.photoId = '',
    this.siteDistanceM,
    this.siteRadiusM,
    this.step = '',
    this.format = const StampFormat(),
    this.annotated = false,
    this.timeFromGps = false,
  });

  final DateTime time;
  final String memo;
  final double? latitude;
  final double? longitude;
  final double? altitude;
  final double? accuracy;
  final bool isMocked;
  final String? address;
  final bool branding;
  final String project;
  final StampLocationMode locationMode;
  final String company;
  final String reference;
  final String inspector;
  final bool clockMismatch;
  final String photoId;
  final double? siteDistanceM;
  final double? siteRadiusM;
  final String step;
  final StampFormat format;

  /// True for a copy that has arrows/circles/pen marks drawn on it.
  final bool annotated;

  /// True when the phone clock was wrong and [time] is the GPS fix time.
  final bool timeFromGps;

  bool get hasFix => latitude != null && longitude != null;

  static const List<String> _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static String _two(int n) => n.toString().padLeft(2, '0');

  static String formatTime(DateTime t) {
    final off = t.timeZoneOffset;
    final sign = off.isNegative ? '-' : '+';
    final a = off.abs();
    final tz = 'UTC$sign${_two(a.inHours)}:${_two(a.inMinutes % 60)}';
    return '${_two(t.day)} ${_months[t.month - 1]} ${t.year}  '
        '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}  $tz';
  }

  /// Gallery album for a project; empty project -> the default album.
  static String albumFor(String project) {
    final cleaned = project
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return 'SiteStamp';
    final clipped =
        cleaned.length > 40 ? cleaned.substring(0, 40).trim() : cleaned;
    return 'SiteStamp - $clipped';
  }

  /// File name used in the gallery, e.g. SiteStamp_20261028_143205.jpg
  String get fileName {
    final t = time;
    return 'SiteStamp_${t.year}${_two(t.month)}${_two(t.day)}_'
        '${_two(t.hour)}${_two(t.minute)}${_two(t.second)}.jpg';
  }

  StampData markAnnotated() => StampData(
        time: time,
        memo: memo,
        latitude: latitude,
        longitude: longitude,
        altitude: altitude,
        accuracy: accuracy,
        isMocked: isMocked,
        address: address,
        branding: branding,
        project: project,
        locationMode: locationMode,
        company: company,
        reference: reference,
        inspector: inspector,
        clockMismatch: clockMismatch,
        photoId: photoId,
        siteDistanceM: siteDistanceM,
        siteRadiusM: siteRadiusM,
        step: step,
        format: format,
        annotated: true,
        timeFromGps: timeFromGps,
      );

  /// '' (no site set), 'on_site' or 'outside'.
  String get siteStatus {
    final d = siteDistanceM;
    final r = siteRadiusM;
    if (d == null || r == null) return '';
    return d <= r ? 'on_site' : 'outside';
  }

  /// "35 m" or "1.2 km"
  static String formatDistance(double meters) => meters < 1000
      ? '${meters.round()} m'
      : '${(meters / 1000).toStringAsFixed(1)} km';

  /// "UTC+05:30"
  static String tzLabel(DateTime t) {
    final off = t.timeZoneOffset;
    final sign = off.isNegative ? '-' : '+';
    final a = off.abs();
    return 'UTC$sign${_two(a.inHours)}:${_two(a.inMinutes % 60)}';
  }

  /// "30 Oct 2026  3:38:47 PM  UTC+05:30"
  static String formatTime12(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final ap = t.hour >= 12 ? 'PM' : 'AM';
    return '${_two(t.day)} ${_months[t.month - 1]} ${t.year}  '
        '$h:${_two(t.minute)}:${_two(t.second)} $ap  ${tzLabel(t)}';
  }

  /// 26.118901 -> 26°07'08.0"N  (rounded to tenths of a second, carry-safe)
  static String dms(double value, {required bool isLat}) {
    final hemi = isLat ? (value >= 0 ? 'N' : 'S') : (value >= 0 ? 'E' : 'W');
    final tenths = (value.abs() * 3600 * 10).round();
    final d = tenths ~/ 36000;
    final rem = tenths % 36000;
    final m = rem ~/ 600;
    final sTenths = rem % 600;
    final sec = '${_two(sTenths ~/ 10)}.${sTenths % 10}';
    return '$d°${_two(m)}\'$sec"$hemi';
  }

  /// "2026-10-28 14:32:05" (local time)
  static String isoLocal(DateTime t) =>
      '${t.year}-${_two(t.month)}-${_two(t.day)} '
      '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';

  Map<String, Object?> toJson() => {
        'time': time.millisecondsSinceEpoch,
        'memo': memo,
        'lat': latitude,
        'lon': longitude,
        'alt': altitude,
        'acc': accuracy,
        'mock': isMocked,
        'address': address,
        'branding': branding,
        'project': project,
        'company': company,
        'reference': reference,
        'inspector': inspector,
        'clock': clockMismatch,
        'photoId': photoId,
        'siteDist': siteDistanceM,
        'siteRad': siteRadiusM,
        'step': step,
        'annot': annotated,
        'gpsTime': timeFromGps,
      };

  factory StampData.fromJson(Map<String, dynamic> j) => StampData(
        time: DateTime.fromMillisecondsSinceEpoch((j['time'] as num).toInt()),
        memo: (j['memo'] as String?) ?? '',
        latitude: (j['lat'] as num?)?.toDouble(),
        longitude: (j['lon'] as num?)?.toDouble(),
        altitude: (j['alt'] as num?)?.toDouble(),
        accuracy: (j['acc'] as num?)?.toDouble(),
        isMocked: (j['mock'] as bool?) ?? false,
        address: j['address'] as String?,
        branding: (j['branding'] as bool?) ?? false,
        project: (j['project'] as String?) ?? '',
        company: (j['company'] as String?) ?? '',
        reference: (j['reference'] as String?) ?? '',
        inspector: (j['inspector'] as String?) ?? '',
        clockMismatch: (j['clock'] as bool?) ?? false,
        photoId: (j['photoId'] as String?) ?? '',
        siteDistanceM: (j['siteDist'] as num?)?.toDouble(),
        siteRadiusM: (j['siteRad'] as num?)?.toDouble(),
        step: (j['step'] as String?) ?? '',
        annotated: (j['annot'] as bool?) ?? false,
        timeFromGps: (j['gpsTime'] as bool?) ?? false,
      );

  List<String> toLines() {
    final lines = <String>[];
    final co = company.trim();
    if (co.isNotEmpty) lines.add(co);
    lines.add(format.time == TimeFormat.h12 ? formatTime12(time) : formatTime(time));
    final proj = project.trim();
    if (proj.isNotEmpty) lines.add('Project: $proj');
    if (step.trim().isNotEmpty) lines.add(step.trim());
    final ref = reference.trim();
    final insp = inspector.trim();
    final refLine = [
      if (ref.isNotEmpty) 'Ref: $ref',
      if (insp.isNotEmpty) 'By: $insp',
    ].join('   ');
    if (refLine.isNotEmpty) lines.add(refLine);
    if (hasFix) {
      final addr = address?.trim();
      final hasAddr = addr != null && addr.isNotEmpty;
      final showAddr = hasAddr && locationMode != StampLocationMode.coordinatesOnly;
      // Coordinates are shown unless a place name replaces them.
      final showCoords =
          !showAddr || locationMode == StampLocationMode.both;
      if (showAddr) lines.add(addr);
      if (showCoords) {
        lines.add(
          format.coords == CoordFormat.dms
              ? '${dms(latitude!, isLat: true)}  ${dms(longitude!, isLat: false)}'
              : 'Lat ${latitude!.toStringAsFixed(6)}  Lon ${longitude!.toStringAsFixed(6)}',
        );
      }
      final parts = <String>[];
      if (altitude != null) {
        parts.add(
          format.altitude == AltitudeUnit.feet
              ? 'Alt ${(altitude! * 3.28084).round()} ft'
              : 'Alt ${altitude!.round()} m',
        );
      }
      if (accuracy != null) parts.add('Accuracy ±${accuracy!.round()} m');
      if (parts.isNotEmpty) lines.add(parts.join('   '));
      if (isMocked) lines.add('WARNING: mock location detected');
      if (accuracy != null && accuracy! > kLowAccuracyMeters) {
        lines.add('WARNING: low GPS accuracy - location may be off');
      }
      if (clockMismatch) {
        lines.add(
          timeFromGps
              ? 'WARNING: device clock is wrong - GPS time shown'
              : 'WARNING: device clock differs from GPS time',
        );
      }
      final sd = siteDistanceM;
      final sr = siteRadiusM;
      if (sd != null && sr != null) {
        lines.add(
          sd <= sr
              ? 'On site (${formatDistance(sd)} from site point)'
              : 'WARNING: ${formatDistance(sd)} from job site',
        );
      }
    } else {
      lines.add('GPS location unavailable');
    }
    if (memo.isNotEmpty) lines.add('Note: $memo');
    if (photoId.isNotEmpty) lines.add('ID: $photoId');
    if (branding) lines.add('Made with SiteStamp');
    return lines;
  }
}
