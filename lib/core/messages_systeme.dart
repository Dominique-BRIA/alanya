import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../l10n/app_localizations.dart';
import 'noms_donnes.dart';

/// MESSAGES SYSTÈME — ceux que le serveur dépose dans une conversation et qui
/// s'affichent centrés, sans appartenir à personne.
///
/// 🔴 LE MOBILE AFFICHAIT LEUR JSON BRUT (signalé sur device le 30/08/2026 :
/// « le message json qui s'affiche dans le groupe n'est pas formaté »). Le
/// serveur enregistre `{"code":"member_added","target":"…","actor":"…"}` et
/// attend du client qu'il compose la phrase ; le web le faisait
/// (`src/i18n/messages-systeme.ts`), le mobile affichait `m.content` tel quel.
///
/// **Ce fichier est le MIROIR Dart du module web**, et doit le rester : mêmes
/// codes, mêmes paramètres, mêmes replis. Un code ajouté d'un seul côté
/// donnerait deux comportements pour un même message en base.
///
/// Pourquoi le texte n'est pas figé en base, côté serveur :
///   - chacun lit l'application dans SA langue, et une phrase enregistrée en
///     français resterait française pour tout le monde ;
///   - certains avis ne disent pas la même chose selon qui lit — celui qui a
///     bloqué ne lit pas la même phrase que celui qui a été bloqué.

/// Lit la charge d'un message système, ou `null` si ce n'en est pas une.
///
/// ⚠️ Un message système ANCIEN porte une phrase en clair, pas du JSON : c'est
/// le cas de « Messages éphémères activés · 24 heures », déposé par le serveur
/// WebSocket. Ne pas le reconnaître ici est normal — l'appelant l'affiche alors
/// tel quel, ce qui reste juste.
Map<String, dynamic>? _lireCharge(String? contenu) {
  if (contenu == null) return null;
  final debut = contenu.trimLeft();
  if (!debut.startsWith("{")) return null;
  try {
    final objet = jsonDecode(debut);
    if (objet is! Map) return null;
    final carte = Map<String, dynamic>.from(objet);
    return carte["code"] is String ? carte : null;
  } catch (_) {
    // Un contenu qui commence par « { » sans être du JSON valide n'est pas une
    // charge : on le rend à l'appelant, qui l'affichera tel quel.
    return null;
  }
}

String _texte(dynamic valeur) => valeur is String ? valeur : "";

/// Compose la phrase à afficher pour un message système.
///
/// [monId] sert aux avis dont la formulation dépend du lecteur.
///
/// Renvoie une chaîne VIDE pour un code inconnu — un client plus ancien que le
/// serveur. C'est délibéré et c'est la règle du web : on n'invente pas de
/// phrase, et on ne montre surtout pas le JSON. L'appelant masque la bulle.
/// Vrai si [contenu] est la charge d'un AVIS SYSTÈME (`{"code": …}`).
///
/// 🔴 EXISTE PARCE QUE LE TYPE NE SUFFIT PAS À LES RECONNAÎTRE. La liste des
/// discussions reçoit le type du dernier message sous forme de NOMBRE
/// (`lastMessageType`), et le serveur range tout ce qui n'est ni texte ni média
/// sous le 2 — que `_typeToString` traduit par « FILE ». Un avis système arrive
/// donc étiqueté « FILE », et un test sur `type == "SYSTEM"` ne se déclenche
/// JAMAIS : c'est ce qui laissait le JSON brut s'afficher dans la liste
/// (« {"code":"member_added",…} »), défaut signalé par le user le 01/09/2026.
///
/// On reconnaît donc l'avis à sa CHARGE, pas à son étiquette. `CONTACT` et
/// `LOCATION` portent aussi du JSON, mais sans clé `code` : ils ne passent pas
/// ici et gardent leur aperçu habituel.
bool estAvisSysteme(String? contenu) => _lireCharge(contenu) != null;

String composerMessageSysteme(
  BuildContext context,
  String? contenu,
  String? monId, {
  String? auteurId,
}) {
  final charge = _lireCharge(contenu);
  // Pas une charge : une phrase en clair d'une version antérieure. Mieux vaut
  // une phrase figée dans une seule langue qu'une bulle vide.
  if (charge == null) return contenu ?? "";

  // LE NOM QUE J'AI DONNÉ L'EMPORTE (29/12/2026) : l'avis porte le nom du
  // profil, et disait « Mbinkeu Carlos » dans une discussion titrée « NANA
  // Carlos ». [auteurId] (l'expéditeur du message) sert aux avis d'avant, sans
  // identifiants.
  String nom(dynamic id, dynamic nomDuProfil) =>
      NomsDonnes.nomPour(id is String ? id : null, _texte(nomDuProfil));
  final acteur = nom(charge["actorId"] ?? auteurId, charge["actor"]);
  // Parti ou entré de lui-même : l'expéditeur du message est la personne nommée.
  final deLuiMeme = _texte(charge["actor"]).isEmpty;
  final cible =
      nom(charge["targetId"] ?? (deLuiMeme ? auteurId : null), charge["target"]);

  switch (charge["code"] as String) {
    case "blocked_notice":
      // Le même message, lu des deux côtés, ne dit pas la même chose.
      final jeSuisLeBloqueur =
          monId != null && _texte(charge["blockerId"]) == monId;
      final modele = tr(context,
          jeSuisLeBloqueur ? 'system_you_blocked' : 'system_you_were_blocked');
      return modele.replaceFirst(
          "{name}",
          jeSuisLeBloqueur
              ? nom(charge["blockedId"], charge["blockedName"])
              : nom(charge["blockerId"], charge["blockerName"]));

    case "member_added":
      return tr(context, 'system_member_added')
          .replaceFirst("{target}", cible)
          .replaceFirst("{actor}", acteur);

    case "member_removed":
      return tr(context, 'system_member_removed')
          .replaceFirst("{target}", cible)
          .replaceFirst("{actor}", acteur);

    case "member_left":
      // Un départ volontaire ne nomme personne d'autre : pas d'auteur.
      return tr(context, 'system_member_left')
          .replaceFirst("{target}", cible);

    // Entré par le lien du groupe (18/11/2026) ; avec `actor` quand un admin
    // a accepté sa demande (groupe privé).
    case "member_joined_link":
      return (deLuiMeme
              ? tr(context, 'system_member_joined_link')
              : tr(context, 'system_member_joined_link_approved')
                  .replaceFirst("{actor}", acteur))
          .replaceFirst("{target}", cible);

    // Groupes chiffrés (lot 7, chapitre 36).
    case "e2ee_active":
      return tr(context, 'system_e2ee_active')
          .replaceFirst("{actor}", acteur);

    case "e2ee_cle_changee":
      return tr(context, 'system_e2ee_cle_changee')
          .replaceFirst("{actor}", acteur);

    // « X a fait une capture d'écran » (29/10/2026).
    case "capture_ecran":
      return tr(context, 'system_capture_ecran')
          .replaceFirst("{actor}", acteur);

    // Un numéro relié à l'API (30/12/2026) : son logiciel lit la discussion.
    case "numero_logiciel":
      return tr(context, 'system_numero_logiciel')
          .replaceFirst("{actor}", acteur);

    default:
      return "";
  }
}
