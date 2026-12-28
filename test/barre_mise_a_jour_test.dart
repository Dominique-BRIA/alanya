import 'package:alanya/widgets/chargement.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> poser(WidgetTester t, bool visible) => t.pumpWidget(
      MaterialApp(home: Scaffold(body: BarreMiseAJour(visible: visible))));
  final barre = find.byType(LinearProgressIndicator);

  testWidgets('réponse rapide : la barre ne se montre jamais', (t) async {
    await poser(t, true);
    await t.pump(const Duration(milliseconds: 1900));
    expect(barre, findsNothing);
    await poser(t, false);
    await t.pump(const Duration(seconds: 5));
    expect(barre, findsNothing);
  });

  testWidgets('réponse lente : elle arrive après 2 s, puis part', (t) async {
    await poser(t, true);
    await t.pump(const Duration(milliseconds: 2100));
    expect(barre, findsOneWidget);
    await poser(t, false);
    await t.pump(const Duration(milliseconds: 300));
    expect(barre, findsNothing);
  });

  testWidgets("le délai repart à zéro à chaque mise à jour", (t) async {
    await poser(t, true);
    await t.pump(const Duration(milliseconds: 1500));
    await poser(t, false);
    await poser(t, true);
    await t.pump(const Duration(milliseconds: 1500));
    expect(barre, findsNothing);
    await t.pump(const Duration(milliseconds: 600));
    expect(barre, findsOneWidget);
  });

  testWidgets("elle garde sa place, et l'écran peut se fermer avant", (t) async {
    await poser(t, true);
    expect(t.getSize(find.byType(BarreMiseAJour)).height, 2);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });
}
