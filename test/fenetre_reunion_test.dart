import 'package:alanya/features/calls/fenetre_video.dart';
import 'package:alanya/features/meetings/fenetre_reunion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group("qui montrer dans la petite fenêtre", () {
    String? vedette(Set<String> images, {String? ecran, String? parleur}) =>
        vedetteReunion(
          presents: const ["a", "b", "c"],
          aUneImage: images.contains,
          presentateur: ecran,
          dernierParleur: parleur,
        );

    test("l'écran partagé passe avant tout", () {
      expect(vedette({"a", "b"}, ecran: "c", parleur: "a"), "c");
    });
    test("puis celui qui parle, caméra ouverte", () {
      expect(vedette({"a", "b"}, parleur: "b"), "b");
    });
    test("une image plutôt qu'une photo", () {
      expect(vedette({"c"}, parleur: "b"), "c");
    });
    test("aucune caméra : la photo de celui qui parle", () {
      expect(vedette({}, parleur: "b"), "b");
      expect(vedette({}), "a");
    });
    test("quelqu'un qui est parti n'est plus montré", () {
      expect(vedette({"a"}, ecran: "z", parleur: "z"), "a");
    });
    test("seul dans la salle : personne", () {
      expect(vedetteReunion(presents: const [], aUneImage: (_) => true), isNull);
    });
  });

  testWidgets("un appel et une réunion se partagent la fenêtre du système",
      (tester) async {
    final envois = <String>[];
    const canal = MethodChannel('alanya/pip');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(canal,
        (appel) async {
      final a = appel.arguments as Map;
      envois.add("${a['eligible']} ${a['paysage']}");
      return true;
    });
    final pip = FenetrePip.instance;
    Future<void> reunion(bool oui, {bool ecran = false}) => pip
        .definirEligible(oui, source: SourcePip.reunion, paysage: ecran);

    await pip.definirEligible(false);
    expect(envois, isEmpty);

    await reunion(true);
    expect(envois.last, "true false");

    // Le contrôleur d'appels dit « non » à chacun de ses changements.
    await pip.definirEligible(false);
    expect(envois, hasLength(1));

    await reunion(true, ecran: true);
    expect(envois.last, "true true");

    // Un appel vidéo prend la fenêtre, debout, puis la rend à la réunion.
    await pip.definirEligible(true);
    expect(envois.last, "true false");
    await pip.definirEligible(false);
    await reunion(true, ecran: true);
    expect(envois.last, "true true");

    await reunion(false);
    expect(envois.last, "false false");
  });

  testWidgets("la petite fenêtre se déplace et s'ouvre d'un appui",
      (tester) async {
    var appuis = 0;
    await tester.pumpWidget(MaterialApp(
      home: Stack(children: [
        FenetreDeplacable(
          onTap: () => appuis++,
          child: const ColoredBox(key: Key("image"), color: Colors.black),
        ),
      ]),
    ));
    final image = find.byKey(const Key("image"));
    final depart = tester.getTopLeft(image);
    await tester.tap(image);
    expect(appuis, 1);
    await tester.drag(image, const Offset(-200, 150));
    await tester.pump();
    expect(tester.getTopLeft(image).dx, lessThan(depart.dx));
    await tester.drag(image, const Offset(-3000, 3000));
    await tester.pump();
    expect(tester.getTopLeft(image).dx, 4);
    expect(tester.getBottomLeft(image).dy, 600 - 4);
  });
}
