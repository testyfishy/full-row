import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState, Color, WidgetsBinding;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'journal.dart';
import 'layout.dart';
import 'model.dart';
import 'platforms.dart';
import 'reader.dart';
import 'remind.dart';
import 'sample.dart';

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
  ScanResult(
    this.code,
    this.result, {
    this.item,
    this.title = '',
    this.similar = '',
    this.edition = '',
    this.note = '',
    this.adding = true,
    this.busy = false,
    this.before = '',
  });

  /// What the server answered.
  factory ScanResult.of(String code, Map r, {bool adding = true}) {
    final j = r['item'] ?? r['details'];
    return ScanResult(
      code,
      r['result'],
      item: r['item'] == null ? null : Item(Map<String, dynamic>.from(r['item'])),
      title: (r['details'] ?? j)?['title'] ?? '',
      similar: r['similar'] ?? '',
      edition: r['edition'] ?? '',
      note: r['note'] ?? '',
      adding: adding,
      busy: r['busy'] == true,
      before: r['gone'] == null ? '' : '${leftNames[r['gone']['how']]} ${prettyDate(r['gone']['left_on'])}',
    );
  }
  final String code;
  final String result; // added, owned, review, found, not_found, queued, not_a_product, twin, check, linked, copied, corrected
  final Item? item;
  final String title;
  final String similar; // something already owned that may be the same thing
  final String before; // how and when one like it left the collection
  final bool adding, busy; // it was meant to be added; a source gave no answer
  /// Waiting for the person to say what it is.
  bool get open => adding && const ['not_found', 'twin', 'check'].contains(result);
  Map<String, dynamic> toJson() => {
    'code': code,
    'result': result,
    'details': {'title': title},
    'similar': similar,
    'edition': edition,
    'note': note,
    'busy': busy,
    if (item != null) 'item': item!.json,
  };
  final String edition, note; // the language, if not English, and what the sources disagree about
}

/// Holds the whole catalog in memory and on disk, so browsing and the
/// "do I own this?" check work with no signal. The server stays the master copy.
class AppState extends ChangeNotifier {
  String server = '', token = '';
  bool get signedIn => server.isNotEmpty && token.isNotEmpty;
  String signedOut = ''; // why the sign-in screen is showing, when the person didn't choose it

  /// A new device that has the password and is waiting for a yes from this one.
  Map<String, dynamic>? asking;

  bool lock = false, locked = false, veiled = false; // Face ID, if the person turned it on
  DateTime? _left;
  List<Item> _items = [];
  List<Item> get items => _items;
  set items(List<Item> all) {
    _items = all;
    _owned = null;
  }

  List<Library> libraries = [];
  Map<String, dynamic> summary = {};

  /// Work done offline, sent in order once the server answers. Every entry is safe to send twice.
  List<Map<String, dynamic>> queue = [];

  /// Cards scanned or pasted but not added yet. Kept on the phone, so closing the app loses none.
  List<TrayCard> tray = [];

  /// Barcodes scanned, newest first. The ones still waiting for an answer are kept on the phone.
  List<ScanResult> scans = [];
  String trayNote = ''; // why cards came back to the list
  String _epoch = '';
  int _rev = 0;
  bool ready = false, online = true, syncing = false;
  String error = '';

  // Where the user is. Kept here so folding or opening the phone loses nothing.
  int tab = 0; // 0 library, 1 reading, 2 settings, 3 scan
  bool inside = false; // in one library, or looking at all of them
  String libraryId = '', page = '', query = '', look = 'auto';

  /// Each library keeps the order it was put in.
  String get sort => views['${library.id}/sort'] ?? defaults['sort'];
  set sort(String k) => _keepView('${library.id}/sort', k);

  /// The settings page that [page] was opened from. Empty for the first one.
  String get pageAbove => page == 'devices' ? 'security' : (page.startsWith('match:') ? 'matches' : '');

  /// Another list in the Library tab: 'releases', 'shopping', 'shelves', or 'shelf:' and its name.
  String extra = '';
  bool searching = false, showDuplicates = false, showGaps = false;
  int why = 0; // which duplicates: all, not decided, on purpose, by accident
  /// How the person wants the app to start out. Changed in Settings, kept on the phone.
  final Map<String, dynamic> defaults = {
    'sort': 'title',
    'shape': '', // each library's own
    'statuses': <String>[],
    'gaps': false, // only series with missing volumes
    'progress': false, // the Progress tab
    'pane': 'series', // the preview beside the list: with a series open, always, or never
    'letters': true, // the strip of letters beside a long list
    'place': true, // come back to the same spot in a list
    'inShape': 'cards', // how the inside of a series looks
    'inOrder': 'up', // first volume first, or last
    'newer': true, // point out volumes that came out after the last one owned, and announced ones
    'size': 1.0, // of covers, and of cards, in a library and inside a series
    'rowSize': 1.0,
    'inSize': 1.0,
    'inRowSize': 1.0,
    // The same four for the outer screen of a phone that folds. Until they are set, they follow the inner ones.
    'outerSize': null,
    'outerRowSize': null,
    'outerInSize': null,
    'outerInRowSize': null,
    'folds': false, // this phone has shown the app on two screens
    'stores': <String>['amazon', 'bn'], // where to look for a missing volume
    'track': <String, dynamic>{}, // for each library of books: 'mine' (the series here), 'all' that comes out, or 'off'
    'trackGames': <String, dynamic>{}, // for each console: 'full' game cards, anything 'boxed', or 'all'
    'releases': 'list', // the calendar as a list, or as a month
    'remind': false, // a notification the day a volume comes out
    'remindListed': false, // only for volumes on the shopping list or ordered
    'releasesLine': true, // lines under the libraries
    'shoppingLine': true,
    'shelvesLine': true,
    'counts': true, // on each cover in a library: how many volumes there are, and how many are missing
    'lacks': true,
    'platforms': true, // on each game: what it is for, what it comes on, and how much of it there is
    'media': true,
    'conditions': false,
    'gameShelf': 'box', // which picture of a game goes on the shelf, and which beside its details
    'gamePreview': 'poster',
    'shopShape': 'covers', // how the shopping list looks, and how large
    'shopText': false, // the volume and the day under each cover
    'shopGroup': 'state', // what comes together: 'state', 'library', 'console', 'from' or 'none'
    'shopSort': 'soon', // and the order within: 'soon', 'late', 'title' or 'added'
    'shopShow': 'all', // or only what to 'want', or is 'ordered'
    'shopHide': <String>[], // libraries left out
    'shopSize': 1.0,
    'shopRowSize': 1.0,
    'outerShopSize': null,
    'outerShopRowSize': null,
    'goneLine': true,
    'lookLine': true, // what the server isn't sure about
    'layout': <String, dynamic>{}, // what was made larger or smaller, for the inner and the outer screen
    'backAside': null, // the way back beside the tabs: on, off, or by itself on a phone that folds
    'paneLock': false, // no notch to drag the preview with
    'home': '', // all libraries, 'scan', or the id of one library
    'missing': true, // point out missing volumes
    'duplicates': true, // the Duplicates line under the libraries
    'english': true, // ask before adding a book from abroad
  };

  Future<void> setDefault(String k, Object v) async {
    go(() {
      defaults[k] = v;
      if (k == 'sort') views.removeWhere((id, _) => id.endsWith('/sort')); // so it shows everywhere
      if (k == 'shape') views.removeWhere((id, _) => !id.contains('/'));
      if (k == 'inShape') views.removeWhere((id, _) => id.endsWith('/in'));
      if (k == 'pane') paneShut = false;
      if (k == 'statuses' || k == 'gaps') startFilters();
    });
    if (preview) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('defaults', jsonEncode(defaults));
    await prefs.setString('views', jsonEncode(views));
  }

  /// How each library is shown, where the person changed it: grouped by series, deck or platform, or not at all, then cards, covers or compact.
  /// Also the order of a library, and how the inside of a series looks.
  final Map<String, String> views = {};
  Set<String> statuses = {}, onPlatforms = {}, onLabels = {}, onMedia = {}, onConditions = {}; // filters, for the open library only
  bool onlyGaps = false;
  String? selectedId, openSeries;
  Item? detail;

  static final _none = Library({'id': '', 'name': '', 'format': 'print', 'view': 'list', 'sorts': []});
  Library libraryOf(Item i) => _find(i.libraryId) ?? _none;
  Library get library => _find(libraryId) ?? libraries.firstOrNull ?? _none;
  Library? _find(String id) => libraries.where((l) => l.id == id).firstOrNull;

  String _shown(Library l) {
    if (views[l.id] case final mine?) return mine;
    final by = switch (l.format) {
      'card' => decksIn(l).isEmpty ? 'series' : 'deck',
      'game' => 'platform',
      _ => l.view == 'series' ? 'series' : '',
    };
    final s = defaults['shape'] as String;
    return '$by ${s.isNotEmpty ? s : (l.isCard && l.view == 'series' ? 'covers' : l.view)}';
  }

  /// What a library is grouped by: 'series' (for cards, their set), 'deck', 'platform', or nothing.
  String groupedBy(Library l) => switch (_shown(l).split(' ').first) {
    'deck' => decksIn(l).isEmpty ? 'series' : 'deck',
    final by when by == 'series' || by == 'platform' => by,
    _ => '',
  };
  String get by => groupedBy(library);

  /// Each group is one thing to open. Platforms aren't: their games are all there, under a heading.
  bool get grouped => by == 'series' || by == 'deck';
  String get shape => switch (_shown(library).split(' ').last) {
    final s when s == 'covers' || s == 'compact' || s == 'details' => s,
    _ => 'cards',
  };

  void _keepView(String k, String v) {
    views[k] = v;
    if (!preview) unawaited(SharedPreferences.getInstance().then((p) => p.setString('views', jsonEncode(views))));
  }

  /// How the inside of a series looks, in this library.
  String get inShape => views['${library.id}/in'] ?? (library.isCard ? 'covers' : defaults['inShape']); // cards are all picture
  Future<void> showInside(String shape) async => go(() => _keepView('${library.id}/in', shape));

  // Decks and sets of cards --------------------------------------------------

  List<Deck>? _decks;
  Object? _decksOf;
  List<Deck> decksIn(Library l) {
    if (!identical(_decksOf, summary['decks'])) {
      _decksOf = summary['decks'];
      _decks = [for (final j in summary['decks'] ?? const []) Deck(Map<String, dynamic>.from(j))];
    }
    return l.isCard ? [...?_decks?.where((d) => d.libraryId == l.id)] : const [];
  }

  /// The picture that stands for a deck or set, or nothing.
  String tile(Library l, Series s) => s.deck?.cover ?? summary['faces']?[l.id]?[family(s.name)] ?? '';

  /// Decks there are to choose from, the likeliest first.
  Future<List<Map<String, dynamic>>> allDecks(Library l) async =>
      List<Map<String, dynamic>>.from((await call('GET', '/api/decks?library_id=${l.id}'))['decks']);

  /// Sort cards into a deck, and with [add], put in the ones that aren't here yet. Answers how many that were.
  Future<int> addDeck(Library l, String file, {required bool add}) async {
    final r = await call('POST', '/api/decks', body: {'library_id': l.id, 'file': file, 'add': add});
    await sync();
    return r['added'];
  }

  Future<void> removeDeck(Deck d) async {
    await call('DELETE', '/api/decks?library_id=${d.libraryId}&file=${Uri.encodeQueryComponent(d.file)}');
    await sync();
  }

  bool large = false; // on the inner screen of a phone that folds, or a tablet
  bool? _sized;

  /// Which screen the app is on now. A phone that shows both has a size of its own for each.
  void onScreen(bool wide) {
    if (_sized != null && _sized != wide && defaults['folds'] != true) scheduleMicrotask(() => setDefault('folds', true));
    large = _sized = wide;
  }

  static String sizeKey(String shape, {bool inside = false, bool outer = false, bool shop = false}) {
    final k = '${outer ? 'Outer' : ''}${inside ? 'In' : ''}${shop ? 'Shop' : ''}${shape == 'covers' ? 'Size' : 'RowSize'}';
    return k[0].toLowerCase() + k.substring(1);
  }

  /// How large a part of the screen is, on the screen in use. Covers keep theirs where the view menu has it too.
  double layout(String part) => part == 'covers' ? sizeOf('covers') : (_layoutHere[part] as num? ?? parts[part]!.usual).toDouble();
  Map<String, dynamic> get _layoutHere => Map<String, dynamic>.from((defaults['layout'] as Map)[large ? 'inner' : 'outer'] ?? const {});

  /// With [keep] off it only shows, while something is being dragged.
  void setLayout(Map<String, double> change, {bool keep = true}) {
    final here = {..._layoutHere};
    for (final MapEntry(:key, :value) in change.entries) {
      if (key == 'covers') {
        defaults[sizeKey('covers', outer: !large)] = value;
      } else {
        (value - parts[key]!.usual).abs() < .001 ? here.remove(key) : here[key] = value;
      }
    }
    final all = {...Map<String, dynamic>.from(defaults['layout'] as Map), large ? 'inner' : 'outer': here};
    keep ? unawaited(setDefault('layout', all)) : go(() => defaults['layout'] = all);
  }

  double sizeOf(String shape, {bool inside = false, bool? outer, bool shop = false}) =>
      ((defaults[sizeKey(shape, inside: inside, outer: outer ?? !large, shop: shop)] ?? defaults[sizeKey(shape, inside: inside, shop: shop)]) as num)
          .toDouble();

  /// How many things in a library the server couldn't match for certain.
  int toLookAt(Library l) => (summary['look']?[l.id] as int? ?? 0) + (summary['unsure']?[l.id] as Map? ?? const {}).length;

  /// What doesn't add up about the volumes of a series.
  List<String> unsure(Library l, String series) => List<String>.from(summary['unsure']?[l.id]?[family(series)] ?? const []);

  // The preview beside a list, where the screen is wide enough for both.
  String previewed = ''; // the series it shows when no item is picked
  bool paneShut = false; // closed for now
  bool get paneOpen => switch (defaults['pane']) {
    'always' => true,
    'never' => false,
    _ => selectedId != null || tab == 0 && openSeries != null && !paneShut,
  };
  bool get paneAlways => defaults['pane'] == 'always';

  /// Nothing beside the list any more. What was there comes back with the next tap on something.
  void closePreview() {
    if (selectedId == null && (openSeries == null || paneShut || paneAlways)) return;
    go(() {
      selectedId = detail = null;
      paneShut = openSeries != null;
    });
  }

  Series? get previewSeries {
    final name = openSeries ?? (inside && !searching ? previewed : '');
    return name.isEmpty ? null : seriesOf(library).where((s) => family(s.name) == family(name)).firstOrNull;
  }

  void enterSeries(String name) => go(() {
    openSeries = previewed = name;
    selectedId = detail = null;
    paneShut = false;
  });
  void leaveSeries() => go(() => openSeries = selectedId = detail = null);

  /// Volumes after the last one owned, out or announced, if the person wants to see them.
  List<Later> newer(Series s) => defaults['newer'] == true ? _later(library, s) : const [];

  List<Later> _later(Library l, Series s) {
    if (!l.isPrint) return const [];
    final found = summary['newer']?[l.id]?[family(s.name)];
    if (found is! List) return const [];
    final top = s.items.fold(0.0, (t, i) => i.volume != null && i.volume! > t ? i.volume! : t);
    return [
      for (final j in found)
        if (j['volume'] > top) Later(Map<String, dynamic>.from(j)),
    ];
  }

  /// The letter an item or series is under with the way the list is sorted, or nothing where it isn't by name.
  String Function(Item first, String name)? get letter => switch (sort) {
    _ when defaults['letters'] != true || searching || by == 'deck' => null,
    'title' => (_, name) => initial(name),
    'creator' => (first, _) => initial(first.creators),
    _ => null,
  };

  /// What is lacking and not ordered yet.
  List<int> toBuy(Series s) => [
    for (final v in lacking(s))
      if (wantState(library, s.name, v) != 'ordered') v,
  ];

  /// Every volume that isn't here: gaps, and what came out since.
  List<int> lacking(Series s) => [
    if (defaults['missing'] == true) ...s.missing,
    for (final l in newer(s))
      if (l.out) l.volume,
  ];

  // What is coming ----------------------------------------------------------

  /// Which books of a library to follow. Everything can only be known for manga and light novels.
  String track(Library l) => (defaults['track'] as Map)[l.id] as String? ?? 'mine';
  List<String> kindsOf(Library l) => l.isPrint
      ? [
          for (final k in const ['manga', 'light_novel'])
            if (l.sorts.contains(k)) k,
        ]
      : const [];
  void setTrack(Library l, String v) => unawaited(setDefault('track', {...Map<String, dynamic>.from(defaults['track'] as Map), l.id: v}));

  /// Which games to follow, by console.
  Map<String, String> get trackGames => Map<String, String>.from(defaults['trackGames'] as Map);
  void setTrackGames(String platform, String? v) =>
      unawaited(setDefault('trackGames', {...trackGames, platform: ?v}..removeWhere((k, _) => k == platform && v == null)));

  /// What the server knows beyond the series here, and what it is still looking up for the first time.
  List<Map<String, dynamic>> soon = [];
  List<String> soonFirst = [];
  List<Map<String, dynamic>> soonAway = []; // places that haven't answered for days
  bool soonKey = true; // the server can ask IGDB

  List<String> get _follows => [
    for (final k in {
      for (final l in libraries)
        if (track(l) == 'all') ...kindsOf(l),
    })
      k,
    if (gameLibrary != null) ...trackGames.keys,
  ];
  Library? get gameLibrary => libraries.where((l) => l.format == 'game').firstOrNull;

  Future<void> loadSoon() async {
    final what = _follows;
    if (what.isEmpty) {
      return go(() {
        soon = [];
        soonFirst = [];
      });
    }
    final r = await call('GET', '/api/soon?what=${Uri.encodeQueryComponent(what.join(','))}');
    go(() {
      soon = List<Map<String, dynamic>>.from(r['items']);
      soonFirst = List<String>.from(r['first']);
      soonAway = List<Map<String, dynamic>>.from(r['away'] ?? const []);
      soonKey = r['key'] == true;
    });
    unawaited(_saveCatalog());
  }

  /// Everything followed: to come, soonest first, out in the last three months and not here, and games that may not be what was asked for.
  ({List<Release> coming, List<Release> lately, List<Release> unsure}) get releases {
    final all = <Release>[], unsure = <Release>[], known = <String>{};
    for (final l in libraries) {
      if (!l.isPrint || track(l) == 'off' || summary['newer']?[l.id] == null) continue;
      for (final s in seriesOf(l)) {
        for (final v in _later(l, s)) {
          known.add('${l.id}|${family(s.name)}|${v.volume}');
          all.add(Release(l, s.name, v, wantState(l, s.name, v.volume), mine: true));
        }
      }
    }
    final games = gameLibrary, follow = trackGames;
    if (soon.isNotEmpty) {
      final home = {
        for (final l in libraries)
          if (track(l) == 'all')
            for (final k in kindsOf(l)) k: l,
      };
      for (final i in items) {
        known.add(i.platform.isNotEmpty ? '${family(i.title)}|${i.platform}' : '${i.libraryId}|${family(i.group)}|${i.volume?.floor() ?? 0}');
      }
      for (final j in soon) {
        final name = j['title'] as String, platform = j['platform'] as String, v = Later(j);
        final l = platform.isEmpty ? home[j['kind']] : games;
        if (l == null || platform.isNotEmpty && !follow.containsKey(platform)) continue;
        if (!known.add(platform.isEmpty ? '${l.id}|${family(name)}|${v.volume}' : '${family(name)}|$platform')) continue;
        final it = Release(l, name, v, wantState(l, name, v.volume, platform: platform), from: j);
        if (platform.isEmpty || follow[platform] == 'all') {
          all.add(it);
        } else if (it.media == 'physical' || follow[platform] == 'boxed' && (it.media == 'key_card' || it.media == 'box')) {
          all.add(it);
        } else if (it.media == 'box' || it.media.isEmpty) {
          unsure.add(it); // a key card, or nothing but a code, is left out without a word
        }
      }
    }
    // What only has a year or a month comes after the days in it.
    String by(Release r) => r.later.released.padRight(10, '~');
    int order(Release a, Release b) => by(a).compareTo(by(b));
    all.sort(order);
    final since = isoDate(DateTime.now().subtract(const Duration(days: 92)));
    return (
      coming: [...all.where((r) => !r.later.out)],
      lately: [...all.where((r) => r.later.out && r.later.released.compareTo(since) >= 0).toList().reversed],
      unsure: [...unsure.where((r) => !r.later.out)]..sort(order),
    );
  }

  // Shopping list -----------------------------------------------------------

  /// Volumes to buy ('want') and those bought but not here yet ('ordered'), without any that came in since.
  List<Map<String, dynamic>> get wants {
    final all = List<Map<String, dynamic>>.from(summary['wants'] ?? const []);
    if (all.isEmpty) return all;
    final here = <String, String>{}; // and when the last of that name came in
    for (final i in items) {
      final k = i.platform.isNotEmpty
          ? '${i.libraryId}|${family('${i.title} ${i.platform}')}|0'
          : '${i.libraryId}|${family(i.group)}|${i.volume?.floor() ?? 0}';
      if (i.createdAt.compareTo(here[k] ?? '') >= 0) here[k] = i.createdAt;
    }
    return all.where((w) {
      final came = here['${w['library_id']}|${w['family']}|${w['volume']}'], at = '${w['at'] ?? ''}';
      // A game that was here before is another edition of it, and doesn't count.
      return came == null || w['volume'] == 0 && at.isNotEmpty && came.compareTo(at) < 0;
    }).toList();
  }

  /// The stores to look in, as set by the person.
  List<String> get shops => [
    for (final id in stores.keys)
      if ((defaults['stores'] as List).contains(id)) id,
  ];

  /// The ones to look in for a game on this console, or for a book without one.
  List<String> shopsFor(String platform) => [
    for (final id in shops)
      if (platform.isEmpty || stores[id]!.games.isNotEmpty) id,
  ];

  /// What is known about one volume that isn't here.
  Later? laterOf(Library l, Series s, int volume) => _later(l, s).where((v) => v.volume == volume).firstOrNull;

  /// Its place on the list, or null.
  Map<String, dynamic>? wantOf(Library l, String series, int volume, {String platform = ''}) {
    final f = family(platform.isEmpty ? series : '$series $platform');
    for (final w in summary['wants'] ?? const []) {
      if (w['library_id'] == l.id && w['volume'] == volume && w['family'] == f) return Map<String, dynamic>.from(w);
    }
    return null;
  }

  String wantState(Library l, String series, int volume, {String platform = ''}) => wantOf(l, series, volume, platform: platform)?['state'] ?? '';

  /// Put a volume on the list, mark it as ordered, or take it off. In a shop there may be no signal, so this can wait.
  Future<void> want(
    Library l,
    String series,
    List<int> volumes,
    String state, {
    String platform = '',
    String cover = '',
    String coverUrl = '',
    String released = '',
    String? due, // when it should arrive, and where it was ordered. Null leaves them as they are
    String? note,
  }) async {
    final f = family(platform.isEmpty ? series : '$series $platform');
    bool same(Map w) => w['library_id'] == l.id && w['family'] == f && volumes.contains(w['volume']);
    final was = {
      for (final Map w in summary['wants'] ?? const [])
        if (same(w)) w['volume']: Map<String, dynamic>.from(w),
    };
    final more = {
      if (platform.isNotEmpty) 'platform': platform,
      if (cover.startsWith('up-')) 'cover': cover,
      if (coverUrl.isNotEmpty) 'cover_url': coverUrl,
      if (released.isNotEmpty) 'released': released,
      'due': ?due,
      'note': ?note,
    };
    final now = DateTime.now().toUtc().toIso8601String();
    go(
      () => summary['wants'] = [
        for (final w in summary['wants'] ?? const [])
          if (!same(w)) w,
        if (state.isNotEmpty)
          for (final v in volumes)
            <String, dynamic>{'at': now, ...?was[v], 'library_id': l.id, 'series': series, 'family': f, 'volume': v, 'state': state, ...more},
      ],
    );
    for (final v in volumes) {
      await _enqueue('PUT', '/api/wants', {'library_id': l.id, 'series': series, 'volume': v, 'state': state, ...more});
    }
    unawaited(_saveCatalog());
    try {
      await _sendQueue();
    } on ApiError catch (e) {
      if (!e.offline) rethrow;
    }
    unawaited(planReminders());
  }

  Reminders? reminders; // where the phone can show notifications

  /// Turn them on, once the phone allows it, or off. False if the phone says no.
  Future<bool> remind(bool on) async {
    if (on && !(await reminders?.ask() ?? false)) return false;
    await setDefault('remind', on);
    on ? await planReminders() : await reminders?.off();
    return true;
  }

  Future<void> planReminders() async {
    if (defaults['remind'] != true || reminders == null) return;
    final days = <DateTime, List<String>>{};
    for (final r in releases.coming) {
      // Of everything that comes out, only what is on the list. That would be a lot of mornings.
      if (r.later.day case final day? when r.state.isNotEmpty || r.mine && defaults['remindListed'] != true) {
        (days[day] ??= []).add(r.platform.isEmpty ? volumeName(r.name, r.later.volume) : '${r.name} for ${r.platform}');
      }
    }
    try {
      await reminders!.plan(days);
    } on Exception catch (e, stack) {
      journal.error(e, stack); // a phone that can't notify is no reason for the app to stop
    }
  }

  // Several at once ---------------------------------------------------------

  /// The items ticked, while picking several.
  final Set<String> picked = {};
  final Set<String> ticked = {}; // the same on the shopping list, where nothing is an item yet
  bool get picking => picked.isNotEmpty;
  void pick(Iterable<Item> some) => go(() {
    final ids = [for (final i in some) i.id];
    picked.containsAll(ids) ? picked.removeAll(ids) : picked.addAll(ids);
  });
  void stopPicking() => go(picked.clear);

  /// The same change to everything ticked.
  Future<void> many(Map<String, dynamic> change, {Iterable<String>? ids}) async {
    await call(
      'POST',
      '/api/items/many',
      body: {
        'ids': [...(ids ?? picked)],
        ...change,
      },
      seconds: 60,
    );
    if (ids == null) picked.clear();
    await sync();
    if (selectedId case final id? when items.every((i) => i.id != id)) {
      go(() => selectedId = detail = null);
    } else if (selectedId != null) {
      await select(selectedId);
    }
  }

  /// Say what there is of these. It shows right away, and can wait for a connection.
  Future<void> mark(Iterable<Item> some, Map<String, dynamic> change) async {
    final ids = {for (final i in some) i.id};
    dynamic v(dynamic x) => x is bool ? (x ? 1 : 0) : x;
    final now = change.map((k, x) => MapEntry(k, v(x)));
    go(() {
      for (final (n, i) in items.indexed) {
        if (ids.contains(i.id)) items[n] = Item({...i.json, ...now});
      }
      if (detail case final d? when ids.contains(d.id)) {
        detail = Item({
          ...d.json,
          'copies': [
            for (final c in d.copies) {...c, ...now},
          ],
          ...now,
        });
      }
    });
    await _enqueue('POST', '/api/items/many', {
      'ids': [...ids],
      ...change,
    });
    unawaited(_saveCatalog());
    try {
      await _sendQueue();
    } on ApiError catch (e) {
      if (!e.offline) rethrow;
    }
  }

  // No longer here ----------------------------------------------------------

  int get goneCount => summary['gone'] as int? ?? 0;
  Future<List<Map<String, dynamic>>> gone() async => List<Map<String, dynamic>>.from((await call('GET', '/api/gone'))['gone']);
  Future<void> copyGone(String copyId, String how, String on, String note) async {
    await call('POST', '/api/copies/$copyId/gone', body: {'how': how, 'left_on': on, 'note': note});
    await sync();
    if (selectedId != null) await select(items.any((i) => i.id == selectedId) ? selectedId : null);
  }

  Future<void> backAgain(String goneId) async {
    await call('POST', '/api/gone/$goneId/back');
    await sync();
  }

  Future<void> forgetGone(String goneId) async {
    await call('DELETE', '/api/gone/$goneId');
    await sync();
  }

  /// Every label in use, and every shelf.
  List<String> get labels => ({for (final i in items) ...i.labels}.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())));
  List<String> get places => List<String>.from(summary['places'] ?? const []);
  List<Item> onPlace(String name) => items.where((i) => !i.isBox && i.places.contains(name)).toList()
    ..sort((a, b) {
      final c = _sortName(a).compareTo(_sortName(b));
      return c != 0 ? c : a.place.compareTo(b.place);
    });
  Future<void> savePlace(String name, [String to = '']) async {
    final r = await call('POST', '/api/places', body: {'name': name, 'to': to});
    go(() => summary['places'] = r['places']);
    if (to.isNotEmpty) await sync();
  }

  Future<void> removePlace(String name) async {
    await call('DELETE', '/api/places?name=${Uri.encodeQueryComponent(name)}');
    await sync();
  }

  // Box sets ----------------------------------------------------------------

  List<Item> boxesOf(Series s) =>
      items.where((i) => i.isBox && i.libraryId == s.items.firstOrNull?.libraryId && family(i.group) == family(s.name)).toList();

  /// Say which volumes a box set holds. 0 for one that isn't a box set after all.
  Future<void> unpack(String id, int first, int last, String series) async {
    _take(await call('POST', '/api/items/$id/box', body: {'first': first, 'last': last, 'series': series}));
    await sync();
  }

  /// The collection as a spreadsheet, saved where it can be shared from.
  Future<String> sheet(Library? l) async {
    final r = await _http.get(Uri.parse('$server/api/export.csv?library=${l?.id ?? ''}'), headers: headers).timeout(const Duration(seconds: 40));
    if (r.statusCode != 200) throw ApiError('Your server couldn’t make the spreadsheet. It may need an update.');
    final f = File(
      '${(await getTemporaryDirectory()).path}/${(l?.name ?? 'Collection').replaceAll(RegExp(r'[^\w ]+'), '')} ${isoDate(DateTime.now())}.csv',
    );
    await f.writeAsBytes(r.bodyBytes);
    return f.path;
  }

  Future<void> show({String? by, String? shape}) async => go(() => _keepView(library.id, '${by ?? this.by} ${shape ?? this.shape}'));

  /// What the filters let through, in words. Empty when nothing is filtered.
  String get filtered => [
    for (final s in const ['unread', 'in_progress', 'done', 'paused', 'dropped'])
      if (statuses.contains(s)) library.status(s),
    ...onPlatforms,
    for (final m in onMedia) m == 'collector' ? 'Collector’s editions' : mediaNames[m]!,
    for (final c in onConditions) library.conditions[c]!,
    ...onLabels,
    if (onlyGaps) 'Missing volumes',
  ].join(', ');

  /// The filters a library opens with.
  void startFilters() {
    resetFilters();
    if (library.isCard || library.isHardware) return; // nothing to have read or played
    statuses = {...List<String>.from(defaults['statuses'])};
    onlyGaps = library.isPrint && defaults['gaps'] == true;
  }

  void resetFilters() {
    statuses = {};
    onPlatforms = {};
    onLabels = {};
    onMedia = {};
    onConditions = {};
    onlyGaps = false;
  }

  /// Kept only when the server is set to keep a problem log.
  late final journal = Journal(
    () async => File('${(await getApplicationSupportDirectory()).path}/journal.json'),
    () => !preview && summary['log'] == true,
  );

  late SharedPreferences _prefs;
  AppState({http.Client? client}) : _web = client ?? http.Client();
  final http.Client _web;
  Sample? _made;

  /// Looking around in the collection that comes with the app, without a server.
  bool get sample => server == Sample.address;
  http.Client get _http => sample ? _made ??= Sample(_web) : _web;
  Future<void> openSample() async {
    server = Sample.address;
    await _prefs.setString('server', server);
    await _enter('sample');
  }

  Future<void> leaveSample() async {
    await forget('');
    server = '';
    _made = null;
    queue.clear();
    scans.clear();
    tray.clear();
    await _prefs.remove('server');
    await _saveWork();
    notifyListeners();
  }

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    if (preview) {
      final p = Uri.base.queryParameters;
      final loader = FontLoader('Inter');
      for (final w in const ['Regular', 'SemiBold', 'Bold']) {
        loader.addFont(http.readBytes(Uri.parse('${Uri.base.origin}/$w.otf')).then(ByteData.sublistView));
      }
      await loader.load();
      server = p['sample'] == '1' ? Sample.address : (p['signin'] == '1' ? '' : Uri.base.origin);
      token = sample ? 'sample' : const String.fromEnvironment('TOKEN');
      look = p['look'] ?? 'light';
      tab = int.parse(p['tab'] ?? '0');
      inside = p['inside'] == '1';
      page = p['page'] ?? '';
      openSeries = p['series'];
      showDuplicates = p['duplicates'] == '1';
      extra = p['extra'] ?? '';
      await sync();
      libraryId = libraries.where((l) => l.name == p['library']).firstOrNull?.id ?? library.id;
      if (p['view'] != null) views[libraryId] = p['view']!;
      if (p['item'] != null) {
        await select(items.firstWhere((i) => i.heading.startsWith(p['item']!) || i.title.startsWith(p['item']!)).id);
      }
    } else {
      server = _prefs.getString('server') ?? '';
      token = await _key.read(key: 'token') ?? '';
      if (sample && token.isEmpty) server = '';
      lock = locked = _prefs.getBool('lock') ?? false;
      look = _prefs.getString('look') ?? 'auto';
      defaults.addAll(Map<String, dynamic>.from(jsonDecode(_prefs.getString('defaults') ?? '{}')));
      views.addAll(Map<String, String>.from(jsonDecode(_prefs.getString('views') ?? '{}')));
      final work = _prefs.getString('work'); // before 1.2 the two were kept apart
      final kept = work == null
          ? {'queue': jsonDecode(_prefs.getString('queue') ?? '[]'), 'tray': jsonDecode(_prefs.getString('tray') ?? '[]')}
          : jsonDecode(work) as Map<String, dynamic>;
      queue = List<Map<String, dynamic>>.from(kept['queue']);
      tray = [for (final j in kept['tray']) TrayCard.from(j)];
      scans = [for (final j in kept['asks'] ?? const []) ScanResult.of(j['code'], j)];
      try {
        final f = await _cacheFile();
        if (await f.exists()) {
          final saved = jsonDecode(await f.readAsString());
          items = _parse(saved['items']);
          libraries = _parseLibraries(saved['libraries']);
          _epoch = saved['epoch'];
          _rev = saved['rev'];
          summary = Map<String, dynamic>.from(saved['summary']);
          soon = List<Map<String, dynamic>>.from(saved['soon'] ?? const []);
        }
      } catch (_) {
        // A damaged cache is only a copy; the next sync rebuilds it.
      }
      if ((_prefs.getInt('looks') ?? 1) < 2) {
        // Since 1.11, games are grouped by platform, cards by deck or set, and consoles have photos. Show that once, whatever was picked before.
        for (final l in libraries) {
          if (!l.isPrint) views.remove(l.id);
        }
        if (libraries.isNotEmpty || views.isEmpty) {
          await _prefs.setString('views', jsonEncode(views));
          await _prefs.setInt('looks', 2);
        }
      }
      if (defaults['home'] == 'scan') tab = 3;
      if (_find(defaults['home']) case final l?) openLibrary(l);
      await journal.load();
      if (signedIn) unawaited(sync());
      AppLifecycleListener(onInactive: _veil, onHide: _away, onPause: _sendJournal, onResume: _back);
      Timer.periodic(const Duration(seconds: 20), (_) => checkAsking());
      Timer.periodic(const Duration(minutes: 1), (_) => queue.isEmpty ? _sendJournal() : sync());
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

  /// What the back button goes to: one step up from what fills it. A page that stands beside its list ([split]), or a preview that does
  /// ([fits]), isn't a step of its own, except where nothing else is left to go back from.
  void Function()? backOn({required bool fits, required bool split}) {
    if (tab == 2) return page.isEmpty || split && pageAbove.isEmpty ? null : back;
    if (tab != 0) return selectedId == null ? null : back;
    if (fits && !picking && ticked.isEmpty && openSeries != null) return leaveSeries;
    return back;
  }

  /// What the back gesture closes next, innermost first. Null at the top, where it leaves the app.
  void Function()? get back {
    if (ticked.isNotEmpty) return () => go(ticked.clear);
    if (picking && tab == 0) return stopPicking;
    if (selectedId != null && tab < 2) return () => select(null);
    if (tab == 0 && openSeries != null) return leaveSeries;
    if (tab == 0 && showDuplicates) return () => go(() => showDuplicates = false);
    if (tab == 0 && extra.isNotEmpty) return leaveExtra;
    if (tab == 0 && searching) {
      return () => go(() {
        searching = false;
        query = '';
      });
    }
    if (page.isNotEmpty) return () => go(() => page = pageAbove);
    if (tab != 0) return () => go(() => tab = 0);
    if (inside) return () => go(() => inside = false);
    return null;
  }

  /// The picture of an item, and how tall it is for its width. A game has two: the box it came in, with a shape of its own, and its poster.
  /// Where one is missing, the other takes its place.
  bool boxed({bool preview = false}) => defaults[preview ? 'gamePreview' : 'gameShelf'] == 'box';
  String pictureOf(Item i, {bool preview = false}) => i.front.isEmpty || i.cover.isNotEmpty && !boxed(preview: preview) ? i.cover : i.front;
  double ratioOf(Item i, {bool preview = false}) => switch (libraryOf(i)) {
    final l when l.format == 'game' && i.platform.isNotEmpty && boxed(preview: preview) => boxRatio(i.platform),
    final l => l.coverRatio,
  };

  /// The same of the picture itself, which isn't always a box.
  final _ratios = <String, Future<double>>{};
  Future<double> pictureRatio(String name) => _ratios[name] ??= () async {
    try {
      final d = await ui.ImageDescriptor.encoded(await ui.ImmutableBuffer.fromUint8List(await cover(name)));
      final r = d.height / d.width;
      d.dispose();
      return r;
    } catch (_) {
      unawaited(_ratios.remove(name));
      rethrow;
    }
  }();

  void leaveExtra() => go(() {
    ticked.clear();
    extra = extra.startsWith('shelf:') ? 'shelves' : '';
  });

  void openLibrary(Library l) => go(() {
    picked.clear();
    extra = '';
    libraryId = l.id;
    startFilters();
    openSeries = selectedId = detail = null;
    previewed = '';
    inside = true;
  });

  void setLook(String v) {
    look = v;
    if (!preview) _prefs.setString('look', v);
    notifyListeners();
  }

  // Signing in ----------------------------------------------------------------

  static String get deviceName => kIsWeb
      ? 'Browser'
      : Platform.isIOS
      ? 'iPhone'
      : 'Android phone';

  bool needsKey = true; // no need on the owner's own Tailscale account, the first time

  /// Find the library at an address. True if it already has a sign-in, false if one is still to be made.
  Future<bool> findServer(String url) async {
    var u = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (!u.startsWith('http')) u = 'https://$u';
    final host = Uri.tryParse(u)?.host ?? '';
    if (host.isEmpty) throw ApiError('That address doesn’t look right.');
    if (u.startsWith('http://') && !atHome(host)) {
      throw ApiError('Use an address that starts with https://. Over http, anyone on the way could read your password.');
    }
    final before = server;
    server = u;
    try {
      final r = await call('GET', '/api/signin');
      if (r is! Map || r['ready'] is! bool) throw ApiError('There is no library at that address.');
      await _prefs.setString('server', server);
      needsKey = r['key'] ?? true;
      return r['ready'];
    } on ApiError catch (e) {
      server = before;
      if (e.status == 404 || e.status == 401) throw ApiError('The library at that address needs an update first.');
      rethrow;
    }
  }

  /// Returns null once signed in, or the number to pick on another device.
  Future<({String secret, int number})?> signIn(String username, String password) async {
    final r = await call('POST', '/api/signin', body: {'username': username, 'password': password, 'device': deviceName});
    if (r['token'] == null) return (secret: r['ask'] as String, number: r['number'] as int);
    await _enter(r['token']);
    return null;
  }

  /// Make the sign-in, or start over with the recovery key when the password is lost.
  Future<void> setUp(String key, String username, String password) async {
    final r = await call('POST', '/api/setup', body: {'key': key, 'username': username, 'password': password, 'device': deviceName});
    await _enter(r['token']);
  }

  /// Whether the other device has said yes. Throws if it said no or nobody answered in time.
  Future<bool> checkAnswer(String secret) async {
    try {
      final r = await call('POST', '/api/signin/wait', body: {'ask': secret});
      if (r['token'] == null) return false;
      await _enter(r['token']);
      return true;
    } on ApiError catch (e) {
      if (e.offline) return false; // keep waiting through a dropped connection
      rethrow;
    }
  }

  Future<void> _enter(String newToken) async {
    token = newToken;
    signedOut = '';
    await _key.write(key: 'token', value: token);
    notifyListeners();
    unawaited(sync());
  }

  /// Leave nothing to read on this phone. Work that hasn't been sent is kept for when the person signs in again.
  Future<void> forget(String why) async {
    if (token.isEmpty) return;
    token = '';
    signedOut = why;
    asking = null;
    items = [];
    libraries = [];
    summary = {'log': summary['log']};
    soon = [];
    _epoch = '';
    _rev = 0;
    tab = 0;
    inside = false;
    libraryId = page = query = '';
    resetFilters();
    selectedId = openSeries = null;
    detail = null;
    notifyListeners();
    await _key.delete(key: 'token');
    if (kIsWeb) return;
    await _saving.catchError((_) {});
    final f = await _cacheFile();
    if (await f.exists()) await f.delete();
  }

  Future<void> signOut() async {
    await call('DELETE', '/api/devices/this');
    await forget('');
  }

  /// See whether a new device is waiting for a yes.
  Future<void> checkAsking() async {
    if (!signedIn || preview || locked || asking?['answered'] == true) return;
    if (WidgetsBinding.instance.lifecycleState case AppLifecycleState.paused || AppLifecycleState.hidden) return;
    try {
      final now = (await call('GET', '/api/devices/asking', seconds: 10))?['asking'];
      if (now?['id'] == asking?['id'] || asking?['answered'] == true) return;
      asking = now == null ? null : Map<String, dynamic>.from(now);
      notifyListeners();
    } on ApiError {
      // Asked again in a moment.
    }
  }

  /// The number the new device shows, or null for "it isn't me". True if it was let in.
  Future<bool> answer(int? number) async {
    asking!['answered'] = true; // stays up until the person has read what happened
    return (await call('POST', '/api/devices/asking', body: {'id': asking!['id'], 'number': number}))['let_in'];
  }

  void _away() => _left ??= DateTime.now();

  void _veil() => lock ? go(() => veiled = true) : null;

  void _back() {
    final left = _left;
    _left = null;
    if (veiled || lock) {
      go(() {
        veiled = false;
        locked |= lock && left != null && DateTime.now().difference(left).inSeconds >= 60;
      });
    }
    if (!signedIn) return;
    unawaited(sync());
    unawaited(checkAsking());
  }

  Future<void> setLock(bool on) async {
    lock = on;
    await _prefs.setBool('lock', on);
    notifyListeners();
  }

  /// On the home network or the tailnet, where plain http stays among your own machines.
  static bool atHome(String host) =>
      !host.contains('.') && !host.contains(':') ||
      RegExp(r'\.(local|lan|internal|home\.arpa|ts\.net)$').hasMatch(host) ||
      RegExp(r'^(10|127|192\.168|172\.(1[6-9]|2\d|3[01])|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7]))(\.\d{1,3}){1,3}$').hasMatch(host);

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

  /// The color a cover has where its count sits, so the count can stand out from it.
  final _tints = <String, Future<Color>>{};
  Future<Color> tint(String name) => _tints[name] ??= () async {
    final codec = await ui.instantiateImageCodec(await cover(name), targetWidth: 16);
    final image = (await codec.getNextFrame()).image;
    final px = (await image.toByteData())!.buffer.asUint8List();
    var r = 0, g = 0, b = 0, n = 0;
    for (var y = image.height * 3 ~/ 4; y < image.height; y++) {
      for (var x = 9; x < 16; x++, n++) {
        final at = (y * 16 + x) * 4;
        r += px[at];
        g += px[at + 1];
        b += px[at + 2];
      }
    }
    image.dispose();
    return Color.fromARGB(255, r ~/ n, g ~/ n, b ~/ n);
  }();

  Map<String, String> get headers => {'Authorization': 'Bearer $token'};

  bool _posting = false;
  Future<void> _sendJournal() async {
    if (_posting || !signedIn) return;
    _posting = true;
    try {
      await journal.send((body) => call('POST', '/api/log', body: body));
    } catch (_) {
      await journal.save(); // sent next time
    } finally {
      _posting = false;
    }
  }

  Future<dynamic> call(String method, String path, {Object? body, int seconds = 25}) async {
    final req = http.Request(method, Uri.parse('$server$path'))..headers.addAll({if (token.isNotEmpty) ...headers});
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    // An item's own id says nothing about what went wrong. Trouble sending the log is not logged.
    final about = '$method ${path.split('?').first.replaceAll(RegExp(r'[0-9a-f-]{20,}'), '…')}',
        quiet = path == '/api/log' || path == '/api/devices/asking',
        clock = Stopwatch()..start();
    void lost(String why) {
      if (online && !quiet) journal.note('offline', 'Lost connection', {'during': about, 'why': why, 'ms': clock.elapsedMilliseconds});
      online = false;
    }

    final http.Response r;
    try {
      r = await _http.send(req).then(http.Response.fromStream).timeout(Duration(seconds: seconds));
    } on Exception catch (e) {
      lost('$e');
      throw ApiError('Can’t reach your server. Check that Tailscale is on.', offline: true);
    }
    dynamic data;
    var readable = r.statusCode < 502 || r.statusCode > 504; // what a proxy says while the server is stopped
    try {
      data = r.bodyBytes.isEmpty ? null : jsonDecode(utf8.decode(r.bodyBytes));
      readable |= data is Map && data['detail'] is String; // the server itself, asking to wait
    } on FormatException {
      readable = r.statusCode == 500; // anything else without data is a sign-in page or a proxy, not the library
    }
    if (!readable) lost('Answered ${r.statusCode} without data');
    if (!readable) throw ApiError('Your library isn’t answering at this address right now.', offline: true, status: r.statusCode);
    online = true;
    if (r.statusCode >= 400) {
      final d = data is Map ? (data['detail'] ?? data['error']) : null;
      final e = ApiError(d is String ? d : 'The server could not do that (${r.statusCode}).', status: r.statusCode);
      if (r.statusCode == 401 && token.isNotEmpty && path != '/api/signin') {
        unawaited(forget('This phone was signed out. Sign in again.'));
        throw e;
      }
      if (!quiet && !path.startsWith('/api/signin') && path != '/api/setup') {
        journal.note('refused', '$about: ${e.message}', {'status': r.statusCode, 'ms': clock.elapsedMilliseconds});
      }
      throw e;
    }
    if (clock.elapsedMilliseconds > 5000 && !quiet) journal.note('slow', about, {'ms': clock.elapsedMilliseconds, 'bytes': r.bodyBytes.length});
    return data;
  }

  Future<void> sync() async {
    if (syncing || !signedIn) return;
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
      for (final q in queue.where((q) => q['method'] == 'PATCH')) {
        byId[(q['path'] as String).split('/').last]?.json.addAll(Map<String, dynamic>.from(q['body'])); // still on its way there
      }
      items = byId.values.toList();
      libraries = _parseLibraries(r['libraries']);
      _epoch = r['epoch'];
      _rev = r['rev'];
      summary = await call('GET', '/api/summary');
      error = queue.isEmpty ? '' : 'Your server had a problem with ${queue.length == 1 ? 'a change' : '${queue.length} changes'}. Trying again soon.';
      await _saveCatalog();
    } on ApiError catch (e) {
      error = e.message;
    } finally {
      syncing = false;
      notifyListeners();
    }
    if (online) unawaited(_sendJournal());
    unawaited(planReminders());
  }

  /// One at a time, or two would write the same file.
  Future<void> _saving = Future.value();
  Future<void> _saveCatalog() => _saving = _saving.catchError((_) {}).then((_) => _writeCatalog());

  Future<void> _writeCatalog() async {
    if (kIsWeb || !signedIn) return;
    final f = await _cacheFile();
    final part = File('${f.path}.part'); // written beside, then swapped, so a crash can't damage it
    await part.writeAsString(
      jsonEncode({
        'epoch': _epoch,
        'rev': _rev,
        'summary': summary,
        'soon': soon,
        'libraries': [for (final l in libraries) l.json],
        'items': [for (final i in items) i.json],
      }),
    );
    await part.rename(f.path);
  }

  // Lists -------------------------------------------------------------------

  /// What is on the shelf. A box set stands there as its volumes.
  Iterable<Item> inLibrary(Library l) => items.where((i) => i.libraryId == l.id && !i.isBox);
  int seriesCount(Library l) => {for (final i in inLibrary(l)) family(i.group)}.length;
  List<String> platforms(Library l) =>
      ({
        for (final i in inLibrary(l))
          if (i.platform.isNotEmpty) i.platform,
      }.toList()..sort((a, b) {
        final x = platformOf(a).place, y = platformOf(b).place;
        return x != y ? x - y : a.compareTo(b);
      }));

  String _sortName(Item i) => ordered(i.isCard ? i.title : i.group);

  /// The open library after its filters.
  List<Item> get _through {
    final gaps = {
      if (onlyGaps)
        for (final s in seriesOf(library))
          if (s.missing.isNotEmpty || newer(s).any((l) => l.out)) family(s.name),
    };
    return inLibrary(library)
        .where(
          (i) =>
              (statuses.isEmpty || statuses.contains(i.status)) &&
              (onPlatforms.isEmpty || onPlatforms.contains(i.platform)) &&
              (onLabels.isEmpty || i.labels.any(onLabels.contains)) &&
              (onMedia.isEmpty || i.media.any(onMedia.contains) || i.collector && onMedia.contains('collector')) &&
              (onConditions.isEmpty || onConditions.contains(i.completeness)) &&
              (!onlyGaps || gaps.contains(family(i.group))),
        )
        .toList();
  }

  /// Series with anything the filters let through, each shown whole so its numbers stay true.
  List<Series> get visibleSeries {
    if (filtered.isEmpty) return seriesOf(library);
    final through = {for (final i in _through) i.id};
    return seriesOf(library).where((s) => s.items.any((i) => through.contains(i.id))).toList();
  }

  List<Item> get visible {
    final words = query.toLowerCase().split(' ').where((w) => w.isNotEmpty).toList();
    final out = searching && words.isNotEmpty ? items.where((i) => words.every(i.searchText.contains)).toList() : _through;
    int byTitle(Item a, Item b) {
      final c = _sortName(a).compareTo(_sortName(b));
      return c != 0 ? c : a.place.compareTo(b.place);
    }

    final int Function(Item, Item) compare = switch (sort) {
      'added' => (a, b) {
        final c = b.acquiredOn.compareTo(a.acquiredOn);
        final d = c != 0 ? c : b.createdAt.compareTo(a.createdAt);
        return d != 0 ? d : byTitle(a, b);
      },
      'platform' => (a, b) {
        final c = a.platform.compareTo(b.platform);
        return c != 0 ? c : byTitle(a, b);
      },
      'creator' => (a, b) {
        final c = ordered(a.creators).compareTo(ordered(b.creators));
        return c != 0 ? c : byTitle(a, b);
      },
      _ => byTitle,
    };
    return out..sort(
      sectioned
          ? (a, b) {
              final x = platformOf(a.platform), y = platformOf(b.platform);
              final c = x.place != y.place ? x.place.compareTo(y.place) : a.platform.compareTo(b.platform);
              return c != 0 ? c : compare(a, b);
            }
          : compare,
    );
  }

  bool get sectioned => by == 'platform' && !searching;

  /// Where each platform starts in a list that is grouped by it.
  List<({String name, int from, int count})> sectionsOf(List<Item> list) {
    final starts = [
      for (final (n, i) in list.indexed)
        if (n == 0 || i.platform != list[n - 1].platform) n,
    ];
    return [for (final (k, n) in starts.indexed) (name: list[n].platform, from: n, count: (k + 1 < starts.length ? starts[k + 1] : list.length) - n)];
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

  /// The spelling most of them use.
  static String _usual(List<String> names) {
    final n = <String, int>{};
    for (final s in names) {
      n[s] = (n[s] ?? 0) + 1;
    }
    return n.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }

  List<Series> seriesOf(Library l) {
    if (groupedBy(l) == 'deck') return _sorted(l);
    final map = <String, List<Item>>{};
    for (final i in inLibrary(l)) {
      map.putIfAbsent(family(i.group), () => []).add(i);
    }
    final out = [
      for (final MapEntry(:key, :value) in map.entries)
        Series(_usual([for (final i in value) i.group]), value, never: {for (final n in summary['never']?[l.id]?[key] ?? const []) n as int}),
    ];
    String latest(Series s) => s.items.map((i) => '${i.acquiredOn} ${i.createdAt}').reduce((a, b) => a.compareTo(b) > 0 ? a : b);
    int byName(Series a, Series b) => ordered(a.name).compareTo(ordered(b.name));
    out.sort(switch (sort) {
      'added' => (a, b) => latest(b).compareTo(latest(a)),
      'creator' => (a, b) {
        final c = ordered(a.items.first.creators).compareTo(ordered(b.items.first.creators));
        return c != 0 ? c : byName(a, b);
      },
      _ => byName,
    });
    for (final s in out) {
      s.items.sort((a, b) => a.place.compareTo(b.place));
    }
    return out;
  }

  /// Decks first, then what came in none of them, by set.
  List<Series> _sorted(Library l) {
    final all = byDeck(decksIn(l), inLibrary(l));
    for (final s in all) {
      s.items.sort((a, b) => a.place.compareTo(b.place));
    }
    int rank(Series s) => s.loose ? 1 : 0;
    return all..sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : ordered(a.name).compareTo(ordered(b.name)));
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
    final row = Item(rowOf(full.json));
    final at = items.indexWhere((i) => i.id == full.id);
    at < 0 ? items.add(row) : items[at] = row;
    _owned = null;
    notifyListeners();
    if (full.isBox && !syncing) scheduleMicrotask(sync); // its volumes come with it
  }

  Future<void> edit(String id, Map<String, dynamic> change) async {
    final path = '/api/items/$id';
    // An older change to the same item may still be waiting. Going around it would let the old one win.
    final behind = queue.any((q) => q['path'] == path);
    if (!behind) {
      try {
        return _take(await call('PATCH', path, body: change, seconds: 8));
      } on ApiError catch (e) {
        if (!e.offline) rethrow;
      }
    }
    // Fill in dates here too, so the day is when it happened and not when it was sent.
    final today = isoDate(DateTime.now());
    final now = items.firstWhere((i) => i.id == id).json;
    final full = dated(change, now, today);
    now.addAll(full);
    if (selectedId == id) detail?.json.addAll(full);
    await _enqueue('PATCH', path, full);
    await _saveCatalog();
    if (behind) unawaited(_sendQueue().catchError((_) {}));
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
      if (!kept.contains('\n=')) {
        await file.delete(); // damaged, so get it again
        return _loadCards(game);
      }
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
    if (r.statusCode == 503) throw ApiError('Your server is getting the list of cards. Try again in a few minutes.', status: 503);
    if (r.statusCode == 404) throw ApiError('Your server needs an update to read cards.', status: 404);
    if (r.statusCode != 200 || r.headers['x-version'] == null) {
      throw ApiError('Your library isn’t answering at this address right now.', offline: true);
    }
    final text = '${r.headers['x-version']}\n${utf8.decode(r.bodyBytes)}';
    if (file != null) {
      final part = File('${file.path}.part');
      await part.writeAsString(text, flush: true);
      await part.rename(file.path);
    }
    return text;
  }

  Map<String, int>? _owned; // copies of each printing, and of each finish of it; worked out again when the catalog changes

  /// How many of a printing are in the library, in any finish or just one.
  int have(String printing, [String? finish]) {
    if (_owned == null) {
      _owned = {};
      for (final i in items.where((i) => i.isCard)) {
        for (final k in [i.printing, '${i.printing}|${i.finish}']) {
          _owned![k] = (_owned![k] ?? 0) + i.copyCount;
        }
      }
    }
    return _owned![finish == null ? printing : '$printing|$finish'] ?? 0;
  }

  /// How much of a set is here: cards owned, cards in it, and the ones still missing. Null until the card list is loaded.
  /// Pokémon counts the numbered set, so secret rares are extras and not gaps.
  ({int have, int of, List<Print> missing})? progress(Series s) {
    if (s.loose) return null;
    if (s.deck case final d?) {
      if (s.lacks.isNotEmpty && cards['mtg'] == null) unawaited(cardIndex('mtg').then((_) {}, onError: (_) {}));
      return (have: s.have, of: d.size, missing: [for (final code in s.lacks) ?cards['mtg']?.byCode[code]]);
    }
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

  /// A person changing what the camera picked is the best sign of what it gets wrong.
  void corrected(TrayCard c, String what, String from, String to) {
    if (c.scan.isEmpty || from == to) return;
    journal.note(what == 'Removed' ? 'removed' : 'fixed', '$what: ${c.name}, $from${to.isEmpty ? '' : ' to $to'}', {'scan': c.scan});
  }

  void trayChanged() {
    unawaited(_saveWork());
    notifyListeners();
  }

  /// Add everything in the scan list whose printing is known. Returns what happened, in words.
  Future<String> addTray(String library, DateTime on) async {
    final ready = tray.where((t) => !t.unsure && t.count > 0).toList(), n = ready.fold(0, (n, t) => n + t.count);
    if (ready.isEmpty) return 'Nothing to add';
    final rows = [
      for (final t in ready)
        for (var left = t.count; left > 0; left -= 500) t.toJson()..['count'] = min(left, 500),
    ];
    final stamp = '${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 32)}', mine = <Map<String, dynamic>>[];
    for (var k = 0; k < rows.length; k += 1000) {
      final part = rows.sublist(k, min(k + 1000, rows.length));
      mine.add({
        'method': 'POST',
        'path': '/api/cards/add',
        'body': {
          'id': '$stamp-$k',
          'library': library,
          'on': isoDate(on),
          'cards': [
            for (final t in part.map(TrayCard.from)) {'code': t.full, 'count': t.count, 'condition': t.condition},
          ],
        },
        'tray': part, // what to put back if the server can't take them
      });
    }
    // They leave the list and join the queue in one save, under a name the server takes only once. So a second tap,
    // a lost answer or the app closing now can't add them twice or lose them.
    tray.removeWhere(ready.contains);
    queue.addAll(mine);
    trayNote = '';
    await _saveWork();
    notifyListeners();
    var why = 'will be added when online';
    try {
      await _sendQueue();
    } on ApiError catch (e) {
      if (!e.offline) why = 'will be added later. ${e.message}';
    }
    if (trayNote.isNotEmpty) return trayNote;
    if (_trouble.isNotEmpty) why = 'will be added later. $_trouble';
    if (queue.any(mine.contains)) return 'Saved. ${n == 1 ? '1 card' : '$n cards'} $why';
    unawaited(sync());
    Timer(const Duration(seconds: 20), sync); // the server is still fetching their pictures
    return 'Added ${n == 1 ? '1 card' : '$n cards'}';
  }

  void _giveBack(Iterable<dynamic> cards, String why) {
    final back = [for (final j in cards) TrayCard.from(Map<String, dynamic>.from(j))];
    if (back.isEmpty) return;
    tray.insertAll(0, back);
    final n = back.fold(0, (n, t) => n + t.count);
    journal.note('returned', why, {
      'cards': [for (final t in back.take(50)) '${t.count} ${t.full} ${t.name}'],
    });
    trayNote = '${n == 1 ? '1 card is' : '$n cards are'} back in this list. $why';
  }

  /// Put a list copied from another app into the scan list. Returns the lines that matched no card.
  Future<List<String>> pasteCards(String game, String text) async {
    final index = await cardIndex(game);
    final r = await call('POST', '/api/cards/read', body: {'game': game, 'text': text}, seconds: 60);
    final found = <TrayCard>[], unknown = <String>[];
    for (final j in r['rows'] as List) {
      final p = index.byCode[(j['code'] as String).split(':').take(3).join(':')];
      if (p == null) {
        unknown.add('${j['count']} ${j['title'] ?? j['code']} ${j['number'] ?? ''} (newer than the list on this phone)');
        continue;
      }
      found.add(TrayCard(p, finish: j['finish'], count: j['count'], condition: j['condition'], unsure: j['pick'] != ''));
    }
    tray.insertAll(0, found);
    trayChanged();
    return [...List<String>.from(r['missed']), ...unknown];
  }

  Future<Item> create(Map<String, dynamic> body) async {
    final j = await call('POST', '/api/items', body: body, seconds: 30);
    _take(j);
    return Item(Map<String, dynamic>.from(j));
  }

  Future<void> remove(String id) async {
    await call('DELETE', '/api/items/$id');
    items.removeWhere((i) => i.id == id);
    _owned = null;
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

  /// One form for every barcode, as the server keeps them.
  static String ean(String raw) {
    var c = raw.replaceAll(RegExp('[^0-9]'), '');
    if (c.length == 8 && '01'.contains(c[0])) {
      // UPC-E, the short barcode on small boxes. Its last digits say where the zeros went.
      final d = c.substring(1, 6), x = c[6];
      final long = switch (x) {
        '0' || '1' || '2' => '${d.substring(0, 2)}${x}0000${d.substring(2)}',
        '3' => '${d.substring(0, 3)}00000${d.substring(3)}',
        '4' => '${d.substring(0, 4)}00000${d[4]}',
        _ => '${d}0000$x',
      };
      c = '${c[0]}$long${c[7]}';
    }
    return c.length == 12 ? '0$c' : c;
  }

  /// The last digit of a barcode is a sum of the others, so a slip of the finger shows.
  static bool isBarcode(String raw) {
    if (RegExp(r'^\d{9}[\dXx]$').hasMatch(raw.replaceAll(RegExp('[ -]'), ''))) return true; // an old ISBN, checked by the server
    final c = ean(raw);
    if (c.length != 13) return false;
    var sum = 0;
    for (var i = 0; i < 13; i++) {
      sum += int.parse(c[i]) * (i.isOdd ? 3 : 1);
    }
    return sum % 10 == 0;
  }

  Item? owned(String code) => items.where((i) => i.barcodes.contains(ean(code))).firstOrNull;

  Future<ScanResult> scan(String code, {String library = '', required DateTime on, bool add = true, bool ask = true}) async {
    final mine = owned(code);
    if (mine != null) return ScanResult(code, 'owned', item: mine);
    if (!isBarcode(code)) return ScanResult(code, 'not_a_product');
    final body = {'code': code, 'library': library, 'on': isoDate(on), 'add': add, 'ask': ask, 'english': defaults['english']};
    try {
      final r = await call('POST', '/api/scan', body: body, seconds: 25);
      if (r['item'] != null) _take(r['item']);
      if (r['result'] == 'review' || r['result'] == 'not_found' || r['result'] == 'not_a_product') {
        journal.note('not_found', '$code (${r['result']})', {'library': library, 'adding': add});
      }
      return ScanResult.of(code, r, adding: add);
    } on ApiError catch (e) {
      if (!e.offline) rethrow;
      if (!add) return ScanResult(code, 'found'); // not in the copy on this phone
      await _enqueue('POST', '/api/scan', body);
      return ScanResult(code, 'queued');
    }
  }

  /// Put a line in the scan list, or in place of an older one.
  void scanned(ScanResult r, {ScanResult? instead}) {
    final at = instead == null ? -1 : scans.indexOf(instead);
    at < 0 ? scans.insert(0, r) : scans[at] = r;
    unawaited(_saveWork());
    notifyListeners();
  }

  /// Clears what is done. Lines that still need an answer stay until they are all that is left.
  void clearScans() {
    scans = scans.every((r) => r.open)
        ? []
        : [
            for (final r in scans)
              if (r.open) r,
          ];
    unawaited(_saveWork());
    notifyListeners();
  }

  static Map<String, dynamic> _details(Map<String, dynamic> f) => {
    for (final k in const [
      'title',
      'subtitle',
      'series',
      'volume',
      'creators',
      'publisher',
      'released',
      'pages',
      'description',
      'cover_url',
      'library_id',
      'isbn',
    ])
      if (f[k] != null) k: f[k],
  };
  Future<Item> addFound(Map<String, dynamic> f, {required String code, required DateTime on}) =>
      create({..._details(f), 'code': code, 'acquired_on': isoDate(on)});

  Future<void> setCover(String id, Map<String, dynamic> choice) async => _take(await call('POST', '/api/items/$id/cover', body: choice, seconds: 40));

  /// It is really this one. Copies, dates, notes and its barcode stay.
  Future<Item> rematch(String id, Map<String, dynamic> f) async {
    final j = await call('POST', '/api/items/$id/match', body: _details(f), seconds: 30);
    _take(j);
    return Item(Map<String, dynamic>.from(j));
  }

  /// This barcode is on this item: it takes the place of a wrong one, or of an item saved without a title.
  Future<ScanResult> link(String code, String id) async {
    _take(await call('POST', '/api/items/$id/barcodes', body: {'code': code}, seconds: 20));
    items.removeWhere((i) => i.id != id && i.needsReview && i.barcodes.contains(ean(code)));
    _owned = null;
    notifyListeners();
    return ScanResult(code, 'linked', item: items.firstWhere((i) => i.id == id));
  }

  /// The queue and the scan list are saved as one, so a card is always in exactly one of them.
  Future<void> _saveWork() async {
    if (!preview) {
      await (await SharedPreferences.getInstance()).setString(
        'work',
        jsonEncode({
          'queue': queue,
          'tray': tray,
          'asks': [
            for (final r in scans)
              if (r.open) r,
          ],
        }),
      );
    }
  }

  Future<void> _enqueue(String method, String path, Map<String, dynamic> body) async {
    // The same barcode scanned twice with no signal is one item, as it is with a signal.
    if (method != 'POST' || !queue.any((q) => q['path'] == path && q['body']['code'] == body['code'])) {
      queue.add({'method': method, 'path': path, 'body': body});
    }
    await _saveWork();
    notifyListeners();
  }

  Future<void>? _sending;
  String _trouble = ''; // what the server said about the last thing it could not do yet
  Future<void> _sendQueue() => _sending ??= _drain().whenComplete(() => _sending = null);

  /// Changes to one item go in the order they were made. One the server has trouble with waits, and lets the others pass.
  Future<void> _drain() async {
    final held = <String>{};
    _trouble = '';
    for (var i = 0; i < queue.length;) {
      final q = queue[i], isEdit = q['method'] == 'PATCH';
      if (isEdit && held.contains(q['path'])) {
        i++;
        continue;
      }
      try {
        final r = await call(q['method'], q['path'], body: Map<String, dynamic>.from(q['body']), seconds: q['tray'] == null ? 25 : 60);
        final unknown = r is Map ? r['unknown'] ?? const [] : const [];
        if (q['path'] == '/api/scan' && r is Map && r['result'] != null) {
          if (r['item'] != null && r['result'] != 'twin') _take(r['item']);
          // "Owned" means an earlier try got through, since the phone knows what was here before.
          final now = ScanResult.of(q['body']['code'], {...r, if (r['result'] == 'owned') 'result': 'added'});
          final row = scans.where((s) => s.result == 'queued' && s.code == now.code).firstOrNull;
          if (row != null || now.open) scanned(now, instead: row);
        }
        if (q['tray'] case final List cards) {
          _giveBack(cards.where((c) => unknown.contains(TrayCard.from(c).full)), 'Your server doesn’t have them in its card list yet.');
        }
      } on ApiError catch (e) {
        if (e.offline || e.status == 401) rethrow;
        if (e.status >= 500) {
          _trouble = e.message;
          if (isEdit) held.add(q['path']);
          i++;
          continue;
        }
        // Refused for good. An edit of something deleted elsewhere has nothing left to change, but cards must not vanish.
        if (q['tray'] case final List cards) _giveBack(cards, e.message);
      }
      queue.remove(q);
      await _saveWork();
      notifyListeners();
    }
  }
}
