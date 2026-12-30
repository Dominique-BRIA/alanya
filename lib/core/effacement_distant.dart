import 'dart:async';

import 'package:flutter/foundation.dart';

import '../features/chat/envois_persistes.dart';
import '../features/status/statuts_persistes.dart';
import '../services/e2ee/e2ee_coffre.dart';
import 'api_client.dart';
import 'comptes_telephone.dart';
import 'device_registry.dart';
import 'media_cache.dart';
import 'outbox.dart';
import 'stockage_local.dart';

/// EFFACER CE COMPTE DE CE TÉLÉPHONE, SUR ORDRE (30/12/2026, réunion).
///
/// L'administration peut bloquer un compte et faire effacer ce que ses
/// appareils gardent de lui. L'ordre attend au serveur : ce téléphone le relève
/// au démarrage, avant une connexion et quand sa session est fermée, puis
/// confirme. Il est donc suivi même si le téléphone était éteint, et même pour
/// un compte gardé ici mais déconnecté.
///
/// ⚠️ LE SERVEUR DÉCIDE, LE TÉLÉPHONE N'INVENTE RIEN : sans réponse, ou en cas
/// de doute, rien n'est effacé — une perte à tort ne se rattrape pas.
///
/// ⚠️ LES FICHIERS QUE LA PERSONNE A ENREGISTRÉS ELLE-MÊME dans sa galerie ou
/// ses téléchargements ne sont plus à l'application : ils restent.
class EffacementDistant {
  EffacementDistant._();

  /// Raison portée par `session_revoked` quand l'ordre vient de partir.
  static const raison = "effacement";

  /// Raison d'un blocage simple, sans effacement.
  static const raisonBlocage = "blocage";

  static ApiClient? _api;
  static void init(ApiClient api) => _api = api;

  /// Les comptes que ce téléphone doit effacer. Vide sans réponse claire.
  static Future<List<String>> ordres({List<String> effaces = const []}) async {
    final api = _api;
    if (api == null) return const [];
    try {
      final r = await api.post(
        '/api/appareils/effacements',
        {
          'deviceId': await DeviceRegistry.instance.deviceId(),
          if (effaces.isNotEmpty) 'effaces': effaces,
        },
        delai: const Duration(seconds: 6),
      );
      return comptesDe(r);
    } catch (_) {
      return const [];
    }
  }

  /// La liste de la réponse, ou rien si elle n'a pas la forme attendue.
  @visibleForTesting
  static List<String> comptesDe(Map<String, dynamic> r) {
    final l = r['comptes'];
    return l is List ? l.whereType<String>().where((s) => s.isNotEmpty).toList() : const [];
  }

  /// Relève les ordres et les exécute. [fermer] est appelé pour le compte
  /// ouvert en ce moment, afin que l'écran revienne à la connexion.
  ///
  /// Rend vrai si le compte ouvert a été effacé.
  static Future<bool> appliquer({
    String? Function()? ouvert,
    Future<void> Function()? fermer,
  }) async {
    final comptes = await ordres();
    if (comptes.isEmpty) return false;
    var courant = false;
    for (final id in comptes) {
      if (fermer != null && ouvert?.call() == id) {
        courant = true;
        await fermer();
      }
      // APRÈS la fermeture : tant que la session vit, elle peut réécrire.
      await ComptesTelephone.effacer(id);
      try {
        await CoffreE2ee(id).oublier();
      } catch (_) {}
    }
    await _viderFichiers();
    await ordres(effaces: comptes);
    return courant;
  }

  /// Ce qui n'est pas rangé par compte : médias déjà ouverts, envois, messages
  /// et statuts en attente, copies temporaires.
  ///
  /// ⚠️ LES MÉDIAS D'UN AUTRE COMPTE GARDÉ ICI PARTENT AUSSI : le cache leur est
  /// commun. Ils se retéléchargent à l'ouverture ; rien n'est perdu.
  static Future<void> _viderFichiers() async {
    for (final f in <Future<void> Function()>[
      MediaCache.clear,
      EnvoisPersistes.toutOublier,
      StatutsPersistes.toutOublier,
      Outbox.vider,
      () => StockageLocal.viderTemporaires(tout: true),
    ]) {
      try {
        await f();
      } catch (e) {
        debugPrint('[effacement] $e');
      }
    }
  }
}
