import 'package:material_ui/material_ui.dart';

import 'main.dart';
import 'model.dart';
import 'state.dart';
import 'ui.dart';

/// Which volumes a box set holds. Each becomes a volume of its own in the series, and the box keeps the barcode.
Future<void> askInside(BuildContext context, AppState app, Item box) => showDialog<void>(context: context, builder: (_) => _BoxDialog(app, box));

class _BoxDialog extends StatefulWidget {
  const _BoxDialog(this.app, this.box);
  final AppState app;
  final Item box;
  @override
  State<_BoxDialog> createState() => _BoxDialogState();
}

class _BoxDialogState extends State<_BoxDialog> {
  late final held = widget.box.holds.split('–');
  late final series = TextEditingController(
    text: widget.box.series.isNotEmpty
        ? widget.box.series
        : widget.box.title
              .split(RegExp(r'[\s,:(–-]*(?:\bvol(?:ume)?s?\b|\b(?:the )?(?:complete )?(?:manga |comic )?box(?:ed)? set\b)', caseSensitive: false))
              .first,
  );
  late final first = TextEditingController(text: held.first.isEmpty ? '1' : held.first);
  late final last = TextEditingController(text: held.length < 2 ? '' : held.last);
  bool busy = false;

  Future<void> save(int from, int to) async {
    setState(() => busy = true);
    final ok = await attempt(context, () => widget.app.unpack(widget.box.id, from, to, series.text.trim()));
    if (!mounted) return;
    ok ? Navigator.pop(context) : setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final from = int.tryParse(first.text) ?? 0, to = int.tryParse(last.text) ?? 0, good = from > 0 && to >= from && series.text.trim().isNotEmpty;
    Widget number(TextEditingController c, String label) => Expanded(
      child: TextField(
        controller: c,
        keyboardType: TextInputType.number,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(labelText: label),
      ),
    );
    return AlertDialog(
      title: const Text('Box set', style: TextStyle(fontSize: 18)),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Each volume inside shows in its series, marked as part of this box set.',
                style: TextStyle(fontSize: 14, height: 1.35, color: Look.of(context).dim),
              ),
              TextField(
                controller: series,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Series'),
              ),
              Row(children: [number(first, 'First volume'), const SizedBox(width: 16), number(last, 'Last volume')]),
              if (busy) const Padding(padding: EdgeInsets.only(top: 14), child: LinearProgressIndicator()),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.box.isBox) TextButton(onPressed: busy ? null : () => save(0, 0), child: const Text('Not a box set')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(onPressed: busy || !good ? null : () => save(from, to), child: const Text('Save')),
      ],
    );
  }
}

/// The mark on every volume that came in a box, so nobody takes it for one bought on its own.
class BoxBand extends StatelessWidget {
  const BoxBand(this.width, {super.key});
  final double width;
  @override
  Widget build(BuildContext context) => Container(
    width: width,
    padding: EdgeInsets.symmetric(vertical: width * .025, horizontal: 2),
    alignment: Alignment.center,
    color: const Color(0xE6101214),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.inventory_2_outlined, size: (width * .13).clamp(9, 20), color: Colors.white),
          SizedBox(width: width * .04),
          Text(
            'Box set',
            textScaler: TextScaler.noScaling,
            style: TextStyle(fontSize: (width * .12).clamp(8, 19), height: 1.2, fontWeight: FontWeight.w700, color: Colors.white),
          ),
        ],
      ),
    ),
  );
}

/// One line above a series for each box set in it. It opens the box: its barcode, date and notes.
class BoxLine extends StatelessWidget {
  const BoxLine(this.box, {super.key});
  final Item box;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return InkWell(
      onTap: () => AppScope.of(context).select(box.id),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        decoration: BoxDecoration(
          color: Color.alphaBlend(look.accent.withValues(alpha: .1), look.row),
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          children: [
            Icon(Icons.inventory_2_outlined, size: 20, color: look.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Text('Vol. ${box.holds} came as one box set', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            ),
            Icon(Icons.chevron_right, color: look.dim, size: 22),
          ],
        ),
      ),
    );
  }
}
