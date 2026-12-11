/// LES COMPTES DE CE TÉLÉPHONE : la liste après la déconnexion, le changement
/// de compte depuis Profil et Paramètres, et « Dissocier » devant chacun
/// (demande du user, 11/12/2026 — voir `ComptesTelephone`).
///
/// 🔴 DEUX GESTES QUE L'ÉCRAN DOIT RENDRE DISTINCTS. Se déconnecter GARDE le
/// compte ici : il apparaît dans cette liste, et son mot de passe suffit pour
/// revenir. Dissocier le RETIRE du téléphone et le libère pour un autre. La
/// phrase d'explication en bas de la liste le dit, et chaque ligne porte son
/// bouton « Dissocier ».
///
/// ⚠️ LE MOT DE PASSE EST VÉRIFIÉ AVANT DE QUITTER LE COMPTE OUVERT : la
/// connexion au compte visé est demandée d'abord. Un mot de passe faux laisse
/// donc l'utilisateur là où il était, avec le message d'erreur dans la fenêtre.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/alanya_id_formatter.dart';
import '../../core/api_client.dart';
import '../../core/app_snackbar.dart';
import '../../core/comptes_telephone.dart';
import '../../core/erreur_lisible.dart';
import '../../l10n/app_localizations.dart';
import '../../services/e2ee/e2ee_coffre.dart';
import '../../theme/alanya_theme.dart';
import '../../widgets/avatar_circle.dart';
import '../auth/auth_controller.dart';
import '../auth/auth_repository.dart';
import '../auth/screens/login_screen.dart';
import '../auth/screens/register_screen.dart';
import '../auth/screens/restauration_screen.dart';
import '../auth/screens/welcome_screen.dart';
import '../settings/dissocier_telephone.dart';

/// Ce que montre l'application sans session : la liste des comptes gardés
/// s'il y en a, l'accueil sinon.
class EcranSansSession extends StatelessWidget {
  const EcranSansSession({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: ComptesTelephone.version,
      builder: (_, __, ___) => FutureBuilder<List<CompteGarde>>(
        future: ComptesTelephone.liste(),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Scaffold(
                body: Center(child: CircularProgressIndicator()));
          }
          return snap.data!.isEmpty
              ? const WelcomeScreen()
              : const ComptesTelephoneScreen();
        },
      ),
    );
  }
}

/// La liste des comptes de ce téléphone.
///
/// Sans session (après la déconnexion), c'est l'écran d'entrée. Connecté
/// (depuis Paramètres), le compte ouvert est marqué, et « Ajouter un compte »
/// remplace « Utiliser un autre compte ».
class ComptesTelephoneScreen extends StatelessWidget {
  const ComptesTelephoneScreen({super.key, this.connecte = false});

  final bool connecte;

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final ouvert = connecte ? auth.user?.id : null;
    final muet = themed(context,
        light: AlanyaColors.grey600, dark: AlanyaColors.craie2);
    return Scaffold(
      appBar: connecte
          ? AppBar(title: Text(tr(context, 'comptes_titre')))
          : null,
      body: SafeArea(
        child: ValueListenableBuilder<int>(
          valueListenable: ComptesTelephone.version,
          builder: (_, __, ___) => FutureBuilder<List<CompteGarde>>(
            future: ComptesTelephone.liste(),
            builder: (context, snap) {
              final comptes = snap.data ?? const <CompteGarde>[];
              return ListView(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
                children: [
                  if (!connecte) ...[
                    const SizedBox(height: 16),
                    Text(
                      tr(context, 'comptes_titre'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 22, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      tr(context, 'comptes_deconnecte'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14, color: muet),
                    ),
                    if (auth.messageDeconnexion != null)
                      _Bandeau(texte: auth.messageDeconnexion!),
                    const SizedBox(height: 24),
                  ],
                  for (final c in comptes)
                    LigneCompte(
                      compte: c,
                      ouvert: c.id == ouvert,
                      onTap: c.id == ouvert
                          ? null
                          : () => ouvrirCompteGarde(context, c),
                      onDissocier: () => c.id == ouvert
                          ? dissocierCeTelephone(context)
                          : dissocierCompteGarde(context, c),
                    ),
                  const SizedBox(height: 20),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.person_add_alt_1_outlined),
                    label: Text(tr(context,
                        connecte ? 'comptes_ajouter' : 'comptes_autre')),
                    onPressed: () => utiliserUnAutreCompte(context),
                  ),
                  if (!connecte)
                    TextButton(
                      onPressed: () => _siPlace(context, () {
                        Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => const RegisterScreen()));
                      }),
                      child: Text(tr(context, 'comptes_creer')),
                    ),
                  const SizedBox(height: 20),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline, size: 18, color: muet),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr(context, 'comptes_explication'),
                          style: TextStyle(fontSize: 13, color: muet),
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Pourquoi la session s'est fermée, quand ce n'est pas l'utilisateur.
class _Bandeau extends StatelessWidget {
  const _Bandeau({required this.texte});
  final String texte;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: AlanyaColors.gold.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              const Icon(Icons.info_outline,
                  size: 20, color: AlanyaColors.gold),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(texte, style: const TextStyle(fontSize: 13))),
            ],
          ),
        ),
      );
}

/// Une ligne de compte : photo, nom, numéro, et « Dissocier ».
class LigneCompte extends StatelessWidget {
  const LigneCompte({
    super.key,
    required this.compte,
    required this.ouvert,
    required this.onTap,
    required this.onDissocier,
  });

  final CompteGarde compte;
  final bool ouvert;
  final VoidCallback? onTap;
  final VoidCallback onDissocier;

  @override
  Widget build(BuildContext context) {
    final muet = themed(context,
        light: AlanyaColors.grey600, dark: AlanyaColors.craie2);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      leading: AvatarCircle(
          name: compte.nom, avatarUrl: compte.avatarUrl, radius: 24),
      title: Text(compte.nom,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(
        ouvert
            ? tr(context, 'comptes_ouvert')
            : formatAlanyaId(compte.numero),
        style: TextStyle(
            color: ouvert ? accentOf(context) : muet, fontSize: 13),
      ),
      onTap: onTap,
      trailing: TextButton(
        onPressed: onDissocier,
        child: Text(tr(context, 'comptes_dissocier'),
            style: TextStyle(color: dangerOf(context))),
      ),
    );
  }
}

/// Le volet « Changer de compte », ouvert depuis le Profil.
Future<void> ouvrirChangementDeCompte(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (volet) {
      final ouvert = volet.read<AuthController>().user?.id;
      return SafeArea(
        child: FutureBuilder<List<CompteGarde>>(
          future: ComptesTelephone.liste(),
          builder: (_, snap) {
            final comptes = snap.data ?? const <CompteGarde>[];
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(tr(volet, 'comptes_changer'),
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  for (final c in comptes)
                    LigneCompte(
                      compte: c,
                      ouvert: c.id == ouvert,
                      onTap: c.id == ouvert
                          ? null
                          : () {
                              Navigator.pop(volet);
                              ouvrirCompteGarde(context, c);
                            },
                      onDissocier: () {
                        Navigator.pop(volet);
                        c.id == ouvert
                            ? dissocierCeTelephone(context)
                            : dissocierCompteGarde(context, c);
                      },
                    ),
                  ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    leading: CircleAvatar(
                      radius: 24,
                      backgroundColor:
                          accentOf(volet).withValues(alpha: 0.12),
                      child: Icon(Icons.add, color: accentOf(volet)),
                    ),
                    title: Text(tr(volet, 'comptes_ajouter')),
                    onTap: () {
                      Navigator.pop(volet);
                      utiliserUnAutreCompte(context);
                    },
                  ),
                ],
              ),
            );
          },
        ),
      );
    },
  );
}

/// Lance [suite] s'il reste de la place pour un compte ; sinon le dit.
Future<void> _siPlace(BuildContext context, VoidCallback suite) async {
  if (await ComptesTelephone.plein()) {
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(tr(c, 'comptes_plein',
            {'n': '${ComptesTelephone.maximum}'})),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(tr(c, 'ok'))),
        ],
      ),
    );
    return;
  }
  suite();
}

/// « Utiliser un autre compte » / « Ajouter un compte » : l'écran de connexion.
///
/// ⚠️ CONNECTÉ, ON SE DÉCONNECTE D'ABORD (le compte reste gardé) : l'écran de
/// connexion ouvre une nouvelle session, et l'application n'en tient qu'une.
Future<void> utiliserUnAutreCompte(BuildContext context) async {
  await _siPlace(context, () async {
    final auth = context.read<AuthController>();
    final nav = Navigator.of(context, rootNavigator: true);
    if (auth.status == AuthStatus.authenticated) {
      nav.popUntil((r) => r.isFirst);
      await auth.logout();
    }
    unawaited(nav.push(
        MaterialPageRoute(builder: (_) => const LoginScreen())));
  });
}

/// Demande le mot de passe du compte, et l'essaie avec [essai] sans fermer la
/// fenêtre : une erreur s'affiche dessous. Rend le résultat et le mot de passe.
Future<({T valeur, String mdp})?> _demanderMotDePasse<T>(
  BuildContext context, {
  required String titre,
  String? texte,
  required String action,
  bool danger = false,
  required Future<T> Function(String mdp) essai,
}) {
  final ctrl = TextEditingController();
  var masque = true, enCours = false;
  String? erreur;
  return showDialog<({T valeur, String mdp})>(
    context: context,
    barrierDismissible: false,
    builder: (c) => StatefulBuilder(builder: (c, maj) {
      Future<void> valider() async {
        if (ctrl.text.isEmpty || enCours) return;
        maj(() {
          enCours = true;
          erreur = null;
        });
        try {
          final v = await essai(ctrl.text);
          if (c.mounted) Navigator.pop(c, (valeur: v, mdp: ctrl.text));
        } on ApiException catch (e) {
          maj(() => erreur = e.message);
        } catch (e) {
          if (c.mounted) maj(() => erreur = messageDErreur(c, e));
        } finally {
          if (c.mounted) maj(() => enCours = false);
        }
      }

      return AlertDialog(
        title: Text(titre),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (texte != null) ...[
              Text(texte, style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: ctrl,
              obscureText: masque,
              autofocus: true,
              onSubmitted: (_) => valider(),
              decoration: InputDecoration(
                labelText: tr(c, 'password'),
                prefixIcon: const Icon(Icons.lock_outline),
                errorText: erreur,
                errorMaxLines: 3,
                suffixIcon: IconButton(
                  icon: Icon(
                      masque ? Icons.visibility : Icons.visibility_off),
                  tooltip: tr(c, masque ? 'comptes_voir_mdp' : 'comptes_cacher_mdp'),
                  onPressed: () => maj(() => masque = !masque),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: enCours ? null : () => Navigator.pop(c),
            child: Text(tr(c, 'cancel')),
          ),
          TextButton(
            onPressed: enCours ? null : valider,
            child: enCours
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : Text(action,
                    style: danger
                        ? TextStyle(color: dangerOf(c))
                        : null),
          ),
        ],
      );
    }),
  ).whenComplete(ctrl.dispose);
}

/// Ouvre un compte gardé : son mot de passe, puis la bascule.
///
/// 🔴 L'ORDRE : connexion au compte visé (le mot de passe est vérifié), PUIS
/// déconnexion du compte ouvert (gardé), PUIS ouverture de la nouvelle
/// session. Le compte ouvert n'est quitté qu'une fois l'autre accordé.
Future<void> ouvrirCompteGarde(BuildContext context, CompteGarde c) async {
  final repo = context.read<AuthRepository>();
  final auth = context.read<AuthController>();
  final nav = Navigator.of(context, rootNavigator: true);
  final r = await _demanderMotDePasse(
    context,
    titre: tr(context, 'comptes_mdp_titre', {'nom': c.nom}),
    action: tr(context, 'comptes_mdp_ouvrir'),
    essai: (mdp) => repo.login(identifier: c.numero, password: mdp),
  );
  if (r == null) return;
  nav.popUntil((x) => x.isFirst);
  if (auth.status == AuthStatus.authenticated) await auth.logout();
  final retrouve = await auth.completeLogin(r.valeur);
  // Un compte qui ne retrouve rien ici (rangement perdu) reprend son archive,
  // comme à une première connexion.
  if (!retrouve) {
    unawaited(nav.push(MaterialPageRoute(
        builder: (_) => RestaurationScreen(motDePasse: r.mdp))));
  }
}

/// Dissocie un compte gardé mais NON ouvert.
///
/// ⚠️ SON MOT DE PASSE EST DEMANDÉ : le serveur ne libère un compte que sur une
/// session de ce compte, et quelqu'un qui tient le téléphone ne doit pas
/// pouvoir dissocier le compte d'un autre. La session ouverte pour l'occasion
/// est fermée aussitôt (la dissociation coupe les sessions du téléphone).
///
/// Mêmes étapes que `dissocierCeTelephone` : le serveur libère, l'identité de
/// chiffrement est retirée, puis le téléphone oublie tout du compte.
Future<void> dissocierCompteGarde(BuildContext context, CompteGarde c) async {
  final repo = context.read<AuthRepository>();
  final fait = tr(context, 'comptes_dissoc_fait', {'nom': c.nom});
  final r = await _demanderMotDePasse(
    context,
    titre: tr(context, 'comptes_dissoc_q', {'nom': c.nom}),
    texte: tr(context, 'comptes_dissoc_body'),
    action: tr(context, 'comptes_dissocier'),
    danger: true,
    essai: (mdp) async {
      try {
        final s = await repo.login(identifier: c.numero, password: mdp);
        await repo.dissocierAvecJeton(s.accessToken);
        final coffre = CoffreE2ee(c.id);
        if (await coffre.dejaPublie()) {
          try {
            await repo.retirerCleAppareil(
                s.accessToken, await coffre.deviceId());
          } catch (_) {}
        }
        try {
          await repo.logout(s.refreshToken);
        } catch (_) {}
      } on ApiException catch (e) {
        // Déjà lié à un AUTRE téléphone (dissocié d'ailleurs, puis ouvert
        // là-bas) : il n'est plus à ce téléphone, il n'y a qu'à l'oublier.
        if (e.code != 'TELEPHONE_DEJA_ASSOCIE') rethrow;
      }
      return true;
    },
  );
  if (r == null) return;
  try {
    await CoffreE2ee(c.id).oublier();
  } catch (_) {}
  await ComptesTelephone.retirer(c.id);
  showAppSnackBar(fait);
}
