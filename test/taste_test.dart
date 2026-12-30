import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixtape/model.dart';
import 'package:mixtape/taste.dart';

const day = 86400;
const now = 1798600000;

Track song(String genre, int artist, int k) =>
    Track(src: 'yt', ref: '$genre-$artist-$k', title: '$genre song $artist.$k', artist: '$genre artist $artist', dur: 200);

String genreOf(Track t) => t.ref.split('-').first;

void main() {
  final world = {
    for (final g in ['metal', 'house', 'folk', 'rap', 'jazz', 'pop'])
      g: [
        for (var a = 0; a < 12; a++)
          for (var k = 0; k < 10; k++) song(g, a, k),
      ],
  };
  final charts = world['pop']!.take(80);

  /// Like the real thing: mostly the seed's kind of music, its own artist often, and hits that fit nobody.
  List<Track> radio(Track seed, Random rng) {
    final own = world[genreOf(seed)]!;
    return ([
      ...(own.where((t) => t.artist == seed.artist).toList()..shuffle(rng)).take(5),
      ...([...own]..shuffle(rng)).take(13),
      ...([...world['pop']!]..shuffle(rng)).take(7),
    ]..shuffle(rng))
        .toSet()
        .toList();
  }

  final rng = Random(4);
  final plays = [
    for (var d = 0; d < 90; d++) ...[
      for (var n = 0; n < 6; n++) (world[d < 40 ? 'metal' : 'folk']![rng.nextInt(40)], now - d * day),
      if (d % 3 == 0) (world['house']![rng.nextInt(30)], now - d * day),
    ],
  ];
  final liked = [...world['metal']!.take(8), ...world['house']!.take(5), ...world['folk']!.take(4)];
  Taste taste({Skips? skips, Set<String> hidden = const {}}) =>
      Taste(plays: plays, liked: liked, tapes: const [], skips: skips, hidden: hidden, now: now);

  test('Seeds follow the taste, each by another artist', () {
    final mine = taste();
    final count = <String, int>{};
    for (var s = 0; s < 200; s++) {
      final seeds = mine.seeds(5, Random(s));
      expect({for (final (t, _) in seeds) whoOf(t)}, hasLength(5));
      for (final (t, _) in seeds) {
        count[genreOf(t)] = (count[genreOf(t)] ?? 0) + 1;
      }
    }
    expect(count.keys.toSet(), {'metal', 'house', 'folk'});
    expect(count['metal']!, greaterThan(count['house']!));
  });

  test('Most of what is picked fits, no artist fills the list, and it stays the same all day', () {
    final mine = taste();
    var fits = 0;
    for (var s = 0; s < 60; s++) {
      final r = Random(s);
      final got = [for (final seed in mine.seeds(5, r)) (seed, radio(seed.$1, r))];
      final picks = mine.rank(got, 20, r, charts: charts);
      expect(picks, hasLength(20));
      fits += picks.where((p) => genreOf(p.$1) != 'pop').length;
      final by = <String, int>{};
      for (final (k, (t, _)) in picks.indexed) {
        by[t.artist] = (by[t.artist] ?? 0) + 1;
        if (k > 0) expect(t.artist, isNot(picks[k - 1].$1.artist));
      }
      expect(by.values.reduce(max), lessThanOrEqualTo(2));
      expect(mine.rank(got, 20, r, fresh: true).any((p) => mine.knows(p.$1.id)), isFalse);
    }
    expect(fits / (60 * 20), greaterThan(0.78));

    final got = [for (final seed in mine.seeds(5, Random(1))) (seed, radio(seed.$1, Random(1)))];
    List<String> on(int day) => [for (final (t, _) in mine.rank(got, 20, Random(day))) t.id];
    expect(on(30), on(30));
    expect(on(30), isNot(on(31)));
    expect(reason(mine.rank(got, 20, Random(30))), startsWith('Because you listen to '));
  });

  test('Skipped songs sink, hidden ones stay away, and hearing a song to the end makes up for a skip', () {
    final seeds = taste().seeds(5, Random(2));
    final got = [for (final seed in seeds) (seed, radio(seed.$1, Random(2)))];
    List<String> ranked(Taste t) => [for (final (x, _) in t.rank(got, 40, Random(3))) x.id];
    final before = ranked(taste());
    final bad = taste().rank(got, 1, Random(3)).single.$1;
    final skips = Skips()
      ..heard(bad, 8, at: now)
      ..heard(bad, 5, at: now);
    expect(before.indexOf(bad.id), 0);
    final after = ranked(taste(skips: skips)).indexOf(bad.id);
    expect(after == -1 || after > 5, isTrue);
    expect(ranked(taste(hidden: {bad.id})), isNot(contains(bad.id)));

    skips.heard(liked.first, 100, at: now);
    expect(skips.rows.containsKey(liked.first.id), isFalse, reason: 'left halfway is no skip');
    skips
      ..heard(bad, 190, at: now)
      ..heard(bad, 190, at: now);
    expect(skips.rows.containsKey(bad.id), isFalse);
    skips.heard(const Track(src: 'pod', ref: 'https://x', title: 'Episode', dur: 3000), 4, at: now);
    expect(skips.rows.keys.where((k) => k.startsWith('pod')), isEmpty);
  });

  test("A list's radio starts from all of the list", () {
    final tape = [...world['metal']!.take(30), ...world['jazz']!.take(20), ...world['rap']!.take(2)];
    final seen = <String>{};
    for (var s = 0; s < 100; s++) {
      final c = corners(tape, 5, Random(s));
      expect(c, hasLength(5));
      seen.addAll([for (final (t, _) in c) genreOf(t)]);
    }
    expect(seen, {'metal', 'jazz', 'rap'});
    expect(corners(world['rap']!.take(4), 5, Random(1)), hasLength(4));
    expect(corners(const [], 5, Random(1)), isEmpty);
    expect(Taste(plays: const [], liked: const [], tapes: const []).seeds(4, Random(1)), isEmpty);
  });
}
