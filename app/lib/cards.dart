import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'ui.dart';
import 'main.dart';

/// Cards have no barcode. Pick the set once, then type the number printed on each card, one after another.
class CardEntry extends StatefulWidget {
  const CardEntry(this.library, this.onCard, {super.key});
  final Library library;
  final Future<void> Function(String code) onCard;
  @override
  State<CardEntry> createState() => _CardEntryState();
}

class _CardEntryState extends State<CardEntry> {
  static final _last = <String, Map<String, dynamic>>{}; // the set in use for each game, while the app is open
  final number = TextEditingController();
  final focus = FocusNode();
  String finish = '';

  String get game => widget.library.game;

  @override
  void dispose() {
    number.dispose();
    focus.dispose();
    super.dispose();
  }

  Future<void> _pickSet() async {
    final app = AppScope.of(context);
    await attempt(context, () async {
      final sets = await app.cardSets(game);
      if (!mounted) return;
      final s = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => _SetPicker(sets));
      if (s == null || !mounted) return;
      setState(() => _last[game] = s);
      focus.requestFocus();
    });
  }

  void _send() {
    final set = _last[game];
    if (set == null) {
      _pickSet();
      return;
    }
    if (number.text.trim().isNotEmpty) widget.onCard(cardCode(game, set['id'], number.text, finish));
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
                    _last[game]?['name'] ?? 'Choose a set',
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
                      decoration: const InputDecoration(labelText: 'Card number', hintText: '136', isDense: true),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    onPressed: _send,
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      backgroundColor: look.accent,
                      foregroundColor: look.dark ? Colors.black : Colors.white,
                    ),
                    child: const Text('Add'),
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

class _SetPicker extends StatefulWidget {
  const _SetPicker(this.sets);
  final List<Map<String, dynamic>> sets;
  @override
  State<_SetPicker> createState() => _SetPickerState();
}

class _SetPickerState extends State<_SetPicker> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final words = query.toLowerCase().split(' ');
    final list = widget.sets.where((s) => words.every('${s['name']} ${s['hint']}'.toLowerCase().contains)).toList();
    if (query.isNotEmpty) list.sort((a, b) => a['name'].length.compareTo(b['name'].length)); // the plain set before its spin-offs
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
                decoration: const InputDecoration(labelText: 'Set name or code', prefixIcon: Icon(Icons.search)),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: list.length,
                itemBuilder: (_, i) => ListTile(
                  title: Text(list[i]['name']),
                  subtitle: Text(list[i]['hint'], style: TextStyle(color: Look.of(context).dim)),
                  onTap: () => Navigator.pop(context, list[i]),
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
