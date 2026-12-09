import 'package:flutter_test/flutter_test.dart';
import 'package:alanya/services/e2ee/e2ee_fil.dart';

/// Le chiffrement automatique des groupes revient (décision du user,
/// 10/12/2026) : aux conditions du serveur, et pour un administrateur seulement.
void main() {
  EtatChiffrement etat({
    bool actif = false,
    bool chiffrementActif = true,
    bool activable = true,
    bool groupe = true,
    bool jePeuxActiver = true,
  }) =>
      EtatChiffrement(
        actif: actif,
        chiffrementActif: chiffrementActif,
        activable: activable,
        groupe: groupe,
        jePeuxActiver: jePeuxActiver,
      );

  test('un administrateur active un groupe activable', () {
    expect(etat().aActiverSilencieusement, isTrue);
  });
  test('un simple membre n\'active pas', () {
    expect(etat(jePeuxActiver: false).aActiverSilencieusement, isFalse);
  });
  test('un membre sans clés : le groupe reste en clair', () {
    expect(etat(activable: false).aActiverSilencieusement, isFalse);
  });
  test('déjà chiffré : rien à faire', () {
    expect(etat(actif: true).aActiverSilencieusement, isFalse);
  });
  test('compte qui a coupé le chiffrement : rien', () {
    expect(etat(chiffrementActif: false).aActiverSilencieusement, isFalse);
  });
  test('à deux : inchangé', () {
    expect(etat(groupe: false, jePeuxActiver: false).aActiverSilencieusement, isTrue);
  });
}
