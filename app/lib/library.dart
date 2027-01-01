import 'package:material_ui/material_ui.dart';

import 'buy.dart';
import 'decks.dart';
import 'hold.dart';
import 'libraries.dart';
import 'main.dart';
import 'many.dart';
import 'model.dart';
import 'releases.dart';
import 'platforms.dart';
import 'series.dart';
import 'shelf.dart';
import 'shelves.dart';
import 'arrange.dart';
import 'bar.dart';
import 'state.dart';
import 'ui.dart';

class LibraryScreen extends StatelessWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (app.openSeries != null) return const SeriesScreen();
    if (app.showDuplicates) return const DuplicatesScreen();
    if (app.extra.isNotEmpty) {
      return switch (app.extra) {
        'releases' => const ReleasesScreen(),
        'shopping' => const ShoppingScreen(),
        'shelves' => const ShelvesScreen(),
        'gone' => const GoneScreen(),
        final shelf => PlaceScreen(shelf.substring(6)),
      };
    }
    return Column(
      children: [
        if (app.picking)
          PickBar(() => app.searching || !app.grouped ? app.visible : [for (final s in app.visibleSeries) ...s.items])
        else if (app.searching)
          const _SearchBar()
        else if (app.inside)
          const _LibraryBar()
        else
          TitleBar('Library', actions: [const _Sync(), _search(app)]),
        Expanded(
          child: app.searching
              ? _Results(app.query.isEmpty ? const [] : app.visible)
              : !app.inside
              ? const LibrariesView()
              : app.grouped
              ? const SeriesView()
              : _Results(app.visible, shape: app.shape),
        ),
      ],
    );
  }
}

Widget _search(AppState app) => BarButton(Icons.search, 'Search', () => app.go(() => app.searching = true));

class _Sync extends StatelessWidget {
  const _Sync();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return app.syncing
        ? const Padding(
            padding: EdgeInsets.all(12),
            child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
          )
        : BarButton(app.online ? Icons.refresh : Icons.cloud_off, app.online ? 'Refresh' : 'Offline, tap to retry', app.sync);
  }
}

/// One bar does it all, so the shelf gets the height. The Library tab leads back to all libraries.
class _LibraryBar extends StatelessWidget {
  const _LibraryBar();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), l = app.library, filtered = app.filtered;
    return TopBar(
      child: NavigationToolbar(
        leading: BarButton(filtered.isEmpty ? Icons.tune : Icons.filter_alt, 'Sort and filter', () => arrange(context)),
        middleSpacing: 4,
        middle: InkWell(
          onTap: () async {
            final id = await pick(context, 'Library', {for (final l in app.libraries) l.id: '${l.name}  ${app.inLibrary(l).length}'}, l.id);
            if (id != null) app.openLibrary(app.libraries.firstWhere((l) => l.id == id));
          },
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3, // two lines have to fit the bar
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        l.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 17, height: 1.2, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const Icon(Icons.arrow_drop_down, size: 20, semanticLabel: 'Change library'),
                  ],
                ),
                if (filtered.isNotEmpty)
                  Text(
                    'Filtered: $filtered',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.2),
                  ),
              ],
            ),
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (filtered.isNotEmpty)
              TextButton(
                onPressed: () => app.go(app.resetFilters),
                child: const Text('Reset', style: TextStyle(color: Colors.white, fontSize: 16)),
              )
            else
              const _Sync(),
            _search(app),
          ],
        ),
      ),
    );
  }
}

class _SearchBar extends StatelessWidget {
  const _SearchBar();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final look = Look.of(context);
    return TopBar(
      line: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 36,
                child: TextField(
                  autofocus: true,
                  onChanged: (v) => app.go(() => app.query = v),
                  style: TextStyle(fontSize: 16, color: look.text),
                  decoration: InputDecoration(
                    hintText: 'Title, author, platform or barcode',
                    filled: true,
                    fillColor: look.row,
                    prefixIcon: const Icon(Icons.search, size: 20),
                    contentPadding: EdgeInsets.zero,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                  ),
                ),
              ),
            ),
            TextButton(
              onPressed: () => app.go(() {
                app.searching = false;
                app.query = '';
              }),
              child: const Text('Cancel', style: TextStyle(color: Colors.white, fontSize: 16)),
            ),
          ],
        ),
      ),
    );
  }
}

class LibrariesView extends StatelessWidget {
  const LibrariesView({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final look = Look.of(context);
    final review = app.items.where((i) => i.needsReview).length;
    Widget line(IconData icon, String name, int count, void Function() open) => InkWell(
      onTap: () => app.go(open),
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          children: [
            Icon(icon, color: look.dim, size: 26),
            const SizedBox(width: 14),
            Expanded(child: Text(name, style: const TextStyle(fontSize: 17))),
            Text(count == 0 ? '' : '$count', style: TextStyle(fontSize: 17, color: look.dim)),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, color: look.dim, size: 22),
          ],
        ),
      ),
    );
    final unsure = app.libraries.fold(0, (n, l) => n + app.toLookAt(l));
    return ListView(
      padding: const EdgeInsets.only(bottom: 34),
      children: [
        if (app.queue.isNotEmpty) _Notice('${plural(app.queue.length, 'change')} waiting for your server', app.sync),
        if (review > 0)
          _Notice(
            '${plural(review, 'item')} ${review == 1 ? 'needs' : 'need'} a title',
            () => app.go(() {
              app.searching = true;
              app.query = 'unknown item';
            }),
          ),
        if (app.libraries.isNotEmpty) const _Shortcuts(),
        for (final l in app.libraries)
          InkWell(
            onTap: () => app.openLibrary(l),
            onLongPress: () async {
              final v = await pick(context, l.name, const {
                'open': 'Open',
                'edit': 'Name, icon and what goes in it',
                'all': 'Select everything in it',
              }, '');
              if (v == null || !context.mounted) return;
              if (v == 'edit') return showDialog<void>(context: context, builder: (_) => LibraryDialog(app, l));
              app.openLibrary(l);
              if (v == 'all') app.pick(app.inLibrary(l).toList());
            },
            child: Container(
              constraints: const BoxConstraints(minHeight: 66),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: look.row,
                border: Border(bottom: BorderSide(color: look.line)),
              ),
              child: Row(
                children: [
                  Icon(libraryIcon(l.icon), color: look.accent, size: 26),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(_line(app, l), style: TextStyle(fontSize: 14, color: look.dim)),
                      ],
                    ),
                  ),
                  Text('${app.inLibrary(l).length}', style: TextStyle(fontSize: 17, color: look.dim)),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, color: look.dim, size: 22),
                ],
              ),
            ),
          ),
        if (app.defaults['duplicates'] == true && app.duplicates.isNotEmpty)
          line(Icons.copy_all_outlined, 'Duplicates', app.duplicates.length, () => app.showDuplicates = true),
        if (app.defaults['lookLine'] == true && unsure > 0)
          line(
            Icons.fact_check_outlined,
            'Needs a look',
            unsure,
            () => app.go(() {
              app.tab = 2;
              app.page = 'matches';
            }),
          ),
        if (app.defaults['goneLine'] == true && app.goneCount > 0) line(Icons.logout, 'No longer here', app.goneCount, () => app.extra = 'gone'),
        if (app.libraries.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              app.syncing ? 'Getting your libraries' : 'No libraries yet. Add one in Settings, under Libraries.',
              style: TextStyle(fontSize: 16, color: look.dim),
            ),
          ),
      ],
    );
  }

  String _line(AppState app, Library l) {
    final mine = app.inLibrary(l);
    if (mine.isEmpty) return 'Nothing yet';
    if (app.decksIn(l) case final decks when decks.isNotEmpty) {
      return '${plural(decks.length, 'deck')}, ${plural(mine.fold(0, (n, i) => n + i.copyCount), 'card')}';
    }
    if (l.isCard) return '${plural(app.seriesCount(l), 'set')}, ${plural(mine.fold(0, (n, i) => n + i.copyCount), 'card')}';
    final done = '${mine.where((i) => i.status == 'done').length} ${l.status('done').toLowerCase()}';
    final platforms = plural(app.platforms(l).length, 'platform');
    if (l.isHardware) return platforms;
    if (!l.isPrint) return '$platforms, $done';
    return l.view == 'series' ? '${app.seriesCount(l)} series, $done' : done;
  }
}

/// Lists that go across the libraries, side by side so they take one line.
class _Shortcuts extends StatelessWidget {
  const _Shortcuts();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), d = app.defaults, books = app.libraries.any((l) => l.isPrint || l.format == 'game');
    final all = [
      if (books && d['releasesLine'] == true)
        (
          Icons.calendar_month_outlined,
          'Releases',
          'releases',
          app.releases.coming.where((r) => r.mine || r.platform.isNotEmpty || r.state.isNotEmpty).length,
        ),
      if (books && d['shoppingLine'] == true) (Icons.shopping_cart_outlined, 'Shopping list', 'shopping', app.wants.length),
      if (d['shelvesLine'] == true) (Icons.shelves, 'Shelves', 'shelves', app.places.length),
    ];
    if (all.isEmpty) return const SizedBox();
    return Container(
      color: look.row,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: Row(
        children: [
          for (final (icon, name, to, count) in all)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Semantics(
                  button: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => app.go(() => app.extra = to),
                    child: Ink(
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                      decoration: BoxDecoration(
                        border: Border.all(color: look.line),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(icon, color: look.accent, size: 22),
                              if (count > 0)
                                Padding(
                                  padding: const EdgeInsets.only(left: 6),
                                  child: Text('$count', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                                ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: look.dim),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text, this.onTap);
  final String text;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return InkWell(
      onTap: onTap,
      child: Container(
        color: look.dark ? const Color(0xFF2B2108) : const Color(0xFFFFF1D6),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(child: Text(text, style: const TextStyle(fontSize: 15))),
            Icon(Icons.chevron_right, color: look.dim, size: 22),
          ],
        ),
      ),
    );
  }
}

class _Results extends StatelessWidget {
  const _Results(this.list, {this.shape = 'cards'});
  final List<Item> list;
  final String shape;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context),
        size = app.sizeOf(shape),
        parts = app.sectioned ? app.sectionsOf(list) : const <({String name, int from, int count})>[];
    final name = '${app.searching ? 'search' : app.library.id} ${app.by} $shape';
    if (list.isEmpty) return const _Nothing();
    final letter = app.letter, under = letter == null ? null : (int k) => letter(list[k], list[k].isCard ? list[k].title : list[k].group);
    if (shape == 'covers') {
      return CoverShelf(
        name,
        list.length,
        (k) => list[k],
        (k) => touch(context, list[k]),
        onHold: (k) => hold(context, [list[k]]),
        ticked: (k) => app.picking ? app.picked.contains(list[k].id) : null,
        size: size,
        chosen: (k) => app.selectedId == list[k].id,
        letter: under,
        sections: parts,
        platform: app.defaults['platforms'] == true && app.library.format == 'game' ? (k) => list[k].platform : null,
        media: app.defaults['media'] == true && app.library.format == 'game',
        condition: app.defaults['conditions'] == true && app.library.format == 'game',
        ratioIn: app.library.format == 'game' && app.boxed() ? boxRatio : null,
        title: app.library.isHardware ? (k) => (list[k].title, '') : null,
      );
    }
    return Shelf(name, list.length, columns: (w) => lineColumns(w, size), letter: under, sections: parts, (context, k, _) {
      final i = list[k];
      if (shape != 'compact') return ItemRow(i, detailed: shape == 'details', size: size);
      final facts = [if (i.isCard) i.number, i.platform, if (i.status != 'unread') app.library.status(i.status)];
      return LineRow(
        i.heading,
        facts.where((f) => f.isNotEmpty).join(', '),
        () => touch(context, i),
        onHold: () => hold(context, [i]),
        ticked: app.picking ? app.picked.contains(i.id) : null,
        on: app.selectedId == i.id,
      );
    });
  }
}

class _Nothing extends StatelessWidget {
  const _Nothing();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), filtered = !app.searching && app.filtered.isNotEmpty;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(filtered ? 'Nothing matches these filters' : 'Nothing here yet', style: TextStyle(color: Look.of(context).dim, fontSize: 16)),
          if (filtered)
            TextButton(
              onPressed: () => app.go(app.resetFilters),
              child: const Text('Reset filters', style: TextStyle(fontSize: 16)),
            ),
        ],
      ),
    );
  }
}

/// A library as one entry for each series.
class SeriesView extends StatelessWidget {
  const SeriesView({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), list = app.visibleSeries, shape = app.shape, size = app.sizeOf(shape);
    if (list.isEmpty) return const _Nothing();
    // With the preview always there, the first tap shows a series in it and the second opens it. Otherwise one tap opens.
    final looking = app.paneAlways && Pane.of(context);
    bool chosen(Series s) => looking && app.selectedId == null && app.previewed == s.name;
    void open(Series s) {
      if (app.picking) {
        app.pick(s.items);
      } else if (looking && !chosen(s)) {
        app.go(() {
          app.previewed = s.name;
          app.selectedId = app.detail = null;
        });
      } else {
        app.enterSeries(s.name);
      }
    }

    bool? ticked(Series s) => app.picking ? s.items.every((i) => app.picked.contains(i.id)) : null;
    String count(Series s) {
      final set = app.library.isCard ? app.progress(s) : null;
      return set == null ? plural(s.items.length, app.library.noun) : '${set.have} of ${set.of}';
    }

    final l = app.library, wide = l.isCard, more = wide && l.game == 'mtg' && app.by == 'deck' && !app.picking;

    final name = '${app.library.id} series $shape';
    final letter = app.letter, under = letter == null ? null : (int k) => letter(list[k].items.first, list[k].name);
    if (shape == 'covers') {
      return CoverShelf(
        name,
        list.length + (more ? 1 : 0),
        (k) => k < list.length ? list[k].face : null,
        (k) => open(list[k]),
        onHold: (k) => hold(context, list[k].items, name: list[k].name, open: () => app.enterSeries(list[k].name)),
        ticked: (k) => ticked(list[k]),
        size: size,
        grouped: true,
        file: wide ? (k) => app.tile(l, list[k]).isEmpty ? list[k].face.cover : app.tile(l, list[k]) : null,
        title: wide
            ? (k) => k < list.length ? (list[k].name, _about(app, list[k], count(list[k]))) : ('Add a deck', 'One you bought ready to play')
            : null,
        other: (_, w) => _More(w, () => chooseDeck(context, l)),
        badge: !wide && app.defaults['counts'] == true ? (k) => '${list[k].items.length}' : null,
        lacks: app.defaults['lacks'] == true && app.library.isPrint ? (k) => app.toBuy(list[k]).length : null,
        chosen: (k) => chosen(list[k]),
        letter: under,
      );
    }
    return Shelf(name, list.length, columns: (w) => lineColumns(w, size), letter: under, (context, k, _) {
      final s = list[k], lacking = app.toBuy(s);
      if (shape == 'compact') {
        return LineRow(
          s.name,
          count(s),
          () => open(s),
          onHold: () => hold(context, s.items, name: s.name, open: () => app.enterSeries(s.name)),
          ticked: ticked(s),
          on: chosen(s),
          warn: lacking.isEmpty ? '' : '${lacking.length} missing',
        );
      }
      final set = app.library.isCard ? app.progress(s) : null, first = s.items.first;
      final due = app.newer(s).where((l) => !l.out).firstOrNull;
      return CardRow(
        picture: wide
            ? Cover(s.face, width: 92 * size, file: app.tile(l, s).isEmpty ? null : app.tile(l, s), ratio: wideRatio)
            : Cover(s.face, width: 48 * size),
        title: s.name,
        oneLine: shape == 'details',
        on: chosen(s),
        onTap: () => open(s),
        onHold: () => hold(context, s.items, name: s.name, open: () => app.enterSeries(s.name)),
        ticked: ticked(s),
        lines: [
          if (s.deck case final d?) fact(context, d.about),
          if (!app.library.isCard)
            fact(context, shape == 'details' ? [first.creators, first.publisher].where((t) => t.isNotEmpty).join(', ') : first.creators, size: 14),
          if (set != null && set.of > 0) ...[
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(value: set.have / set.of, minHeight: 4, color: look.accent, backgroundColor: look.line),
            ),
          ],
          if (lacking.isNotEmpty) fact(context, 'Missing ${ranges(lacking)}', warn: true),
          if (shape == 'details')
            if ([volumes(s), if (due != null) 'Vol. ${due.volume} due ${due.when}'].where((t) => t.isNotEmpty).join('. ') case final t
                when t.isNotEmpty)
              fact(context, t),
        ],
        end: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(count(s), style: const TextStyle(fontSize: 14)),
            if (s.read > 0) Text('${s.read} ${app.library.status('done').toLowerCase()}', style: TextStyle(fontSize: 13, color: look.dim)),
          ],
        ),
      );
    });
  }
}

/// How much of a deck or set is here.
String _about(AppState app, Series s, String count) => s.loose ? '$count from no deck' : (count.contains(' of ') ? '$count cards' : count);

/// The last place on the shelf, for one more.
class _More extends StatelessWidget {
  const _More(this.width, this.onTap);
  final double width;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Semantics(
      button: true,
      label: 'Add a deck',
      child: InkWell(
        borderRadius: BorderRadius.circular(3),
        onTap: onTap,
        child: Ink(
          decoration: BoxDecoration(
            color: look.row,
            border: Border.all(color: look.line),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Icon(Icons.add, size: width * .26, color: look.accent),
        ),
      ),
    );
  }
}

/// Second copies and things listed twice, with why, so accidental ones are easy to find and part with.
class DuplicatesScreen extends StatelessWidget {
  const DuplicatesScreen({super.key});
  static const _why = [null, '', 'wanted', 'accident'];

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final look = Look.of(context);
    final all = app.duplicates;
    final list = app.why == 0 ? all : all.where((i) => i.duplicate == _why[app.why]).toList();
    return Column(
      children: [
        TitleBar('Duplicates', leading: BackTo('Library', () => app.go(() => app.showDuplicates = false))),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Segments(const ['All', 'Not decided', 'On purpose', 'By accident'], app.why, (i) => app.go(() => app.why = i)),
        ),
        Expanded(
          child: list.isEmpty
              ? Center(
                  child: Text('None here', style: TextStyle(fontSize: 16, color: look.dim)),
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 34),
                  itemCount: list.length,
                  itemBuilder: (context, n) => _DuplicateRow(list[n]),
                ),
        ),
      ],
    );
  }
}

class _DuplicateRow extends StatelessWidget {
  const _DuplicateRow(this.item);
  final Item item;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final look = Look.of(context);
    return InkWell(
      onTap: () => app.select(item.id),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 9, 4, 9),
        decoration: BoxDecoration(
          color: look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          children: [
            Cover(item, width: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    [
                      item.copyCount > 1 ? '${item.copyCount} copies' : 'Listed twice',
                      item.platform.isEmpty ? app.libraryOf(item).name : item.platform,
                    ].join(', '),
                    style: TextStyle(fontSize: 14, color: look.dim),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () => askWhy(context, app, item),
              child: Text(duplicateNames[item.duplicate]!, style: TextStyle(fontSize: 14, color: item.duplicate.isEmpty ? look.accent : look.dim)),
            ),
          ],
        ),
      ),
    );
  }
}

class ReadingScreen extends StatelessWidget {
  const ReadingScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final look = Look.of(context);
    final now = app.items.where((i) => i.status == 'in_progress').toList();
    final done = app.items.where((i) => i.status == 'done' && (i.json['finished_on'] ?? '') != '').toList()
      ..sort((a, b) => (b.json['finished_on'] as String).compareTo(a.json['finished_on'] as String));
    final year = '${DateTime.now().year}';
    final thisYear = done.where((i) => (i.json['finished_on'] as String).startsWith(year)).length;
    Widget head(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 7),
      child: Text(
        t,
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: look.dim),
      ),
    );
    return Column(
      children: [
        const TitleBar('Progress'),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 34),
            children: [
              head('In progress'),
              if (now.isEmpty)
                Container(
                  color: look.row,
                  padding: const EdgeInsets.all(16),
                  child: const Text('Mark something as Reading or Playing and it shows here.', style: TextStyle(fontSize: 15)),
                ),
              for (final i in now) ItemRow(i),
              head('Finished, $thisYear this year'),
              for (final i in done.take(100)) ItemRow(i),
            ],
          ),
        ),
      ],
    );
  }
}
