import 'package:flutter/material.dart';

import '../core/lignes_message.dart';
import '../core/whatsapp_text.dart';

/// Le texte d'un message, avec ses listes et ses citations alignées
/// (14/12/2026) : la puce reste à gauche, et une ligne trop longue revient
/// sous le texte, jamais sous la puce.
///
/// [spans] transforme un morceau de texte en fragments stylés ; par défaut, la
/// mise en forme ordinaire. Les mentions passent par là.
class TexteEnLignes extends StatelessWidget {
  const TexteEnLignes(
    this.texte, {
    super.key,
    required this.style,
    this.spans,
  });

  final String texte;
  final TextStyle style;
  final List<InlineSpan> Function(String morceau)? spans;

  List<InlineSpan> _fragments(String morceau) =>
      spans?.call(morceau) ??
      spansWhatsApp(morceau, tailleBase: style.fontSize ?? 14);

  Widget _riche(String morceau) =>
      Text.rich(TextSpan(children: _fragments(morceau)), style: style);

  @override
  Widget build(BuildContext context) {
    final blocs = decouperLignes(texte);
    // Le cas courant garde exactement l'affichage d'avant.
    if (blocs.every((b) => b.genre == GenreBloc.texte)) return _riche(texte);

    // Les retraits suivent la taille de texte choisie sur le téléphone.
    final echelle = MediaQuery.textScalerOf(context).scale(1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [for (final b in blocs) _bloc(b, echelle)],
    );
  }

  Widget _bloc(BlocMessage b, double echelle) {
    switch (b.genre) {
      case GenreBloc.texte:
        return _riche(b.texte);
      case GenreBloc.puce:
        return _avecMarque('•', b.texte, 14 * echelle);
      case GenreBloc.numero:
        return _avecMarque(b.numero, b.texte, 22 * echelle);
      case GenreBloc.citation:
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.only(left: 8),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                  color: (style.color ?? Colors.grey).withValues(alpha: 0.45),
                  width: 3),
            ),
          ),
          child: _riche(b.texte),
        );
    }
  }

  Widget _avecMarque(String marque, String contenu, double largeur) => Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Largeur MINIMALE : un grand numéro pousse le texte, sans être coupé.
          ConstrainedBox(
            constraints: BoxConstraints(minWidth: largeur),
            child: Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Text(marque, style: style),
            ),
          ),
          Flexible(child: _riche(contenu)),
        ],
      );
}
