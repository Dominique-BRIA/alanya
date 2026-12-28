import 'dart:io';

import 'package:alanya/core/locale_controller.dart';
import 'package:alanya/features/auth/auth_controller.dart';
import 'package:alanya/features/meetings/meeting_controller.dart';
import 'package:alanya/features/meetings/screens/meeting_room_screen.dart';
import 'package:alanya/features/meetings/widgets/commandes_salle.dart';
import 'package:alanya/features/meetings/widgets/reactions_salle.dart';
import 'package:alanya/models/auth_user.dart';
import 'package:alanya/models/meeting.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// La vraie salle, avec de faux participants (caméras fermées : des photos).
class _FausseReunion extends ChangeNotifier implements MeetingController {
  _FausseReunion(this.peerIds, {this.activeIsVideo = true});
  @override
  final List<String> peerIds;
  @override
  final bool activeIsVideo;
  final appels = <String>[];

  @override
  int? get activeMeetingId => 7;
  @override
  bool get isActive => true;
  @override
  bool isMuted = false;
  @override
  bool isCameraOff = true;
  @override
  bool isSpeakerOn = true;
  @override
  bool get demandeCamera => false;
  @override
  bool get myHandRaised => appels.contains('main');
  @override
  bool get jeSuisOrganisateur => true;
  @override
  bool get jeParle => false;
  @override
  bool get partageParMoi => false;
  @override
  bool get partagePossible => true;
  @override
  String? get presentateurId => null;
  @override
  DateTime? get connectedSince => DateTime.now();
  @override
  int get plannedDurationSec => 0;
  @override
  int? get secondesRestantes => null;
  @override
  int get unreadChatCount => 0;
  @override
  int get participantCount => peerIds.length + 1;
  @override
  Map<String, String> get participantNames => {for (final i in peerIds) i: i};
  @override
  Map<String, String?> get participantAvatars => const {};
  @override
  Map<String, MediaStream> get remoteStreams => const {};
  @override
  MediaStream? get localStream => null;
  @override
  List<MeetingInvite> get invitesAbsents => const [];
  @override
  List<MeetingInviteRequest> get demandesEnAttente => const [];
  @override
  bool parle(String id) => false;
  @override
  bool isPeerMuted(String id) => false;
  @override
  bool isHandRaised(String id) => false;
  @override
  bool isSharingScreen(String id) => false;
  @override
  bool cameraOuverte(String id) => false;
  @override
  Stream<MeetingAlerte> get alertes => const Stream.empty();
  @override
  Stream<MeetingCoupure> get coupures => const Stream.empty();
  @override
  Stream<MeetingRefus> get refus => const Stream.empty();
  @override
  Stream<void> get exclusions => const Stream.empty();
  @override
  Stream<bool> get camerasPleines => const Stream.empty();
  @override
  Stream<ReactionSalle> get reactions => const Stream.empty();
  @override
  void setRoomVisible(bool v) {}
  @override
  void toggleMute() {
    isMuted = !isMuted;
    notifyListeners();
  }

  @override
  void toggleHandRaised() {
    appels.contains('main') ? appels.remove('main') : appels.add('main');
    notifyListeners();
  }

  @override
  void envoyerReaction(String emoji) => appels.add(emoji);
  @override
  void couperTout(String media) => appels.add('couper $media');

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FauxCompte extends ChangeNotifier implements AuthController {
  @override
  AuthUser? get user => null;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

final _barre = find.byType(CommandesSalle);

Future<_FausseReunion> _ouvrir(WidgetTester t, List<String> pairs,
    {bool video = true}) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = const Size(360, 780);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final r = _FausseReunion(pairs, activeIsVideo: video);
  await t.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => LocaleController()),
      ChangeNotifierProvider<MeetingController>.value(value: r),
      ChangeNotifierProvider<AuthController>(create: (_) => _FauxCompte()),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Roboto'),
      home: MeetingRoomScreen(
          meetingId: 7, objet: "Réunion d'équipe", isVideo: video),
    ),
  ));
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  return r;
}

/// Images de contrôle, seulement si CAPTURES donne un dossier.
final _captures = Platform.environment['CAPTURES'];
Future<void> _capture(String nom) async {
  if (_captures == null) return;
  await expectLater(find.byType(MaterialApp),
      matchesGoldenFile(Uri.file('$_captures/$nom.png', windows: true)));
}

Future<void> _attendre(WidgetTester t, Duration d) async {
  await t.pump(d);
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(() async {
    if (_captures == null) return;
    const d = 'C:/flutter/bin/cache/artifacts/material_fonts';
    for (final (f, x) in [
      ('Roboto', 'roboto-regular.ttf'),
      ('MaterialIcons', 'materialicons-regular.otf')
    ]) {
      final l = FontLoader(f)
        ..addFont(Future.value(
            ByteData.sublistView(File('$d/$x').readAsBytesSync())));
      await l.load();
    }
  });

  testWidgets('la barre se cache, revient au toucher, puis la règle des cadres',
      (t) async {
    await _ouvrir(t, ['Awa', 'Paul', 'Lina']);
    expect(_barre, findsOneWidget);
    await _capture('1-barre');

    await _attendre(t, CommandesMasquables.delai);
    expect(_barre, findsNothing);
    await _capture('2-cachee');

    // Cachée : toucher un cadre ne fait que la ramener.
    await t.tap(find.text('Paul'));
    await _attendre(t, const Duration(milliseconds: 300));
    expect(_barre, findsOneWidget);
    expect(find.byIcon(Icons.fullscreen), findsNothing);

    // Visible : le cadre passe en grand, la barre reste.
    await t.tap(find.text('Paul'));
    await _attendre(t, const Duration(milliseconds: 300));
    expect(find.byIcon(Icons.fullscreen), findsOneWidget);
    expect(_barre, findsOneWidget);
    await _capture('3-grand');

    // Puis toucher le grand cadre ouvre le plein écran.
    await t.tapAt(const Offset(180, 260));
    await _attendre(t, const Duration(milliseconds: 300));
    expect(_barre, findsNothing);
    expect(find.text("Réunion d'équipe"), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('émojis : la barre attend, puis se referme après un choix',
      (t) async {
    final r = await _ouvrir(t, ['Awa', 'Paul']);
    await t.tap(find.byIcon(Icons.add_reaction_outlined));
    await _attendre(t, const Duration(milliseconds: 300));
    await _attendre(t, CommandesMasquables.delai * 2);
    expect(_barre, findsOneWidget);
    await _capture('4-emojis');
    await t.tap(find.text('👏'));
    await _attendre(t, const Duration(milliseconds: 300));
    expect(r.appels, ['👏']);
    expect(find.byType(ChoixReaction), findsNothing);
    await _attendre(t, CommandesMasquables.delai);
    expect(_barre, findsNothing);
  });

  testWidgets('la main est en haut, et reste quand la barre est cachée',
      (t) async {
    final r = await _ouvrir(t, ['Awa', 'Paul']);
    await _attendre(t, CommandesMasquables.delai);
    expect(_barre, findsNothing);
    await t.tap(find.byIcon(Icons.back_hand_outlined));
    await _attendre(t, const Duration(milliseconds: 300));
    expect(r.myHandRaised, isTrue);
    r.toggleMute();
    await _attendre(t, const Duration(milliseconds: 300));
    expect(find.byIcon(Icons.mic_off), findsOneWidget);
    await _capture('5-main');
  });

  testWidgets('couper tout est dans la liste des membres', (t) async {
    final r = await _ouvrir(t, ['Awa', 'Paul']);
    expect(find.byType(CouperTout), findsNothing);
    await t.tap(find.byIcon(Icons.people_outline));
    await _attendre(t, const Duration(milliseconds: 400));
    expect(find.byType(CouperTout), findsOneWidget);
    await _capture('6-membres');
    await t.tap(find.byIcon(Icons.voice_over_off));
    await _attendre(t, const Duration(milliseconds: 400));
    expect(r.appels, ['couper audio']);
    expect(find.byType(CouperTout), findsNothing);
  });

  testWidgets('seul, ou en réunion audio : la barre reste', (t) async {
    await _ouvrir(t, []);
    await _attendre(t, CommandesMasquables.delai * 3);
    expect(_barre, findsOneWidget);
    await _capture('7-seul');
    await t.pumpWidget(const SizedBox());
    await _ouvrir(t, ['Awa'], video: false);
    await _attendre(t, CommandesMasquables.delai * 3);
    expect(_barre, findsOneWidget);
  });
}
