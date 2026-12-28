import 'package:alanya/core/locale_controller.dart';
import 'package:alanya/features/meetings/widgets/commandes_salle.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget enfant) => ChangeNotifierProvider(
      create: (_) => LocaleController(),
      child: MaterialApp(
        home: Scaffold(
          backgroundColor: const Color(0xFF1A1A1A),
          body: Align(alignment: Alignment.bottomCenter, child: enfant),
        ),
      ),
    );

CommandesSalle _commandes({
  bool video = true,
  bool coupe = false,
  bool partage = false,
  void Function(String)? sur,
}) {
  VoidCallback f(String n) => () => sur?.call(n);
  return CommandesSalle(
    microCoupe: coupe,
    onMicro: f('micro'),
    cameraEteinte: coupe,
    onCamera: video ? f('camera') : null,
    onRetourner: video ? f('retourner') : null,
    partageEnCours: partage,
    onPartage: video ? f('partage') : null,
    hautParleur: true,
    onHautParleur: f('hp'),
    reactionsOuvertes: false,
    onReagir: f('reagir'),
    onQuitter: f('quitter'),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('les plus utilisés sont plus grands, et sous les autres',
      (t) async {
    final appuis = <String>[];
    await t.pumpWidget(_app(_commandes(sur: appuis.add)));
    Size rond(IconData i) => t.getSize(
        find.ancestor(of: find.byIcon(i), matching: find.byType(Container)).first);
    for (final g in [Icons.mic, Icons.videocam, Icons.call_end]) {
      for (final p in [
        Icons.screen_share,
        Icons.add_reaction_outlined,
        Icons.volume_up,
        Icons.cameraswitch
      ]) {
        expect(rond(g).width, greaterThan(rond(p).width));
        expect(t.getCenter(find.byIcon(g)).dy,
            greaterThan(t.getCenter(find.byIcon(p)).dy));
      }
    }
    for (final i in [
      Icons.mic,
      Icons.videocam,
      Icons.call_end,
      Icons.screen_share,
      Icons.add_reaction_outlined,
      Icons.volume_up,
      Icons.cameraswitch
    ]) {
      await t.tap(find.byIcon(i));
    }
    expect(appuis,
        ['micro', 'camera', 'quitter', 'partage', 'reagir', 'hp', 'retourner']);
  });

  testWidgets('petit téléphone et grands caractères : rien ne déborde',
      (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(MediaQuery(
      data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
      child: _commandes(coupe: true, partage: true),
    )));
    expect(t.takeException(), isNull);
  });

  testWidgets('réunion audio : ni caméra, ni retourner, ni partage', (t) async {
    await t.pumpWidget(_app(_commandes(video: false)));
    expect(find.byIcon(Icons.videocam), findsNothing);
    expect(find.byIcon(Icons.cameraswitch), findsNothing);
    expect(find.byIcon(Icons.screen_share), findsNothing);
    expect(find.byIcon(Icons.mic), findsOneWidget);
    expect(find.byIcon(Icons.call_end), findsOneWidget);
  });

  testWidgets("couper tout : pas de caméras en réunion audio", (t) async {
    var micros = 0;
    await t.pumpWidget(_app(CouperTout(onMicros: () => micros++)));
    expect(find.byIcon(Icons.videocam_off_outlined), findsNothing);
    await t.tap(find.byIcon(Icons.voice_over_off));
    expect(micros, 1);
  });

  group('les commandes se cachent seules', () {
    const d = CommandesMasquables.delai;
    const un = Duration(seconds: 1);

    testWidgets('après le délai, et un appui les ramène sans agir', (t) async {
      final c = CommandesMasquables(peutCacher: () => true);
      var actions = 0;
      await t.pump(d - un);
      expect(c.visibles, isTrue);
      await t.pump(un);
      expect(c.visibles, isFalse);
      c.toucher(() => actions++);
      expect((c.visibles, actions), (true, 0));
      c.toucher(() => actions++);
      expect((c.visibles, actions), (true, 1));
      c.dispose();
    });

    testWidgets('chaque appui fait repartir le délai', (t) async {
      final c = CommandesMasquables(peutCacher: () => true);
      await t.pump(d - un);
      c.montrer();
      await t.pump(d - un);
      expect(c.visibles, isTrue);
      await t.pump(un);
      expect(c.visibles, isFalse);
      c.dispose();
    });

    testWidgets("elles attendent tant qu'il faut les garder", (t) async {
      var garder = true;
      final c = CommandesMasquables(peutCacher: () => !garder);
      await t.pump(d * 3);
      expect(c.visibles, isTrue);
      c.basculer();
      expect(c.visibles, isTrue);
      garder = false;
      await t.pump(d);
      expect(c.visibles, isFalse);
      c.dispose();
    });

    testWidgets("toucher l'image les cache aussitôt, puis les ramène",
        (t) async {
      final c = CommandesMasquables(peutCacher: () => true);
      c.basculer();
      expect(c.visibles, isFalse);
      c.basculer();
      expect(c.visibles, isTrue);
      c.dispose();
    });
  });
}
