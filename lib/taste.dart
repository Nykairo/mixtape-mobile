/// What you like, worked out on this phone, and how songs are picked by it. The same sums as on the
/// computer (its taste.py).
///
/// Three things go in: what you play (recent plays count more, and plays around this hour of the day a bit
/// more still), what you liked or put on a tape, and what you skipped early. Out come the songs a
/// recommendation starts from (seeds) and the order of what YouTube Music's radios answer: a song that
/// turns up in the radios of several of your songs beats one that only follows one of them, and no artist
/// fills the list.
library;

import 'dart:async';
import 'dart:math';

import 'jsonwalk.dart' show folded;
import 'model.dart';
import 'store.dart';
import 'yt_words.dart';

/// The artist a song counts for: the first one named. Asked thousands of times for the same few hundred
/// names, so the answers are kept.
String whoOf(Track t) {
  final names = t.extra['artists'];
  final line = names is List && names.isNotEmpty ? '${names.first}' : t.artist;
  if (_names.length > 5000) _names.clear();
  return _names[line] ??= () {
    final a = names is List ? line : line.split(_between).first;
    return looksLikeCount(a) ? '' : folded(a);
  }();
}

final _names = <String, String>{};
final _between = RegExp(', | & ');

int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

/// Songs left early, by song and by artist ('@' in front). A skip fades with time, and hearing the song to
/// the end takes one back.
class Skips {
  Skips([Map<String, (double, int)>? rows]) : rows = rows ?? {};

  static const _file = 'skips.json';
  static const _life = 60 * 86400;
  static const _most = 500;

  /// Leaving a song within this many seconds is a skip.
  static const early = 40;

  final Map<String, (double, int)> rows;
  late final _save = LaterSave(_file, () => {for (final e in rows.entries) e.key: [e.value.$1, e.value.$2]},
      delay: const Duration(seconds: 5));

  Future<void> load() async {
    final j = await Store.the.read(_file);
    if (j is! Map) return;
    j.forEach((k, v) {
      if (v is List && v.length == 2 && v[0] is num && v[1] is num) {
        rows['$k'] = ((v[0] as num).toDouble(), (v[1] as num).toInt());
      }
    });
  }

  double of(String key, int now) {
    final row = rows[key];
    return row == null ? 0 : row.$1 * pow(0.5, max(0, now - row.$2) / _life);
  }

  /// A song stopped after it was heard for [seconds].
  void heard(Track t, int seconds, {int? at}) {
    if (t.src == 'pod' || t.fromPhone) return;
    final now = at ?? _now();
    final who = whoOf(t);
    if (seconds < (t.dur > 0 ? min(early, t.dur * 0.3) : early)) {
      _add(t.id, 1, now);
      if (who.isNotEmpty) _add('@$who', 0.4, now);
    } else if (t.dur > 0 && seconds > t.dur * 0.8) {
      if (rows.containsKey(t.id)) _add(t.id, -1, now);
      if (rows.containsKey('@$who')) _add('@$who', -0.4, now);
    } else {
      return;
    }
    while (rows.length > _most) {
      rows.remove(rows.keys.first); // the one that changed longest ago
    }
    _save.soon();
  }

  void _add(String key, double by, int now) {
    final n = of(key, now) + by;
    rows.remove(key);
    if (n > 0.05) rows[key] = (n, now);
  }

  Future<void> flush() => _save.now();
}

/// A song a recommendation starts from, and how much it counts.
typedef Seed = (Track, double);

/// A song picked, and the song it was picked for.
typedef Pick = (Track, Track);

class Taste {
  /// [plays] are songs with when they played (unix seconds).
  Taste({
    required Iterable<(Track, int)> plays,
    required Iterable<Track> liked,
    required Iterable<Iterable<Track>> tapes,
    Skips? skips,
    this.hidden = const {},
    int? now,
  }) : now = now ?? _now() {
    final hour = DateTime.fromMillisecondsSinceEpoch(this.now * 1000).hour;
    for (final (t, at) in plays) {
      var w = pow(0.5, max(0, this.now - at) / _halfLife).toDouble();
      final apart = (DateTime.fromMillisecondsSinceEpoch(at * 1000).hour - hour).abs();
      if (min(apart, 24 - apart) <= 2) w *= 1.5;
      _add(t, w);
      last[t.id] = max(at, last[t.id] ?? 0);
    }
    for (final t in liked) {
      _liked.add(t.id);
      _add(t, 1.5);
    }
    for (final tape in tapes) {
      for (final t in tape) {
        _add(t, 0.5);
      }
    }
    if (skips != null) {
      for (final key in skips.rows.keys) {
        final n = this.skips[key] = skips.of(key, this.now);
        final song = songs[key];
        final artist = key.startsWith('@') ? artists[key.substring(1)] : null;
        if (song != null) songs[key] = song * pow(0.5, n);
        if (artist != null) artists[key.substring(1)] = artist * pow(0.7, n);
      }
    }
    _top = artists.values.fold(0, max);
  }

  static const _halfLife = 40 * 86400; // a play this old counts half

  final int now;
  final Set<String> hidden;
  final songs = <String, double>{};
  final artists = <String, double>{};
  final tracks = <String, Track>{};
  final last = <String, int>{};
  final skips = <String, double>{};
  final _liked = <String>{};
  double _top = 0;

  void _add(Track t, double w) {
    if (t.src == 'pod' || t.fromPhone) return;
    final who = whoOf(t);
    tracks[t.id] = t;
    songs[t.id] = (songs[t.id] ?? 0) + w;
    if (who.isNotEmpty) artists[who] = (artists[who] ?? 0) + w;
  }

  bool get isEmpty => songs.isEmpty;

  bool knows(String id) => songs.containsKey(id);

  /// 0 to 1: how much an artist is one of yours. A favorite played daily doesn't drown the rest.
  double closeness(String artist) => _top > 0 ? sqrt((artists[artist] ?? 0) / _top) : 0;

  /// Songs to start from: drawn by how much they're liked, one per artist, so every draw covers more than
  /// one corner of your taste. [old] of them are favorites that haven't played for a month.
  List<Seed> seeds(int n, Random rng, {int old = 1}) {
    final rows = [
      for (final e in songs.entries)
        if (e.value > 0 && tracks[e.key]!.src == 'yt' && !hidden.contains(e.key)) e,
    ];
    final month = now - 30 * 86400;
    final rested = [
      for (final e in rows)
        if ((last[e.key] ?? 0) < month && (_liked.contains(e.key) || e.value >= 1)) e,
    ];
    final out = <Seed>[];
    final used = <String>{};
    void draw(List<MapEntry<String, double>> pool, int k) {
      for (final e in _drawn(pool, (e) => pow(e.value, 0.75).toDouble(), rng)) {
        if (k <= 0) return;
        final t = tracks[e.key]!;
        final who = whoOf(t);
        if (!used.add(who.isEmpty ? t.id : who)) continue;
        out.add((t, sqrt(e.value)));
        k--;
      }
    }

    draw(rows, n - min(old, rested.length));
    draw(rested, n - out.length);
    return out;
  }

  /// The best of several radios, each with the seed it grew from. [fresh] leaves out every song you know;
  /// otherwise a known one just ranks lower. [charts] is what's big for everybody: radios mix those hits
  /// into everything, so being in several says nothing about you.
  List<Pick> rank(List<(Seed, List<Track>)> radios, int want, Random rng,
      {Set<String> skip = const {}, bool fresh = false, int perArtist = 2, Iterable<Track> charts = const []}) {
    final out = {...skip, ...hidden, for (final ((t, _), _) in radios) t.id};
    final big = {for (final t in charts) whoOf(t)}..remove('');
    final votes = <String, List<(double, Track)>>{}; // what each radio says for a song, and its seed
    final found = <String, Track>{};
    for (final ((seed, w), songs) in radios) {
      for (final (k, t) in songs.indexed) {
        if (out.contains(t.id) || (fresh && knows(t.id))) continue;
        found.putIfAbsent(t.id, () => t);
        (votes[t.id] ??= []).add((max(w, 0.2) / (10 + k), seed));
      }
    }
    final score = <String, double>{};
    final best = <String, Track>{}; // the seed that speaks for a song the loudest
    for (final MapEntry(key: id, value: t) in found.entries) {
      final said = votes[id]!..sort((a, b) => b.$1.compareTo(a.$1));
      best[id] = said.first.$2;
      final who = whoOf(t);
      final near = closeness(who);
      var s = (said.first.$1 + 0.5 * said.skip(1).fold(0.0, (sum, v) => sum + v.$1)) * (1 + 1.2 * near);
      if (big.contains(who) && near < 0.15) s *= 0.35;
      if (knows(id)) s *= now - (last[id] ?? 0) < 3 * 86400 ? 0.35 : 0.6;
      s *= pow(0.4, skips[id] ?? 0) * pow(0.75, skips['@$who'] ?? 0);
      score[id] = s * exp(_luck(rng) * 0.18); // a little luck, so two days never look the same
    }
    // the best one each time, less good the more its artist and its seed have had already
    final left = (found.keys.toList()..sort((a, b) => score[b]!.compareTo(score[a]!))).take(want * 6).toList();
    final picks = <Pick>[];
    final byArtist = <String, int>{}, bySeed = <String, int>{};
    final names = <String>{};
    while (left.isNotEmpty && picks.length < want) {
      final before = picks.isEmpty ? '' : whoOf(picks.last.$1);
      var top = 0;
      var worth = -1.0;
      for (final (k, id) in left.indexed) {
        final who = whoOf(found[id]!);
        final v = score[id]! *
            pow(0.55, byArtist[who] ?? 0) *
            pow(0.93, bySeed[best[id]!.id] ?? 0) *
            (who.isNotEmpty && who == before ? 0.3 : 1);
        if (v > worth) (top, worth) = (k, v);
      }
      final id = left.removeAt(top);
      final t = found[id]!;
      final who = whoOf(t);
      // enough of this artist, or the same song from another record
      if ((who.isNotEmpty && (byArtist[who] ?? 0) >= perArtist) || !names.add('$who/${folded(t.title)}')) continue;
      byArtist[who] = (byArtist[who] ?? 0) + 1;
      bySeed[best[id]!.id] = (bySeed[best[id]!.id] ?? 0) + 1;
      picks.add((t, best[id]!));
    }
    return picks;
  }
}

/// Seeds for a radio from a whole list: songs by as many of its artists as fit, the ones with more songs
/// on it likelier and heavier.
List<Seed> corners(Iterable<Track> songs, int n, Random rng) {
  final by = <String, List<Track>>{};
  for (final t in songs) {
    if (t.src != 'yt') continue;
    final who = whoOf(t);
    (by[who.isEmpty ? t.id : who] ??= []).add(t);
  }
  final order = _drawn(by.values.toList(), (l) => sqrt(l.length), rng);
  final out = <Seed>[for (final l in order.take(n)) (l[rng.nextInt(l.length)], sqrt(l.length))];
  if (out.length < n) {
    // a list by one or two artists: more of their songs
    final used = {for (final (t, _) in out) t.id};
    final rest = [
      for (final l in order)
        for (final t in l)
          if (!used.contains(t.id)) t,
    ]..shuffle(rng);
    out.addAll([for (final t in rest.take(n - out.length)) (t, 1.0)]);
  }
  return out;
}

/// "Because you listen to A, B and C": what a list grew from, in one line.
String reason(List<Pick> picks) {
  final names = <String>{
    for (final (_, why) in picks)
      if (why.artist.isNotEmpty) why.artist.split(_between).first,
  }.take(3).toList();
  if (names.isEmpty) return '';
  final all = names.length == 1 ? names.first : '${names.take(names.length - 1).join(', ')} and ${names.last}';
  return 'Because you listen to $all';
}

/// A weighted shuffle: the heavier, the likelier to come early.
List<T> _drawn<T>(List<T> items, double Function(T) weight, Random rng) {
  final keyed = [for (final x in items) (x, log(max(rng.nextDouble(), 1e-12)) / weight(x))]
    ..sort((a, b) => b.$2.compareTo(a.$2));
  return [for (final (x, _) in keyed) x];
}

/// A normally spread number around 0 (Box and Muller's way).
double _luck(Random rng) => sqrt(-2 * log(max(rng.nextDouble(), 1e-12))) * cos(2 * pi * rng.nextDouble());
