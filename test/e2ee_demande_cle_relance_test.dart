// « Un appareil demande vos anciens messages » revenait chaque jour (11/12/2026) :
// la clé temporaire de la demande ne vivait qu'en mémoire, et une application
// fermée par Android avant la réponse ne pouvait plus l'ouvrir. Elle est
// désormais rangée dans le coffre : une application RELANCÉE reçoit la clé.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:alanya/services/e2ee/e2ee_coffre.dart';
import 'package:alanya/services/e2ee/e2ee_groupe.dart' show emballerCle;
import 'package:alanya/services/e2ee/e2ee_sauvegarde.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  const compte = 'compte-carol';
  final maitresse = Uint8List.fromList(List.generate(32, (_) => Random.secure().nextInt(256)));

  /// Le serveur simulé : la demande, puis la réponse que le site a servie.
  Map<String, dynamic>? servie;
  String? clePublique;
  Future<Map<String, dynamic>> serveur(String methode, String chemin, Map<String, dynamic>? corps) async {
    if (methode == 'POST' && chemin == '/api/e2ee/demandes-cle') {
      clePublique = corps!['clePublique'] as String;
      return {'id': 'demande-1'};
    }
    if (methode == 'GET' && chemin == '/api/e2ee/demandes-cle/demande-1') {
      return servie ?? {'etat': 'ouverte'};
    }
    if (methode == 'GET' && chemin == '/api/e2ee/coffre') {
      return {'serrures': [], 'controle': creerControle(maitresse, compte)};
    }
    return {};
  }

  test('application relancée entre la demande et la réponse : la clé arrive quand même', () async {
    final coffre = CoffreE2ee(compte);

    // ① Le téléphone demande, puis Android ferme l'application.
    final avant = E2eeSauvegarde(serveur);
    final id = await avant.demanderCleAuxAppareils(appareil: 'mob-1', libelle: 'Téléphone', coffre: coffre);
    expect(id, 'demande-1');

    // ② Le site sert pendant que l'application est fermée.
    servie = {
      'etat': 'servie',
      'enveloppe': emballerCle(maitresse, base64.decode(clePublique!), contexteDemande('demande-1', compte)),
    };

    // ③ L'application est relancée : objet neuf, mémoire vide.
    final apres = E2eeSauvegarde(serveur);
    expect(apres.demandeEnAttente, isFalse, reason: 'rien en mémoire après la relance');
    expect(await apres.reprendreDemande(coffre), isTrue, reason: 'la demande est retrouvée dans le coffre');
    expect(await apres.relireDemandeCle(coffre, compte), IssueDemande.recue);
    expect(await coffre.lireMaitresse(), maitresse, reason: 'la clé de la sauvegarde est rangée');

    // ④ La clé temporaire est effacée : plus de demande en attente.
    expect(await coffre.lireDemandeCle(), isNull);
    expect(await E2eeSauvegarde(serveur).reprendreDemande(coffre), isFalse);
  });

  test('une demande refusée efface aussi la clé temporaire', () async {
    final coffre = CoffreE2ee(compte);
    servie = null;
    final s = E2eeSauvegarde(serveur);
    await s.demanderCleAuxAppareils(appareil: 'mob-1', libelle: 'Téléphone', coffre: coffre);
    expect(await coffre.lireDemandeCle(), isNotNull);
    servie = {'etat': 'refusee'};
    expect(await E2eeSauvegarde(serveur).relireDemandeCle(coffre, compte), IssueDemande.refusee);
    expect(await coffre.lireDemandeCle(), isNull);
  });
}
