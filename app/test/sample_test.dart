import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:personal_library/main.dart';
import 'package:personal_library/model.dart';
import 'package:personal_library/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final asked = <Uri>[];
  Map<String, dynamic> known = {};
  final web = MockClient((r) async {
    asked.add(r.url);
    return http.Response(jsonEncode(known), 200);
  });
  late AppState app;

  Future<AppState> launch() async {
    final a = AppState(client: web);
    await a.load();
    while (a.syncing) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return a;
  }

  Future<void> settled() async {
    do {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    } while (app.syncing);
  }

  setUp(() async {
    asked.clear();
    known = {};
    final dir = Directory.systemTemp.createTempSync();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    app = await launch();
    expect(app.signedIn, isFalse);
    await app.openSample();
    await settled();
  });

  test('it opens with things in every library, and asks nobody', () async {
    expect(app.error, isEmpty);
    expect(app.libraries.map((l) => l.name), ['Manga', 'Light Novels', 'Books', 'Video Games', 'Consoles']);
    for (final l in app.libraries) {
      expect(app.inLibrary(l), isNotEmpty, reason: l.name);
    }
    final covers = {for (final i in app.items) i.cover, for (final w in app.releases.coming) w.later.cover}..remove('');
    for (final c in covers) {
      expect((await app.cover(c)).length, greaterThan(500), reason: c);
    }
    expect(app.releases.coming, isNotEmpty); // the dates move along, so there is always something to come
    expect(app.wants.every((w) => '${w['cover']}'.isNotEmpty), isTrue);
    expect(app.wants, isNotEmpty);
    expect(asked, isEmpty);
  });

  test('everything a person can change changes, and is back after a restart', () async {
    final item = app.items.firstWhere((i) => i.status == 'unread' && i.volume != null), count = app.items.length;
    await app.edit(item.id, {'status': 'done', 'rating': 4});
    await app.addCopy(item.id, DateTime(2027));
    await app.select(item.id);
    expect((app.detail!.status, app.detail!.rating, app.detail!.copies.length), ('done', 4, 2));
    expect(app.detail!.json['finished_on'], isoDate(DateTime.now()));
    await app.editCopy(app.detail!.copies.last['id'], {'location': 'Shelf 1'});
    await app.removeCopy(app.detail!.copies.first['id']);
    await expectLater(app.removeCopy(app.detail!.copies.first['id']), throwsA(isA<ApiError>()));
    await app.sync();
    expect(app.places, ['Shelf 1']);
    await app.savePlace('Shelf 1', 'Hall');
    expect(app.onPlace('Hall').single.id, item.id);
    await app.many(
      {
        'tag': ['signed'],
        'series': 'Renamed',
      },
      ids: [item.id],
    );
    expect(app.items.firstWhere((i) => i.id == item.id).labels, ['signed']);
    await app.move([item], 'books');
    await app.want(app.libraries.first, 'Paper Comet', [30], 'want');
    await app.saveLibrary('manga', {'name': 'Comics'});
    await app.orderLibraries([...app.libraries.reversed]);
    expect(app.libraries.last.name, 'Comics');
    expect(app.wants.where((w) => w['volume'] == 30), hasLength(1));
    await app.create({'title': 'Mine', 'library_id': 'books', 'acquired_on': '2027-01-01'});
    await app.remove(app.items.firstWhere((i) => i.id != item.id).id);
    await app.sync();
    expect((app.items.length, app.queue.length, app.error), (count, 0, ''));

    app = await launch(); // closed and opened again
    expect(app.libraries.first.name, 'Manga');
    expect(app.items.any((i) => i.title == 'Mine'), isFalse);
  });

  test('a real barcode is looked up at Open Library', () async {
    known = {
      'ISBN:9780000000019': {
        'title': 'Some Series, Vol. 3',
        'authors': [
          {'name': 'A. Writer'},
        ],
        'cover': {'large': 'x'},
      },
    };
    final r = await app.scan('9780000000019', on: DateTime(2027));
    expect((r.result, r.item!.heading, r.item!.libraryId), ('added', 'Some Series, Vol. 3', 'manga'));
    expect(asked.single.host, 'openlibrary.org');
    expect((await app.scan('9780000000019', on: DateTime(2027))).result, 'owned');
    await app.cover(r.item!.cover);
    expect(asked.last.path, '/b/isbn/9780000000019-L.jpg');
    expect((await app.scan('9780000000026', on: DateTime(2027))).result, 'not_found');
  });

  test('what needs a server says so', () async {
    await expectLater(app.saveKeys('igdb', {}), throwsA(isA<ApiError>().having((e) => e.message, 'message', contains('server of your own'))));
    expect(app.signedIn, isTrue);
  });

  test('leaving it leaves nothing behind', () async {
    await app.leaveSample();
    expect((app.signedIn, app.server, app.items.length), (false, '', 0));
    app = await launch();
    expect((app.signedIn, app.server, app.items.length), (false, '', 0));
  });

  testWidgets('it can be opened from the first screen', (tester) async {
    await tester.runAsync(() => app.leaveSample());
    await tester.pumpWidget(LibraryApp(app));
    await tester.pumpAndSettle();
    expect(find.text('Look around in a sample collection'), findsOneWidget);
    expect(find.text('How to set one up'), findsOneWidget);
    app.queue.add({'method': 'PATCH', 'path': '/api/items/a', 'body': {}}); // work for a real server is waiting
    app.go(() {});
    await tester.pumpAndSettle();
    expect(find.text('Look around in a sample collection'), findsNothing);
  });
}
