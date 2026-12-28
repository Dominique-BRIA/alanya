import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/push_service.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/alanya_theme.dart';
import '../../widgets/avatar_circle.dart';
import '../calls/call_controller.dart';
import '../calls/fenetre_video.dart';
import 'meeting_controller.dart';
import 'screens/meeting_room_screen.dart';

/// Qui montrer quand il n'y a de place que pour une personne.
///
/// L'écran partagé d'abord : c'est lui qu'on suit. Puis celui qui parle, tant
/// que sa caméra est ouverte ; sinon n'importe quelle caméra ouverte, une image
/// valant mieux qu'une photo ; sinon celui qui parle, en photo. Nul quand on
/// est seul dans la salle.
String? vedetteReunion({
  required List<String> presents,
  required bool Function(String id) aUneImage,
  String? presentateur,
  String? dernierParleur,
}) {
  if (presentateur != null && presents.contains(presentateur)) {
    return presentateur;
  }
  final parleur = presents.contains(dernierParleur) ? dernierParleur : null;
  if (parleur != null && aUneImage(parleur)) return parleur;
  for (final id in presents) {
    if (aUneImage(id)) return id;
  }
  return parleur ?? (presents.isEmpty ? null : presents.first);
}

/// La réunion vidéo HORS de sa salle (28/12/2026), comme pour un appel :
///
///  * on quitte l'application : l'image reste dans la fenêtre du système,
///    au-dessus des autres applications ;
///  * on réduit la salle : une petite fenêtre déplaçable remplace le bandeau.
///    Un appui ramène à la réunion.
class FenetreVideoReunion extends StatefulWidget {
  const FenetreVideoReunion({super.key});

  @override
  State<FenetreVideoReunion> createState() => _FenetreVideoReunionState();
}

class _FenetreVideoReunionState extends State<FenetreVideoReunion> {
  String? _dernierParleur;

  @override
  void initState() {
    super.initState();
    FenetrePip.instance.addListener(_actualiser);
  }

  @override
  void dispose() {
    FenetrePip.instance.removeListener(_actualiser);
    super.dispose();
  }

  void _actualiser() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.watch<MeetingController>();
    // Un appel vidéo passe devant : la fenêtre du système est unique.
    final appel = context.select<CallController, bool>((c) => c.videoEtablie);
    final enFenetre =
        FenetrePip.instance.enFenetre && mc.fenetrePossible && !appel;
    final reduite = mc.fenetrePossible && !mc.roomVisible && !appel;
    if (!enFenetre && !reduite) return const SizedBox.shrink();

    final presents = mc.peerIds;
    for (final id in presents) {
      if (mc.parle(id)) _dernierParleur = id;
    }
    bool aUneImage(String id) =>
        mc.remoteStreams[id] != null &&
        (mc.isSharingScreen(id) || mc.cameraOuverte(id));
    final vedette = vedetteReunion(
      presents: presents,
      aUneImage: aUneImage,
      presentateur: mc.presentateurId,
      dernierParleur: _dernierParleur,
    );

    final Widget image;
    if (vedette != null && aUneImage(vedette)) {
      image = ColoredBox(
        color: Colors.black,
        child: RTCVideoRendererObject(
          key: ValueKey(vedette),
          stream: mc.remoteStreams[vedette]!,
          estUnEcran: mc.isSharingScreen(vedette),
        ),
      );
    } else {
      image = ColoredBox(
        color: const Color(0xFF1C1C1E),
        child: Center(
          child: vedette == null
              ? const Icon(Icons.groups, color: Colors.white54, size: 40)
              : AvatarCircle(
                  name: mc.participantNames[vedette] ??
                      tr(context, 'meet_participant'),
                  avatarUrl: mc.participantAvatars[vedette],
                  radius: enFenetre ? 40 : 28,
                ),
        ),
      );
    }

    if (enFenetre) return Positioned.fill(child: image);

    // Une main levée passerait inaperçue tant qu'on lit ses messages : la
    // petite fenêtre la signale, comme le faisait le bandeau.
    final mains =
        presents.where(mc.isHandRaised).length + (mc.myHandRaised ? 1 : 0);
    return FenetreDeplacable(
      onTap: () {
        final id = mc.activeMeetingId;
        if (id == null) return;
        PushService.navigatorKey.currentState?.push(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => MeetingRoomScreen(
              meetingId: id,
              objet: mc.activeObjet ?? tr(context, 'meet_page_title'),
              isVideo: mc.activeIsVideo,
            ),
          ),
        );
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          image,
          if (mains > 0)
            Positioned(
              left: 6,
              top: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: AlanyaColors.gold,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.back_hand, color: Colors.white, size: 12),
                    const SizedBox(width: 4),
                    Text(
                      "$mains",
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
