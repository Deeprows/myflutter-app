import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import '../screens/plans_screen.dart';
import '../screens/remove_ads_screen.dart';
import '../services/ad_unlock.dart';
import '../services/auth_service.dart';
import '../services/login_gate.dart';
import '../services/remote_config.dart';
import '../services/subscription_service.dart';
import '../theme/app_theme.dart';

/// Central entitlement checks for Smart Decoder, movies and casting.
class PremiumGate {
  PremiumGate._();

  static bool get locked =>
      AppConfig.moviesPremiumOnly &&
      SubscriptionService.instance.enabled &&
      !SubscriptionService.instance.isPremium;

  static bool get downloadLocked => locked;
  static bool get decoderLocked => !AuthService.instance.signedIn;

  /// Sign-in plus server-side first-entry trial registration.
  static Future<DecoderAccessResult?> _decoderAccess(BuildContext context) async {
    if (!await ensureSignedIn(context) || !context.mounted) return null;
    final access = await SubscriptionService.instance.beginDecoderAccess();
    if (!context.mounted) return null;
    if (!access.verified) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not verify Smart Decoder access. Please connect to the internet and try again.')),
      );
      return null;
    }
    return access;
  }

  static Future<bool> allowDecoder(BuildContext context) async =>
      await _decoderAccess(context) != null;

  /// Live events are available only during the 72-hour trial or Premium.
  static Future<bool> allowLiveEvents(BuildContext context) async {
    final access = await _decoderAccess(context);
    if (access == null) return false;
    if (access.premium || access.trialActive) return true;
    return _gate(
      context,
      isLocked: () => !SubscriptionService.instance.isPremium,
      title: 'Premium required for Live Events',
      body: 'Your free Smart Decoder trial has ended. Subscribe to Premium to watch and cast live events.',
      allowAd: false,
    );
  }

  /// Checks the server-controlled per-match Premium list before a match opens.
  static String matchKey(String home, String away, DateTime kickoff) {
    String norm(String value) => value.toLowerCase()
        .replaceAll(RegExp(r'\\b(?:football club|soccer club|fc|cf|afc|sc|ac|club)\\b'), '')
        .replaceAll(RegExp(r'[^a-z0-9]'), '');
    final teams = [norm(home), norm(away)]..sort();
    final day = kickoff.toUtc();
    return 'match:v1:${teams[0]}:${teams[1]}:${day.year.toString().padLeft(4, '0')}${day.month.toString().padLeft(2, '0')}${day.day.toString().padLeft(2, '0')}';
  }

  static Future<bool> allowPremiumMatch(
    BuildContext context, {required String home, required String away, required DateTime kickoff}
  ) async {
    final service = SubscriptionService.instance;
    if (service.isPremium || !service.enabled) return true;
    try {
      final response = await http.get(
        Uri.parse('${AppConfig.feedBase}/fan/premium-matches'),
        headers: const {'cache-control':'no-cache'},
      ).timeout(const Duration(seconds: 12));
      final data = jsonDecode(response.body);
      if (response.statusCode != 200 || data is! Map || data['match_keys'] is! List) {
        throw Exception('Premium match settings could not be verified.');
      }
      final key = matchKey(home, away, kickoff);
      final locked = (data['match_keys'] as List).any((v) => v.toString() == key);
      if (!locked) return true;
      return _gate(
        context,
        isLocked: () => !SubscriptionService.instance.isPremium,
        title: 'Premium match',
        body: 'This match is available to Premium subscribers only. Upgrade to watch the live stream.',
        allowAd: false,
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not verify this match’s access. Please check your connection and try again.')),
        );
      }
      return false;
    }
  }

  /// Free users can start five cast-to-screen sessions per UTC day.
  /// Premium users remain unlimited; opening the picker does not consume a use.
  static Future<bool> allowCast(BuildContext context) async {
    final quota = await SubscriptionService.instance.consumeCastAccess();
    if (!context.mounted) return false;
    if (!quota.verified) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not verify today’s screen-cast allowance. Please try again.')),
      );
      return false;
    }
    if (quota.allowed || quota.premium) return true;
    return _castLimitGate(context);
  }

  /// Call only after a screen-cast session has successfully started.
  static Future<bool> consumeCast(BuildContext context) async {
    final quota = await SubscriptionService.instance.consumeCastAccess(consume: true);
    if (!context.mounted) return false;
    if (!quota.verified) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not verify your screen-cast session. Please try again.')),
      );
      return false;
    }
    if (quota.allowed || quota.premium) return true;
    return _castLimitGate(context);
  }

  static Future<bool> _castLimitGate(BuildContext context) => _gate(
    context,
    isLocked: () => !SubscriptionService.instance.isPremium,
    title: 'Today’s 5 free screen casts are used',
    body: 'Non-Premium users can cast their screen five times per day. Your allowance resets at midnight UTC. Upgrade to Premium for unlimited screen casting.',
    allowAd: false,
  );

  static Future<bool> consumeReceiverAccess(BuildContext context) =>
      allowCast(context);

  /// One of four distinct channels per UTC day after the trial.
  static Future<bool> allowTvChannel(BuildContext context, String channelKey) async {
    final access = await _decoderAccess(context);
    if (access == null) return false;
    if (access.premium || access.trialActive) return true;
    final quota = await SubscriptionService.instance.consumeTvAccess(channelKey);
    if (!context.mounted) return false;
    if (!quota.verified) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not verify today’s TV channel allowance. Please try again.')),
      );
      return false;
    }
    if (quota.allowed) return true;
    return _gate(
      context,
      isLocked: () => !SubscriptionService.instance.isPremium,
      title: 'Today’s 4 free TV channels are used',
      body: 'Your TV channel allowance resets at midnight UTC. Upgrade to Premium for unlimited channels.',
      allowAd: false,
    );
  }

  static Future<bool> allowDownload(BuildContext context, String movieKey) =>
      allowMovies(context, movieKey, action: 'download');

  /// Existing Movies catalogue allowance remains three distinct titles
  /// across the account. Smart Decoder uses its separate daily quota below.
  static Future<bool> allowMovies(
    BuildContext context,
    String movieKey, {
    String action = 'play',
  }) async {
    final service = SubscriptionService.instance;
    if (!AppConfig.moviesPremiumOnly || !service.enabled || service.isPremium) return true;
    final quota = await service.consumeMovieAccess(movieKey, action: action);
    if (!context.mounted) return false;
    if (!quota.verified) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not verify your movie allowance. Please try again when connected.')),
      );
      return false;
    }
    if (quota.allowed) return true;
    return _gate(
      context,
      isLocked: () => !SubscriptionService.instance.isPremium,
      title: 'Your 3 free movies are used',
      body: 'Upgrade to Premium to keep watching, use the alternate player and download movies and series.',
      allowAd: false,
    );
  }

  /// Smart Decoder Moviebox: unlimited during the trial, then three distinct
  /// titles per UTC day. The main Movies catalogue does not start the trial.
  static Future<bool> allowDecoderMovies(
    BuildContext context,
    String movieKey, {
    String action = 'play',
  }) async {
    final access = await _decoderAccess(context);
    if (access == null) return false;
    if (access.premium || access.trialActive) return true;
    final quota = await SubscriptionService.instance.consumeDecoderMovieAccess(movieKey, action: action);
    if (!context.mounted) return false;
    if (!quota.verified) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not verify today’s movie allowance. Please try again.')),
      );
      return false;
    }
    if (quota.allowed) return true;
    return _gate(
      context,
      isLocked: () => !SubscriptionService.instance.isPremium,
      title: 'Today’s 3 free movies are used',
      body: 'Your Smart Decoder movie allowance resets at midnight UTC. Upgrade to Premium for unlimited movies and series.',
      allowAd: false,
    );
  }

  static Future<bool> _gate(
    BuildContext context, {
    required bool Function() isLocked,
    required String title,
    required String body,
    required bool allowAd,
  }) async {
    await AdUnlock.instance.load();
    if (!isLocked()) return true;
    final go = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.workspace_premium_rounded, size: 46, color: Ui.red),
              const SizedBox(height: 12),
              Text(title, textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
              const SizedBox(height: 8),
              Text(body, textAlign: TextAlign.center),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(ctx).pop('premium'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Ui.red,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: const Icon(Icons.workspace_premium_rounded),
                  label: const Text('Upgrade to Premium',
                      style: TextStyle(fontWeight: FontWeight.w900)),
                ),
              ),
              if (allowAd && AdUnlock.instance.available) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.of(ctx).pop('ad'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Ui.red,
                      side: BorderSide(color: Ui.red.withValues(alpha: .7)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    icon: const Icon(Icons.ondemand_video_rounded, size: 20),
                    label: Text(
                      'or watch ad ${RemoteConfig.instance.adUnlockSeconds} secs every ten minutes to unlock access',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
              TextButton(onPressed: () => Navigator.of(ctx).pop('no'),
                  child: const Text('Not now')),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted) return false;
    if (go == 'ad' && allowAd) return AdUnlock.instance.watchAd(context);
    if (go != 'premium') return false;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SubscriptionService.instance.visible
          ? const PlansScreen()
          : const RemoveAdsScreen(),
    ));
    await SubscriptionService.instance.refresh(force: true);
    return !isLocked();
  }
}
