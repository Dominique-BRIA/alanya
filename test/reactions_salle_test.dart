import 'dart:async';

import 'package:alanya/core/locale_controller.dart';
import 'package:alanya/features/meetings/widgets/reactions_salle.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Une réaction s'affiche avec son auteur, monte, s'efface, et ne prend jamais
/// une touche destinée à la salle.
void main() {
  testWidgets("la réaction passe puis s'efface, sans bloquer les touches",
      (tester) async {
    final flux = StreamController<ReactionSalle>.broadcast();
    addTearDown(flux.close);
    var touches = 0;

    await tester.pumpWidget(MaterialApp(
      home: Stack(children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => touches++,
          ),
        ),
        Positioned.fill(
          child: ReactionsFlottantes(
            flux: flux.stream,
            nomDe: (id) => id == null ? "Vous" : "Awa",
          ),
        ),
      ]),
    ));

    flux.add(const ReactionSalle("👏", "u1"));
    flux.add(const ReactionSalle("🎉", null));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text("👏"), findsOneWidget);
    expect(find.text("Awa"), findsOneWidget);
    expect(find.text("Vous"), findsOneWidget);
    final avant = tester.getCenter(find.text("👏")).dy;

    await tester.tapAt(tester.getCenter(find.text("👏")));
    expect(touches, 1);

    await tester.pump(const Duration(seconds: 1));
    expect(tester.getCenter(find.text("👏")).dy, lessThan(avant));

    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text("👏"), findsNothing);
    expect(find.text("🎉"), findsNothing);
  });

  testWidgets("une rafale ne couvre pas la salle", (tester) async {
    final flux = StreamController<ReactionSalle>.broadcast();
    addTearDown(flux.close);
    await tester.pumpWidget(MaterialApp(
      home: ReactionsFlottantes(flux: flux.stream, nomDe: (_) => ""),
    ));
    for (var i = 0; i < 60; i++) {
      flux.add(const ReactionSalle("👍", "u1"));
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text("👍"), findsNWidgets(24));
    await tester.pumpAndSettle();
    expect(find.text("👍"), findsNothing);
  });

  testWidgets("les huit émojis tiennent sur un petit téléphone", (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final choisis = <String>[];
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(ChangeNotifierProvider<LocaleController>.value(
      value: LocaleController(),
      child: MaterialApp(
        home: Scaffold(body: ChoixReaction(onChoix: choisis.add)),
      ),
    ));
    for (final emoji in reactionsReunion) {
      await tester.tap(find.text(emoji));
    }
    expect(choisis, reactionsReunion);
    expect(tester.takeException(), isNull);
  });
}
