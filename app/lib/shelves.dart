import 'package:material_ui/material_ui.dart';

import 'main.dart';
import 'many.dart';
import 'shelf.dart';
import 'ui.dart';

/// Pick a shelf, or make one. '' takes it off its shelf, and null changes nothing.
Future<String?> pickPlace(BuildContext context, String now) async {
  const fresh = '\u0000new';
  final app = AppScope.of(context);
  final to = await pick<String>(context, 'Shelf', {for (final p in app.places) p: p, '': 'No shelf', fresh: 'New shelf'}, now);
  if (to != fresh || !context.mounted) return to;
  return await askName(context, 'New shelf', '');
}

Future<String?> askName(BuildContext context, String title, String now, {String hint = 'Shelf 2, or Box in the closet', bool empty = false}) async {
  final box = TextEditingController(text: now);
  final name = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title, style: const TextStyle(fontSize: 18)),
      content: TextField(
        controller: box,
        autofocus: true,
        maxLength: 80,
        onSubmitted: (v) => Navigator.pop(c, v),
        decoration: InputDecoration(labelText: 'Name', hintText: hint, counterText: ''),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(c, box.text), child: const Text('Save')),
      ],
    ),
  );
  final clean = name?.replaceAll(RegExp(r'[\s,]+'), ' ').trim() ?? ''; // as the server keeps it
  return clean.isEmpty && !(empty && name != null) ? null : clean;
}

/// Every shelf or box, and how much is on it.
class ShelvesScreen extends StatelessWidget {
  const ShelvesScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context);
    Future<void> add() async {
      final name = await askName(context, 'New shelf', '');
      if (name != null && context.mounted) await attempt(context, () => app.savePlace(name));
    }

    return Column(
      children: [
        TitleBar('Shelves', leading: BackTo('Library', app.leaveExtra), actions: [BarButton(Icons.add, 'Add a shelf', add)]),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 34),
            children: [
              if (app.places.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'Name your shelves and boxes here. Then hold a series in a library, tick more if you like, and put them on one.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16, height: 1.4, color: look.dim),
                  ),
                ),
              for (final p in app.places)
                InkWell(
                  onTap: () => app.go(() => app.extra = 'shelf:$p'),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 56),
                    padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                    decoration: BoxDecoration(
                      color: look.row,
                      border: Border(bottom: BorderSide(color: look.line)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.shelves, color: look.accent, size: 24),
                        const SizedBox(width: 14),
                        Expanded(child: Text(p, style: const TextStyle(fontSize: 17))),
                        Text('${app.onPlace(p).length}', style: TextStyle(fontSize: 17, color: look.dim)),
                        Icon(Icons.chevron_right, color: look.dim, size: 22),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What is on one shelf.
class PlaceScreen extends StatelessWidget {
  const PlaceScreen(this.name, {super.key});
  final String name;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), all = app.onPlace(name);
    return Column(
      children: [
        if (app.picking)
          PickBar(() => all)
        else
          TitleBar(
            name,
            leading: BackTo('Shelves', app.leaveExtra),
            actions: [
              PopupMenuButton<String>(
                iconColor: Colors.white,
                color: look.sheet,
                onSelected: (v) async {
                  if (v == 'name') {
                    final to = await askName(context, 'Rename', name);
                    if (to == null || to == name || !context.mounted) return;
                    if (await attempt(context, () => app.savePlace(name, to))) app.go(() => app.extra = 'shelf:$to');
                  } else if (await attempt(context, () => app.removePlace(name))) {
                    app.leaveExtra();
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'name', child: Text('Rename')),
                  PopupMenuItem(value: 'remove', child: Text('Remove this shelf, not what is on it')),
                ],
              ),
            ],
          ),
        Expanded(
          child: all.isEmpty
              ? Center(
                  child: Text('Nothing here yet', style: TextStyle(fontSize: 16, color: look.dim)),
                )
              : Shelf('shelf $name', all.length, columns: lineColumns, (context, k, _) => ItemRow(all[k])),
        ),
      ],
    );
  }
}
