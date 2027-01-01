import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'bar.dart';
import 'main.dart';
import 'state.dart';
import 'ui.dart';

/// What can be made larger or smaller: how it comes, how far it goes, and in what it is counted.
typedef Part = ({String name, double usual, double least, double most, bool points});
const parts = <String, Part>{
  'pane': (name: 'Preview', usual: .5, least: .3, most: .7, points: false), // the share of the screen that the list has
  'paneTall': (name: 'Preview', usual: .5, least: .36, most: .6, points: false), // the same, held upright
  'covers': (name: 'Covers', usual: 1, least: .5, most: 2.6, points: false),
  'gap': (name: 'Space between', usual: 6, least: 0, most: 24, points: true),
  'tag': (name: 'Tags on covers', usual: 1, least: .7, most: 1.8, points: false),
  'text': (name: 'Text', usual: 1, least: .85, most: 1.4, points: false),
  'art': (name: 'Picture in the preview', usual: 112, least: 72, most: 240, points: true),
  'bar': (name: 'Top bar', usual: 48, least: 40, most: 60, points: true),
  'tabs': (name: 'Tabs', usual: 1, least: .75, most: 1.3, points: false),
  'letters': (name: 'Letters', usual: 20, least: 14, most: 34, points: true),
};

/// The part of the screen that what is inside has, as what is taken from it at the left and right.
class Slice extends InheritedWidget {
  const Slice({super.key, this.left = 0, this.right = 0, this.side = 0, required super.child});
  final double left, right, side; // side: the tabs, where they stand beside it
  static Slice? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<Slice>();
  @override
  bool updateShouldNotify(Slice old) => old.left != left || old.right != right || old.side != side;
}

/// Where the list ends and the preview begins. Both keep enough room to be of use.
double foldOf(AppState app, Size size, double side) {
  final share = app.layout(paneKey(size)), least = math.min(250.0, (size.width - side) * .36);
  return (size.width * share).clamp(least, size.width - side - least);
}

/// The picture beside something's details, as large as it was made, but never so large that the words next to it have no room.
double artIn(BuildContext context) {
  final slice = Slice.of(context), room = MediaQuery.sizeOf(context).width - (slice?.left ?? 0) - (slice?.right ?? 0) - (slice?.side ?? 0);
  return math.min(AppScope.of(context).layout('art'), room * .45);
}

String paneKey(Size size) => size.width > size.height ? 'pane' : 'paneTall';

/// The notch on the line between the list and the preview. Drag it to share the screen differently, touch it twice for the usual halves.
class PaneNotch extends StatelessWidget {
  const PaneNotch({super.key});
  static const width = 30.0, height = 88.0;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), size = MediaQuery.sizeOf(context), key = paneKey(size);
    final p = parts[key]!;
    void to(double v) {
      // It catches at the middle, where the fold is.
      final near = (v - p.usual).abs() < .012, next = near ? p.usual : v.clamp(p.least, p.most);
      if (near && app.layout(key) != p.usual) HapticFeedback.selectionClick();
      app.setLayout({key: next}, keep: false);
    }

    return Semantics(
      slider: true,
      label: 'Width of the preview',
      value: '${((1 - app.layout(key)) * 100).round()} percent',
      increasedValue: 'Wider',
      decreasedValue: 'Narrower',
      onIncrease: () => app.setLayout({key: (app.layout(key) - .05).clamp(p.least, p.most)}),
      onDecrease: () => app.setLayout({key: (app.layout(key) + .05).clamp(p.least, p.most)}),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => to(d.globalPosition.dx / size.width),
        onHorizontalDragEnd: (_) => app.setLayout({}),
        onDoubleTap: () => app.setLayout({key: p.usual}),
        child: SizedBox(
          width: width,
          height: height,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: 13,
              height: 56,
              decoration: BoxDecoration(
                color: look.sheet,
                border: Border.all(color: look.line),
                borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
              ),
              alignment: Alignment.center,
              child: Container(
                width: 3,
                height: 26,
                decoration: BoxDecoration(color: look.dim, borderRadius: BorderRadius.circular(2)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A plain drawing of this screen, to push and pull at. Nothing changes in the app until it is saved.
class LayoutPage extends StatefulWidget {
  const LayoutPage({super.key});
  @override
  State<LayoutPage> createState() => _LayoutPageState();
}

class _LayoutPageState extends State<LayoutPage> {
  final draft = <String, double>{};
  String at = 'covers';

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), size = MediaQuery.sizeOf(context), fits = Pane.of(context);
    final pane = paneKey(size),
        keys = [
          for (final k in parts.keys)
            if (k == 'pane' || k == 'paneTall' ? fits && k == pane : true) k,
        ];
    double value(String k) => draft[k] ?? app.layout(k);
    void set(String k, double v) => setState(() {
      at = k;
      draft[k] = v.clamp(parts[k]!.least, parts[k]!.most);
    });
    final p = parts[at]!, v = value(at);
    final changed = draft.entries.any((e) => (e.value - app.layout(e.key)).abs() > .001);
    final own = parts.keys.any((k) => (app.layout(k) - parts[k]!.usual).abs() > .001);
    final said = at.startsWith('pane') ? '${((1 - v) * 100).round()}% of the screen' : (p.points ? '${v.round()} points' : '${(v * 100).round()}%');

    return Column(
      children: [
        TitleBar(
          'Layout',
          leading: settingsBack(context),
          actions: [
            TextButton(
              onPressed: changed
                  ? () {
                      app.setLayout(Map.of(draft));
                      setState(draft.clear);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(duration: Duration(milliseconds: 1600), content: Text('Saved. This is how this screen looks now.')),
                      );
                    }
                  : null,
              child: Text(
                'Save',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: Colors.white.withValues(alpha: changed ? 1 : .5),
                ),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Text(
            'Touch a part and drag it, or use the slider. ${app.defaults['folds'] == true ? 'The inner and the outer screen each keep their own.' : 'Nothing changes until you save.'}',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, height: 1.3, color: look.dim),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final s = math.min((box.maxWidth - 32) / size.width, box.maxHeight / size.height);
              return Center(
                child: SizedBox(
                  width: size.width * s,
                  height: size.height * s,
                  child: _Sketch(
                    s,
                    size,
                    MediaQueryData.fromView(View.of(context)).padding,
                    fits,
                    at,
                    value,
                    pane,
                    (k) => setState(() => at = k),
                    set,
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 24 + MediaQuery.textScalerOf(context).scale(17),
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final k in keys)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Semantics(
                    button: true,
                    selected: k == at,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => setState(() => at = k),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 13),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: k == at ? look.accent : look.row,
                          border: Border.all(color: k == at ? look.accent : look.line),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          parts[k]!.name,
                          style: TextStyle(
                            fontSize: 15,
                            color: k == at ? (look.dark ? Colors.black : Colors.white) : look.text,
                            fontWeight: k == at ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Row(
          children: [
            const SizedBox(width: 16),
            Icon(Icons.remove, size: 18, color: look.dim),
            Expanded(
              child: Slider(
                value: at.startsWith('pane') ? p.least + p.most - v : v, // to the right is a wider preview
                min: p.least,
                max: p.most,
                activeColor: look.accent,
                semanticFormatterCallback: (_) => said,
                onChanged: (x) => set(at, at.startsWith('pane') ? p.least + p.most - x : x),
              ),
            ),
            Icon(Icons.add, size: 18, color: look.dim),
            const SizedBox(width: 16),
          ],
        ),
        Text('${p.name}, $said', style: TextStyle(fontSize: 14, color: look.dim)),
        Padding(
          padding: EdgeInsets.fromLTRB(8, 2, 8, 6 + (settingsSplit(context) ? MediaQuery.paddingOf(context).bottom : 0)),
          child: TextButton(
            onPressed: changed || own
                ? () {
                    final was = {for (final k in parts.keys) k: app.layout(k)};
                    app.setLayout({for (final k in parts.keys) k: parts[k]!.usual});
                    setState(draft.clear);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: const Text('Everything on this screen is back to default.'),
                        action: SnackBarAction(label: 'Undo', onPressed: () => app.setLayout(was)),
                      ),
                    );
                  }
                : null,
            child: const Text('Back to default', style: TextStyle(fontSize: 16)),
          ),
        ),
      ],
    );
  }
}

/// The screen in lines and grays. What is being changed has the one color.
class _Sketch extends StatelessWidget {
  const _Sketch(this.s, this.size, this.pad, this.fits, this.at, this.value, this.pane, this.choose, this.set);
  final double s; // how much smaller than the screen
  final Size size;
  final EdgeInsets pad;
  final bool fits;
  final String at, pane;
  final double Function(String) value;
  final void Function(String) choose;
  final void Function(String, double) set;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context), ink = look.text, paper = look.dark ? Colors.black : Colors.white;
    final side = pad.right >= 60 ? pad.right : 0.0, tabs = value('tabs'), bar = value('bar'), text = value('text');
    final spot = besideClock(size, pad.top, barSpot.value, height: bar);
    final top = spot == null ? pad.top + bar : math.max(pad.top, spot.top + bar), low = side > 0 ? 0.0 : 8 + 56 * tabs + math.max(pad.bottom, 6);
    final least = math.min(250.0, (size.width - side) * .36),
        fold = fits ? (size.width * value(pane)).clamp(least, size.width - side - least) : size.width - side,
        letters = value('letters'),
        gap = value('gap');
    final room = fold - 8 - letters, n = (room / (112 * value('covers'))).round().clamp(1, 24), w = (room - (n - 1) * gap) / n;
    final h = w * 1.45, rows = ((size.height - top - low - 8) / (h + gap)).ceil();

    Widget box(String k, Rect r, {Widget? child, bool line = true, double round = 0, Color? fill}) {
      final on = k == at;
      return Positioned.fromRect(
        rect: Rect.fromLTWH(r.left * s, r.top * s, r.width * s, r.height * s),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => choose(k),
          onPanStart: (_) => choose(k),
          onPanUpdate: (d) => _drag(k, d.delta / s),
          child: Container(
            clipBehavior: Clip.hardEdge,
            decoration: BoxDecoration(
              color: on ? Color.alphaBlend(look.accent.withValues(alpha: .3), paper) : (fill ?? paper),
              border: line ? Border.all(color: on ? look.accent : ink.withValues(alpha: .55), width: on ? 2 : 1) : null,
              borderRadius: BorderRadius.circular(round * s),
            ),
            child: child,
          ),
        ),
      );
    }

    Widget words(double size, double wide, {bool strong = false}) => Container(
      height: math.max(1.5, size * text * s * .62),
      width: wide * text * s,
      margin: EdgeInsets.only(bottom: size * text * s * .6),
      decoration: BoxDecoration(
        color: at == 'text' ? look.accent : ink.withValues(alpha: strong ? .85 : .4),
        borderRadius: BorderRadius.circular(2),
      ),
    );
    final tag = 11.0 * value('tag'), art = value('art'), right = size.width - side - fold;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: ExcludeSemantics(
        child: Container(
          foregroundDecoration: BoxDecoration(
            border: Border.all(color: ink, width: 1.5),
            borderRadius: BorderRadius.circular(10),
          ),
          color: paper,
          child: Stack(
            children: [
              // Between the covers
              box('gap', Rect.fromLTRB(0, top, fold, size.height - low), line: false),
              for (var r = 0; r < rows; r++)
                for (var c = 0; c < n; c++)
                  box(
                    'covers',
                    Rect.fromLTWH(8 + c * (w + gap), top + 8 + r * (h + gap), w, h),
                    round: 4,
                    fill: Color.alphaBlend(ink.withValues(alpha: .1), paper),
                  ),
              for (var r = 0; r < rows; r++)
                for (var c = 0; c < n; c++)
                  box(
                    'tag',
                    Rect.fromLTWH(8 + c * (w + gap) + 4, top + 8 + r * (h + gap) + 4, math.min(tag * 3.6, w - 8), tag * 1.5),
                    round: 4,
                    fill: ink.withValues(alpha: .75),
                  ),
              box(
                'letters',
                Rect.fromLTWH(fold - letters, top, letters, size.height - top - low),
                line: at == 'letters',
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (var k = 0; k < 14; k++)
                      Container(
                        width: letters * .4 * s,
                        height: letters * .4 * s,
                        decoration: BoxDecoration(color: ink.withValues(alpha: .5), shape: BoxShape.circle),
                      ),
                  ],
                ),
              ),
              if (fits) ...[
                box(
                  pane,
                  Rect.fromLTWH(fold, 0, right, size.height - low),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB((16 + math.min(art, right - 80) + 16) * s, (top + 18) * s, 8 * s, 0),
                    child: OverflowBox(
                      alignment: Alignment.topLeft,
                      maxHeight: double.infinity,
                      maxWidth: double.infinity,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [words(20, 120, strong: true), words(15, 90), words(14, 100)],
                      ),
                    ),
                  ),
                ),
                box('art', Rect.fromLTWH(fold + 16, top + 16, math.min(art, right - 80), math.min(art, right - 80) * 1.3), round: 4),
                for (var k = 0; k < 7; k++)
                  if (top + 40 + art * 1.3 + k * 46 * text < size.height - low - 20)
                    box(
                      'text',
                      Rect.fromLTWH(fold + 16, top + 40 + math.min(art, right - 80) * 1.3 + k * 46 * text, right - 32, 24 * text),
                      line: false,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [words(16, math.min(90, right * .3)), words(16, math.min(60, right * .2))],
                      ),
                    ),
              ],
              box(
                'bar',
                Rect.fromLTRB(0, 0, fits ? fold : size.width - side, top),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: SizedBox(
                    height: bar * s * (spot == null ? 1 : 1.3),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        for (final x in const [22.0, 90.0, 22.0]) _blob(ink, x * s, (x > 50 ? 12 : 22) * s),
                      ],
                    ),
                  ),
                ),
              ),
              box(
                'tabs',
                side > 0 ? Rect.fromLTWH(size.width - side, 0, side, size.height) : Rect.fromLTWH(0, size.height - low, size.width, low),
                child: Padding(
                  padding: side > 0
                      ? EdgeInsets.only(top: size.height * (Pane.asideOf(context) ? .32 : .42) * s, bottom: pad.bottom * s)
                      : EdgeInsets.only(bottom: pad.bottom * s),
                  child: Flex(
                    direction: side > 0 ? Axis.vertical : Axis.horizontal,
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [for (var k = Pane.asideOf(context) ? -1 : 0; k < 3; k++) _blob(ink, 36 * tabs * s, 36 * tabs * s)],
                  ),
                ),
              ),
              if (fits)
                // The line itself, easier to take hold of than the space beside it
                Positioned(
                  left: fold * s - 14,
                  top: (size.height - low) * .5 * s - 24,
                  width: 28,
                  height: 48,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (_) => choose(pane),
                    onPanUpdate: (d) => _drag(pane, d.delta / s),
                    child: Center(
                      child: Container(
                        width: 9,
                        height: 34,
                        decoration: BoxDecoration(color: at == pane ? look.accent : ink, borderRadius: BorderRadius.circular(5)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static Widget _blob(Color ink, double w, double h) => Container(
    width: w,
    height: h,
    decoration: BoxDecoration(color: ink.withValues(alpha: .6), borderRadius: BorderRadius.circular(3)),
  );

  /// Away from where a part is fixed makes it larger.
  void _drag(String k, Offset by) {
    final side = pad.right >= 60;
    set(
      k,
      value(k) +
          switch (k) {
            'pane' || 'paneTall' => by.dx / size.width,
            'bar' => by.dy,
            'tabs' => (side ? -by.dx : -by.dy) / 56,
            'letters' => -by.dx,
            'gap' => by.dx / 4,
            'art' => by.dx,
            'covers' => by.dx / 112,
            _ => by.dx / 160,
          },
    );
  }
}
