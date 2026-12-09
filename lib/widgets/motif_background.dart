import 'package:flutter/material.dart';
import '../theme/alanya_theme.dart';

/// Fond décoratif réutilisant le motif africain d'Alanya, avec un voile
/// par-dessus pour garder le contenu lisible.
///
/// Mode Nuit — d'après le système visuel : le motif habille les surfaces
/// immersives (fil de discussion, en-têtes) sous un **dégradé descendant**,
/// mais les listes et les écrans de réglages restent en surfaces pleines,
/// « sans bruit derrière le texte » → passer [plainInDark] à `true`.
/// Le mode clair n'est pas affecté par [plainInDark].
class MotifBackground extends StatelessWidget {
  const MotifBackground({
    super.key,
    required this.child,
    this.overlayOpacity = 0.88,
    this.plainInDark = false,
  });

  final Widget child;
  final double overlayOpacity;
  final bool plainInDark;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final surfaces = surfacesOf(context);

    // Une variante SANS motif (aucune aujourd'hui : Noir et Blanc ont repris
    // celui du site le 10/12/2026). Le test porte sur `avecMotif`, pas sur la
    // luminosité ni sur le nom du thème : chaque variante décide dans sa
    // propre extension.
    //
    // `plainInDark` : en sombre (Nuit, Noir), le motif s'efface derrière les
    // listes et les réglages.
    if (!surfaces.avecMotif || (dark && plainInDark)) {
      return Stack(
        children: [
          Positioned.fill(child: ColoredBox(color: surfaces.fond)),
          child,
        ],
      );
    }

    // Noir et Blanc : les images et les voiles du site (`motif-noir.png` sous
    // un voile noir à 78 %, `motif-blanc.png` sous un voile blanc à 90 %).
    if (surfaces.variante == VarianteTheme.noir || surfaces.variante == VarianteTheme.blanc) {
      final noir = surfaces.variante == VarianteTheme.noir;
      return Stack(
        children: [
          Positioned.fill(
            child: Image.asset(
              noir ? "assets/images/motif_noir.png" : "assets/images/motif_blanc.png",
              repeat: ImageRepeat.repeat,
              errorBuilder: (_, __, ___) => ColoredBox(color: surfaces.fond),
            ),
          ),
          Positioned.fill(
            child: ColoredBox(
              color: noir ? Colors.black.withValues(alpha: 0.78) : Colors.white.withValues(alpha: 0.9),
            ),
          ),
          child,
        ],
      );
    }

    if (dark) {
      // Motif « doux » sous un dégradé descendant : lisible en haut,
      // contraste renforcé en bas (là où arrivent les bulles).
      return Stack(
        children: [
          Positioned.fill(
            child: Image.asset(
              "assets/images/motif_nuit_doux.png",
              repeat: ImageRepeat.repeat,
              errorBuilder: (_, __, ___) => ColoredBox(color: surfaces.fond),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    surfaces.fond.withValues(alpha: 0.45),
                    surfaces.fond.withValues(alpha: 0.82),
                  ],
                ),
              ),
            ),
          ),
          child,
        ],
      );
    }

    // Mode clair : motif terre cuite + voile crème (inchangé).
    return Stack(
      children: [
        Positioned.fill(
          child: Image.asset(
            "assets/images/motif_bg.png",
            repeat: ImageRepeat.repeat,
            errorBuilder: (_, __, ___) =>
                const ColoredBox(color: AlanyaColors.cream),
          ),
        ),
        Positioned.fill(
          child: ColoredBox(
            color: AlanyaColors.cream.withValues(alpha: overlayOpacity),
          ),
        ),
        child,
      ],
    );
  }
}
