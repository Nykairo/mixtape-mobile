/// Songs for you: Quick picks and Discover on Home, what Samples offers, radios from a whole tape and what
/// plays when the queue runs out. taste.dart does the sums, YouTube Music's radios are where songs come from.
library;

import 'dart:math';

import 'app.dart';
import 'model.dart';
import 'music.dart';
import 'taste.dart';

class Recommend {
  static final skips = Skips();

  /// What you like, as of now.
  static Taste taste() {
    final lib = App.library;
    return Taste(
      plays: [for (final p in App.history.plays.reversed.take(5000)) (p.track, p.at)],
      liked: lib.liked,
      tapes: [
        for (final t in lib.shownTapes)
          if (t.group == null) t.songs,
      ],
      skips: skips,
      hidden: lib.hidden.keys.toSet(),
    );
  }

  /// The radios of several songs at the same time, without the ones that didn't answer. When none did,
  /// that's an error.
  static Future<List<(Seed, List<Track>)>> radios(List<Seed> seeds) async {
    Object? wrong;
    final got = await Future.wait([
      for (final s in seeds)
        Music.next(s.$1.ref).then((n) => (s, n.songs), onError: (Object e) {
          wrong = e;
          return (s, const <Track>[]);
        }),
    ]);
    final good = [
      for (final r in got)
        if (r.$2.isNotEmpty) r,
    ];
    final e = wrong;
    if (good.isEmpty && e != null) throw e;
    return good;
  }

  /// Quick picks, and songs new to you, from the same radios.
  static Future<(List<Pick>, List<Pick>)> home({bool again = false}) async {
    final mine = taste();
    final now = DateTime.now();
    final rng = again ? Random() : Random(now.month * 1000 + now.day * 24 + now.hour);
    final got = await radios(mine.seeds(5, rng));
    final charts = await Music.charts();
    final lately = {for (final t in App.library.recent.take(12)) t.id};
    return (
      mine.rank(got, 20, rng, skip: lately, charts: charts),
      mine.rank(got, 30, rng, fresh: true, charts: charts),
    );
  }

  /// Songs for Samples: new to you, each by somebody else, with a hit of the day after every fifth.
  static Future<List<Track>> samples(Set<String> seen) async {
    final mine = taste();
    final rng = Random();
    final charts = await Music.charts();
    final fits = [
      for (final (t, _) in mine.rank(await radios(mine.seeds(4, rng)), 40, rng,
          skip: seen, fresh: true, perArtist: 1, charts: charts))
        if (t.dur >= 60 && t.dur <= 600) t,
    ];
    final hits = [
      for (final t in charts)
        if (!seen.contains(t.id) && !mine.knows(t.id) && !mine.hidden.contains(t.id) && t.dur >= 60 && t.dur <= 600) t,
    ]..shuffle(rng);
    if (fits.isEmpty) return hits;
    final out = <Track>[];
    for (final (k, t) in fits.take(16).indexed) {
      out.add(t);
      if (k % 5 == 4 && hits.isNotEmpty) out.add(hits.removeLast());
    }
    return out;
  }

  /// A radio from a whole list. It starts from up to eight songs by different artists on it, so it sounds
  /// like all of the list, and it keeps to the list when more songs are needed ([more]).
  static Future<bool> playRadio(String title, List<Track> songs) async {
    final mine = taste();
    final rng = Random();
    final got = await radios(corners(songs, 8, rng));
    final picks = mine.rank(got, 40, rng, skip: {for (final t in songs) t.id}, charts: await Music.charts());
    if (picks.isEmpty) return false;
    final from = ([...songs]..shuffle(rng)).take(60).toList();
    await App.audio.playSongs([for (final (t, _) in picks) t], from: '$title radio', radioFrom: from);
    return true;
  }

  /// The queue runs out: songs like the ones it grew from, and a little like the last two you let play.
  static Future<List<Track>> more(List<Track> queue, List<Track> radioFrom) async {
    final mine = taste();
    final rng = Random();
    final kept = [
      for (final t in queue.reversed.take(6))
        if (t.src == 'yt' && !mine.skips.containsKey(t.id)) t,
    ].take(2).toList();
    final last = kept.isEmpty ? queue.reversed.where((t) => t.src == 'yt').take(1) : kept;
    final near = {for (final t in last) t.id};
    final seeds = <Seed>[
      for (final (k, t) in last.indexed) (t, 0.8 - 0.2 * k),
      ...corners(radioFrom.where((t) => !near.contains(t.id)), 3, rng),
    ];
    final picks = mine.rank(await radios(seeds), 12, rng, skip: {for (final t in queue) t.id}, charts: await Music.charts());
    return [for (final (t, _) in picks) t];
  }
}
