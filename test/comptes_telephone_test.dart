// Comptes gardés sur le téléphone (11/12/2026) : ranger les données d'un
// compte à sa déconnexion, les remettre à sa connexion, et ne JAMAIS ouvrir un
// compte sur les données d'un autre.
//
// Les bases ne sont pas ouvertes ici : le rangement ne fait que déplacer des
// fichiers. Le canal de SQLite est simulé pour donner un dossier temporaire.

import 'dart:io';

import 'package:alanya/core/comptes_telephone.dart';
import 'package:alanya/models/auth_user.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory racine;

  // ⚠️ UN SEUL DOSSIER POUR TOUS LES TESTS : la fabrique de SQLite retient le
  // premier chemin qu'on lui donne. On le vide entre deux tests.
  setUpAll(() async {
    racine = await Directory.systemTemp.createTemp('comptes_');
  });

  tearDownAll(() async {
    if (await racine.exists()) await racine.delete(recursive: true);
  });

  setUp(() async {
    await for (final e in racine.list()) {
      await e.delete(recursive: true);
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.tekartik.sqflite'),
            (appel) async {
      if (appel.method == 'getDatabasesPath') return racine.path;
      return null;
    });
    SharedPreferences.setMockInitialValues({});
    // Hors téléphone, la fabrique n'est pas posée : celle du greffon passe par
    // le canal simulé ci-dessus.
    databaseFactory = databaseFactorySqflitePlugin;
  });

  File base(String nom) => File(p.join(racine.path, nom));

  Future<void> ecrireDonnees(String qui) async {
    await base('alanya_messages.db').writeAsString('messages de $qui');
    await base('alanya_conversations.db').writeAsString('conversations de $qui');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('noms_donnes', '{"x":"nom donné par $qui"}');
    await prefs.setString('cache_ecran.accueil', 'écran de $qui');
  }

  Future<String?> messages() async {
    final f = base('alanya_messages.db');
    return await f.exists() ? f.readAsString() : null;
  }

  AuthUser compte(String id) => AuthUser.fromJson({
        'id': id,
        'publicNumber': '1234567$id',
        'pseudo': 'compte $id',
      });

  test('ranger puis reprendre rend au compte ses données, et à lui seul',
      () async {
    // A est connecté au moment de la mise à jour : il possède les fichiers.
    await ComptesTelephone.adopter(compte('A'));
    await ecrireDonnees('A');

    await ComptesTelephone.ranger('A');
    expect(await messages(), isNull, reason: 'rien de A ne reste en place');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('noms_donnes'), isNull);
    expect(prefs.getString('cache_ecran.accueil'), isNull);

    // B, nouveau sur ce téléphone : il part de rien.
    expect(await ComptesTelephone.reprendre('B'), isFalse);
    expect(await messages(), isNull);
    await ecrireDonnees('B');
    await ComptesTelephone.ranger('B');

    // A revient : il retrouve les siens, pas ceux de B.
    expect(await ComptesTelephone.reprendre('A'), isTrue);
    expect(await messages(), 'messages de A');
    expect(prefs.getString('noms_donnes'), '{"x":"nom donné par A"}');
    expect(prefs.getString('cache_ecran.accueil'), 'écran de A');

    // Et B aussi, plus tard.
    await ComptesTelephone.ranger('A');
    expect(await ComptesTelephone.reprendre('B'), isTrue);
    expect(await messages(), 'messages de B');
  });

  test('arrêt brutal : les fichiers d\'un autre compte sont rangés chez lui',
      () async {
    await ComptesTelephone.adopter(compte('A'));
    await ecrireDonnees('A');
    // Pas de rangement (application tuée) : B se connecte.
    expect(await ComptesTelephone.reprendre('B'), isFalse);
    expect(await messages(), isNull, reason: 'B ne voit jamais les données de A');
    expect(await ComptesTelephone.reprendre('A'), isTrue,
        reason: 'B en place, il est rangé ; A retrouve les siennes');
    expect(await messages(), 'messages de A');
  });

  test('des fichiers sans propriétaire sont effacés, jamais montrés', () async {
    await ecrireDonnees('personne');
    expect(await ComptesTelephone.reprendre('C'), isFalse);
    expect(await messages(), isNull);
  });

  test('la liste : retenir, mettre à jour, plein, retirer', () async {
    await ComptesTelephone.retenir(compte('A'));
    await ComptesTelephone.retenir(compte('B'));
    await ComptesTelephone.retenir(compte('A'));
    expect((await ComptesTelephone.liste()).map((c) => c.id), ['A', 'B']);
    expect(await ComptesTelephone.plein(), isFalse);
    await ComptesTelephone.retenir(compte('C'));
    expect(await ComptesTelephone.plein(), isTrue);

    await ComptesTelephone.adopter(compte('B'));
    await ecrireDonnees('B');
    await ComptesTelephone.ranger('B');
    await ComptesTelephone.retirer('B');
    expect((await ComptesTelephone.liste()).map((c) => c.id), ['A', 'C']);
    expect(await Directory(p.join(racine.path, 'comptes', 'B')).exists(),
        isFalse, reason: 'le rangement de B est effacé');
    expect(await ComptesTelephone.reprendre('B'), isFalse);
  });
}
