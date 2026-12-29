import 'package:material_ui/material_ui.dart';

import 'cards.dart';
import 'main.dart';
import 'model.dart';
import 'reader.dart';
import 'state.dart';
import 'ui.dart';

String plural(int n, String one, [String? many]) => '$n ${n == 1 ? one : many ?? '${one}s'}';

class LibraryScreen extends StatelessWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (app.openSeries != null) return const SeriesScreen();
    if (app.showDuplicates) return const DuplicatesScreen();
    return Column(
      children: [
        if (app.searching)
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
    final app = AppScope.of(context), look = Look.of(context), l = app.library, filtered = app.filtered;
    return Container(
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
      decoration: BoxDecoration(
        color: look.bar,
        border: look.dark ? Border(bottom: BorderSide(color: look.line)) : null,
      ),
      child: IconTheme(
        data: const IconThemeData(color: Colors.white, size: 24),
        child: SizedBox(
          height: 48,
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
        ),
      ),
    );
  }
}

/// Sort on top, then how things look, then filters. Every tap shows right away behind the sheet.
Future<void> arrange(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Look.of(context).sheet,
  barrierColor: Colors.black26,
  constraints: const BoxConstraints(maxWidth: 520),
  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
  builder: (_) => const _Arrange(),
);

class _Arrange extends StatelessWidget {
  const _Arrange();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), l = app.library;
    final platforms = app.platforms(l), played = !l.isCard && !l.isHardware;
    Widget head(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Text(
        t,
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: look.dim),
      ),
    );
    Widget choices(Map<String, String> all, bool Function(String k) on, void Function(String k) tap) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final MapEntry(:key, :value) in all.entries)
            Semantics(
              button: true,
              selected: on(key),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => tap(key),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: on(key) ? look.accent : look.row,
                    border: Border.all(color: on(key) ? look.accent : look.line),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    value,
                    style: TextStyle(
                      fontSize: 15,
                      color: on(key) ? (look.dark ? Colors.black : Colors.white) : look.text,
                      fontWeight: on(key) ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    void flip(Set<String> set, String k) => app.go(() => set.contains(k) ? set.remove(k) : set.add(k));
    return SingleChildScrollView(
      padding: EdgeInsets.only(bottom: 16 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          head('Sort by'),
          choices(
            {
              'title': l.isPrint ? 'Series' : 'Name',
              'creator': l.isPrint
                  ? 'Author'
                  : l.isCard
                  ? 'Artist'
                  : 'Developer',
              if (platforms.length > 1) 'platform': 'Platform',
              'added': 'Newest first',
            },
            (k) => app.sort == k,
            (k) => app.go(() => app.sort = k),
          ),
          head('Show as'),
          choices(
            {'cards': l.isCard ? 'Details' : 'Cards', 'covers': 'Covers only', 'compact': 'Compact'},
            (k) => app.shape == k,
            (k) => app.show(shape: k),
          ),
          if (l.isPrint || l.isCard) ...[
            const SizedBox(height: 8),
            choices(
              {'yes': l.isCard ? 'By set' : 'By series', 'no': l.isCard ? 'Every card' : 'Every volume'},
              (k) => app.grouped == (k == 'yes'),
              (k) => app.show(grouped: k == 'yes'),
            ),
          ],
          if (played || platforms.length > 1) head('Filter'),
          if (played)
            choices(
              {
                for (final s in const ['unread', 'in_progress', 'done']) s: l.status(s),
                if (l.isPrint) 'gaps': 'Missing volumes',
              },
              (k) => k == 'gaps' ? app.onlyGaps : app.statuses.contains(k),
              (k) => k == 'gaps' ? app.go(() => app.onlyGaps = !app.onlyGaps) : flip(app.statuses, k),
            ),
          if (platforms.length > 1) ...[
            const SizedBox(height: 8),
            choices({for (final p in platforms) p: p}, app.onPlatforms.contains, (k) => flip(app.onPlatforms, k)),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: app.filtered.isEmpty ? null : () => app.go(app.resetFilters),
                  child: const Text('Reset filters', style: TextStyle(fontSize: 16)),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Done', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Covers and nothing else.
Widget _covers(BuildContext context, int count, double ratio, Item Function(int) item, void Function(int) tap, {String Function(int)? badge}) {
  final app = AppScope.of(context), look = Look.of(context);
  return LayoutBuilder(
    builder: (context, box) {
      final n = (box.maxWidth / 112).floor().clamp(3, 9), w = (box.maxWidth - 16 - (n - 1) * 6) / n;
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 34),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: n,
          crossAxisSpacing: 6,
          mainAxisSpacing: 6,
          mainAxisExtent: w * ratio,
        ),
        itemCount: count,
        itemBuilder: (_, k) => Semantics(
          button: true,
          label: badge == null ? item(k).heading : item(k).group,
          child: GestureDetector(
            onTap: () => tap(k),
            child: Stack(
              children: [
                Container(
                  foregroundDecoration: badge == null && app.selectedId == item(k).id
                      ? BoxDecoration(
                          border: Border.all(color: look.accent, width: 3),
                          borderRadius: BorderRadius.circular(3),
                        )
                      : null,
                  child: Cover(item(k), width: w),
                ),
                if (badge != null)
                  Positioned(
                    right: 4,
                    bottom: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .75), borderRadius: BorderRadius.circular(6)),
                      child: Text(
                        badge(k),
                        style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// One line with no picture.
class _Line extends StatelessWidget {
  const _Line(this.name, this.end, this.onTap, {this.on = false, this.warn = ''});
  final String name, end, warn;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          color: on ? Color.alphaBlend(look.accent.withValues(alpha: .14), look.row) : look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 5,
              child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
            ),
            const SizedBox(width: 10),
            Flexible(
              flex: 4,
              child: Text.rich(
                TextSpan(
                  children: [
                    if (warn.isNotEmpty)
                      TextSpan(
                        text: '$warn  ',
                        style: TextStyle(color: look.warn),
                      ),
                    TextSpan(text: end),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: TextStyle(fontSize: 14, color: look.dim),
              ),
            ),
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
    return ColoredBox(
      color: look.bar,
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, MediaQuery.paddingOf(context).top + 6, 4, 6),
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
        for (final l in app.libraries)
          InkWell(
            onTap: () => app.openLibrary(l),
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
          InkWell(
            onTap: () => app.go(() => app.showDuplicates = true),
            child: Container(
              constraints: const BoxConstraints(minHeight: 56),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: look.row,
                border: Border(bottom: BorderSide(color: look.line)),
              ),
              child: Row(
                children: [
                  Icon(Icons.copy_all_outlined, color: look.dim, size: 26),
                  const SizedBox(width: 14),
                  const Expanded(child: Text('Duplicates', style: TextStyle(fontSize: 17))),
                  Text('${app.duplicates.length}', style: TextStyle(fontSize: 17, color: look.dim)),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, color: look.dim, size: 22),
                ],
              ),
            ),
          ),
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
    if (l.isCard) return '${plural(app.seriesCount(l), 'set')}, ${plural(mine.fold(0, (n, i) => n + i.copyCount), 'card')}';
    final done = '${mine.where((i) => i.status == 'done').length} ${l.status('done').toLowerCase()}';
    final platforms = plural(app.platforms(l).length, 'platform');
    if (l.isHardware) return platforms;
    if (!l.isPrint) return '$platforms, $done';
    return l.view == 'series' ? '${app.seriesCount(l)} series, $done' : done;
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
    final app = AppScope.of(context);
    if (list.isEmpty) return const _Nothing();
    if (shape == 'covers') return _covers(context, list.length, app.library.coverRatio, (k) => list[k], (k) => app.select(list[k].id));
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 34),
      itemCount: list.length,
      itemBuilder: (_, k) {
        final i = list[k];
        if (shape == 'cards') return ItemRow(i);
        final facts = [if (i.isCard) i.number, i.platform, if (i.status != 'unread') app.library.status(i.status)];
        return _Line(i.heading, facts.where((f) => f.isNotEmpty).join(', '), () => app.select(i.id), on: app.selectedId == i.id);
      },
    );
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

class ItemRow extends StatelessWidget {
  const ItemRow(this.item, {super.key});
  final Item item;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final look = Look.of(context);
    final facts = [
      if (item.isCard) item.number,
      if (item.finish.isNotEmpty) item.finishName,
      if (item.platform.isNotEmpty) item.platform,
      if (item.pages != null) '${item.pages} pages',
      if (item.copyCount > 1) '${item.copyCount} copies',
    ];
    return InkWell(
      onTap: () => app.select(item.id),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
        decoration: BoxDecoration(
          color: app.selectedId == item.id ? Color.alphaBlend(look.accent.withValues(alpha: .14), look.row) : look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Cover(item, width: 48),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.heading,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.2),
                  ),
                  if ((item.isCard ? item.series : item.creators) case final under when under.isNotEmpty)
                    Text(
                      under,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, color: look.dim, height: 1.4),
                    ),
                  if (facts.isNotEmpty) Text(facts.join(', '), style: TextStyle(fontSize: 13, color: look.dim, height: 1.4)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                StatusMark(item),
                if (item.rating != null) Padding(padding: const EdgeInsets.only(top: 6), child: Stars(item.rating)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class SeriesView extends StatelessWidget {
  const SeriesView({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final look = Look.of(context);
    final list = app.visibleSeries;
    void open(Series s) => s.items.length == 1 && s.items.first.volume == null ? app.select(s.items.first.id) : app.go(() => app.openSeries = s.name);
    if (list.isEmpty) return const _Nothing();
    if (app.shape == 'covers') {
      return _covers(
        context,
        list.length,
        app.library.coverRatio,
        (k) => list[k].items.first,
        (k) => open(list[k]),
        badge: (k) => '${list[k].items.length}',
      );
    }
    if (app.shape == 'compact') {
      return ListView.builder(
        padding: const EdgeInsets.only(bottom: 34),
        itemCount: list.length,
        itemBuilder: (_, k) {
          final s = list[k], set = app.library.isCard ? app.progress(s) : null;
          return _Line(
            s.name,
            set == null ? plural(s.items.length, app.library.noun) : '${set.have} of ${set.of}',
            () => open(s),
            warn: s.missing.isEmpty || app.defaults['missing'] != true ? '' : '${s.missing.length} missing',
          );
        },
      );
    }
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 34),
            itemCount: list.length,
            itemBuilder: (_, n) {
              final s = list[n];
              final miss = app.defaults['missing'] == true ? s.missing : const <int>[];
              final set = app.library.isCard ? app.progress(s) : null;
              return InkWell(
                onTap: () => open(s),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
                  decoration: BoxDecoration(
                    color: look.row,
                    border: Border(bottom: BorderSide(color: look.line)),
                  ),
                  child: Row(
                    children: [
                      Cover(s.items.first, width: 48),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.2),
                            ),
                            if (!app.library.isCard)
                              Text(
                                s.items.first.creators,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 14, color: look.dim, height: 1.4),
                              ),
                            if (set != null && set.of > 0) ...[
                              const SizedBox(height: 7),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(2),
                                child: LinearProgressIndicator(
                                  value: set.have / set.of,
                                  minHeight: 4,
                                  color: look.accent,
                                  backgroundColor: look.line,
                                ),
                              ),
                            ],
                            if (miss.isNotEmpty)
                              Text(
                                'Missing ${ranges(miss)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 13, height: 1.4, color: look.warn),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            set == null ? plural(s.items.length, app.library.noun) : '${set.have} of ${set.of}',
                            style: const TextStyle(fontSize: 14),
                          ),
                          if (s.read > 0)
                            Text('${s.read} ${app.library.status('done').toLowerCase()}', style: TextStyle(fontSize: 13, color: look.dim)),
                        ],
                      ),
                      Icon(Icons.chevron_right, color: look.dim, size: 22),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Every volume number in one series, so gaps are obvious in a shop.
class SeriesScreen extends StatelessWidget {
  const SeriesScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final look = Look.of(context);
    final s = app.seriesOf(app.library).where((s) => family(s.name) == family(app.openSeries!)).firstOrNull ?? Series(app.openSeries!, []);
    final miss = s.missing;
    final set = app.library.isCard && s.items.isNotEmpty ? app.progress(s) : null;
    final cells = <(num, Object?)>[
      for (final i in s.items) (i.place, i),
      for (final n in miss) (n, null),
      if (app.showGaps)
        for (final p in set?.missing ?? const <Print>[]) (p.digits, p),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return Column(
      children: [
        TitleBar(
          s.name,
          leading: BackTo(app.library.name, () => app.go(() => app.openSeries = null)),
          actions: [
            BarButton(Icons.drive_file_move_outline, 'Move to another library', () async {
              final to = await pick(context, 'Move to', {for (final l in app.libraries) l.id: l.name}, app.library.id);
              if (to == null || to == app.library.id || !context.mounted) return;
              if (await attempt(context, () => app.move(s.items, to))) app.go(() => app.openSeries = null);
            }),
          ],
        ),
        Container(
          width: double.infinity,
          color: look.row,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: set != null
              ? Row(
                  children: [
                    Expanded(
                      child: Text('${set.have} of ${set.of} cards', style: TextStyle(fontSize: 15, color: look.dim)),
                    ),
                    if (set.missing.isNotEmpty)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => app.go(() => app.showGaps = !app.showGaps),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            app.showGaps ? 'Hide missing' : 'Show ${set.missing.length} missing',
                            style: TextStyle(fontSize: 15, color: look.accent, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                  ],
                )
              : Text(
                  '${plural(s.items.length, app.library.noun)} owned${app.library.isCard ? '' : ', ${s.read} ${app.library.status('done').toLowerCase()}'}${miss.isEmpty ? '' : '. Missing ${ranges(miss)}.'}',
                  style: TextStyle(fontSize: 15, color: look.dim),
                ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final n = (box.maxWidth / 90).floor().clamp(4, 9);
              final w = (box.maxWidth - 24 - (n - 1) * 8) / n;
              return GridView.builder(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 34),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: n,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 10,
                  mainAxisExtent: w * app.library.coverRatio + 20,
                ),
                itemCount: cells.length,
                itemBuilder: (_, i) {
                  final (vol, what) = cells[i];
                  if (what is Print) return _Gap(what, w);
                  final item = what as Item?;
                  return GestureDetector(
                    onTap: item == null ? null : () => app.select(item.id),
                    child: Column(
                      children: [
                        if (item == null)
                          Container(
                            width: w,
                            height: w * 1.48,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              border: Border.all(color: look.dim.withValues(alpha: .6)),
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: Text(
                              '${vol.toInt()}',
                              style: TextStyle(fontSize: w * .3, color: look.dim),
                            ),
                          )
                        else
                          Cover(item, width: w),
                        SizedBox(
                          height: 18,
                          child: item == null
                              ? Text('Missing', style: TextStyle(fontSize: 12, color: look.dim))
                              : item.isCard
                              ? Text(item.number.split(' ').last, maxLines: 1, style: TextStyle(fontSize: 12, color: look.dim))
                              : item.status == 'unread'
                              ? null
                              : Icon(item.status == 'done' ? Icons.check : Icons.bookmark, size: 15, color: look.accent),
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

/// A card still missing from a set.
class _Gap extends StatelessWidget {
  const _Gap(this.card, this.width);
  final Print card;
  final double width;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return GestureDetector(
      onTap: () => showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(card.name, style: const TextStyle(fontSize: 18)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CardPicture(card.code, 200, name: card.name),
              const SizedBox(height: 10),
              Text(
                '${card.label}, ${card.set.name}',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: look.dim),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Close')),
            TextButton(
              onPressed: () {
                AppScope.of(context).toTray(TrayCard(card));
                Navigator.pop(d);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('In your scan list. Open Scan to add it.')));
              },
              child: const Text('I have this'),
            ),
          ],
        ),
      ),
      child: Column(
        children: [
          Container(
            width: width,
            height: width * 1.396,
            alignment: Alignment.center,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              border: Border.all(color: look.dim.withValues(alpha: .6)),
              borderRadius: BorderRadius.circular(3),
            ),
            child: Text(
              card.name,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              textScaler: TextScaler.noScaling,
              style: TextStyle(fontSize: width * .115, color: look.dim),
            ),
          ),
          SizedBox(
            height: 18,
            child: Text(card.number, maxLines: 1, style: TextStyle(fontSize: 12, color: look.dim)),
          ),
        ],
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
