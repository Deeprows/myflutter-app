import 'dart:async';
import 'package:flutter/material.dart';
import '../../models/basketball_game.dart';
import '../../models/fixture.dart';
import '../../models/matchora_event.dart';
import '../../services/feed_service.dart';
import '../../theme/app_theme.dart';
import 'player_screen.dart';

enum _BasketballFilter { all, live, upcoming, finished }

class BasketballScreen extends StatefulWidget {
  final bool active;
  const BasketballScreen({super.key, this.active = true});
  @override
  State<BasketballScreen> createState() => _BasketballScreenState();
}

class _BasketballScreenState extends State<BasketballScreen> {
  final _search = TextEditingController();
  List<BasketballGame> _games = const [];
  List<Fixture> _footballMatches = const [];
  String _sportTab = 'Basketball';
  bool _loading = true, _failed = false;
  String _league = 'All', _query = '';
  _BasketballFilter _filter = _BasketballFilter.all;
  Timer? _timer;

  @override
  void initState() { super.initState(); _load(); _timerSync(); }
  @override
  void didUpdateWidget(covariant BasketballScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _timerSync();
  }
  void _timerSync() {
    _timer?.cancel();
    if (widget.active) _timer = Timer.periodic(const Duration(seconds: 60), (_) => _load());
  }
  @override
  void dispose() { _timer?.cancel(); _search.dispose(); super.dispose(); }

  Future<void> _load({bool remote = true}) async {
    if (mounted) setState(() { _loading = _games.isEmpty; _failed = false; });
    try {
      final results = await Future.wait([
        feed.loadBasketballGames(remote: remote),
        feed.loadFlyEmbedAmericanFootballMatches(remote: remote),
        feed.loadAbisnewsBasketballGames(remote: remote),
      ]);
      final matchoraGames = results[0] as List<BasketballGame>;
      final football = results[1] as List<Fixture>;
      final abisnewsGames = results[2] as List<BasketballGame>;
      final seenGames = <String>{};
      final rows = <BasketballGame>[];
      for (final game in [...matchoraGames, ...abisnewsGames]) {
        final teams = [game.home.trim().toLowerCase(), game.away.trim().toLowerCase()]..sort();
        final key = '${teams.join('|')}|${game.kickoff ~/ 3600}';
        if (seenGames.add(key)) rows.add(game);
      }
      rows.sort((a, b) => a.kickoff.compareTo(b.kickoff));
      if (!mounted) return;
      setState(() {
        _games = rows; _footballMatches = football; _loading = false; _failed = rows.isEmpty;
        if (!_leagues.contains(_league)) _league = 'All';
      });
    } catch (_) { if (mounted) setState(() { _loading = false; _failed = _games.isEmpty; }); }
  }

  bool _live(BasketballGame g) => g.live || RegExp(r'^(LIVE|1H|2H|HT|Q[1-4]|OT|IN|BREAK)$', caseSensitive: false).hasMatch(g.status);
  bool _done(BasketballGame g) => g.finished || RegExp(r'^(FT|AET|PEN|FINAL|ENDED)$', caseSensitive: false).hasMatch(g.status);
  List<BasketballGame> get _recent {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return _games.where((g) => !_done(g) || now - g.kickoff < const Duration(hours: 4).inSeconds).toList();
  }
  List<String> get _leagues => ['All', ...(_recent.map((g) => g.league).toSet().toList()..sort())];
  List<BasketballGame> get _visible {
    final q = _query.trim().toLowerCase();
    return _recent.where((g) {
      if (_league != 'All' && g.league != _league) return false;
      if (_filter == _BasketballFilter.live && !_live(g)) return false;
      if (_filter == _BasketballFilter.upcoming && (_live(g) || _done(g))) return false;
      if (_filter == _BasketballFilter.finished && !_done(g)) return false;
      if (q.isNotEmpty && !'${g.home} ${g.away} ${g.league}'.toLowerCase().contains(q)) return false;
      return true;
    }).toList()..sort((a,b) {
      final liveOrder = (_live(b) ? 1 : 0).compareTo(_live(a) ? 1 : 0);
      return liveOrder != 0 ? liveOrder : a.kickoff.compareTo(b.kickoff);
    });
  }

  String _status(BasketballGame g) {
    if (_live(g)) return 'LIVE${g.minute.isNotEmpty ? ' · ${g.minute}' : ''}';
    if (_done(g)) return 'FINISHED';
    final d = DateTime.fromMillisecondsSinceEpoch(g.kickoff * 1000).toLocal();
    return '${d.day.toString().padLeft(2,'0')}/${d.month.toString().padLeft(2,'0')} · ${TimeOfDay.fromDateTime(d).format(context)}';
  }

  Future<void> _watch(BasketballGame g) async {
    var url = g.embedUrl.trim();
    if (url.isEmpty && g.channels.isNotEmpty) url = g.channels.first.url.trim();
    if (url.isEmpty) {
      url = 'https://matchora.pro/embed/match/${Uri.encodeComponent(g.id)}';
    }
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('The stream for this game is not available yet.')));
      return;
    }

    // Use only streams attached to this exact basketball event. The generic
    // TV-channel opener adds unrelated Sports catalogue recommendations.
    final channels = <MatchoraChannel>[];
    final seen = <String>{};
    for (final channel in g.channels) {
      final channelUri = Uri.tryParse(channel.url);
      if (channelUri != null && channelUri.scheme == 'https' &&
          seen.add(channel.url.trim())) {
        channels.add(channel);
      }
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PlayerScreen(
        title: '${g.home} vs ${g.away}',
        subtitle: 'Live Basketball · ${g.league}',
        url: uri.toString(),
        referer: 'https://matchora.st/',
        isLive: true,
        matchPlayer: true,
        matchoraChannels: channels,
      ),
    ));
  }

  Future<void> _watchFootball(Fixture g) async {
    final uri = Uri.tryParse(g.url);
    if (uri == null || uri.scheme != 'https') return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PlayerScreen(
        title: g.title,
        subtitle: 'American Football · ${g.league}',
        url: uri.toString(),
        referer: 'https://flyembed-panel.pages.dev/',
        isLive: true,
        matchPlayer: true,
      ),
    ));
  }

  Widget _footballCard(Fixture g) {
    final now = DateTime.now();
    final live = !now.isBefore(g.kickoff) && now.isBefore(g.endTime);
    final local = g.kickoff.toLocal();
    final when = TimeOfDay.fromDateTime(local).format(context);
    return Material(color: Colors.transparent, child: InkWell(
      onTap: () => _watchFootball(g),
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(color: Ui.card, borderRadius: BorderRadius.circular(18),
          border: Border.all(color: live ? const Color(0xFFFF6477) : Ui.line)),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(g.league, style: TextStyle(color: Ui.muted, fontSize: 10, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Text(g.title, style: TextStyle(color: Ui.text, fontSize: 14, fontWeight: FontWeight.w900)),
            const SizedBox(height: 5),
            Text(live ? 'LIVE' : '${local.day}/${local.month} · $when',
              style: TextStyle(color: live ? const Color(0xFFFF6477) : Ui.muted, fontSize: 11, fontWeight: FontWeight.w800)),
          ])),
          const Icon(Icons.play_circle_fill_rounded, color: Color(0xFFFFC94A), size: 29),
        ]),
      ),
    ));
  }

  Widget _teamLogo(String url, String name) => Container(
    width: 55, height: 55, padding: const EdgeInsets.all(5),
    decoration: BoxDecoration(color: Colors.white.withValues(alpha:.07), shape: BoxShape.circle, border: Border.all(color: Colors.white12)),
    child: url.startsWith('https://')
      ? ClipOval(child: Image.network(url, fit: BoxFit.contain, errorBuilder: (_,__,___) => _initial(name)))
      : _initial(name),
  );
  Widget _initial(String name) => Center(child: Text(name.isEmpty ? '🏀' : name.substring(0,1).toUpperCase(), style: const TextStyle(color: Color(0xFFFFC94A),fontWeight: FontWeight.w900,fontSize:21)));

  Widget _stat(String label, int value, IconData icon, Color tint) => Expanded(child: Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: Colors.white.withValues(alpha:.055), borderRadius: BorderRadius.circular(15), border: Border.all(color: Colors.white12)),
    child: Row(children: [Icon(icon,color:tint,size:21),const SizedBox(width:9),Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('$value',style:const TextStyle(color:Colors.white,fontSize:21,fontWeight:FontWeight.w900)),
      Text(label,style:const TextStyle(color:Color(0xFFAAB8C8),fontSize:10,fontWeight:FontWeight.w700))
    ])]),
  ));

  Widget _filterChip(String label, _BasketballFilter value) {
    final selected = _filter == value;
    return ChoiceChip(label:Text(label),selected:selected,onSelected:(_)=>setState(()=>_filter=value),
      selectedColor:const Color(0xFF3D9FCF).withValues(alpha:.22),backgroundColor:Ui.card,
      side:BorderSide(color:selected?const Color(0xFF55B7E8):Ui.line),showCheckmark:false,
      labelStyle:TextStyle(color:selected?Ui.text:Ui.muted,fontSize:12,fontWeight:FontWeight.w800));
  }

  Widget _card(BasketballGame g) {
    final live = _live(g);
    return Material(color:Colors.transparent,child:InkWell(onTap:()=>_watch(g),borderRadius:BorderRadius.circular(20),child:Ink(
      padding:const EdgeInsets.fromLTRB(15,14,15,12),
      decoration:BoxDecoration(
        borderRadius:BorderRadius.circular(20),
        gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[Ui.card,Ui.bg]),
        border:Border.all(color:live?const Color(0xFF55B7E8).withValues(alpha:.85):Ui.line,width:live?1.4:1),
        boxShadow:[BoxShadow(color:Colors.black.withValues(alpha:.13),blurRadius:14,offset:const Offset(0,5))]),
      child:Column(children:[
        Row(children:[Expanded(child:Text(g.league.toUpperCase(),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:Ui.muted,fontSize:10,letterSpacing:1.1,fontWeight:FontWeight.w900))),
          Container(padding:const EdgeInsets.symmetric(horizontal:9,vertical:5),decoration:BoxDecoration(color:live?const Color(0xFFFF5368).withValues(alpha:.13):Ui.panel,borderRadius:BorderRadius.circular(20)),
            child:Text(_status(g),style:TextStyle(color:live?const Color(0xFFFF687A):Ui.muted,fontSize:10,fontWeight:FontWeight.w900)))]),
        const SizedBox(height:17),
        Row(children:[
          Expanded(child:Column(children:[_teamLogo(g.homeBadge,g.home),const SizedBox(height:8),Text(g.home,textAlign:TextAlign.center,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:Ui.text,fontSize:13,fontWeight:FontWeight.w900))])),
          Padding(padding:const EdgeInsets.symmetric(horizontal:8),child:Text(g.score.isEmpty?'VS':g.score,style:const TextStyle(color:Color(0xFFFFC94A),fontSize:20,fontWeight:FontWeight.w900))),
          Expanded(child:Column(children:[_teamLogo(g.awayBadge,g.away),const SizedBox(height:8),Text(g.away,textAlign:TextAlign.center,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:Ui.text,fontSize:13,fontWeight:FontWeight.w900))])),
        ]),
        const SizedBox(height:14),Divider(height:1,color:Ui.line),const SizedBox(height:9),
        Row(children:[const Text('🏀'),const SizedBox(width:7),Text('Basketball',style:TextStyle(color:Ui.muted,fontSize:11,fontWeight:FontWeight.w800)),const Spacer(),Icon(Icons.play_circle_outline,color:Ui.redSoft,size:17),const SizedBox(width:5),Text('${g.channelCount} channels',style:TextStyle(color:Ui.muted,fontSize:11,fontWeight:FontWeight.w800))])
      ]),
    )));
  }

  @override
  Widget build(BuildContext context) {
    final list=_visible, liveCount=_recent.where(_live).length, upcoming=_recent.where((g)=>!_live(g)&&!_done(g)).length;
    final footballList = _footballMatches.where((g) => _sportTab == 'NFL' ? g.league.contains('NFL') : !g.league.contains('NFL')).toList();
    return Scaffold(backgroundColor:Ui.bg,body:SafeArea(top:false,child:RefreshIndicator(
      onRefresh:()=>_load(),color:Ui.red,backgroundColor:Ui.card,
      child:CustomScrollView(slivers:[
        SliverAppBar(pinned:true,automaticallyImplyLeading:false,backgroundColor:Ui.bg.withValues(alpha:.97),surfaceTintColor:Colors.transparent,elevation:0,titleSpacing:18,
          title:Row(children:[Container(width:4,height:25,decoration:BoxDecoration(color:const Color(0xFFFFA34D),borderRadius:BorderRadius.circular(5))),const SizedBox(width:10),
            const Text('Basketball',style:TextStyle(fontSize:21,fontWeight:FontWeight.w900)),const Spacer(),
            Container(padding:const EdgeInsets.symmetric(horizontal:10,vertical:7),decoration:BoxDecoration(color:Ui.card,borderRadius:BorderRadius.circular(20),border:Border.all(color:Ui.line)),
              child:Text('${_recent.length} games',style:TextStyle(color:Ui.muted,fontSize:11,fontWeight:FontWeight.w800))),
            ])),
        SliverPadding(padding:const EdgeInsets.fromLTRB(16,12,16,30),sliver:SliverList(delegate:SliverChildListDelegate([
          Container(padding:const EdgeInsets.all(17),decoration:BoxDecoration(
            borderRadius:BorderRadius.circular(20),gradient:const LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[Color(0xFF12334A),Color(0xFF101B2B),Color(0xFF111722)]),
            border:Border.all(color:const Color(0xFF4A9CCB).withValues(alpha:.32))),
            child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Row(children:[Container(width:38,height:38,decoration:BoxDecoration(color:const Color(0xFF4FA9D9).withValues(alpha:.16),borderRadius:BorderRadius.circular(12)),child:const Icon(Icons.sports_basketball_rounded,color:Color(0xFF76C9F1))),
                const SizedBox(width:11),const Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('COURTSIDE',style:TextStyle(color:Color(0xFF86CFF2),fontSize:9,letterSpacing:2,fontWeight:FontWeight.w900)),Text('Live basketball action',style:TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.w900)),const SizedBox(height:2),const Text('Matchora + Abisnews',style:TextStyle(color:Color(0xFF9CB7C8),fontSize:10,fontWeight:FontWeight.w700))])),const Icon(Icons.bolt_rounded,color:Color(0xFFFFC94A),size:25)]),
              const SizedBox(height:15),Row(children:[_stat('Live now',liveCount,Icons.sensors_rounded,const Color(0xFFFF6477)),const SizedBox(width:10),_stat('Coming up',upcoming,Icons.schedule_rounded,const Color(0xFF7DC9F1))])
            ])),
          const SizedBox(height:16),
          SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
            for (final tab in const ['Basketball','NFL','American Football'])
              Padding(padding:const EdgeInsets.only(right:8),child:ChoiceChip(
                label:Text(tab),selected:_sportTab==tab,onSelected:(_)=>setState(()=>_sportTab=tab),
                showCheckmark:false,selectedColor:const Color(0xFF42A9D8).withValues(alpha:.22),
                backgroundColor:Ui.card,side:BorderSide(color:_sportTab==tab?const Color(0xFF42A9D8):Ui.line),
                labelStyle:TextStyle(color:_sportTab==tab?Ui.text:Ui.muted,fontSize:12,fontWeight:FontWeight.w900),
              )),
          ])),
          const SizedBox(height:12),
          if(_sportTab=='Basketball') ...[
          TextField(controller:_search,onChanged:(v)=>setState(()=>_query=v),style:TextStyle(color:Ui.text,fontWeight:FontWeight.w700),
            decoration:InputDecoration(hintText:'Search teams or leagues',hintStyle:TextStyle(color:Ui.muted),prefixIcon:Icon(Icons.search_rounded,color:Ui.muted),filled:true,fillColor:Ui.card,
              contentPadding:const EdgeInsets.symmetric(vertical:15),border:OutlineInputBorder(borderRadius:BorderRadius.circular(15),borderSide:BorderSide(color:Ui.line)),
              enabledBorder:OutlineInputBorder(borderRadius:BorderRadius.circular(15),borderSide:BorderSide(color:Ui.line)),focusedBorder:OutlineInputBorder(borderRadius:BorderRadius.circular(15),borderSide:BorderSide(color:Ui.red)))),
          const SizedBox(height:10),
          SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
            _filterChip('All',_BasketballFilter.all),const SizedBox(width:6),_filterChip('Live',_BasketballFilter.live),const SizedBox(width:6),
            _filterChip('Upcoming',_BasketballFilter.upcoming),const SizedBox(width:6),_filterChip('Finished',_BasketballFilter.finished)])),
          if(_leagues.length>1)...[
            const SizedBox(height:10),SizedBox(height:40,child:ListView.separated(scrollDirection:Axis.horizontal,itemCount:_leagues.length,separatorBuilder:(_,__)=>const SizedBox(width:7),
              itemBuilder:(_,i){final name=_leagues[i],selected=name==_league;return ChoiceChip(label:Text(name),selected:selected,onSelected:(_)=>setState(()=>_league=name),showCheckmark:false,
                selectedColor:const Color(0xFF42A9D8).withValues(alpha:.2),backgroundColor:Ui.card,side:BorderSide(color:selected?const Color(0xFF42A9D8):Ui.line),
                labelStyle:TextStyle(color:selected?Ui.text:Ui.muted,fontWeight:FontWeight.w800,fontSize:11));}))],
          ],
          const SizedBox(height:18),
          if(_sportTab!='Basketball') ...[
            if(_footballMatches.isEmpty)
              _empty(Icons.sports_football_rounded,'No ${_sportTab == 'NFL' ? 'NFL' : 'college football'} games found','FlyEmbed has not returned any matching fixtures yet.')
            else ...[
              for(final game in footballList)...[
                _footballCard(game),const SizedBox(height:11),
              ]
            ]
          ] else if(_loading&&_games.isEmpty)const Padding(padding:EdgeInsets.symmetric(vertical:65),child:Center(child:CircularProgressIndicator()))
          else if(_failed&&_games.isEmpty)_empty(Icons.wifi_off_rounded,'Basketball schedule is temporarily unavailable','Check your connection and pull down to try again.')
          else if(list.isEmpty)_empty(Icons.sports_basketball_rounded,'No games found','Matchora and Abisnews have no basketball fixtures matching these filters right now.')
          else ...[for(int i=0;i<list.length;i++)...[
            if(i==0||_group(list[i])!=_group(list[i-1]))Padding(padding:const EdgeInsets.only(bottom:10,top:8),child:Row(children:[
              Container(width:3,height:20,decoration:BoxDecoration(color:_live(list[i])?const Color(0xFFFF6477):const Color(0xFF63B8E6),borderRadius:BorderRadius.circular(5))),
              const SizedBox(width:9),Text(_group(list[i]),style:TextStyle(color:Ui.text,fontSize:14,fontWeight:FontWeight.w900)),const Spacer(),
              Text('${list.where((g)=>_group(g)==_group(list[i])).length} games',style:TextStyle(color:Ui.muted,fontSize:10,fontWeight:FontWeight.w700))])),
            _card(list[i]),const SizedBox(height:12)]]
        ])))
      ])))
    );
  }

  String _group(BasketballGame g) {
    if(_live(g))return 'Live now';
    if(_done(g))return 'Recently finished';
    final d=DateTime.fromMillisecondsSinceEpoch(g.kickoff*1000).toLocal();
    return d.day==DateTime.now().day&&d.month==DateTime.now().month?'Today':'Upcoming · ${d.day}/${d.month}';
  }

  Widget _empty(IconData icon,String title,String detail)=>Padding(padding:const EdgeInsets.symmetric(vertical:45,horizontal:20),child:Column(children:[
    Icon(icon,color:Ui.muted,size:42),const SizedBox(height:12),Text(title,textAlign:TextAlign.center,style:TextStyle(color:Ui.text,fontSize:15,fontWeight:FontWeight.w900)),
    const SizedBox(height:5),Text(detail,textAlign:TextAlign.center,style:TextStyle(color:Ui.muted,fontSize:12))]));
}
