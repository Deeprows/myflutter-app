import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'services/notification_center.dart';
import 'services/analytics_service.dart';
import 'services/app_memory.dart';
import 'services/download_manager.dart';
import 'services/feed_service.dart';
import 'services/locale_service.dart';
import 'services/push_service.dart';
import 'services/remote_config.dart';
import 'services/api_endpoints.dart';
import 'services/content_sync.dart';
import 'services/ad_unlock.dart';
import 'services/app_lock.dart';
import 'services/subscription_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);

  await ThemeController.load();

  // Where the user was last (tab, feed view, scroll positions).
  await AppMemory.init();

  // Phone language (or the language picked in the menu).
  await AppLocale.load();

  // Ad / movie / update / chat settings: saved copy now, fresh copy in the
  // background (never blocks start-up).
  await RemoteConfig.instance.init();
  ThemeController.applyRemoteDesign();
  RemoteConfig.instance.changed.addListener(ThemeController.applyRemoteDesign);
  await ApiEndpoints.instance.init();

  // Keep cloud-controlled settings and content synchronized while the app
  // is open. Changes to either remote directory notify active content screens.
  _CloudUpdateCoordinator.instance.start();

  // Start downloading fixtures after the remote API directory is available.
  feed.prefetchFixtures();

  // In-app PIN lock (child lock): starts the app locked when it is on.
  await AppLock.instance.init();

  // Free / Premium: reads the saved copy only; the Worker is asked later.
  await SubscriptionService.instance.init();
  await AdUnlock.instance.load();

  await DownloadManager.instance.init();

  // Firebase + background handler first.
  // Failures are recorded, never thrown.
  await PushService.instance.initCore();

  runApp(const FootboliveApp());

  // Keeps the bell's unread count fresh (follows, likes, comments, content).
  NotificationCenter.instance.start();

  // Analytics never blocks app startup.
  unawaited(
    AnalyticsService.instance.start(),
  );

  // Permission prompt, token and topics; never blocks app start.
  unawaited(
    PushService.instance.init(),
  );
}


/// Coordinates cloud configuration refreshes and broadcasts changes to the
/// screens that already listen to [ContentSync]. Native code still requires
/// an APK update; remotely configured content and supported settings do not.
class _CloudUpdateCoordinator with WidgetsBindingObserver {
  _CloudUpdateCoordinator._();
  static final _CloudUpdateCoordinator instance =
      _CloudUpdateCoordinator._();

  Timer? _timer;
  bool _started = false;
  bool _refreshing = false;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    RemoteConfig.instance.changed.addListener(_onCloudChanged);
    ApiEndpoints.instance.changed.addListener(_onCloudChanged);
    _timer = Timer.periodic(const Duration(minutes: 5), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(refresh());
      }
    });
  }

  void _onCloudChanged() => ContentSync.request(force: true);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh(force: true));
  }

  Future<void> refresh({bool force = false}) async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      await Future.wait([
        RemoteConfig.instance.refresh(force: force),
        ApiEndpoints.instance.init(force: force),
      ]);
    } finally {
      _refreshing = false;
    }
  }
}
