// Les restes d'anciens appels ne sonnent plus (27/12/2026) : un compte tout
// neuf voyait sonner des appels vieux de plusieurs semaines.

import 'package:alanya/core/appel_natif_plausible.dart';
import 'package:alanya/core/call_ui_native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const canal = MethodChannel('flutter_callkit_incoming');
  final messager =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  var liste = <Map<String, dynamic>>[];
  var appels = <String>[];

  setUp(() {
    liste = [];
    appels = [];
    messager.setMockMethodCallHandler(canal, (appel) async {
      appels.add(appel.method);
      if (appel.method == 'activeCalls') return liste;
      if (appel.method == 'endAllCalls') liste = [];
      return null;
    });
  });
  tearDown(() => messager.setMockMethodCallHandler(canal, null));

  int ilYA(Duration d) =>
      DateTime.now().subtract(d).millisecondsSinceEpoch;
  Map<String, dynamic> entree(String id, Object? heure,
          {bool accepte = false}) =>
      {
        'id': id,
        'nameCaller': 'Appelant $id',
        'isAccepted': accepte,
        'extra': {'callId': id, if (heure != null) 'shownAt': heure},
      };

  test("un reste sans heure n'est pas un appel en cours", () async {
    liste = [entree('vieux1', null), entree('vieux2', null, accepte: true)];
    expect(await CallUiNative.appelActif(), isNull);
  });

  test('un appel de plusieurs semaines est ignoré', () async {
    liste = [entree('vieux', ilYA(const Duration(days: 60)))];
    expect(await CallUiNative.appelActif(), isNull);
  });

  test('un vrai appel sonne, même au milieu des restes', () async {
    liste = [
      entree('vieux', null),
      entree('vrai', ilYA(const Duration(seconds: 5))),
      entree('ancien', ilYA(const Duration(days: 3))),
    ];
    expect((await CallUiNative.appelActif())?['callId'], 'vrai');
  });

  test('un appel qui sonne depuis 59 secondes reste valable', () async {
    liste = [entree('fin', ilYA(const Duration(seconds: 59)))];
    expect((await CallUiNative.appelActif())?['callId'], 'fin');
  });

  test('un appel décroché il y a deux minutes est repris, pas après trois',
      () async {
    liste = [entree('pris', ilYA(const Duration(minutes: 2)), accepte: true)];
    expect((await CallUiNative.appelActif())?['isAccepted'], isTrue);
    liste = [entree('pris', ilYA(const Duration(minutes: 4)), accepte: true)];
    expect(await CallUiNative.appelActif(), isNull);
  });

  test("l'heure est lue sous toutes les formes que rend le téléphone", () {
    expect(heureAffichageAppel(1766870000000), 1766870000000);
    expect(heureAffichageAppel(1.76687e12), 1766870000000);
    expect(heureAffichageAppel('1766870000000'), 1766870000000);
    expect(heureAffichageAppel('1.76687E12'), 1766870000000);
    for (final v in [null, '', 'x', 0, -1, double.nan]) {
      expect(heureAffichageAppel(v), isNull);
    }
  });

  test("une horloge remise à l'heure ne fait pas taire l'appel", () {
    bool ok(int avance) => appelNatifPlausible(
        affichee: 1000000 + avance, accepte: false, maintenant: 1000000);
    expect(ok(30000), isTrue);
    expect(ok(const Duration(days: 1).inMilliseconds), isFalse);
  });

  test('tout masquer vide la liste du téléphone', () async {
    liste = [entree('vieux', null)];
    await CallUiNative.toutMasquer();
    expect(appels, contains('endAllCalls'));
    expect(liste, isEmpty);
  });
}
