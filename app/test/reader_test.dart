import 'package:flutter_test/flutter_test.dart';
import 'package:personal_library/reader.dart';

import 'app_test.dart' show magic;

const pokemon = '''
=sv03.5\t151\tMEW\t2023\t165
006\tCharizard ex
025\tPikachu
199\tCharizard ex
=base1\tBase Set\tBS\t1999\t102
4\tCharizard
''';

void main() {
  final mtg = CardIndex('mtg', magic), pkm = CardIndex('pkm', pokemon);
  Line line(String text, double top, [double height = .03]) => (text: text, top: top, height: height);
  List<Line> card(String name, List<String> foot, {String rules = 'Look at the top card of your library.'}) => [
    line(name, .06, .045),
    line('Instant', .56),
    line(rules, .65),
    for (final (i, f) in foot.indexed) line(f, .92 + i * .02, .015),
  ];

  /// Show the same frame for a while, five times a second, and collect what the reader says.
  List<CardRead> show(CardReader r, List<Line> frame, {int frames = 1, DateTime? from}) => [
    for (var i = 0; i < frames; i++) ?r.see(frame, (from ?? DateTime(2026)).add(Duration(milliseconds: 200 * i))),
  ];

  test('name, set and number name the exact printing', () {
    final read = show(CardReader(mtg), card('Cloud, Midgar Mercenary', ['R 0100', 'FIN • EN AN ARTIST'])).single;
    expect((read.card.code, read.sure, read.finish), ('mtg:fin:100', true, ''));
  });

  test('the star printed on foil cards sets the finish', () {
    expect(show(CardReader(mtg), card('Aerith Gainsborough', ['U 0012', 'FIN ★ EN AN ARTIST'])).single.finish, 'foil');
  });

  test('older cards go by number and set size', () {
    expect(show(CardReader(mtg), card('Opt', ['™ & © 1993–2000 Wizards of the Coast 64/350'])).single.card.code, 'mtg:inv:64');
  });

  test('misread letters still find the name', () {
    expect(show(CardReader(mtg), card('Precogmtion Fíeld', ['061/269 R', 'DOM • EN']), frames: 3).single.card.code, 'mtg:dom:61');
  });

  test('with no small print it asks instead of guessing, and the picked set settles it', () {
    final read = show(CardReader(mtg), card('Opt', []), frames: 20).single;
    expect((read.sure, read.options.length), (false, 2));
    final locked = CardReader(mtg)..only = 'dom';
    expect(show(locked, card('Opt', []), frames: 3).single.card.code, 'mtg:dom:60');
  });

  test('a card held still counts once, and again after it is lifted', () {
    final r = CardReader(mtg), frame = card('Opt', ['060/269 C', 'DOM • EN']);
    expect(show(r, frame, frames: 25), hasLength(1));
    expect(show(r, [], frames: 5, from: DateTime(2026, 1, 1, 0, 0, 6)), isEmpty);
    expect(show(r, frame, frames: 5, from: DateTime(2026, 1, 1, 0, 0, 8)), hasLength(1));
    // The next card can go straight on top, even one whose name can't be read.
    expect(show(r, card('Aerith Gainsborough', ['U 0012', 'FIN • EN']), frames: 5, from: DateTime(2026, 1, 1, 0, 0, 10)), hasLength(1));
    final foreign = card('オプト', ['060/269 C', 'DOM • JP']);
    expect(show(r, foreign, frames: 40, from: DateTime(2026, 1, 1, 0, 0, 12)).single.card.code, 'mtg:dom:60');
  });

  test('Pokémon cards go by name, number and set size', () {
    final evolves = [
      ...card('Charizard ex HP330', ['MEW EN 199/165']),
      line('Evolves from Pikachu', .03, .015),
      line('Pikachu', .04, .015),
    ];
    expect(show(CardReader(pkm), evolves, frames: 2).single.card.code, 'pkm:sv03.5:199');
    expect(show(CardReader(pkm), card('Charizard', ['4/102 ★', '© 1995, 96, 98 Nintendo'])).single.card.code, 'pkm:base1:4');
  });

  test('a name in another language, or drawn as a logo, is settled by the numbers', () {
    expect(show(CardReader(mtg), card('オプト', ['060/269 C', 'DOM • JP']), frames: 14).single.card.code, 'mtg:dom:60');
    // With only a number there is nothing to check it against, so it asks.
    final energy = show(CardReader(pkm), card('ENERGY', ['4/102']), frames: 20).single;
    expect((energy.card.code, energy.sure), ('pkm:base1:4', false));
    expect(show(CardReader(pkm), card('Charizard', ['199/165'])).single.card.name, 'Charizard ex');
  });

  test('a name on two lines is read whole', () {
    final frame = [line('AERITH', .05, .05), line('GAINSBOROUGH', .1, .05), line('U 0012', .9, .015), line('FIN • EN AN ARTIST', .93, .015)];
    expect(show(CardReader(mtg), frame).single.card.code, 'mtg:fin:12');
  });

  test('an upside-down card reads the same, and attack damage is not its number', () {
    final upright = [
      ...card('Pikachu', ['Illus. Someone', 'weakness ×2', '©2023 Pokémon']),
      line('25', .7),
    ];
    final turned = [for (final l in upright) (text: l.text, top: 1 - l.top, height: l.height)];
    final many = CardIndex('pkm', '$pokemon=sv08\tSurging Sparks\tSSP\t2024\t191\n057\tPikachu ex\n238\tPikachu\n');
    expect(show(CardReader(many), upright, frames: 20).single.sure, false);
    expect(show(CardReader(many), turned, frames: 20).single.sure, false);
    expect(show(CardReader(many), [...turned, line('MEW EN 025/165', .02, .015)]).single.card.code, 'pkm:sv03.5:25');
  });

  test('a picked set never overrules what the card itself says', () {
    final r = CardReader(mtg)..only = 'dom';
    expect(show(r, card('Opt', ['™ & © 1993–2000 Wizards of the Coast 64/350']), frames: 5).single.card.code, 'mtg:inv:64');
  });

  test('a lone number near the bottom is not taken for a collector number', () {
    final read = show(CardReader(pkm), [...card('Charizard ex', []), line('199', .93, .03)], frames: 20).single;
    expect(read.sure, isFalse);
  });
}
