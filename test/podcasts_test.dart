// Podcasts on the phone: a feed read with its days and what each episode is about, Apple's charts, a
// followed show's tape brought up to date (a feed with nothing new costs one small answer), and where
// each episode was left.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mixtape/library.dart';
import 'package:mixtape/model.dart';
import 'package:mixtape/podcasts.dart';
import 'package:mixtape/store.dart';

import 'box.dart';

const feed = '''<?xml version="1.0"?><rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel>
<title><![CDATA[Tape Talk &amp; Friends]]></title><itunes:author>Rosa Lind</itunes:author>
<itunes:image href="https://example.com/show.jpg"/><itunes:category text="Music"/>
<description><![CDATA[<p>Two friends and a <b>box of tapes</b>.</p>]]></description>
<item><title>Episode 1</title><pubDate>Mon, 02 Nov 2026 06:00:00 -0500</pubDate>
<enclosure url="https://example.com/1.mp3" type="audio/mpeg"/><itunes:duration>754</itunes:duration></item>
<item><title>Episode 3: Reels</title><pubDate>Wed, 18 Nov 2026 05:30:00 GMT</pubDate>
<enclosure url="https://example.com/3.mp3?a=1&amp;b=2" type="audio/mpeg"/><itunes:duration>1:02:03</itunes:duration>
<itunes:image href="https://example.com/3.jpg"/>
<content:encoded><![CDATA[<p>We open a box of <i>reels</i>.</p><p>And play them &amp; talk.</p>]]></content:encoded></item>
<item><title>No sound here</title><pubDate>Thu, 19 Nov 2026 05:30:00 GMT</pubDate></item>
<item><title>Episode 2</title><pubDate>Tue, 10 Nov 2026 06:00:00 PST</pubDate>
<enclosure url="https://example.com/2.mp3" type="audio/mpeg"/><itunes:duration>45:10</itunes:duration>
<description>Plain words.</description></item>
</channel></rss>''';

void main() {
  setUpAll(() async {
    await Store.open(at: Directory.systemTemp.createTempSync('mixtape-podcasts'));
  });

  test('a feed: the show, and its episodes newest first with their days and what they are about', () {
    final f = Podcasts.parse(feed, feed: 'https://example.com/feed.xml');
    expect(f.show.name, 'Tape Talk & Friends');
    expect(f.show.by, 'Rosa Lind');
    expect(f.show.genre, 'Music');
    expect(f.show.about, 'Two friends and a box of tapes.');
    expect(f.episodes.map((t) => t.title), ['Episode 3: Reels', 'Episode 2', 'Episode 1'], reason: 'the one without sound is left out');
    final three = f.episodes.first;
    expect(three.ref, 'https://example.com/3.mp3?a=1&b=2');
    expect(three.dur, 3723);
    expect(three.art, 'https://example.com/3.jpg');
    expect(three.extra['feed'], 'https://example.com/feed.xml');
    expect(Podcasts.dateOf(three), DateTime.utc(2026, 11, 18, 5, 30).millisecondsSinceEpoch ~/ 1000);
    expect(Podcasts.aboutOf(three), 'We open a box of reels.\nAnd play them & talk.');
    expect(Podcasts.dateOf(f.episodes[1]), DateTime.utc(2026, 11, 10, 14).millisecondsSinceEpoch ~/ 1000, reason: 'PST is eight hours behind');
    expect(Podcasts.dateOf(f.episodes[2]), DateTime.utc(2026, 11, 2, 11).millisecondsSinceEpoch ~/ 1000);
    expect(f.episodes[2].art, 'https://example.com/show.jpg', reason: "an episode without a picture has the show's");
    final (name, eps) = Podcasts.read(feed);
    expect(name, 'Tape Talk & Friends');
    expect(eps.length, 3);
  });

  test("Apple's charts: each show with its id, its category and a bigger picture", () {
    final shows = Podcasts.readCharts('{"feed":{"entry":[{"im:name":{"label":"Small Hours"},"im:artist":{"label":"Mira"},'
        '"im:image":[{"label":"https://x.example/a/55x55bb.png"},{"label":"https://x.example/a/170x170bb.png"}],'
        '"id":{"attributes":{"im:id":"42"}},"category":{"attributes":{"label":"Fiction"}}}]}}');
    expect(shows.length, 1, reason: 'one show comes on its own, not in a list');
    expect(shows.first.name, 'Small Hours');
    expect(shows.first.apple, '42');
    expect(shows.first.genre, 'Fiction');
    expect(shows.first.art, 'https://x.example/a/600x600bb.jpg');
    expect(shows.first.feed, '', reason: 'the feed is asked for when the show opens');
  });

  test("a followed show's tape: new episodes on top, fifty at most, the feed noted on the old ones", () {
    final eps = Podcasts.parse(feed, feed: 'https://example.com/feed.xml').episodes;
    // tapes made before feeds were noted on them: just the episodes
    final bare = [
      for (final t in eps.skip(1))
        Track(src: t.src, ref: t.ref, title: t.title, artist: t.artist, art: t.art, dur: t.dur, extra: {'date': t.extra['date']}),
    ];
    final (songs, news) = Podcasts.merged(bare, eps);
    expect(news, 1);
    expect(songs.map((t) => t.title), ['Episode 3: Reels', 'Episode 2', 'Episode 1']);
    expect(songs.every((t) => t.extra['feed'] == 'https://example.com/feed.xml'), isTrue);
    expect(songs.any((t) => t.extra.containsKey('about')), isFalse);
    expect(Podcasts.merged(songs, eps).$2, 0, reason: 'nothing new the second time');

    final many = Podcasts.parse(podcastFeed('Lots', 'Someone', 'lots', count: 70), feed: 'f').episodes;
    expect(Podcasts.merged(const [], many).$1.length, Podcasts.keep);
  });

  test('where an episode was left, and when it counts as heard', () {
    final places = Places.the;
    const ref = 'https://example.com/places-1.mp3';
    places.put(ref, 3, 1800);
    expect(places.started(ref), isFalse, reason: 'the first seconds count for nothing');
    places.put(ref, 600, 1800);
    expect(places.started(ref), isTrue);
    expect(places.of(ref).$1, 600);
    places.put(ref, 1785, 1800);
    expect(places.heard(ref), isTrue, reason: 'less than half a minute left');
    expect(places.started(ref), isFalse);
    places.mark(ref, heard: false);
    expect(places.of(ref), (0.0, false));
    places.put('https://example.com/places-2.mp3', 100, 0);
    places.put(ref, 900, 1800);
    expect(places.going().take(2), [ref, 'https://example.com/places-2.mp3'], reason: 'the last one listened to first');
  });

  test('a feed that has nothing new costs one small answer, and the new episode lands on the tape', () async {
    final asked = <Map<String, String>>[];
    var etag = '"v1"';
    var body = podcastFeed('Late Night', 'Crew', 'late-night', count: 4);
    Podcasts.client = MockClient((req) async {
      asked.add(req.headers);
      if (req.headers['If-None-Match'] == etag) return http.Response('', 304);
      return http.Response(body, 200, headers: {'etag': etag});
    });
    addTearDown(() => Podcasts.client = MockClient((_) async => http.Response('', 404)));
    final lib = Library(FakeAccount());
    final start = Podcasts.parse(body, feed: 'https://feeds.example.com/late-night.xml');
    lib.newTape(start.show.tapeName, songs: Podcasts.forTape(start.episodes.skip(1)));

    expect(await Podcasts.refresh(lib, force: true), 1);
    expect(lib.tapes['Podcast: Late Night']!.songs.length, 4);
    expect(await Podcasts.refresh(lib, force: true), 0);
    expect(asked.last['If-None-Match'], '"v1"', reason: 'the second time it says what it has');
    expect(await Podcasts.refresh(lib), 0);
    expect(asked.length, 2, reason: 'not asked again within two hours');

    etag = '"v2"';
    body = podcastFeed('Late Night', 'Crew', 'late-night', count: 5);
    expect(await Podcasts.refresh(lib, force: true), 1);
    expect(lib.tapes['Podcast: Late Night']!.songs.first.title, startsWith('Ep. 5'));
  });

  test('days and lengths the way podcast apps say them', () {
    final now = DateTime(2026, 11, 20, 18);
    int at(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
    expect(episodeDay(at(DateTime(2026, 11, 20, 7)), now: now), 'Today');
    expect(episodeDay(at(DateTime(2026, 11, 19, 23)), now: now), 'Yesterday');
    expect(episodeDay(at(DateTime(2026, 11, 16, 12)), now: now), '4 days ago');
    expect(episodeDay(at(DateTime(2026, 11, 2, 12)), now: now), '2 Nov');
    expect(episodeDay(at(DateTime(2025, 12, 24, 12)), now: now), '24 Dec 2025');
    expect(episodeLength(754), '13 min');
    expect(episodeLength(3723), '1 h 2 min');
    expect(episodeLength(7200), '2 h');
  });
}
