/// Catalog types and labels shared by every screen.
library;

import 'reader.dart';

/// What a scan can be recognised as. Each library chooses which of these it collects.
const kindNames = {
  'manga': 'Manga',
  'light_novel': 'Light novels',
  'art_book': 'Art, lore and guide books',
  'book': 'Other books',
  'game': 'Video games',
  'mtg': 'Magic: The Gathering',
  'pokemon': 'Pokémon cards',
  'console': 'Consoles',
  'accessory': 'Accessories',
};
const formatNames = {'print': 'Books', 'game': 'Games', 'card': 'Trading cards', 'hardware': 'Consoles and gear'};
const formatKinds = {
  'print': ['manga', 'light_novel', 'art_book', 'book'],
  'game': ['game'],
  'card': ['mtg', 'pokemon'],
  'hardware': ['console', 'accessory'],
};
const viewNames = {'series': 'Series', 'list': 'List', 'covers': 'Covers'};

/// Consoles and card sets lie down, where covers stand up.
const wideRatio = .75;

/// One of the person's own shelves: named, ordered and set up in Settings.
class Library {
  Library(this.json);
  final Map<String, dynamic> json;
  String get id => json['id'];
  String get name => json['name'];
  String get format => json['format'];
  String get icon => json['icon'] ?? '';
  String get view => json['view'];
  List<String> get sorts => List<String>.from(json['sorts']);
  bool get isPrint => format == 'print';
  bool get isHardware => format == 'hardware';
  bool get isCard => format == 'card';

  /// How a card code starts: which game this library collects.
  String get game => sorts.contains('pokemon') && !sorts.contains('mtg') ? 'pkm' : 'mtg';
  String get noun => isCard ? 'card' : 'volume';
  String get seriesName => isCard ? 'Sets' : 'Series';
  Map<String, String> get conditions => isCard
      ? cardConditions
      : {for (final MapEntry(:key, :value) in completenessNames.entries) key: isHardware ? value.replaceAll('game', 'console') : value};
  double get coverRatio => switch (format) {
    'print' => 1.48,
    'game' => 1.3,
    'card' => 1.396,
    _ => wideRatio,
  };
  String status(String status) => switch ((isPrint, status)) {
    (true, 'unread') => 'Not read',
    (true, 'in_progress') => 'Reading',
    (true, 'done') => 'Read',
    (false, 'unread') => 'Not played',
    (false, 'in_progress') => 'Playing',
    (false, 'done') => 'Beaten',
    (_, 'paused') => 'Paused',
    _ => 'Dropped',
  };
}

/// How much of it there is, from the most to the least.
const completenessNames = {
  'sealed': 'Sealed',
  'complete': 'Box, game and booklets',
  'no_manual': 'Box and game',
  'no_box': 'Game and booklets',
  'loose': 'Just the game',
  '': 'Not set',
};
const completenessShort = {'sealed': 'New', 'complete': 'CIB', 'no_manual': 'Box', 'no_box': 'No box', 'loose': 'Loose'};

/// What the game comes on. Nothing said means a disc or cartridge, since that is what gets scanned.
const mediaNames = {'physical': 'Physical', 'key_card': 'Game-key card', 'digital': 'Digital'};
const mediaShort = {'physical': 'PHY', 'key_card': 'KEY', 'digital': 'DIGI'};

/// The ways something leaves a collection.
const leftNames = {'sold': 'Sold', 'traded': 'Traded', 'given': 'Given away', 'lost': 'Lost'};

const cardConditions = {
  '': 'Not set',
  'mint': 'Mint',
  'near_mint': 'Near mint',
  'light': 'Lightly played',
  'moderate': 'Moderately played',
  'heavy': 'Heavily played',
  'damaged': 'Damaged',
  'graded': 'Graded',
};
const finishNames = {
  'mtg': {'': 'Regular', 'foil': 'Foil', 'etched': 'Etched foil'},
  'pkm': {'': 'Regular', 'holo': 'Holo', 'reverse': 'Reverse holo'},
};

/// A card read, found or pasted, waiting in the scan list. It is saved on the phone until it is added.
class TrayCard {
  TrayCard(Print p, {this.finish = '', this.count = 1, this.condition = '', this.unsure = false, this.scan = '', List<Print> choices = const []})
    : choices = [for (final c in choices) c.code] {
    use(p);
    if (finish.isEmpty) finish = p.usual;
  }
  TrayCard.from(Map<String, dynamic> j)
    : code = j['code'],
      name = j['name'],
      label = j['label'],
      set = j['set'],
      finish = j['finish'],
      condition = j['condition'],
      count = j['count'],
      unsure = j['unsure'] ?? false,
      scan = j['scan'] ?? '',
      choices = List<String>.from(j['choices']);

  late String code, name, label, set;
  String finish, condition;
  int count;
  bool unsure; // still needs a look: it is not added until its printing is picked
  String scan; // the note of what the camera read, when a problem log is kept
  List<String> choices; // what it could be, likeliest first

  String get game => code.substring(0, 3);
  String get full => finish.isEmpty ? code : '$code:$finish';
  void use(Print p) {
    code = p.code;
    name = p.name;
    label = p.label;
    set = p.set.name;
  }

  Map<String, dynamic> toJson() => {
    'code': code,
    'name': name,
    'label': label,
    'set': set,
    'finish': finish,
    'condition': condition,
    'count': count,
    'unsure': unsure,
    if (scan.isNotEmpty) 'scan': scan,
    'choices': choices, //
  };
}

/// A card has no barcode, so its game, set, number and finish stand in for one. The server writes it the same way.
String cardCode(String game, String set, String number, String finish) =>
    [game, set, number.trim().toLowerCase().split('/').first.replaceFirst(RegExp('^0+(?=.)'), ''), if (finish.isNotEmpty) finish].join(':');

const duplicateNames = {'': 'Not decided', 'wanted': 'On purpose', 'accident': 'By accident', 'no': 'Not a duplicate'};

final _marks = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
const _accents = {
  'à': 'a',
  'á': 'a',
  'â': 'a',
  'ä': 'a',
  'å': 'a',
  'æ': 'ae',
  'ç': 'c',
  'è': 'e',
  'é': 'e',
  'ê': 'e',
  'ë': 'e',
  'ì': 'i',
  'í': 'i',
  'î': 'i',
  'ï': 'i',
  'ñ': 'n',
  'ò': 'o',
  'ó': 'o',
  'ô': 'o',
  'ö': 'o',
  'ø': 'o',
  'ō': 'o',
  'ù': 'u',
  'ú': 'u',
  'û': 'u',
  'ü': 'u',
  'ū': 'u',
  'ß': 'ss',
};

/// Where a name goes in a list: numbers first, then letters whatever their accents, then everything else.
String ordered(String name) {
  final s = name.trim().toLowerCase().replaceAllMapped(RegExp('[à-ÿōū]'), (m) => _accents[m[0]] ?? m[0]!);
  return s.isEmpty
      ? '2'
      : '${RegExp('[0-9]').hasMatch(s[0])
            ? 0
            : RegExp('[a-z]').hasMatch(s[0])
            ? 1
            : 2}$s';
}

/// The letter a name is under, '#' for numbers and '&' for the rest.
String initial(String name) => switch (ordered(name)) {
  final o when o[0] == '0' => '#',
  final o when o[0] == '1' => o[1].toUpperCase(),
  _ => '&',
};

String plain(String s) => s.toLowerCase().replaceAll('&', 'and').replaceAll(_marks, '');

/// What a series is called once the differences between sources are set aside: punctuation, "The", a format such
/// as (Manga), and the original title written beside the English one. The server has the same rule in db.py.
String family(String series) => _families[series] ??= _family(series); // worked out once for each name
final _families = <String, String>{};
String _family(String series) {
  var s = series.toLowerCase().replaceAll('×', ' x ').trim();
  final both = RegExp(r'^(.+?)(?: / |\s*\[)(.+?)\]?$').firstMatch(s);
  if (both != null && RegExp(r'[\u3040-\u9fff\uac00-\ud7af]').hasMatch(both[1]!) && RegExp('[a-z]').hasMatch(both[2]!)) s = both[2]!;
  s = s
      .replaceAll(RegExp(r'^the\s+|,\s*the$'), '')
      .replaceFirst(RegExp(r'\s*\((?:the )?(?:manga|manhwa|manhua|comics?|novels?|light novels?)\)$|[\s:]+(?:manga|light novels?)$'), '');
  final p = plain(s);
  return p.isEmpty ? plain(series) : p;
}

String volumeText(double v) => v == v.roundToDouble() ? '${v.toInt()}' : '$v';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String prettyDate(String? iso) {
  final d = DateTime.tryParse(iso ?? '');
  return d == null ? (iso ?? '') : '${_months[d.month - 1]} ${d.day}, ${d.year}';
}

String isoDate(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class Item {
  Item(this.json);
  final Map<String, dynamic> json;

  String _s(String k) => (json[k] ?? '').toString();
  String get id => _s('id');
  String get libraryId => _s('library_id');
  String get title => _s('title');
  String get subtitle => _s('subtitle');
  String get series => _s('series');
  String get creators => _s('creators');
  String get publisher => _s('publisher');
  String get platform => _s('platform');
  String get released => _s('released');
  String get cover => _s('cover');
  String get front => _s('front'); // of a game's own box, where its cover is the poster
  String get status => _s('status');
  String get description => _s('description');
  String get notes => _s('notes');
  String get completeness => _s('completeness');

  /// What its copies come on, each kind once. A game on a disc and as a download has both.
  List<String> get media => [
    for (final k in mediaNames.keys)
      if ((_s('media').isEmpty ? 'physical' : _s('media')).split(',').map((m) => m.isEmpty ? 'physical' : m).contains(k)) k,
  ];
  bool get collector => json['collector'] == 1 || json['collector'] == true;
  String get acquiredOn => _s('acquired_on');
  String get createdAt => _s('created_at');
  double? get volume => (json['volume'] as num?)?.toDouble();
  int? get pages => json['pages'] as int?;
  int? get rating => json['rating'] as int?;
  bool get needsReview => json['needs_review'] == 1;
  List<String> get barcodes =>
      json['barcodes'] is List ? List<String>.from(json['barcodes']) : _s('barcodes').split(' ').where((s) => s.isNotEmpty).toList();
  List<Map<String, dynamic>> get copies => json['copies'] is List ? List<Map<String, dynamic>>.from(json['copies']) : const [];
  int get copyCount => json['copies'] is List ? copies.length : (json['copies'] as int? ?? 1);

  /// The person's own labels, such as signed or for sale.
  List<String> get labels => _s('labels').split(', ').where((t) => t.isNotEmpty).toList();
  List<String> get places => _s('places').split(',').where((t) => t.isNotEmpty).toList();

  /// A box set has one barcode and [holds] its volumes, as 1-5. Each volume is an item too, and knows its [box].
  String get box => _s('box');
  String get holds => _s('holds').replaceAll('-', '–');
  bool get isBox => holds.isNotEmpty;
  bool get inBox => box.isNotEmpty;

  String get number => _s('number');
  String get finish => _s('finish');
  String get rarity {
    final r = _s('tags');
    return r.isEmpty ? '' : r[0].toUpperCase() + r.substring(1);
  }

  /// The printing this is, such as mtg:fin:100, whatever its finish.
  String get printing => barcodes.firstWhere((c) => c.contains(':'), orElse: () => '').split(':').take(3).join(':');
  String get finishName => finishNames.values.map((f) => f[finish]).nonNulls.first;
  bool get isCard => number.isNotEmpty;

  /// Where it sits in its series or set.
  double get place => volume ?? double.tryParse(RegExp(r'\d+').firstMatch(number.split(' ').last)?[0] ?? '') ?? 0;
  String get duplicate => _s('duplicate');

  /// The same for two entries that amount to the same thing, whatever the punctuation.
  String get sameAs => '$libraryId|${volume == null ? plain(title) : family(group)}|$volume|$platform';
  String get group => series.isEmpty ? title : series;
  String get heading => volume != null && series.isNotEmpty ? '$series, Vol. ${volumeText(volume!)}' : title;
  String get searchText =>
      '$title $subtitle $series $creators $platform $number $finish $publisher ${_s('tags')} ${_s('labels')} ${_s('places')} ${_s('barcodes')}'
          .toLowerCase();
}

/// An item as it is in a list: its copies counted, its barcodes in one line.
Map<String, dynamic> rowOf(Map<String, dynamic> full) {
  final i = Item(full), copies = i.copies;
  return {
    ...full,
    'copies': copies.length,
    'barcodes': i.barcodes.join(' '),
    'acquired_on': copies.lastOrNull?['acquired_on'] ?? '',
    'completeness': copies.firstOrNull?['completeness'] ?? '',
    'media': {for (final c in copies) '${c['media'] ?? ''}'}.join(','),
    'collector': copies.any((c) => c['collector'] == 1 || c['collector'] == true) ? 1 : 0,
    'places': {for (final c in copies) '${c['location'] ?? ''}'}.where((p) => p.isNotEmpty).join(','),
  };
}

/// A change of status comes with the day it happened.
Map<String, dynamic> dated(Map<String, dynamic> change, Map<String, dynamic> now, String today) => {
  if (change['status'] == 'in_progress' && now['started_on'] == null) 'started_on': today,
  if (change['status'] == 'done' && now['status'] != 'done') 'finished_on': today,
  ...change,
};

/// A deck sold ready to play, and what is in the box.
class Deck {
  Deck(Map<String, dynamic> j)
    : file = j['file'],
      libraryId = j['library_id'],
      name = j['name'],
      about = j['about'] ?? '',
      credit = j['credit'] ?? '',
      cover = j['cover'] ?? '',
      cards = [for (final [code, name, n] in j['cards'] as List) (code: code as String, name: name as String, count: n as int)];
  final String file, libraryId, name, about, credit, cover; // credit: who made the art on its cover
  final List<({String code, String name, int count})> cards;
  int get size => cards.fold(0, (n, c) => n + c.count);
}

/// Sort cards into the decks they came in. The exact printing goes first, then another printing of the same card, since basic lands
/// and showcase versions get mixed up. A card is in as many decks as there are copies of it. What is left over is grouped by set.
List<Series> byDeck(List<Deck> decks, Iterable<Item> items) {
  final left = {for (final i in items) i.id: i.copyCount}, printed = <String, List<Item>>{}, named = <String, List<Item>>{};
  for (final i in items) {
    printed.putIfAbsent(i.printing, () => []).add(i);
    named.putIfAbsent(plain(i.title), () => []).add(i);
  }
  final inside = [for (final _ in decks) <Item>{}],
      need = [
        for (final d in decks) [for (final c in d.cards) c.count],
      ];
  for (final exact in [true, false]) {
    for (final (k, d) in decks.indexed) {
      for (final (n, c) in d.cards.indexed) {
        for (final i in (exact ? printed[c.code] : named[plain(c.name)]) ?? const <Item>[]) {
          final take = need[k][n] < left[i.id]! ? need[k][n] : left[i.id]!;
          if (take == 0) continue;
          need[k][n] -= take;
          left[i.id] = left[i.id]! - take;
          inside[k].add(i);
        }
      }
    }
  }
  final sets = <String, List<Item>>{};
  for (final i in items) {
    if (left[i.id]! > 0) sets.putIfAbsent(i.group, () => []).add(i);
  }
  return [
    for (final (k, d) in decks.indexed)
      Series(
        d.name,
        [...inside[k]],
        deck: d,
        have: d.size - need[k].fold(0, (a, b) => a + b),
        lacks: [
          for (final (n, c) in d.cards.indexed)
            if (need[k][n] > 0) c.code,
        ],
      ),
    for (final MapEntry(:key, :value) in sets.entries) Series(key, value, loose: true),
  ];
}

class Series {
  Series(this.name, this.items, {this.deck, this.have = 0, this.lacks = const [], this.loose = false, this.never = const {}});
  final String name;
  final List<Item> items;
  final Deck? deck; // a deck bought ready to play, how many of its cards are here, and the printings that aren't
  final int have;
  final List<String> lacks;
  final bool loose; // cards of a set that came in none of the decks
  final Set<int> never; // numbers that no book has, as the person said
  int get read => items.where((i) => i.status == 'done').length;

  /// The one whose cover stands for all: the first that has one.
  Item get face => items.firstWhere((i) => i.cover.isNotEmpty, orElse: () => items.first);
  List<int> get missing {
    final have = {
      for (final i in items)
        if (i.volume != null) i.volume!.floor(),
    };
    if (have.isEmpty) return const [];
    final top = have.reduce((a, b) => a > b ? a : b);
    return [
      for (var n = 1; n < top; n++)
        if (!have.contains(n) && !never.contains(n)) n,
    ];
  }
}

/// A volume that came out, or is announced, after the last one owned.
class Later {
  Later(Map<String, dynamic> j)
    : volume = (j['volume'] as num).toInt(),
      released = j['released'] ?? '',
      title = j['title'] ?? '',
      human = j['human'] ?? '',
      cover = j['cover'] ?? '';
  final int volume; // none for a game
  final String human; // such as 'Q1 2027', for what the date can't say
  final String released, title; // the date may be only a year and month
  final String cover; // its own, once there is one

  /// Out already. The server leaves the date out when nobody gives one. With no day given, it counts from the end of that month.
  bool get out {
    if (released.isEmpty) return true;
    final p = [for (final s in released.split('-')) int.tryParse(s) ?? 1];
    final now = DateTime.now();
    final day = switch (p) {
      [final y, final m, final d, ...] => DateTime(y, m, d),
      [final y, final m] => DateTime(y, m + 1, 0),
      [final y] => DateTime(y, 12, 31),
      _ => now,
    };
    return !day.isAfter(now);
  }

  /// The day, when it is known to the day.
  DateTime? get day => RegExp(r'^\d{4}-\d\d-\d\d$').hasMatch(released) ? DateTime.tryParse(released) : null;

  String get when => switch (released.split('-')) {
    _ when human.isNotEmpty => human,
    [final y, final m] => '${_months[(int.tryParse(m) ?? 1) - 1]} $y',
    _ => prettyDate(released),
  };
}

String volumeName(String name, int volume) => volume > 0 ? '$name, Vol. $volume' : name;

/// Something to come, or out lately and not here: a volume of a series here ([mine]), another book, or a game for one console.
class Release {
  Release(this.library, this.name, this.later, this.state, {this.mine = false, Map<String, dynamic> from = const {}})
    : platform = from['platform'] ?? '',
      media = from['media'] ?? '',
      cover = from['cover'] ?? later.cover,
      url = from['url'] ?? '',
      source = from['source'] ?? '',
      hint = from['hint'] ?? '',
      publisher = from['publisher'] ?? '';
  final Library library;
  final String name, state, platform, media, cover, url, source, hint, publisher;
  final Later later;
  final bool mine;

  /// What a game comes on, as far as anyone has said.
  String get kind => switch (media) {
    'physical' => platform == 'Nintendo Switch 2' ? 'Full game card' : 'Boxed',
    'key_card' => 'Game-key card',
    'digital' => 'Code in a box',
    'box' => hint.isNotEmpty ? hint : 'Boxed, card type not known yet',
    _ => hint.isNotEmpty ? hint : 'No box announced',
  };
}

/// Which games of a console to follow, the strictest first. Only Switch 2 has cards without the game on them.
Map<String, String> gameKinds(String platform) => switch (platform) {
  'PC' => const {'all': 'The most awaited'},
  'Nintendo Switch 2' => const {'full': 'Full game cards only', 'boxed': 'Key cards too', 'all': 'Downloads too'},
  _ => const {'boxed': 'Boxed only', 'all': 'Downloads too'},
};
const followable = ['Nintendo Switch 2', 'Nintendo Switch', 'PlayStation 5', 'PlayStation 4', 'Xbox Series X|S', 'PC'];

/// Where volumes are bought. The name of the book goes in place of %s.
/// Plain searches, without anything in them that would earn someone money.
const stores = {
  'amazon': (name: 'Amazon', search: 'https://www.amazon.com/s?k=%s&i=stripbooks', games: 'https://www.amazon.com/s?k=%s&i=videogames'),
  'bn': (name: 'Barnes & Noble', search: 'https://www.barnesandnoble.com/search?q=%s', games: ''),
};

/// What to search a store for. A novel and its manga share a name, so it says which.
String shopFor(Library l, String series, int volume, {String platform = ''}) {
  if (platform.isNotEmpty) return '$series $platform';
  final name = series.replaceAll(RegExp(r'\s*\((?:light novel|novel|manga|comic|manhwa)\)', caseSensitive: false), '').trim();
  final kind = l.sorts.contains('light_novel') ? ' light novel' : (l.sorts.contains('manga') ? ' manga' : '');
  return '$name${volume > 0 ? ' Vol $volume' : ''}$kind';
}

/// "3, 5-7" reads better than a long list of numbers.
String ranges(List<int> ns) {
  final out = <String>[];
  for (var i = 0; i < ns.length; i++) {
    var j = i;
    while (j + 1 < ns.length && ns[j + 1] == ns[j] + 1) {
      j++;
    }
    out.add(i == j ? '${ns[i]}' : '${ns[i]}–${ns[j]}');
    i = j;
  }
  return out.join(', ');
}
