import 'package:material_ui/material_ui.dart';

import 'main.dart';
import 'model.dart';
import 'state.dart';
import 'ui.dart';

/// Add, rename, drag into order, and remove libraries.
class LibrariesPage extends StatelessWidget {
  const LibrariesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final look = Look.of(context);
    void open(Library? l) => showDialog<void>(context: context, builder: (_) => LibraryDialog(app, l));
    return Column(
      children: [
        TitleBar(
          'Libraries',
          leading: BackTo('Settings', () => app.go(() => app.page = '')),
          actions: [BarButton(Icons.add, 'Add a library', () => open(null))],
        ),
        Expanded(
          child: ReorderableListView.builder(
            buildDefaultDragHandles: false,
            padding: const EdgeInsets.only(bottom: 34),
            itemCount: app.libraries.length,
            onReorderItem: (from, to) {
              final order = [...app.libraries];
              order.insert(to, order.removeAt(from));
              attempt(context, () => app.orderLibraries(order));
            },
            itemBuilder: (context, n) {
              final l = app.libraries[n];
              final gets = [for (final k in l.sorts) kindNames[k]!.toLowerCase()].join(', ');
              return Material(
                key: ValueKey(l.id),
                color: look.row,
                child: InkWell(
                  onTap: () => open(l),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 62),
                    padding: const EdgeInsets.only(left: 16),
                    decoration: BoxDecoration(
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
                              Text(gets.isEmpty ? 'Only what you put here' : 'Gets scanned $gets', style: TextStyle(fontSize: 14, color: look.dim)),
                            ],
                          ),
                        ),
                        ReorderableDragStartListener(
                          index: n,
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Icon(Icons.drag_handle, color: look.dim, semanticLabel: 'Drag to reorder'),
                          ),
                        ),
                      ],
                    ),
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

class LibraryDialog extends StatefulWidget {
  const LibraryDialog(this.app, this.library, {super.key});
  final AppState app;
  final Library? library; // null when adding one
  @override
  State<LibraryDialog> createState() => _LibraryDialogState();
}

class _LibraryDialogState extends State<LibraryDialog> {
  late final name = TextEditingController(text: widget.library?.name);
  late String format = widget.library?.format ?? 'print', view = widget.library?.view ?? 'covers', icon = widget.library?.icon ?? 'book';
  late final sorts = {...?widget.library?.sorts};

  Future<void> _remove() async {
    final app = widget.app, l = widget.library!;
    final others = {
      for (final x in app.libraries)
        if (x.id != l.id) x.id: x.name,
    };
    final count = app.inLibrary(l).length;
    final to = count == 0 ? '' : await pick(context, 'Move its $count items to', others, '');
    if (to == null || !mounted) return;
    final ok = await attempt(context, () => app.removeLibrary(l.id, to));
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final label = TextStyle(fontSize: 13, color: look.dim);
    return AlertDialog(
      title: Text(widget.library == null ? 'New library' : 'Edit library', style: const TextStyle(fontSize: 18)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: name,
                autofocus: widget.library == null,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Name', hintText: 'Game art books'),
              ),
              DropdownButtonFormField<String>(
                initialValue: format,
                decoration: const InputDecoration(labelText: 'Holds'),
                onChanged: (v) => setState(() {
                  format = v!;
                  sorts.removeWhere((k) => !formatKinds[format]!.contains(k));
                }),
                items: [for (final e in formatNames.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              ),
              const SizedBox(height: 16),
              Text('Opens as', style: label),
              const SizedBox(height: 6),
              Segments(viewNames.values.toList(), viewNames.keys.toList().indexOf(view), (i) => setState(() => view = viewNames.keys.elementAt(i))),
              const SizedBox(height: 16),
              Text('Scans that go here on their own', style: label),
              for (final k in formatKinds[format]!)
                CheckboxListTile(
                  value: sorts.contains(k),
                  onChanged: (v) => setState(() => v! ? sorts.add(k) : sorts.remove(k)),
                  title: Text(kindNames[k]!, style: const TextStyle(fontSize: 16)),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                ),
              const SizedBox(height: 10),
              Text('Icon', style: label),
              Wrap(
                children: [
                  for (final e in libraryIcons.entries)
                    IconButton(
                      tooltip: e.key,
                      isSelected: icon == e.key,
                      onPressed: () => setState(() => icon = e.key),
                      style: IconButton.styleFrom(
                        side: icon == e.key ? BorderSide(color: look.accent, width: 2) : BorderSide.none,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      icon: Icon(e.value, color: icon == e.key ? look.accent : look.dim),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.library != null && widget.app.libraries.length > 1)
          TextButton(
            onPressed: _remove,
            child: const Text('Remove', style: TextStyle(color: Color(0xFFD23B2F))),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: () async {
            if (name.text.trim().isEmpty) return;
            final ok = await attempt(
              context,
              () => widget.app.saveLibrary(widget.library?.id, {
                'name': name.text.trim(),
                'format': format,
                'view': view,
                'icon': icon,
                'sorts': [...sorts],
              }),
            );
            if (ok && context.mounted) Navigator.pop(context);
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
