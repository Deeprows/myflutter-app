import 'package:flutter/material.dart' show Color;
import 'package:flutter_test/flutter_test.dart';

import 'package:footbolive/models/channel.dart';
import 'package:footbolive/models/fixture.dart';
import 'package:footbolive/models/highlight.dart';
import 'package:footbolive/models/movie.dart';
import 'package:footbolive/models/movie_info.dart';
import 'package:footbolive/services/tmdb_service.dart';
import 'package:footbolive/models/push_target.dart';
import 'package:footbolive/utils/posted_at.dart';
import 'package:footbolive/models/ticker.dart';
import 'package:footbolive/models/download_task.dart';
import 'package:footbolive/screens/browser_screen.dart';
import 'package:footbolive/services/download_manager.dart';
import 'package:footbolive/utils/format.dart';
import 'package:footbolive/services/player_html.dart';
import 'package:footbolive/services/push_service.dart';
import 'package:footbolive/services/remote_config.dart';
import 'package:footbolive/services/score_service.dart';
import 'package:footbolive/theme/app_theme.dart';
import 'package:footbolive/services/support_gate.dart';
import 'package:footbolive/services/subscription_service.dart';
import 'package:footbolive/screens/plans_screen.dart';
import 'package:footbolive/utils/currency_map.dart';
import 'package:footbolive/services/stream_resolver.dart';
import 'package:footbolive/services/nexus_service.dart';
import 'package:footbolive/screens/native_player_screen.dart';

void main() {
  group('StreamResolver', () {
    test('plain m3u8', () {
      final r = StreamResolver.resolve('https://a.com/live/index.m3u8?token=1');
      expect(r.kind, StreamKind.hls);
      expect(r.usesHtmlPlayer, isTrue);
    });

    test('wrapper link with m3u8 in the fragment', () {
      final r = StreamResolver.resolve(
          'hls-player/player.html#https://rumble.com/hls-vod/x/playlist.m3u8');
      expect(r.kind, StreamKind.hls);
      expect(r.url, 'https://rumble.com/hls-vod/x/playlist.m3u8');
    });

    test('wrapper link with url= query', () {
      final r = StreamResolver.resolve(
          'https://p.com/p.php?url=https%3A%2F%2Fh.com%2Fa.m3u8');
      expect(r.kind, StreamKind.hls);
      expect(r.url, 'https://h.com/a.m3u8');
    });

    test('mp4, mpd and embed', () {
      expect(StreamResolver.resolve('https://a.com/v.mp4').kind,
          StreamKind.video);
      expect(StreamResolver.resolve('https://a.com/m.mpd').kind,
          StreamKind.dash);
      expect(StreamResolver.resolve('https://filemoon.org/en/abc/embed').kind,
          StreamKind.embed);
    });

    test('invalid input', () {
      expect(StreamResolver.resolve('').kind, StreamKind.invalid);
      expect(StreamResolver.resolve('not a link').kind, StreamKind.invalid);
    });

    test('player html embeds the url safely', () {
      final html = buildPlayerHtml(
          StreamResolver.resolve('https://a.com/live.m3u8'));
      expect(html.contains('"https://a.com/live.m3u8"'), isTrue);
      expect(html.contains('__URL__'), isFalse);
    });
  });

  group('Fixture', () {
    final f = Fixture(
      id: '1',
      home: 'A',
      away: 'B',
      kickoff: DateTime.utc(2026, 1, 1, 12),
      durationMin: 100,
    );

    test('phases', () {
      expect(f.phaseAt(DateTime.utc(2026, 1, 1, 11)), MatchPhase.upcoming);
      expect(f.phaseAt(DateTime.utc(2026, 1, 1, 12, 30)), MatchPhase.live);
      expect(f.phaseAt(DateTime.utc(2026, 1, 1, 14)), MatchPhase.ended);
    });

    test('sorting: live, upcoming, ended', () {
      final now = DateTime.utc(2026, 1, 1, 12, 30);
      final up = Fixture(
          id: '2', home: 'C', away: 'D', kickoff: DateTime.utc(2026, 1, 2));
      final old = Fixture(
          id: '3', home: 'E', away: 'F', kickoff: DateTime.utc(2025, 12, 1));
      final sorted = sortFixtures([old, up, f], now);
      expect(sorted.map((e) => e.id).toList(), ['1', '2', '3']);
    });
  });

  group('Highlight', () {
    test('parses competition and teams', () {
      final h = Highlight.tryParse({
        'name': 'Fulham vs Manchester United- EPL',
        'url': 'https://x.com',
        'date': '2026-09-20',
      })!;
      expect(h.home, 'Fulham');
      expect(h.away, 'Manchester United');
      expect(h.competition, 'Premier League');
    });

    test('hyphenated team without competition', () {
      final h = Highlight.tryParse({
        'name': 'Al-Riyadh vs Al Nassr Highlights',
        'url': 'https://x.com',
        'date': '2026-08-21',
      })!;
      expect(h.home, 'Al-Riyadh');
      expect(h.away, 'Al Nassr');
      expect(h.competition, isNull);
    });

    test('initials', () {
      expect(initialsOf('Manchester United'), 'MU');
      expect(initialsOf('Arsenal'), 'ARS');
    });
  });

  group('Movie', () {
    test('rating formats', () {
      expect(Movie.parseRating('7.0/10 ⭐'), '7.0');
      expect(Movie.parseRating('IMDb 5.1/10'), '5.1');
      expect(Movie.parseRating('68/100 TMDB ⭐'), '6.8');
      expect(Movie.parseRating('Action | Drama - 8.0/10 ⭐'), '8.0');
      expect(Movie.parseRating(''), isNull);
    });

    test('title, year and series', () {
      final m = Movie.tryParse({
        'name': 'Dhamaal (2026)',
        'url': 'https://vsembed.ru/embed/movie/tt1',
        'genre': 'Action,Comedy',
      })!;
      expect(m.title, 'Dhamaal');
      expect(m.year, '2026');
      expect(m.genres, ['Action', 'Comedy']);
      expect(m.isSeries, isFalse);
      final s = Movie.tryParse({
        'name': 'Lanterns',
        'url': 'https://vidsrc.sbs/embed/tv/95350/1/1/',
      })!;
      expect(s.isSeries, isTrue);
    });

    test('date shifted into downloadUrl is repaired', () {
      final m = Movie.tryParse({
        'name': 'X 2022',
        'url': 'https://a.com/e',
        'downloadUrl': '2026-07-04',
        'date': '',
      })!;
      expect(m.hasDownload, isFalse);
      expect(m.date, DateTime(2026, 7, 4));
      expect(m.title, 'X');
    });

    test('genre spellings are unified', () {
      final m = Movie.tryParse({
        'name': 'X 2022',
        'url': 'https://a.com/e',
        'genre': 'Science Fiction,Sci-fi,Drama',
      })!;
      expect(m.genres, ['Sci-Fi', 'Drama']);
      expect(Movie.genreNames('Action & Adventure'), ['Action', 'Adventure']);
    });

    test('a TMDB id alone builds the player and download links', () {
      final m = Movie.tryParse({'tmdbId': 9319989, 'type': 'movie'})!;
      expect(m.url, 'https://vsembed.su/embed/movie/9319989');
      expect(m.downloadUrl, 'https://web.nxsha.app/dl/movie/9319989');
      expect(m.needsDetails, isTrue);
      final s = Movie.tryParse({'tmdbId': 1396, 'type': 'tv'})!;
      expect(s.url, 'https://vsembed.su/embed/tv/1396');
      expect(s.isSeries, isTrue);
      expect(s.downloadUrl, 'https://web.nxsha.app/dl/tv/1396');
    });

    test('backup player link for movies and series', () {
      expect(Movie.tryParse({'tmdbId': 76341, 'type': 'movie'})!.altUrl,
          'https://web.nxsha.app/embed/movie/76341');
      expect(Movie.tryParse({'tmdbId': 76341, 'type': 'tv'})!.altUrl,
          'https://web.nxsha.app/embed/tv/76341/1/1');
      final old = Movie.tryParse({
        'name': 'Old (2020)',
        'url': 'https://vsembed.ru/embed/movie/tt27548557',
      })!;
      expect(old.altUrl, 'https://web.nxsha.app/embed/movie/tt27548557');
      expect(
          Movie.tryParse({'name': 'N', 'url': 'https://a.com/e'})!.altUrl, '');
    });

    test('TMDB results become movies and series', () {
      final m = TmdbService.fromJson({
        'id': 603,
        'title': 'The Matrix',
        'release_date': '1999-03-30',
        'vote_average': 8.2,
        'poster_path': '/p.jpg',
        'genre_ids': [28, 878],
      })!;
      expect(m.name, 'The Matrix (1999)');
      expect(m.url, 'https://vsembed.su/embed/movie/603');
      expect(m.downloadUrl, 'https://web.nxsha.app/dl/movie/603');
      expect(m.rating, '8.2');
      expect(m.genres, ['Action', 'Sci-Fi']);
      expect(m.image, 'https://image.tmdb.org/t/p/w500/p.jpg');
      final s = TmdbService.fromJson({
        'id': 1396,
        'media_type': 'tv',
        'name': 'Breaking Bad',
        'first_air_date': '2008-01-20',
      })!;
      expect(s.url, 'https://vsembed.su/embed/tv/1396');
      expect(s.downloadUrl, 'https://web.nxsha.app/dl/tv/1396');
      expect(TmdbService.fromJson({'id': 1, 'media_type': 'person'}), isNull);
    });
  });

  group('MovieInfo', () {
    test('parses TMDB details with credits', () {
      final i = MovieInfo.fromJson({
        'overview': 'A story.',
        'tagline': 'Hunt.',
        'runtime': 104,
        'status': 'Released',
        'release_date': '2024-05-01',
        'genres': [
          {'name': 'Science Fiction'},
          {'name': 'Drama'}
        ],
        'spoken_languages': [
          {'english_name': 'English'}
        ],
        'credits': {
          'cast': [
            {'name': 'A B', 'character': 'Lead', 'profile_path': '/x.jpg'},
            {'name': 'C D', 'character': '', 'profile_path': null},
          ],
          'crew': [
            {'name': 'Dir One', 'job': 'Director'},
            {'name': 'Someone', 'job': 'Writer'},
          ],
        },
      }, tv: false)!;
      expect(i.runtimeText, '1h 44m');
      expect(i.genres, ['Sci-Fi', 'Drama']);
      expect(i.directors, ['Dir One']);
      expect(i.cast.length, 2);
      expect(i.cast.first.photo, 'https://image.tmdb.org/t/p/w185/x.jpg');
      expect(i.cast.last.hasPhoto, isFalse);
      expect(i.language, 'English');
      expect(i.backdrop, '');
    });

    test('series use creators and season counts', () {
      final i = MovieInfo.fromJson({
        'overview': 'x',
        'number_of_seasons': 5,
        'number_of_episodes': 62,
        'episode_run_time': [47],
        'created_by': [
          {'name': 'Vince'}
        ],
      }, tv: true)!;
      expect(i.directors, ['Vince']);
      expect(i.seasons, 5);
      expect(i.runtimeText, '47m');
    });
  });

  group('Channel', () {
    test('parses category and falls back to other', () {
      expect(
          Channel.tryParse({'name': 'A', 'url': 'https://a', 'category': 'news'})!
              .category,
          ChannelCategory.news);
      expect(Channel.tryParse({'name': 'A', 'url': 'https://a'})!.category,
          ChannelCategory.other);
      expect(Channel.tryParse({'name': '', 'url': 'https://a'}), isNull);
    });

    test('wrapper TV links resolve to the inner m3u8', () {
      final r = StreamResolver.resolve(
          'https://bharadwajpro.github.io/m3u8-player/player/#https://x.com/a.m3u8  N ');
      expect(r.kind, StreamKind.hls);
      expect(r.url, 'https://x.com/a.m3u8');
    });
  });

  group('Support overlay timing', () {
    const h = 3600000;
    final now = DateTime(2026, 10, 6, 12).millisecondsSinceEpoch;

    test('first time: due', () {
      expect(SupportGate.isDue(nowMs: now), isTrue);
    });

    test('after support: not due for 12h, due after', () {
      expect(SupportGate.isDue(nowMs: now, lastDoneMs: now - 11 * h), isFalse);
      expect(SupportGate.isDue(nowMs: now, lastDoneMs: now - 12 * h), isTrue);
    });

    test('page could not load: ask again after the retry window', () {
      expect(SupportGate.isDue(nowMs: now, lastRetryMs: now - 30 * 60000),
          isFalse);
      expect(SupportGate.isDue(nowMs: now, lastRetryMs: now - h), isTrue);
    });

    test('a clock moved back does not hide the overlay forever', () {
      expect(SupportGate.isDue(nowMs: now, lastDoneMs: now + 5 * h), isTrue);
    });
  });

  group('Ticker', () {
    test('object form', () {
      final t = TickerData.parse({
        'enabled': true,
        'speed': 55,
        'items': ['Welcome!  Share   us', {'text': 'Second'}, '', 5],
      });
      expect(t.visible, isTrue);
      expect(t.speed, 55);
      expect(t.items, ['Welcome! Share us', 'Second', '5']);
    });

    test('plain list, disabled, empty and clamped speed', () {
      expect(TickerData.parse(['Hi']).items, ['Hi']);
      expect(TickerData.parse({'enabled': false, 'items': ['x']}).visible,
          isFalse);
      expect(TickerData.parse({'items': []}).visible, isFalse);
      expect(TickerData.parse({'speed': 9999, 'items': ['a']}).speed, 120);
      expect(TickerData.parse('junk').visible, isFalse);
    });
  });

  group('Newest first', () {
    test('date + time, then file order for the same moment', () {
      final items = [
        {'n': 'old', 'd': parsePostedAt('2026-09-01')},
        {'n': 'today-9', 'd': parsePostedAt('2026-10-06', '09:00')},
        {'n': 'today-15', 'd': parsePostedAt('2026-10-06 15:30')},
        {'n': 'nodate', 'd': null},
        {'n': 'same-a', 'd': parsePostedAt('2026-10-05')},
        {'n': 'same-b', 'd': parsePostedAt('2026-10-05')},
      ];
      final sorted =
          newestFirst(items, (i) => i['d'] as DateTime?).map((i) => i['n']);
      expect(sorted.toList(),
          ['today-15', 'today-9', 'same-a', 'same-b', 'old', 'nodate']);
    });

    test('bad values are ignored', () {
      expect(parsePostedAt(''), isNull);
      expect(parsePostedAt('soon'), isNull);
      expect(parsePostedAt('2026-10-06', '9am')!.hour, 0);
      expect(parsePostedAt('2026-10-06', '7:05')!.minute, 5);
    });
  });

  group('Push target (opens the exact item)', () {
    test('highlight / movie by url', () {
      final t = PushTarget.fromData({'type': 'movies', 'url': 'https://x/m1'})!;
      expect(t.kind, 'movies');
      expect(t.tab, 3);
      expect(t.hasItem, isTrue);
      expect(t.url, 'https://x/m1');
    });

    test('single match by teams and kick-off', () {
      final k = DateTime.utc(2026, 10, 6, 18, 45).millisecondsSinceEpoch;
      final t = PushTarget.fromData({
        'type': 'kickoff',
        'tab': 'live',
        'home': 'Croatia',
        'away': 'Spain',
        'kickoffMs': '$k',
      })!;
      expect(t.hasItem, isTrue);
      expect(t.matchesFixture('croatia', 'SPAIN', k + 30000), isTrue);
      expect(t.matchesFixture('Croatia', 'Spain', k + 3600000), isFalse);
      expect(t.matchesFixture('England', 'Spain', k), isFalse);
    });

    test('several items: only the section opens', () {
      final t = PushTarget.fromData({'type': 'highlights', 'tab': 'highlights'})!;
      expect(t.hasItem, isFalse);
      expect(t.tab, 1);
      expect(PushTarget.fromData({'foo': 'bar'}), isNull);
    });
  });

  group('Push', () {
    test('notification payload opens the right tab', () {
      expect(PushService.tabFor({'tab': 'live'}), 0);
      expect(PushService.tabFor({'type': 'kickoff'}), 0);
      expect(PushService.tabFor({'tab': 'highlights'}), 1);
      expect(PushService.tabFor({'tab': 'movies'}), 3);
      expect(PushService.tabFor({}), isNull);
    });

    test('topic ids match what the server publishes to', () {
      expect(PushTopic.values.map((t) => t.id).toList(),
          ['kickoff', 'goals', 'highlights', 'movies']);
    });
  });

  group('Download links', () {
    test('file-looking links are detected, pages are not', () {
      expect(isDirectFileLink('https://a.com/f/movie.mkv'), isTrue);
      expect(isDirectFileLink('https://a.com/f/app.APK?x=1'), isTrue);
      expect(isDirectFileLink('https://a.com/download/abc123'), isFalse);
      expect(isDirectFileLink('https://a.com/page.html'), isFalse);
      expect(isDirectFileLink('https://a.com/get.php?file=movie.mkv'), isTrue);
      expect(siteOf('cdn.example.com'), 'example.com');
      expect(siteOf('www.example.co.uk'), 'example.co.uk');
      expect(siteOf('example.com'), 'example.com');
    });
  });

  group('Downloads', () {
    test('file names', () {
      expect(fileNameFromUrl('https://h.com/a/My%20Movie.2026.mkv?x=1'),
          'My Movie.2026.mkv');
      expect(fileNameFromUrl('https://h.com/'), 'download');
      expect(sanitizeFileName('a/b:c*d?.mp4'), 'a_b_c_d_.mp4');
      expect(fileNameFromDisposition('attachment; filename="Film 1.mp4"'),
          'Film 1.mp4');
      expect(
          fileNameFromDisposition(
              "attachment; filename*=UTF-8''Caf%C3%A9.mkv"),
          'Café.mkv');
      expect(fileNameFromDisposition(null), isNull);
    });

    test('byte formatting', () {
      expect(fmtBytes(512), '512 B');
      expect(fmtBytes(1536), '1.5 KB');
      expect(fmtBytes(734003200), '700 MB');
    });

    test('task json round trip and progress', () {
      final t = DownloadTask(
        id: '1',
        url: 'https://a.com/f.mkv',
        name: 'f.mkv',
        percent: 10,
        total: 100,
      );
      final back = DownloadTask.tryParse(t.toJson())!;
      expect(back.status, DownloadStatus.downloading);
      expect(back.progress, 0.1);
      expect(back.received, 10);
      expect(back.extension, 'mkv');
      expect(DownloadTask(id: '2', url: 'u', name: 'n').progress, isNull);
    });
  });

  group('IPTV Nexus', () {
    const payload = '''
[
  {"id":"A.us","name":"Alpha News","country":"US","categories":["news","business"],
   "is_nsfw":false,"logo":"https://x/a.png","score":90,"best_quality":"720p",
   "streams":[
     {"url":"http://h/low.m3u8","quality":"360p","rank":50,"referrer":null,"user_agent":null,"health":{"status":"online"}},
     {"url":"https://h/best.m3u8","quality":"1080p","rank":99,"referrer":"https://p.example/","user_agent":"UA/1","health":{"status":"online"}},
     {"url":"https://h/dead.m3u8","quality":"1080p","rank":120,"health":{"status":"offline"}}
   ]},
  {"id":"B.us","name":"Beta","country":"US","categories":["sports"],"is_nsfw":true,"score":100,
   "streams":[{"url":"https://h/b.m3u8","rank":1,"health":{"status":"online"}}]},
  {"id":"C.gb","name":"Gamma","country":"GB","categories":["general"],"score":100,
   "streams":[{"url":"https://h/c.m3u8","rank":1,"health":{"status":"blocked"}}]}
]
''';

    test('keeps working streams, best first, hides nsfw / dead channels', () {
      final out = slimDown(payload);
      expect(out.length, 1);
      final c = Channel.tryParse(out.single)!;
      expect(c.name, 'Alpha News');
      expect(c.category, ChannelCategory.news);
      expect(c.url, 'https://h/best.m3u8');
      expect(c.referer, 'https://p.example/');
      expect(c.userAgent, 'UA/1');
      expect(c.altUrl, 'http://h/low.m3u8');
      expect(c.country, 'US');
      expect(c.flag, isNotEmpty);
      expect(c.working, isTrue);
    });

    test('merge preserves same-name channels as separate stream options', () {
      const own = [
        Channel(
            name: 'ESPN',
            url: 'https://mine/espn.m3u8',
            category: ChannelCategory.sports),
      ];
      const nexus = [
        Channel(
            name: 'espn',
            url: 'https://nx/espn.m3u8',
            category: ChannelCategory.sports,
            quality: '1080p',
            country: 'US',
            working: true,
            score: 92),
        Channel(
            name: 'Other',
            url: 'https://nx/o.m3u8',
            category: ChannelCategory.general,
            working: true),
      ];
      final m = mergeChannels(own, nexus);
      // Different URLs remain selectable, even when the channel names match.
      expect(m.length, 3);
      expect(m[0].url, 'https://mine/espn.m3u8');
      expect(m[1].name, 'espn');
      expect(m[1].url, 'https://nx/espn.m3u8');
      expect(m[1].qualityLabel, 'FHD');
      expect(m[1].working, isTrue);
      expect(m[1].score, 92);
      expect(m[2].name, 'Other');
      expect(m[2].working, isTrue);
    });

    test('native player headers and routing', () {
      final h = nativeHeaders('https://ref.example/', 'UA/9');
      expect(h['User-Agent'], 'UA/9');
      expect(h['Referer'], 'https://ref.example/');
      final d = nativeHeaders(null, null);
      expect(d.containsKey('Referer'), isFalse);
      expect(d['User-Agent'], isNotEmpty);
      expect(nativePlayable('https://a/live/index.m3u8'), isTrue);
      expect(nativePlayable('https://abisnews.com/espn.php'), isFalse);
    });

    test('Channel JSON round trip', () {
      const c = Channel(
          name: 'X',
          url: 'https://a/b.m3u8',
          category: ChannelCategory.kids,
          country: 'DE',
          referer: 'https://r/');
      final back = Channel.tryParse(c.toJson())!;
      expect(back.category, ChannelCategory.kids);
      expect(back.referer, 'https://r/');
      expect(back.country, 'DE');
    });
  });

  group('Plans', () {
    test('country -> currency, unknown falls back to USD', () {
      expect(currencyForCountry('NG'), 'NGN');
      expect(currencyForCountry('gh'), 'GHS');
      expect(currencyForCountry('GB'), 'GBP');
      expect(currencyForCountry('DE'), 'EUR');
      expect(currencyForCountry('XX'), 'USD');
      expect(currencyForCountry(null), 'USD');
    });

    test('plan info from the Worker', () {
      final p = PlanInfo.fromJson({
        'available': true,
        'recurring': true,
        'price_display': '₦2,000',
        'local_display': r'$1.30',
      });
      expect(p.available, isTrue);
      expect(p.recurring, isTrue);
      expect(p.priceDisplay, '₦2,000');
      expect(p.localDisplay, r'$1.30');
      expect(PlanInfo.fromJson({'local_display': null}).localDisplay, isNull);
      expect(PlanInfo.fallback().priceDisplay, '₦2,000');
    });

    test('whatsapp link carries the message and the install id', () {
      expect(buildWhatsappUri('', 'Hi', 'abc'), isNull);
      final u = buildWhatsappUri('https://wa.me/2348012345678', 'Hi', 'abc123')!;
      expect(u.host, 'wa.me');
      expect(u.path, '/2348012345678');
      expect(u.queryParameters['text'], contains('abc123'));
      expect(u.queryParameters['text'], startsWith('Hi'));
    });
  });
  group('RemoteConfig (app_config.json)', () {
    tearDown(() => RemoteConfig.instance.reset());

    test('missing keys fall back to the defaults', () {
      RemoteConfig.instance.reset();
      expect(RemoteConfig.instance.chatEnabled, isTrue);
      expect(RemoteConfig.instance.embedBase, 'https://vsembed.su/embed');
      expect(RemoteConfig.instance.updateApkUrl, '');
    });

    test('ads, movies, update and chat can be changed', () {
      expect(
        RemoteConfig.instance.apply({
          'ads': {'supportUrl': 'https://ads.example/x', 'intervalMinutes': 5},
          'movies': {
            'embedBase': 'https://player.example/embed/',
            'downloadBase': 'https://dl.example/get',
          },
          'update': {'apkUrl': 'https://x.example/app.apk'},
          'chat': {'enabled': false},
        }),
        isTrue,
      );
      final c = RemoteConfig.instance;
      expect(c.supportUrl, 'https://ads.example/x');
      expect(c.adIntervalMinutes, 5);
      expect(c.updateApkUrl, 'https://x.example/app.apk');
      expect(c.chatEnabled, isFalse);
      expect(Movie.embedUrlFor(603), 'https://player.example/embed/movie/603');
      expect(Movie.downloadUrlFor(1396, tv: true), 'https://dl.example/get/tv/1396');
    });

    test('ads.enabled false or empty supportUrl turns ads off', () {
      RemoteConfig.instance.apply({'ads': {'enabled': false}});
      expect(RemoteConfig.instance.supportUrl, '');
      RemoteConfig.instance.apply({'ads': {'supportUrl': ''}});
      expect(RemoteConfig.instance.supportUrl, '');
    });

    test('old player host in a row is moved to the new embedBase', () {
      RemoteConfig.instance.apply({
        'movies': {'embedBase': 'https://player.example/embed'},
      });
      final m = Movie.tryParse({
        'name': 'Old row',
        'url': 'https://vsembed.ru/embed/movie/tt1',
      })!;
      expect(m.url, 'https://player.example/embed/movie/tt1');
      final other = Movie.tryParse({
        'name': 'Other host',
        'url': 'https://vidsrc.sbs/embed/tv/95350/1/1/',
      })!;
      expect(other.url, 'https://vidsrc.sbs/embed/tv/95350/1/1/');
    });

    test('share text uses message and link from the file', () {
      expect(RemoteConfig.instance.shareText,
          'Get Deeprowss - live football, highlights, TV and movies: https://deeprowss.com');
      RemoteConfig.instance.apply({
        'share': {'message': 'Get the app', 'link': 'https://deeprowss.com/download'},
      });
      expect(RemoteConfig.instance.shareText,
          'Get the app: https://deeprowss.com/download');
      RemoteConfig.instance.apply({'share': {'link': ''}});
      expect(RemoteConfig.instance.shareText.contains('http'), isFalse);
    });

    test('broken JSON keeps the current values', () {
      RemoteConfig.instance.apply({'chat': {'enabled': false}});
      expect(RemoteConfig.instance.apply('not json'), isFalse);
      expect(RemoteConfig.instance.chatEnabled, isFalse);
    });
  });

  group('Themes', () {
    test('only the football-icon themes carry a watermark', () {
      expect(Palettes.messi.watermark, 'MESSI 10');
      expect(Palettes.cr7.watermark, 'CR7');
      expect(Palettes.red.watermark, isNull);
      expect(Palettes.rose.watermark, isNull);
      expect(Palettes.cr7.stripes, isFalse);
      expect(Palettes.messi.stripes, isFalse);
      expect(Palettes.facebook.watermark, isNull);
      expect(Palettes.christmas.watermark, isNull);
      expect(Palettes.christmas.christmas, isTrue);
      expect(Palettes.all.length, 8);
    });

    test('CR7 is the default theme', () {
      expect(Palettes.all[Palettes.defaultIndex], same(Palettes.cr7));
      expect(Ui.palette, same(Palettes.cr7));
    });

    test('Facebook White is the only light theme', () {
      expect(Palettes.facebook.isLight, isTrue);
      expect(Palettes.facebook.accent, const Color(0xFF1877F2));
      expect(Palettes.all.where((p) => p.isLight).length, 1);
      expect(Palettes.red.isLight, isFalse);
    });
  });

  group('Live scores', () {
    Map<String, dynamic> event(String home, String away, String state,
            {String name = 'STATUS_IN_PROGRESS',
            String clock = "72'",
            String hs = '2',
            String as = '1',
            String date = '2026-10-11T13:00Z'}) =>
        {
          'date': date,
          'competitions': [
            {
              'status': {
                'displayClock': clock,
                'type': {'state': state, 'name': name, 'shortDetail': clock},
              },
              'competitors': [
                {'homeAway': 'home', 'score': hs, 'team': {'displayName': home}},
                {'homeAway': 'away', 'score': as, 'team': {'displayName': away}},
              ],
            }
          ],
        };

    Fixture fx(String id, String h, String a, String ko) => Fixture(
          id: id,
          home: h,
          away: a,
          kickoff: DateTime.parse(ko),
        );

    test('matches live games by team names, even short names', () {
      final events = ScoreService.parseEvents({
        'events': [
          event('Manchester City', 'Liverpool', 'in'),
          event('Crystal Palace', 'Nottingham Forest', 'post',
              name: 'STATUS_FULL_TIME', clock: 'FT', hs: '0', as: '3'),
        ]
      });
      final found = ScoreService.match([
        fx('a', 'Man City', 'Liverpool', '2026-10-11T13:00:00Z'),
        fx('b', 'Crystal Palace', 'Nottm Forest', '2026-10-11T13:00:00Z'),
      ], events);
      expect(found['a']!.scoreText, '2 - 1');
      expect(found['a']!.live, isTrue);
      expect(found['b']!.scoreText, '0 - 3');
      expect(found['b']!.finished, isTrue);
      expect(found['b']!.statusLabel, 'Full-time');
    });

    test('flips the score when the feed lists the teams the other way', () {
      final events = ScoreService.parseEvents({
        'events': [event('Liverpool', 'Manchester City', 'in')]
      });
      final found = ScoreService.match(
          [fx('a', 'Manchester City', 'Liverpool', '2026-10-11T13:00:00Z')],
          events);
      expect(found['a']!.scoreText, '1 - 2');
    });

    test('ignores other games, far-off dates and unstarted matches', () {
      final events = ScoreService.parseEvents({
        'events': [
          event('Manchester City', 'Liverpool', 'in',
              date: '2026-10-01T13:00Z'),
          event('Arsenal', 'Chelsea', 'pre'),
          event('Everton', 'Hull City', 'post',
              name: 'STATUS_POSTPONED', clock: 'PPD'),
        ]
      });
      expect(events.length, 1); // "pre" and postponed are dropped
      final found = ScoreService.match([
        fx('a', 'Manchester City', 'Liverpool', '2026-10-11T13:00:00Z'),
        fx('b', 'Manchester United', 'Liverpool', '2026-10-11T13:00:00Z'),
      ], events);
      expect(found, isEmpty);
    });

    test('halftime shows HT; women/youth teams do not match senior sides', () {
      final ht = ScoreService.parseEvents({
        'events': [
          event('Arsenal', 'Chelsea', 'in',
              name: 'STATUS_HALFTIME', clock: "45'")
        ]
      });
      final found = ScoreService.match(
          [fx('a', 'Arsenal', 'Chelsea', '2026-10-11T13:00:00Z')], ht);
      expect(found['a']!.statusLabel, 'Half-time');

      final women = ScoreService.parseEvents({
        'events': [event('Arsenal W', 'Chelsea W', 'in')]
      });
      expect(
          ScoreService.match(
              [fx('a', 'Arsenal', 'Chelsea', '2026-10-11T13:00:00Z')], women),
          isEmpty);
    });
  });
}
