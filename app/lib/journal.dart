import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'reader.dart' show Line;

/// Notes what went wrong, so it can be looked into later. Works only if the server asks for it, goes nowhere else,
/// and never shows anything or gets in the way.
class Journal {
  Journal(this.file, this.wanted);
  final Future<File> Function() file;
  final bool Function() wanted;

  static const version = '1.11.0', most = 800;
  static final session = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  List<Map<String, dynamic>> entries = [];
  int _count = 0;
  Timer? _soon;

  Future<void> load() async {
    try {
      final f = await file();
      if (await f.exists()) entries = [...List<Map<String, dynamic>>.from(jsonDecode(await f.readAsString())), ...entries];
    } catch (_) {
      // Only a log. A damaged one is started over.
    }
  }

  /// Returns the id of the note, so a later one can point back to it.
  String note(String kind, String about, [Map<String, dynamic> detail = const {}]) {
    if (!wanted()) return '';
    final now = DateTime.now().toUtc(), last = entries.lastOrNull;
    if (last != null && last['kind'] == kind && last['about'] == about && kind != 'card') {
      // The same thing again and again, such as one bad screen drawn sixty times a second.
      last['detail'] = {...last['detail'] as Map, 'times': ((last['detail'] as Map)['times'] as int? ?? 1) + 1};
      _saveSoon();
      return last['id'];
    }
    final id = '$session-${_count++}-${now.microsecondsSinceEpoch.toRadixString(36)}';
    entries.add({
      'id': id,
      'at': now.toIso8601String(),
      'kind': kind,
      'about': about.length > 300 ? about.substring(0, 300) : about,
      'detail': detail,
    });
    if (entries.length > most) {
      final plain = entries.indexWhere((e) => e['kind'] == 'card'); // scans that went well are the first to go
      entries.removeAt(plain < 0 ? 0 : plain);
    }
    _saveSoon();
    return id;
  }

  void error(Object e, StackTrace? stack, [String where = '']) =>
      note('error', '${e.runtimeType}: ${'$e'.split('\n').first}', {'where': where, 'stack': '${stack ?? ''}'.split('\n').take(14).join('\n')});

  /// The text as the camera gave it, exact enough to run through the reader again.
  static List<List<Object>> lines(List<Line> seen) => [
    for (final l in seen.take(40))
      [l.text.length > 90 ? l.text.substring(0, 90) : l.text, double.parse(l.top.toStringAsFixed(3)), double.parse(l.height.toStringAsFixed(4))],
  ];

  void _saveSoon() => _soon ??= Timer(const Duration(seconds: 2), save);

  Future<void> save() async {
    _soon?.cancel();
    _soon = null;
    try {
      final f = await file(), part = File('${f.path}.part');
      await part.writeAsString(jsonEncode(entries), flush: true);
      await part.rename(f.path);
    } catch (_) {
      // Tried again with the next note.
    }
  }

  /// Send what is waiting. [post] throws if it didn't arrive, and then it all stays for next time.
  Future<void> send(Future<void> Function(Map<String, dynamic> body) post) async {
    if (!wanted()) {
      if (entries.isNotEmpty) entries = [];
      return;
    }
    while (entries.isNotEmpty) {
      final some = entries.take(100).toList();
      await post({'version': '$version ${Platform.operatingSystem} ${Platform.operatingSystemVersion}', 'events': some});
      entries.removeWhere(some.contains);
      await save();
    }
  }
}
