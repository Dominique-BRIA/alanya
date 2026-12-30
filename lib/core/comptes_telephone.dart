/// LES COMPTES GARDÉS SUR CE TÉLÉPHONE (11/12/2026).
///
/// Demande du user : comme sur Facebook, plusieurs comptes sur un même
/// téléphone. « Se déconnecter » GARDE le compte ici — on y revient avec son
/// seul mot de passe, messages compris ; « Dissocier » le RETIRE et le libère
/// pour un autre téléphone. Trois comptes au plus.
///
/// 🔴 CE QUI EST RANGÉ, ET POURQUOI CELA SUFFIT. La déconnexion d'avant
/// effaçait exactement ceci : quatre bases locales (messages, conversations,
/// appels, contacts) et cinq réglages (écrans en cache, noms donnés, langues
/// des correspondants, listes de contacts). C'est donc tout ce qui appartient
/// à un compte et que le suivant ne doit pas voir. On ne l'efface plus : on le
/// RANGE dans `comptes/<id>/`, et on le remet en place à la connexion de ce
/// compte-là.
///
/// ⚠️ LE COFFRE DES CLÉS N'EST PAS ICI : il est déjà rangé par compte
/// (`e2ee/<compte>/…`, voir `CoffreE2ee`), et la déconnexion ne le vide plus.
///
/// ⚠️ DÉPLACER PLUTÔT QUE NOMMER CHAQUE BASE PAR COMPTE. Les écrans ouvrent les
/// bases dès le démarrage, parfois avant que le compte ne soit connu ; les
/// fichiers actifs gardent donc leur nom, et seul l'instant du changement de
/// compte les déplace. Aucune migration : le compte connecté au moment de la
/// mise à jour possède déjà les fichiers actifs.
///
/// 🔴 LE REPÈRE « ACTIF » dit à qui appartiennent les fichiers en place. C'est
/// lui qui rend la reprise sûre après un arrêt brutal : à la connexion d'un
/// compte, des fichiers appartenant à un AUTRE sont d'abord rangés chez lui ;
/// des fichiers n'appartenant à personne sont effacés. Jamais un compte ne
/// s'ouvre sur les données d'un autre.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../features/contacts/contact_lists_repository.dart';
import '../models/auth_user.dart';
import 'cache_ecrans.dart';
import 'call_cache.dart';
import 'contact_cache.dart';
import 'conversation_cache.dart';
import 'memoire_langues.dart';
import 'message_cache.dart';
import 'noms_donnes.dart';

/// Un compte gardé sur ce téléphone : de quoi l'afficher et s'y reconnecter.
///
/// ⚠️ AUCUN SECRET : ni jeton ni mot de passe. Revenir demande le mot de passe.
class CompteGarde {
  const CompteGarde({
    required this.id,
    required this.nom,
    required this.numero,
    this.avatarUrl,
  });

  final String id;
  final String nom;

  /// Le numéro public : c'est l'identifiant envoyé à la connexion.
  final String numero;
  final String? avatarUrl;

  Map<String, dynamic> toJson() =>
      {'id': id, 'nom': nom, 'numero': numero, 'avatarUrl': avatarUrl};

  static CompteGarde? fromJson(Object? m) {
    if (m is! Map) return null;
    final id = m['id'], nom = m['nom'], numero = m['numero'];
    if (id is! String || numero is! String) return null;
    return CompteGarde(
      id: id,
      nom: nom is String && nom.isNotEmpty ? nom : numero,
      numero: numero,
      avatarUrl: m['avatarUrl'] as String?,
    );
  }
}

/// Le compte ouvert, en mémoire — pour les gardes qui ne peuvent pas attendre
/// une lecture (voir `PileE2ee.pour`). Nul quand personne n'est connecté.
class CompteActif {
  static String? id;
}

class ComptesTelephone {
  ComptesTelephone._();

  /// Décision du user (11/12/2026).
  static const maximum = 3;

  /// Change à chaque modification de la liste : les écrans s'y abonnent.
  static final version = ValueNotifier<int>(0);

  static const _cleListe = 'comptes_telephone';
  static const _cleActif = 'comptes_telephone.actif';

  /// Les bases du compte, et les fichiers que SQLite pose à côté.
  static const _bases = [
    'alanya_messages.db',
    'alanya_conversations.db',
    'alanya_calls.db',
    'alanya_contacts.db',
  ];
  static const _suffixes = ['', '-journal', '-wal', '-shm'];

  /// Les réglages du compte (préfixe ou clé exacte).
  static bool _reglageDuCompte(String k) =>
      k.startsWith('cache_ecran.') ||
      k == 'noms_donnes' ||
      k == 'langues_correspondants' ||
      k == 'langues_fixees' ||
      k == 'listes_contacts_cache';

  /// Une opération à la fois : ranger et reprendre déplacent les mêmes fichiers.
  static Future<void> _file = Future.value();
  static Future<T> _tour<T>(Future<T> Function() op) {
    final r = _file.then((_) => op());
    _file = r.then((_) {}, onError: (_) {});
    return r;
  }

  /* ══════════════ LA LISTE ══════════════ */

  static Future<List<CompteGarde>> liste() async {
    try {
      final brut = (await SharedPreferences.getInstance()).getString(_cleListe);
      if (brut == null) return const [];
      final l = jsonDecode(brut);
      if (l is! List) return const [];
      return l.map(CompteGarde.fromJson).whereType<CompteGarde>().toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _ecrireListe(List<CompteGarde> l) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _cleListe, jsonEncode(l.map((c) => c.toJson()).toList()));
    version.value++;
  }

  /// Vrai si un compte de plus ne peut pas être ajouté.
  static Future<bool> plein() async => (await liste()).length >= maximum;

  /// Ajoute le compte à la liste, ou met à jour son nom et sa photo.
  ///
  /// ⚠️ AU-DELÀ DU MAXIMUM, ON AJOUTE QUAND MÊME : la limite se contrôle AVANT la
  /// connexion (le bouton « Utiliser un autre compte »). Une connexion déjà
  /// accordée a lié le compte à ce téléphone ; l'oublier de la liste le
  /// rendrait invisible et impossible à dissocier d'ici.
  static Future<void> retenir(AuthUser u) async {
    try {
      final l = [...await liste()];
      final c = CompteGarde(
        id: u.id,
        nom: u.nomAffiche,
        numero: u.publicNumber,
        avatarUrl: u.avatarUrl,
      );
      final i = l.indexWhere((x) => x.id == u.id);
      if (i >= 0) {
        l[i] = c;
      } else {
        l.add(c);
      }
      await _ecrireListe(l);
    } catch (_) {}
  }

  /// Le compte connecté au démarrage : retenu dans la liste, et désigné
  /// propriétaire des fichiers en place s'ils n'en ont pas encore.
  ///
  /// ⚠️ C'EST LA SEULE « MIGRATION » : le compte connecté au moment de la mise à
  /// jour possède les fichiers actifs, il n'y a rien à déplacer.
  static Future<void> adopter(AuthUser u) async {
    await retenir(u);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_cleActif) == null) {
        await prefs.setString(_cleActif, u.id);
      }
    } catch (_) {}
  }

  /// Retire le compte de ce téléphone : de la liste, et ce qui était rangé.
  ///
  /// ⚠️ LE COFFRE DES CLÉS EST L'AFFAIRE DE L'APPELANT (`oublierCetAppareil`).
  static Future<void> retirer(String id) => _tour(() async {
        try {
          final l = (await liste()).where((c) => c.id != id).toList();
          await _ecrireListe(l);
          // Les fichiers en place (déjà vidés par l'appelant) ne sont plus à
          // lui : la prochaine connexion les effacera.
          final prefs = await SharedPreferences.getInstance();
          if (prefs.getString(_cleActif) == id) await prefs.remove(_cleActif);
        } catch (_) {}
        try {
          final d = await _dossier(id);
          if (await d.exists()) await d.delete(recursive: true);
        } catch (e) {
          debugPrint('[comptes] rangement de $id non effacé : $e');
        }
      });

  /// Efface tout ce que ce téléphone garde du compte [id], ouvert ou rangé,
  /// et le retire de la liste (voir `EffacementDistant`).
  static Future<void> effacer(String id) async {
    await _tour(() async {
      final prefs = await SharedPreferences.getInstance();
      // Ses fichiers sont en place, et non dans son rangement.
      if (prefs.getString(_cleActif) == id) await _toutEffacer();
    });
    await retirer(id);
  }

  /* ══════════════ RANGER, REPRENDRE ══════════════ */

  static Future<Directory> _dossier(String id) async =>
      Directory(p.join(await getDatabasesPath(), 'comptes', id));

  static Future<void> _fermerBases() async {
    await MessageCache.fermer();
    await ConversationCache.fermer();
    await CallCache.fermer();
    await ContactCache.fermer();
  }

  /// Ce que la déconnexion d'avant faisait : tout effacer. Le repli quand le
  /// rangement échoue — mieux vaut perdre le cache que le montrer au suivant.
  static Future<void> _toutEffacer() async {
    try {
      await MessageCache.clear();
      await ConversationCache.clear();
      await CallCache.clear();
      await ContactCache.clear();
    } catch (_) {}
    await _oublierReglages();
  }

  /// Retire les réglages du compte, en mémoire comme sur le téléphone.
  static Future<void> _oublierReglages() async {
    await ContactListsRepository.oublierCache();
    await CacheEcrans.clear();
    await NomsDonnes.vider();
    await MemoireLangues.clear();
  }

  /// Range les données du compte [id] dans `comptes/<id>/`. Ne lève jamais.
  ///
  /// ⚠️ LE TEMPS RÉEL DOIT ÊTRE COUPÉ AVANT : un message reçu pendant le
  /// rangement rouvrirait une base vide à sa place. Ce ne serait pas une fuite
  /// — un fichier sans propriétaire est effacé à la connexion suivante — mais
  /// ce message manquerait au compte.
  static Future<void> ranger(String id) => _tour(() => _ranger(id));

  static Future<void> _ranger(String id) async {
    try {
      await _fermerBases();
      final d = await _dossier(id);
      await d.create(recursive: true);
      final racine = await getDatabasesPath();
      for (final b in _bases) {
        for (final s in _suffixes) {
          final f = File(p.join(racine, '$b$s'));
          if (!await f.exists()) continue;
          final cible = File(p.join(d.path, '$b$s'));
          if (await cible.exists()) await cible.delete();
          await f.rename(cible.path);
        }
      }

      final prefs = await SharedPreferences.getInstance();
      final reglages = <String, Object?>{
        for (final k in prefs.getKeys().where(_reglageDuCompte))
          k: prefs.get(k),
      };
      await File(p.join(d.path, 'reglages.json'))
          .writeAsString(jsonEncode(reglages), flush: true);
      await _oublierReglages();
      await prefs.remove(_cleActif);
    } catch (e) {
      debugPrint('[comptes] rangement de $id impossible, cache effacé : $e');
      await _fermerBases();
      await _toutEffacer();
      try {
        await (await SharedPreferences.getInstance()).remove(_cleActif);
      } catch (_) {}
    }
  }

  /// Remet en place les données du compte [id], s'il en avait de rangées.
  /// Rend vrai si le compte a retrouvé son rangement (ou l'avait déjà en
  /// place) : c'est un retour, pas une première connexion ici.
  static Future<bool> reprendre(String id) => _tour(() => _reprendre(id));

  static Future<bool> _reprendre(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final actif = prefs.getString(_cleActif);
    if (actif == id) return true;
    // Des fichiers d'un AUTRE compte sont en place (arrêt brutal pendant un
    // changement) : on les range chez lui d'abord.
    if (actif != null) await _ranger(actif);

    var retrouve = false;
    try {
      await _fermerBases();
      final racine = await getDatabasesPath();
      final d = await _dossier(id);
      retrouve = await d.exists();
      // Ce qui reste en place n'appartient à personne : effacé, jamais montré.
      for (final b in _bases) {
        for (final s in _suffixes) {
          final f = File(p.join(racine, '$b$s'));
          if (await f.exists()) await f.delete();
        }
      }
      await _oublierReglages();
      if (retrouve) {
        for (final b in _bases) {
          for (final s in _suffixes) {
            final f = File(p.join(d.path, '$b$s'));
            if (await f.exists()) await f.rename(p.join(racine, '$b$s'));
          }
        }
        final fr = File(p.join(d.path, 'reglages.json'));
        if (await fr.exists()) {
          final m = jsonDecode(await fr.readAsString());
          if (m is Map) {
            for (final e in m.entries) {
              final k = e.key, v = e.value;
              if (k is! String || !_reglageDuCompte(k)) continue;
              if (v is String) await prefs.setString(k, v);
              if (v is bool) await prefs.setBool(k, v);
              if (v is int) await prefs.setInt(k, v);
              if (v is double) await prefs.setDouble(k, v);
              if (v is List) await prefs.setStringList(k, v.whereType<String>().toList());
            }
          }
        }
        await d.delete(recursive: true);
        await NomsDonnes.charger();
        MemoireLangues.relire();
      }
    } catch (e) {
      debugPrint('[comptes] reprise de $id incomplète : $e');
    }
    await prefs.setString(_cleActif, id);
    return retrouve;
  }
}
