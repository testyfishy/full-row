import 'dart:convert';
import 'dart:math';

/// One printing of a card.
class Print {
  Print(this.set, this.number, this.name, this.alias, this.finishes);
  final CardSet set;
  final String number, name, alias;
  final String finishes; // n regular, f foil, e etched. Empty when the source doesn't say

  late final code = '${set.game}:${set.id}:${number.toLowerCase().replaceFirst(RegExp('^0+(?=.)'), '')}';
  int get digits => int.tryParse(RegExp(r'\d+').firstMatch(number)?[0] ?? '') ?? -1;
  String get label => set.game == 'mtg'
      ? '${set.id.toUpperCase()} $number'
      : set.size > 0
      ? '$number/${set.size}'
      : number;

  /// Some cards were only ever made in foil.
  String get usual => switch (finishes) {
    'f' || 'fe' => 'foil',
    'e' => 'etched',
    _ => '',
  };
}

class CardSet {
  CardSet(this.game, this.id, this.name, this.printed, this.year, this.size);
  final String game, id, name, printed; // printed: the short code on the card itself
  final int year, size;
}

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'æ': 'ae', 'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', //
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o', 'ø': 'o', 'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
};
final _notWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// Names compared without case, accents, spaces or punctuation, which cameras often miss.
String nameKey(String s) {
  final t = s.toLowerCase().replaceAll('&', 'and');
  return t.split('').map((c) => _accents[c] ?? c).join().replaceAll(_notWord, '');
}

/// Every card of one game, kept on the phone.
class CardIndex {
  CardIndex(this.game, String text) {
    late CardSet set;
    for (final line in const LineSplitter().convert(text)) {
      final f = line.split('\t');
      String at(int i) => i < f.length ? f[i] : '';
      if (line.startsWith('=')) {
        set = CardSet(game, at(0).substring(1), at(1), at(2).toUpperCase(), int.tryParse(at(3)) ?? 0, int.tryParse(at(4)) ?? 0);
        sets[set.id] = set;
        if (set.printed.length > 1) (byPrinted[set.printed] ??= []).add(set);
        continue;
      }
      final p = Print(set, at(0), at(1), at(2), at(3));
      byCode[p.code] = p;
      (inSet[set.id] ??= []).add(p);
      for (final n in {...p.name.split(' // '), ...p.alias.split(' // ')}) {
        final k = nameKey(n);
        if (k.isEmpty) continue;
        final same = byName[k] ??= [];
        if (same.isEmpty) (_byLength[k.length] ??= []).add(k);
        if (!same.contains(p)) same.add(p);
      }
    }
  }

  final String game;
  final sets = <String, CardSet>{};
  final byPrinted = <String, List<CardSet>>{};
  final byCode = <String, Print>{};
  final inSet = <String, List<Print>>{};
  final byName = <String, List<Print>>{}; // newest first
  final _byLength = <int, List<String>>{};
  final _close = <String, String?>{};

  /// Every card printed as "12/224", whichever sets are that size.
  List<Print> numbered(int n, int of) => [
    for (final s in sets.values)
      if (s.size == of) ?byCode['$game:${s.id}:$n'],
  ];

  static final _level = RegExp(r'\s?L?v\.\s?\d+$', caseSensitive: false), _points = RegExp(r'(hp)?\d+(hp)?$');
  static const _labels = {'energy', 'trainer', 'supporter', 'item', 'stadium', 'pokemon', 'basic', 'tool'};

  /// The card name a line of text holds, allowing a few misread letters when [loose].
  String? name(String text, {bool loose = false}) {
    final pokemon = game == 'pkm';
    final key = nameKey(pokemon ? text.replaceFirst(_level, '') : text);
    if (key.length < 2 || pokemon && _labels.contains(key)) return null;
    if (byName.containsKey(key)) return key;
    if (pokemon) {
      final bare = key.replaceFirst(_points, '');
      if (bare.length > 3 && byName.containsKey(bare)) return bare;
    }
    if (!loose) return null;
    if (key.length >= 5) {
      if (_close.putIfAbsent(key, () => _closest(key)) case final k?) return k;
    }
    // Mana symbols, hit points and stage marks get read as stray letters at either end.
    final words = text.trim().split(RegExp(r'\s+'));
    bool stray(String w) => w.length < 3 || w.contains(RegExp(r'\d')) || const {'basic', 'stage'}.contains(w.toLowerCase());
    while (words.length > 1 && (stray(words.first) || stray(words.last))) {
      words.removeAt(stray(words.last) ? words.length - 1 : 0);
      final k = nameKey(words.join(' '));
      if (k.length >= 4 && byName.containsKey(k)) return k;
    }
    return null;
  }

  String? _closest(String key) {
    if (_close.length > 500) _close.clear();
    final most = key.length < 9
        ? 1
        : key.length < 17
        ? 2
        : 3;
    String? best;
    var least = most + 1, ties = 0;
    for (var n = key.length - most; n <= key.length + most; n++) {
      for (final k in _byLength[n] ?? const <String>[]) {
        final d = _distance(key, k, least);
        if (d < least) (best, least, ties) = (k, d, 0);
        if (d == least && k != best) ties++;
      }
    }
    return ties > 0 ? null : best; // two names equally close means it could be either
  }

  /// Letters that differ, giving up once there are more than [limit].
  static int _distance(String a, String b, int limit) {
    var row = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final next = List<int>.filled(b.length + 1, i);
      var low = i;
      for (var j = 1; j <= b.length; j++) {
        next[j] = min(min(row[j], next[j - 1]) + 1, row[j - 1] + (a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1));
        low = min(low, next[j]);
      }
      if (low > limit) return low;
      row = next;
    }
    return row.last;
  }
}

/// A line of text and where it sits, as shares of the picture.
typedef Line = ({String text, double top, double height});

/// What the reader made of a card. [options] holds every printing it could be when it isn't [sure].
class CardRead {
  CardRead(this.options, {required this.sure, this.finish = ''});
  final List<Print> options;
  final bool sure;
  final String finish;
  Print get card => options.first;
}

/// Watches the camera's text and says when it knows the card. The name picks the card; the set and number at
/// the bottom pick the printing. When those can't be read it hands back the choices and never guesses quietly.
class CardReader {
  CardReader(this.index);
  final CardIndex index;
  String only = ''; // when a whole stack is from one set

  static const patience = Duration(milliseconds: 2200);
  static const lifted = Duration(milliseconds: 500);

  final _names = <String, int>{},
      _pairs = <String, int>{},
      _sets = <String, int>{},
      _numbers = <int, int>{},
      _ofs = <(int, int), int>{},
      _hints = <int, int>{},
      _tags = <String, int>{},
      _years = <int, int>{};
  int _frames = 0, _stars = 0, _dots = 0, _strangers = 0;
  DateTime _since = DateTime(0), _lastSeen = DateTime(0);
  CardRead? _done;

  /// The name being worked out, to show while the printing is still unread.
  String get working => _done != null || _names.isEmpty ? '' : index.byName[_top(_names)]!.first.name;

  /// How long this card has been in view, and how many times it was read.
  int took(DateTime now) => now.difference(_since).inMilliseconds;
  int get frames => _frames;

  /// Text has been in view a while and no card came of it.
  bool stuck(DateTime now) => _done == null && _names.isEmpty && _frames > 5 && now.difference(_since).inSeconds >= 4;

  void reset() {
    for (final m in [_names, _hints, _pairs, _sets, _numbers, _ofs, _tags, _years]) {
      m.clear();
    }
    _frames = _stars = _dots = _strangers = 0;
    _done = null;
  }

  static K _top<K>(Map<K, int> votes) {
    var best = votes.keys.first;
    for (final e in votes.entries) {
      if (e.value > votes[best]!) best = e.key;
    }
    return best;
  }

  CardRead? see(List<Line> seen, DateTime now) {
    // Measure from the first line of text to the last, so it doesn't matter how much of the view the card fills.
    final first = seen.fold(1.0, (t, l) => min(t, l.top)), last = seen.fold(0.0, (t, l) => max(t, l.top));
    final span = max(last - first, .01);
    double at(Line l) => (l.top - first) / span;
    // One card in a pile is often upside down. The artist and copyright lines give it away.
    final foot = seen.where((l) => l.text.contains(_footer)).toList();
    final flipped = foot.length > 1 && foot.fold(0.0, (t, l) => t + at(l)) / foot.length < .4;
    final lines = [for (final l in seen) (text: l.text, top: flipped ? 1 - at(l) : at(l), height: l.height)]..sort((a, b) => a.top.compareTo(b.top));
    final name = _name(lines);
    if (_done case final done?) {
      // Wait until this card is gone before reading another, so holding still never adds it twice.
      final same = name == null ? _names.isEmpty && lines.length > 3 : done.options.any((p) => index.byName[name]!.contains(p));
      if (same) {
        _lastSeen = now;
        _strangers = 0;
        return null;
      }
      final gone = name != null ? ++_strangers > 1 : now.difference(_lastSeen) > (lines.length > 3 ? patience : lifted);
      if (!gone) return null;
      reset();
    }
    if (name != null && _names.isNotEmpty && !_names.containsKey(name)) {
      if (++_strangers < 2) return null; // one odd frame, such as a hand passing
      reset();
    }
    if (name == null && lines.length < 3) {
      if (_frames > 0 && now.difference(_lastSeen) > lifted) reset();
      return null;
    }
    if (_frames++ == 0) _since = now;
    _strangers = 0;
    _lastSeen = now;
    if (name != null) _names.update(name, (n) => n + 1, ifAbsent: () => 1);
    _small(lines);
    final read = _decide(now);
    if (read != null) _done = read;
    return read;
  }

  /// The largest line that is a real card name. Rules text and "Evolves from" lines name other cards, in smaller print.
  String? _name(List<Line> lines) {
    final tallest = lines.fold(0.0, (h, l) => max(h, l.height));
    String? best;
    var most = 0.0;
    void consider(String text, double weight, {bool loose = false}) {
      if (weight <= most) return;
      if (index.name(text, loose: loose) case final k?) (best, most) = (k, weight);
    }

    for (final (i, l) in lines.indexed) {
      final lift = l.top < .25 ? 1.6 : 1;
      consider(l.text, l.height * lift, loose: l.height > tallest * .45 && l.top < .6);
      // Long names run over two lines.
      if (l.top < .3 && i + 1 < lines.length && lines[i + 1].height > tallest * .3) {
        final n = lines[i + 1];
        for (final both in ['${l.text} ${n.text}', '${n.text} ${l.text}']) {
          consider(both, (l.height + n.height) * lift);
        }
      }
    }
    return best;
  }

  static final _footer = RegExp('illus|©|weakness|resistance|retreat|wizards|coast|nintendo', caseSensitive: false);
  static final _of = RegExp(r'(?<![\d/])(\d{1,3})[a-z]?\s*/\s*(\d{2,3})(?!\d)');
  static final _tag = RegExp(r'(?<![A-Z0-9])([A-Z]{2,4} ?\d{1,3})(?!\d)(?=\s|/|$)'); // TG01/TG30, SWSH123
  static final _afterMaker = RegExp(r'(?:Coast|LLC|Inc\.?|reserved\.?)[\s,.*]+(\d{1,3})$', caseSensitive: false);
  static final _four = RegExp(r'(?:^|\s)([CURMLSTBP])?\s?([0-9OIl]{4})([a-z]?)(?=\s|$|[A-Z*★•])');
  static final _alone = RegExp(r'^[CURMLSTBP]?\s?(\d{1,4})[a-z★]?\s?[CURMLSTBP]?$');
  static final _copyright = RegExp(r'(?:19|20)\d\d');
  static const _languages = '(?:EN|SP|ES|FR|DE|IT|PT|JP|JA|KR|KO|RU|CS|CT|ZH|PH)';
  static final _code = RegExp('(?<![A-Z0-9])([A-Z0-9]{3,5}?)(?:\\s?([^A-Z0-9\\s]{1,2})\\s?$_languages|\\s?$_languages(?![A-Z]))');

  static void _vote<K>(Map<K, int> votes, K what) => votes.update(what, (n) => n + 1, ifAbsent: () => 1);

  /// The small print: set code, collector number, set size and year.
  void _small(List<Line> lines) {
    final sets = <CardSet>{}, numbers = <int>{};
    final loose = <int>{}; // a number alone could also be strength or loyalty
    final lettered = <String>{}; // 551b, one of several alike
    final tallest = lines.fold(0.0, (h, l) => max(h, l.height));
    var token = false;
    for (final l in lines) {
      final t = l.text.trim();
      if (t.length > 60 && !t.contains('©')) continue;
      for (final m in _tag.allMatches(t)) {
        _vote(_tags, m[1]!.replaceAll(' ', ''));
      }
      if (_afterMaker.firstMatch(t) case final m?) numbers.add(int.parse(m[1]!));
      for (final m in _of.allMatches(t)) {
        final n = int.parse(m[1]!), of = int.parse(m[2]!);
        numbers.add(n);
        _vote(_ofs, (n, of));
      }
      if (l.top > .5) {
        for (final m in _four.allMatches(t)) {
          final n = int.tryParse(m[2]!.replaceAll(RegExp('[Il]'), '1').replaceAll('O', '0'));
          if (n == null || n > 1900 && n < 2100 && m[1] == null) continue;
          numbers.add(n);
          if (m[3]!.isNotEmpty) lettered.add('$n${m[3]}');
          token |= m[1] == 'T';
        }
        if (_alone.firstMatch(t) case final m?) {
          (m[1]!.length > 2 && l.top > .85 && (m[1]![0] == '0' || l.height < tallest * .45) ? numbers : loose).add(int.parse(m[1]!));
        }
        for (final m in _copyright.allMatches(t)) {
          if (t.contains(RegExp('©|Wizards|Nintendo|WOTC|Coast', caseSensitive: false))) _vote(_years, int.parse(m[0]!));
        }
      }
      if (l.top > .8 && t.length < 60) {
        for (final m in _code.allMatches(t.toUpperCase())) {
          for (final code in {m[1]!, m[1]!.replaceAll('0', 'O'), m[1]!.replaceAll('O', '0')}) {
            for (final s in index.byPrinted[code] ?? const <CardSet>[]) {
              sets.add(s);
              if (index.sets['t${s.id}'] case final tokens?) sets.add(tokens);
            }
          }
          if (sets.isEmpty) continue;
          // Magic prints a star here on foil cards and a dot on the rest.
          if ((m[2] ?? '').contains(RegExp('[★☆*✶✭+]'))) _stars++;
          if ((m[2] ?? '').contains(RegExp('[•·.●-]'))) _dots++;
        }
      }
    }
    for (final s in sets) {
      if (token && s.id[0] != 't') continue;
      _vote(_sets, s.id);
      for (final n in lettered.isEmpty ? numbers : lettered) {
        if (index.byCode['${index.game}:${s.id}:$n'] case final p?) _vote(_pairs, p.code);
      }
    }
    for (final n in numbers) {
      _vote(_numbers, n);
    }
    for (final n in {...numbers, ...loose}) {
      _vote(_hints, n);
    }
  }

  CardRead? _decide(DateTime now) {
    CardRead sure(Print p) => CardRead([p], sure: true, finish: _finish(p));
    if (_names.isEmpty) {
      // The name is in another language, blurred, or only a picture, as on basic Energy. One misread digit is a
      // different card, so go by the numbers alone only when set code, number and set size all agree. Otherwise ask.
      final likely = [
        for (final e in _pairs.entries)
          if (e.value >= 3) index.byCode[e.key]!,
      ];
      final agreed = likely.where((p) => (_ofs[(p.digits, p.set.size)] ?? 0) >= 3).firstOrNull;
      if (agreed != null) return sure(agreed);
      if (now.difference(_since) < patience) return null;
      final printed = _ofs.isEmpty ? null : _top(_ofs);
      final found = {...likely, if (printed != null && _ofs[printed]! >= 3) ...index.numbered(printed.$1, printed.$2)};
      return found.isEmpty ? null : CardRead(found.toList(), sure: false);
    }
    final key = _top(_names), seen = _names[key]!;
    var all = index.byName[key]!;
    final locked = [
      for (final p in all)
        if (p.set.id == only) p,
    ];
    // Choosing a set settles what can't be read. It never overrules a card that plainly says it is from another one.
    bool says(Print p) => _pairs.containsKey(p.code) || _ofs.keys.any((o) => o.$1 == p.digits && o.$2 == p.set.size);
    if (locked.isNotEmpty && (locked.any(says) || !all.any(says))) all = locked;

    final exact = [
      for (final p in all)
        if (_pairs.containsKey(p.code)) p,
    ]..sort((a, b) => _pairs[b.code]!.compareTo(_pairs[a.code]!));
    if (exact.isNotEmpty) return sure(_madeLikeThis(exact.first, all));
    final ofs = [
      for (final p in all)
        if (_ofs.keys.any((o) => o.$1 == p.digits && o.$2 == p.set.size)) p,
    ];
    if (ofs.length == 1) return sure(ofs.first);
    final tagged = [
      for (final p in all)
        if (_tags.containsKey(p.number.toUpperCase())) p,
    ];
    if (tagged.length == 1) return sure(tagged.first);
    if (ofs.isEmpty && locked.isEmpty) {
      // "V", "MEGA" and an owner's name are drawn as pictures, so the name read is only part of the real one.
      final longer = {
        for (final o in _ofs.keys)
          for (final p in index.numbered(o.$1, o.$2))
            if (nameKey(p.name).contains(key)) p,
      };
      if (longer.length == 1) return sure(longer.first);
    }
    final plainly = [
      for (final p in ofs)
        if (int.tryParse(p.number) != null) p,
    ]; // 266 rather than its foil-only twin 266★
    if (plainly.length == 1) return sure(_madeLikeThis(plainly.first, all));
    final inSet = [
      for (final p in all)
        if (_sets.containsKey(p.set.id)) p,
    ];
    final fits = _hints.isEmpty || _hints.containsKey(inSet.firstOrNull?.digits); // a promo can share the set code but not the number
    if (inSet.length == 1 && fits && seen >= 2) return sure(inSet.first);
    // Without the set, only a number printed the way collector numbers are will do. "50" could be an attack.
    final from = ofs.isNotEmpty ? ofs : inSet;
    final numbered = [
      for (final p in from.isEmpty ? all : from)
        if ((from.isEmpty ? _numbers : _hints).containsKey(p.digits)) p,
    ];
    if (numbered.length == 1 && _hints[numbered.first.digits]! >= 2) return sure(numbered.first);
    if (all.length == 1 && seen >= 2) return sure(all.first);

    if (seen < 3 || now.difference(_since) < patience) return null;
    int rank(Print p) =>
        (ofs.contains(p) ? 8 : 0) + (inSet.contains(p) ? 4 : 0) + (numbered.contains(p) ? 2 : 0) + (_years.keys.any((y) => y == p.set.year) ? 1 : 0);
    final order = {for (final (i, p) in all.indexed) p: rank(p) * 1000 - i};
    final best = [...all]..sort((a, b) => order[b]!.compareTo(order[a]!));
    return CardRead(best.take(60).toList(), sure: false, finish: _finish(all.first));
  }

  /// A few cards have a foil-only twin under almost the same number, such as 14 and 14★.
  Print _madeLikeThis(Print p, List<Print> all) {
    final want = _stars > _dots
        ? 'f'
        : _dots > _stars
        ? 'n'
        : '';
    if (p.finishes.isEmpty || p.finishes.contains(want)) return p;
    return all.where((o) => o.set == p.set && o.digits == p.digits && o.finishes.contains(want)).firstOrNull ?? p;
  }

  String _finish(Print p) => p.usual.isNotEmpty
      ? p.usual
      : _stars > _dots && p.finishes.contains('f')
      ? 'foil'
      : '';
}
