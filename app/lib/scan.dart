import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'add.dart';
import 'cards.dart';
import 'main.dart';
import 'match.dart';
import 'model.dart';
import 'state.dart';
import 'ui.dart';

/// Barcodes for most things. Cards have none, so a card library gets a camera that reads the card itself.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});
  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  String? library;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    library ??= app.library.isCard ? app.library.id : '';
    final cards = app.libraries.where((l) => l.id == library && l.isCard).firstOrNull;
    Future<void> choose() async {
      final v = await pick(context, 'Put scans in', {'': 'Automatic, by barcode', for (final l in app.libraries) l.id: l.name}, library);
      if (v != null) setState(() => library = v);
    }

    return cards == null ? BarcodeScan(library!, choose) : CardScan(cards, choose, key: ValueKey(cards.id));
  }
}

/// Keep the camera open and scan a whole stack. Each code lands in the list below it.
class BarcodeScan extends StatefulWidget {
  const BarcodeScan(this.library, this.onLibrary, {super.key});
  final String library;
  final VoidCallback onLibrary;
  @override
  State<BarcodeScan> createState() => _BarcodeScanState();
}

class _BarcodeScanState extends State<BarcodeScan> {
  final camera = preview
      ? null
      : MobileScannerController(
          formats: const [BarcodeFormat.ean13, BarcodeFormat.upcA, BarcodeFormat.upcE],
          detectionSpeed: DetectionSpeed.normal,
          detectionTimeoutMs: 400,
        );
  AppState get app => AppScope.of(context);
  List<ScanResult> get results => app.scans; // kept by the app, so looking at an item and coming back loses nothing
  final busy = <String>{};
  final seen = <String, DateTime>{}; // when the camera last had each barcode in view
  DateTime on = DateTime.now();
  bool add = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (preview && results.isEmpty) {
      final app = AppScope.of(context);
      Item? find(String t) => app.items.where((i) => i.heading == t).firstOrNull;
      for (final (t, r) in [
        ('Paper Comet, Vol. 5', 'added'),
        ('Paper Comet, Vol. 4', 'added'),
        ('Quiet Harbor, Vol. 3', 'owned'),
        ('Harbor Racer', 'added'),
      ]) {
        results.add(ScanResult('4902370550733', r, item: find(t), title: t));
      }
    }
  }

  @override
  void dispose() {
    camera?.dispose();
    super.dispose();
  }

  Future<void> handle(String code, {bool typed = false}) async {
    // The camera reports the same barcode many times a second. It counts again only after it was out of view.
    final now = DateTime.now(), before = seen[code];
    seen[code] = now;
    if (!typed && before != null && now.difference(before).inSeconds < 3 || busy.contains(code)) return;
    if (code.startsWith(RegExp('19[12]')) && code.length == 13) return; // price code on Japanese books
    HapticFeedback.mediumImpact();
    final app = this.app;
    // One line for each barcode. What was added a moment ago is not "already owned".
    final at = results.indexWhere((r) => AppState.ean(r.code) == AppState.ean(code));
    if (at >= 0) {
      final r = results[at];
      final fresh = const ['added', 'linked', 'copied', 'corrected'].contains(r.result) && app.items.any((i) => i.id == r.item?.id);
      setState(() => results.removeAt(at));
      if (fresh || r.result == 'queued' || r.open && !r.busy) return setState(() => results.insert(0, r));
    }
    setState(() => busy.add(code));
    try {
      final r = await app.scan(code, library: widget.library, on: on, add: add);
      if (r.result == 'owned') HapticFeedback.heavyImpact();
      app.scanned(r);
    } on ApiError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => busy.remove(code));
    }
  }

  /// What to do about a scan that asked: [work] gives the line that takes its place.
  Future<void> settle(ScanResult r, Future<ScanResult> Function() work) async {
    if (busy.contains(r.code)) return;
    setState(() => busy.add(r.code));
    await attempt(context, () async {
      app.scanned(await work(), instead: r);
    });
    if (mounted) setState(() => busy.remove(r.code));
  }

  Future<void> match(ScanResult r) async {
    final app = this.app, book = AppState.ean(r.code).startsWith('97');
    final library = widget.library.isNotEmpty || book ? widget.library : app.libraries.where((l) => l.format == 'game').firstOrNull?.id ?? '';
    final m = await showDialog<Match>(
      context: context,
      builder: (_) => MatchDialog(app, code: r.code, library: library, query: r.result == 'check' ? r.title : ''),
    );
    if (m == null || !mounted) return;
    await settle(r, () async {
      if (m.mine != null) return app.link(r.code, m.mine!.id);
      // One that an older version saved without a title gets its details. Anything else is added now.
      if (r.item != null) return ScanResult(r.code, 'corrected', item: await app.rematch(r.item!.id, m.found!));
      return ScanResult(
        r.code,
        'added',
        item: await app.addFound(m.found!, code: r.code, on: on),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final today = isoDate(on) == isoDate(DateTime.now());
    final view = Stack(
      fit: StackFit.expand,
      children: [
        if (camera == null)
          const ColoredBox(
            color: Color(0xFF3A3D40),
            child: Center(child: _SampleBarcode()),
          )
        else
          MobileScanner(
            controller: camera,
            onDetect: (c) {
              for (final b in c.barcodes) {
                if (b.rawValue != null) handle(b.rawValue!);
              }
            },
            errorBuilder: (_, e) => _NoCamera(e.errorCode.name),
          ),
        Center(
          child: FractionallySizedBox(
            widthFactor: .72,
            heightFactor: .62,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 2),
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ),
        ),
        Positioned(
          right: 4,
          bottom: 4,
          child: Row(
            children: [
              IconButton(
                tooltip: 'Type a barcode',
                onPressed: _type,
                icon: const Icon(Icons.keyboard, color: Colors.white),
              ),
              IconButton(
                tooltip: 'Light',
                onPressed: () => camera?.toggleTorch(),
                icon: const Icon(Icons.flashlight_on, color: Colors.white),
              ),
            ],
          ),
        ),
      ],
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
    final names = {for (final l in AppScope.of(context).libraries) l.id: l.name};
    final list = Column(
      children: [
        Container(
          decoration: BoxDecoration(
            color: look.row,
            border: Border(bottom: BorderSide(color: look.line)),
          ),
          child: Row(
            children: [
              option('When scanned', add ? 'Add it' : 'Check only', () async {
                final v = await pick(context, 'When scanned', const {true: 'Add it to my library', false: 'Only check if I own it'}, add);
                if (v != null) setState(() => add = v);
              }),
              option('Library', names[widget.library] ?? 'Automatic', widget.onLibrary),
              option('Date added', today ? 'Today' : prettyDate(isoDate(on)), () async {
                final d = await showDatePicker(context: context, initialDate: on, firstDate: DateTime(1980), lastDate: DateTime.now());
                if (d != null) setState(() => on = d);
              }),
            ],
          ),
        ),
        if (busy.isNotEmpty) LinearProgressIndicator(minHeight: 2, color: look.accent),
        Expanded(
          child: results.isEmpty
              ? Center(
                  child: Text(
                    'Point the camera at a barcode',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16, color: look.dim),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 34),
                  itemCount: results.length,
                  itemBuilder: (context, i) {
                    final r = results[i], app = AppScope.of(context);
                    return _ResultRow(
                      r,
                      same: () => settle(r, () => app.link(r.code, r.item!.id)),
                      add: add || r.result == 'check' ? () => settle(r, () => app.scan(r.code, library: widget.library, on: on, ask: false)) : null,
                      match: () => match(r),
                      again: () => settle(r, () => app.scan(r.code, library: widget.library, on: on, add: r.adding)),
                      copy: () async {
                        if (await addAnother(context, app, r.item!) && mounted) {
                          app.scanned(ScanResult(r.code, 'copied', item: app.owned(r.code) ?? r.item), instead: r);
                        }
                      },
                    );
                  },
                ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, box) {
        final sideways = box.maxWidth > box.maxHeight;
        final bar = TitleBar(
          'Scan',
          leading: TextButton(
            onPressed: () => showDialog<void>(context: context, builder: (_) => AddByTitle(AppScope.of(context), widget.library, on)),
            child: const Text('Type a title', style: TextStyle(color: Colors.white, fontSize: 16)),
          ),
          actions: [
            if (results.isNotEmpty)
              TextButton(
                onPressed: app.clearScans,
                child: const Text('Clear', style: TextStyle(color: Colors.white, fontSize: 16)),
              ),
          ],
        );
        return Column(
          children: [
            bar,
            Expanded(
              child: sideways
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: view),
                        Expanded(child: list),
                      ],
                    )
                  : Column(
                      children: [
                        SizedBox(height: box.maxHeight * .34, child: view),
                        Expanded(child: list),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _type() async {
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Type a barcode or ISBN', style: TextStyle(fontSize: 18)),
        content: TextField(controller: c, autofocus: true, keyboardType: TextInputType.number, onSubmitted: (v) => Navigator.pop(d, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Look up')),
        ],
      ),
    );
    if (v != null && v.trim().isNotEmpty) await handle(v.trim(), typed: true);
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow(this.r, {required this.same, required this.add, required this.match, required this.copy, required this.again});
  final ScanResult r;
  final VoidCallback same, match, copy, again;
  final VoidCallback? add;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final look = Look.of(context);
    final warn = look.warn;
    final (icon, text, color) = switch (r.result) {
      'added' => (
        Icons.check_circle,
        '${r.item?.isBox ?? false ? 'Box set, volumes ${r.item!.holds}. ' : ''}Added${r.item == null ? '' : ' to ${app.libraryOf(r.item!).name}'}',
        look.dark ? const Color(0xFF6FCF97) : const Color(0xFF1E7F45),
      ),
      'owned' => (Icons.error, 'You already own this. Nothing was added', warn),
      'review' => (Icons.help, 'Saved. Needs a title', warn),
      'found' => (Icons.radio_button_unchecked, 'You don’t own this', look.accent),
      'twin' => (Icons.help, 'You own “${r.similar}” with another barcode. Is this it?', warn),
      'check' => (Icons.help, r.note.isNotEmpty ? 'Not sure. ${r.note}' : '${_edition(r.edition)}. Add it?', warn),
      'copied' => (Icons.check_circle, 'Copy added. You have ${r.item!.copyCount}', look.dark ? const Color(0xFF6FCF97) : const Color(0xFF1E7F45)),
      'linked' => (Icons.check_circle, 'Matched. Barcode saved', look.dark ? const Color(0xFF6FCF97) : const Color(0xFF1E7F45)),
      'queued' => (Icons.schedule, 'Saved. Will add when online', look.dim),
      'corrected' => (Icons.check_circle, 'Details saved', look.dark ? const Color(0xFF6FCF97) : const Color(0xFF1E7F45)),
      'not_found' when r.busy => (Icons.help, 'Couldn’t look it up just now. Nothing was added', warn),
      'not_found' when r.adding => (Icons.help, 'No match found. Nothing was added', warn),
      'not_found' => (Icons.help, 'You don’t own this. No match found', look.dim),
      _ => (Icons.block, 'Not a product barcode', look.dim),
    };
    final item = r.item;
    Widget button(String label, VoidCallback onTap) => TextButton(
      onPressed: onTap,
      child: Text(label, style: TextStyle(color: look.accent, fontSize: 15)),
    );
    final code = AppState.ean(r.code);
    final notBook = !code.startsWith('978') && !code.startsWith('979');
    return InkWell(
      onTap: item == null
          ? null
          : () => app.go(() {
              app.tab = 0;
              app.select(item.id);
            }),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          children: [
            if (item != null)
              Cover(item, width: 34)
            else
              Container(
                width: 34,
                height: 48,
                color: look.line,
                child: Icon(Icons.question_mark, size: 18, color: look.dim),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (r.result == 'twin' && r.title.isNotEmpty ? null : item?.heading) ?? (r.title.isEmpty ? 'Barcode ${r.code}' : r.title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  Row(
                    children: [
                      Icon(icon, size: 15, color: color),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          r.before.isEmpty ? text : '$text. You had one before: ${r.before}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, color: color),
                        ),
                      ),
                    ],
                  ),
                  if (r.similar.isNotEmpty && r.result != 'twin')
                    Text('Check first: you own “${r.similar}”', style: TextStyle(fontSize: 14, color: warn)),
                  if (r.result == 'found' && r.edition.isNotEmpty) Text(_edition(r.edition), style: TextStyle(fontSize: 14, color: warn)),
                  if (notBook && (r.result == 'review' || r.result == 'not_found'))
                    Text('If this is a book, scan the barcode that starts with 978', style: TextStyle(fontSize: 14, color: look.dim)),
                  if (r.result == 'owned' && item != null)
                    Wrap(
                      children: [
                        button(
                          'Open',
                          () => app.go(() {
                            app.tab = 0;
                            app.select(item.id);
                          }),
                        ),
                        button('Add copy', copy),
                      ],
                    ),
                  if (r.result == 'check') Wrap(children: [if (add != null) button('Add', add!), button('Find the right one', match)]),
                  if (r.result == 'not_found' && r.busy) Wrap(children: [button('Try again', again), button('Find it by name', match)]),
                  if (r.result == 'twin') Wrap(children: [button('Same one', same), if (add != null) button('Add as new', add!)]),
                ],
              ),
            ),
            if (r.result == 'review' || r.result == 'not_found' && !r.busy)
              button('Match', match)
            else if (item != null && !const ['twin', 'owned'].contains(r.result))
              Icon(Icons.chevron_right, color: look.dim),
          ],
        ),
      ),
    );
  }
}

String _edition(String e) => e == 'foreign' ? 'Edition from abroad' : '$e edition';

class _NoCamera extends StatefulWidget {
  const _NoCamera(this.why);
  final String why;
  @override
  State<_NoCamera> createState() => _NoCameraState();
}

class _NoCameraState extends State<_NoCamera> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    AppScope.of(context).journal.note('camera', 'Barcode camera: ${widget.why}');
  }

  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: Colors.black,
    child: Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Text(
          'Turn on camera access in your phone’s Settings.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white, fontSize: 16),
        ),
      ),
    ),
  );
}

/// Stands in for the camera picture in design previews.
class _SampleBarcode extends StatelessWidget {
  const _SampleBarcode();
  @override
  Widget build(BuildContext context) => Container(
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final n in const [1, 2, 1, 3, 1, 1, 2, 1, 3, 2, 1, 1, 2, 3, 1, 1, 2, 1, 1, 3, 1, 2, 1, 1, 2, 1, 3, 1, 1, 2])
              Container(
                width: n * 1.8,
                height: 62,
                color: Colors.black,
                margin: EdgeInsets.only(right: 1.8 * (4 - n) * .8),
              ),
          ],
        ),
        const Text('Camera view (sample)', style: TextStyle(fontSize: 12, color: Colors.black87)),
      ],
    ),
  );
}
