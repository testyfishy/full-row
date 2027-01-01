import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'main.dart';
import 'model.dart';
import 'state.dart';
import 'ui.dart';
import 'volumes.dart';

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _long = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// What a volume's place on the list is called, and how it is marked. Ordered is good news, so it is never yellow.
(IconData, String)? wantMark(String state) => switch (state) {
  'want' => (Icons.shopping_cart_outlined, 'On my list'),
  'ordered' => (Icons.local_shipping_outlined, 'Ordered'),
  _ => null,
};

/// Everything to do with a volume that isn't here: the list, ordering it, and the stores.
Future<void> showVolume(BuildContext context, Library l, String series, int volume, {Later? later}) {
  final app = AppScope.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Look.of(context).sheet,
    constraints: const BoxConstraints(maxWidth: 520),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
    builder: (context) => ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final look = Look.of(context), state = app.wantState(l, series, volume);
        Widget row(IconData icon, String text, VoidCallback onTap, {bool on = false}) => ListTile(
          leading: Icon(icon, color: look.accent),
          title: Text(text, style: const TextStyle(fontSize: 16)),
          trailing: on ? Icon(Icons.check, color: look.accent, size: 22) : null,
          onTap: onTap,
        );
        void set(String to) => attempt(context, () => app.want(l, series, [volume], state == to ? '' : to));
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 2),
                  child: Text('$series, Vol. $volume', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(switch (later) {
                    null => 'You have the volumes around it, but not this one.',
                    final v when !v.out => 'Comes out ${v.when}.',
                    final v when v.when.isEmpty => 'It is out. You don’t have it yet.',
                    final v => 'Out since ${v.when}. You don’t have it yet.',
                  }, style: TextStyle(fontSize: 15, color: look.dim)),
                ),
                row(Icons.shopping_cart_outlined, 'On my shopping list', () => set('want'), on: state == 'want'),
                row(Icons.local_shipping_outlined, later?.out ?? true ? 'Ordered' : 'Pre-ordered', () => set('ordered'), on: state == 'ordered'),
                for (final id in app.shops)
                  row(Icons.open_in_new, 'Find it at ${stores[id]!.name}', () => visit(context, id, shopFor(l, series, volume))),
                row(Icons.edit_outlined, 'Correct this volume', () => fixVolume(context, l, series, volume)),
                const SizedBox(height: 10),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Future<void> visit(BuildContext context, String store, String words) => attempt(context, () async {
  final url = Uri.parse(stores[store]!.search.replaceFirst('%s', Uri.encodeComponent(words)));
  if (!await launchUrl(url, mode: LaunchMode.externalApplication)) throw ApiError('This phone couldn’t open ${stores[store]!.name}.');
});

/// Straight to the store when there is one, else ask which.
Future<void> goShopping(BuildContext context, Library l, String series, int volume) async {
  final shops = AppScope.of(context).shops, words = shopFor(l, series, volume);
  final to = shops.length == 1 ? shops.first : await pick<String>(context, 'Find it at', {for (final id in shops) id: stores[id]!.name}, '');
  if (to != null && context.mounted) await visit(context, to, words);
}

/// One volume that isn't here, with its own cover if there is one.
class _VolumeRow extends StatelessWidget {
  const _VolumeRow(this.library, this.name, this.volume, this.under, {this.cover = '', this.later, this.end});
  final Library library;
  final String name, under;
  final int volume;
  final String cover;
  final Later? later;
  final Widget? end;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), mark = wantMark(app.wantState(library, name, volume));
    return InkWell(
      onTap: () => showVolume(context, library, name, volume, later: later),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        decoration: BoxDecoration(
          color: look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          children: [
            VolumeCover(cover, width: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$name, Vol. $volume',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.2),
                  ),
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: under),
                        if (mark != null && end == null) ...[
                          if (under.isNotEmpty) const TextSpan(text: '   '),
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Icon(mark.$1, size: 15, color: look.accent),
                          ),
                          TextSpan(
                            text: ' ${mark.$2}',
                            style: TextStyle(color: look.accent, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ],
                    ),
                    style: TextStyle(fontSize: 14, color: look.dim),
                  ),
                ],
              ),
            ),
            ?end,
          ],
        ),
      ),
    );
  }
}

Widget _head(BuildContext context, String t) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 18, 16, 7),
  child: Text(
    t,
    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Look.of(context).dim),
  ),
);

Widget _empty(BuildContext context, String t) => Padding(
  padding: const EdgeInsets.all(24),
  child: Text(
    t,
    textAlign: TextAlign.center,
    style: TextStyle(fontSize: 16, height: 1.4, color: Look.of(context).dim),
  ),
);

/// What to buy, then what is on its way.
class ShoppingScreen extends StatelessWidget {
  const ShoppingScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), all = app.wants;
    final byLibrary = {for (final l in app.libraries) l.id: l};
    final series = {
      for (final id in {for (final w in all) w['library_id'] as String})
        if (byLibrary[id] case final l?)
          for (final s in app.seriesOf(l)) '$id|${family(s.name)}': s,
    };
    all.sort((a, b) {
      final c = ordered(a['series']).compareTo(ordered(b['series']));
      return c != 0 ? c : (a['volume'] as int).compareTo(b['volume']);
    });
    List<Widget> rows(String state) => [
      for (final w in all)
        if (w['state'] == state && byLibrary[w['library_id']] != null)
          Builder(
            builder: (context) {
              final l = byLibrary[w['library_id']]!, s = series['${w['library_id']}|${w['family']}'], v = w['volume'] as int;
              final later = s == null ? null : app.laterOf(l, s, v);
              return _VolumeRow(
                l,
                s?.name ?? w['series'],
                v,
                later != null && !later.out ? 'Comes out ${later.when}' : l.name,
                cover: w['cover'] ?? '',
                later: later,
                end: state == 'want'
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Ordered',
                            icon: Icon(Icons.local_shipping_outlined, color: look.accent, size: 22),
                            onPressed: () => attempt(context, () => app.want(l, w['series'], [v], 'ordered')),
                          ),
                          if (app.shops.isNotEmpty)
                            IconButton(
                              tooltip: 'Find it in a store',
                              icon: Icon(Icons.open_in_new, color: look.accent, size: 22),
                              onPressed: () => goShopping(context, l, s?.name ?? w['series'], v),
                            ),
                        ],
                      )
                    : Icon(Icons.chevron_right, color: look.dim, size: 22),
              );
            },
          ),
    ];
    final want = rows('want'), ordered_ = rows('ordered');
    return Column(
      children: [
        TitleBar('Shopping list', leading: BackTo('Library', app.leaveExtra)),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 34),
            children: [
              if (all.isEmpty)
                _empty(
                  context,
                  'Nothing here yet. Open a series and touch a missing volume to put it on this list. It leaves the list when you scan it.',
                ),
              if (want.isNotEmpty) ...[_head(context, 'To buy, ${want.length}'), ...want],
              if (ordered_.isNotEmpty) ...[_head(context, 'Ordered, ${ordered_.length}'), ...ordered_],
            ],
          ),
        ),
      ],
    );
  }
}

/// The calendar of the series here: a list, or a month.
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

  String _date(Later v) => v.day == null ? v.when : '${_days[v.day!.weekday - 1]}, ${v.when}';
  Widget _row(Release r) => _VolumeRow(r.library, r.series.name, r.later.volume, _date(r.later), cover: r.later.cover, later: r.later);

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final (:coming, :lately) = app.releases;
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
            BarButton(
              shape == 'list' ? Icons.calendar_month_outlined : Icons.view_list_outlined,
              shape == 'list' ? 'Show as a month' : 'Show as a list',
              () => setState(() => shape = shape == 'list' ? 'month' : 'list'),
            ),
          ],
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 34),
            children: [
              if (coming.isEmpty && lately.isEmpty) _empty(context, 'Nothing announced for your series right now. Your server looks once a week.'),
              if (shape == 'list') ..._list(context, coming, lately) else ..._month(context, coming, lately),
            ],
          ),
        ),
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
      for (final MapEntry(:key, :value) in months.entries) ...[_head(context, key), for (final r in value) _row(r)],
      if (lately.isNotEmpty) ...[_head(context, 'Out in the last 3 months, not here yet'), for (final r in lately) _row(r)],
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
        label: some.isEmpty ? '$d' : '$d, ${plural(some.length, 'volume')}',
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
      _head(context, shown.isEmpty ? 'Nothing this month' : (day == null ? 'This month' : _date(shown.first.later))),
      for (final r in shown) _row(r),
    ];
  }
}
