import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/api_client.dart';
import '../../../core/app_snackbar.dart';
import '../../../core/token_storage.dart';
import '../../../l10n/app_localizations.dart';
import '../../../theme/alanya_theme.dart';
import '../../../widgets/back_app_bar.dart';
import '../../auth/auth_repository.dart';
import '../../../services/e2ee/e2ee_fournisseur.dart';

/// `Réglages ▸ Récupération du compte` : revoir son identifiant, ou ajouter une
/// adresse après coup.
///
/// 🔴 CET ÉCRAN EXISTE PARCE QU'UN IDENTIFIANT PERDU = UN COMPTE PERDU.
/// Il n'était montré qu'une fois, à l'inscription. Deux recours sont offerts
/// ici, et ils ne se remplacent pas : revoir le code (pour le renoter), et
/// ajouter une adresse (pour ne plus en dépendre). L'identifiant reste valable
/// après l'ajout d'une adresse.
class RecuperationScreen extends StatefulWidget {
  const RecuperationScreen({super.key});

  @override
  State<RecuperationScreen> createState() => _RecuperationScreenState();
}

class _RecuperationScreenState extends State<RecuperationScreen> {
  bool _chargement = false;

  /// L'identifiant, une fois la biométrie franchie. Nul tant qu'il n'a pas été
  /// demandé — il n'est JAMAIS chargé d'avance.
  String? _idRecuperation;
  /// Le code neuf n'a pas pu être relié ici : la sauvegarde n'y est pas ouverte.
  bool _attenteSauvegarde = false;
  bool _aAdresse = false;
  bool _etatCharge = false;

  @override
  void initState() {
    super.initState();
    _chargerEtat();
  }

  /// Ce que le compte possède, SANS demander le secret.
  ///
  /// ⚠️ Passe par `/api/me`, qui ne rend qu'un booléen. Appeler la route qui
  /// rend l'identifiant juste pour savoir s'il existe le ferait transiter et
  /// journaliser à chaque ouverture de cet écran, pour rien.
  Future<void> _chargerEtat() async {
    try {
      final token = await context.read<TokenStorage>().accessToken;
      if (token == null || !mounted) return;
      final moi = await context.read<AuthRepository>().me(token);
      if (!mounted) return;
      setState(() {
        _aAdresse = (moi.email ?? "").isNotEmpty;
        _etatCharge = true;
      });
    } catch (_) {
      if (mounted) setState(() => _etatCharge = true);
    }
  }

  /// GÉNÈRE un nouveau code, mot de passe à l'appui (28/11/2026).
  ///
  /// 🔴 ON NE PEUT PLUS LE REVOIR : il ouvre aussi la sauvegarde des messages,
  /// et le serveur n'en garde que l'empreinte. Le code neuf remplace l'ancien,
  /// puis il est relié à la sauvegarde (serrure « code ») — tout de suite si
  /// elle est ouverte ici, sinon dès qu'elle s'y ouvrira.
  Future<void> _generer() async {
    final mdp = await _demanderTexte(
      titre: tr(context, 'recovery_id_generer'),
      corps: tr(context, 'recovery_id_generer_texte'),
      libelle: tr(context, 'password'),
      clavier: TextInputType.visiblePassword,
      masque: true,
    );
    if (mdp == null || !mounted) return;

    setState(() => _chargement = true);
    try {
      final token = await context.read<TokenStorage>().accessToken;
      if (token == null || !mounted) return;
      final res =
          await context.read<AuthRepository>().nouveauCodeRecuperation(token, mdp);
      if (!mounted) return;
      setState(() {
        _idRecuperation = res.idRecuperation;
        _aAdresse = res.aAdresse;
        _attenteSauvegarde = false;
      });
      final pile = context.e2ee;
      if (pile != null) {
        final relie =
            await pile.sauvegarde.relierCodeNeuf(res.idRecuperation, pile.compteId, motDePasse: mdp);
        if (!relie) {
          final archive = await pile.sauvegarde.aUneArchive();
          if (mounted) setState(() => _attenteSauvegarde = archive);
        }
      }
    } on ApiException catch (e) {
      showAppSnackBar(e.message);
    } catch (_) {
      if (mounted) showAppSnackBar(tr(context, 'server_unreachable'));
    } finally {
      if (mounted) setState(() => _chargement = false);
    }
  }

  Future<void> _copier() async {
    final id = _idRecuperation;
    if (id == null) return;
    await Clipboard.setData(ClipboardData(text: id));
    if (!mounted) return;
    showAppSnackBar(tr(context, 'recovery_id_copied'));
  }

  /// Pose ou REMPLACE l'adresse, en trois temps : mot de passe, nouvelle
  /// adresse, code de confirmation.
  ///
  /// ⚠️ LE MOT DE PASSE EST DEMANDÉ EN PREMIER, avant même la nouvelle adresse.
  /// Le demander en dernier ferait saisir une adresse pour rien à qui ne s'en
  /// souvient pas — et surtout, l'ordre dit clairement que c'est le compte qu'on
  /// s'apprête à toucher, pas un simple réglage.
  Future<void> _ajouterAdresse() async {
    final aDejaUneAdresse = _aAdresse;

    final motDePasse = await _demanderTexte(
      titre: aDejaUneAdresse
          ? tr(context, 'change_email_title')
          : tr(context, 'add_email_title'),
      corps: tr(context, 'email_password_prompt'),
      libelle: tr(context, 'password'),
      clavier: TextInputType.text,
      masque: true,
    );
    if (motDePasse == null || !mounted) return;

    final email = await _demanderTexte(
      titre: aDejaUneAdresse
          ? tr(context, 'change_email_title')
          : tr(context, 'add_email_title'),
      corps: aDejaUneAdresse
          ? tr(context, 'change_email_body')
          : tr(context, 'add_email_body'),
      libelle: tr(context, 'email'),
      clavier: TextInputType.emailAddress,
    );
    if (email == null || !mounted) return;

    setState(() => _chargement = true);
    try {
      final token = await context.read<TokenStorage>().accessToken;
      if (token == null || !mounted) return;
      await context
          .read<AuthRepository>()
          .demanderAjoutEmail(token, email, motDePasse);
      if (!mounted) return;
      setState(() => _chargement = false);

      final code = await _demanderTexte(
        titre: tr(context, 'confirmation'),
        corps: tr(context, 'code_sent_to').replaceFirst('{email}', email),
        libelle: tr(context, 'enter_code'),
        clavier: TextInputType.number,
        longueurMax: 6,
      );
      if (code == null || !mounted) return;

      setState(() => _chargement = true);
      await context.read<AuthRepository>().confirmerAjoutEmail(token, email, code);
      if (!mounted) return;
      showAppSnackBar(tr(context, 'add_email_done'));
      // L'état est REDEMANDÉ au serveur plutôt que deviné : c'est lui qui a
      // écrit l'adresse, et c'est lui qui dit ce que le compte porte désormais.
      await _chargerEtat();
    } on ApiException catch (e) {
      showAppSnackBar(e.message);
    } catch (_) {
      showAppSnackBar(tr(context, 'server_unreachable'));
    } finally {
      if (mounted) setState(() => _chargement = false);
    }
  }

  Future<String?> _demanderTexte({
    required String titre,
    required String corps,
    required String libelle,
    required TextInputType clavier,
    int? longueurMax,
    /// Saisie masquée — pour le mot de passe, qui transite par ce même dialogue.
    bool masque = false,
  }) async {
    final ctrl = TextEditingController();
    final saisie = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(titre),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(corps, style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 16),
            TextField(
              controller: ctrl,
              keyboardType: clavier,
              obscureText: masque,
              maxLength: longueurMax,
              autofocus: true,
              decoration: InputDecoration(
                labelText: libelle,
                counterText: "",
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(),
            child: Text(tr(d, 'cancel')),
          ),
          TextButton(
            onPressed: () {
              final v = masque ? ctrl.text : ctrl.text.trim();
              if (v.isEmpty) return;
              Navigator.of(d).pop(v);
            },
            child: Text(tr(d, 'continue')),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return saisie;
  }

  @override
  Widget build(BuildContext context) {
    final muted = mutedOf(context, Colors.black54);
    final id = _idRecuperation;

    return Scaffold(
      appBar: backAppBar(context, tr(context, 'security_recovery_id')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (id != null) ...[
              Text(
                tr(context, 'recovery_id_nouveau'),
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 20),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  id.length == 10 ? "${id.substring(0, 5)} ${id.substring(5)}" : id,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 3,
                    fontFamily: "monospace",
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: _copier,
                icon: const Icon(Icons.copy_outlined, size: 18),
                label: Text(tr(context, 'recovery_id_copy')),
              ),
              if (_aAdresse)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    tr(context, 'recovery_id_envoye'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: muted, fontSize: 13),
                  ),
                ),
              if (_attenteSauvegarde)
                Text(
                  tr(context, 'recovery_id_attente'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted, fontSize: 13),
                ),
            ] else ...[
              Text(
                tr(context, 'recovery_id_generer_texte'),
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: _chargement ? null : _generer,
                icon: const Icon(Icons.key_outlined),
                label: Text(tr(context, 'recovery_id_generer')),
              ),
            ],

            const SizedBox(height: 32),
            const Divider(),
            const SizedBox(height: 8),

            // Adresse du compte : l'AJOUTER quand il n'en a pas, la REMPLACER
            // quand il en a une.
            //
            // ⚠️ Proposé dans LES DEUX cas depuis le 25/08/2026. L'entrée était
            // masquée pour un compte déjà pourvu, parce que le serveur refusait
            // alors le remplacement ; il l'accepte désormais sous mot de passe,
            // et le besoin est réel — on perd l'accès à une boîte, on en ouvre
            // une autre, et le compte doit pouvoir suivre.
            if (_etatCharge)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.alternate_email),
                title: Text(tr(
                    context, _aAdresse ? 'security_change_email' : 'security_add_email')),
                subtitle: Text(tr(context,
                    _aAdresse ? 'security_change_email_sub' : 'security_add_email_sub')),
                trailing: const Icon(Icons.chevron_right),
                onTap: _chargement ? null : _ajouterAdresse,
              ),
          ],
        ),
      ),
    );
  }
}
