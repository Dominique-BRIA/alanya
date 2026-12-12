import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/authed_api.dart';
import '../../core/version_app.dart';
import '../../l10n/app_localizations.dart';

/// CE QUE LA CONSOLE DEMANDE AU DÉMARRAGE (09/12/2026).
///
/// Une fois par lancement, depuis l'accueil : `GET /api/app/demarrage` rend
/// l'état de mise à jour de CETTE version et les fenêtres qui la visent
/// (serveur : `version-client.ts`, `fenetres-app.ts`).
///  - **obligatoire** : un écran plein, sans retour, « Mettre à jour » ;
///  - **conseillée** : une proposition, une seule fois par nouvelle version ;
///  - **fenêtres** : l'une après l'autre ; fermée, une fenêtre est notée vue.
///
/// Un échec réseau ne montre rien : on réessaiera au prochain lancement.
class DemarrageApplication {
  DemarrageApplication._();

  static bool _fait = false;
  static const _cleConseilleeVue = 'maj_conseillee_vue';

  static Future<void> verifier(BuildContext context, AuthedApi api) async {
    if (_fait) return;
    _fait = true;
    // L'accueil a d'autres choses à ouvrir d'abord (sauvegarde, liens).
    await Future<void>.delayed(const Duration(seconds: 3));
    Map<String, dynamic> d;
    try {
      d = await api.get('/api/app/demarrage');
    } catch (_) {
      _fait = false;
      return;
    }
    if (!context.mounted) return;
    final maj = (d['miseAJour'] as Map?)?.cast<String, dynamic>() ?? const {};
    final etat = maj['etat'] as String? ?? 'a_jour';

    if (etat == 'obligatoire') {
      await Navigator.of(context).push(MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => MiseAJourObligatoireScreen(miseAJour: maj),
      ));
      return;
    }

    // Venue du Play Store, l'application s'y met à jour d'elle-même ; notre
    // numéro le plus récent peut ne pas y être encore.
    if (etat == 'conseillee' && !VersionApp.duPlayStore) {
      await _proposerMiseAJour(context, maj);
      if (!context.mounted) return;
    }

    final fenetres = ((d['fenetres'] as List?) ?? const [])
        .whereType<Map>()
        .map((f) => f.cast<String, dynamic>())
        .toList();
    for (final f in fenetres) {
      if (!context.mounted) return;
      await _montrerFenetre(context, api, f, maj);
    }
  }

  static Future<void> _proposerMiseAJour(BuildContext context, Map<String, dynamic> maj) async {
    final dernier = maj['dernierBuild'];
    if (dernier is! int) return;
    // Rien à ouvrir pour ce téléphone (iPhone sans fiche App Store) : on ne
    // propose pas un bouton qui ne mènerait nulle part.
    if (lienMiseAJour(maj) == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getInt(_cleConseilleeVue) == dernier) return;
    if (!context.mounted) return;
    await prefs.setInt(_cleConseilleeVue, dernier);
    if (!context.mounted) return;
    final ouvrir = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.system_update_outlined),
        title: Text(tr(ctx, 'maj_conseillee_titre')),
        content: Text(tr(ctx, 'maj_conseillee_texte')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr(ctx, 'maj_plus_tard'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr(ctx, 'app_fenetre_mettre_a_jour'))),
        ],
      ),
    );
    if (ouvrir == true) await ouvrirMiseAJour(maj);
  }

  static Future<void> _montrerFenetre(
    BuildContext context,
    AuthedApi api,
    Map<String, dynamic> f,
    Map<String, dynamic> maj,
  ) async {
    /*
     * UN OU DEUX BOUTONS (11/12/2026, demande du user). Le serveur envoie la
     * liste `boutons` ; un serveur plus ancien n'envoie que `bouton`. Le
     * premier est le bouton plein, à droite ; le second, en texte, à sa gauche.
     * Un seul bouton dont l'action n'est pas « fermer » : on ajoute « Fermer »,
     * comme avant.
     */
    List<Map<String, dynamic>> boutons = [
      for (final b in (f['boutons'] as List?) ?? const [])
        if (b is Map) b.cast<String, dynamic>(),
    ];
    if (boutons.isEmpty) {
      boutons = [(f['bouton'] as Map?)?.cast<String, dynamic>() ?? const {}];
    }
    final premier = boutons.first;
    final second = boutons.length > 1 ? boutons[1] : null;

    String libelleDe(BuildContext ctx, Map<String, dynamic> b, {bool secondaire = false}) {
      final saisi = (b['libelle'] as String?)?.trim();
      if (saisi != null && saisi.isNotEmpty) return saisi;
      final action = b['action'] as String? ?? 'fermer';
      return tr(ctx, action == 'lien'
          ? 'app_fenetre_ouvrir'
          : action == 'mise_a_jour'
              ? 'app_fenetre_mettre_a_jour'
              : secondaire
                  ? 'maj_plus_tard'
                  : 'app_fenetre_ok');
    }

    // Le bouton touché : 0 le premier, 1 le second ; nul = fermée sans choix.
    final choisi = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(f['titre'] as String? ?? ''),
        content: SingleChildScrollView(child: Text(f['texte'] as String? ?? '')),
        actions: [
          if (second != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 1),
              child: Text(libelleDe(ctx, second, secondaire: true)),
            )
          else if ((premier['action'] as String? ?? 'fermer') != 'fermer')
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr(ctx, 'app_fenetre_fermer'))),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 0),
            child: Text(libelleDe(ctx, premier)),
          ),
        ],
      ),
    );
    unawaited(api.post('/api/app/fenetres/${f['id']}/vue', const {}).then((_) {}, onError: (_) {}));
    if (choisi == null) return;
    final b = choisi == 1 && second != null ? second : premier;
    final action = b['action'] as String? ?? 'fermer';
    final lien = b['lien'] as String?;
    if (action == 'lien' && lien != null) await _ouvrir(lien);
    if (action == 'mise_a_jour') await ouvrirMiseAJour(maj);
  }

  /// Le Play Store quand la console en a le lien, sinon la page de téléchargement.
  /// Sur iPhone : la fiche App Store, quand le serveur en donne le lien — un
  /// iPhone n'installe ni depuis le Play Store ni un APK.
  static Future<void> ouvrirMiseAJour(Map<String, dynamic> maj) async {
    final cible = lienMiseAJour(maj);
    if (cible != null) await _ouvrir(cible);
  }

  /// Le lien de mise à jour pour CE téléphone, ou `null`.
  static String? lienMiseAJour(Map<String, dynamic> maj) {
    if (Platform.isIOS) return maj['lienAppStore'] as String?;
    return lienPlayStore(maj) ??
        (VersionApp.duPlayStore ? null : maj['lienTelechargement'] as String?);
  }

  /// Le lien de la fiche Play Store : celui de la console, ou — dans la version
  /// du Play Store, qui n'a pas d'autre issue — celui que l'on connaît.
  static String? lienPlayStore(Map<String, dynamic> maj) =>
      (maj['lienPlayStore'] as String?) ??
      (VersionApp.duPlayStore ? VersionApp.ficheSurLePlayStore : null);

  /// La version du Play Store n'ouvre ni notre page de téléchargement ni un
  /// fichier d'application, même si une fenêtre de la console y mène.
  static bool _interdit(Uri uri) =>
      VersionApp.duPlayStore &&
      (uri.path.toLowerCase().endsWith('.apk') ||
          uri.path.toLowerCase().contains('/telecharger'));

  static Future<void> _ouvrir(String adresse) async {
    final uri = Uri.tryParse(adresse);
    if (uri == null || uri.scheme != 'https') return;
    if (_interdit(uri)) {
      await launchUrl(Uri.parse(VersionApp.ficheSurLePlayStore), mode: LaunchMode.externalApplication);
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// L'écran plein de la mise à jour obligatoire : on ne le quitte pas.
class MiseAJourObligatoireScreen extends StatelessWidget {
  const MiseAJourObligatoireScreen({super.key, required this.miseAJour});

  final Map<String, dynamic> miseAJour;

  @override
  Widget build(BuildContext context) {
    final message = (miseAJour['message'] as String?)?.trim();
    // Sur iPhone, ni Play Store ni APK : la fiche App Store seule, quand elle
    // existe (aligné sur Android le 11/12/2026).
    final ios = Platform.isIOS;
    final playStore = ios
        ? miseAJour['lienAppStore'] as String?
        : DemarrageApplication.lienPlayStore(miseAJour);
    final telechargement = ios || VersionApp.duPlayStore
        ? null
        : miseAJour['lienTelechargement'] as String?;
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(Icons.system_update_outlined, size: 64, color: Theme.of(context).colorScheme.primary),
                const SizedBox(height: 24),
                Text(
                  tr(context, 'maj_obligatoire_titre'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                Text(
                  message?.isNotEmpty == true ? message! : tr(context, 'maj_obligatoire_texte'),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 32),
                if (playStore != null)
                  FilledButton.icon(
                    onPressed: () => DemarrageApplication._ouvrir(playStore),
                    icon: const Icon(Icons.shop_outlined),
                    label: Text(tr(context, ios ? 'maj_app_store' : 'maj_play_store')),
                  ),
                if (playStore != null && telechargement != null) const SizedBox(height: 12),
                if (telechargement != null && playStore == null)
                  FilledButton.icon(
                    onPressed: () => DemarrageApplication._ouvrir(telechargement),
                    icon: const Icon(Icons.download_outlined),
                    label: Text(tr(context, 'maj_telecharger')),
                  ),
                if (telechargement != null && playStore != null)
                  OutlinedButton.icon(
                    onPressed: () => DemarrageApplication._ouvrir(telechargement),
                    icon: const Icon(Icons.download_outlined),
                    label: Text(tr(context, 'maj_telecharger')),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
