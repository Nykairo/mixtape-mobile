/// Podcasts: finding shows (Apple's podcast directory and its charts), reading their feeds, the shows
/// you follow and where you stopped in each episode.
///
/// A show you follow is a tape called "Podcast: (its name)" holding its newest episodes, the way the
/// computer has kept podcasts since 3.0, so the computer and the account know about it too. Its
/// episodes carry the feed they came from ('feed') and the day they came out ('date', in unix seconds),
/// so the tape can be brought up to date. Where you stopped in an episode stays on the phone.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'jsonwalk.dart' show folded;
import 'library.dart';
import 'model.dart';
import 'store.dart';

/// A show: from the directory, the charts, its feed or a tape you follow.
class Show {
  const Show({
    required this.name,
    this.by = '',
    this.art = '',
    this.feed = '',
    this.apple = '',
    this.genre = '',
    this.about = '',
  });

  final String name;
  final String by;
  final String art;
  final String feed;

  /// Its id in Apple's directory (the charts give only that, and the feed is asked for on the way).
  final String apple;
  final String genre;
  final String about;

  String get tapeName => '${Podcasts.prefix}$name';
}

/// A feed read: the show and its episodes, newest first.
class Feed {
  const Feed(this.show, this.episodes);

  final Show show;
  final List<Track> episodes;
}

class PodcastTrouble implements Exception {
  const PodcastTrouble(this.why);

  final String why;

  @override
  String toString() => why;
}

class Podcasts {
  Podcasts._();

  static const prefix = 'Podcast: ';

  /// Episodes a show's tape holds.
  static const keep = 50;

  /// Apple's categories, with the ids its charts go by.
  static const genres = <(String, String)>[
    ('', 'All'), ('1303', 'Comedy'), ('1489', 'News'), ('1488', 'True Crime'), ('1324', 'Society & Culture'),
    ('1545', 'Sports'), ('1533', 'Science'), ('1487', 'History'), ('1321', 'Business'), ('1318', 'Technology'),
    ('1304', 'Education'), ('1512', 'Health & Fitness'), ('1310', 'Music'), ('1301', 'Arts'),
    ('1305', 'Kids & Family'), ('1483', 'Fiction'), ('1309', 'TV & Film'), ('1502', 'Leisure'),
    ('1314', 'Religion & Spirituality'),
  ];

  /// Tests put a fake one here.
  static http.Client client = http.Client();

  static const _agent = {'User-Agent': 'Mixtape (a music player with podcasts)'};
  static final _charts = <String, (DateTime, List<Show>)>{};
  static final _feedsOf = <String, String>{};

  /// Shows for a name or a few words, from Apple's directory (no account needed).
  static Future<List<Show>> search(String words, {String country = ''}) async {
    final url = Uri.https('itunes.apple.com', '/search', {
      'media': 'podcast',
      'entity': 'podcast',
      'limit': '30',
      'term': words,
      if (country.isNotEmpty) 'country': country,
    });
    final j = jsonDecode(await _get(url));
    final results = j is Map && j['results'] is List ? j['results'] as List : const [];
    return [
      for (final r in results)
        if (r is Map && '${r['feedUrl'] ?? ''}'.startsWith('http'))
          Show(
            name: '${r['collectionName'] ?? r['trackName'] ?? 'Podcast'}',
            by: '${r['artistName'] ?? ''}',
            art: '${r['artworkUrl600'] ?? r['artworkUrl100'] ?? ''}',
            feed: '${r['feedUrl']}',
            apple: '${r['collectionId'] ?? ''}',
            genre: '${r['primaryGenreName'] ?? ''}',
          ),
    ];
  }

  /// What's listened to most in a country right now, in one of Apple's categories or all of them. Kept
  /// for six hours: the charts move slowly.
  static Future<List<Show>> charts(String country, {String genre = '', int limit = 30}) async {
    final cc = (country.isEmpty ? 'us' : country).toLowerCase().substring(0, 2);
    final key = '$cc/$genre';
    final hit = _charts[key];
    if (hit != null && DateTime.now().difference(hit.$1) < const Duration(hours: 6)) return hit.$2;
    final part = genre.isEmpty ? '' : '/genre=$genre';
    final shows = readCharts(await _get(Uri.parse('https://itunes.apple.com/$cc/rss/toppodcasts/limit=$limit$part/json')));
    _charts[key] = (DateTime.now(), shows);
    return shows;
  }

  /// The charts asked again the next time (a pull on the Podcasts tab).
  static void forgetCharts() => _charts.clear();

  /// Apple's chart answer read: each show with its directory id (the feed comes later, see [feedOf]).
  static List<Show> readCharts(String json) {
    final j = jsonDecode(json);
    final feed = j is Map ? j['feed'] : null;
    var entries = feed is Map ? feed['entry'] : null;
    if (entries is Map) entries = [entries]; // one show comes on its own, not in a list
    String label(Object? v) => v is Map ? '${v['label'] ?? ''}' : '';
    final out = <Show>[];
    for (final e in entries is List ? entries : const []) {
      if (e is! Map) continue;
      final pics = e['im:image'];
      final art = pics is List && pics.isNotEmpty ? label(pics.last) : '';
      final id = e['id'] is Map && (e['id'] as Map)['attributes'] is Map ? '${((e['id'] as Map)['attributes'] as Map)['im:id'] ?? ''}' : '';
      final cat = e['category'] is Map && (e['category'] as Map)['attributes'] is Map
          ? '${((e['category'] as Map)['attributes'] as Map)['label'] ?? ''}'
          : '';
      if (id.isEmpty) continue;
      out.add(Show(name: label(e['im:name']).ifEmpty('Podcast'), by: label(e['im:artist']), art: bigger(art), apple: id, genre: cat));
    }
    return out;
  }

  /// Apple's pictures come in any size: "100x100bb.png" asked for as "600x600bb.jpg".
  static String bigger(String art, [int size = 600]) =>
      art.replaceFirst(RegExp(r'/\d+x\d+bb(?:-\d+)?\.(?:png|jpg|webp)$'), '/${size}x${size}bb.jpg');

  /// A show's feed: the one it came with, or asked from the directory by its id.
  static Future<String> feedOf(Show show) async {
    if (show.feed.isNotEmpty) return show.feed;
    if (show.apple.isEmpty) return '';
    final known = _feedsOf[show.apple];
    if (known != null) return known;
    final j = jsonDecode(await _get(Uri.https('itunes.apple.com', '/lookup', {'id': show.apple, 'entity': 'podcast'})));
    final results = j is Map && j['results'] is List ? j['results'] as List : const [];
    final feed = results.whereType<Map>().map((r) => '${r['feedUrl'] ?? ''}').firstWhere((f) => f.startsWith('http'), orElse: () => '');
    return _feedsOf[show.apple] = feed;
  }

  /// The feed of a show known only by its name (a tape made before feeds were kept on it): the
  /// directory's show with exactly that name.
  static Future<String> findFeed(String name) async {
    final want = folded(name);
    if (want.isEmpty) return '';
    for (final s in (await search(name)).take(10)) {
      if (folded(s.name) == want) return s.feed;
    }
    return '';
  }

  /// A feed read now.
  static Future<Feed> load(String feed) async => parse(await _get(Uri.parse(feed)), feed: feed);

  /// A feed's name and its newest episodes, as songs that play from their links (the way adding one
  /// as a tape has always read it).
  static (String, List<Track>) read(String xml) {
    final f = parse(xml);
    return (f.show.name, f.episodes.take(keep).toList());
  }

  /// Reads an RSS feed's text: the show (name, maker, picture, what it's about) and each episode with a
  /// sound file, newest first, with the day it came out and what it's about.
  static Feed parse(String xml, {String feed = ''}) {
    final start = xml.indexOf('<item');
    final head = start < 0 ? xml : xml.substring(0, start);
    final name = _text(_tag(head, 'title')).ifEmpty('Podcast');
    final art = _attr(head, 'itunes:image', 'href').ifEmpty(_text(_tag(_tag(head, 'image'), 'url')));
    final show = Show(
      name: name,
      by: _text(_tag(head, 'itunes:author')),
      art: art,
      feed: feed,
      genre: _attr(head, 'itunes:category', 'text'),
      about: _short(_text(_tag(head, 'description')).ifEmpty(_text(_tag(head, 'itunes:summary'))), 1200),
    );
    final out = <Track>[];
    for (final m in RegExp(r'<item[\s>](.*?)</item>', dotAll: true).allMatches(xml)) {
      final item = m.group(1)!;
      final url = _attr(item, 'enclosure', 'url');
      if (!url.startsWith('http')) continue;
      final about = _text(_tag(item, 'content:encoded')).ifEmpty(_text(_tag(item, 'description')));
      out.add(Track(
        src: 'pod',
        ref: _entities(url),
        title: _text(_tag(item, 'title')).ifEmpty('Episode'),
        artist: name,
        art: _attr(item, 'itunes:image', 'href').ifEmpty(art),
        dur: _seconds(_text(_tag(item, 'itunes:duration'))),
        extra: {
          if (feed.isNotEmpty) 'feed': feed,
          'date': _date(_text(_tag(item, 'pubDate'))),
          if (about.isNotEmpty) 'about': _short(about, 600),
        },
      ));
    }
    if (out.isEmpty) throw const PodcastTrouble('That feed has no episodes to play.');
    return Feed(show, newestFirst(out));
  }

  /// Episodes newest first; ones from the same moment (or without a day) keep their order.
  static List<Track> newestFirst(List<Track> eps) {
    final order = [for (var k = 0; k < eps.length; k++) k]
      ..sort((a, b) {
        final byDay = dateOf(eps[b]).compareTo(dateOf(eps[a]));
        return byDay != 0 ? byDay : a.compareTo(b);
      });
    return [for (final k in order) eps[k]];
  }

  /// When an episode came out, in unix seconds (0 when its feed doesn't say).
  static int dateOf(Track t) => (t.extra['date'] as num?)?.toInt() ?? 0;

  static String aboutOf(Track t) => '${t.extra['about'] ?? ''}';

  static String feedIn(Iterable<Track> eps) =>
      eps.map((t) => '${t.extra['feed'] ?? ''}').firstWhere((f) => f.isNotEmpty, orElse: () => '');

  /// Episodes the way a tape keeps them: without what they're about (the feed has that), the newest
  /// [keep].
  static List<Track> forTape(Iterable<Track> eps) => [
        for (final t in eps.take(keep))
          Track(src: t.src, ref: t.ref, title: t.title, artist: t.artist, art: t.art, dur: t.dur, extra: {
            for (final e in t.extra.entries)
              if (e.key != 'about') e.key: e.value,
          }),
      ];

  /// A show's tape brought up to date with its feed: new episodes on top, newest first, the ones it
  /// had after them, [keep] in all. Also how many are new.
  static (List<Track>, int) merged(List<Track> have, List<Track> fresh) {
    final known = {for (final t in have) t.ref};
    final news = [
      for (final t in fresh)
        if (!known.contains(t.ref)) t,
    ];
    if (news.isEmpty) return (have, 0);
    final feed = feedIn(fresh);
    final kept = [
      for (final t in have)
        t.extra['feed'] != null || feed.isEmpty
            ? t
            : Track(src: t.src, ref: t.ref, title: t.title, artist: t.artist, art: t.art, dur: t.dur, extra: {...t.extra, 'feed': feed}),
    ];
    final both = newestFirst([...forTape(news), ...kept]);
    return (both.take(keep).toList(), news.length);
  }

  // ------------------------------------------------------------ the shows you follow

  static bool follows(Library lib, Show show) => lib.tapes.containsKey(show.tapeName);

  /// The shows you follow, as their tapes.
  static List<Tape> followed(Library lib) => [
        for (final t in lib.tapes.values)
          if (t.group == 'Podcast') t,
      ];

  /// Follows a show: its tape, with its newest episodes.
  static Tape follow(Library lib, Feed feed) {
    final have = lib.tapes[feed.show.tapeName];
    if (have != null) {
      final (songs, _) = merged(have.songs, feed.episodes);
      lib.setSongs(have, songs);
      return have;
    }
    return lib.newTape(feed.show.tapeName, songs: forTape(feed.episodes));
  }

  static void unfollow(Library lib, Tape tape) => lib.deleteTape(tape);

  /// Brings the followed shows up to date (each at most every [every]; [force] asks them all now).
  /// A feed that says nothing changed costs one small answer. Gives how many episodes are new.
  static Future<int> refresh(Library lib, {bool force = false, Duration every = const Duration(hours: 2)}) async {
    await FeedMarks.the.load();
    var news = 0;
    for (final tape in followed(lib)) {
      var feed = feedIn(tape.songs);
      try {
        if (feed.isEmpty) feed = await findFeed(tape.shownName);
        if (feed.isEmpty || (!force && !FeedMarks.the.due(feed, every))) continue;
        final xml = await FeedMarks.the.fetch(feed);
        if (xml == null) continue; // nothing new
        final (songs, count) = merged(tape.songs, parse(xml, feed: feed).episodes);
        if (count > 0 && lib.tapes[tape.name] == tape) {
          lib.setSongs(tape, songs);
          news += count;
        }
      } on Object {
        continue; // that one another time
      }
    }
    return news;
  }

  // ------------------------------------------------------------ reading

  static Future<String> _get(Uri url) async {
    final http.Response res;
    try {
      res = await client.get(url, headers: _agent).timeout(const Duration(seconds: 20));
    } on Object {
      throw const PodcastTrouble("Couldn't reach it. Check the internet connection.");
    }
    if (res.statusCode != 200) throw PodcastTrouble("It didn't answer (error ${res.statusCode}). Check the link.");
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  /// What's inside the first `<tag>...</tag>` (empty when there's none).
  static String _tag(String xml, String tag) {
    final m = RegExp('<$tag(?:\\s[^>]*)?>(.*?)</$tag>', dotAll: true).firstMatch(xml);
    return m?.group(1) ?? '';
  }

  /// An attribute of the first `<tag ...>`.
  static String _attr(String xml, String tag, String attr) {
    final m = RegExp('<$tag\\s[^>]*?$attr\\s*=\\s*["\']([^"\']*)["\']', dotAll: true).firstMatch(xml);
    return _entities(m?.group(1) ?? '');
  }

  /// A tag's text: CDATA unwrapped, line breaks kept from <br> and </p>, other tags dropped, entities
  /// read.
  static String _text(String inner) {
    var s = inner.trim();
    final cdata = RegExp(r'^<!\[CDATA\[(.*)\]\]>$', dotAll: true).firstMatch(s);
    if (cdata != null) s = cdata.group(1)!;
    s = _entities(s); // (some feeds escape their HTML once more)
    s = s.replaceAll(RegExp(r'<\s*(br|/p|/li|/div)\s*/?>', caseSensitive: false), '\n').replaceAll(RegExp(r'<[^>]+>'), '');
    final lines = [for (final l in _entities(s).split('\n')) l.replaceAll(RegExp(r'\s+'), ' ').trim()];
    return lines.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  static String _short(String s, int most) {
    if (s.length <= most) return s;
    final cut = s.substring(0, most);
    final space = cut.lastIndexOf(' ');
    return '${space > most * 0.6 ? cut.substring(0, space) : cut}…';
  }

  static String _entities(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m.group(1)!)))
      .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)))
      .replaceAll('&amp;', '&');

  /// "1:02:03", "62:03" or "3723" as seconds.
  static int _seconds(String v) {
    var total = 0;
    for (final part in v.split(':')) {
      final n = int.tryParse(part.trim().split('.').first);
      if (n == null) return 0;
      total = total * 60 + n;
    }
    return total;
  }

  static const _months = {
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, //
    'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
  };

  /// An RSS date ("Tue, 18 Nov 2026 05:00:00 GMT", "... -0500") in unix seconds; 0 when it can't be read.
  static int _date(String v) {
    final m = RegExp(r'(\d{1,2})\s+([A-Za-z]{3})[a-z]*\s+(\d{4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([+-]\d{4}|[A-Z]{1,4})?')
        .firstMatch(v);
    if (m == null) return 0;
    final month = _months[m.group(2)!.toLowerCase()];
    if (month == null) return 0;
    final at = DateTime.utc(int.parse(m.group(3)!), month, int.parse(m.group(1)!), int.parse(m.group(4)!),
        int.parse(m.group(5)!), int.parse(m.group(6) ?? '0'));
    final zone = m.group(7) ?? 'GMT';
    var shift = 0;
    if (zone.startsWith('+') || zone.startsWith('-')) {
      final mins = int.parse(zone.substring(1, 3)) * 60 + int.parse(zone.substring(3, 5));
      shift = zone.startsWith('+') ? mins : -mins;
    } else {
      shift = const {'EST': -300, 'EDT': -240, 'CST': -360, 'CDT': -300, 'MST': -420, 'MDT': -360, 'PST': -480, 'PDT': -420}[zone] ?? 0;
    }
    return at.subtract(Duration(minutes: shift)).millisecondsSinceEpoch ~/ 1000;
  }
}

/// When each feed was last read, and what it answered then (its ETag and Last-Modified), so a feed that
/// has nothing new costs one small answer instead of the whole list.
class FeedMarks {
  FeedMarks._();

  static final the = FeedMarks._();

  final _seen = <String, Map<String, Object?>>{};
  late final _keep = LaterSave('podcast_feeds.json', () => _seen);
  Future<void>? _loading;

  Future<void> load() => _loading ??= () async {
        final raw = await Store.the.read('podcast_feeds.json');
        if (raw is Map) {
          for (final e in raw.entries) {
            if (e.value is Map) _seen['${e.key}'] = Map<String, Object?>.from(e.value as Map);
          }
        }
      }();

  bool due(String feed, Duration every) {
    final at = (_seen[feed]?['at'] as num?)?.toInt() ?? 0;
    return DateTime.now().millisecondsSinceEpoch - at >= every.inMilliseconds;
  }

  /// The feed's text, or null when it says nothing changed since the last time.
  Future<String?> fetch(String feed) async {
    final was = _seen[feed] ?? const {};
    final res = await Podcasts.client.get(Uri.parse(feed), headers: {
      ...Podcasts._agent,
      if ('${was['etag'] ?? ''}'.isNotEmpty) 'If-None-Match': '${was['etag']}',
      if ('${was['modified'] ?? ''}'.isNotEmpty) 'If-Modified-Since': '${was['modified']}',
    }).timeout(const Duration(seconds: 20));
    final now = DateTime.now().millisecondsSinceEpoch;
    if (res.statusCode == 304) {
      _seen[feed] = {...was, 'at': now};
      _keep.soon();
      return null;
    }
    if (res.statusCode != 200) throw PodcastTrouble('error ${res.statusCode}');
    _seen[feed] = {'at': now, 'etag': res.headers['etag'] ?? '', 'modified': res.headers['last-modified'] ?? ''};
    while (_seen.length > 300) {
      _seen.remove(_seen.keys.first);
    }
    _keep.soon();
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }
}

/// Where you stopped in each episode, and the ones you heard to the end; written a little after a
/// change, not on every tick of the player.
class Places extends ChangeNotifier {
  Places._();

  static final the = Places._();
  static const _most = 600;

  final _data = <String, List<num>>{}; // link -> [seconds in, heard to the end (1/0), unix seconds]
  late final _keep = LaterSave('podcast_places.json', () => _data, delay: const Duration(seconds: 5));

  Future<void> load() async {
    final raw = await Store.the.read('podcast_places.json');
    if (raw is! Map) return;
    for (final e in raw.entries) {
      final v = e.value;
      if (v is List && v.length >= 3 && v.every((x) => x is num)) _data['${e.key}'] = v.cast<num>();
    }
  }

  /// (seconds in, heard to the end).
  (double, bool) of(String ref) {
    final v = _data[ref];
    return v == null ? (0, false) : (v[0].toDouble(), v[1] != 0);
  }

  bool heard(String ref) => of(ref).$2;

  /// Started and not finished.
  bool started(String ref) {
    final (at, done) = of(ref);
    return at > 0 && !done;
  }

  /// The player is [at] seconds into an episode [dur] seconds long; near its end it counts as heard.
  /// The first seconds count for nothing (an episode that just started, or one about to jump on).
  void put(String ref, double at, int dur) {
    if (at < 5) return;
    final done = dur > 0 && (at >= dur * 0.95 || dur - at < 30);
    _data.remove(ref); // (the last one touched goes last, see going)
    _data[ref] = [if (done) 0 else (at * 10).round() / 10, if (done) 1 else 0, DateTime.now().millisecondsSinceEpoch ~/ 1000];
    _changed();
  }

  void mark(String ref, {required bool heard}) {
    _data.remove(ref);
    if (heard) _data[ref] = [0, 1, DateTime.now().millisecondsSinceEpoch ~/ 1000];
    _changed();
  }

  /// Where an episode starts: where you stopped, a few seconds back to pick the thread up again; from
  /// the top when that was right at the start or the end, or when it was heard.
  Duration resumeAt(Track t) {
    final (at, done) = of(t.ref);
    if (done || at < 15 || (t.dur > 0 && at > t.dur - 20)) return Duration.zero;
    return Duration(milliseconds: ((at - 3) * 1000).round());
  }

  /// Episodes started and not finished, the last one listened to first (within the same second, the
  /// one touched last).
  List<String> going() {
    final rows = [
      for (final e in _data.entries.toList().reversed)
        if (e.value[1] == 0 && e.value[0] > 0) e,
    ];
    final order = [for (var k = 0; k < rows.length; k++) k]
      ..sort((a, b) {
        final byTime = rows[b].value[2].compareTo(rows[a].value[2]);
        return byTime != 0 ? byTime : a.compareTo(b);
      });
    return [for (final k in order) rows[k].key];
  }

  void _changed() {
    if (_data.length > _most) {
      final old = _data.entries.toList()..sort((a, b) => a.value[2].compareTo(b.value[2]));
      for (final e in old.take(_data.length - _most)) {
        _data.remove(e.key);
      }
    }
    _keep.soon();
    notifyListeners();
  }

  Future<void> flush() => _keep.now();
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// An episode's day the way podcast apps say it: Today, Yesterday, 3 days ago, 12 Nov, 12 Nov 2024.
String episodeDay(int unix, {DateTime? now}) {
  if (unix <= 0) return '';
  final n = now ?? DateTime.now();
  final d = DateTime.fromMillisecondsSinceEpoch(unix * 1000);
  final days = DateTime(n.year, n.month, n.day).difference(DateTime(d.year, d.month, d.day)).inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return '$days days ago';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${d.day} ${months[d.month - 1]}${d.year == n.year ? '' : ' ${d.year}'}';
}

/// "54 min", "1 h 12 min".
String episodeLength(int secs) {
  if (secs <= 0) return '';
  final mins = (secs / 60).round();
  if (mins < 60) return '$mins min';
  return mins % 60 == 0 ? '${mins ~/ 60} h' : '${mins ~/ 60} h ${mins % 60} min';
}

/// Waits, then brings the followed shows up to date once (at the start, when nothing else is busy).
void refreshPodcastsSoon(Library lib) {
  Timer(const Duration(seconds: 25), () => Podcasts.refresh(lib).ignore());
}
