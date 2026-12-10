import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api_client.dart';
import '../../core/app_snackbar.dart';
import '../../core/token_storage.dart';
import '../../l10n/app_localizations.dart';
import '../../services/e2ee/e2ee_fournisseur.dart';
import '../../services/e2ee/e2ee_sauvegarde.dart' show IssueCode;
import '../auth/auth_controller.dart';
import '../auth/auth_repository.dart';

/// LE CODE DE RÉCUPÉRATION, POUR LES COMPTES D'AVANT (28/11/2026).
///
/// 🔴 JUMELLE DE `src/components/code-recuperation-unique.tsx` (web). Remplace
/// l'invitation « Gardez vos anciens messages » (12 mots) : un seul code pour
/// tout, décision du user.
///
///  ① un code d'avant, encore en clair : relié à la sauvegarde EN FOND, sans
///    rien montrer, puis haché par le serveur ;
///  ② pas de code, ou un code qu'on ne peut plus relier : cette fenêtre —
///    mot de passe, code neuf affiché, case « je l'ai noté » ;
///  ③ les 12 mots : ils ouvrent toujours ; le code s'ajoute par ① ou ②.
///
/// « Plus tard » la remet à sept jours.
class CodeRecuperationUnique {
  CodeRecuperationUnique._();

  static const _report = Duration(days: 7);
  static const _reprise = Duration(minutes: 1);
  static const _reprisesMax = 20;
  static bool _enCours = false;

  static String _cleReport(String moi) => 'code_unique_reporte_$moi';

  /// Le premier essai est attendu (une question à la fois, sur l'accueil) ;
  /// si la sauvegarde n'est pas encore ouverte ici, les suivants partent en
  /// fond, une fois par minute, une vingtaine de fois au plus.
  static Future<void> peutEtreProposer(BuildContext context) async {
    if (_enCours) return;
    _enCours = true;
    var enFond = false;
    try {
      final r = await _essayer(context);
      if (r == IssueCode.attendre && context.mounted) {
        enFond = true;
        unawaited(_reprendre(context).whenComplete(() => _enCours = false));
      }
    } finally {
      if (!enFond) _enCours = false;
    }
  }

  static Future<void> _reprendre(BuildContext context) async {
    for (var i = 0; i < _reprisesMax; i++) {
      await Future<void>.delayed(_reprise);
      if (!context.mounted) return;
      if (await _essayer(context) != IssueCode.attendre) return;
    }
  }

  static Future<IssueCode?> _essayer(BuildContext context) async {
    final pile = context.e2ee;
    final moi = context.read<AuthController>().user?.id;
    if (pile == null || moi == null) return null;
    final r = await pile.sauvegarde.relierCodeSiPossible(pile.compteId);
    if (r != IssueCode.aGenerer) return r;
    final prefs = await SharedPreferences.getInstance();
    final quand = prefs.getInt(_cleReport(moi));
    if (quand != null &&
        DateTime.now().millisecondsSinceEpoch - quand < _report.inMilliseconds) {
      return r;
    }
    if (!context.mounted) return r;
    final fait = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _FenetreCode(),
    );
    if (fait != true) {
      await prefs.setInt(_cleReport(moi), DateTime.now().millisecondsSinceEpoch);
    }
    return r;
  }
}

class _FenetreCode extends StatefulWidget {
  const _FenetreCode();

  @override
  State<_FenetreCode> createState() => _FenetreCodeState();
}

class _FenetreCodeState extends State<_FenetreCode> {
  final _mdp = TextEditingController();
  String? _code;
  bool _envoye = false;
  bool _note = false;
  bool _occupe = false;
  String? _erreur;
  // L'œil du champ : voir le mot de passe tapé avant de valider (10/12/2026).
  bool _masque = true;

  @override
  void dispose() {
    _mdp.dispose();
    super.dispose();
  }

  Future<void> _creer() async {
    // Un mot de passe ne se rogne pas : un espace en fait partie.
    final mdp = _mdp.text;
    if (mdp.isEmpty || _occupe) return;
    setState(() {
      _occupe = true;
      _erreur = null;
    });
    try {
      final token = await context.read<TokenStorage>().accessToken;
      if (token == null || !mounted) return;
      final res =
          await context.read<AuthRepository>().nouveauCodeRecuperation(token, mdp);
      if (!mounted) return;
      _mdp.clear();
      setState(() {
        _code = res.idRecuperation;
        _envoye = res.aAdresse;
      });
      // Relié tout de suite si la sauvegarde est ouverte ici ; sinon gardé en
      // mémoire pour la veille, le temps qu'elle s'ouvre.
      final pile = context.e2ee;
      if (pile != null) {
        unawaited(pile.sauvegarde.relierCodeNeuf(res.idRecuperation, pile.compteId, motDePasse: mdp));
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _erreur = e.message);
    } catch (_) {
      if (mounted) setState(() => _erreur = tr(context, 'server_unreachable'));
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = _code;
    return AlertDialog(
      icon: const Icon(Icons.key_outlined),
      title: Text(tr(context, 'code_unique_titre')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: code == null
              ? [
                  Text(tr(context, 'code_unique_texte')),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _mdp,
                    obscureText: _masque,
                    autofocus: true,
                    keyboardType: TextInputType.visiblePassword,
                    onSubmitted: (_) => _creer(),
                    decoration: InputDecoration(
                      labelText: tr(context, 'password'),
                      errorText: _erreur,
                      suffixIcon: IconButton(
                        icon: Icon(_masque ? Icons.visibility_off : Icons.visibility),
                        onPressed: () => setState(() => _masque = !_masque),
                      ),
                    ),
                  ),
                ]
              : [
                  Text(_envoye
                      ? '${tr(context, 'code_unique_note')} ${tr(context, 'recovery_id_envoye')}'
                      : tr(context, 'code_unique_note')),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      code.length == 10 ? "${code.substring(0, 5)} ${code.substring(5)}" : code,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 3,
                        fontFamily: "monospace",
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: code));
                      if (context.mounted) showAppSnackBar(tr(context, 'recovery_id_copied'));
                    },
                    icon: const Icon(Icons.copy_outlined, size: 18),
                    label: Text(tr(context, 'recovery_id_copy')),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _note,
                    onChanged: (v) => setState(() => _note = v ?? false),
                    title: Text(tr(context, 'recovery_id_confirm'),
                        style: const TextStyle(fontSize: 14)),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                ],
        ),
      ),
      actions: code == null
          ? [
              TextButton(
                onPressed: _occupe ? null : () => Navigator.pop(context, false),
                child: Text(tr(context, 'arch_plus_tard')),
              ),
              FilledButton(
                onPressed: _occupe ? null : _creer,
                child: Text(_occupe ? '…' : tr(context, 'code_unique_creer')),
              ),
            ]
          : [
              FilledButton(
                onPressed: _note ? () => Navigator.pop(context, true) : null,
                child: Text(tr(context, 'continue')),
              ),
            ],
    );
  }
}
