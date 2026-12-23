import 'package:alanya/core/saisie_telephone.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// La mise en forme des numéros pendant la saisie (23/12/2026).
///
/// Ce qui compte : le découpage suit le pays, et un numéro qui sort des règles
/// de son pays n'est JAMAIS bloqué ni tronqué — la mise en forme s'annule.
void main() {
  String chiffres(String s) => s.replaceAll(RegExp(r'\D'), '');

  group('formaterPendantSaisie', () {
    test('Cameroun : 6 91 23 45 67', () {
      final r = formaterPendantSaisie('691234567', 'CM');
      expect(chiffres(r), '691234567');
      expect(r.contains(' '), isTrue, reason: r);
    });

    test('France : le zéro de service est gardé à la saisie', () {
      final r = formaterPendantSaisie('0612345678', 'FR');
      expect(r, '06 12 34 56 78');
    });

    test('États-Unis : découpage nord-américain', () {
      final r = formaterPendantSaisie('2015550123', 'US');
      expect(chiffres(r), '2015550123');
      expect(r.length, greaterThan(10), reason: r);
    });

    test('trop long pour le pays : rendu brut, rien de perdu', () {
      const saisie = '69123456789012';
      final r = formaterPendantSaisie(saisie, 'CM');
      expect(chiffres(r), saisie);
    });

    test('pays inconnu ou absent : les chiffres tels quels', () {
      expect(formaterPendantSaisie('691234567', null), '691234567');
      expect(formaterPendantSaisie('691234567', 'ZZ'), '691234567');
      expect(formaterPendantSaisie('', 'CM'), '');
    });
  });

  group('FormateurTelephone', () {
    final f = FormateurTelephone(() => 'FR');
    TextEditingValue v(String t, [int? c]) =>
        TextEditingValue(text: t, selection: TextSelection.collapsed(offset: c ?? t.length));

    test('met en forme pendant la frappe, curseur au bout', () {
      final r = f.formatEditUpdate(v('061234567'), v('0612345678'));
      expect(r.text, '06 12 34 56 78');
      expect(r.selection.baseOffset, r.text.length);
    });

    test("effacer un espace efface le chiffre qui le précède", () {
      // « 06 12 |34 » : le curseur est juste APRÈS l'espace ; un effacement
      // retire l'espace… et c'est le « 2 » qui le précède qui part.
      final avant = v('06 12 34', 6);
      final apres = v('06 1234', 5);
      final r = f.formatEditUpdate(avant, apres);
      expect(chiffres(r.text), '06134');
    });

    test('au-delà de 17 chiffres, la frappe est ignorée (garde-fou commun)', () {
      final dixSept = '1' * chiffresTelephoneMax;
      final avant = v(dixSept);
      final r = f.formatEditUpdate(avant, v('${dixSept}2'));
      expect(r, avant);
    });

    test('un numéro long mais sous le plafond passe, même hors règles', () {
      final r = f.formatEditUpdate(v('0612345678901'), v('06123456789012'));
      expect(chiffres(r.text), '06123456789012');
    });
  });
}
