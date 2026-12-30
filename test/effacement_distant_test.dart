// Effacer un compte sur ordre de l'administration (30/12/2026) : le compte visé
// disparaît, ouvert ou rangé ; les autres comptes gardés ne perdent rien.

import 'dart:io';

import 'package:alanya/core/api_client.dart';
import 'package:alanya/core/comptes_telephone.dart';
import 'package:alanya/core/effacement_distant.dart';
import 'package:alanya/models/auth_user.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class _Serveur extends ApiClient {
  _Serveur(this._repondre) : super(baseUrl: 'http://essai');
  final Map<String, dynamic> Function(Map<String, dynamic>) _repondre;
  @override
  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body,
          {String? bearer, Duration? delai}) async =>
      _repondre(body);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory racine;
  setUpAll(() async => racine = await Directory.systemTemp.createTemp('eff_'));
  tearDownAll(() async => racine.delete(recursive: true));

  setUp(() async {
    await for (final e in racine.list()) {
      await e.delete(recursive: true);
    }
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('com.tekartik.sqflite'),
        (a) async => a.method == 'getDatabasesPath' ? racine.path : null);
    m.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        // Un dossier à part : l'effacement vide les fichiers temporaires.
        (a) async => p.join(racine.path, 'fichiers'));
    SharedPreferences.setMockInitialValues({});
    databaseFactory = databaseFactorySqflitePlugin;
  });

  AuthUser compte(String id) =>
      AuthUser.fromJson({'id': id, 'publicNumber': id, 'pseudo': id});
  Future<void> ranger(String id) async {
    await File(p.join(racine.path, 'alanya_messages.db')).writeAsString(id);
    await ComptesTelephone.retenir(compte(id));
    await ComptesTelephone.ranger(id);
  }

  /// Un serveur qui ordonne [ordres] jusqu'à leur confirmation.
  List<Map<String, dynamic>> brancher(List<String> ordres, {int statut = 200}) {
    final recus = <Map<String, dynamic>>[];
    EffacementDistant.init(_Serveur((c) {
      recus.add(c);
      if (statut != 200) throw ApiException(statut, 'panne');
      final faits = (c['effaces'] as List?) ?? const [];
      return {
        'comptes': [
          for (final o in ordres)
            if (!faits.contains(o)) o
        ]
      };
    }));
    return recus;
  }

  test('le compte rangé visé disparaît, l\'autre reste, puis on confirme', () async {
    await ranger('a');
    await ranger('b');
    final recus = brancher(['a']);
    expect(await EffacementDistant.appliquer(), isFalse);
    expect((await ComptesTelephone.liste()).map((c) => c.id), ['b']);
    expect(Directory(p.join(racine.path, 'comptes', 'a')).existsSync(), isFalse);
    expect(File(p.join(racine.path, 'comptes', 'b', 'alanya_messages.db')).readAsStringSync(), 'b');
    expect(recus.last['effaces'], ['a']);
  });

  test('le compte ouvert est d\'abord fermé', () async {
    await ComptesTelephone.adopter(compte('a'));
    brancher(['a']);
    var ferme = 0;
    expect(
        await EffacementDistant.appliquer(
            ouvert: () => 'a', fermer: () async => ferme++),
        isTrue);
    expect(ferme, 1);
    expect(await ComptesTelephone.liste(), isEmpty);
  });

  test('un compte ouvert qui n\'est pas visé reste ouvert', () async {
    await ComptesTelephone.adopter(compte('b'));
    brancher(['a']);
    expect(
        await EffacementDistant.appliquer(
            ouvert: () => 'b', fermer: () async => fail('fermé à tort')),
        isFalse);
    expect((await ComptesTelephone.liste()).single.id, 'b');
  });

  test('serveur en panne ou réponse illisible : rien n\'est effacé', () async {
    await ranger('a');
    brancher(['a'], statut: 500);
    expect(await EffacementDistant.appliquer(), isFalse);
    expect((await ComptesTelephone.liste()).single.id, 'a');
    expect(EffacementDistant.comptesDe({'comptes': 'a'}), isEmpty);
    expect(EffacementDistant.comptesDe({}), isEmpty);
  });
}
