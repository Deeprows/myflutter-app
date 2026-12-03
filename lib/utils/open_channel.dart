import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/channel.dart';
import '../screens/plans_screen.dart';
import '../screens/player_screen.dart';
import '../screens/remove_ads_screen.dart';
import '../services/ad_unlock.dart';
import '../services/feed_service.dart';
import '../services/remote_config.dart';
import '../services/subscription_service.dart';
import '../services/support_gate.dart';
import '../theme/app_theme.dart';

/// Opens a channel in the inline TV player. Same-name feeds from the
/// user's TV JSON, IPTV Nexus and Matchora are grouped as numbered streams.
String _channelDisplayName(String raw) {
  var name = raw.replaceAll(RegExp(r'\([^)]*\)'), ' ');
  name = name.replaceAll(
      RegExp(r'\b(uhd|4k|fhd|hd|sd|1080p|720p|480p|stream|feed|backup|source|usa|us|uk|gb|arabic|english|international|global)\b', caseSensitive: false), ' ');
  name = name.replaceAll(RegExp(r'\b\d+\b'), ' ');
  return name.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _channelGroupKey(Channel channel) {
  // Normalize provider naming so ESPN, ESPN USA, ESPN 1, ESPN HD
  // and ESPN (Arabic) belong to one channel family.
  var name = channel.name.toLowerCase().trim();
  name = name.replaceAll(RegExp(r'\([^)]*\)'), ' ');
  name = name.replaceAll(
      RegExp(r'\b(uhd|4k|fhd|hd|sd|1080p|720p|480p)\b'), ' ');
  name = name.replaceAll(
      RegExp(r'\b(stream|feed|backup|source)\s*[-_ ]*\d*\b'), ' ');
  name = name.replaceAll(
      RegExp(r'\b(usa|us|uk|gb|arabic|english|international|global)\b'), ' ');
  name = name.replaceAll(RegExp(r'\b\d+\b'), ' ');
  name = name.replaceAll(RegExp(r'[^a-z0-9]'), '');
  return name;
}

Future<void> openChannelPlayer(
  BuildContext context,
  Channel c, {
  bool replaceCurrent = false,
}) async {
  if (!await _allowChannel(context, c) || !context.mounted) return;
  final channels = await feed.loadChannels();
  if (!context.mounted) return;

  final key = _channelGroupKey(c);
  final variants = channels.where((item) =>
      key.isNotEmpty &&
      _channelGroupKey(item) == key &&
      item.url.trim().isNotEmpty).toList()
    ..sort((a, b) {
      final working = (b.working ? 1 : 0).compareTo(a.working ? 1 : 0);
      if (working != 0) return working;
      return b.score.compareTo(a.score);
    });
  if (!variants.any((item) => item.url.trim() == c.url.trim())) {
    variants.insert(0, c);
  }
  // Prefer the tapped feed as Stream 1, then keep each other source once.
  final ordered = <Channel>[c];
  for (final item in variants) {
    if (item.url.trim() != c.url.trim() &&
        !ordered.any((entry) => entry.url.trim() == item.url.trim())) {
      ordered.add(item);
    }
  }

  // Related suggestions must stay inside the selected channel's
  // category. Grouping every channel here mixed Sports, News, Movies, etc.
  final groups = <String, List<Channel>>{};
  for (final item in channels.where((item) => item.category == c.category)) {
    final groupKey = _channelGroupKey(item);
    if (groupKey.isEmpty) continue;
    groups.putIfAbsent(groupKey, () => []).add(item);
  }

  final related = <PlayerRelated>[];
  for (final entry in groups.entries) {
    final group = <Channel>[];
    final seen = <String>{};
    for (final item in entry.value) {
      if (seen.add(item.url.trim())) group.add(item);
    }
    if (group.isEmpty || entry.key == key) continue;
    final item = group.first;
    final detail = group.length > 1
        ? '${group.length} streams available'
        : (item.qualityLabel.isNotEmpty
            ? item.qualityLabel
            : item.category.label);
    related.add(PlayerRelated(
      title: _channelDisplayName(item.name).isEmpty ? item.name : _channelDisplayName(item.name),
      subtitle: detail,
      url: item.url,
      onOpen: () => openChannelPlayer(context, item, replaceCurrent: true),
      card: (onTap) => Material(
        color: Ui.card,
        borderRadius: BorderRadius.circular(15),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(15),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: Ui.line),
            ),
            child: Row(children: [
              Container(
                width: 48, height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Ui.bg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: item.logo != null && item.logo!.startsWith('http')
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(9),
                        child: Image.network(item.logo!, width: 38, height: 38,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) =>
                              Icon(Icons.live_tv_rounded, color: Ui.redSoft)),
                      )
                    : Icon(Icons.live_tv_rounded, color: Ui.redSoft, size: 25),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_channelDisplayName(item.name).isEmpty ? item.name : _channelDisplayName(item.name), maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 3),
                  Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: Ui.muted, fontWeight: FontWeight.w700)),
                ],
              )),
              Icon(Icons.play_circle_fill_rounded, color: Ui.red, size: 27),
            ]),
          ),
        ),
      ),
    ));
  }

  SupportGate.guard(context, () {
    if (context.mounted) {
      _openNow(context, c, ordered, related, replaceCurrent: replaceCurrent);
    }
  });
}

const int _freeChannelsPerDay = 2;

String _todayKey() {
  final now = DateTime.now();
  final day = '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  return 'tv_daily_channel_access_$day';
}

String _channelAccessId(Channel c) =>
    (c.id?.trim().isNotEmpty == true ? c.id!.trim() : '${c.name.trim()}|${c.url.trim()}');

Future<bool> _allowChannel(BuildContext context, Channel c) async {
  final subscription = SubscriptionService.instance;
  // Match the movie premium gate: when subscriptions are not configured,
  // don't strand users behind a paywall.
  if (!subscription.enabled || subscription.isPremium) return true;
  await AdUnlock.instance.load();
  // Watched the ad in the last ten minutes: every channel is open.
  if (AdUnlock.instance.isUnlocked) return true;

  final prefs = await SharedPreferences.getInstance();
  final key = _todayKey();
  final accessed = prefs.getStringList(key) ?? <String>[];
  final channelId = _channelAccessId(c);

  // Reopening either of the two channels already used today is allowed.
  if (accessed.contains(channelId)) return true;

  if (accessed.length >= _freeChannelsPerDay) {
    final upgrade = await showModalBottomSheet<String>(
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
              const Text(
                'Daily free TV limit reached',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              const Text(
                'Free users can watch up to 2 different TV channels per day. '
                'Upgrade to Premium to watch every channel without limits.',
                textAlign: TextAlign.center,
              ),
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
              if (AdUnlock.instance.available) ...[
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
                      'or watch ad ${RemoteConfig.instance.adUnlockSeconds} secs every ten '
                      'minutes to unlock access',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
              TextButton(
                onPressed: () => Navigator.of(ctx).pop('no'),
                child: const Text('Not now'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted) return false;
    if (upgrade == 'ad') {
      final ok = await AdUnlock.instance.watchAd(context);
      return ok && context.mounted;
    }
    if (upgrade != 'premium') return false;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => subscription.visible
          ? const PlansScreen()
          : const RemoveAdsScreen(),
    ));
    await subscription.refresh(force: true);
    return subscription.isPremium;
  }

  accessed.add(channelId);
  await prefs.setStringList(key, accessed);
  return true;
}


void _openNow(
  BuildContext context,
  Channel c,
  List<Channel> variants,
  List<PlayerRelated> related, {
  bool replaceCurrent = false,
}) {
  final route = MaterialPageRoute<void>(
    builder: (_) => PlayerScreen(
      title: c.name,
      subtitle: 'Live TV · ${c.category.label}',
      url: c.url,
      referer: c.referer,
      userAgent: c.userAgent,
      altUrl: c.altUrl,
      altReferer: c.altReferer,
      altUserAgent: c.altUserAgent,
      extraStreams: variants.skip(1).map((item) =>
        PlayerStreamSource(item.url,
          referer: item.referer, userAgent: item.userAgent)).toList(),
      isLive: true,
      related: related,
    ),
  );
  if (replaceCurrent) {
    Navigator.of(context).pushReplacement(route);
  } else {
    Navigator.of(context).push(route);
  }
}
