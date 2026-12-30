import 'package:material_ui/material_ui.dart';

import 'main.dart';
import 'model.dart';
import 'ui.dart';

/// Any number of things, in as many columns as fit. It comes back to the same spot, and holds its place when the space it has changes.
class Shelf extends StatefulWidget {
  const Shelf(this.name, this.count, this.build, {super.key, required this.columns, this.tall, this.gap = 0, this.edge = EdgeInsets.zero});
  final String name; // what the spot is remembered under
  final int count;
  final int Function(double width) columns;
  final double Function(double width)? tall; // the height of one, for a grid. Without it, lines as high as they need to be
  final double gap;
  final EdgeInsets edge;
  final Widget Function(BuildContext context, int n, double width) build;
  @override
  State<Shelf> createState() => _ShelfState();
}

class _ShelfState extends State<Shelf> {
  final scroll = ScrollController();
  int columns = 0;
  double row = 0;

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  /// With half the columns, everything is twice as far down.
  void _hold(int now, double tall) {
    if (columns > 0 && (now != columns || (tall - row).abs() > .5) && scroll.hasClients && scroll.offset > 0) {
      final to = scroll.offset * (columns / now) * (row > 0 ? tall / row : 1);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (scroll.hasClients) scroll.jumpTo(to.clamp(0, scroll.position.maxScrollExtent));
      });
    }
    columns = now;
    row = tall;
  }

  @override
  Widget build(BuildContext context) {
    final keep = AppScope.of(context).defaults['place'] == true;
    return LayoutBuilder(
      builder: (context, box) {
        final space = box.maxWidth - widget.edge.horizontal, n = widget.columns(space);
        final each = (space - (n - 1) * widget.gap) / n, tall = widget.tall?.call(each) ?? 0.0;
        _hold(n, tall);
        final key = keep ? PageStorageKey('shelf ${widget.name}') : null;
        final edge = widget.edge.copyWith(bottom: 34);
        if (widget.tall != null) {
          return GridView.builder(
            key: key,
            controller: scroll,
            padding: edge,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: n,
              crossAxisSpacing: widget.gap,
              mainAxisSpacing: widget.gap,
              mainAxisExtent: tall,
            ),
            itemCount: widget.count,
            itemBuilder: (context, k) => widget.build(context, k, each),
          );
        }
        return ListView.builder(
          key: key,
          controller: scroll,
          padding: edge,
          itemCount: (widget.count / n).ceil(),
          itemBuilder: (context, r) => n == 1
              ? widget.build(context, r, each)
              : IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var k = r * n; k < (r + 1) * n; k++) Expanded(child: k < widget.count ? widget.build(context, k, each) : const SizedBox()),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

/// How many columns of lines read well at this width.
int lineColumns(double width, [double size = 1]) => (width / (430 * (size < 1 ? 1 : size))).floor().clamp(1, 3);

/// Covers and nothing else, but for a count or a note.
class CoverShelf extends StatelessWidget {
  const CoverShelf(this.name, this.count, this.item, this.onTap, {super.key, required this.size, this.badge, this.chosen, this.other, this.under});
  final String name;
  final int count;
  final Item? Function(int) item; // null for something that isn't here
  final void Function(int) onTap;
  final double size;
  final String Function(int)? badge;
  final bool Function(int)? chosen;
  final Widget Function(int, double width)? other;
  final Widget? Function(int)? under; // a line below each one
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), ratio = app.library.coverRatio, line = under == null ? 0.0 : 20.0;
    return Shelf(
      name,
      count,
      columns: (w) => (w / (112 * size)).round().clamp(1, 24),
      tall: (w) => w * ratio + line,
      gap: 6,
      edge: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      (context, k, w) {
        final i = item(k);
        final Widget face = i == null
            ? SizedBox(width: w, height: w * ratio, child: other!(k, w))
            : Semantics(
                button: true,
                label: badge == null ? i.heading : i.group,
                child: GestureDetector(
                  onTap: () => onTap(k),
                  child: Stack(
                    children: [
                      Container(
                        foregroundDecoration: chosen?.call(k) ?? false
                            ? BoxDecoration(
                                border: Border.all(color: look.accent, width: 3),
                                borderRadius: BorderRadius.circular(3),
                              )
                            : null,
                        child: Cover(i, width: w),
                      ),
                      if (badge != null) Positioned(right: w * .04, bottom: w * .04, child: CountBadge(i, badge!(k), w)),
                    ],
                  ),
                ),
              );
        return line == 0
            ? face
            : Column(
                children: [
                  face,
                  SizedBox(height: line, child: under!(k)),
                ],
              );
      },
    );
  }
}

/// How many are inside. It takes its color from the art behind it: light on dark art, dark on light art, and always solid.
class CountBadge extends StatelessWidget {
  const CountBadge(this.item, this.text, this.width, {super.key});
  final Item item;
  final String text;
  final double width;

  static (Color back, Color text) colors(Color art) {
    final hsl = HSLColor.fromColor(art), light = art.computeLuminance() > .3;
    final hue = hsl.saturation < .12 ? 0.0 : .55; // gray art gets a gray badge
    return light
        ? (hsl.withSaturation(hue).withLightness(.13).toColor(), Colors.white)
        : (hsl.withSaturation(hue).withLightness(.93).toColor(), const Color(0xFF101214));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: item.cover.isEmpty ? null : AppScope.of(context).tint(item.cover),
    builder: (context, got) {
      final (back, front) = colors(got.data ?? const Color(0xFF404448));
      final size = (width * .15).clamp(13.0, 24.0);
      return MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: Container(
          constraints: BoxConstraints(minWidth: size * 1.7),
          padding: EdgeInsets.symmetric(horizontal: size * .42, vertical: size * .12),
          decoration: BoxDecoration(
            color: back,
            borderRadius: BorderRadius.circular(size * .5),
            border: Border.all(color: front.withValues(alpha: .35), width: .8),
          ),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: front, fontSize: size, height: 1.2, fontWeight: FontWeight.w700),
          ),
        ),
      );
    },
  );
}

/// One line with no picture.
class LineRow extends StatelessWidget {
  const LineRow(this.name, this.end, this.onTap, {super.key, this.on = false, this.warn = '', this.faint = false});
  final String name, end, warn;
  final bool on, faint;
  final VoidCallback? onTap;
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
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, color: faint ? look.dim : null),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              flex: 4,
              child: Text.rich(
                TextSpan(
                  children: [
                    if (warn.isNotEmpty)
                      TextSpan(
                        text: end.isEmpty ? warn : '$warn  ',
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

/// A picture and a few lines beside it.
class CardRow extends StatelessWidget {
  const CardRow({
    super.key,
    required this.picture,
    required this.title,
    required this.lines,
    this.end,
    this.onTap,
    this.on = false,
    this.oneLine = false,
  });
  final Widget picture;
  final String title;
  final List<Widget> lines;
  final Widget? end;
  final VoidCallback? onTap;
  final bool on, oneLine;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context), tight = MediaQuery.textScalerOf(context).scale(10) > 12; // large text has to share
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
        decoration: BoxDecoration(
          color: on ? Color.alphaBlend(look.accent.withValues(alpha: .14), look.row) : look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            picture,
            const SizedBox(width: 12),
            Expanded(
              flex: 5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: oneLine ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.2),
                  ),
                  ...lines,
                ],
              ),
            ),
            if (end != null) ...[const SizedBox(width: 8), if (tight) Flexible(flex: 3, child: end!) else end!],
          ],
        ),
      ),
    );
  }
}

/// A dim line that never wraps, for a [CardRow].
Widget fact(BuildContext context, String text, {double size = 13, bool warn = false}) => Text(
  text,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
  style: TextStyle(fontSize: size, height: 1.38, color: warn ? Look.of(context).warn : Look.of(context).dim),
);

/// One item. With [detailed], more facts in about the same space.
class ItemRow extends StatelessWidget {
  const ItemRow(this.item, {super.key, this.detailed = false, this.size = 1});
  final Item item;
  final bool detailed;
  final double size;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    String say(Iterable<String> facts) => facts.where((f) => f.isNotEmpty).join(', ');
    final what = [if (item.isCard) item.number, if (item.finish.isNotEmpty) item.finishName, item.platform];
    final pages = item.pages == null ? '' : '${item.pages} pages', copies = item.copyCount > 1 ? '${item.copyCount} copies' : '';
    final under = item.isCard ? item.series : item.creators;
    final code = item.barcodes.where((b) => !b.contains(':')).firstOrNull ?? '';
    final added = item.acquiredOn.isEmpty ? '' : 'Added ${prettyDate(item.acquiredOn)}';
    final lines = detailed
        ? [
            say([under, item.publisher]),
            say([...what, if (item.released.isNotEmpty) prettyDate(item.released), pages, copies]),
            say([added, if (item.json['finished_on'] case final String d when d.isNotEmpty) 'finished ${prettyDate(d)}', if (added.isEmpty) code]),
          ]
        : [
            under,
            say([...what, pages, copies]),
          ];
    return CardRow(
      picture: Cover(item, width: 48 * size),
      title: item.heading,
      oneLine: detailed,
      on: app.selectedId == item.id,
      onTap: () => app.select(item.id),
      lines: [
        for (final (n, l) in lines.indexed)
          if (l.isNotEmpty) fact(context, l, size: n == 0 && !detailed ? 14 : 13),
      ],
      end: item.status == 'unread' && !item.needsReview && item.rating == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                StatusMark(item),
                if (item.rating != null) Padding(padding: const EdgeInsets.only(top: 6), child: Stars(item.rating)),
              ],
            ),
    );
  }
}
