import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../l10n/app_localizations.dart';

import '../../../core/api_client.dart';
import '../../../core/app_snackbar.dart';
import '../../../theme/alanya_theme.dart';
import '../../../widgets/back_app_bar.dart';
import '../auth_repository.dart';
import 'otp_screen.dart';
import 'setup_screen.dart';
import '../../../core/erreur_lisible.dart';
import '../../../core/pages_legales.dart';

/// Étape 1 : saisie de l'email pour recevoir le code de confirmation.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  bool _loading = false;

  /// La case « J'accepte les conditions… » (23/12/2026). Décochée au départ :
  /// l'accord doit être un geste, pas un état par défaut.
  bool _conditionsAcceptees = false;

  /// On a tenté de continuer sans cocher : le message s'affiche sous la case.
  bool _erreurConditions = false;

  /// Vrai si la case est cochée ; sinon, montre pourquoi on ne continue pas.
  bool _conditionsOk() {
    if (_conditionsAcceptees) return true;
    setState(() => _erreurConditions = true);
    return false;
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final formulaireOk = _formKey.currentState!.validate();
    if (!_conditionsOk() || !formulaireOk) return;
    setState(() => _loading = true);
    final email = _emailCtrl.text.trim();
    try {
      await context.read<AuthRepository>().register(email);
      if (!context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => OtpScreen(email: email)),
      );
    } catch (e) {
      // `messageDErreur` traite déjà `ApiException` — et traduit ses refus à
      // code connu (30/12/2026) au lieu de montrer le message français du
      // serveur. Deux branches identiques n'avaient plus de raison d'être.
      if (!mounted) return;
      showAppSnackBar(messageDErreur(context, e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Inscription SANS adresse.
  ///
  /// ⚠️ Le formulaire n'est PAS validé ici : ce chemin ignore le champ, et le
  /// valider refuserait de continuer à cause d'une adresse à moitié tapée que
  /// l'utilisateur vient justement de renoncer à donner.
  ///
  /// Le compte est créé immédiatement — il n'y a pas de code à confirmer — et
  /// l'on enchaîne sur le profil.
  ///
  /// 🔴 L'IDENTIFIANT DE RÉCUPÉRATION EST PRÉSENTÉ À LA FIN, après le profil et
  /// le mot de passe (demande du user, 25/08/2026). Il l'était auparavant juste
  /// ici, avant le mot de passe. Le raisonnement d'alors — « le montrer après
  /// laisserait croire l'inscription finie » — se retournait en fait contre
  /// lui : intercalé au milieu, le code arrivait avant que le compte soit
  /// utilisable, et l'écran était traversé comme une étape de plus. Il est
  /// désormais la dernière chose que voit l'utilisateur, une fois qu'il n'a
  /// plus rien à faire.
  ///
  /// ⚠️ C'est `SetupScreen` qui le montre, et c'est voulu : il est le seul à
  /// savoir quand l'inscription est réellement terminée — le mot de passe posé
  /// et la session obtenue.
  Future<void> _sansEmail() async {
    // Les conditions valent pour les deux chemins d'inscription.
    if (!_conditionsOk()) return;
    final confirme = await _confirmerSansEmail();
    if (!confirme || !mounted) return;

    setState(() => _loading = true);
    try {
      final res = await context.read<AuthRepository>().registerSansEmail();
      if (!context.mounted) return;
      final id = res.idRecuperation;
      if (id == null) {
        // Serveur plus ancien, qui ne connaît pas encore l'inscription sans
        // adresse : on le dit plutôt que d'enchaîner sur un écran vide et de
        // laisser un compte sans aucun moyen de reprise.
        showAppSnackBar(tr(context, 'server_unreachable'));
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SetupScreen(
            setupToken: res.setupToken,
            publicNumber: res.publicNumber,
            // Transporté jusqu'au bout du parcours : c'est `SetupScreen` qui
            // le présentera, une fois le compte réellement utilisable.
            idRecuperation: id,
          ),
        ),
      );
    } catch (e) {
      // `messageDErreur` traite déjà `ApiException` — et traduit ses refus à
      // code connu (30/12/2026) au lieu de montrer le message français du
      // serveur. Deux branches identiques n'avaient plus de raison d'être.
      if (!mounted) return;
      showAppSnackBar(messageDErreur(context, e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Demande confirmation AVANT de créer le compte.
  ///
  /// Renoncer à l'adresse a une conséquence que l'utilisateur ne peut pas
  /// deviner depuis un simple bouton : il n'aura qu'un code, et le perdre lui
  /// coûtera son compte. Le dire après la création aurait été trop tard.
  Future<bool> _confirmerSansEmail() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(tr(d, 'no_email_title')),
        content: Text(tr(d, 'no_email_body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: Text(tr(d, 'cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(d).pop(true),
            child: Text(tr(d, 'no_email_confirm')),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: backAppBar(context, tr(context, 'register')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 8),
                Text(
                  tr(context, 'register_question'),
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  tr(context, 'register_hint'),
                  style: TextStyle(color: mutedOf(context, Colors.black54)),
                ),
                const SizedBox(height: 24),
                TextFormField(
                  controller: _emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  decoration: InputDecoration(
                    labelText: tr(context, 'email'),
                    prefixIcon: const Icon(Icons.email_outlined),
                  ),
                  validator: (v) {
                    final value = (v ?? "").trim();
                    if (value.isEmpty) return tr(context, 'email_required');
                    if (!value.contains("@") || !value.contains(".")) {
                      return tr(context, 'email_invalid');
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 18),
                // Les conditions et la confidentialité, avant de créer le
                // compte : une case à cocher, obligatoire pour les deux
                // chemins (23/12/2026 ; une simple mention depuis le
                // 18/11/2026, exigence du Play Store).
                CaseAcceptation(
                  acceptee: _conditionsAcceptees,
                  erreur: _erreurConditions,
                  onChanged: (v) => setState(() {
                    _conditionsAcceptees = v;
                    if (v) _erreurConditions = false;
                  }),
                ),
                const SizedBox(height: 14),
                ElevatedButton(
                  onPressed: _loading ? null : _submit,
                  child: _loading
                      ? const SizedBox(
                          height: 22,
                          width: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(tr(context, 'receive_code')),
                ),
                const SizedBox(height: 8),
                /*
                 * Second chemin, VOLONTAIREMENT SECONDAIRE.
                 *
                 * L'adresse reste le meilleur choix — elle se retrouve, un code
                 * noté sur un papier se perd — donc elle garde le bouton plein
                 * et ce chemin n'est qu'un lien. Le rendre aussi visible que
                 * l'autre pousserait vers l'option la plus fragile ceux qui
                 * cliquent le premier bouton venu.
                 */
                TextButton(
                  onPressed: _loading ? null : _sansEmail,
                  child: Text(tr(context, 'no_email_link')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
