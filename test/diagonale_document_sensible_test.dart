// L'EMPREINTE SUR LA DIAGONALE D'UNE PHOTO SENSIBLE (29/12/2026).
//
// Dans l'aperçu seulement. Elle doit tenir ENTIÈRE sur l'image, quelle que soit
// sa forme : un code coupé ne se recherche pas.

import 'dart:math';

import 'package:alanya/core/signature_document.dart';
import 'package:alanya/features/chat/screens/visionneuse_document_sensible.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final code = SignatureSortie.codeEnBlocs('3f9a0c1e5b7d2a4468cc19de70b3a1f5');

  test('le code se lit en huit blocs de quatre', () {
    expect(code, '3F9A 0C1E 5B7D 2A44 68CC 19DE 70B3 A1F5');
  });

  test("le texte entier tient sur l'image, en portrait, paysage et carré", () {
    for (final s in const [
      Size(360, 640),
      Size(360, 200),
      Size(300, 300),
      Size(80, 60),
    ]) {
      const unite = 20.0; // largeur du texte à la taille 1
      final t = Diagonale.taillePour(s, unite);
      final angle = atan2(s.height, s.width);
      // Le rectangle du texte, tourné, doit rester dans l'image.
      final l = t * unite, h = t * 1.2;
      expect(l * cos(angle) + h * sin(angle), lessThanOrEqualTo(s.width),
          reason: '$s en largeur');
      expect(l * sin(angle) + h * cos(angle), lessThanOrEqualTo(s.height),
          reason: '$s en hauteur');
    }
  });

  test('jamais démesurée sur un grand écran', () {
    expect(Diagonale.taillePour(const Size(3000, 2000), 20), Diagonale.tailleMax);
  });

  testWidgets('elle se peint, même avant que la photo soit décodée',
      (tester) async {
    for (final s in const [Size.zero, Size(200, 300)]) {
      await tester.pumpWidget(Center(
        child: SizedBox.fromSize(
          size: s,
          child: CustomPaint(foregroundPainter: Diagonale(code)),
        ),
      ));
      expect(tester.takeException(), isNull);
    }
  });
}
