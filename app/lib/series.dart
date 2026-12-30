import 'package:material_ui/material_ui.dart';

import 'arrange.dart';
import 'cards.dart';
import 'main.dart';
import 'model.dart';
import 'reader.dart';
import 'shelf.dart';
import 'ui.dart';

/// "Vol. 1–18", whatever is here.
String volumes(Series s) {
  final have = {
    for (final i in s.items)
      if (i.volume != null) i.volume!.floor(),
  }.toList()..sort();
  return have.isEmpty ? '' : 'Vol. ${ranges(have)}';
}

/// The inside of one series: what is here, what is missing between, and what came out since.
class SeriesScreen extends StatelessWidget {
  const SeriesScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context);
    final s = app.seriesOf(app.library).where((s) => family(s.name) == family(app.openSeries!)).firstOrNull ?? Series(app.openSeries!, []);
    final set = app.library.isCard && s.items.isNotEmpty ? app.progress(s) : null;
    final later = app.newer(s), lacking = app.lacking(s), shape = app.inShape, size = app.sizeOf(shape, inside: true);
    final cells = <(num, Object)>[
      for (final i in s.items) (i.place, i),
      if (app.defaults['missing'] == true)
        for (final n in s.missing) (n, n),
      for (final l in later) (l.volume, l),
      if (app.showGaps)
        for (final p in set?.missing ?? const <Print>[]) (p.digits, p),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    if (app.defaults['inOrder'] == 'down') cells.setAll(0, cells.reversed.toList());
    String why(Object c) => c is Later && !c.out ? c.when : 'Missing';

    Widget body;
    if (shape == 'covers') {
      body = CoverShelf(
        '${app.library.id} ${s.name} covers',
        cells.length,
        (k) => cells[k].$2 is Item ? cells[k].$2 as Item : null,
        (k) => app.select((cells[k].$2 as Item).id),
        size: size * .82,
        chosen: (k) => cells[k].$2 is Item && app.selectedId == (cells[k].$2 as Item).id,
        other: (k, w) => switch (cells[k].$2) {
          final Print p => CardGap(p, w),
          final c => VolumeGap(cells[k].$1.toInt(), w, faint: c is Later && !c.out),
        },
        under: (k) => switch (cells[k].$2) {
          final Item i when i.isCard => _under(context, i.number.split(' ').last),
          final Item i => i.status == 'unread' ? null : Icon(i.status == 'done' ? Icons.check : Icons.bookmark, size: 15, color: look.accent),
          final Print p => _under(context, p.number),
          final c => _under(context, why(c), warn: why(c) == 'Missing'),
        },
      );
    } else {
      body = Shelf('${app.library.id} ${s.name} $shape', cells.length, columns: (w) => lineColumns(w, size), (context, k, _) {
        final (n, c) = cells[k];
        if (c is Item && shape == 'compact') {
          return LineRow(
            c.heading,
            c.isCard ? c.number : (c.status == 'unread' ? '' : app.library.status(c.status)),
            () => app.select(c.id),
            on: app.selectedId == c.id,
          );
        }
        if (c is Item) return ItemRow(c, detailed: shape == 'details', size: size);
        final name = c is Print ? c.name : '${s.name}, Vol. ${n.toInt()}', out = c is! Later || c.out;
        void show() => showDialog<void>(context: context, builder: (_) => c is Print ? CardGapDialog(c) : _GapDialog(name, c is Later ? c : null));
        if (shape == 'compact') return LineRow(name, out ? '' : why(c), show, warn: out ? 'Missing' : '', faint: true);
        final w = 48 * size;
        return CardRow(
          picture: c is Print ? SizedBox(width: w, height: w * app.library.coverRatio, child: CardGap(c, w)) : VolumeGap(n.toInt(), w, faint: !out),
          title: name,
          onTap: show,
          lines: [
            fact(context, out ? 'Missing' : 'Due ${why(c)}', size: 14, warn: out),
            if (c is Later && out && c.when.isNotEmpty) fact(context, 'Out since ${c.when}'),
            if (c is Print) fact(context, c.label),
          ],
        );
      });
    }

    final due = later.where((l) => !l.out).firstOrNull;
    return Column(
      children: [
        TitleBar(
          s.name,
          leading: BackTo(app.library.name, app.leaveSeries),
          actions: [
            BarButton(Icons.tune, 'View', () => arrange(context, inside: true)),
            BarButton(Icons.drive_file_move_outline, 'Move to another library', () async {
              final to = await pick(context, 'Move to', {for (final l in app.libraries) l.id: l.name}, app.library.id);
              if (to == null || to == app.library.id || !context.mounted) return;
              if (await attempt(context, () => app.move(s.items, to))) app.leaveSeries();
            }),
          ],
        ),
        Container(
          width: double.infinity,
          color: look.row,
          padding: const EdgeInsets.fromLTRB(16, 9, 16, 9),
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
                  [
                    '${plural(s.items.length, app.library.noun)} owned${app.library.isCard ? '' : ', ${s.read} ${app.library.status('done').toLowerCase()}'}',
                    if (lacking.isNotEmpty) 'Missing ${ranges(lacking)}',
                    if (due != null) 'Vol. ${due.volume} due ${due.when}',
                  ].join('. '),
                  style: TextStyle(fontSize: 15, color: look.dim),
                ),
        ),
        Expanded(child: body),
      ],
    );
  }
}

Widget _under(BuildContext context, String text, {bool warn = false}) => Text(
  text,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
  textScaler: TextScaler.noScaling,
  style: TextStyle(fontSize: 12, color: warn ? Look.of(context).warn : Look.of(context).dim),
);

/// The place of a volume that isn't here.
class VolumeGap extends StatelessWidget {
  const VolumeGap(this.volume, this.width, {super.key, this.faint = false});
  final int volume;
  final double width;
  final bool faint; // not out yet
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Container(
      width: width,
      height: width * AppScope.of(context).library.coverRatio,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: faint ? null : Look.missing.withValues(alpha: look.dark ? .1 : .25),
        border: Border.all(color: faint ? look.dim.withValues(alpha: .3) : look.warn),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        '$volume',
        textScaler: TextScaler.noScaling,
        style: TextStyle(fontSize: width * .32, color: faint ? look.dim.withValues(alpha: .5) : look.warn),
      ),
    );
  }
}

class _GapDialog extends StatelessWidget {
  const _GapDialog(this.name, this.later);
  final String name;
  final Later? later;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(name, style: const TextStyle(fontSize: 18)),
    content: Text(switch (later) {
      null => 'You have the volumes around it, but not this one.',
      final l when l.out => '${l.when.isEmpty ? 'It is out' : 'Out since ${l.when}'}. You don’t have it yet.',
      final l => 'Announced for ${l.when}.',
    }, style: const TextStyle(fontSize: 16)),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
  );
}

/// A summary of one series, beside the list.
class SeriesPane extends StatefulWidget {
  const SeriesPane(this.series, {super.key});
  final Series series;
  @override
  State<SeriesPane> createState() => _SeriesPaneState();
}

class _SeriesPaneState extends State<SeriesPane> {
  String about = '';
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    final app = AppScope.of(context), first = widget.series.items.first;
    // The list on the phone has no descriptions, so the first volume's comes from the server. Offline there is none.
    app.call('GET', '/api/items/${first.id}').then((j) {
      if (mounted) setState(() => about = j is Map ? '${j['description'] ?? ''}' : '');
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), s = widget.series, first = s.items.first;
    final set = app.library.isCard ? app.progress(s) : null,
        later = app.newer(s),
        years = {
          for (final i in s.items)
            if (i.released.length >= 4) i.released.split(RegExp('[-, ]')).firstWhere((p) => p.length == 4, orElse: () => ''),
        }..remove('');
    final span = years.toList()..sort();
    Widget row(String label, String value, {bool warn = false}) => Container(
      constraints: const BoxConstraints(minHeight: 46),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: BoxDecoration(
        color: look.row,
        border: Border(bottom: BorderSide(color: look.line)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(child: Text(label, style: const TextStyle(fontSize: 16))),
          const SizedBox(width: 20),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 16, color: warn ? look.warn : look.dim),
            ),
          ),
        ],
      ),
    );
    final gaps = app.defaults['missing'] == true ? s.missing : const <int>[], out = later.where((l) => l.out), due = later.where((l) => !l.out);
    return Column(
      children: [
        TitleBar(app.library.name, leading: app.paneAlways ? null : BarButton(Icons.close, 'Close preview', () => app.go(() => app.paneShut = true))),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 40),
            children: [
              Container(
                color: look.row,
                padding: const EdgeInsets.all(16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Cover(s.face, width: 112),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(s.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.2)),
                          if (first.creators.isNotEmpty && !app.library.isCard)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(first.creators, style: const TextStyle(fontSize: 15)),
                            ),
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              [
                                if (first.publisher.isNotEmpty) first.publisher,
                                if (span.isNotEmpty) span.length == 1 ? span.first : '${span.first}–${span.last}',
                              ].join(', '),
                              style: TextStyle(fontSize: 14, color: look.dim),
                            ),
                          ),
                          if (app.openSeries == null)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: FilledButton(
                                style: FilledButton.styleFrom(backgroundColor: look.accent, foregroundColor: look.dark ? Colors.black : Colors.white),
                                onPressed: () => app.enterSeries(s.name),
                                child: Text(app.library.isCard ? 'Open set' : 'Open series'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (set != null)
                row('Cards', '${set.have} of ${set.of}')
              else
                row('Owned', [plural(s.items.length, app.library.noun), if (volumes(s) != '') volumes(s)].join(', ')),
              if (!app.library.isCard) row(app.library.status('done'), '${s.read} of ${s.items.length}'),
              if (gaps.isNotEmpty) row('Missing', 'Vol. ${ranges(gaps)}', warn: true),
              if (out.isNotEmpty)
                row(
                  'Out since your last',
                  [
                    for (final l in out) ['Vol. ${l.volume}', if (l.when.isNotEmpty) l.when].join(', '),
                  ].join('\n'),
                  warn: true,
                ),
              if (due.isNotEmpty) row('Announced', [for (final l in due) 'Vol. ${l.volume}, ${l.when}'].join('\n')),
              if (about.isNotEmpty)
                Container(
                  color: look.row,
                  padding: const EdgeInsets.all(16),
                  child: Text(about, style: const TextStyle(fontSize: 15, height: 1.45)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A card still missing from a set.
class CardGap extends StatelessWidget {
  const CardGap(this.card, this.width, {super.key});
  final Print card;
  final double width;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return GestureDetector(
      onTap: () => showDialog<void>(context: context, builder: (_) => CardGapDialog(card)),
      child: Container(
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
    );
  }
}

class CardGapDialog extends StatelessWidget {
  const CardGapDialog(this.card, {super.key});
  final Print card;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(card.name, style: const TextStyle(fontSize: 18)),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CardPicture(card.code, 200, name: card.name),
        const SizedBox(height: 10),
        Text(
          '${card.label}, ${card.set.name}',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14, color: Look.of(context).dim),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      TextButton(
        onPressed: () {
          final messenger = ScaffoldMessenger.of(context);
          AppScope.of(context).toTray(TrayCard(card));
          Navigator.pop(context);
          messenger.showSnackBar(const SnackBar(content: Text('In your scan list. Open Scan to add it.')));
        },
        child: const Text('I have this'),
      ),
    ],
  );
}
