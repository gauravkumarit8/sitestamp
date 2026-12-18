import 'package:flutter/foundation.dart' show kReleaseMode;

/// App-wide constants.
const String kPrivacyPolicyUrl =
    'https://gauravkumarit8.github.io/sitestamp/privacy-policy.html';
const String kSupportEmail = 'gaurav954624@gmail.com';

/// Google Play product IDs (must match Play Console exactly).
const String kProYearlyId = 'sitestamp_pro_yearly';
const String kProLifetimeId = 'sitestamp_pro_lifetime';
const List<String> kProProductOrder = [kProYearlyId, kProLifetimeId];

/// ---- Ads (Google AdMob) ----
/// Ads are never shown to Pro users and never on the camera screen.
///
/// Your real ad unit ids are passed at build time (the release workflow does
/// this from repository variables ADMOB_BANNER_ID and ADMOB_REWARDED_ID):
///   --dart-define=ADMOB_BANNER_ID=ca-app-pub-XXXX/YYYY
///   --dart-define=ADMOB_REWARDED_ID=ca-app-pub-XXXX/ZZZZ
/// With no define, Google's public TEST ids are used (debug builds only).
const String _kTestBannerId = 'ca-app-pub-3940256099942544/6300978111';
const String _kTestRewardedId = 'ca-app-pub-3940256099942544/5224354917';
const String _kBannerEnv = String.fromEnvironment('ADMOB_BANNER_ID');
const String _kRewardedEnv = String.fromEnvironment('ADMOB_REWARDED_ID');

const String kAdMobBannerUnitId =
    _kBannerEnv == '' ? _kTestBannerId : _kBannerEnv;
const String kAdMobRewardedUnitId =
    _kRewardedEnv == '' ? _kTestRewardedId : _kRewardedEnv;

/// True while either ad unit is still Google's test id.
const bool kUsingTestAds = kAdMobBannerUnitId == _kTestBannerId ||
    kAdMobRewardedUnitId == _kTestRewardedId;

/// Master switch. In a RELEASE build ads turn themselves off while test ids are
/// still in use, so real users never see a "Test Ad" banner that earns nothing.
const bool _kAdsMaster = true;
const bool kAdsEnabled = _kAdsMaster && (!kReleaseMode || !kUsingTestAds);

/// ---- Version info (shown in feedback emails) ----
/// Keep in step with docs/CHANGELOG.md. The release workflow also uses this as the
/// Play "version name"; the build number comes from the CI run.
const String kAppVersion = '1.4.1';
const String kBuildNumber = String.fromEnvironment('APP_BUILD', defaultValue: 'dev');
