import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_localizations.dart';
import 'app_snackbar.dart';

/// LES PAGES LÉGALES (18/11/2026, exigence du Play Store).
///
/// Publiques sur web.alanya.cloud, modifiées depuis la console de gestion : le
/// téléphone n'en garde aucune copie, il ouvre toujours la version en vigueur.
class PagesLegales {
  PagesLegales._();

  /// Le site web d'Alanya (23/12/2026, demande du user) : alanyavox.com peut
  /// être abandonné à tout moment, web.alanya.cloud est le domaine qui reste.
  /// Les trois pages y répondent (vérifié le 23/12/2026 dans un navigateur).
  /// ⚠️ Pas api.alanya.cloud : il ne sert que le serveur, les pages y sont 404.
  static const base = 'https://web.alanya.cloud';
  static final confidentialite = Uri.parse('$base/confidentialite');
  static final conditions = Uri.parse('$base/conditions');
  static final suppressionCompte = Uri.parse('$base/suppression-compte');

  static Future<void> ouvrir(BuildContext context, Uri adresse) async {
    final echec = tr(context, 'action_failed');
    try {
      if (await launchUrl(adresse, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    showAppSnackBar(echec);
  }
}

/// LA CASE « J'ACCEPTE » AVANT DE CRÉER UN COMPTE (23/12/2026, demande du
/// user ; remplace la simple mention « En continuant, vous acceptez… » du
/// 18/11/2026).
///
/// « J'accepte les Conditions d'utilisation et la Politique de confidentialité »,
/// les deux titres étant des LIENS qui ouvrent la page en vigueur. Cocher la
/// case est un geste explicite : on ne peut plus créer de compte sans l'avoir
/// fait.
///
/// [erreur] : la case n'était pas cochée au moment de valider. Le message
/// s'affiche sous la case, en texte : la couleur seule ne suffit pas à le dire.
class CaseAcceptation extends StatefulWidget {
  const CaseAcceptation({
    super.key,
    required this.acceptee,
    required this.onChanged,
    this.erreur = false,
  });

  final bool acceptee;
  final ValueChanged<bool> onChanged;
  final bool erreur;

  @override
  State<CaseAcceptation> createState() => _CaseAcceptationState();
}

class _CaseAcceptationState extends State<CaseAcceptation> {
  late final TapGestureRecognizer _conditions;
  late final TapGestureRecognizer _confidentialite;

  @override
  void initState() {
    super.initState();
    _conditions = TapGestureRecognizer()
      ..onTap = () => PagesLegales.ouvrir(context, PagesLegales.conditions);
    _confidentialite = TapGestureRecognizer()
      ..onTap = () => PagesLegales.ouvrir(context, PagesLegales.confidentialite);
  }

  @override
  void dispose() {
    _conditions.dispose();
    _confidentialite.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lien = TextStyle(
      color: cs.primary,
      fontWeight: FontWeight.w600,
      decoration: TextDecoration.underline,
    );
    final phrase = '${tr(context, 'legal_jaccepte')} '
        '${tr(context, 'legal_conditions')} ${tr(context, 'legal_et')} '
        '${tr(context, 'legal_confidentialite')}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Toute la ligne coche la case, sauf les deux liens : un appui sur un
        // titre ouvre la page sans changer la case.
        InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => widget.onChanged(!widget.acceptee),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // La case porte la phrase entière pour le lecteur d'écran ;
                  // les deux liens restent atteignables à part, dans le texte.
                  Semantics(
                    label: phrase,
                    child: Checkbox(
                      value: widget.acceptee,
                      onChanged: (v) => widget.onChanged(v ?? false),
                      isError: widget.erreur && !widget.acceptee,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text.rich(
                        TextSpan(
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.45,
                            color: cs.onSurface,
                          ),
                          children: [
                            TextSpan(text: '${tr(context, 'legal_jaccepte')} '),
                            TextSpan(
                              text: tr(context, 'legal_conditions'),
                              style: lien,
                              recognizer: _conditions,
                            ),
                            TextSpan(text: ' ${tr(context, 'legal_et')} '),
                            TextSpan(
                              text: tr(context, 'legal_confidentialite'),
                              style: lien,
                              recognizer: _confidentialite,
                            ),
                            const TextSpan(text: '.'),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ),
        if (widget.erreur && !widget.acceptee)
          Padding(
            padding: const EdgeInsets.only(left: 48, top: 2),
            child: Text(
              tr(context, 'legal_requis'),
              style: TextStyle(fontSize: 12.5, color: cs.error),
            ),
          ),
      ],
    );
  }
}
