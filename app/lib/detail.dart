import 'package:material_ui/material_ui.dart';

import 'box.dart';
import 'cover.dart';
import 'hold.dart';
import 'layout.dart';
import 'main.dart';
import 'many.dart';
import 'match.dart';
import 'model.dart';
import 'shelves.dart';
import 'state.dart';
import 'ui.dart';

class EmptyDetail extends StatelessWidget {
  const EmptyDetail({super.key});
  @override
  Widget build(BuildContext context) => Column(
    children: [
      const TitleBar(''),
      Expanded(
        child: Center(
          child: Text('Pick something from the list', style: TextStyle(fontSize: 16, color: Look.of(context).dim)),
        ),
      ),
    ],
  );
}

class DetailScreen extends StatelessWidget {
  const DetailScreen({super.key, this.embedded = false});
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final look = Look.of(context);
    final item = app.detail;
    if (item == null) return const EmptyDetail();
    void save(Map<String, dynamic> change) => attempt(context, () => app.edit(item.id, change));
    final library = app.libraryOf(item);
    final statuses = ['unread', 'in_progress', 'done'];

    return Column(
      children: [
        TitleBar(
          embedded ? library.name : '',
          leading: embedded ? BarButton(Icons.close, 'Close', () => app.select(null)) : BackTo('Back', () => app.select(null)),
          actions: [
            BarButton(Icons.edit_outlined, 'Edit details', () => showDialog<void>(context: context, builder: (_) => EditDialog(app, item))),
            PopupMenuButton<String>(
              iconColor: Colors.white,
              color: look.sheet,
              onSelected: (v) async {
                if (v == 'copy') await addAnother(context, app, item);
                if (v == 'box' && context.mounted) await askInside(context, app, item);
                if (v == 'cover' && context.mounted) await changeCover(context, app, item);
                if (v == 'match' && context.mounted) {
                  final m = await showDialog<Match>(
                    context: context,
                    builder: (_) =>
                        MatchDialog(app, item: item, library: library.isPrint ? '' : library.id, query: item.needsReview ? '' : item.json['title']),
                  );
                  if (m?.found != null && context.mounted) await attempt(context, () => app.rematch(item.id, m!.found!));
                }
                if (v == 'left' && context.mounted) await askLeft(context, [item]);
                if (v == 'retry' && context.mounted) {
                  await attempt(context, () async {
                    await app.call('POST', '/api/items/${item.id}/retry');
                    await app.sync();
                    await app.select(item.id);
                  });
                }
                if (v == 'delete' && context.mounted) {
                  final yes = await showDialog<bool>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: Text('Delete ${item.heading}?'),
                      content: Text(
                        item.isBox ? 'Volumes ${item.holds} inside it go too, with their dates and notes.' : 'Its dates, notes and copies go too.',
                      ),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Keep')),
                        TextButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('Delete', style: TextStyle(color: Color(0xFFD23B2F))),
                        ),
                      ],
                    ),
                  );
                  if (yes == true && context.mounted) await attempt(context, () => app.remove(item.id));
                }
              },
              itemBuilder: (_) => [
                if (!library.isCard) const PopupMenuItem(value: 'match', child: Text('Wrong item? Find the right match')),
                if (!library.isCard) const PopupMenuItem(value: 'cover', child: Text('Change the cover')),
                if (library.isPrint && !item.inBox && !item.isBox) const PopupMenuItem(value: 'box', child: Text('It is a box set')),
                const PopupMenuItem(value: 'copy', child: Text('Add another copy')),
                const PopupMenuItem(value: 'left', child: Text('No longer here: sold, given away')),
                if (item.needsReview) const PopupMenuItem(value: 'retry', child: Text('Look up again')),
                const PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ],
        ),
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
                    GestureDetector(
                      onTap: library.isCard ? null : () => changeCover(context, app, item),
                      child: Semantics(
                        label: 'Cover',
                        button: true,
                        hint: 'Change it',
                        child: Cover(item, width: artIn(context), preview: true),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.heading, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.2)),
                          if (item.creators.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(library.isCard ? 'Art by ${item.creators}' : item.creators, style: const TextStyle(fontSize: 15)),
                            ),
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              [
                                library.name,
                                if (item.isCard) item.number,
                                if (item.finish.isNotEmpty) item.finishName,
                                if (item.platform.isNotEmpty) item.platform,
                                if (item.pages != null) '${item.pages} pages',
                              ].join(', '),
                              style: TextStyle(fontSize: 14, color: look.dim),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Transform.translate(
                            offset: const Offset(-4, 0),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Stars(item.rating, size: 26, onTap: (n) => save({'rating': n == item.rating ? null : n})),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (item.isBox) _Row('Volumes inside', item.holds, onTap: () => askInside(context, app, item)),
              if (item.inBox)
                if (app.items.where((i) => i.id == item.box).firstOrNull case final box?) BoxLine(box),
              if (!library.isHardware && !library.isCard && !item.isBox) ...[
                Container(
                  color: look.row,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: Segments([for (final s in statuses) library.status(s)], statuses.indexOf(item.status), (i) => save({'status': statuses[i]})),
                ),
                _DateRow('Started', item.json['started_on'], (d) => save({'started_on': d})),
                _DateRow('Finished', item.json['finished_on'], (d) => save({'finished_on': d})),
              ],
              if (item.copyCount > 1 && !library.isCard) ...[
                const _Head('Duplicate'),
                _Row('Why more than one', duplicateNames[item.duplicate]!, onTap: () => askWhy(context, app, item)),
              ],
              for (final (n, copy) in (item.copies.isEmpty ? [null] : item.copies).indexed) ...[
                _Head(item.copies.length > 1 ? 'Copy ${n + 1}' : 'My copy'),
                _DateRow(
                  'Added',
                  copy?['acquired_on'] ?? (copy == null ? item.acquiredOn : ''),
                  copy == null ? null : (d) => attempt(context, () => app.editCopy(copy['id'], {'acquired_on': d})),
                ),
                if (library.format == 'game') ...[
                  _Row(
                    'It is',
                    mediaNames[(copy?['media'] ?? '') == '' ? 'physical' : copy!['media']] ?? '',
                    onTap: copy == null
                        ? null
                        : () async {
                            final v = await pick<String>(context, 'It is', mediaNames, (copy['media'] ?? '') == '' ? 'physical' : copy['media']);
                            if (v != null && context.mounted) await attempt(context, () => app.editCopy(copy['id'], {'media': v}));
                          },
                  ),
                  _Row(
                    'Collector’s edition',
                    copy?['collector'] == 1 || copy?['collector'] == true ? 'Yes' : 'No',
                    onTap: copy == null
                        ? null
                        : () =>
                              attempt(context, () => app.editCopy(copy['id'], {'collector': !(copy['collector'] == 1 || copy['collector'] == true)})),
                  ),
                ],
                if (!library.isPrint)
                  _Row(
                    library.isCard ? 'Condition' : 'What there is',
                    library.conditions[copy?['completeness'] ?? ''] ?? copy!['completeness'],
                    onTap: copy == null
                        ? null
                        : () async {
                            final v = await pick<String>(context, 'Condition', library.conditions, copy['completeness'] ?? '');
                            if (v != null && context.mounted) await attempt(context, () => app.editCopy(copy['id'], {'completeness': v}));
                          },
                  ),
                _Row(
                  'Shelf',
                  copy?['location'] ?? '',
                  onTap: copy == null
                      ? null
                      : () async {
                          final to = await pickPlace(context, copy['location'] ?? '');
                          if (to == null || !context.mounted) return;
                          await attempt(context, () async {
                            await app.editCopy(copy['id'], {'location': to});
                            if (to.isNotEmpty && !app.places.contains(to)) await app.savePlace(to);
                          });
                        },
                ),
                if ((copy?['note'] ?? '') != '') _Row('Note', copy!['note']),
                if (item.copies.length > 1)
                  _Row('Sold it, or gave it away?', 'No longer here', onTap: () => askLeft(context, [item], '', '${copy!['id']}')),
                if (item.copies.length > 1)
                  _Row('Not a copy after all?', 'Remove it', onTap: () => attempt(context, () => app.removeCopy(copy!['id']))),
              ],
              const _Head('More'),
              _Row(
                'Tags',
                item.labels.join(', '),
                onTap: () async {
                  final change = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => LabelDialog(app, [item]));
                  if (change == null) return;
                  final off = change['untag'] as List;
                  save({
                    'labels': [...item.labels.where((t) => !off.contains(t)), ...change['tag']].join(', '),
                  });
                },
              ),
              _Row('Notes', item.notes, onTap: () => _ask(context, 'Notes', item.notes, (v) => save({'notes': v}), lines: 5)),
              const _Head('Details'),
              if (library.isCard && item.series.isNotEmpty) _Row('Set', item.series),
              if (library.isCard && item.rarity.isNotEmpty) _Row('Rarity', item.rarity),
              if (item.subtitle.isNotEmpty) _Row('Subtitle', item.subtitle),
              if (item.publisher.isNotEmpty) _Row('Publisher', item.publisher),
              if (item.released.isNotEmpty) _Row('Released', prettyDate(item.released)),
              for (final b in item.barcodes.where((b) => !b.contains(':'))) _Row(b.startsWith('97') ? 'ISBN' : 'Barcode', b),
              if (item.description.isNotEmpty)
                Container(
                  color: look.row,
                  padding: const EdgeInsets.all(16),
                  child: Text(item.description, style: const TextStyle(fontSize: 15, height: 1.45)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Head extends StatelessWidget {
  const _Head(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 7),
    child: Text(
      text,
      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Look.of(context).dim),
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.onTap});
  final String label, value;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        decoration: BoxDecoration(
          color: look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: LayoutBuilder(
          builder: (context, room) => Row(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: room.maxWidth * .6),
                child: Text(label, style: const TextStyle(fontSize: 16)),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Text(
                  value.isEmpty && onTap != null ? 'Add' : value,
                  textAlign: TextAlign.right,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, color: value.isEmpty ? look.accent : look.dim),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DateRow extends StatelessWidget {
  const _DateRow(this.label, this.value, this.onPick);
  final String label;
  final String? value;
  final ValueChanged<String>? onPick;
  @override
  Widget build(BuildContext context) => _Row(
    label,
    prettyDate(value),
    onTap: onPick == null
        ? null
        : () async {
            final d = await showDatePicker(
              context: context,
              initialDate: DateTime.tryParse(value ?? '') ?? DateTime.now(),
              firstDate: DateTime(1980),
              lastDate: DateTime.now().add(const Duration(days: 1)),
            );
            if (d != null) onPick!(isoDate(d));
          },
  );
}

Future<void> _ask(BuildContext context, String label, String value, ValueChanged<String> onSave, {int lines = 1}) async {
  final c = TextEditingController(text: value);
  final v = await showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(label, style: const TextStyle(fontSize: 18)),
      content: TextField(controller: c, autofocus: true, maxLines: lines),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Save')),
      ],
    ),
  );
  if (v != null) onSave(v);
}

class EditDialog extends StatefulWidget {
  const EditDialog(this.app, this.item, {super.key});
  final AppState app;
  final Item item;
  @override
  State<EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<EditDialog> {
  static const labels = {
    'title': 'Title',
    'series': 'Series',
    'volume': 'Volume',
    'creators': 'Author or developer',
    'publisher': 'Publisher',
    'platform': 'Platform',
  };
  late final fields = {
    for (final k in labels.keys)
      k: TextEditingController(
        text: k == 'volume' ? (widget.item.volume == null ? '' : volumeText(widget.item.volume!)) : (widget.item.json[k] ?? '').toString(),
      ),
  };
  late String libraryId = widget.app.libraryOf(widget.item).id;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Edit details', style: TextStyle(fontSize: 18)),
    content: SizedBox(
      width: 380,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: libraryId,
              decoration: const InputDecoration(labelText: 'Library'),
              onChanged: (v) => setState(() => libraryId = v!),
              items: [for (final l in widget.app.libraries) DropdownMenuItem(value: l.id, child: Text(l.name))],
            ),
            for (final e in labels.entries)
              if (e.key != 'platform' || !widget.app.libraries.firstWhere((l) => l.id == libraryId).isPrint)
                TextField(
                  controller: fields[e.key],
                  decoration: InputDecoration(labelText: e.value),
                  keyboardType: e.key == 'volume' ? const TextInputType.numberWithOptions(decimal: true) : null,
                ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      TextButton(
        onPressed: () async {
          if (fields['title']!.text.trim().isEmpty) return;
          final change = <String, dynamic>{
            for (final e in fields.entries) e.key: e.key == 'volume' ? double.tryParse(e.value.text) : e.value.text.trim(),
            'library_id': libraryId,
            'needs_review': false,
          };
          final ok = await attempt(context, () => widget.app.edit(widget.item.id, change));
          if (ok && context.mounted) Navigator.pop(context);
        },
        child: const Text('Save'),
      ),
    ],
  );
}
