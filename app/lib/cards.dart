import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:text_sight/text_sight.dart' hide TextSight;

import 'journal.dart';
import 'library.dart' show plural;
import 'main.dart';
import 'model.dart';
import 'reader.dart';
import 'state.dart';
import 'ui.dart';

/// Lay cards down one after another. Each is named on the phone and lands in the list, to be added all at once.
class CardScan extends StatefulWidget {
  const CardScan(this.library, this.onLibrary, {super.key});
  final Library library;
  final VoidCallback onLibrary;
  @override
  State<CardScan> createState() => _CardScanState();
}

class _CardScanState extends State<CardScan> {
  static final _only = <String, CardSet?>{}; // the set a stack is from, for each game, while the app is open
  static String _condition = '';
  CardReader? reader;
  String problem = '';
  bool typing = false, stuck = false;
  DateTime on = DateTime.now();
  (String, bool)? said; // the last card, shown over the camera
  Timer? _quiet;

  String get game => widget.library.game;
  AppState get app => AppScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reader == null && problem.isEmpty) _load();
  }

  @override
  void dispose() {
    _quiet?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final index = await app.cardIndex(game);
      if (mounted) setState(() => reader = CardReader(index)..only = _only[game]?.id ?? '');
    } catch (e, stack) {
      if (e is! ApiError) app.journal.error(e, stack, 'loading the card list');
      if (mounted) setState(() => problem = e is ApiError ? e.message : 'The list of cards could not be read.');
    }
  }

  void _put(Print p, {String finish = '', bool sure = true, List<Print> choices = const [], String scan = ''}) {
    app.toTray(TrayCard(p, finish: finish, condition: _condition, unsure: !sure, choices: choices, scan: scan));
    _quiet?.cancel();
    _quiet = Timer(const Duration(seconds: 2), () => mounted ? setState(() => said = null) : null);
    setState(() => said = !sure ? ('${p.name}: pick the printing below', false) : ('${p.name}, ${p.label}', true));
  }

  void _saw(List<Line> lines) {
    final r = reader!, before = r.working;
    final now = DateTime.now(), read = r.see(lines, now);
    if (read == null) {
      final lost = r.stuck(now);
      if (lost && !stuck) app.journal.note('unread', 'Text in view, but no card in it', _seen(lines, now));
      if ((r.working != before || lost != stuck) && mounted) setState(() => stuck = lost);
      return;
    }
    read.sure ? HapticFeedback.mediumImpact() : HapticFeedback.heavyImpact();
    final what = '${read.card.name} (${read.card.code}${read.finish.isEmpty ? '' : ' ${read.finish}'})';
    final scan = app.journal.note(read.sure ? 'card' : 'asked', what, {..._seen(lines, now), if (!read.sure) 'choices': read.options.length});
    _put(read.card, finish: read.finish, sure: read.sure, choices: read.sure ? const [] : read.options, scan: scan);
  }

  Map<String, dynamic> _seen(List<Line> lines, DateTime now) => {
    'game': game,
    'ms': reader!.took(now),
    'frames': reader!.frames,
    if (reader!.only.isNotEmpty) 'set': reader!.only,
    'lines': Journal.lines(lines), //
  };

  bool _typed(String set, String number, String finish) {
    final p = reader!.index.byCode[cardCode(game, set, number, '')];
    if (p != null) _put(p, finish: finish);
    return p != null;
  }

  Future<void> _pickSet() async {
    final s = await showDialog<(CardSet?,)>(context: context, builder: (_) => SetPicker(reader!.index, any: true));
    if (s == null) return;
    setState(() {
      _only[game] = s.$1;
      reader!
        ..only = s.$1?.id ?? ''
        ..reset();
    });
  }

  Future<void> _paste() async {
    final c = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Paste a list', style: TextStyle(fontSize: 18)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Paste a file exported from another app, or a line for each card, such as “4 Sol Ring (FIC) 358”.',
              style: TextStyle(fontSize: 14, color: Look.of(context).dim),
            ),
            TextField(controller: c, autofocus: true, minLines: 4, maxLines: 8, style: const TextStyle(fontSize: 14)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Read list')),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    await attempt(context, () async {
      final missed = await app.pasteCards(game, text);
      if (missed.isEmpty || !mounted) return;
      await showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('${plural(missed.length, 'line')} matched no card', style: const TextStyle(fontSize: 18)),
          content: SingleChildScrollView(child: SelectableText(missed.join('\n'), style: const TextStyle(fontSize: 14))),
          actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('OK'))],
        ),
      );
    });
  }

  Future<void> _addAll() async {
    final messenger = ScaffoldMessenger.of(context);
    await attempt(context, () async {
      final result = await app.addTray(widget.library.id, on);
      if (app.trayNote.isEmpty) messenger.showSnackBar(SnackBar(content: Text(result)));
    });
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final r = reader;
    final Widget view = r == null
        ? ColoredBox(
            color: look.row,
            child: Center(
              child: problem.isEmpty
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 12),
                        Text('Getting the list of cards', style: TextStyle(color: look.dim)),
                      ],
                    )
                  : Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(problem, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
                          TextButton(
                            onPressed: () {
                              setState(() => problem = '');
                              _load();
                            },
                            child: const Text('Try again'),
                          ),
                        ],
                      ),
                    ),
            ),
          )
        : typing
        ? CardEntry(r.index, _typed, onCamera: () => setState(() => typing = false))
        : CardCamera(
            onLines: _saw,
            onType: () => setState(() => typing = true),
            message:
                said?.$1 ??
                (stuck
                    ? 'Can’t read this one. Move closer, or find it by name'
                    : r.working.isEmpty
                    ? 'Fill the outline with one card'
                    : 'Reading ${r.working}'),
            good: said?.$2,
          );

    Widget option(String label, String value, VoidCallback onTap) => Expanded(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(fontSize: 12, color: look.dim)),
              Row(
                children: [
                  Flexible(
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                  ),
                  Icon(Icons.arrow_drop_down, size: 20, color: look.dim),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    final tray = app.tray;
    final ready = tray.where((t) => !t.unsure).fold(0, (n, t) => n + t.count);
    final unsure = tray.where((t) => t.unsure).length;
    final today = isoDate(on) == isoDate(DateTime.now());
    final list = Column(
      children: [
        Container(
          decoration: BoxDecoration(
            color: look.row,
            border: Border(bottom: BorderSide(color: look.line)),
          ),
          child: Row(
            children: [
              option('Library', widget.library.name, widget.onLibrary),
              option('Set', _only[game]?.name ?? 'Any', () => r == null ? null : _pickSet()),
              option('Condition', cardConditions[_condition]!, () async {
                final v = await pick(context, 'Condition of the next cards', cardConditions, _condition);
                if (v != null) setState(() => _condition = v);
              }),
            ],
          ),
        ),
        if (app.trayNote.isNotEmpty)
          Container(
            color: look.row,
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(app.trayNote, style: TextStyle(fontSize: 14, color: look.warn)),
                ),
                IconButton(onPressed: () => app.go(() => app.trayNote = ''), icon: const Icon(Icons.close, size: 20), tooltip: 'Dismiss'),
              ],
            ),
          ),
        Expanded(
          child: tray.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      'Cards you scan are listed here, then added together',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 16, color: look.dim),
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: tray.length,
                  itemBuilder: (_, i) => _TrayRow(tray[i], key: ObjectKey(tray[i])),
                ),
        ),
        if (tray.isNotEmpty)
          Container(
            padding: EdgeInsets.fromLTRB(12, 8, 12, 8 + MediaQuery.paddingOf(context).bottom * .6),
            decoration: BoxDecoration(
              color: look.row,
              border: Border(top: BorderSide(color: look.line)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () async {
                      final d = await showDatePicker(context: context, initialDate: on, firstDate: DateTime(1993), lastDate: DateTime.now());
                      if (d != null) setState(() => on = d);
                    },
                    child: Text(
                      unsure > 0 ? '${plural(unsure, 'card')} left to pick' : 'Date added: ${today ? 'today' : prettyDate(isoDate(on))}',
                      style: TextStyle(fontSize: 14, color: unsure > 0 ? look.warn : look.dim),
                    ),
                  ),
                ),
                FilledButton(
                  onPressed: ready == 0 ? null : _addAll,
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    backgroundColor: look.accent,
                    foregroundColor: look.dark ? Colors.black : Colors.white,
                  ),
                  child: Text('Add ${plural(ready, 'card')}'),
                ),
              ],
            ),
          ),
      ],
    );

    return LayoutBuilder(
      builder: (context, box) => Column(
        children: [
          TitleBar(
            'Scan',
            leading: TextButton(
              onPressed: r == null ? null : () => findCard(context, r.index).then((p) => p == null || !mounted ? null : _put(p)),
              child: const Text('Find by name', style: TextStyle(color: Colors.white, fontSize: 16)),
            ),
            actions: [
              BarButton(Icons.playlist_add, 'Paste a list', _paste),
              if (tray.isNotEmpty)
                BarButton(Icons.delete_outline, 'Clear the list', () async {
                  final sure = await pick(context, 'Clear ${plural(tray.length, 'line')} without adding?', const {true: 'Clear the list'}, null);
                  if (sure == true) {
                    tray.clear();
                    app.trayNote = '';
                    app.trayChanged();
                  }
                }),
            ],
          ),
          Expanded(
            child: box.maxWidth > box.maxHeight
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: view),
                      Expanded(child: list),
                    ],
                  )
                : Column(
                    children: [
                      SizedBox(height: box.maxHeight * (typing ? .38 : .5), child: view),
                      Expanded(child: list),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// The camera, reading text all the time. No picture is kept or sent.
class CardCamera extends StatefulWidget {
  const CardCamera({super.key, required this.onLines, required this.onType, required this.message, this.good});
  final ValueChanged<List<Line>> onLines;
  final VoidCallback onType;
  final String message;
  final bool? good;
  @override
  State<CardCamera> createState() => _CardCameraState();
}

class _CardCameraState extends State<CardCamera> {
  final camera = preview
      ? null
      : TextSightController(
          resolution: CaptureResolution.high, // collector numbers are about a millimetre tall
          options: const TextSightOptions(darwin: _darwin),
        );
  static const _darwin = DarwinOptions(recognitionLevel: RecognitionLevel.accurate, usesLanguageCorrection: false);
  Size view = Size.zero;
  Rect shown = const Rect.fromLTWH(0, 0, 1, 1);
  bool denied = false, resting = false;
  DateTime _busy = DateTime.now();
  Timer? _idle;

  @override
  void initState() {
    super.initState();
    if (camera == null) return;
    unawaited(_start());
    _idle = Timer.periodic(const Duration(seconds: 5), (_) => DateTime.now().difference(_busy).inSeconds > 45 ? _rest(true) : null);
  }

  Future<void> _start() async {
    await Future<void>.delayed(const Duration(milliseconds: 300)); // let the barcode camera close first
    if (!mounted) return;
    final allowed = await camera!.requestCameraPermission();
    if (!mounted) return;
    void trouble(Object e) => mounted ? AppScope.of(context).journal.note('camera', 'Card camera: $e') : null;
    if (allowed != CameraPermissionStatus.granted) {
      trouble(allowed);
      return setState(() => denied = true);
    }
    unawaited(TextSightModel.ensureReady().then((_) {}, onError: trouble));
    try {
      await camera!.start();
    } on PlatformException catch (e) {
      trouble(e);
      if (mounted) setState(() => denied = true);
    }
  }

  @override
  void dispose() {
    _idle?.cancel();
    camera?.dispose();
    super.dispose();
  }

  /// Reading constantly warms the phone, so stop when nothing has been in view for a while.
  void _rest(bool on) {
    if (on == resting || !mounted) return;
    setState(() => resting = on);
    _busy = DateTime.now();
    unawaited((on ? camera!.pauseRecognition() : camera!.start()).catchError((_) {}));
    if (on && camera!.isTorchEnabled) unawaited(camera!.updateTorchEnabled(enabled: false).catchError((_) {}));
  }

  void _see(TextSightCapture c) {
    if (c.lines.length > 2) _busy = DateTime.now();
    // Read only the part of the picture on screen. A smaller part is read at full detail.
    final scale = [view.width / c.imageSize.width, view.height / c.imageSize.height].reduce((a, b) => a > b ? a : b);
    if (scale.isFinite && scale > 0) {
      final w = (view.width / scale / c.imageSize.width).clamp(0.05, 1.0), h = (view.height / scale / c.imageSize.height).clamp(0.05, 1.0);
      final part = Rect.fromLTWH((1 - w) / 2, (1 - h) / 2, w, h);
      if ((part.width - shown.width).abs() > .02 || (part.height - shown.height).abs() > .02) {
        shown = part;
        unawaited(camera!.updateOptions(TextSightOptions(roi: part, darwin: _darwin)).catchError((_) {}));
      }
    }
    widget.onLines([
      for (final l in c.lines) (text: l.text, top: (l.boundingBox.top - shown.top) / shown.height, height: l.boundingBox.height / shown.height),
    ]);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      view = box.biggest;
      final tall = box.maxHeight * .94 < box.maxWidth * .94 * 88 / 63 ? box.maxHeight * .94 : box.maxWidth * .94 * 88 / 63;
      return GestureDetector(
        onTap: () => _rest(false),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Colors.black),
            if (denied)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Turn on camera access in your phone’s Settings.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 16),
                  ),
                ),
              )
            else if (camera case final camera?)
              ClipRect(
                child: TextSightView(controller: camera, onResult: _see, fit: BoxFit.cover),
              )
            else
              const ColoredBox(color: Color(0xFF3A3D40)),
            Center(
              child: Container(
                width: tall * 63 / 88,
                height: tall,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: switch (widget.good) {
                      true => const Color(0xFF6FCF97),
                      false => const Color(0xFFFFB454),
                      null => Colors.white70,
                    },
                    width: widget.good == null ? 2 : 4,
                  ),
                  borderRadius: BorderRadius.circular(tall * .04),
                ),
              ),
            ),
            Positioned(
              left: 8,
              right: 8,
              bottom: 8,
              child: Center(
                child: Semantics(
                  liveRegion: true,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: .72), borderRadius: BorderRadius.circular(8)),
                    child: Text(
                      resting ? 'Resting. Tap to scan again' : widget.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              right: 0,
              top: 0,
              child: Column(
                children: [
                  IconButton(
                    tooltip: 'Light',
                    onPressed: () => camera?.updateTorchEnabled(enabled: !camera!.isTorchEnabled).catchError((_) {}),
                    icon: const Icon(Icons.flashlight_on, color: Colors.white),
                  ),
                  IconButton(
                    tooltip: 'Type card numbers',
                    onPressed: widget.onType,
                    icon: const Icon(Icons.keyboard, color: Colors.white),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// A card's picture, straight from your server.
class CardPicture extends StatelessWidget {
  const CardPicture(this.code, this.width, {super.key, this.name = ''});
  final String code, name;
  final double width;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context);
    final blank = Container(
      color: look.line,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(3),
      child: Text(
        name,
        maxLines: 3,
        textAlign: TextAlign.center,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: width * .13),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(width * .05),
      child: SizedBox(
        width: width,
        height: width * 1.396,
        child: MediaQuery.withNoTextScaling(
          child: Image.network(
            '${app.server}/api/cards/picture?code=${Uri.encodeQueryComponent(code)}',
            headers: app.headers,
            fit: BoxFit.cover,
            frameBuilder: (_, child, frame, now) => frame == null && !now ? blank : child,
            errorBuilder: (_, _, _) => blank,
          ),
        ),
      ),
    );
  }
}

String _finish(TrayCard c, [String? of]) => finishNames[c.game]![of ?? c.finish]!;

class _TrayRow extends StatelessWidget {
  const _TrayRow(this.card, {super.key});
  final TrayCard card;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context);
    final own = app.have(card.code, card.finish), others = app.have(card.code) - own;
    void change(void Function() f) {
      f();
      app.trayChanged();
    }

    return InkWell(
      onTap: () => showDialog<void>(context: context, builder: (_) => _EditCard(card)),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 7, 2, 7),
        decoration: BoxDecoration(
          color: look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          children: [
            CardPicture(card.code, 40, name: card.name),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    card.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  if (card.unsure)
                    Text('Pick the printing', style: TextStyle(fontSize: 14, color: look.warn))
                  else ...[
                    Text(
                      [card.label, card.set].join(', '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: look.dim),
                    ),
                    Row(
                      children: [
                        Flexible(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () async {
                              final v = await pick(context, 'Finish', finishNames[card.game]!, card.finish);
                              if (v == null) return;
                              app.corrected(card, 'Finish', _finish(card), _finish(card, v));
                              change(() => card.finish = v);
                            },
                            child: Padding(
                              padding: const EdgeInsets.only(top: 3, right: 10),
                              child: Text(
                                '${finishNames[card.game]![card.finish]} ▾',
                                maxLines: 1,
                                style: TextStyle(fontSize: 14, color: look.accent, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ),
                        if (own + others > 0)
                          Flexible(
                            child: Text(
                              own > 0 ? 'You own $own' : 'You own $others in another finish',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13, color: look.dim),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            IconButton(
              tooltip: card.count > 1 ? 'One less' : 'Remove',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                if (card.count == 1) app.corrected(card, 'Removed', card.label, '');
                change(() => card.count > 1 ? card.count-- : app.tray.remove(card));
              },
              icon: Icon(card.count > 1 ? Icons.remove : Icons.close, size: 20, color: look.dim),
            ),
            Text('${card.count}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            IconButton(
              tooltip: 'One more',
              visualDensity: VisualDensity.compact,
              onPressed: () => change(() => card.count++),
              icon: Icon(Icons.add, size: 20, color: look.accent),
            ),
          ],
        ),
      ),
    );
  }
}

/// Fix a card in the list: its printing, finish and condition.
class _EditCard extends StatefulWidget {
  const _EditCard(this.card);
  final TrayCard card;
  @override
  State<_EditCard> createState() => _EditCardState();
}

class _EditCardState extends State<_EditCard> {
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), card = widget.card;
    final index = app.cards[card.game];
    // "EX", "V" and the like are drawn as logos, so for Pokémon offer every card with this name in it.
    final key = nameKey(card.name.split(' // ').first);
    final names = [
      for (final e in index?.byName.entries ?? const <MapEntry<String, List<Print>>>[])
        if (e.key == key || card.game == 'pkm' && key.length > 3 && e.key.contains(key))
          ...e.value.where((p) => card.game == 'pkm' || p.name == card.name),
    ]..sort((a, b) => a.name.length.compareTo(b.name.length));
    final all = card.unsure ? {for (final c in card.choices) ?index?.byCode[c], ...names}.toList() : names; // likeliest first, then the rest
    void change(void Function() f) {
      setState(f);
      app.trayChanged();
    }

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      contentPadding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      title: Text(card.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18)),
      content: SizedBox(
        width: 460,
        height: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Segments(finishNames[card.game]!.values.toList(), finishNames[card.game]!.keys.toList().indexOf(card.finish), (i) {
              final v = finishNames[card.game]!.keys.elementAt(i);
              app.corrected(card, 'Finish', _finish(card), _finish(card, v));
              change(() => card.finish = v);
            }),
            InkWell(
              onTap: () async {
                final v = await pick(context, 'Condition', cardConditions, card.condition);
                if (v != null) change(() => card.condition = v);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text('Condition: ${cardConditions[card.condition]} ▾', style: TextStyle(fontSize: 15, color: look.accent)),
              ),
            ),
            Text(card.unsure ? 'Which one is it?' : 'Printing', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Expanded(
              child: LayoutBuilder(
                builder: (_, box) {
                  final w = (box.maxWidth - 16) / 3;
                  return GridView.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      mainAxisExtent: w * 1.396 + MediaQuery.textScalerOf(context).scale(42),
                    ),
                    itemCount: all.length,
                    itemBuilder: (_, i) {
                      final p = all[i], on = !card.unsure && p.code == card.code;
                      return GestureDetector(
                        onTap: () {
                          app.corrected(
                            card,
                            card.unsure ? 'Picked' : 'Printing',
                            card.unsure ? 'choice ${i + 1} of ${all.length}' : card.label,
                            '${p.name} ${p.label}',
                          );
                          change(() {
                            card
                              ..use(p)
                              ..unsure = false
                              ..choices = [];
                            if (p.usual.isNotEmpty) card.finish = p.usual;
                          });
                          Navigator.pop(context);
                        },
                        child: Column(
                          children: [
                            Container(
                              foregroundDecoration: on
                                  ? BoxDecoration(
                                      border: Border.all(color: look.accent, width: 3),
                                      borderRadius: BorderRadius.circular(w * .05),
                                    )
                                  : null,
                              child: CardPicture(p.code, w, name: p.set.name),
                            ),
                            Text(p.label, maxLines: 1, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                            Text(
                              '${p.set.name}, ${p.set.year}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: look.dim),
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
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.pop(context);
            app.corrected(card, 'Removed', card.label, '');
            app.tray.remove(card);
            app.trayChanged();
          },
          child: const Text('Remove'),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
      ],
    );
  }
}

/// Search every card by name, with no signal needed.
Future<Print?> findCard(BuildContext context, CardIndex index) => showDialog<Print>(
  context: context,
  builder: (_) => _PickList<Print>('Card name', (words) {
    if (words.join().length < 2) return const [];
    final keys = [for (final w in words) nameKey(w)];
    final names = index.byName.keys.where((k) => keys.every(k.contains)).toList()..sort((a, b) => a.length.compareTo(b.length));
    return [
      for (final n in names.take(40))
        for (final p in index.byName[n]!.take(60)) (p, p.name, '${p.label}, ${p.set.name}, ${p.set.year}'),
    ];
  }),
);

class SetPicker extends StatelessWidget {
  const SetPicker(this.index, {super.key, this.any = false});
  final CardIndex index;
  final bool any;
  @override
  Widget build(BuildContext context) => _PickList<(CardSet?,)>('Set name or code', (words) {
    final sets = index.sets.values.where((s) => words.every('${s.name} ${s.id} ${s.printed} ${s.year}'.toLowerCase().contains)).toList();
    if (words.join().isNotEmpty) sets.sort((a, b) => a.name.length.compareTo(b.name.length)); // the plain set before its spin-offs
    return [
      if (any && words.join().isEmpty) ((null,), 'Any set', 'Read the set from each card'),
      for (final s in sets) ((s,), s.name, [if (s.printed.isNotEmpty) s.printed, '${s.year}'].join(', ')),
    ];
  });
}

/// A search box over a list. [find] gives the value, title and hint of each match.
class _PickList<T> extends StatefulWidget {
  const _PickList(this.label, this.find);
  final String label;
  final List<(T, String, String)> Function(List<String> words) find;
  @override
  State<_PickList<T>> createState() => _PickListState<T>();
}

class _PickListState<T> extends State<_PickList<T>> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final list = widget.find(query.toLowerCase().split(' '));
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      contentPadding: const EdgeInsets.fromLTRB(0, 16, 0, 0),
      content: SizedBox(
        width: 420,
        height: 480,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: TextField(
                autofocus: true,
                onChanged: (v) => setState(() => query = v),
                decoration: InputDecoration(labelText: widget.label, prefixIcon: const Icon(Icons.search)),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: list.length,
                itemBuilder: (_, i) => ListTile(
                  title: Text(list[i].$2),
                  subtitle: Text(list[i].$3, style: TextStyle(color: Look.of(context).dim)),
                  onTap: () => Navigator.pop(context, list[i].$1),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
    );
  }
}

/// For a card the camera can't read: pick the set once, then type the number printed on each card.
class CardEntry extends StatefulWidget {
  const CardEntry(this.index, this.onCard, {super.key, required this.onCamera});
  final CardIndex index;
  final bool Function(String set, String number, String finish) onCard; // false if there is no such card
  final VoidCallback onCamera;
  @override
  State<CardEntry> createState() => _CardEntryState();
}

class _CardEntryState extends State<CardEntry> {
  static final _last = <String, CardSet>{}; // the set in use for each game, while the app is open
  final number = TextEditingController();
  final focus = FocusNode();
  String finish = '', missing = '';

  String get game => widget.index.game;

  @override
  void dispose() {
    number.dispose();
    focus.dispose();
    super.dispose();
  }

  Future<void> _pickSet() async {
    final s = await showDialog<(CardSet?,)>(context: context, builder: (_) => SetPicker(widget.index));
    if (s?.$1 == null || !mounted) return;
    setState(() => _last[game] = s!.$1!);
    focus.requestFocus();
  }

  void _send() {
    final set = _last[game];
    if (set == null) {
      _pickSet();
      return;
    }
    final n = number.text.trim();
    setState(() => missing = n.isEmpty || widget.onCard(set.id, n, finish) ? '' : n);
    number.clear();
    focus.requestFocus(); // keep the keyboard up for the next card
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final finishes = finishNames[game]!;
    return ColoredBox(
      color: look.row,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              InkWell(
                onTap: _pickSet,
                child: InputDecorator(
                  decoration: const InputDecoration(labelText: 'Set', suffixIcon: Icon(Icons.arrow_drop_down), isDense: true),
                  child: Text(
                    _last[game]?.name ?? 'Choose a set',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: number,
                      focusNode: focus,
                      keyboardType: TextInputType.visiblePassword, // letters and digits, no autocorrect: some numbers are "GG01"
                      textInputAction: TextInputAction.done,
                      inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'[\s:]'))],
                      onEditingComplete: _send,
                      decoration: InputDecoration(
                        labelText: 'Card number',
                        hintText: '136',
                        isDense: true,
                        errorText: missing.isEmpty ? null : 'No card $missing in this set',
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  TextButton(onPressed: _send, child: const Text('List it')),
                  IconButton(
                    tooltip: 'Use the camera',
                    onPressed: widget.onCamera,
                    icon: Icon(Icons.photo_camera, color: look.accent),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Segments(finishes.values.toList(), finishes.keys.toList().indexOf(finish), (i) => setState(() => finish = finishes.keys.elementAt(i))),
            ],
          ),
        ),
      ),
    );
  }
}
