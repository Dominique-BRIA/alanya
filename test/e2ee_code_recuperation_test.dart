import 'package:alanya/services/e2ee/e2ee_serrures.dart';
import 'package:flutter_test/flutter_test.dart';

/// La serrure « code » : le code de récupération du compte ouvre aussi la
/// sauvegarde (28/11/2026).
void main() {
  test('le code se normalise comme sur le serveur et le web', () {
    expect(normaliserCodeRecuperation('v9rr4-zfjgm'), 'V9RR4ZFJGM');
    expect(normaliserCodeRecuperation(' V9RR4 ZFJGM '), 'V9RR4ZFJGM');
    // I et L lus 1, O lu 0 : les confusions de recopie à la main.
    expect(normaliserCodeRecuperation('il0o'), '1100');
  });

  test('la serrure « code » est un Argon2id, comme le mot de passe', () {
    expect(reglagePour(TypeSerrure.code).algo, 'argon2id');
    expect(reglagePour(TypeSerrure.code).parametres, reglagePour(TypeSerrure.motdepasse).parametres);
  });

  test('le code ouvre la sauvegarde, un autre code non', () {
    final a = creerArchive({
      TypeSerrure.motdepasse: 'Mot-de-passe-1234',
      TypeSerrure.code: normaliserCodeRecuperation('v9rr4 zfjgm'),
    });
    final serrure = a.serrures.firstWhere((s) => s.type == 'code');
    expect(serrure.appareil, '');
    expect(ouvrirArchive(normaliserCodeRecuperation('V9RR4-ZFJGM'), serrure), a.maitresse);
    expect(() => ouvrirArchive('V9RR4ZFJGN', serrure), throwsA(anything));
  });
}
