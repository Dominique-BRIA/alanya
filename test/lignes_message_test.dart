import 'package:alanya/core/lignes_message.dart';
import 'package:alanya/widgets/texte_en_lignes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tape [touches] une à une, comme un clavier. « ⌫ » efface.
String taper(String touches, {String depart = ''}) {
  const f = FormateurListe();
  var v = TextEditingValue(
      text: depart, selection: TextSelection.collapsed(offset: depart.length));
  for (final c in touches.split('')) {
    final o = v.selection.baseOffset;
    final brut = c == '⌫'
        ? TextEditingValue(
            text: v.text.replaceRange(o - 1, o, ''),
            selection: TextSelection.collapsed(offset: o - 1))
        : TextEditingValue(
            text: v.text.replaceRange(o, o, c),
            selection: TextSelection.collapsed(offset: o + 1));
    v = f.formatEditUpdate(v, brut);
  }
  return v.text;
}

void main() {
  group('frappe', () {
    test('un retour à la ligne ordinaire ne change rien', () {
      expect(taper('Bonjour,\n\nça va'), 'Bonjour,\n\nça va');
    });
    test('« - » puis espace donne une puce, et la liste continue', () {
      expect(taper('Courses :\n- lait\npain\nœufs'),
          'Courses :\n• lait\n• pain\n• œufs');
    });
    test('« * » aussi', () => expect(taper('* lait\npain'), '• lait\n• pain'));
    test('Entrée sur une puce vide termine la liste', () {
      expect(taper('- lait\n\nMerci'), '• lait\nMerci');
    });
    test('les numéros se suivent, au-delà de 9 aussi', () {
      expect(taper('1. ouvrir\nfermer'), '1. ouvrir\n2. fermer');
      expect(taper('9) a\nb'), '9) a\n10) b');
    });
    test('la citation continue', () => expect(taper('> a\nb'), '> a\n> b'));
    test('retour arrière retire la puce d’un coup', () {
      expect(taper('- ⌫'), '');
      expect(taper('a\n- ⌫'), 'a\n');
    });
    test('un tiret au milieu d’une phrase reste un tiret', () {
      expect(taper('il fait -5 - froid * beau'), 'il fait -5 - froid * beau');
    });
    test('Entrée au milieu d’un élément coupe en deux éléments', () {
      const f = FormateurListe();
      final v = f.formatEditUpdate(
        const TextEditingValue(
            text: '• laitpain', selection: TextSelection.collapsed(offset: 6)),
        const TextEditingValue(
            text: '• lait\npain', selection: TextSelection.collapsed(offset: 7)),
      );
      expect(v.text, '• lait\n• pain');
      expect(v.selection.baseOffset, 9);
    });
    test('un texte collé n’est pas retouché', () {
      const f = FormateurListe();
      const colle = TextEditingValue(
          text: '- a\n- b\n', selection: TextSelection.collapsed(offset: 8));
      expect(f.formatEditUpdate(TextEditingValue.empty, colle), colle);
    });
  });

  group('découpage', () {
    test('puces, numéros, citation, lignes vides', () {
      final b = decouperLignes('Titre\n- a\n• b\n\n1. c\n> d\nfin');
      expect(b.map((x) => x.genre), [
        GenreBloc.texte, GenreBloc.puce, GenreBloc.puce, GenreBloc.texte,
        GenreBloc.numero, GenreBloc.citation, GenreBloc.texte,
      ]);
      expect(b[4].numero, '1.');
    });
    test('« * mot * » reste du gras', () {
      expect(decouperLignes('* mot *').single.genre, GenreBloc.texte);
    });
    test('les lignes ordinaires restent ensemble', () {
      expect(decouperLignes('*a\nb*').single.texte, '*a\nb*');
    });
  });

  testWidgets('la bulle étroite aligne les puces sans déborder', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 140,
          child: TexteEnLignes(
            'Ordre du jour :\n• un point vraiment très long à lire\n100. numéro\n> cité',
            style: TextStyle(color: Colors.black, fontSize: 14),
          ),
        ),
      ),
    ));
    expect(t.takeException(), isNull);
    expect(find.text('•'), findsOneWidget);
    expect(find.text('100.'), findsOneWidget);
  });
}
