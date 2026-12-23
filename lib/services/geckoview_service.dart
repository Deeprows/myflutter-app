import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Opens a stream in the optional native Android GeckoView engine.
class GeckoViewService {
  static const MethodChannel _channel = MethodChannel('footbolive/gecko');

  static Future<bool> open(String url, {String? title}) async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    final value = await _channel.invokeMethod<bool>('open', {
      'url': url,
      'title': title ?? 'Deeprowss',
    });
    return value ?? false;
  }
}
