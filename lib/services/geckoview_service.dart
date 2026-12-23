import 'package:flutter/foundation.dart';

/// GeckoView is temporarily disabled on Android because its AAR duplicates
/// org.webrtc classes already supplied by flutter_webrtc. Returning false
/// makes the player continue with its existing Flutter WebView engine.
class GeckoViewService {
  static Future<bool> open(String url, {String? title}) async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    return false;
  }
}
