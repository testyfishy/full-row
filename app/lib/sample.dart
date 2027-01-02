import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import 'model.dart';
import 'state.dart';

/// A made-up collection inside the app, to look around in without a server.
/// It answers the way a server does, and forgets every change when the app closes.
class Sample extends http.BaseClient {
  Sample(this._web);
  final http.Client _web; // for Open Library, the only thing it asks
  static const address = 'https://sample.invalid', _folder = 'assets/sample';
  late List<Map<String, dynamic>> _libraries, _items, _wants;
  late Map<String, dynamic> _newer;
  final _places = <String>{};
  final _gone = <Map<String, dynamic>>[];
  Future<void>? _ready;
  int _made = 0; // numbers for what is added

  @override
  Future<http.StreamedResponse> send(http.BaseRequest r) async {
    await (_ready ??= _open());
    final body = r is http.Request && r.body.isNotEmpty ? jsonDecode(r.body) : null;
    http.StreamedResponse say(int status, List<int> bytes) => http.StreamedResponse(Stream.value(bytes), status, contentLength: bytes.length);
    try {
      final answer = await _answer(r.method, r.url.pathSegments.skip(1).toList(), r.url.queryParameters, body);
      return say(200, answer is List<int> ? answer : utf8.encode(jsonEncode(answer)));
    } on ApiError catch (e) {
      return say(e.status, utf8.encode(jsonEncode({'detail': e.message})));
    }
  }

  /// The dates were true on one day, so move them along with the calendar.
  Future<void> _open() async {
    final text = await rootBundle.loadString('$_folder/catalog.json');
    final late = DateTime.now().difference(DateTime.parse(jsonDecode(text)['made'])).inDays;
    final all = jsonDecode(
      text.replaceAllMapped(RegExp(r'\d{4}-\d\d-\d\d'), (m) {
        final d = DateTime.parse(m[0]!);
        return isoDate(DateTime(d.year, d.month, d.day + late));
      }),
    );
    List<Map<String, dynamic>> list(String k) => List<Map<String, dynamic>>.from(all[k]);
    _libraries = list('libraries');
    _items = list('items');
    _wants = list('wants');
    _newer = all['newer'];
  }

  static Never _no([String why = 'The sample can’t do this. With a server of your own, it works.']) => throw ApiError(why, status: 409);

  Map<String, dynamic> _item(String id) => _items.firstWhere((i) => i['id'] == id, orElse: () => throw ApiError('No such item', status: 404));

  Future<Object> _answer(String method, List<String> path, Map<String, String> query, dynamic body) async {
    final today = isoDate(DateTime.now());
    switch ((method, path)) {
      case ('GET', ['covers', final name]):
        final bundled = name.startsWith('sample-');
        if (!bundled) return (await _web.get(Uri.https('covers.openlibrary.org', '/b/isbn/$name'))).bodyBytes;
        return (await rootBundle.load('$_folder/covers/$name')).buffer.asUint8List();
      case ('GET', ['sync']):
        return {
          'epoch': 'sample',
          'rev': 1,
          'full': true,
          'libraries': _libraries,
          'items': [for (final i in _items) rowOf(i)],
          'deleted': <String>[],
        };
      case ('GET', ['summary']):
        for (final i in _items) {
          _places.addAll(Item(rowOf(i)).places);
        }
        return {'newer': _newer, 'wants': _wants, 'places': _places.toList()..sort(), 'gone': _gone.length, 'keys': {}, 'look': {}, 'log': false};
      case ('GET', ['devices', 'asking']):
        return {'asking': null};
      case ('POST', ['items']):
        return _add(body);
      case ('POST', ['items', 'many']):
        for (final id in body['ids']) {
          final i = _item(id);
          if (body['delete'] == true || body['gone'] != null) {
            _items.remove(i);
            if (body['gone'] != null) {
              _gone.insert(0, {
                'id': 'gone-${++_made}',
                'item': i,
                'how': body['gone'],
                'left_on': body['left_on'] ?? today,
                'note': body['note'] ?? '',
              });
            }
            continue;
          }
          for (final c in i['copies']) {
            for (final k in const ['completeness', 'media', 'collector']) {
              if (body[k] != null) c[k] = body[k];
            }
          }
          for (final k in const ['library_id', 'series', 'creators', 'publisher', 'status']) {
            if (body[k] != null) i[k] = body[k];
          }
          if (body['location'] case final place?) {
            for (final c in i['copies']) {
              c['location'] = place;
            }
          }
          final drop = <dynamic>{...?body['untag'], ...?body['tag']};
          i['labels'] = [...Item(i).labels.where((t) => !drop.contains(t)), ...?body['tag']].join(', ');
        }
        return {'changed': body['ids'].length};
      case ('GET', ['gone']):
        return {'gone': _gone};
      case ('POST' || 'DELETE', ['gone', final id, ...]):
        final g = _gone.firstWhere((g) => g['id'] == id, orElse: () => throw ApiError('That isn’t on the list any more', status: 404));
        _gone.remove(g);
        if (method == 'POST') _items.add(g['item']);
        return {};
      case ('POST', ['copies', final id, 'gone']):
        final i = _items.firstWhere((i) => (i['copies'] as List).any((c) => c['id'] == id), orElse: _no), all = i['copies'] as List;
        final c = all.firstWhere((c) => c['id'] == id);
        all.remove(c);
        _gone.insert(0, {
          'id': 'gone-${++_made}',
          'item': {
            ...i,
            'copies': [c],
          },
          'how': body['how'],
          'left_on': body['left_on'] ?? today,
          'note': body['note'] ?? '', //
        });
        return {};
      case ('GET', ['soon']):
        final what = query['what']?.split(',') ?? const [];
        String on(int days) => isoDate(DateTime.now().add(Duration(days: days)));
        return {
          'first': [],
          'key': true,
          'items': [
            for (final (n, (kind, title, volume, platform, media, days)) in const [
              ('manga', 'Paper Lanterns', 1, '', 'physical', 12),
              ('light_novel', 'The Clockmaker’s Apprentice', 4, '', 'physical', 19),
              ('game', 'Ember Coast', 0, 'Nintendo Switch 2', 'physical', 26),
              ('game', 'Hollow Parade', 0, 'Nintendo Switch 2', 'key_card', 30),
              ('game', 'Ember Coast', 0, 'PlayStation 5', 'physical', 26),
              ('game', 'Nine Small Gods', 0, 'PlayStation 5', '', 47),
              ('manga', 'A Cat at the Observatory', 3, '', 'physical', 54),
            ].indexed)
              if (what.contains(platform.isEmpty ? kind : platform))
                {
                  'id': 'soon-$n', 'kind': kind, 'title': title, 'volume': volume, 'platform': platform, 'media': media, 'released': on(days), //
                  'human': '', 'publisher': '', 'isbn': '', 'url': '', 'source': '', 'cover': '',
                },
          ],
        };
      case ('POST', ['items', 'move']):
        for (final id in body['ids']) {
          _item(id)['library_id'] = body['library_id'];
        }
        return {};
      case ('GET', ['items', final id]):
        return _item(id);
      case ('PATCH', ['items', final id]):
        return _item(id)..addAll(dated(body, _item(id), today));
      case ('DELETE', ['items', final id]):
        _items.remove(_item(id));
        return {};
      case ('POST', ['items', final id, 'copies']):
        final i = _item(id);
        (i['copies'] as List).add(<String, dynamic>{'id': 'copy-${++_made}', ...body});
        return i;
      case ('PATCH' || 'DELETE', ['copies', final id]):
        final i = _items.firstWhere((i) => (i['copies'] as List).any((c) => c['id'] == id), orElse: _no), all = i['copies'] as List;
        final c = all.firstWhere((c) => c['id'] == id) as Map<String, dynamic>;
        if (method == 'DELETE' && all.length == 1) _no('That is the only copy. Delete the whole item instead.');
        method == 'DELETE' ? all.remove(c) : c.addAll(body);
        return i;
      case ('PUT', ['wants']):
        final f = family(body['platform'] == null ? body['series'] : '${body['series']} ${body['platform']}');
        bool same(Map w) => w['library_id'] == body['library_id'] && w['family'] == f && w['volume'] == body['volume'];
        final was = _wants.where(same).firstOrNull;
        _wants.removeWhere(same);
        if (body['state'] != '') {
          final known = (_newer[body['library_id']]?[f] as List?)?.where((v) => v['volume'] == body['volume']).firstOrNull;
          _wants.add({...?was, ...body, 'family': f, 'cover': body['cover'] ?? was?['cover'] ?? known?['cover'] ?? ''});
        }
        return {'wants': _wants};
      case ('POST', ['places']):
        if (body['to'] != '') _shelve(body['name'], body['to']);
        _places.add(body['to'] == '' ? body['name'] : body['to']);
        return {'places': _places.toList()..sort()};
      case ('DELETE', ['places']):
        _shelve(query['name']!, '');
        return {};
      case ('PATCH', ['libraries', final id]) when !path.contains('order'):
        return _libraries.firstWhere((l) => l['id'] == id)..addAll(body);
      case ('PUT', ['libraries', 'order']):
        _libraries.sort((a, b) => body.indexOf(a['id']).compareTo(body.indexOf(b['id'])));
        return {};
      case ('POST', ['scan']):
        return _scan(body);
      case ('GET', ['search']):
        return {'results': <Object>[]};
      default:
        _no();
    }
  }

  void _shelve(String from, String to) {
    _places.remove(from);
    for (final i in _items) {
      for (final c in i['copies']) {
        if (c['location'] == from) c['location'] = to;
      }
    }
  }

  Map<String, dynamic> _add(Map<String, dynamic> d) {
    final item = <String, dynamic>{
      ...d,
      'id': 'item-${++_made}',
      'library_id': d['library_id'] ?? _libraries.first['id'],
      'status': 'unread',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'barcodes': [if (d['code'] case final String c) AppState.ean(c)],
      'copies': [
        <String, dynamic>{'id': 'copy-$_made', 'acquired_on': d['acquired_on'] ?? isoDate(DateTime.now())},
      ],
    };
    _items.add(item);
    return item;
  }

  /// There is no server to look a barcode up, so ask Open Library from here. It only knows books.
  Future<Map<String, dynamic>> _scan(Map<String, dynamic> body) async {
    final code = AppState.ean(body['code']);
    if (_items.where((i) => Item(i).barcodes.contains(code)).firstOrNull case final mine?) return {'result': 'owned', 'item': mine};
    final http.Response r;
    try {
      r = await _web.get(Uri.https('openlibrary.org', '/api/books', {'bibkeys': 'ISBN:$code', 'format': 'json', 'jscmd': 'data'}));
    } on Exception {
      throw ApiError('Can’t reach Open Library right now.', status: 503);
    }
    final b = r.statusCode == 200 ? jsonDecode(r.body)['ISBN:$code'] : null;
    if (b == null) return {'result': 'not_found', 'note': 'The sample only looks up books.'};
    final title = '${b['title']}', part = RegExp(r'^(.+?),? (?:Vol\.?|Volume) (\d+)').firstMatch(title);
    final about = {
      'title': title,
      if (part != null) ...{'series': part[1], 'volume': int.parse(part[2]!)},
      'creators': [for (final a in b['authors'] ?? const []) a['name']].join(', '),
      'publisher': b['publishers']?[0]?['name'] ?? '',
      if (b['number_of_pages'] case final int n) 'pages': n,
      if (b['cover'] != null) 'cover': '$code-L.jpg',
    };
    if (body['add'] != true) return {'result': 'found', 'details': about};
    final to = body['library'] == '' ? (part == null ? 'books' : 'manga') : body['library'];
    return {
      'result': 'added',
      'item': _add({...about, 'code': code, 'library_id': to, 'acquired_on': body['on']}),
    };
  }
}
