import 'package:flutter/foundation.dart';

import 'device_registry.dart';

/// LA VERSION DE CETTE APPLICATION (09/12/2026).
///
/// Envoyée au serveur à chaque requête (`X-Alanya-Version`) et à la connexion
/// temps réel : la console voit les versions en service, cible ses annonces
/// et ses fenêtres, et peut exiger une version minimale. Côté serveur :
/// `backend-alanya/src/lib/version-client.ts`.
///
/// Le numéro de construction vient de la CI (`github.run_number`), passé par
/// `--dart-define=APP_BUILD=…` : il ne fait que croître. Une construction
/// locale vaut 0, jamais bloquée.
class VersionApp {
  VersionApp._();

  static const int build = int.fromEnvironment('APP_BUILD', defaultValue: 0);
  static const String version = String.fromEnvironment('APP_VERSION', defaultValue: '');

  /// D'où vient cette application : `play` pour le Play Store, vide pour l'APK
  /// de notre site (12/12/2026). Posé par la CI (`--dart-define=CANAL=play`).
  static const String canal = String.fromEnvironment('CANAL', defaultValue: '');

  /// 🔴 Venue du Play Store, l'application ne propose JAMAIS de s'installer
  /// depuis notre site : le règlement de Google l'interdit.
  static const bool duPlayStore = canal == 'play';

  /// Notre fiche, quand la console n'a pas encore son lien.
  static const String ficheSurLePlayStore =
      'https://play.google.com/store/apps/details?id=com.alanya237.work';

  /// La version montrée dans les réglages : « 1.0.811 ».
  static String get affichee => version.isEmpty ? 'dev' : version;

  static String get plateforme =>
      defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';

  /// `android/<build>/<version>` : la forme qu'attend le serveur.
  static String get entete => version.isEmpty ? '$plateforme/$build' : '$plateforme/$build/$version';

  /// Les paramètres de version de la connexion temps réel, `appareil` compris
  /// (l'identifiant de ce téléphone, celui du registre des appareils).
  static Future<String> parametresTempsReel() async {
    String appareil = '';
    try {
      appareil = await DeviceRegistry.instance.deviceId();
    } catch (_) {
      appareil = '';
    }
    return Uri(queryParameters: {
      'plateforme': plateforme,
      'build': '$build',
      if (version.isNotEmpty) 'version': version,
      if (appareil.isNotEmpty) 'appareil': appareil.length > 64 ? appareil.substring(0, 64) : appareil,
    }).query;
  }
}
