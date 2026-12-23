import 'package:country_flags/country_flags.dart';
import 'package:flutter/material.dart';

/// Le drapeau d'un pays, en IMAGE (23/12/2026, demande du user).
///
/// 🔴 PAS D'ÉMOJI. L'ancien `Pays.drapeau` composait deux « indicateurs
/// régionaux » Unicode : c'est un émoji, interdit comme pictogramme
/// d'interface, et il s'affiche en deux lettres (« CM ») sur les téléphones
/// dont la police n'a pas les drapeaux. Ici, c'est une image vectorielle du
/// paquet `country_flags` — la même collection (`flag-icons`) que le site,
/// donc les mêmes drapeaux des deux côtés.
///
/// Purement DÉCORATIF : le nom du pays est toujours écrit à côté, c'est lui que
/// lit le lecteur d'écran. Un code absent ou inconnu affiche un globe neutre au
/// lieu de laisser un trou dans l'alignement.
class DrapeauPays extends StatelessWidget {
  const DrapeauPays(this.iso2, {super.key, this.largeur = 24});

  /// Code ISO 3166-1 alpha-2 (« CM », « FR »), tel que le serveur le donne.
  final String? iso2;

  /// Les drapeaux sont au format 4:3 : la hauteur suit la largeur.
  final double largeur;

  @override
  Widget build(BuildContext context) {
    final hauteur = largeur * 3 / 4;
    final code = (iso2 ?? '').trim().toUpperCase();
    final repli = Icon(
      Icons.public,
      size: hauteur + 2,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return ExcludeSemantics(
      child: SizedBox(
        width: largeur,
        height: hauteur,
        child: RegExp(r'^[A-Z]{2}$').hasMatch(code)
            ? CountryFlag.fromCountryCode(
                code,
                fallback: Center(child: repli),
                theme: ImageTheme(
                  width: largeur,
                  height: hauteur,
                  shape: const RoundedRectangle(3),
                ),
              )
            : Center(child: repli),
      ),
    );
  }
}
