import 'package:flutter/material.dart';

import '../models/fixture.dart';
import '../models/live_score.dart';
import '../theme/app_theme.dart';
import '../services/remote_config.dart';
import '../utils/format.dart';
import '../utils/l10n.dart';

/// Compact fixture card.
// v1.3.13: trigger a release build with theme-reactive match-card borders.
///
/// Layout:
/// - Small league badge
/// - Home team / kickoff information / away team
/// - Compact countdown, live or ended status
class FixtureCard extends StatelessWidget {
  final Fixture fixture;
  final DateTime now;
  final VoidCallback onTap;

  /// Real score from the score feed, when this match was found there.
  final LiveScore? score;
  final int matchoraCount;
  final int manualCount;
  final bool showSourcePills;

  const FixtureCard({
    super.key,
    required this.fixture,
    required this.now,
    required this.onTap,
    this.score,
    this.matchoraCount = 0,
    this.manualCount = 0,
    this.showSourcePills = true,
  });

  @override
  Widget build(BuildContext context) {
    final f = fixture;
    final phase = f.phaseAt(now);
    final cardRadius = RemoteConfig.instance.designFixtureRadius;
    final compact = RemoteConfig.instance.designDensity == 'compact';

    // A real score from the feed decides live / ended; otherwise the clock does.
    final sc = score;
    final live = sc != null ? sc.live : phase == MatchPhase.live;
    final ended = sc != null ? sc.finished : phase == MatchPhase.ended;
    // Deeprowss displays every fixture in Nigeria time (WAT, UTC+1),
    // regardless of the phone's configured timezone.
    final kickoff = f.kickoff.toUtc().add(const Duration(hours: 1));

    // -------------------------------------------------------------------------
    // STATUS
    // -------------------------------------------------------------------------

    final String status;

    if (sc != null) {
      status = sc.live
          ? 'Live · {t}'.trArgs({'t': sc.statusLabel.tr})
          : sc.statusLabel.tr;
    } else {
      switch (phase) {
      case MatchPhase.upcoming:
        status = 'Starts in {t}'
            .trArgs({'t': countdownText(f.kickoff.difference(now))});

      case MatchPhase.live:
        status = 'Live · {t}'
            .trArgs({'t': _ms(now.difference(f.kickoff))});

      case MatchPhase.ended:
        status = 'Ended'.tr;
      }
    }

    final statusColor = live
        ? Ui.red
        : ended
            ? Ui.dim
            : Ui.text;

    // -------------------------------------------------------------------------
    // CARD
    // -------------------------------------------------------------------------

    // Same look as the "Support us" card: thin rounded accent border, a soft
    // left-to-right accent glow gradient, and a faint watermark on the right.
    final Color accentTint = Ui.red;
    final BoxDecoration deco = BoxDecoration(
      borderRadius: BorderRadius.circular(cardRadius),
      border: Border.all(
        // Ui.red is the active palette accent, so every fixture outline
        // follows the selected app theme, including ended matches.
        color: Ui.red.withValues(alpha: live ? .95 : ended ? .42 : .78),
        width: live ? 1.5 : 1.3,
      ),
      gradient: LinearGradient(
        colors: [
          Ui.cardDeep,
          ended
              ? Ui.cardDeep
              : Color.alphaBlend(
                  accentTint.withValues(alpha: live ? .18 : .14),
                  Ui.cardDeep,
                ),
          Ui.cardDeep,
        ],
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
      ),
      boxShadow: ended
          ? null
          : [
              BoxShadow(
                color: Ui.red.withValues(alpha: live ? .22 : .14),
                blurRadius: 12,
              ),
            ],
    );

    return Opacity(
      opacity: ended ? .72 : 1,
      // Paint the card surface and outline with a real decorated Container.
      // Keeping the decoration outside InkWell ensures the border is visible
      // on every device and follows the currently selected palette accent.
      child: Container(
        decoration: deco,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(22),
            child: ClipRRect(
             borderRadius: BorderRadius.circular(22),
             child: Stack(children: [
              Positioned(
                right: -8,
                top: -14,
                child: Icon(
                  Icons.sports_soccer_rounded,
                  size: 92,
                  color: Ui.red.withValues(alpha: ended ? .04 : .08),
                ),
              ),
              Padding(
              padding: EdgeInsets.fromLTRB(
                10,
                compact ? 4 : 6,
                10,
                compact ? 4 : 6,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // -----------------------------------------------------------
                  // LEAGUE
                  // -----------------------------------------------------------

                  if (f.league.isNotEmpty)
                    Container(
                      constraints: const BoxConstraints(
                        maxWidth: 220,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: .72),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        f.league.tr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                        ),
                      ),
                    ),

                  if (f.league.isNotEmpty)
                    const SizedBox(height: 3),

                  // -----------------------------------------------------------
                  // TEAMS + KICKOFF
                  // -----------------------------------------------------------

                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: _Team(
                          logo: f.homeLogo,
                          name: f.home,
                          muted: ended,
                          alignEnd: false,
                        ),
                      ),

                      SizedBox(
                        width: 86,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: sc != null
                              ? [
                                  Text(
                                    sc.scoreText,
                                    maxLines: 1,
                                    style: TextStyle(
                                      color: ended ? Ui.dim : Ui.text,
                                      fontSize: 20,
                                      fontWeight: FontWeight.w900,
                                      height: 1.1,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    fmtTime12(kickoff),
                                    style: TextStyle(
                                      color: Ui.dim,
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      height: 1.1,
                                    ),
                                  ),
                                ]
                              : [
                            Text(
                              fmtTime12(kickoff),
                              style: TextStyle(
                                color: ended
                                    ? Ui.dim
                                    : Ui.text,
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                height: 1.1,
                              ),
                            ),

                            const SizedBox(height: 1),

                            Text(
                              fmtDateNum(kickoff),
                              style: TextStyle(
                                color: ended
                                    ? Ui.dim
                                    : Ui.redSoft,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                height: 1.1,
                              ),
                            ),

                            Text(
                              tzShort(kickoff),
                              style: TextStyle(
                                color: Ui.dim,
                                fontSize: 8.5,
                                fontWeight: FontWeight.w700,
                                height: 1.1,
                              ),
                            ),
                          ],
                        ),
                      ),

                      Expanded(
                        child: _Team(
                          logo: f.awayLogo,
                          name: f.away,
                          muted: ended,
                          alignEnd: true,
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 2),

                  // -----------------------------------------------------------
                  // STATUS
                  // -----------------------------------------------------------
                  if (showSourcePills && (matchoraCount > 0 || manualCount > 0)) ...[
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        if (matchoraCount > 0)
                          _StreamSourcePill(
                            label: 'STREAM 1',
                            detail: 'CHANNELS · $matchoraCount',
                            accent: true,
                          ),
                        if (matchoraCount > 0 && manualCount > 0)
                          const SizedBox(width: 6),
                        if (manualCount > 0)
                          _StreamSourcePill(
                            label: 'STREAM 2',
                            detail: 'MY CHANNELS · $manualCount',
                            accent: false,
                          ),
                        const Spacer(),
                        Icon(Icons.play_circle_outline_rounded,
                            size: 17, color: Ui.redSoft),
                      ],
                    ),
                  ],

                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (live) ...[
                        Icon(
                          Icons.sensors_rounded,
                          size: 11,
                          color: Ui.red,
                        ),
                        const SizedBox(width: 3),
                      ],

                      Flexible(
                        child: Text(
                          status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: statusColor,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                            height: 1.1,
                          ),
                        ),
                      ),

                      if (f.goalPush && !ended) ...[
                        const SizedBox(width: 5),
                        Icon(
                          Icons.notifications_active_rounded,
                          size: 11,
                          color: Ui.redSoft,
                        ),
                      ],

                      if (!f.hasStream && matchoraCount == 0 && !ended) ...[
                        const SizedBox(width: 6),
                        Text(
                          '· Stream soon'.tr,
                          style: TextStyle(
                            color: Ui.dim,
                            fontSize: 9,
                            fontWeight: FontWeight.w600,
                            height: 1.1,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            ]),
            ),
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// LIVE TIMER
// -----------------------------------------------------------------------------

String _ms(Duration d) {
  if (d.isNegative) {
    d = Duration.zero;
  }

  String two(int n) => n.toString().padLeft(2, '0');

  return '${two(d.inMinutes)}:${two(d.inSeconds % 60)}';
}

// -----------------------------------------------------------------------------
// TEAM
// -----------------------------------------------------------------------------

class _TeamLogo extends StatelessWidget {
  final String logo;

  const _TeamLogo({required this.logo});

  String? get _imageUrl {
    final value = logo.trim();
    if (value.isEmpty) return null;
    // Numeric API-Sports team IDs keep the JSON compact and consistent.
    if (RegExp(r'^\d+$').hasMatch(value)) {
      return 'https://media.api-sports.io/football/teams/$value.png';
    }
    // Backward-compatible support for an explicit image URL in a feed.
    final uri = Uri.tryParse(value);
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty) {
      return value;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final url = _imageUrl;
    if (url == null) return const _FallbackTeamLogo();
    return ClipOval(
      child: Image.network(
        url,
        width: 27,
        height: 27,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => const _FallbackTeamLogo(),
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 1.5,
              color: Ui.dim,
            ),
          );
        },
      ),
    );
  }
}

class _FallbackTeamLogo extends StatelessWidget {
  const _FallbackTeamLogo();

  @override
  Widget build(BuildContext context) => Icon(
        Icons.sports_soccer_rounded,
        size: 19,
        color: Ui.dim,
      );
}

class _Team extends StatelessWidget {
  final String logo;
  final String name;
  final bool muted;
  final bool alignEnd;

  const _Team({
    required this.logo,
    required this.name,
    required this.muted,
    required this.alignEnd,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: alignEnd
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        // ---------------------------------------------------------------
        // CLUB / NATIONAL TEAM CREST
        // The feed stores a short team ID in homeLogo / awayLogo.
        // Resolve IDs to API-Sports crest URLs here, not in the JSON feed.
        // ---------------------------------------------------------------

        Container(
          width: 32,
          height: 32,
          padding: const EdgeInsets.all(2),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Ui.text.withValues(alpha: .05),
            border: Border.all(
              color: Ui.text.withValues(alpha: .10),
            ),
          ),
          child: _TeamLogo(logo: logo),
        ),

        const SizedBox(height: 1),

        // ---------------------------------------------------------------
        // TEAM NAME
        // ---------------------------------------------------------------

        Text(
          name,
          maxLines: 1,
          textAlign:
              alignEnd ? TextAlign.end : TextAlign.start,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: muted
                ? const Color(0xFF858B95)
                : Ui.text,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            height: 1.15,
          ),
        ),
      ],
    );
  }
}

class _StreamSourcePill extends StatelessWidget {
  final String label;
  final String detail;
  final bool accent;
  const _StreamSourcePill({required this.label, required this.detail, required this.accent});

  @override
  Widget build(BuildContext context) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: accent ? Ui.red.withValues(alpha: .10) : Ui.cardDeep,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accent ? Ui.red.withValues(alpha: .55) : Ui.line),
      ),
      child: Row(children: [
        Icon(accent ? Icons.live_tv_rounded : Icons.link_rounded,
            size: 13, color: accent ? Ui.redSoft : Ui.dim),
        const SizedBox(width: 5),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(color: accent ? Ui.redSoft : Ui.text,
              fontSize: 9, fontWeight: FontWeight.w900)),
          Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Ui.dim, fontSize: 8, fontWeight: FontWeight.w700)),
        ])),
        Icon(Icons.chevron_right_rounded, size: 14, color: Ui.dim),
      ]),
    ),
  );
}
