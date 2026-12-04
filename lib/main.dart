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
  await ApiEndpoints.instance.init();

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
