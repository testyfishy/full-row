import 'package:material_ui/material_ui.dart';

import 'main.dart';
import 'model.dart';
import 'shelves.dart';
import 'state.dart';
import 'ui.dart';

/// Takes the place of the title while things are ticked. [all] is what "Select all" covers.
class PickBar extends StatelessWidget {
  const PickBar(this.all, {super.key});
  final List<Item> Function() all;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), l = app.library, n = app.picked.length;
    Future<void> run(Map<String, dynamic> change) => attempt(context, () => app.many(change));
    return Container(
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
      decoration: BoxDecoration(
        color: look.dark ? const Color(0xFF16293D) : look.accent,
        border: look.dark ? Border(bottom: BorderSide(color: look.line)) : null,
      ),
      child: IconTheme(
        data: const IconThemeData(color: Colors.white, size: 24),
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              BarButton(Icons.close, 'Stop selecting', app.stopPicking),
              Expanded(
                child: Text(
                  '$n selected',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
                ),
              ),
              BarButton(Icons.shelves, 'Put on a shelf', () async {
                final to = await pickPlace(context, '');
                if (to != null) await run({'location': to});
              }),
              BarButton(Icons.sell_outlined, 'Tags', () async {
                final some = app.items.where((i) => app.picked.contains(i.id)).toList();
                final change = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => LabelDialog(app, some));
                if (change != null) await run(change);
              }),
              PopupMenuButton<String>(
                iconColor: Colors.white,
                color: look.sheet,
                tooltip: 'More',
                onSelected: (v) async {
                  switch (v) {
                    case 'all':
                      app.go(() => app.picked.addAll([for (final i in all()) i.id]));
                    case 'edit':
                      final change = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => _EditMany(l, n));
                      if (change != null) await run(change);
                    case 'move':
                      final to = await pick(context, 'Move to', {for (final l in app.libraries) l.id: l.name}, l.id);
                      if (to != null && to != l.id) await run({'library_id': to});
                    case 'delete':
                      final yes = await showDialog<bool>(
                        context: context,
                        builder: (c) => AlertDialog(
                          title: Text('Delete ${plural(n, 'item')}?'),
                          content: const Text('Their dates, notes and copies go too. This can’t be undone.'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Keep')),
                            TextButton(
                              onPressed: () => Navigator.pop(c, true),
                              child: Text('Delete $n', style: const TextStyle(color: Color(0xFFD23B2F))),
                            ),
                          ],
                        ),
                      );
                      if (yes == true) await run({'delete': true});
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'all', child: Text('Select all')),
                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(value: 'move', child: Text('Move to another library')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A round mark on a cover while several are being ticked.
class Ticked extends StatelessWidget {
  const Ticked(this.on, {super.key, required this.child});
  final bool? on; // null when nothing is being ticked
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    if (on == null) return child;
    return Stack(
      children: [
        child,
        Positioned(
          left: 4,
          top: 4,
          child: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: on! ? look.accent : Colors.black45,
              border: Border.all(color: Colors.white, width: 2),
            ),
            child: on! ? const Icon(Icons.check, size: 16, color: Colors.white) : null,
          ),
        ),
      ],
    );
  }
}

/// Only what is filled in changes.
class _EditMany extends StatefulWidget {
  const _EditMany(this.library, this.count);
  final Library library;
  final int count;
  @override
  State<_EditMany> createState() => _EditManyState();
}

class _EditManyState extends State<_EditMany> {
  late final boxes = {
    if (!widget.library.isCard) 'series': (TextEditingController(), 'Series'),
    if (!widget.library.isCard) 'creators': (TextEditingController(), widget.library.isPrint ? 'Author' : 'Developer'),
    if (!widget.library.isCard) 'publisher': (TextEditingController(), 'Publisher'),
  };
  String status = '';
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Edit ${widget.count}', style: const TextStyle(fontSize: 18)),
    content: SizedBox(
      width: 380,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Empty boxes stay as they are.', style: TextStyle(fontSize: 14, color: Look.of(context).dim)),
            for (final (box, label) in boxes.values)
              TextField(
                controller: box,
                decoration: InputDecoration(labelText: label),
              ),
            if (!widget.library.isCard && !widget.library.isHardware)
              DropdownButtonFormField<String>(
                initialValue: status,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Status'),
                onChanged: (v) => status = v!,
                items: [
                  const DropdownMenuItem(value: '', child: Text('Leave as it is')),
                  for (final s in const ['unread', 'in_progress', 'done']) DropdownMenuItem(value: s, child: Text(widget.library.status(s))),
                ],
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      TextButton(
        onPressed: () {
          final change = {
            for (final MapEntry(:key, :value) in boxes.entries)
              if (value.$1.text.trim().isNotEmpty) key: value.$1.text.trim(),
            if (status.isNotEmpty) 'status': status,
          };
          Navigator.pop(context, change.isEmpty ? null : change);
        },
        child: const Text('Save'),
      ),
    ],
  );
}

/// The person's own labels, on one thing or on several. Gives back which to add and which to take off.
class LabelDialog extends StatefulWidget {
  const LabelDialog(this.app, this.items, {super.key});
  final AppState app;
  final List<Item> items;
  @override
  State<LabelDialog> createState() => _LabelDialogState();
}

class _LabelDialogState extends State<LabelDialog> {
  final box = TextEditingController();
  late final all = [...widget.app.labels];
  late final before = {
    for (final t in all)
      if (widget.items.every((i) => i.labels.contains(t))) t,
  };
  late final on = {...before};

  void add() {
    for (final t in box.text.split(',').map((t) => t.trim()).where((t) => t.isNotEmpty)) {
      final there = all.where((a) => a.toLowerCase() == t.toLowerCase()).firstOrNull;
      if (there == null) all.add(t);
      on.add(there ?? t);
    }
    setState(box.clear);
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return AlertDialog(
      title: const Text('Tags', style: TextStyle(fontSize: 18)),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final t in all)
                    FilterChip(
                      label: Text(t),
                      selected: on.contains(t),
                      selectedColor: look.accent.withValues(alpha: .25),
                      onSelected: (v) => setState(() => v ? on.add(t) : on.remove(t)),
                    ),
                ],
              ),
              TextField(
                controller: box,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => add(),
                decoration: InputDecoration(
                  labelText: 'New tag',
                  hintText: 'Signed, for sale, favorite',
                  suffixIcon: box.text.trim().isEmpty ? null : IconButton(tooltip: 'Add', icon: const Icon(Icons.add), onPressed: add),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: () {
            add(); // one typed but not added yet counts too
            Navigator.pop(context, {'tag': on.difference(before).toList(), 'untag': before.difference(on).toList()});
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
