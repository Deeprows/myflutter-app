import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/highlight.dart' show initialsOf;
import '../models/replay.dart';
import '../theme/app_theme.dart';
import '../utils/format.dart';
import '../utils/l10n.dart';

/// Full-width row for one Matchora replay: both crests on the left, title,
/// league / date and the recording length on the right.
class ReplayCard extends StatelessWidget {
  final Replay item;
  final VoidCallback onTap;
  const ReplayCard({super.key, required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(Ui.radius);
    final meta = [
      if (item.league.isNotEmpty) item.league,
      shortDate(item.kickoff),
    ].join(' · ');
    final chips = [
      if (item.lengthLabel.isNotEmpty) item.lengthLabel,
      if (item.recordings > 1) '${item.recordings} ${'feeds'.tr}',
    ].join(' · ');

    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          color: Ui.card,
          borderRadius: radius,
          border: Border.all(color: Ui.text.withValues(alpha: .08)),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 124,
                decoration: BoxDecoration(
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(Ui.radius),
                  ),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF0F2A3A), Color(0xFF0E1420)],
                  ),
                ),
                child: Center(
                  child: item.away.isEmpty
                      ? _Crest(item.homeBadge, item.home, 42)
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _Crest(item.homeBadge, item.home, 34),
                            const SizedBox(width: 8),
                            _Crest(item.awayBadge, item.away, 34),
                          ],
                        ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          height: 1.2,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Ui.muted,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (chips.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          chips,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Ui.dim,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Center(
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: Ui.red,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.play_arrow_rounded,
                      size: 22,
                      color: Ui.palette.onAccent,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Team crest from the API, falling back to initials when it is missing or
/// fails to load.
class _Crest extends StatelessWidget {
  final String? url;
  final String name;
  final double size;
  const _Crest(this.url, this.name, this.size);

  Widget _initials() => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: .12),
        ),
        child: Text(
          initialsOf(name),
          style: TextStyle(
            color: Colors.white,
            fontSize: size * .32,
            fontWeight: FontWeight.w900,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final u = url;
    if (u == null) return _initials();
    return SizedBox(
      width: size,
      height: size,
      child: CachedNetworkImage(
        imageUrl: u,
        fit: BoxFit.contain,
        fadeInDuration: const Duration(milliseconds: 120),
        placeholder: (_, __) => _initials(),
        errorWidget: (_, __, ___) => _initials(),
      ),
    );
  }
}
