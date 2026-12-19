import 'dart:io';

import 'package:crypto/crypto.dart';

import '../models/library_item.dart';

/// Result of checking one photo against the fingerprint saved when it was taken.
enum IntegrityStatus {
  /// The file is byte-for-byte what SiteStamp saved.
  unchanged,

  /// The file exists but its SHA-256 no longer matches.
  modified,

  /// Older photo saved before fingerprints existed: cannot be checked.
  noFingerprint,

  /// The file is gone.
  missing,
}

class IntegrityReport {
  const IntegrityReport(this.results);

  /// Status per library item id.
  final Map<String, IntegrityStatus> results;

  int get total => results.length;

  int count(IntegrityStatus s) => results.values.where((v) => v == s).length;

  /// True when nothing was changed or lost.
  bool get clean =>
      count(IntegrityStatus.modified) == 0 &&
      count(IntegrityStatus.missing) == 0;
}

/// Re-hashes the app's copy of each photo and compares it with the SHA-256
/// recorded at capture time. This shows whether the copy kept INSIDE the app
/// was altered after capture; it does not inspect copies in the phone gallery.
class IntegrityService {
  /// Streams the file so a large photo never blocks the UI thread for long.
  static Future<String> hashFile(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();

  static Future<IntegrityStatus> check(LibraryItem item) async {
    try {
      final file = File(item.path);
      if (!await file.exists()) return IntegrityStatus.missing;
      final saved = item.sha256.trim().toLowerCase();
      if (saved.isEmpty) return IntegrityStatus.noFingerprint;
      final now = await hashFile(file);
      return now == saved ? IntegrityStatus.unchanged : IntegrityStatus.modified;
    } catch (_) {
      return IntegrityStatus.missing;
    }
  }

  static Future<IntegrityReport> checkAll(List<LibraryItem> items) async {
    final results = <String, IntegrityStatus>{};
    for (final it in items) {
      results[it.id] = await check(it);
    }
    return IntegrityReport(results);
  }
}
