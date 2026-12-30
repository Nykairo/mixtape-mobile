/// The Podcasts tab: the episodes you're in the middle of, the new ones from the shows you follow, the
/// shows themselves, the charts of your country by category, and a search through Apple's podcast
/// directory. A show opens into its page with every episode, where it can be followed.
library;

import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app.dart';
import '../look.dart';
import '../model.dart';
import '../podcasts.dart';
import 'bars.dart';
import 'pages.dart' show ColorTop;
import 'shell.dart';
import 'widgets.dart';

/// The country the charts are of: the phone's own.
String chartCountry() => ui.PlatformDispatcher.instance.locale.countryCode ?? 'US';

class PodcastsPage extends StatefulWidget {
  const PodcastsPage({super.key});

  @override
  State<PodcastsPage> createState() => _PodcastsPageState();
}

class _PodcastsPageState extends State<PodcastsPage> {
  final _words = TextEditingController();
  String _asked = '';
  List<Show>? _found;
  bool _searching = false;
  String _genre = '';
  List<Show>? _top;
  bool _topFailed = false;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _loadTop();
    _check();
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _loadTop() async {
    setState(() {
      _top = null;
      _topFailed = false;
    });
    final genre = _genre;
    try {
      final shows = await Podcasts.charts(chartCountry(), genre: genre);
      if (mounted && genre == _genre) setState(() => _top = shows);
    } on Object {
      if (mounted && genre == _genre) setState(() => _topFailed = true);
    }
  }

  /// The followed shows brought up to date (only those not asked within two hours, unless [force]).
  Future<void> _check({bool force = false}) async {
    if (_checking || Podcasts.followed(App.library).isEmpty) return;
    setState(() => _checking = true);
    try {
      final news = await Podcasts.refresh(App.library, force: force);
      if (mounted && news > 0) say(context, news == 1 ? 'One new episode' : '$news new episodes');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _search(String words) async {
    final w = words.trim();
    if (w.isEmpty) return _clear();
    if (w.startsWith('http')) {
      Shell.push(ShowPage(show: Show(name: 'Podcast', feed: w)));
      return;
    }
    setState(() {
      _asked = w;
      _searching = true;
    });
    try {
      final shows = await Podcasts.search(w, country: chartCountry());
      if (mounted && _asked == w) setState(() => _found = shows);
    } on PodcastTrouble catch (e) {
      if (mounted) say(context, e.why);
    } finally {
      if (mounted && _asked == w) setState(() => _searching = false);
    }
  }

  void _clear() {
    _words.clear();
    FocusScope.of(context).unfocus();
    setState(() {
      _asked = '';
      _found = null;
      _searching = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([App.library, Places.the]),
      builder: (context, _) {
        final lib = App.library;
        final shows = Podcasts.followed(lib);
        final all = [for (final tape in shows) ...tape.songs];
        final byRef = {for (final t in all) t.ref: t};
        final going = [
          for (final ref in Places.the.going())
            if (byRef[ref] != null) byRef[ref]!,
        ].take(10).toList();
        final weekAgo = DateTime.now().subtract(const Duration(days: 14)).millisecondsSinceEpoch ~/ 1000;
        final fresh = [
          for (final t in all)
            if (Podcasts.dateOf(t) >= weekAgo && !Places.the.heard(t.ref) && !Places.the.started(t.ref)) t,
        ]..sort((a, b) => Podcasts.dateOf(b).compareTo(Podcasts.dateOf(a)));
        return Scaffold(
          body: StatusShade(
            child: RefreshIndicator(
              color: Look.accent,
              backgroundColor: Look.raised,
              onRefresh: () async {
                await _check(force: true);
                Podcasts.forgetCharts();
                await _loadTop();
              },
              child: CustomScrollView(slivers: [
                SliverAppBar(
                  floating: true,
                  backgroundColor: Look.bg,
                  surfaceTintColor: Colors.transparent,
                  titleSpacing: 18,
                  toolbarHeight: 60,
                  title: Text('PODCASTS', style: Look.cond(21, color: Look.cream, spacing: 3)),
                  actions: [
                    if (_checking)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                      ),
                  ],
                ),
                SliverToBoxAdapter(child: _searchField()),
                if (_asked.isNotEmpty) ..._results() else ...[
                  if (going.isNotEmpty) ...[
                    const SliverToBoxAdapter(child: SectionTitle('Keep listening', over: 'Where you left off')),
                    SliverToBoxAdapter(child: _GoingRow(going)),
                  ],
                  if (fresh.isNotEmpty) ...[
                    const SliverToBoxAdapter(child: SectionTitle('New episodes', over: 'From the shows you follow')),
                    SliverList.builder(
                      itemCount: fresh.length.clamp(0, 12),
                      itemBuilder: (context, i) => EpisodeRow(
                        track: fresh[i],
                        showName: true,
                        onPlay: () => playEpisodes(fresh, i, from: 'New episodes'),
                      ),
                    ),
                  ],
                  if (shows.isNotEmpty) ...[
                    const SliverToBoxAdapter(child: SectionTitle('Your shows')),
                    SliverToBoxAdapter(child: _ShowsRow(shows)),
                  ] else
                    const SliverToBoxAdapter(child: _FirstTime()),
                  const SliverToBoxAdapter(
                    child: SectionTitle('Top podcasts', over: 'Listened to most where you are'),
                  ),
                  SliverToBoxAdapter(child: _genres()),
                  ..._chart(),
                ],
                SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 20)),
              ]),
            ),
          ),
        );
      },
    );
  }

  Widget _searchField() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: TextField(
          controller: _words,
          textInputAction: TextInputAction.search,
          onSubmitted: _search,
          style: Look.ui(16),
          decoration: InputDecoration(
            hintText: 'Find a show, or paste its RSS link',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _asked.isEmpty
                ? null
                : IconButton(tooltip: 'Clear', icon: const Icon(Icons.close_rounded), onPressed: _clear),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          ),
        ),
      );

  List<Widget> _results() {
    final found = _found;
    if (_searching && found == null) return const [SliverToBoxAdapter(child: _Busy())];
    if (found == null) return const [];
    if (found.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Text('No show goes by "$_asked". Try its name another way, or paste its RSS link.',
                textAlign: TextAlign.center, style: Look.ui(15, color: Look.muted, height: 1.4)),
          ),
        ),
      ];
    }
    return [
      SliverList.builder(itemCount: found.length, itemBuilder: (context, i) => ShowRow(show: found[i])),
    ];
  }

  Widget _genres() => SizedBox(
        height: 46,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
          children: [
            for (final (id, name) in Podcasts.genres)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(name),
                  selected: _genre == id,
                  showCheckmark: false,
                  labelStyle: Look.ui(13.5, weight: FontWeight.w600, color: _genre == id ? Look.bg : Look.cream),
                  selectedColor: Look.cream,
                  backgroundColor: Look.raised,
                  side: BorderSide.none,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                  onSelected: (_) {
                    if (_genre == id) return;
                    setState(() => _genre = id);
                    _loadTop();
                  },
                ),
              ),
          ],
        ),
      );

  List<Widget> _chart() {
    final top = _top;
    if (_topFailed) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(children: [
              Text("The charts didn't come. Check the internet connection.",
                  textAlign: TextAlign.center, style: Look.ui(15, color: Look.muted)),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _loadTop, child: const Text('Try again')),
            ]),
          ),
        ),
      ];
    }
    if (top == null) return const [SliverToBoxAdapter(child: _Busy())];
    return [
      SliverList.builder(itemCount: top.length, itemBuilder: (context, i) => ShowRow(show: top[i], rank: i + 1)),
    ];
  }
}

/// Plays episodes from [start], each from where it was left.
void playEpisodes(List<Track> eps, int start, {String from = ''}) {
  final t = eps[start];
  App.audio.playSongs(eps, start: start, at: Places.the.resumeAt(t), from: from);
}

class _Busy extends StatelessWidget {
  const _Busy();

  @override
  Widget build(BuildContext context) =>
      const Padding(padding: EdgeInsets.all(36), child: Center(child: CircularProgressIndicator()));
}

/// When no show is followed yet: what following does.
class _FirstTime extends StatelessWidget {
  const _FirstTime();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 18, 16, 4),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: Look.raised, borderRadius: BorderRadius.circular(16)),
      child: Row(children: [
        Icon(Icons.podcasts_rounded, size: 38, color: Look.accent),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            'Follow a show and its new episodes land here, and every episode goes on where you left it.',
            style: Look.ui(14.5, color: Look.muted, height: 1.35),
          ),
        ),
      ]),
    );
  }
}

/// Episodes you're in the middle of, as cards with how far you are.
class _GoingRow extends StatelessWidget {
  const _GoingRow(this.eps);

  final List<Track> eps;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 228,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: eps.length,
        itemBuilder: (context, i) {
          final t = eps[i];
          final (at, _) = Places.the.of(t.ref);
          final left = t.dur > 0 ? t.dur - at.round() : 0;
          return SizedBox(
            width: 152,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => playEpisodes(eps, i, from: 'Keep listening'),
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Stack(children: [
                    Cover(t, size: 142, radius: 12),
                    Positioned(
                      left: 8,
                      right: 8,
                      bottom: 8,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: t.dur > 0 ? (at / t.dur).clamp(0.0, 1.0) : null,
                          minHeight: 4,
                          color: Look.accent,
                          backgroundColor: Colors.black45,
                        ),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 7),
                  Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Look.ui(14, weight: FontWeight.w700, height: 1.2)),
                  const SizedBox(height: 2),
                  Text(left > 0 ? '${episodeLength(left)} left' : t.artist,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.ui(12.5, color: Look.muted)),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The shows you follow, as square covers with how many episodes are new.
class _ShowsRow extends StatelessWidget {
  const _ShowsRow(this.tapes);

  final List<Tape> tapes;

  @override
  Widget build(BuildContext context) {
    final weekAgo = DateTime.now().subtract(const Duration(days: 14)).millisecondsSinceEpoch ~/ 1000;
    return SizedBox(
      height: 184,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: tapes.length,
        itemBuilder: (context, i) {
          final tape = tapes[i];
          final art = tape.songs.map((t) => t.art).firstWhere((a) => a.isNotEmpty, orElse: () => '');
          final news = tape.songs.where((t) => Podcasts.dateOf(t) >= weekAgo && !Places.the.heard(t.ref) && !Places.the.started(t.ref)).length;
          return SizedBox(
            width: 140,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => Shell.push(ShowPage(show: Show(name: tape.shownName, art: art, feed: Podcasts.feedIn(tape.songs)))),
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Stack(clipBehavior: Clip.none, children: [
                    Pic(art, size: 130, radius: 12, icon: Icons.podcasts_rounded),
                    if (news > 0)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(color: Look.accent, borderRadius: BorderRadius.circular(10)),
                          child: Text('$news new', style: Look.ui(11.5, weight: FontWeight.w800, color: Look.bg)),
                        ),
                      ),
                  ]),
                  const SizedBox(height: 7),
                  Text(tape.shownName, maxLines: 2, overflow: TextOverflow.ellipsis, style: Look.ui(14, weight: FontWeight.w700, height: 1.2)),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// A show in a list (search results, the charts): its cover, name, maker and category.
class ShowRow extends StatelessWidget {
  const ShowRow({super.key, required this.show, this.rank = 0});

  final Show show;
  final int rank;

  @override
  Widget build(BuildContext context) {
    final follows = Podcasts.follows(App.library, show);
    final small = [show.by, show.genre].where((s) => s.isNotEmpty).join(' · ');
    return InkWell(
      onTap: () => Shell.push(ShowPage(show: show)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 7, 12, 7),
        child: Row(children: [
          if (rank > 0)
            SizedBox(
              width: 30,
              child: Text('$rank', style: Look.cond(17, color: rank <= 3 ? Look.accent : Look.faint, spacing: 0.5)),
            ),
          Pic(show.art, size: 58, radius: 10, icon: Icons.podcasts_rounded),
          const SizedBox(width: 13),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(show.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: Look.ui(15.5, weight: FontWeight.w700, height: 1.2)),
              if (small.isNotEmpty)
                Text(small, maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.ui(13, color: Look.muted)),
            ]),
          ),
          if (follows) const Padding(padding: EdgeInsets.only(left: 8), child: Icon(Icons.check_circle_rounded, color: Look.faint, size: 20)),
        ]),
      ),
    );
  }
}

/// An episode in a list: its day and length, title, what it's about, how far you got, and a play button
/// (bars while it plays, a tick once heard). Hold it for more.
class EpisodeRow extends StatelessWidget {
  const EpisodeRow({super.key, required this.track, required this.onPlay, this.showName = false});

  final Track track;
  final VoidCallback onPlay;

  /// Lists that mix shows say which show each episode is from.
  final bool showName;

  @override
  Widget build(BuildContext context) {
    final t = track;
    final (at, heard) = Places.the.of(t.ref);
    final started = at > 0 && !heard;
    final day = episodeDay(Podcasts.dateOf(t));
    final length = started && t.dur > 0 ? '${episodeLength(t.dur - at.round())} left' : episodeLength(t.dur);
    final top = [if (showName) t.artist, day, length].where((s) => s.isNotEmpty).join(' · ');
    final about = Podcasts.aboutOf(t);
    return InkWell(
      onTap: onPlay,
      onLongPress: () => episodeMenu(context, t),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Cover(t, size: 60, radius: 10),
          const SizedBox(width: 13),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (top.isNotEmpty)
                Text(top.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.cond(11.5, spacing: 1.1)),
              const SizedBox(height: 2),
              Text(t.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Look.ui(15.5, weight: FontWeight.w700, height: 1.2, color: heard ? Look.muted : Look.cream)),
              if (about.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(about.replaceAll('\n', ' '),
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: Look.ui(13, color: Look.faint, height: 1.3)),
              ],
              if (started && t.dur > 0) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: (at / t.dur).clamp(0.0, 1.0),
                    minHeight: 3,
                    color: Look.accent,
                    backgroundColor: Look.edge,
                  ),
                ),
              ],
            ]),
          ),
          NowPlayingBuilder(
            builder: (context, item, playing) => IconButton(
              tooltip: heard ? 'Heard' : 'Play',
              onPressed: onPlay,
              icon: item?.id == t.id
                  ? PlayingBars(playing: playing, size: 20)
                  : Icon(heard ? Icons.check_circle_rounded : Icons.play_circle_fill_rounded,
                      size: 32, color: heard ? Look.faint : Look.cream),
            ),
          ),
        ]),
      ),
    );
  }
}

/// What can be done with an episode: next in the queue, at its end, heard or not, on the phone, on a tape.
Future<void> episodeMenu(BuildContext context, Track t) {
  final heard = Places.the.heard(t.ref);
  return showModalBottomSheet<void>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: Text(t.title, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis,
              style: Look.ui(16, weight: FontWeight.w700)),
        ),
        ListTile(
          leading: const Icon(Icons.queue_play_next_rounded),
          title: const Text('Play next'),
          onTap: () {
            Navigator.pop(sheet);
            App.audio.playNext(t);
          },
        ),
        ListTile(
          leading: const Icon(Icons.playlist_add_rounded),
          title: const Text('Add to the queue'),
          onTap: () {
            Navigator.pop(sheet);
            App.audio.addSongs([t]);
          },
        ),
        ListTile(
          leading: Icon(heard ? Icons.replay_rounded : Icons.check_circle_outline_rounded),
          title: Text(heard ? 'Not heard yet' : 'Heard it'),
          onTap: () {
            Navigator.pop(sheet);
            Places.the.mark(t.ref, heard: !heard);
          },
        ),
        ListTile(
          leading: const Icon(Icons.download_for_offline_outlined),
          title: Text(App.downloads.has(t) ? 'On the phone' : 'Save on the phone'),
          enabled: !App.downloads.has(t),
          onTap: () {
            Navigator.pop(sheet);
            App.downloads.save([t]);
          },
        ),
        ListTile(
          leading: const Icon(Icons.library_add_outlined),
          title: const Text('Add to a tape'),
          onTap: () {
            Navigator.pop(sheet);
            pickTape(context, [t]);
          },
        ),
      ]),
    ),
  );
}

/// A show's page: its cover and what it's about, follow, and every episode in its feed.
class ShowPage extends StatefulWidget {
  const ShowPage({super.key, required this.show});

  final Show show;

  @override
  State<ShowPage> createState() => _ShowPageState();
}

class _ShowPageState extends State<ShowPage> {
  Feed? _feed;
  String _trouble = '';
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _trouble = '');
    try {
      final feed = await Podcasts.feedOf(widget.show);
      if (feed.isEmpty) throw const PodcastTrouble("This show's feed isn't in the directory.");
      final f = await Podcasts.load(feed);
      if (!mounted) return;
      setState(() => _feed = f);
      final tape = App.library.tapes[f.show.tapeName];
      if (tape != null) {
        // following it: the tape takes in what came since
        final (songs, news) = Podcasts.merged(tape.songs, f.episodes);
        if (news > 0) App.library.setSongs(tape, songs);
      }
    } on Object catch (e) {
      if (mounted) setState(() => _trouble = e is PodcastTrouble ? e.why : "The show didn't come. Check the internet connection.");
    }
  }

  /// What the page shows before the feed comes: the followed tape's episodes.
  List<Track> _episodes() {
    final f = _feed;
    if (f != null) return f.episodes;
    return App.library.tapes[widget.show.tapeName]?.songs ?? const [];
  }

  void _follow(Show show) {
    final f = _feed;
    final tape = App.library.tapes[show.tapeName];
    if (tape != null) {
      Podcasts.unfollow(App.library, tape);
      say(context, 'No longer following ${show.name}');
    } else if (f != null) {
      Podcasts.follow(App.library, f);
      say(context, 'Following ${show.name}: its new episodes come to the Podcasts tab');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([App.library, Places.the]),
      builder: (context, _) {
        final show = _feed?.show ?? widget.show;
        final eps = _episodes();
        final follows = Podcasts.follows(App.library, show);
        final art = show.art.isNotEmpty ? show.art : widget.show.art;
        // the newest one not heard yet, or the one you're in the middle of
        final going = eps.indexWhere((t) => Places.the.started(t.ref));
        final next = going >= 0 ? going : eps.indexWhere((t) => !Places.the.heard(t.ref));
        return Scaffold(
          body: CustomScrollView(slivers: [
            SliverAppBar(
              pinned: true,
              backgroundColor: Color.lerp(Look.bg, Look.side, 0.5),
              surfaceTintColor: Colors.transparent,
              title: Text(show.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.ui(17, weight: FontWeight.w700)),
            ),
            SliverToBoxAdapter(
              child: ColorTop(
                color: null,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
                  child: Column(children: [
                    DecoratedBox(
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), boxShadow: const [
                        BoxShadow(color: Colors.black54, blurRadius: 24, offset: Offset(0, 10)),
                      ]),
                      child: Pic(art, size: 196, radius: 18, icon: Icons.podcasts_rounded),
                    ),
                    const SizedBox(height: 18),
                    Text(show.name,
                        textAlign: TextAlign.center,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: Look.ui(24, weight: FontWeight.w800, height: 1.15)),
                    if (show.by.isNotEmpty || show.genre.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text([show.by, show.genre].where((s) => s.isNotEmpty).join(' · '),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Look.ui(14, color: Look.muted)),
                    ],
                    if (show.about.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      GestureDetector(
                        onTap: () => setState(() => _open = !_open),
                        child: Text(show.about,
                            textAlign: TextAlign.center,
                            maxLines: _open ? 40 : 3,
                            overflow: TextOverflow.ellipsis,
                            style: Look.ui(13.5, color: Look.muted, height: 1.4)),
                      ),
                    ],
                  ]),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Row(children: [
                  follows
                      ? OutlinedButton.icon(
                          onPressed: () => _follow(show),
                          icon: const Icon(Icons.check_rounded, size: 18),
                          label: const Text('Following'),
                          style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
                        )
                      : FilledButton.icon(
                          onPressed: _feed == null ? null : () => _follow(show),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('Follow'),
                          style: FilledButton.styleFrom(shape: const StadiumBorder()),
                        ),
                  const SizedBox(width: 6),
                  if (eps.isNotEmpty) DownloadButton(songs: eps.take(5).toList(), name: show.name),
                  const Spacer(),
                  Material(
                    color: Look.accent,
                    shape: const CircleBorder(),
                    elevation: 3,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: next < 0 ? null : () => playEpisodes(eps, next, from: show.name),
                      child: const SizedBox.square(
                        dimension: 56,
                        child: Icon(Icons.play_arrow_rounded, size: 34, color: Look.bg),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
            if (going >= 0)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 2, 18, 6),
                  child: Text('Goes on with "${eps[going].title}"',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.ui(13, color: Look.muted)),
                ),
              ),
            if (_trouble.isNotEmpty && eps.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(children: [
                    Text(_trouble, textAlign: TextAlign.center, style: Look.ui(15, color: Look.muted, height: 1.4)),
                    const SizedBox(height: 12),
                    OutlinedButton(onPressed: _load, child: const Text('Try again')),
                  ]),
                ),
              )
            else if (eps.isEmpty)
              const SliverToBoxAdapter(child: _Busy())
            else ...[
              SliverToBoxAdapter(child: SectionTitle('${eps.length} episodes')),
              SliverList.builder(
                itemCount: eps.length,
                itemBuilder: (context, i) => EpisodeRow(track: eps[i], onPlay: () => playEpisodes(eps, i, from: show.name)),
              ),
            ],
            SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 90)),
          ]),
        );
      },
    );
  }
}
