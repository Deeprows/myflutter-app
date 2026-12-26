import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/push_target.dart';
import '../screens/fan_profile_screen.dart';
import '../screens/fan_thread_screen.dart';
import '../screens/plans_screen.dart';
import 'app_lock.dart';
import 'app_nav.dart';
import 'auth_service.dart';
import 'content_sync.dart';
import 'fan_zone_service.dart';
import 'native_notifier.dart';
import 'notification_center.dart';

// ---------------------------------------------------------------- Firebase
// Same Firebase project the Deeprowss website uses (deeprows-4d37c), so the
// web and the app share one backend. These values come from the Footbolive
// firebase-messaging-sw.js. They are public client identifiers, not secrets.
//
// For the most reliable setup, add an Android app (package
// com.deeprows.footbolive) in the Firebase console and pass its App ID at
// build time:  --dart-define=FIREBASE_ANDROID_APP_ID=1:227439941748:android:...
// (the GitHub workflow reads it from the repo variable FIREBASE_ANDROID_APP_ID).
const _androidAppId = String.fromEnvironment('FIREBASE_ANDROID_APP_ID');
const _iosAppId = String.fromEnvironment('FIREBASE_IOS_APP_ID');
const _iosApiKey = String.fromEnvironment('FIREBASE_IOS_API_KEY');

// Optional: the Android API key from Firebase (google-services.json >
// client > api_key > current_key). If your website's key is restricted to
// "HTTP referrers" in Google Cloud, Android is blocked and push cannot start;
// set the repo variable FIREBASE_ANDROID_API_KEY to fix that. Empty = use the
// website key below.
const _androidApiKey = String.fromEnvironment('FIREBASE_ANDROID_API_KEY');
const _webApiKey = 'AIzaSyBs9eSquNu2drJjM3vqFGDX1QU-VE1_F7U';

FirebaseOptions get _options => FirebaseOptions(
  apiKey: Platform.isIOS
      ? (_iosApiKey.isNotEmpty ? _iosApiKey : _webApiKey)
      : (_androidApiKey.isNotEmpty ? _androidApiKey : _webApiKey),
  appId: Platform.isIOS ? _iosAppId : _androidAppId,
  messagingSenderId: '227439941748',
  projectId: 'deeprows-4d37c',
  storageBucket: 'deeprows-4d37c.firebasestorage.app',
  iosBundleId: Platform.isIOS ? 'com.deeprows.footbolive' : null,
);

void _requirePlatformFirebaseConfig() {
  if (Platform.isIOS && _iosAppId.isEmpty) {
    throw StateError(
      'FIREBASE_IOS_APP_ID is missing. Add the iOS app in Firebase and '
      'configure the FIREBASE_IOS_APP_ID GitHub Actions variable.',
    );
  }
  if (!Platform.isIOS && _androidAppId.isEmpty) {
    throw StateError(
      'FIREBASE_ANDROID_APP_ID is missing. '
      'Configure it in GitHub Actions repository variables.',
    );
  }
}

/// Runs in a background isolate when a message arrives while the app is not
/// running. Notification messages are shown by Android itself; this only
/// makes sure Firebase is initialised for any future data handling.
@pragma('vm:entry-point')
Future<void> firebaseBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: _options);
}

/// Everything the user can subscribe to. `id` is the FCM topic name, so it
/// must match what the server publishes to (see PUSH_SETUP.md).
enum PushTopic {
  kickoff(
    'kickoff',
    'Live match alerts',
    'New matches, 5 minutes before kick-off and when it starts',
    Icons.sports_soccer_rounded,
  ),
  goals(
    'goals',
    'Goal alerts',
    'When a club scores in a match with goal alerts turned on',
    Icons.notifications_active_rounded,
  ),
  highlights(
    'highlights',
    'New highlights',
    'When a new match highlight is added',
    Icons.play_circle_rounded,
  ),
  movies(
    'movies',
    'Trending movies & new releases',
    'TMDB trending films and series, plus newly added movies',
    Icons.movie_rounded,
  );

  const PushTopic(this.id, this.title, this.subtitle, this.icon);
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;

  String get prefKey => 'push_topic_$id';
}

class PushService {
  PushService._();
  static final PushService instance = PushService._();

  /// Lets the service show a banner while the app is open.
  static final GlobalKey<ScaffoldMessengerState> messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  /// Set to a bottom-tab index (0 Live, 1 Highlights, 3 Movies) when a
  /// notification is tapped; ShellScreen switches tab and clears it.
  final ValueNotifier<int?> tabRequest = ValueNotifier<int?>(null);

  /// The specific highlight / movie / match a tapped notification points at.
  /// The Live, Highlights and Movies screens open it and then clear it.
  final ValueNotifier<PushTarget?> target = ValueNotifier<PushTarget?>(null);

  /// Opens what a notification (or an inbox entry) points at, exactly like a
  /// tap on a real push notification would.
  void open(PushTarget t) => _dispatch(t);

  /// Switches the main screen to a bottom-bar slot (see ShellScreen).
  void openTab(int tab) {
    tabRequest.value = null; // so asking for the same slot twice still fires
    tabRequest.value = tab;
  }

  void _dispatch(PushTarget? t) {
    if (t == null) return;
    if (t.kind == 'social') {
      unawaited(_openSocial(t));
      return;
    }
    if (t.kind == 'subscription') {
      unawaited(_openSubscription());
      return;
    }
    tabRequest.value = null;
    tabRequest.value = t.tab;
    target.value = t.hasItem ? t : null;
  }

  /// Subscription status and Decoder details after an activation notice.
  Future<void> _openSubscription() async {
    for (var i = 0; i < 20; i++) {
      final nav = AppNav.key.currentState;
      if (nav != null) {
        nav.push(MaterialPageRoute<void>(builder: (_) => const PlansScreen()));
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  /// New follower -> that fan's profile; like / comment -> the post.
  /// When the app was closed the navigator needs a moment to exist.
  Future<void> _openSocial(PushTarget t) async {
    for (var i = 0; i < 20; i++) {
      final nav = AppNav.key.currentState;
      if (nav != null) {
        nav.push(
          MaterialPageRoute<void>(
            builder: (_) => t.socialKind == 'follow' || t.postId.isEmpty
                ? FanProfileScreen(userId: t.actorId)
                : FanThreadScreen(postId: t.postId),
          ),
        );
        NotificationCenter.instance.refreshBadge();
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  void _onPayload(String json) {
    try {
      final d = jsonDecode(json);
      if (d is Map) _dispatch(PushTarget.fromData(Map<String, dynamic>.from(d)));
    } catch (_) {}
  }

  Future<void>? _initFuture;
  bool _ready = false;
  bool get isReady => _ready;

  /// Why push could not start / what failed last. Shown in the Notifications
  /// sheet so problems are visible instead of silent.
  String? initError;
  String? tokenError;
  final Map<String, String> topicStatus = {};

  /// App ID in use, shortened for display.
  String get appIdInfo => _androidAppId.isEmpty
      ? 'MISSING (FIREBASE_ANDROID_APP_ID was not set in the build)'
      : _androidAppId;
  String get apiKeyInfo => _androidApiKey.isNotEmpty
      ? 'Android key (${_androidApiKey.substring(0, 8)}...)'
      : 'website key';

  bool _coreReady = false;

  /// Step 1 (called from main() before runApp): Firebase + background
  /// handler. Must be registered this early for closed-app delivery.
  Future<void> initCore() async {
    if (_coreReady) return;
    // Taps on notifications drawn by the app itself (see NativeNotifier).
    NativeNotifier.listen(_onPayload);
    final launched = await NativeNotifier.launchPayload();
    if (launched != null && launched.isNotEmpty) _onPayload(launched);
    try {
      _requirePlatformFirebaseConfig();
      await Firebase.initializeApp(options: _options);
      FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);
      _coreReady = true;
      initError = null;
    } catch (e, st) {
      initError = 'Firebase start-up failed: $e';
      debugPrint('Push core init failed: $e\n$st');
    }
  }

  /// Tab to open for a notification's data payload.
  static int? tabFor(Map<String, dynamic> data) =>
      PushTarget.fromData(data)?.tab;

  /// Safe to call many times; the work runs once.
  Future<void> init() => _initFuture ??= _init();

  Future<void> _init() async {
    try {
      await initCore();
      if (!_coreReady) return;
      final messaging = FirebaseMessaging.instance;

      // Shows the Android 13+ permission prompt (no-op on older versions).
      try {
        await messaging.requestPermission(alert: true, badge: true, sound: true);
      } catch (e) {
        debugPrint('Permission request failed: $e');
      }

      FirebaseMessaging.onMessage.listen(_onForeground);
      FirebaseMessaging.onMessageOpenedApp.listen(_onOpened);
      final initial = await messaging.getInitialMessage();
      if (initial != null) _onOpened(initial);

      _ready = true;
      // Token check only records problems; it must never delay subscribing.
      unawaited(_checkToken());
      await syncTopics();
      messaging.onTokenRefresh.listen((_) {
        syncTopics();
        _registered = '';
        registerDevice();
      });
      // Follower / like / comment pushes are sent to this phone's token.
      AuthService.instance.addListener(() {
        if (AuthService.instance.signedIn) unawaited(registerDevice());
      });
      unawaited(registerDevice());
    } catch (e, st) {
      initError = 'Push start-up failed: $e';
      debugPrint('Push init failed: $e\n$st');
    }
  }

  /// Gets the device token (retries a few times: the first call can fail on a
  /// cold network) and records the exact error when it cannot.
  Future<String?> _checkToken() async {
    for (var i = 0; i < 4; i++) {
      try {
        final t = await FirebaseMessaging.instance.getToken();
        if (t != null && t.isNotEmpty) {
          tokenError = null;
          return t;
        }
        tokenError = 'Firebase returned no token';
      } catch (e) {
        tokenError = e.toString();
      }
      await Future<void>.delayed(Duration(seconds: 2 + i * 2));
    }
    return null;
  }

  // ------------------------------------------------ personal (social) push

  String _registered = '';

  /// Tells the server which phone belongs to the signed-in fan, so it can
  /// push "new follower", "liked your post" and "commented" to it. Safe to
  /// call often: it only talks to the server when something changed.
  Future<void> registerDevice() async {
    if (!_ready || !AuthService.instance.signedIn) return;
    try {
      final t = await FirebaseMessaging.instance.getToken();
      if (t == null || t.isEmpty) return;
      final key = '${AuthService.instance.user?.id}:$t';
      if (key == _registered) return;
      await FanZoneService.call('social/device', body: {'token': t});
      _registered = key;
    } catch (_) {
      // Retried on the next check (app start, token refresh, sign-in).
    }
  }

  /// Called when the fan signs out, so the next person on this phone does
  /// not receive the previous fan's notifications.
  Future<void> unregisterDevice() async {
    if (!_ready || !AuthService.instance.signedIn) return;
    try {
      final t = await FirebaseMessaging.instance.getToken();
      if (t == null || t.isEmpty) return;
      await FanZoneService.call(
        'social/device',
        body: {'token': t, 'enabled': false},
        timeout: const Duration(seconds: 6),
      );
    } catch (_) {}
    _registered = '';
  }

  // ------------------------------------------------------------- topics

  Future<bool> isEnabled(PushTopic t) async =>
      (await SharedPreferences.getInstance()).getBool(t.prefKey) ?? true;

  /// Applies the saved choices to FCM (everything is on by default).
  Future<void> syncTopics() async {
    if (!_ready) return;
    final prefs = await SharedPreferences.getInstance();
    final messaging = FirebaseMessaging.instance;
    for (final t in PushTopic.values) {
      try {
        if (prefs.getBool(t.prefKey) == false) {
          await messaging.unsubscribeFromTopic(t.id);
          topicStatus[t.id] = 'off';
        } else {
          await messaging.subscribeToTopic(t.id);
          topicStatus[t.id] = 'subscribed';
        }
      } catch (e) {
        topicStatus[t.id] = 'FAILED: $e';
        debugPrint('Topic ${t.id} sync failed: $e');
      }
    }
  }

  Future<void> setEnabled(PushTopic t, bool on) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(t.prefKey, on);
    if (!_ready) return;
    if (on) {
      await FirebaseMessaging.instance.subscribeToTopic(t.id);
    } else {
      await FirebaseMessaging.instance.unsubscribeFromTopic(t.id);
    }
  }

  // --------------------------------------------------------- permission

  Future<bool> notificationsAllowed() async {
    if (!_ready) return false;
    final s = await FirebaseMessaging.instance.getNotificationSettings();
    return s.authorizationStatus == AuthorizationStatus.authorized;
  }

  Future<bool> requestPermission() async {
    if (!_ready) return false;
    final s = await FirebaseMessaging.instance.requestPermission();
    return s.authorizationStatus == AuthorizationStatus.authorized;
  }

  Future<String?> token() async {
    if (!_ready) return null;
    return _checkToken();
  }

  /// Plain-text status for the Notifications sheet / bug reports.
  Future<String> diagnostics() async {
    final b = StringBuffer()
      ..writeln('Firebase App ID: $appIdInfo')
      ..writeln('API key: $apiKeyInfo')
      ..writeln('Started: ${_ready ? 'yes' : 'NO'}');
    if (initError != null) b.writeln('Start error: $initError');
    if (_ready) {
      b.writeln('Permission: ${await notificationsAllowed() ? 'allowed' : 'NOT allowed'}');
      final t = await token();
      b.writeln(t != null ? 'Device token: OK' : 'Device token: FAILED - $tokenError');
      for (final e in topicStatus.entries) {
        b.writeln('Topic ${e.key}: ${e.value}');
      }
    }
    return b.toString().trimRight();
  }

  // ------------------------------------------------------------ handlers

  /// App is open: FCM does not draw a notification by itself, so draw a real
  /// one (status bar + tray, tappable). Falls back to an in-app banner only if
  /// that is impossible (e.g. notifications switched off for the app).
  Future<void> _onForeground(RemoteMessage m) async {
    // New content was just announced: fetch it now.
    ContentSync.request(force: true);
    final title = (m.notification?.title ?? m.data['title'] ?? '').toString();
    final body = (m.notification?.body ?? m.data['body'] ?? '').toString();
    if (title.isEmpty && body.isEmpty) return;
    final t = PushTarget.fromData(m.data);
    final channel = m.notification?.android?.channelId ??
        (t?.kind == 'kickoff'
            ? 'kickoff'
            : (t?.kind == 'social' ? 'social' : 'content'));
    if (t?.kind == 'social') {
      // Drawn right below; make sure the in-app fallback does not repeat it,
      // and light up the bell straight away.
      final nid = (m.data['nid'] ?? '').toString();
      await NotificationCenter.instance.markNotified(nid);
      unawaited(NotificationCenter.instance.poll());
    }
    final payload = jsonEncode(
        m.data.map((k, v) => MapEntry(k.toString(), v.toString())));

    final shown = await NativeNotifier.show(
      title: title,
      body: body,
      channel: channel,
      payload: payload,
    );
    if (!shown) _banner(title, body, t);
  }

  void _banner(String title, String body, PushTarget? t) {
    // The PIN lock covers the whole app, so show the notification on it.
    if (AppLock.instance.showBanner(title, body)) return;
    messengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 8),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title.isNotEmpty)
              Text(title, style: const TextStyle(fontWeight: FontWeight.w900)),
            if (body.isNotEmpty) Text(body),
          ],
        ),
        action: t == null
            ? null
            : SnackBarAction(label: 'OPEN', onPressed: () => _dispatch(t)),
      ));
  }

  /// User tapped a notification drawn by Firebase (app in background/closed).
  void _onOpened(RemoteMessage m) => _dispatch(PushTarget.fromData(m.data));
}
