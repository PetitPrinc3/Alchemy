import 'package:alchemy/utils/text_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  int score(String query, String title, [String context = '']) => matchScore(
      normalizeText(query), normalizeText(title), normalizeText(context));

  test('forgets accents, case and punctuation', () {
    expect(normalizeText('Beyoncé – Déjà Vu!'), 'beyonce deja vu');
    expect(normalizeText("L'Impératrice"), 'limperatrice');
    expect(normalizeText('Мумий Тролль'), 'мумий тролль');
    expect(normalizeText('Œuvre'), 'oeuvre');
  });

  test('finds words in any order, across title and artist', () {
    expect(score('vu deja', 'Déjà Vu', 'Beyoncé') > 0, true);
    expect(score('beyonce deja', 'Déjà Vu', 'Beyoncé') > 0, true);
    expect(score('beyonce halo', 'Déjà Vu', 'Beyoncé'), 0);
  });

  test('ranks the closest title first', () {
    final int exact = score('halo', 'Halo');
    final int start = score('halo', 'Halo of Fire');
    final int middle = score('halo', 'The Halo Effect');
    final int artist = score('halo', 'Intro', 'Halo');
    expect(exact > start && start > middle && middle > artist, true);
    expect(artist > 0, true);
  });

  test('forgives one typo in long enough words', () {
    expect(score('metalica', 'One', 'Metallica') > 0, true);
    expect(score('coldpaly', 'Yellow', 'Coldplay') > 0, true);
    expect(score('bohemain', 'Bohemian Rhapsody') > 0, true);
    expect(score('abc', 'abd'), 0);
    expect(score('queen', 'green'), 0);
  });

  test('an empty search finds nothing', () => expect(score('', 'Halo'), 0));
}
