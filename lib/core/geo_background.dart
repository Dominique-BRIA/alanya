import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'geo_service.dart';
import 'push_service.dart';
import 'token_storage.dart';

/// Relevé de position quand l'application est fermée.
///
/// ## Pourquoi un service de premier plan, et pas autre chose
///
/// `workmanager` ne descend pas sous **quinze minutes** d'intervalle : les cinq
/// minutes demandées ne peuvent passer que par un service de premier plan, donc
/// par une **notification permanente**. Ce n'est pas un choix d'implémentation,
/// c'est une contrainte d'Android : aucune application ne relève une position
/// toutes les cinq minutes en arrière-plan sans se montrer.
///
/// ## Ce que fait l'isolat, et ce qu'il ne fait PAS
///
/// Il relève, met en file, et tente d'envoyer avec le jeton d'accès en place.
///
/// ⚠️ **IL NE RAFRAÎCHIT JAMAIS LES JETONS**, et c'est délibéré. Le verrou de
/// rafraîchissement d'`AuthedApi` est un `static` : il ne protège qu'à
/// l'intérieur d'un isolat. Or `rotateRefreshToken` révoque l'ancien jeton
/// immédiatement côté serveur — deux isolats qui rafraîchiraient en même temps
/// déconnecteraient l'un des deux. Le prix de cette prudence : quand
/// l'application reste fermée plus d'un quart d'heure, les relevés s'accumulent
/// au lieu de partir. **Ils ne sont pas perdus** — `collectedAt` porte l'heure
/// du relevé, pas celle de l'envoi, donc la trace reste juste quelle que soit sa
/// date d'arrivée.
///
/// ## Le piège des préférences partagées entre isolats
///
/// `SharedPreferences` met ses valeurs en cache PAR ISOLAT. Ce que celui-ci
/// écrit reste invisible de l'application tant qu'elle n'appelle pas `reload()`
/// — voir `GeoService.viderLaFile`, qui le fait avant toute lecture. Sans cela,
/// l'application viderait une file qu'elle croit vide et écraserait les relevés
/// de l'arrière-plan.
///
/// ## La limite qu'aucune bibliothèque ne corrige
///
/// Plusieurs constructeurs — Xiaomi, Huawei, Oppo, Samsung à un moindre degré —
/// tuent les services de premier plan des applications non exemptées
/// d'optimisation de batterie. La collecte application fermée n'est donc jamais
/// garantie à 100 % sur tout le parc, quelle que soit l'implémentation.

/// Point d'entrée de l'isolat.
///
/// ⚠️ `@pragma('vm:entry-point')` est OBLIGATOIRE : sans lui, la compilation en
/// mode release retire cette fonction — elle n'est appelée par aucun code Dart —
/// et le service démarre sur un vide, sans la moindre erreur.
@pragma('vm:entry-point')
void pointEntreeTacheGeo() {
  FlutterForegroundTask.setTaskHandler(_TacheGeo());
}

class _TacheGeo extends TaskHandler {
  /// Dernier état connu de l'interrupteur, pour n'écrire le libellé du service
  /// que lorsqu'il CHANGE. `null` au démarrage : le premier cycle l'écrit donc
  /// toujours, ce qui rattrape un service relancé au réveil du téléphone avec le
  /// texte figé de la veille.
  bool? _localisationCoupeeAuCyclePrecedent;

  /// Suivi en direct au cycle précédent : même usage, pour le libellé et la
  /// cadence (30/12/2026).
  bool? _directAuCyclePrecedent;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    // Les greffons ne sont pas enregistrés d'office dans un isolat secondaire :
    // sans cet appel, le premier accès à la position ou au stockage sécurisé
    // échoue sur un canal de plateforme absent.
    DartPluginRegistrant.ensureInitialized();
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    // Volontairement sans attente : la signature est synchrone, et une exception
    // qui remonterait d'ici tuerait le service.
    _releveEtEnvoie().catchError((Object e) {
      debugPrint('[GeoBackground] relevé impossible : $e');
    });
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  /// L'interrupteur de localisation, vu depuis le service.
  ///
  /// 🔴 C'EST ICI QUE SE TIENT LA PROMESSE « NON BALAYABLE » APPLICATION FERMÉE.
  /// La veille de `GeoService` vit dans l'isolate de l'application, qu'Android
  /// détruit dès qu'on balaie Alanya des tâches récentes. Ce service, lui,
  /// survit — c'est même toute sa raison d'être. Il reprend donc les deux gestes
  /// à son compte : reposer le rappel tant que la localisation est coupée,
  /// **et le retirer dès qu'elle revient**. Le second est le plus important :
  /// une notification non balayable dont plus personne ne s'occupe resterait
  /// affichée indéfiniment, à annoncer un problème déjà résolu.
  ///
  /// Renvoie `true` si la localisation est coupée — auquel cas il n'y a rien à
  /// relever, et surtout rien à attendre : sans ce contrôle, chaque cycle partait
  /// s'échouer pendant 45 secondes sur un GPS qui ne répondra pas.
  Future<bool> _policeLeRappel() async {
    final coupee = !await Geolocator.isLocationServiceEnabled();

    if (coupee) {
      await montreRappelLocalisationDepuisIsolate();
    } else {
      await retireRappelLocalisationDepuisIsolate();
    }

    // Le libellé du service n'est réécrit que sur changement d'état : le
    // rafraîchir à chaque cycle serait un appel de plateforme pour rien.
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    await _accordeLeService(prefs, coupee);

    return coupee;
  }

  /// Met la notification et la cadence d'accord avec la réalité.
  ///
  /// 🔴 LE DIRECT S'AFFICHE ICI AUSSI : application fermée, c'est la seule façon
  /// qu'a la personne de savoir que quelqu'un la suit.
  Future<void> _accordeLeService(SharedPreferences prefs, bool coupee) async {
    final direct = GeoService.directEnCours(prefs);
    if (_localisationCoupeeAuCyclePrecedent == coupee &&
        _directAuCyclePrecedent == (direct != null)) {
      return;
    }
    _localisationCoupeeAuCyclePrecedent = coupee;
    _directAuCyclePrecedent = direct != null;
    final minutes = prefs.getInt(GeoService.cleIntervalle) ?? 5;
    try {
      await FlutterForegroundTask.updateService(
        foregroundTaskOptions: GeoService.optionsService(direct != null
            ? Duration(seconds: direct.secondes)
            : Duration(minutes: minutes)),
        notificationTitle: coupee
            ? GeoService.titreServicePause
            : direct != null
                ? GeoService.titreServiceDirect
                : GeoService.titreServiceActif,
        notificationText: coupee
            ? GeoService.texteServicePause
            : direct != null
                ? GeoService.texteServiceDirect
                : GeoService.texteServiceActif(heartbeatMin: minutes),
      );
    } catch (e) {
      debugPrint('[GeoBackground] libellé du service inchangé : $e');
    }
  }

  Future<void> _releveEtEnvoie() async {
    if (await _policeLeRappel()) return;

    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 45),
      ),
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final intervalleMin = prefs.getInt(GeoService.cleIntervalle) ?? 5;

    final doitEnvoyer = await GeoService.doitEnregistrerEtEnvoyer(
      position.latitude,
      position.longitude,
      position.timestamp,
      seuilMetres: GeoService.seuilDeplacementMetresDefaut,
      heartbeatMin: intervalleMin,
    );

    if (!doitEnvoyer) return;

    await GeoService.sauvegarderDernierReleve(
      position.latitude,
      position.longitude,
      position.timestamp,
    );

    final releve = jsonEncode({
      'lat': position.latitude,
      'lon': position.longitude,
      'collectedAt': position.timestamp.toUtc().toIso8601String(),
    });

    // On écrit AVANT de tenter l'envoi : si l'envoi échoue, ou si le service est
    // tué au milieu, le relevé est déjà à l'abri.
    final file = prefs.getStringList(GeoService.cleFile) ?? <String>[];
    file.add(releve);
    while (file.length > GeoService.tailleMaxFile) {
      file.removeAt(0);
    }
    await prefs.setStringList(GeoService.cleFile, file);

    // Envoi au jeton d'accès EN PLACE, sans jamais le rafraîchir. Un échec
    // laisse simplement la file grandir ; l'application la videra.
    final token = await TokenStorage().accessToken;
    if (token == null) return;
    try {
      final r = await ApiClient().post(
          '/api/geo', jsonDecode(releve) as Map<String, dynamic>,
          bearer: token);
      await GeoService.retientDirect(prefs, r['direct']);
      await _accordeLeService(prefs, false);
      final restant = (prefs.getStringList(GeoService.cleFile) ?? <String>[])
        ..remove(releve);
      await prefs.setStringList(GeoService.cleFile, restant);
    } catch (e) {
      debugPrint('[GeoBackground] envoi différé : $e');
    }
  }
}
