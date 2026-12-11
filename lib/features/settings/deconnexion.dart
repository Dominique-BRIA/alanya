/// SE DÉCONNECTER, avec les mêmes gardes depuis les réglages et depuis le profil.
///
/// ⚠️ UNE SEULE DÉFINITION. L'écran Profil avait son propre bouton, qui
/// déconnectait sans rien demander — ni confirmation, ni l'avertissement sur
/// les messages chiffrés sans sauvegarde que les réglages, eux, affichaient.
/// Deux chemins vers le même geste doivent avoir les mêmes gardes.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/e2ee/e2ee_fournisseur.dart';
import '../../theme/alanya_theme.dart';
import '../auth/auth_controller.dart';

/// Se déconnecter : la session se ferme, le compte RESTE sur ce téléphone.
///
/// 🔴 CHANGÉ LE 11/12/2026 (comptes multiples, décision du user). Se
/// déconnecter quittait l'appareil : identité de chiffrement retirée, coffre
/// vidé, messages effacés. Désormais l'identité reste publiée, le coffre reste
/// plein et les messages sont rangés à part (`ComptesTelephone`) : on revient
/// avec son seul mot de passe, et les messages reçus entre-temps se
/// déchiffrent au retour. Quitter le téléphone, c'est « Dissocier ».
///
/// ⚠️ LES ÉCRANS OUVERTS PAR-DESSUS L'ACCUEIL SONT FERMÉS D'ABORD : sans cela,
/// Paramètres ou Profil restaient affichés au-dessus de la liste des comptes.
Future<void> seDeconnecter(BuildContext context) async {
  final auth = context.read<AuthController>();
  Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
  await auth.logout();
}

/// Quitter CE téléphone pour de bon : identité de chiffrement retirée du
/// serveur, coffre vidé, messages effacés, compte retiré de la liste.
///
/// Pour un compte qui disparaît (suppression). « Dissocier » a son propre
/// chemin, qui libère d'abord le compte au serveur (`dissocier_telephone.dart`).
///
/// ⚠️ LA PILE ET LE CONTRÔLEUR SONT LUS AVANT TOUT `await` : l'écran qui
/// appelle peut disparaître pendant le retrait.
Future<void> quitterCeTelephone(BuildContext context) async {
  final pile = context.e2ee;
  final auth = context.read<AuthController>();
  await pile?.service.oublierCetAppareil();
  await auth.logout(garder: false);
}

/// Avertit si des messages chiffrés vont être perdus ; `true` = continuer.
///
/// 🔴 ON AVERTIT SI LA SAUVEGARDE MANQUE, et c'est le seul moment où cela sert
/// encore. Quitter l'appareil efface le coffre et purge le cache — deux
/// décisions justes — et les enveloppes sont acquittées : l'historique chiffré
/// disparaît, sans que rien ne le dise.
///
/// ⚠️ ON AVERTIT, ON N'EMPÊCHE PAS. Se déconnecter est un geste de sécurité :
/// quelqu'un qui quitte un poste partagé doit pouvoir le faire tout de suite.
///
/// ⚠️ ET SEULEMENT S'IL Y A QUELQUE CHOSE À PERDRE. Un avertissement qui
/// s'affiche à tout le monde à chaque fois cesse d'être lu.
///
/// Partagé avec « Dissocier ce téléphone » (`dissocier_telephone.dart`), qui
/// quitte l'appareil de la même façon et perd la même chose.
Future<bool> confirmerPerteChiffree(
  BuildContext context, {
  required String action,
}) async {
  final pile = context.e2ee;
  if (pile == null || pile.fil.conversationsChiffrees() == 0) return true;
  final coffre = await pile.sauvegarde.lireCoffre();
  if (coffre.serrures.isNotEmpty || !context.mounted) return true;
  final quandMeme = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Vos messages chiffrés seront perdus'),
      content: const Text(
        'Vous avez des conversations chiffrées et aucune '
        'sauvegarde. En quittant cet appareil, ces messages '
        'seront définitivement perdus : ils ne vivent que sur '
        'cet appareil, et personne — nous compris — ne peut '
        'les retrouver.',
        style: TextStyle(fontSize: 13),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Annuler'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(c, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return quandMeme == true;
}

/// ⚠️ PLUS D'AVERTISSEMENT DE PERTE ICI : se déconnecter ne perd plus rien
/// (voir [seDeconnecter]). Il reste sur « Dissocier », qui, lui, efface.
Future<void> confirmerDeconnexion(BuildContext context) async {
  final danger = themed(
    context,
    light: Colors.red,
    dark: AlanyaColors.erreurNuit,
  );
  await showDialog<void>(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(tr(context, 'set_logout_q')),
      content: Text(tr(context, 'set_logout_body')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr(context, 'cancel')),
        ),
        TextButton(
          onPressed: () {
            Navigator.pop(context);
            seDeconnecter(context);
          },
          child: Text(
            tr(context, 'set_logout_action'),
            style: TextStyle(color: danger),
          ),
        ),
      ],
    ),
  );
}
