import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'buy.dart';
import 'hold.dart';
import 'main.dart';
import 'model.dart';
import 'platforms.dart';
import 'state.dart';
import 'ui.dart';

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _long = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// What is coming: of the series here, of everything, and games, as a list or a month.
class ReleasesScreen extends StatefulWidget {
  const ReleasesScreen({super.key});
  @override
  State<ReleasesScreen> createState() => _ReleasesScreenState();
}

class _ReleasesScreenState extends State<ReleasesScreen> {
  late String shape = AppScope.of(context).defaults['releases'];
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime? day;
  bool _set = false;
  String only = ''; // one library, or one console
  Timer? _again;

  String _date(Later v) => v.day == null ? v.when : '${_days[v.day!.weekday - 1]}, ${v.when}';
  Widget _row(Release r) => _ReleaseRow(r, _date(r.later));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _load() : null);
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  /// Ask the server, and again every while as long as it is still looking something up for the first time.
  Future<void> _load() async {
    _again?.cancel();
    try {
      await AppScope.of(context).loadSoon();
    } on ApiError {
      // What the phone has is shown
    }
    if (mounted && AppScope.of(context).soonFirst.isNotEmpty) _again = Timer(const Duration(seconds: 12), _load);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), all = app.releases;
    final groups = {
      for (final r in [...all.coming, ...all.lately, ...all.unsure])
        r.platform.isEmpty ? r.library.id : r.platform: r.platform.isEmpty ? r.library.name : platformOf(r.platform).short,
    };
    final one = groups.containsKey(only) ? only : '';
    List<Release> pick(List<Release> some) => one.isEmpty ? some : [...some.where((r) => (r.platform.isEmpty ? r.library.id : r.platform) == one)];
    final coming = pick(all.coming), lately = pick(all.lately), unsure = pick(all.unsure);
    if (!_set && coming.isNotEmpty) {
      _set = true; // start at the first month with something in it
      final first = coming.first.later.released.split('-');
      month = DateTime(int.parse(first[0]), first.length > 1 ? int.parse(first[1]) : 1);
    }
    return Column(
      children: [
        TitleBar(
          'Releases',
          leading: BackTo('Library', app.leaveExtra),
          actions: [
            BarButton(Icons.tune, 'What to follow', () => follow(context).then((_) => mounted ? _load() : null)),
            BarButton(
              shape == 'list' ? Icons.calendar_month_outlined : Icons.view_list_outlined,
              shape == 'list' ? 'Show as a month' : 'Show as a list',
              () => setState(() => shape = shape == 'list' ? 'month' : 'list'),
            ),
          ],
        ),
        if (groups.length > 1)
          Container(
            height: 54,
            color: Look.of(context).row,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(vertical: 7),
              children: [
                Chips({'': 'All', ...groups}, (k) => one == k, (k) => setState(() => only = k)),
              ],
            ),
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 34),
            children: [
              if (app.soonFirst.isNotEmpty)
                listEmpty(
                  context,
                  'Looking up ${[
                    for (final w in app.soonFirst) const {'manga': 'manga', 'light_novel': 'light novels'}[w] ?? platformOf(w).short,
                  ].join(', ')} for the first time. It takes a minute, and boxes for games fill in over a few days.',
                ),
              if (!app.soonKey && app.trackGames.isNotEmpty)
                listEmpty(context, 'Games need a free IGDB key on your server. Add one in Settings, Covers and details.'),
              if (coming.isEmpty && lately.isEmpty)
                listEmpty(context, 'Nothing announced right now for what you follow. Choose what that is with the button at the top.'),
              if (shape == 'list') ..._list(context, coming, lately) else ..._month(context, coming, lately),
              if (shape == 'list') ...[
                _rest('Boxed, card type not confirmed', [
                  ...unsure.where((r) => r.media == 'box'),
                ], 'In a box, but nobody has confirmed for North America that the game is on the card. Known key cards are left out.'),
                _rest('No box announced', [
                  ...unsure.where((r) => r.media != 'box'),
                ], 'Nobody sells a box of these yet. Most small games only come as a download. One moves up when its box turns up.'),
              ],
              for (final a in app.soonAway)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Text(
                    a['ever'] == true
                        ? '${a['source']} hasn’t answered since ${prettyDate(a['since'])}. This is what it said before.'
                        : '${a['source']} doesn’t answer your server, so what only it knows is missing here.',
                    style: TextStyle(fontSize: 14, height: 1.35, color: Look.of(context).warn),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  final _open = <String>{};

  /// Games that may not be what was asked for, folded away, with the reason.
  Widget _rest(String name, List<Release> some, String why) {
    if (some.isEmpty) return const SizedBox();
    final look = Look.of(context), open = _open.contains(name);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => open ? _open.remove(name) : _open.add(name)),
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Expanded(child: listHead(context, '$name, ${some.length}')),
                Icon(open ? Icons.expand_less : Icons.expand_more, color: look.dim),
                const SizedBox(width: 14),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(why, style: TextStyle(fontSize: 14, height: 1.35, color: look.dim)),
        ),
        if (open)
          for (final r in some) _row(r),
      ],
    );
  }

  List<Widget> _list(BuildContext context, List<Release> coming, List<Release> lately) {
    final months = <String, List<Release>>{};
    for (final r in coming) {
      final p = r.later.released.split('-');
      (months[p.length > 1 ? '${_long[int.parse(p[1]) - 1]} ${p[0]}' : p[0]] ??= []).add(r);
    }
    return [
      for (final MapEntry(:key, :value) in months.entries) ...[listHead(context, key), for (final r in value) _row(r)],
      if (lately.isNotEmpty) ...[listHead(context, 'Out in the last 3 months, not here yet'), for (final r in lately) _row(r)],
    ];
  }

  List<Widget> _month(BuildContext context, List<Release> coming, List<Release> lately) {
    final look = Look.of(context), key = '${month.year}-${month.month.toString().padLeft(2, '0')}';
    final here = [
      for (final r in [...lately.reversed, ...coming])
        if (r.later.released.startsWith(key)) r,
    ];
    final on = <int, List<Release>>{};
    for (final r in here) {
      if (r.later.day case final d?) (on[d.day] ??= []).add(r);
    }
    final lead = month.weekday % 7, length = DateTime(month.year, month.month + 1, 0).day, now = DateTime.now(); // weeks start on Sunday
    void turn(int by) => setState(() {
      month = DateTime(month.year, month.month + by);
      day = null;
    });
    Widget cell(int d) {
      final some = on[d] ?? const [], today = now.year == month.year && now.month == month.month && now.day == d, chosen = day?.day == d;
      return Semantics(
        button: some.isNotEmpty,
        label: some.isEmpty ? '$d' : '$d, ${plural(some.length, 'release')}',
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: some.isEmpty ? null : () => setState(() => day = chosen ? null : DateTime(month.year, month.month, d)),
          child: Container(
            height: 52,
            margin: const EdgeInsets.all(1.5),
            decoration: BoxDecoration(
              color: chosen ? look.accent.withValues(alpha: .22) : null,
              border: today ? Border.all(color: look.accent) : null,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '$d',
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: some.isEmpty ? FontWeight.w400 : FontWeight.w700,
                    color: some.isEmpty ? look.dim : look.text,
                  ),
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: 7,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final r in some.take(4))
                        Container(
                          width: 7,
                          height: 7,
                          margin: const EdgeInsets.symmetric(horizontal: 1),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: r.state == 'ordered' ? null : look.accent,
                            border: Border.all(color: look.accent, width: 1.4), // a ring once it is ordered
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final shown = day == null ? here : on[day!.day] ?? const <Release>[];
    return [
      Container(
        color: look.row,
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        child: Column(
          children: [
            Row(
              children: [
                IconButton(tooltip: 'Month before', icon: const Icon(Icons.chevron_left), color: look.accent, onPressed: () => turn(-1)),
                Expanded(
                  child: Text(
                    '${_long[month.month - 1]} ${month.year}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(tooltip: 'Next month', icon: const Icon(Icons.chevron_right), color: look.accent, onPressed: () => turn(1)),
              ],
            ),
            Row(
              children: [
                for (final d in const ['S', 'M', 'T', 'W', 'T', 'F', 'S'])
                  Expanded(
                    child: Text(
                      d,
                      textAlign: TextAlign.center,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(fontSize: 13, color: look.dim),
                    ),
                  ),
              ],
            ),
            for (var week = 0; week * 7 < lead + length; week++)
              Row(
                children: [
                  for (var k = week * 7 - lead + 1; k <= week * 7 - lead + 7; k++) Expanded(child: k < 1 || k > length ? const SizedBox() : cell(k)),
                ],
              ),
          ],
        ),
      ),
      listHead(context, shown.isEmpty ? 'Nothing this month' : (day == null ? 'This month' : _date(shown.first.later))),
      for (final r in shown) _row(r),
    ];
  }
}

/// One thing to come. Once it is ordered there is nothing left to do, so it steps back and a tap does nothing. Holding it takes that back.
class _ReleaseRow extends StatelessWidget {
  const _ReleaseRow(this.r, this.date);
  final Release r;
  final String date;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context), done = r.state == 'ordered', mark = wantMark(r.state);
    void open() =>
        showVolume(context, r.library, r.name, r.later.volume, later: r.later, platform: r.platform, cover: r.cover, about: r.mine ? null : r);
    final under = [
      date,
      if (r.platform.isEmpty) r.library.name else platformOf(r.platform).short,
      if (r.platform.isNotEmpty) r.kind,
    ].where((t) => t.isNotEmpty).join(', ');
    return Semantics(
      button: !done,
      child: InkWell(
        onTap: done ? null : open,
        onLongPress: open,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(
            color: look.row,
            border: Border(bottom: BorderSide(color: look.line)),
          ),
          child: Row(
            children: [
              Opacity(
                opacity: done ? .45 : 1,
                child: Stack(
                  children: [
                    // Until there is a cover
                    Container(
                      width: 40,
                      height: 59,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: look.line.withValues(alpha: .5), borderRadius: BorderRadius.circular(3)),
                      child: Icon(r.platform.isEmpty ? Icons.menu_book : Icons.sports_esports_outlined, size: 19, color: look.dim),
                    ),
                    if (r.cover.isNotEmpty) VolumeCover(r.cover, width: 40),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Opacity(
                      opacity: done ? .6 : 1,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            volumeName(r.name, r.later.volume),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.2),
                          ),
                          const SizedBox(height: 2),
                          Text(under, style: TextStyle(fontSize: 14, height: 1.3, color: look.dim)),
                        ],
                      ),
                    ),
                    if (mark != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Row(
                          children: [
                            Icon(done ? Icons.check_circle : mark.$1, size: 16, color: look.accent),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                done ? (r.later.out ? 'Ordered' : 'Pre-ordered') : mark.$2,
                                style: TextStyle(fontSize: 14, color: look.accent, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What to follow: for books the series here or everything, for games which consoles, and what has to be in the box.
Future<void> follow(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Look.of(context).sheet,
  constraints: const BoxConstraints(maxWidth: 520),
  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
  builder: (context) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 0),
          child: Row(
            children: [
              const Expanded(
                child: Text('What to follow', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Done', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
        const Flexible(
          child: SingleChildScrollView(padding: EdgeInsets.only(bottom: 20), child: Following()),
        ),
      ],
    ),
  ),
);

/// The same choices on a sheet, and as a part of Settings.
class Following extends StatelessWidget {
  const Following({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), games = app.trackGames;
    Widget note(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Text(t, style: TextStyle(fontSize: 14, height: 1.35, color: Look.of(context).dim)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final l in app.libraries.where((l) => l.isPrint)) ...[
          listHead(context, l.name),
          Chips(
            {'mine': 'The series I have', if (app.kindsOf(l).isNotEmpty) 'all': 'Everything in English', 'off': 'Nothing'},
            (k) => app.track(l) == k,
            (k) => app.setTrack(l, k),
          ),
        ],
        if (app.gameLibrary != null) ...[
          listHead(context, 'New games for'),
          Chips(
            {for (final p in followable) p: platformOf(p).short},
            games.containsKey,
            (p) => app.setTrackGames(p, games.containsKey(p) ? null : gameKinds(p).keys.first),
          ),
          for (final p in followable)
            if (games[p] case final kind? when gameKinds(p).length > 1) ...[
              listHead(context, platformOf(p).short == 'Switch 2' ? 'For Switch 2' : 'For ${platformOf(p).short}'),
              Chips(gameKinds(p), (k) => kind == k, (k) => app.setTrackGames(p, k)),
            ],
          if (games.containsKey('Nintendo Switch 2'))
            note(
              'A key card has no game on it, only the right to download it. Which is which comes from Is Game Key Card?, where players list what they have confirmed, and from Deku Deals.',
            ),
        ],
      ],
    );
  }
}
