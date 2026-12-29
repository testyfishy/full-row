import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'model.dart';
import 'reader.dart';

const preview = bool.fromEnvironment('PREVIEW');
const _key = FlutterSecureStorage();

class ApiError implements Exception {
  ApiError(this.message, {this.offline = false, this.status = 0});
  final String message;
  final bool offline;
  final int status;
  @override
  String toString() => message;
}

class ScanResult {
  ScanResult(this.code, this.result, {this.item, this.title = '', this.similar = ''});
  final String code;
  final String result; // added, owned, review, found, not_found, queued, not_a_product
  final Item? item;
  final String title;
  final String similar; // something already owned that may be the same thing
}

/// Holds the whole catalog in memory and on disk, so browsing and the
/// "do I own this?" check work with no signal. The server stays the master copy.
class AppState extends ChangeNotifier {
  String server = '', token = '';
  List<Item> items = [];
  List<Library> libraries = [];
  Map<String, dynamic> summary = {};

  /// Work done offline, sent in order once the server answers. Every entry is safe to send twice.
  List<Map<String, dynamic>> queue = [];

  /// Cards scanned or pasted but not added yet. Kept on the phone, so closing the app loses none.
  List<TrayCard> tray = [];
  String _epoch = '';
  int _rev = 0;
  bool ready = false, online = true, syncing = false;
  String error = '';

  // Where the user is. Kept here so folding or opening the phone loses nothing.
  int tab = 0; // 0 library, 1 reading, 2 settings, 3 scan
  int segment = 0; // 0 collections, 1 items, 2 series
  String libraryId = '', page = '', platform = '', query = '', sort = 'title', look = 'auto';
  bool searching = false, showDuplicates = false, showGaps = false;
  int why = 0; // which duplicates: all, not decided, on purpose, by accident
  final Map<String, bool> grid = {}; // where the person switched away from the library's own view
  String? selectedId, openSeries;
  Item? detail;

  static final _none = Library({'id': '', 'name': '', 'format': 'print', 'view': 'list', 'sorts': []});
  Library libraryOf(Item i) => _find(i.libraryId) ?? _none;
  Library get library => _find(libraryId) ?? libraries.firstOrNull ?? _none;
  Library? _find(String id) => libraries.where((l) => l.id == id).firstOrNull;
  bool get asGrid => grid[library.id] ?? library.view == 'covers';

  late SharedPreferences _prefs;
  AppState({http.Client? client}) : _http = client ?? http.Client();
  final http.Client _http;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    if (preview) {
      final p = Uri.base.queryParameters;
      final loader = FontLoader('Inter');
      for (final w in const ['Regular', 'SemiBold', 'Bold']) {
        loader.addFont(http.readBytes(Uri.parse('${Uri.base.origin}/$w.otf')).then(ByteData.sublistView));
      }
      await loader.load();
      server = Uri.base.origin;
      token = const String.fromEnvironment('TOKEN');
      look = p['look'] ?? 'light';
      tab = int.parse(p['tab'] ?? '0');
      segment = int.parse(p['segment'] ?? '0');
      page = p['page'] ?? '';
      openSeries = p['series'];
      showDuplicates = p['duplicates'] == '1';
      await sync();
      libraryId = libraries.where((l) => l.name == p['library']).firstOrNull?.id ?? library.id;
      if (p['item'] != null) {
        await select(items.firstWhere((i) => i.heading.startsWith(p['item']!) || i.title.startsWith(p['item']!)).id);
      }
    } else {
      server = _prefs.getString('server') ?? '';
      token = await _key.read(key: 'token') ?? '';
      look = _prefs.getString('look') ?? 'auto';
      queue = List<Map<String, dynamic>>.from(jsonDecode(_prefs.getString('queue') ?? '[]'));
      tray = [for (final j in jsonDecode(_prefs.getString('tray') ?? '[]')) TrayCard.from(j)];
      try {
        final f = await _cacheFile();
        if (await f.exists()) {
          final saved = jsonDecode(await f.readAsString());
          items = _parse(saved['items']);
          libraries = _parseLibraries(saved['libraries']);
          _epoch = saved['epoch'];
          _rev = saved['rev'];
          summary = Map<String, dynamic>.from(saved['summary']);
        }
      } catch (_) {
        // A damaged cache is only a copy; the next sync rebuilds it.
      }
      if (server.isNotEmpty) unawaited(sync());
      AppLifecycleListener(onResume: sync);
      Timer.periodic(const Duration(minutes: 1), (_) => queue.isEmpty ? null : sync());
    }
    ready = true;
    notifyListeners();
  }

  Future<File> _cacheFile() async => File('${(await getApplicationSupportDirectory()).path}/catalog.json');
  List<Library> _parseLibraries(dynamic list) => [for (final j in list as List) Library(Map<String, dynamic>.from(j))];
  List<Item> _parse(dynamic list) => [for (final j in list as List) Item(Map<String, dynamic>.from(j))];

  void go(void Function() change) {
    change();
    notifyListeners();
  }

  /// What the back gesture closes next, innermost first. Null at the top, where it leaves the app.
  void Function()? get back {
    if (selectedId != null && tab < 2) return () => select(null);
    if (tab == 0 && openSeries != null) return () => go(() => openSeries = null);
    if (tab == 0 && showDuplicates) return () => go(() => showDuplicates = false);
    if (tab == 0 && searching) {
      return () => go(() {
        searching = false;
        query = '';
      });
    }
    if (page.isNotEmpty) return () => go(() => page = '');
    if (tab != 0) return () => go(() => tab = 0);
    if (segment != 0) return () => go(() => segment = 0);
    return null;
  }

  void openLibrary(Library l) => go(() {
    libraryId = l.id;
    platform = '';
    segment = l.view == 'series' ? 2 : 1;
  });

  void setLook(String v) {
    look = v;
    if (!preview) _prefs.setString('look', v);
    notifyListeners();
  }

  Future<void> connect(String url, String accessKey) async {
    var u = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (!u.startsWith('http')) u = 'https://$u';
    final oldServer = server, oldToken = token;
    server = u;
    token = accessKey.trim();
    try {
      summary = await call('GET', '/api/summary');
    } catch (_) {
      server = oldServer;
      token = oldToken;
      rethrow;
    }
    await _prefs.setString('server', server);
    await _key.write(key: 'token', value: token);
    await sync();
  }

  final _covers = <String, Future<Uint8List>>{};

  /// Covers never change once made, so each is downloaded once and kept until iOS needs the space.
  Future<Uint8List> cover(String name) {
    if (_covers.length > 150) _covers.remove(_covers.keys.first); // the rest are a quick read from storage
    return _covers[name] ??= () async {
      try {
        final f = kIsWeb ? null : File('${(await getApplicationCacheDirectory()).path}/$name');
        if (f != null && await f.exists()) return await f.readAsBytes();
        final r = await _http.get(Uri.parse('$server/api/covers/$name'), headers: headers).timeout(const Duration(seconds: 20));
        if (r.statusCode != 200) throw ApiError('no cover');
        if (f != null) {
          await File('${f.path}.part').writeAsBytes(r.bodyBytes);
          await File('${f.path}.part').rename(f.path);
        }
        return r.bodyBytes;
      } catch (_) {
        _covers.remove(name); // try again next time it is shown
        rethrow;
      }
    }();
  }

  Map<String, String> get headers => {'Authorization': 'Bearer $token'};

  Future<dynamic> call(String method, String path, {Object? body, int seconds = 25}) async {
    final req = http.Request(method, Uri.parse('$server$path'))..headers.addAll(headers);
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final http.Response r;
    try {
      r = await http.Response.fromStream(await _http.send(req).timeout(Duration(seconds: seconds)));
    } on Exception {
      online = false;
      throw ApiError('Can’t reach your server. Check that Tailscale is on.', offline: true);
    }
    online = true;
    final data = r.bodyBytes.isEmpty ? null : jsonDecode(utf8.decode(r.bodyBytes));
    if (r.statusCode >= 400) {
      final d = data is Map ? (data['detail'] ?? data['error']) : null;
      throw ApiError(d is String ? d : 'The server could not do that (${r.statusCode}).', status: r.statusCode);
    }
    return data;
  }

  Future<void> sync() async {
    if (syncing || server.isEmpty) return;
    syncing = true;
    notifyListeners();
    try {
      await _sendQueue();
      final r = await call('GET', '/api/sync?epoch=$_epoch&since=$_rev');
      final byId = {
        if (r['full'] != true)
          for (final i in items) i.id: i,
      };
      for (final i in _parse(r['items'])) {
        byId[i.id] = i;
      }
      (r['deleted'] as List).forEach(byId.remove);
      items = byId.values.toList();
      libraries = _parseLibraries(r['libraries']);
      _epoch = r['epoch'];
      _rev = r['rev'];
      summary = await call('GET', '/api/summary');
      error = '';
      await _saveCatalog();
    } on ApiError catch (e) {
      error = e.message;
    } finally {
      syncing = false;
      notifyListeners();
    }
  }

  Future<void> _saveCatalog() async {
    if (kIsWeb) return;
    final f = await _cacheFile();
    final part = File('${f.path}.part'); // written beside, then swapped, so a crash can't damage it
    await part.writeAsString(
      jsonEncode({
        'epoch': _epoch,
        'rev': _rev,
        'summary': summary,
        'libraries': [for (final l in libraries) l.json],
        'items': [for (final i in items) i.json],
      }),
    );
    await part.rename(f.path);
  }

  // Lists -------------------------------------------------------------------

  Iterable<Item> inLibrary(Library l) => items.where((i) => i.libraryId == l.id);
  int seriesCount(Library l) => {for (final i in inLibrary(l)) i.group.toLowerCase()}.length;
  List<String> platforms(Library l) => ({
    for (final i in inLibrary(l))
      if (i.platform.isNotEmpty) i.platform,
  }.toList()..sort());

  String _sortName(Item i) => (i.isCard ? i.title : i.group).toLowerCase();

  List<Item> get visible {
    final words = query.toLowerCase().split(' ').where((w) => w.isNotEmpty).toList();
    final out = items
        .where(
          (i) =>
              (searching && words.isNotEmpty || i.libraryId == library.id) &&
              (platform.isEmpty || searching && words.isNotEmpty || i.platform == platform) &&
              words.every(i.searchText.contains),
        )
        .toList();
    int byTitle(Item a, Item b) {
      final c = _sortName(a).compareTo(_sortName(b));
      return c != 0 ? c : a.place.compareTo(b.place);
    }

    out.sort(switch (sort) {
      'added' => (a, b) {
        final c = b.acquiredOn.compareTo(a.acquiredOn);
        return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
      },
      'creator' => (a, b) {
        final c = a.creators.toLowerCase().compareTo(b.creators.toLowerCase());
        return c != 0 ? c : byTitle(a, b);
      },
      _ => byTitle,
    });
    return out;
  }

  /// Everything with a second copy or listed twice, across all libraries, except what was ruled out.
  /// Cards are left out: several of one card is a playset, not a mistake.
  List<Item> get duplicates {
    final items = this.items.where((i) => !libraryOf(i).isCard);
    final seen = <String, int>{};
    for (final i in items) {
      seen.update(i.sameAs, (n) => n + 1, ifAbsent: () => 1);
    }
    return items.where((i) => (i.copyCount > 1 || seen[i.sameAs]! > 1) && i.duplicate != 'no').toList()..sort((a, b) => a.sameAs.compareTo(b.sameAs));
  }

  List<Series> seriesOf(Library l) {
    final map = <String, Series>{};
    for (final i in inLibrary(l)) {
      map.putIfAbsent(i.group.toLowerCase(), () => Series(i.group, [])).items.add(i);
    }
    final out = map.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    for (final s in out) {
      s.items.sort((a, b) => a.place.compareTo(b.place));
    }
    return out;
  }

  // One item ----------------------------------------------------------------

  Future<void> select(String? id) async {
    selectedId = id;
    detail = id == null ? null : items.where((i) => i.id == id).firstOrNull;
    notifyListeners();
    if (id == null) return;
    try {
      final full = Item(Map<String, dynamic>.from(await call('GET', '/api/items/$id')));
      if (selectedId == id) detail = full;
    } on ApiError {
      // Offline: the list copy already on screen is enough to read.
    }
    notifyListeners();
  }

  void _take(dynamic json) {
    final full = Item(Map<String, dynamic>.from(json));
    if (selectedId == full.id) detail = full;
    final row = Item({
      ...full.json,
      'copies': full.copyCount,
      'barcodes': full.barcodes.join(' '),
      'acquired_on': full.copies.isEmpty ? '' : full.copies.last['acquired_on'],
      'completeness': full.copies.isEmpty ? '' : full.copies.first['completeness'],
    });
    final at = items.indexWhere((i) => i.id == full.id);
    at < 0 ? items.add(row) : items[at] = row;
    notifyListeners();
  }

  Future<void> edit(String id, Map<String, dynamic> change) async {
    final path = '/api/items/$id';
    try {
      _take(await call('PATCH', path, body: change, seconds: 8));
    } on ApiError catch (e) {
      if (!e.offline) rethrow;
      // Fill in dates here too, so the day is when it happened and not when it was sent.
      final today = isoDate(DateTime.now());
      final now = items.firstWhere((i) => i.id == id).json;
      final full = {
        if (change['status'] == 'in_progress' && now['started_on'] == null) 'started_on': today,
        if (change['status'] == 'done' && now['status'] != 'done') 'finished_on': today,
        ...change,
      };
      now.addAll(full);
      if (selectedId == id) detail?.json.addAll(full);
      await _enqueue('PATCH', path, full);
      await _saveCatalog();
    }
  }

  Future<void> editCopy(String copyId, Map<String, dynamic> change) async => _take(await call('PATCH', '/api/copies/$copyId', body: change));
  Future<void> addCopy(String id, DateTime on) async => _take(await call('POST', '/api/items/$id/copies', body: {'acquired_on': isoDate(on)}));
  Future<void> removeCopy(String copyId) async => _take(await call('DELETE', '/api/copies/$copyId'));

  // Cards -------------------------------------------------------------------

  final cards = <String, CardIndex>{}; // by game, once loaded
  final _loading = <String, Future<CardIndex>>{};

  /// Every card of a game, so cards can be named with no signal. About 1 MB for Magic, fetched again when it changes.
  Future<CardIndex> cardIndex(String game) async {
    if (cards[game] case final ready?) return ready;
    try {
      return await (_loading[game] ??= _loadCards(game));
    } finally {
      _loading.remove(game);
    }
  }

  Future<CardIndex> _loadCards(String game) async {
    final folder = kIsWeb ? null : (await getApplicationSupportDirectory()).path;
    final file = File('$folder/cards-$game.txt');
    if (folder != null && await file.exists()) {
      final kept = await file.readAsString();
      unawaited(_fetchCards(game, file, kept.split('\n').first).then((t) async => t == null ? null : _useCards(game, t)).catchError((_) => null));
      return _useCards(game, kept);
    }
    return _useCards(game, (await _fetchCards(game, folder == null ? null : file, ''))!);
  }

  Future<CardIndex> _useCards(String game, String text) async {
    final index = cards[game] = await compute(_readCards, (game, text));
    notifyListeners();
    return index;
  }

  static CardIndex _readCards((String, String) a) => CardIndex(a.$1, a.$2.substring(a.$2.indexOf('\n') + 1));

  /// The list with its version on the first line, or null if the phone already has it.
  Future<String?> _fetchCards(String game, File? file, String have) async {
    final http.Response r;
    try {
      r = await _http.get(Uri.parse('$server/api/cards/index?game=$game&have=$have'), headers: headers).timeout(const Duration(seconds: 60));
    } on Exception {
      throw ApiError('Connect to your server once to get the list of cards.', offline: true);
    }
    if (r.statusCode == 204) return null;
    if (r.statusCode != 200) {
      throw ApiError(r.statusCode == 503 ? jsonDecode(r.body)['detail'] : 'Your server needs an update to read cards.', status: r.statusCode);
    }
    final text = '${r.headers['x-version']}\n${utf8.decode(r.bodyBytes)}';
    if (file != null) {
      final part = File('${file.path}.part');
      await part.writeAsString(text, flush: true);
      await part.rename(file.path);
    }
    return text;
  }

  /// How many of a printing are in the library, in any finish or just one.
  int have(String printing, [String? finish]) =>
      items.where((i) => i.isCard && i.printing == printing && (finish == null || i.finish == finish)).fold(0, (n, i) => n + i.copyCount);

  /// How much of a set is here: cards owned, cards in it, and the ones still missing. Null until the card list is loaded.
  /// Pokémon counts the numbered set, so secret rares are extras and not gaps.
  ({int have, int of, List<Print> missing})? progress(Series s) {
    final parts = s.items.map((i) => i.printing).firstWhere((p) => p.isNotEmpty, orElse: () => '').split(':');
    if (parts.length < 3) return null;
    final index = cards[parts[0]], set = index?.sets[parts[1]];
    if (set == null) {
      if (cards[parts[0]] == null) unawaited(cardIndex(parts[0]).then((_) {}, onError: (_) {}));
      return null;
    }
    final prints = index!.inSet[set.id]!;
    final List<Print> missing;
    final int of;
    if (index.game == 'mtg') {
      // Another art of the same card fills its place, so count names. Printings come in number order, plainest first.
      final names = <String, Print>{for (final p in prints.reversed) p.name: p};
      final mine = {for (final i in s.items) index.byCode[i.printing]?.name};
      missing = [
        for (final p in names.values)
          if (!mine.contains(p.name)) p,
      ];
      of = names.length;
    } else {
      final numbered = [
        for (final p in prints)
          if (set.size == 0 || p.digits > 0 && p.digits <= set.size && int.tryParse(p.number) != null) p,
      ];
      final mine = {for (final i in s.items) i.printing};
      missing = [
        for (final p in numbered)
          if (!mine.contains(p.code)) p,
      ];
      of = numbered.length;
    }
    return (have: of - missing.length, of: of, missing: missing);
  }

  void toTray(TrayCard c) {
    final same = tray.where((t) => !t.unsure && !c.unsure && t.full == c.full && t.condition == c.condition).firstOrNull;
    if (same != null) {
      c.count += same.count;
      tray.remove(same);
    }
    tray.insert(0, c);
    trayChanged();
  }

  void trayChanged() {
    if (!preview) unawaited(SharedPreferences.getInstance().then((p) => p.setString('tray', jsonEncode(tray))));
    notifyListeners();
  }

  /// Add everything in the scan list whose printing is known. True if the server has it already, false if it waits for a signal.
  Future<bool> addTray(String library, DateTime on) async {
    final ready = tray.where((t) => !t.unsure).toList();
    final batch = {
      'id': '${DateTime.now().microsecondsSinceEpoch}-${ready.length}-${ready.first.code}'.replaceAll(':', '-'),
      'library': library,
      'on': isoDate(on),
      'cards': [
        for (final t in ready) {'code': t.full, 'count': t.count, 'condition': t.condition},
      ],
    };
    var sent = true;
    try {
      await call('POST', '/api/cards/add', body: batch, seconds: 60);
    } on ApiError catch (e) {
      if (!e.offline) rethrow;
      await _enqueue('POST', '/api/cards/add', batch);
      sent = false;
    }
    tray.removeWhere(ready.contains);
    trayChanged();
    if (sent) {
      unawaited(sync());
      Timer(const Duration(seconds: 20), sync); // the server is still fetching their pictures
    }
    return sent;
  }

  /// Put a list copied from another app into the scan list. Returns the lines that matched no card.
  Future<List<String>> pasteCards(String game, String text) async {
    final r = await call('POST', '/api/cards/read', body: {'game': game, 'text': text}, seconds: 60);
    final index = await cardIndex(game);
    for (final j in (r['rows'] as List).reversed) {
      Print? of(dynamic c) => index.byCode[(c['code'] as String).split(':').take(3).join(':')];
      final p = of(j);
      if (p == null) continue;
      tray.insert(0, TrayCard(p, finish: j['finish'], count: j['count'], condition: j['condition'], choices: [for (final c in j['choices']) ?of(c)]));
    }
    trayChanged();
    return List<String>.from(r['missed']);
  }

  Future<Item> create(Map<String, dynamic> body) async {
    final j = await call('POST', '/api/items', body: body);
    _take(j);
    return Item(Map<String, dynamic>.from(j));
  }

  Future<void> remove(String id) async {
    await call('DELETE', '/api/items/$id');
    items.removeWhere((i) => i.id == id);
    if (selectedId == id) selectedId = detail = null;
    notifyListeners();
  }

  // Libraries and keys. These change the server, so they need a connection. ---

  Future<void> saveLibrary(String? id, Map<String, dynamic> change) async {
    await call(id == null ? 'POST' : 'PATCH', id == null ? '/api/libraries' : '/api/libraries/$id', body: change);
    await sync();
  }

  Future<void> removeLibrary(String id, String moveTo) async {
    await call('DELETE', '/api/libraries/$id?move_to=$moveTo');
    await sync();
  }

  Future<void> orderLibraries(List<Library> order) async {
    go(() => libraries = order); // show it at once, then make it so
    try {
      await call('PUT', '/api/libraries/order', body: [for (final l in order) l.id]);
    } finally {
      await sync();
    }
  }

  Future<void> move(Iterable<Item> some, String to) async {
    await call(
      'POST',
      '/api/items/move',
      body: {
        'library_id': to,
        'ids': [for (final i in some) i.id],
      },
    );
    await sync();
  }

  /// Returns true if the key was checked with its service, false if it was only saved.
  Future<bool> saveKeys(String service, Map<String, String> values) async {
    final r = await call('PUT', '/api/keys/$service', body: values);
    go(() => summary['keys'] = r['keys']);
    return r['checked'];
  }

  // Scanning ----------------------------------------------------------------

  String _ean(String code) => code.length == 12 ? '0$code' : code;
  Item? owned(String code) => items.where((i) => i.barcodes.contains(_ean(code))).firstOrNull;

  Future<ScanResult> scan(String code, {String library = '', required DateTime on, bool add = true}) async {
    final mine = owned(code);
    if (mine != null) return ScanResult(code, 'owned', item: mine);
    final body = {'code': code, 'library': library, 'on': isoDate(on), 'add': add};
    try {
      final r = await call('POST', '/api/scan', body: body, seconds: 15);
      if (r['item'] != null) _take(r['item']);
      final j = r['item'] ?? r['details'];
      return ScanResult(
        code,
        r['result'],
        item: r['item'] == null ? null : Item(Map<String, dynamic>.from(r['item'])),
        title: j == null ? '' : j['title'],
        similar: r['similar'] ?? '',
      );
    } on ApiError catch (e) {
      if (!e.offline) rethrow;
      if (!add) return ScanResult(code, 'found'); // not in the copy on this phone
      await _enqueue('POST', '/api/scan', body);
      return ScanResult(code, 'queued');
    }
  }

  Future<void> _saveQueue() async {
    if (!preview) await _prefs.setString('queue', jsonEncode(queue));
  }

  Future<void> _enqueue(String method, String path, Map<String, dynamic> body) async {
    Object? id(Map<String, dynamic> b) => b['id'] ?? b['code'];
    if (!queue.any((q) => method == 'POST' && q['method'] == 'POST' && id(q['body']) == id(body))) {
      queue.add({'method': method, 'path': path, 'body': body});
    }
    await _saveQueue();
    notifyListeners();
  }

  Future<void> _sendQueue() async {
    for (final q in [...queue]) {
      try {
        await call(q['method'], q['path'], body: Map<String, dynamic>.from(q['body']));
        queue.remove(q);
        await _saveQueue();
      } on ApiError catch (e) {
        if (e.offline) rethrow;
        // The item was deleted elsewhere, so there is nothing left to change. Other errors stay queued.
        if (e.status == 404 || e.status == 422) queue.remove(q);
        await _saveQueue();
      }
    }
  }
}
