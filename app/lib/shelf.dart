import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'box.dart';
import 'hold.dart';
import 'main.dart';
import 'many.dart';
import 'model.dart';
import 'platforms.dart';
import 'ui.dart';

/// Any number of things, in as many columns as fit. It comes back to the same spot, and holds its place when the space it has changes.
/// With [letter], a long one gets a strip of letters along its edge.
class Shelf extends StatefulWidget {
  const Shelf(
    this.name,
    this.count,
    this.build, {
    super.key,
    required this.columns,
    this.tall,
    this.gap = 0,
    this.edge = EdgeInsets.zero,
    this.letter,
    this.sections = const [],
  });
  final String name; // what the spot is remembered under
  final int count;
  final int Function(double width) columns;
  final double Function(double width, String section)? tall; // the height of one, for a grid. Without it, lines as high as they need to be
  final double gap;
  final EdgeInsets edge;
  final String Function(int n)? letter;
  final List<({String name, int from, int count})> sections; // parts with a heading that stays while they are on screen
  final Widget Function(BuildContext context, int n, double width) build;
  @override
  State<Shelf> createState() => _ShelfState();
}

class _ShelfState extends State<Shelf> {
  final scroll = ScrollController();
  final _built = <int, BuildContext>{}; // the lines there are right now, to find one of unknown height
  int columns = 0;
  double row = 0, _each = 0;
  int _going = 0;
  final _parts = <String, GlobalKey>{};

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  /// With half the columns, everything is twice as far down.
  void _hold(int now, double tall) {
    if (columns > 0 && (now != columns || (tall - row).abs() > .5) && scroll.hasClients && scroll.offset > 0) {
      final to = scroll.offset * (columns / now) * (row > 0 ? tall / row : 1);
      WidgetsBinding.instance.addPostFrameCallback((_) => _jump(to));
    }
    columns = now;
    row = tall;
  }

  void _jump(double to) {
    if (scroll.hasClients) scroll.jumpTo(to.clamp(0, scroll.position.maxScrollExtent));
  }

  /// Bring one to the top.
  void _go(int item) {
    if (!scroll.hasClients) return;
    final line = item ~/ columns, turn = ++_going;
    if (widget.tall != null) return _jump(widget.edge.top * (line == 0 ? 0 : 1) + line * (row + widget.gap) - (line == 0 ? 0 : widget.gap));
    // Lines differ in height, so go near, look where that is, and close in.
    void close(int tries) {
      if (!mounted || turn != _going || _built.isEmpty) return;
      double top(BuildContext c) => RenderAbstractViewport.of(c.findRenderObject()!).getOffsetToReveal(c.findRenderObject()!, 0).offset;
      final there = _built[line];
      if (there != null) return _jump(top(there));
      final lines = _built.keys.toList()..sort();
      final a = lines.first, b = lines.last, from = top(_built[a]!), to = top(_built[b]!);
      final each = b > a ? (to - from) / (b - a) : 90.0;
      _jump(from + (line - a) * each);
      if (tries > 0) WidgetsBinding.instance.addPostFrameCallback((_) => close(tries - 1));
      WidgetsBinding.instance.scheduleFrame();
    }

    close(8);
  }

  /// Bring a section to the top. Lines above it that were never on screen are only guessed at, so look again once it is there.
  void _goTo(String part, [int tries = 4]) {
    final at = _parts[part]?.currentContext?.findRenderObject();
    if (!mounted || at == null) return;
    _jump(RenderAbstractViewport.of(at).getOffsetToReveal(at, 0).offset);
    if (tries > 0) WidgetsBinding.instance.addPostFrameCallback((_) => _goTo(part, tries - 1));
    WidgetsBinding.instance.scheduleFrame();
  }

  /// The first one with this letter in the section that is on screen, or the next letter it has.
  void _goWithin(int item, double top) {
    if (!scroll.hasClients) return;
    double? start(String part) {
      final at = _parts[part]?.currentContext?.findRenderObject();
      return at == null ? null : RenderAbstractViewport.of(at).getOffsetToReveal(at, 0).offset;
    }

    var here = widget.sections.first;
    for (final s in widget.sections) {
      if ((start(s.name) ?? double.infinity) <= scroll.offset + 1) here = s;
    }
    final want = LetterStrip.all.indexOf(widget.letter!(item));
    var n = here.from;
    while (n < here.from + here.count - 1 && LetterStrip.all.indexOf(widget.letter!(n)) < want) {
      n++;
    }
    final line = (n - here.from) ~/ columns, each = widget.tall?.call(_each, here.name) ?? row;
    _jump(start(here.name)! + (line == 0 ? 0 : top + line * (each + widget.gap) - widget.gap));
  }

  Future<void> _choosePart() async {
    final to = await pick(context, 'Go to', {for (final s in widget.sections) s.name: '${_named(s.name)}  ${s.count}'}, '');
    if (to != null) _goTo(to);
  }

  static String _named(String name) => name.isEmpty ? 'No platform' : name;

  Widget _line(BuildContext context, int from, int count, int r, int n, double each) => n == 1
      ? widget.build(context, from + r, each)
      : IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var k = r * n; k < (r + 1) * n; k++) Expanded(child: k < count ? widget.build(context, from + k, each) : const SizedBox()),
            ],
          ),
        );

  Widget _sectioned(BuildContext context, Key? key, EdgeInsets edge, int n, double each) {
    final headline = 38 * MediaQuery.textScalerOf(context).scale(15) / 15;
    return CustomScrollView(
      key: key,
      controller: scroll,
      slivers: [
        for (final s in widget.sections)
          SliverMainAxisGroup(
            key: _parts.putIfAbsent(s.name, GlobalKey.new),
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: _Heading(_named(s.name), s.count, headline, widget.sections.length > 1 ? _choosePart : null),
              ),
              SliverPadding(
                padding: widget.tall == null ? EdgeInsets.zero : edge.copyWith(bottom: 14),
                sliver: widget.tall != null
                    ? SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: n,
                          crossAxisSpacing: widget.gap,
                          mainAxisSpacing: widget.gap,
                          mainAxisExtent: widget.tall!(each, s.name),
                        ),
                        itemCount: s.count,
                        itemBuilder: (context, k) => widget.build(context, s.from + k, each),
                      )
                    : SliverList.builder(itemCount: (s.count / n).ceil(), itemBuilder: (context, r) => _line(context, s.from, s.count, r, n, each)),
              ),
            ],
          ),
        const SliverPadding(padding: EdgeInsets.only(bottom: 34)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), keep = app.defaults['place'] == true;
    final first = <String, int>{}; // each letter there is, and the first thing under it
    if (widget.letter != null && widget.count > 20) {
      for (var n = 0; n < widget.count; n++) {
        first.putIfAbsent(widget.letter!(n), () => n);
      }
    }
    final strip = first.length > 3 && (widget.sections.isEmpty || widget.tall != null);
    return LayoutBuilder(
      builder: (context, box) {
        final edge = widget.edge.copyWith(bottom: 34, right: strip ? LetterStrip.width(context) : null);
        final space = box.maxWidth - edge.horizontal, n = widget.columns(space);
        final each = _each = (space - (n - 1) * widget.gap) / n, tall = widget.tall?.call(each, widget.sections.firstOrNull?.name ?? '') ?? 0.0;
        _hold(n, tall);
        final key = keep ? PageStorageKey('shelf ${widget.name}') : null;
        final list = widget.sections.isNotEmpty
            ? _sectioned(context, key, edge, n, each)
            : widget.tall != null
            ? GridView.builder(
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
              )
            : ListView.builder(
                key: key,
                controller: scroll,
                padding: edge,
                itemCount: (widget.count / n).ceil(),
                itemBuilder: (context, r) => _Spot(r, _built, child: _line(context, 0, widget.count, r, n, each)),
              );
        // Touching the space between things closes what is open beside them.
        final page = Pane.of(context) ? GestureDetector(behavior: HitTestBehavior.opaque, onTap: app.closePreview, child: list) : list;
        if (!strip) return page;
        return Stack(
          children: [
            page,
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: LetterStrip.width(context) + 90,
              child: LetterStrip(first, widget.sections.isEmpty ? _go : (n) => _goWithin(n, edge.top)),
            ),
          ],
        );
      },
    );
  }
}

/// The name of a section, on top of it for as long as any of it is on screen. Touch it to go to another one.
class _Heading extends SliverPersistentHeaderDelegate {
  _Heading(this.name, this.count, this.height, this.onTap);
  final String name;
  final int count;
  final double height;
  final VoidCallback? onTap;
  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;
  @override
  bool shouldRebuild(_Heading old) => true;
  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final look = Look.of(context), p = platformOf(name);
    return Semantics(
      header: true,
      button: onTap != null,
      hint: onTap == null ? null : 'Go to another part',
      child: Material(
        color: look.sheet,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: look.line)),
            ),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: height * .45,
                  decoration: BoxDecoration(color: p.color, borderRadius: BorderRadius.circular(2)),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 8),
                Text('$count', style: TextStyle(fontSize: 14, color: look.dim)),
                if (onTap != null) Icon(Icons.arrow_drop_down, size: 20, color: look.dim),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Says where line [n] is for as long as it is on screen or near it.
class _Spot extends StatefulWidget {
  const _Spot(this.n, this.built, {required this.child});
  final int n;
  final Map<int, BuildContext> built;
  final Widget child;
  @override
  State<_Spot> createState() => _SpotState();
}

class _SpotState extends State<_Spot> {
  @override
  void initState() {
    super.initState();
    widget.built[widget.n] = context;
  }

  @override
  void didUpdateWidget(_Spot old) {
    super.didUpdateWidget(old);
    if (identical(old.built[old.n], context)) old.built.remove(old.n);
    widget.built[widget.n] = context;
  }

  @override
  void dispose() {
    if (identical(widget.built[widget.n], context)) widget.built.remove(widget.n);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Numbers, A to Z, then everything else, in fine print down the edge. Touch it or slide along it, and the letter
/// under the finger pops out beside it.
class LetterStrip extends StatefulWidget {
  const LetterStrip(this.first, this.onGo, {super.key});
  final Map<String, int> first;
  final void Function(int n) onGo;
  static double width(BuildContext context) => AppScope.of(context).layout('letters');
  static const all = [
    '#',
    'A',
    'B',
    'C',
    'D',
    'E',
    'F',
    'G',
    'H',
    'I',
    'J',
    'K',
    'L',
    'M',
    'N',
    'O',
    'P',
    'Q',
    'R',
    'S',
    'T',
    'U',
    'V',
    'W',
    'X',
    'Y',
    'Z',
    '&',
  ];
  @override
  State<LetterStrip> createState() => _LetterStripState();
}

class _LetterStripState extends State<LetterStrip> {
  int? at;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        const all = LetterStrip.all;
        final tall = ((box.maxHeight - 16) / all.length).clamp(0.0, 21.0), top = (box.maxHeight - tall * all.length) / 2;
        // The nearest letter that has something, so a finger never lands on nothing.
        void go(double y) {
          final raw = ((y - top) / tall).floor().clamp(0, all.length - 1);
          var best = -1;
          for (var n = 0; n < all.length; n++) {
            if (widget.first.containsKey(all[n]) && (best < 0 || (n - raw).abs() < (best - raw).abs())) best = n;
          }
          if (best == at) return;
          HapticFeedback.selectionClick();
          setState(() => at = best);
          widget.onGo(widget.first[all[best]]!);
        }

        void done() => setState(() => at = null);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: LetterStrip.width(context) + 6,
              child: Semantics(
                label: 'Letters',
                hint: 'Slide to a letter',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragDown: (d) => go(d.localPosition.dy),
                  onVerticalDragUpdate: (d) => go(d.localPosition.dy),
                  onVerticalDragEnd: (_) => done(),
                  onVerticalDragCancel: done,
                  child: ExcludeSemantics(
                    child: Padding(
                      padding: EdgeInsets.only(top: top, left: 6),
                      child: Column(
                        children: [
                          for (final (n, l) in all.indexed)
                            SizedBox(
                              height: tall,
                              child: Center(
                                child: Text(
                                  l,
                                  textScaler: TextScaler.noScaling,
                                  style: TextStyle(
                                    fontSize: (tall * .72).clamp(7, 11.5 * LetterStrip.width(context) / 20),
                                    height: 1,
                                    fontWeight: n == at ? FontWeight.w800 : FontWeight.w600,
                                    color: look.accent.withValues(alpha: widget.first.containsKey(l) ? 1 : .32),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (at case final n?)
              Positioned(
                right: LetterStrip.width(context) + 14,
                top: (top + tall * (n + .5) - 32).clamp(4, box.maxHeight - 68),
                child: IgnorePointer(
                  child: Container(
                    height: 64,
                    constraints: const BoxConstraints(minWidth: 64),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: look.accent,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 12, offset: Offset(0, 3))],
                    ),
                    child: Text(
                      all[n] == '#' ? '0–9' : all[n],
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontSize: all[n] == '#' ? 24 : 34,
                        fontWeight: FontWeight.w700,
                        color: look.dark ? Colors.black : Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// How many columns of lines read well at this width.
int lineColumns(double width, [double size = 1]) => (width / (430 * (size < 1 ? 1 : size))).floor().clamp(1, 3);

/// Covers and nothing else, but for a count or a note.
class CoverShelf extends StatelessWidget {
  const CoverShelf(
    this.name,
    this.count,
    this.item,
    this.onTap, {
    super.key,
    this.onHold,
    this.ticked,
    required this.size,
    this.badge,
    this.lacks,
    this.chosen,
    this.other,
    this.under,
    this.letter,
    this.grouped = false,
    this.file,
    this.title,
    this.platform,
    this.media = false,
    this.condition = false,
    this.ratioIn,
    this.sections = const [],
  });
  final String name;
  final int count;
  final Item? Function(int) item; // null for something that isn't here
  final void Function(int) onTap;
  final void Function(int)? onHold;
  final bool? Function(int)? ticked; // null while nothing is being ticked
  final double size;
  final String Function(int)? badge;
  final int Function(int)? lacks; // how many are missing
  final bool Function(int)? chosen;
  final Widget Function(int, double width)? other;
  final Widget? Function(int)? under; // a line below each one
  final String Function(int)? letter;
  final bool grouped; // each stands for a series
  final String Function(int)? file; // a picture in place of the item's own
  final (String, String) Function(int)? title; // for what lies down, like a console: its name, and a line about it
  final String Function(int)? platform;
  final bool media, condition; // what each game comes on, and how much of it there is
  final double Function(String section)? ratioIn; // for parts where covers have a shape of their own
  final List<({String name, int from, int count})> sections;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), wide = title != null, whole = wide ? wideRatio : app.library.coverRatio;
    final line = wide ? 8 + MediaQuery.textScalerOf(context).scale(50) : (under == null ? 0.0 : 20.0);
    return Shelf(
      name,
      count,
      columns: (w) => (w / ((wide ? 172 : 112) * size)).round().clamp(1, 24),
      tall: (w, part) => w * (sections.isEmpty ? whole : ratioIn?.call(part) ?? whole) + line,
      gap: app.layout('gap') + (wide ? 4 : 0),
      sections: sections,
      edge: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      letter: letter,
      (context, k, w) {
        final i = item(k), ratio = sections.isNotEmpty && ratioIn != null && i != null ? ratioIn!(i.platform) : whole;
        final Widget face = i == null
            ? SizedBox(width: w, height: w * ratio, child: other!(k, w))
            : Semantics(
                button: true,
                label: wide ? [title!(k).$1, title!(k).$2].where((t) => t.isNotEmpty).join(', ') : (grouped ? i.group : i.heading),
                child: GestureDetector(
                  onTap: () => onTap(k),
                  onLongPress: onHold == null ? null : () => onHold!(k),
                  child: Stack(
                    children: [
                      Container(
                        foregroundDecoration: chosen?.call(k) ?? false
                            ? BoxDecoration(
                                border: Border.all(color: look.accent, width: 3),
                                borderRadius: BorderRadius.circular(3),
                              )
                            : null,
                        child: Ticked(
                          ticked?.call(k),
                          child: Cover(i, width: w, file: file?.call(k), ratio: ratio),
                        ),
                      ),
                      if (i.inBox && !grouped) Positioned(left: 0, right: 0, bottom: 0, child: BoxBand(w)),
                      if (platform?.call(k) case final p? when p.isNotEmpty) Positioned(left: w * .035, top: w * .035, child: PlatformTag(p, w)),
                      if (media) Positioned(left: w * .035, bottom: w * .035, child: MediaTag(i, w)),
                      if (condition && i.completeness.isNotEmpty) Positioned(right: w * .035, bottom: w * .035, child: ConditionTag(i, w)),
                      if (badge != null) Positioned(right: w * .04, bottom: w * .04, child: CountBadge(i, badge!(k), w)),
                      if (lacks?.call(k) case final n? when n > 0) Positioned(right: w * .04, top: w * .04, child: MissingBadge(n, w)),
                    ],
                  ),
                ),
              );
        return line == 0
            ? face
            : Column(
                children: [
                  face,
                  SizedBox(height: line, width: w, child: wide ? _Name(title!(k)) : under!(k)),
                ],
              );
      },
    );
  }
}

/// What is under a picture that lies down.
class _Name extends StatelessWidget {
  const _Name(this.text);
  final (String, String) text;
  @override
  Widget build(BuildContext context) {
    final (name, about) = text;
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(top: 5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: Text(
                name,
                maxLines: about.isEmpty ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, height: 1.25, fontWeight: FontWeight.w600),
              ),
            ),
            if (about.isNotEmpty) fact(context, about),
          ],
        ),
      ),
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
      return _Pill(text, width, back, front, front.withValues(alpha: .35));
    },
  );
}

/// How many volumes are missing. Always the same yellow, with a dark edge, so it stands out on any art.
class MissingBadge extends StatelessWidget {
  const MissingBadge(this.count, this.width, {super.key});
  final int count;
  final double width;
  @override
  Widget build(BuildContext context) => Semantics(
    label: '$count missing',
    child: ExcludeSemantics(child: _Pill('$count', width, Look.missing, Colors.black, Colors.black)),
  );
}

/// A number on a cover, as large as the cover allows.
class _Pill extends StatelessWidget {
  const _Pill(this.text, this.width, this.back, this.front, this.edge);
  final String text;
  final double width;
  final Color back, front, edge;
  @override
  Widget build(BuildContext context) {
    final size = (width * .15).clamp(12.0, 24.0) * AppScope.of(context).layout('tag');
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Container(
        constraints: BoxConstraints(minWidth: size * 1.7),
        padding: EdgeInsets.symmetric(horizontal: size * .42, vertical: size * .12),
        decoration: BoxDecoration(
          color: back,
          borderRadius: BorderRadius.circular(size * .5),
          border: Border.all(color: edge, width: .8),
        ),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: front, fontSize: size, height: 1.2, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

/// One line with no picture.
class LineRow extends StatelessWidget {
  const LineRow(this.name, this.end, this.onTap, {super.key, this.onHold, this.ticked, this.on = false, this.warn = '', this.faint = false});
  final String name, end, warn;
  final bool on, faint;
  final bool? ticked;
  final VoidCallback? onTap, onHold;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return InkWell(
      onTap: onTap,
      onLongPress: onHold,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          color: on ? Color.alphaBlend(look.accent.withValues(alpha: .14), look.row) : look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          children: [
            if (ticked != null) ...[
              Icon(ticked! ? Icons.check_circle : Icons.circle_outlined, size: 22, color: ticked! ? look.accent : look.dim),
              const SizedBox(width: 12),
            ],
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
    this.onHold,
    this.ticked,
    this.on = false,
    this.oneLine = false,
  });
  final Widget picture;
  final String title;
  final List<Widget> lines;
  final Widget? end;
  final VoidCallback? onTap, onHold;
  final bool? ticked;
  final bool on, oneLine;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context), tight = MediaQuery.textScalerOf(context).scale(10) > 12; // large text has to share
    return InkWell(
      onTap: onTap,
      onLongPress: onHold,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
        decoration: BoxDecoration(
          color: on ? Color.alphaBlend(look.accent.withValues(alpha: .14), look.row) : look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Ticked(ticked, child: picture),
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

/// Open an item, or with the preview beside the list, close it again.
void touch(BuildContext context, Item i) {
  final app = AppScope.of(context);
  app.picking ? app.pick([i]) : app.select(Pane.of(context) && app.selectedId == i.id ? null : i.id);
}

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
    final what = [
      if (item.isCard) item.number,
      if (item.finish.isNotEmpty) item.finishName,
      item.platform,
      if (!item.isCard && item.completeness.isNotEmpty) app.libraryOf(item).conditions[item.completeness] ?? '',
      if (!item.media.contains('physical')) mediaNames[item.media.first]!,
      if (item.collector) 'Collector’s edition',
    ];
    final pages = item.pages == null ? '' : '${item.pages} pages', copies = item.copyCount > 1 ? '${item.copyCount} copies' : '';
    final under = item.isCard ? item.series : item.creators;
    final code = item.barcodes.where((b) => !b.contains(':')).firstOrNull ?? '';
    final where = item.places.join(', '), tags = item.labels.join(', ');
    final added = item.acquiredOn.isEmpty ? '' : 'Added ${prettyDate(item.acquiredOn)}';
    final lines = detailed
        ? [
            say([under, item.publisher]),
            say([...what, if (item.released.isNotEmpty) prettyDate(item.released), pages, copies]),
            say([added, if (item.json['finished_on'] case final String d when d.isNotEmpty) 'finished ${prettyDate(d)}', if (added.isEmpty) code]),
            say([where, tags]),
          ]
        : [
            under,
            say([...what, pages, copies]),
            tags,
          ];
    return CardRow(
      picture: Cover(item, width: 48 * size),
      title: item.heading,
      oneLine: detailed,
      on: app.selectedId == item.id,
      onTap: () => touch(context, item),
      onHold: () => hold(context, [item]),
      ticked: app.picking ? app.picked.contains(item.id) : null,
      lines: [
        if (item.inBox)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              children: [
                Icon(Icons.inventory_2_outlined, size: 14, color: Look.of(context).accent),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    'From a box set',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, height: 1.3, fontWeight: FontWeight.w600, color: Look.of(context).accent),
                  ),
                ),
              ],
            ),
          ),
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
