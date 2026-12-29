// LES AVIS SYSTÈME DES GROUPES CHIFFRÉS (lot 7, chapitre 36).
//
// Le serveur dépose `{"code":"e2ee_active","actor":…}` et
// `{"code":"e2ee_cle_changee","actor":…}`. Ce test vérifie que le téléphone en
// fait une phrase, et qu'un code inconnu (serveur plus récent) ne montre rien
// plutôt qu'un JSON brut.

import 'dart:convert';

import 'package:alanya/core/locale_controller.dart';
import 'package:alanya/core/message_cache.dart' show estChargeTechnique;
import 'package:alanya/core/messages_systeme.dart';
import 'package:alanya/core/noms_donnes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NomsDonnes.poserPourTest({});
  });

  Future<String> composer(WidgetTester tester, Map<String, String> charge,
      {String? auteurId}) async {
    late String texte;
    await tester.pumpWidget(ChangeNotifierProvider<LocaleController>.value(
      value: LocaleController(),
      child: MaterialApp(
        home: Builder(builder: (context) {
          texte = composerMessageSysteme(context, jsonEncode(charge), 'moi',
              auteurId: auteurId);
          return const SizedBox();
        }),
      ),
    ));
    return texte;
  }

  testWidgets('« a activé le chiffrement de bout en bout »', (tester) async {
    expect(await composer(tester, {'code': 'e2ee_active', 'actor': 'Alice'}),
        'Alice a activé le chiffrement de bout en bout');
  });

  testWidgets('« a changé la clé du groupe »', (tester) async {
    expect(await composer(tester, {'code': 'e2ee_cle_changee', 'actor': 'Alice'}),
        'Alice a changé la clé du groupe');
  });

  testWidgets('un code inconnu : rien, jamais le JSON brut', (tester) async {
    expect(await composer(tester, {'code': 'code_du_futur', 'actor': 'Alice'}), '');
  });

  // LE NOM DONNÉ L'EMPORTE (29/12/2026) : la discussion était titrée « NANA
  // Carlos » et l'avis disait « Mbinkeu Carlos ».
  group('le nom que j\'ai donné à mon contact', () {
    const profil = 'Mbinkeu Carlos';
    setUp(() => NomsDonnes.poserPourTest({'c1': 'NANA Carlos'}));

    testWidgets('capture : par l\'identifiant de l\'avis', (tester) async {
      expect(
          await composer(tester,
              {'code': 'capture_ecran', 'actorId': 'c1', 'actor': profil}),
          startsWith('NANA Carlos a fait'));
    });

    testWidgets('capture d\'avant, sans identifiant : par l\'expéditeur',
        (tester) async {
      expect(
          await composer(tester, {'code': 'capture_ecran', 'actor': profil},
              auteurId: 'c1'),
          startsWith('NANA Carlos a fait'));
    });

    testWidgets('aucun nom donné : le nom du profil', (tester) async {
      expect(
          await composer(tester,
              {'code': 'capture_ecran', 'actorId': 'c2', 'actor': 'Alice'}),
          startsWith('Alice a fait'));
    });

    testWidgets('ajout et retrait : chacun son nom', (tester) async {
      for (final code in ['member_added', 'member_removed']) {
        final avecIds = await composer(tester, {
          'code': code,
          'targetId': 'c1',
          'target': profil,
          'actorId': 'c2',
          'actor': 'Alice',
        });
        expect(avecIds, allOf(contains('NANA Carlos'), contains('Alice')));
        expect(avecIds, isNot(contains(profil)));
        // Avis d'avant : l'expéditeur est l'auteur, jamais la personne visée.
        final ancien = await composer(
            tester, {'code': code, 'target': 'Bob', 'actor': profil},
            auteurId: 'c1');
        expect(ancien, allOf(contains('Bob'), contains('NANA Carlos')));
      }
    });

    testWidgets('départ et entrée par le lien : la personne elle-même',
        (tester) async {
      for (final code in ['member_left', 'member_joined_link']) {
        expect(
            await composer(tester, {'code': code, 'target': profil},
                auteurId: 'c1'),
            contains('NANA Carlos'));
      }
    });

    testWidgets('blocage : des deux côtés', (tester) async {
      expect(
          await composer(tester, {
            'code': 'blocked_notice',
            'blockerId': 'moi',
            'blockerName': 'Moi',
            'blockedId': 'c1',
            'blockedName': profil,
          }),
          contains('NANA Carlos'));
      expect(
          await composer(tester, {
            'code': 'blocked_notice',
            'blockerId': 'c1',
            'blockerName': profil,
            'blockedId': 'moi',
            'blockedName': 'Moi',
          }),
          contains('NANA Carlos'));
    });
  });

  // Le cache ne range ni ne montre un trousseau comme un message (défaut de
  // l'ancienne application, constaté le 10/10/2026 : aperçu « G1{…} »).
  test("un trousseau ou une demande n'est jamais un message", () {
    expect(estChargeTechnique('\u0000G1{"v":1,"type":"trousseau"}'), isTrue);
    expect(estChargeTechnique('\u0000GD{"v":1,"type":"demande-trousseau"}'), isTrue);
    expect(estChargeTechnique('\u0000A2{"v":2,"id":"x","texte":"bonjour"}'), isFalse);
    expect(estChargeTechnique('G1 est un modèle de voiture'), isFalse);
    expect(estChargeTechnique(null), isFalse);
  });
}
