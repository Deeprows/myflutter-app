import 'package:flutter/material.dart';
import '../models/fixture.dart';
import '../models/matchora_event.dart';
import '../theme/app_theme.dart';
import '../utils/l10n.dart';
import '../utils/premium_gate.dart';
import 'player_screen.dart';

class MatchStreamSelector extends StatefulWidget {
  final Fixture fixture;
  final List<MatchoraChannel> matchoraChannels;
  final bool isLive;
  const MatchStreamSelector({super.key, required this.fixture,
    required this.matchoraChannels, required this.isLive});

  @override
  State<MatchStreamSelector> createState() => _MatchStreamSelectorState();
}

class _MatchStreamSelectorState extends State<MatchStreamSelector> {
  int _tab = 0;

  Future<void> _play(String title, String url, {String? referer}) async {
    final f = widget.fixture;
    if (!await PremiumGate.allowPremiumMatch(context, home: f.home, away: f.away, kickoff: f.kickoff)) return;
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PlayerScreen(
      title: widget.fixture.title,
      subtitle: title,
      url: url,
      isLive: widget.isLive,
      chatMatch: widget.fixture.title,
      referer: referer,
    )));
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.fixture;
    final matchora = widget.matchoraChannels;
    final manual = f.manualStreams;
    final tabs = <Widget>[];
    if (matchora.isNotEmpty) tabs.add(_tabButton('STREAM 1', 'ALL CHANNELS', 0));
    if (manual.isNotEmpty) tabs.add(_tabButton('STREAM 2', 'MY CHANNELS', matchora.isEmpty ? 0 : 1));
    final activeIsMatchora = matchora.isNotEmpty && (_tab == 0 || manual.isEmpty);
    final channels = activeIsMatchora ? matchora : manual;

    return Scaffold(
      backgroundColor: Ui.bg,
      appBar: AppBar(
        backgroundColor: Ui.bg,
        title: Text(f.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: SafeArea(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 8), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(f.league, style: TextStyle(color: Ui.dim, fontSize: 12)),
            const SizedBox(height: 5),
            Text('Choose your stream source', style: TextStyle(color: Ui.text,
                fontSize: 19, fontWeight: FontWeight.w900)),
          ],
        )),
        if (tabs.isNotEmpty)
          Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
            child: Row(children: tabs)),
        Expanded(child: channels.isEmpty
          ? Center(child: Text('No channels available'.tr, style: TextStyle(color: Ui.dim)))
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
              itemCount: channels.length,
              separatorBuilder: (_, __) => const SizedBox(height: 9),
              itemBuilder: (_, i) {
                final isMatchora = activeIsMatchora;
                final name = isMatchora
                    ? (channels[i] as MatchoraChannel).name
                    : (channels[i] as ManualMatchStream).name;
                final url = isMatchora
                    ? (channels[i] as MatchoraChannel).url
                    : (channels[i] as ManualMatchStream).url;
                final country = isMatchora ? (channels[i] as MatchoraChannel).country : '';
                final quality = isMatchora ? (channels[i] as MatchoraChannel).quality : '';
                final lang = isMatchora ? (channels[i] as MatchoraChannel).language : '';
                final playing = isMatchora && (channels[i] as MatchoraChannel).playing;
                return Material(
                  color: Ui.cardDeep,
                  borderRadius: BorderRadius.circular(13),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(13),
                    onTap: () => _play(name, url,
                      referer: isMatchora ? 'https://matchora.pro/' : null),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(color: playing ? Ui.red : Ui.line,
                          width: playing ? 1.3 : 1),
                      ),
                      child: Row(children: [
                        Container(width: 38, height: 38,
                          decoration: BoxDecoration(color: Ui.red.withValues(alpha: .10),
                            borderRadius: BorderRadius.circular(10)),
                          child: Icon(Icons.live_tv_rounded, color: Ui.redSoft)),
                        const SizedBox(width: 12),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(name, style: TextStyle(color: Ui.text,
                              fontSize: 15, fontWeight: FontWeight.w800)),
                          if (isMatchora && [country, lang].any((s) => s.isNotEmpty))
                            Text([country, lang].where((s) => s.isNotEmpty).join(' · '),
                              style: TextStyle(color: Ui.dim, fontSize: 11)),
                          if (!isMatchora && name.startsWith('Alt stream'))
                            Text('Manually added URL', style: TextStyle(color: Ui.dim, fontSize: 11)),
                        ])),
                        if (quality.isNotEmpty) _quality(quality),
                        if (playing) Padding(padding: const EdgeInsets.only(left: 6),
                          child: Icon(Icons.sensors_rounded, color: Ui.red, size: 17)),
                        const SizedBox(width: 5),
                        Icon(Icons.play_circle_fill_rounded, color: Ui.red, size: 25),
                      ]),
                    ),
                  ),
                );
              },
            )),
      ])),
    );
  }

  Widget _tabButton(String title, String subtitle, int index) {
    final selected = _tab == index;
    return Expanded(child: Padding(padding: const EdgeInsets.only(right: 7),
      child: InkWell(
        onTap: () => setState(() => _tab = index),
        borderRadius: BorderRadius.circular(12),
        child: Container(padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
          decoration: BoxDecoration(
            color: selected ? Ui.red.withValues(alpha: .12) : Ui.cardDeep,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? Ui.red : Ui.line, width: selected ? 1.3 : 1),
          ),
          child: Column(children: [
            Text(title, style: TextStyle(color: selected ? Ui.redSoft : Ui.text,
              fontWeight: FontWeight.w900, fontSize: 13)),
            const SizedBox(height: 2),
            Text(subtitle, style: TextStyle(color: Ui.dim, fontSize: 9,
              fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    ));
  }

  Widget _quality(String value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    decoration: BoxDecoration(border: Border.all(color: Ui.line),
      borderRadius: BorderRadius.circular(5)),
    child: Text(value, style: TextStyle(color: Ui.text, fontSize: 10,
      fontWeight: FontWeight.w800)),
  );
}
