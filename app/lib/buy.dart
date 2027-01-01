import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'arrange.dart';
import 'bar.dart';
import 'hold.dart';
import 'main.dart';
import 'many.dart';
import 'model.dart';
import 'platforms.dart';
import 'shelf.dart';
import 'state.dart';
import 'ui.dart';
import 'volumes.dart';

/// What a volume's place on the list is called, and how it is marked. Ordered is good news, so it is never yellow.
(IconData, String)? wantMark(String state) => switch (state) {
  'want' => (Icons.shopping_cart_outlined, 'On my list'),
  'ordered' => (Icons.local_shipping_outlined, 'Ordered'),
  _ => null,
};

/// Everything to do with a volume that isn't here: the list, ordering it, and the stores.
/// With [select], it can also be ticked along with others.
Future<void> showVolume(
  BuildContext context,
  Library l,
  String series,
  int volume, {
  Later? later,
  VoidCallback? select,
  String platform = '',
  String cover = '',
  Release? about, // something that isn't from a series here
}) {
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
        final look = Look.of(context), state = app.wantState(l, series, volume, platform: platform);
        final mine = about == null && platform.isEmpty && app.seriesOf(l).any((s) => family(s.name) == family(series));
        Widget row(IconData icon, String text, VoidCallback onTap, {bool on = false}) => ListTile(
          leading: Icon(icon, color: look.accent),
          title: Text(text, style: const TextStyle(fontSize: 16)),
          trailing: on ? Icon(Icons.check, color: look.accent, size: 22) : null,
          onTap: onTap,
        );
        void set(String to) => attempt(
          context,
          () => app.want(l, series, [volume], state == to ? '' : to, platform: platform, cover: cover, released: later?.released ?? ''),
        );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 2),
                  child: Text(volumeName(series, volume), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(switch (later) {
                    final v when !mine => [
                      if (platform.isNotEmpty) platform else l.name,
                      if (v != null && v.when.isNotEmpty) v.out ? 'out since ${v.when}' : 'comes out ${v.when}',
                      if (about != null && about.platform.isNotEmpty) about.kind.toLowerCase(),
                    ].join(', '),
                    null => 'You have the volumes around it, but not this one.',
                    final v when !v.out => 'Comes out ${v.when}.',
                    final v when v.when.isEmpty => 'It is out. You don’t have it yet.',
                    final v => 'Out since ${v.when}. You don’t have it yet.',
                  }, style: TextStyle(fontSize: 15, color: look.dim)),
                ),
                row(Icons.shopping_cart_outlined, 'On my shopping list', () => set('want'), on: state == 'want'),
                row(Icons.local_shipping_outlined, later?.out ?? true ? 'Ordered' : 'Pre-ordered', () => set('ordered'), on: state == 'ordered'),
                for (final id in app.shopsFor(platform))
                  row(
                    Icons.open_in_new,
                    'Find it at ${stores[id]!.name}',
                    () => visit(context, id, shopFor(l, series, volume, platform: platform), game: platform.isNotEmpty),
                  ),
                if (about != null && about.url.isNotEmpty)
                  row(
                    Icons.info_outline,
                    'More about it at ${about.source.split(', ').last}',
                    () => attempt(context, () => launchUrl(Uri.parse(about.url), mode: LaunchMode.externalApplication)),
                  ),
                if (mine) row(Icons.edit_outlined, 'Correct this volume', () => fixVolume(context, l, series, volume)),
                if (select != null)
                  row(Icons.check_circle_outline, 'Select several', () {
                    Navigator.pop(context);
                    select();
                  }),
                const SizedBox(height: 10),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// A plain search, as anyone would type it. Nobody earns anything from these links.
Future<void> visit(BuildContext context, String store, String words, {bool game = false}) => attempt(context, () async {
  final url = Uri.parse((game ? stores[store]!.games : stores[store]!.search).replaceFirst('%s', Uri.encodeComponent(words)));
  if (!await launchUrl(url, mode: LaunchMode.externalApplication)) throw ApiError('This phone couldn’t open ${stores[store]!.name}.');
});

/// Straight to the store when there is one, else ask which.
Future<void> goShopping(BuildContext context, Library l, String series, int volume, {String platform = ''}) async {
  final shops = AppScope.of(context).shopsFor(platform), words = shopFor(l, series, volume, platform: platform);
  if (shops.isEmpty) return;
  final to = shops.length == 1 ? shops.first : await pick<String>(context, 'Find it at', {for (final id in shops) id: stores[id]!.name}, '');
  if (to != null && context.mounted) await visit(context, to, words, game: platform.isNotEmpty);
}

Widget listHead(BuildContext context, String t) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 18, 16, 7),
  child: Text(
    t,
    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Look.of(context).dim),
  ),
);

Widget listEmpty(BuildContext context, String t) => Padding(
  padding: const EdgeInsets.all(24),
  child: Text(
    t,
    textAlign: TextAlign.center,
    style: TextStyle(fontSize: 16, height: 1.4, color: Look.of(context).dim),
  ),
);

/// One line of the list, with what is known about it.
typedef _Wanted = ({Library library, String name, int volume, String platform, String cover, String state, Later? later});

/// What to buy, then what is on its way, in the view the person chose.
class ShoppingScreen extends StatelessWidget {
  const ShoppingScreen({super.key});
  static String _id(_Wanted w) => '${w.library.id}|${w.name}|${w.volume}|${w.platform}';

  List<_Wanted> _all(AppState app) {
    final byLibrary = {for (final l in app.libraries) l.id: l}, wants = app.wants;
    final series = {
      for (final id in {for (final w in wants) w['library_id'] as String})
        if (byLibrary[id] case final l?)
          for (final s in app.seriesOf(l)) '$id|${family(s.name)}': s,
    };
    final all = <_Wanted>[
      for (final w in wants)
        if (byLibrary[w['library_id']] case final l?)
          () {
            final s = series['${w['library_id']}|${w['family']}'], v = w['volume'] as int;
            return (
              library: l,
              name: s?.name ?? w['series'] as String,
              volume: v,
              platform: '${w['platform'] ?? ''}',
              cover: '${w['cover'] ?? ''}',
              state: w['state'] as String,
              later: (s == null ? null : app.laterOf(l, s, v)) ?? ('${w['released'] ?? ''}'.isEmpty ? null : Later(w)),
            );
          }(),
    ];
    return all..sort((a, b) {
      if (a.state != b.state) return a.state == 'want' ? -1 : 1;
      final c = ordered(a.name).compareTo(ordered(b.name));
      return c != 0 ? c : a.volume.compareTo(b.volume);
    });
  }

  Future<void> _mark(BuildContext context, AppState app, List<_Wanted> some, String state) => attempt(context, () async {
    for (final w in some) {
      await app.want(w.library, w.name, [w.volume], state, platform: w.platform, cover: w.cover, released: w.later?.released ?? '');
    }
    app.go(app.ticked.clear);
  });

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), all = _all(app), shape = app.defaults['shopShape'] as String, ticked = app.ticked;
    final size = app.sizeOf(shape, shop: true), some = all.where((w) => ticked.contains(_id(w))).toList();
    void tick(_Wanted w) => app.go(() => ticked.contains(_id(w)) ? ticked.remove(_id(w)) : ticked.add(_id(w)));
    void open(_Wanted w) => ticked.isNotEmpty
        ? tick(w)
        : showVolume(context, w.library, w.name, w.volume, later: w.later, platform: w.platform, cover: w.cover, select: () => tick(w));
    String when(_Wanted w) => w.later != null && !w.later!.out ? w.later!.when : '';
    bool? on(_Wanted w) => ticked.isEmpty ? null : ticked.contains(_id(w));
    final n = all.where((w) => w.state == 'want').length;
    final parts = [if (n > 0) (name: 'To buy', from: 0, count: n), if (n < all.length) (name: 'Ordered', from: n, count: all.length - n)];

    final Widget body = all.isEmpty
        ? listEmpty(
            context,
            'Nothing here yet. Open a series and touch a missing volume to put it on this list. It leaves the list when you scan it.',
          )
        : shape == 'covers'
        ? Shelf(
            'shopping covers',
            all.length,
            columns: (w) => (w / (112 * size)).round().clamp(1, 24),
            tall: (w, _) => w * 1.48 + 4 + MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5).scale(17),
            gap: app.layout('gap'),
            edge: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            sections: parts,
            (context, k, w) => _WantedCover(
              all[k],
              w,
              [
                if (all[k].volume > 0) 'Vol. ${all[k].volume}' else if (all[k].platform.isNotEmpty) platformOf(all[k].platform).short,
                if (when(all[k]).isNotEmpty) when(all[k]).split(', ').first,
              ].join(', '),
              ticked: on(all[k]),
              onTap: () => open(all[k]),
            ),
          )
        : Shelf('shopping $shape', all.length, columns: (w) => lineColumns(w, size), sections: parts, (context, k, _) {
            final w = all[k], due = when(w);
            if (shape == 'compact') {
              return LineRow(volumeName(w.name, w.volume), due.isEmpty ? '' : due, () => open(w), onHold: () => open(w), ticked: on(w));
            }
            return CardRow(
              picture: VolumeCover(w.cover, width: 48 * size),
              title: volumeName(w.name, w.volume),
              ticked: on(w),
              onTap: () => open(w),
              onHold: () => open(w),
              lines: [
                fact(context, [if (w.platform.isEmpty) w.library.name else w.platform, if (due.isNotEmpty) 'comes out $due'].join(', '), size: 14),
              ],
              end: w.state != 'want' || ticked.isNotEmpty
                  ? null
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Ordered',
                          icon: Icon(Icons.local_shipping_outlined, color: look.accent, size: 22),
                          onPressed: () => _mark(context, app, [w], 'ordered'),
                        ),
                        if (app.shopsFor(w.platform).isNotEmpty)
                          IconButton(
                            tooltip: 'Find it in a store',
                            icon: Icon(Icons.open_in_new, color: look.accent, size: 22),
                            onPressed: () => goShopping(context, w.library, w.name, w.volume, platform: w.platform),
                          ),
                      ],
                    ),
            );
          });
    return Column(
      children: [
        if (ticked.isEmpty)
          TitleBar('Shopping list', leading: BackTo('Library', app.leaveExtra), actions: [BarButton(Icons.tune, 'View', () => _view(context))])
        else
          TopBar(
            color: look.dark ? const Color(0xFF16293D) : look.accent,
            child: Row(
              children: [
                BarButton(Icons.close, 'Stop selecting', () => app.go(ticked.clear)),
                Expanded(
                  child: Text(
                    '${some.length} selected',
                    maxLines: 1,
                    style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                ),
                BarButton(Icons.select_all, 'Select all', () => app.go(() => ticked.addAll(all.map(_id)))),
                BarButton(Icons.local_shipping_outlined, 'Ordered', () => _mark(context, app, some, 'ordered')),
                BarButton(Icons.remove_shopping_cart_outlined, 'Take off the list', () => _mark(context, app, some, '')),
              ],
            ),
          ),
        Expanded(child: body),
      ],
    );
  }

  /// How the list looks. Every tap shows right away behind the sheet.
  Future<void> _view(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    backgroundColor: Look.of(context).sheet,
    barrierColor: Colors.black26,
    constraints: const BoxConstraints(maxWidth: 520),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
    builder: (context) {
      final app = AppScope.of(context), shape = app.defaults['shopShape'] as String;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              listHead(context, 'Show as'),
              Chips(
                const {'covers': 'Covers only', 'cards': 'Cards', 'compact': 'Compact'},
                (k) => shape == k,
                (k) => app.setDefault('shopShape', k),
              ),
              if (shape != 'compact') ...[
                listHead(context, app.defaults['folds'] != true ? 'Size' : (app.large ? 'Size, on the inner screen' : 'Size, on the outer screen')),
                SizeSlider(shape, shop: true),
              ],
            ],
          ),
        ),
      );
    },
  );
}

/// Where a cover would be.
Widget _plate(Look look, double width, Widget child) => SizedBox(
  width: width,
  height: width * 1.48,
  child: DecoratedBox(
    decoration: BoxDecoration(
      color: look.dark ? const Color(0xFF17191B) : const Color(0xFFE6E8EB),
      border: Border.all(color: look.line),
      borderRadius: BorderRadius.circular(3),
    ),
    child: Padding(padding: EdgeInsets.all(width * .09), child: child),
  ),
);

/// A wanted volume as its cover. Without one yet, its name stands there instead.
class _WantedCover extends StatelessWidget {
  const _WantedCover(this.it, this.width, this.under, {required this.ticked, required this.onTap});
  final _Wanted it;
  final double width;
  final String under;
  final bool? ticked;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Semantics(
      button: true,
      label: '${volumeName(it.name, it.volume)}${it.state == 'ordered' ? ', ordered' : ''}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onTap,
        child: Column(
          children: [
            Ticked(
              ticked,
              child: Stack(
                children: [
                  _plate(
                    look,
                    width,
                    MediaQuery.withNoTextScaling(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              it.name,
                              maxLines: 5,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: width * .125, height: 1.2, fontWeight: FontWeight.w600),
                            ),
                          ),
                          Text(
                            it.volume > 0 ? '${it.volume}' : '',
                            style: TextStyle(fontSize: width * .3, height: 1, fontWeight: FontWeight.w700, color: look.dim),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (it.cover.isNotEmpty) VolumeCover(it.cover, width: width),
                ],
              ),
            ),
            const SizedBox(height: 3),
            Text(
              under,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5),
              style: TextStyle(fontSize: 12, height: 1.3, color: look.dim),
            ),
          ],
        ),
      ),
    );
  }
}
