import 'package:alanya/core/geo_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Le suivi en direct (30/12/2026) : ce que le téléphone retient de la réponse
/// du serveur, et la cadence qui en découle.
void main() {
  const actif = {'actif': true, 'intervalleSec': 20, 'distanceM': 10, 'dureeSec': 120};
  final ici = DateTime(2026, 12, 30, 12);

  Future<SharedPreferences> prefs() async {
    SharedPreferences.setMockInitialValues({});
    final p = await SharedPreferences.getInstance();
    await GeoService.sauvegarderDernierReleve(3.866, 11.516, ici);
    return p;
  }

  Future<bool> envoie(double lat, int secondes) =>
      GeoService.doitEnregistrerEtEnvoyer(lat, 11.516, ici.add(Duration(seconds: secondes)));

  test('sans suivi en direct, rien ne change : 75 m ou 5 minutes', () async {
    await prefs();
    expect(await envoie(3.8662, 30), isFalse); // 22 m
    expect(await envoie(3.8670, 30), isTrue); // 111 m
    expect(await envoie(3.866, 301), isTrue);
  });

  test('en direct : 10 m ou 20 secondes', () async {
    final p = await prefs();
    expect(await GeoService.retientDirect(p, actif), isTrue);
    expect(await envoie(3.8662, 5), isTrue);
    expect(await envoie(3.866, 5), isFalse);
    expect(await envoie(3.866, 20), isTrue);
  });

  test('le serveur dit fini, ou ne dit rien : retour au rythme normal', () async {
    final p = await prefs();
    for (final fin in <Object?>[{'actif': false}, null, 'abc']) {
      await GeoService.retientDirect(p, actif);
      expect(await GeoService.retientDirect(p, fin), isFalse);
      expect(GeoService.directEnCours(p), isNull);
      expect(await envoie(3.8662, 30), isFalse);
    }
  });

  test('sans nouvelle du serveur, le direct expire seul', () async {
    final p = await prefs();
    await GeoService.retientDirect(p, actif);
    await p.setInt(GeoService.cleDirectJusqua,
        DateTime.now().millisecondsSinceEpoch - 1);
    expect(GeoService.directEnCours(p), isNull);
  });

  test('des valeurs folles sont bornées', () async {
    final p = await prefs();
    await GeoService.retientDirect(p, {'actif': true, 'intervalleSec': 0, 'distanceM': -4, 'dureeSec': 1e9});
    expect(GeoService.directEnCours(p), (secondes: 10, metres: 5));
    expect(p.getInt(GeoService.cleDirectJusqua)! - DateTime.now().millisecondsSinceEpoch,
        lessThanOrEqualTo(600000));
  });
}
