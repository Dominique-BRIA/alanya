import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:provider/provider.dart';

import '../../../core/api_client.dart';
import '../../../core/app_snackbar.dart';
import '../../../core/ringtone_service.dart';
import '../../../theme/alanya_theme.dart';
import '../../../widgets/avatar_circle.dart';
import '../../../widgets/contact_picker_sheet.dart';
import '../../auth/auth_controller.dart';
import '../meeting_controller.dart';
import '../meetings_repository.dart';
import '../widgets/commandes_salle.dart';
import '../widgets/reactions_salle.dart';
import '../widgets/tuile_demande.dart';
import '../../../models/meeting.dart';
import '../../../l10n/app_localizations.dart';

/// Écran de réunion active — style Google Meet.
///
/// Affiche les flux vidéo/audio des participants, avec des contrôles pour
/// micro, caméra, haut-parleur et quitter. Le [MeetingController] est GLOBAL :
/// fermer cet écran (flèche de réduction ou retour système) ne quitte pas la
/// réunion, il la minimise — le bandeau global permet d'y revenir, et le
/// service de premier plan garde l'audio vivant en arrière-plan.
class MeetingRoomScreen extends StatefulWidget {
  const MeetingRoomScreen({
    super.key,
    required this.meetingId,
    required this.objet,
    required this.isVideo,
    this.plannedDurationSec = 0,
    this.organiserId,
  });

  final int meetingId;
  final String objet;
  final bool isVideo;

  /// Durée prévue de la réunion (0 = pas de limite). Alimente le minuteur.
  final int plannedDurationSec;

  /// Organisateur de la réunion : lui seul voit « Prolonger » quand le terme
  /// approche. Nul quand la salle est rouverte depuis le bandeau — le
  /// contrôleur a déjà l'information, et `join` ne refait alors rien.
  final String? organiserId;

  @override
  State<MeetingRoomScreen> createState() => _MeetingRoomScreenState();
}

class _MeetingRoomScreenState extends State<MeetingRoomScreen> {
  bool _joining = true;
  bool _joinAsAudio = false;
  StreamSubscription<MeetingAlerte>? _alertesSub;
  StreamSubscription<MeetingCoupure>? _coupuresSub;
  StreamSubscription<MeetingRefus>? _refusSub;
  StreamSubscription<void>? _exclusionSub;
  StreamSubscription<bool>? _camerasPleinesSub;

  /// La vidéo qu'on a touchée pour la mettre en grand (23/12/2026), ou nul.
  /// [_moi] désigne ma propre vidéo.
  String? _agrandi;
  static const _moi = "__moi__";

  /// Le grand cadre est ouvert en plein écran.
  bool _pleinEcran = false;

  /// La rangée des émojis est ouverte, au-dessus des commandes.
  bool _choixReaction = false;

  /// Les commandes du bas se cachent seules, pour laisser la place aux vidéos.
  ///
  /// Elles restent là en réunion audio et quand on est seul : il n'y a alors
  /// rien à agrandir. Avec un lecteur d'écran aussi, qui ne « touche » pas
  /// l'image pour les ramener.
  late final CommandesMasquables _commandes = CommandesMasquables(
    peutCacher: () {
      final ctrl = _mc;
      return mounted &&
          !_joining &&
          !_choixReaction &&
          ctrl != null &&
          ctrl.activeIsVideo &&
          ctrl.peerIds.isNotEmpty &&
          !MediaQuery.accessibleNavigationOf(context);
    },
  );

  /// Le présentateur vu au dernier rendu : une nouvelle présentation passe en
  /// grand d'elle-même.
  String? _dernierPresentateur;

  /// Quand chacun a parlé pour la dernière fois : ceux qui parlent remontent
  /// en haut de la grille et y restent visibles (23/12/2026).
  final Map<String, DateTime> _derniereParole = {};

  /// Cartes affichées au plus : au-delà, la neuvième case ouvre la liste.
  static const _cartesMax = 8;

  /// Les autres participants, ceux qui parlent ou viennent de parler d'abord,
  /// puis les autres dans leur ordre d'arrivée.
  List<String> _ordreDistants(MeetingController ctrl) {
    final ids = ctrl.peerIds;
    final maintenant = DateTime.now();
    for (final id in ids) {
      if (ctrl.parle(id)) _derniereParole[id] = maintenant;
    }
    _derniereParole.removeWhere((id, _) => !ids.contains(id));
    final rang = {for (var i = 0; i < ids.length; i++) ids[i]: i};
    final tries = [...ids]..sort((a, b) {
        final pa = _derniereParole[a];
        final pb = _derniereParole[b];
        if (pa != null && pb != null) return pb.compareTo(pa);
        if (pa != null) return -1;
        if (pb != null) return 1;
        return rang[a]!.compareTo(rang[b]!);
      });
    return tries;
  }

  /// Le contrôleur, retenu dès que les dépendances sont prêtes.
  ///
  /// ⚠️ RETENU PLUTÔT QUE RELU DANS `dispose`. Un `context.read` au démontage
  /// dépend d'un élément qu'on est justement en train de retirer de l'arbre :
  /// c'est le dernier endroit où l'on veut apprendre que le contexte n'est plus
  /// utilisable, puisque c'est là qu'on rend sa place au bandeau global. L'écran
  /// d'appel retient déjà le sien de la même façon (`_calls`).
  MeetingController? _mc;

  /// Ce que CET écran pèse dans le compteur `_roomScreensOpen` : 0 ou 1.
  bool _compteDansLeCompteur = false;

  /// Fait que cet écran pèse exactement [visible] dans le compteur. Idempotent
  /// dans les deux sens : le retour système et `dispose` peuvent tous deux
  /// demander le retrait sans se marcher dessus.
  void _signaleSalleVisible(bool visible) {
    if (visible == _compteDansLeCompteur) return;
    final mc = _mc;
    if (mc == null) return;
    _compteDansLeCompteur = visible;
    mc.setRoomVisible(visible);
  }

  @override
  void initState() {
    super.initState();
    // La salle est affichée → le bandeau global s'efface. UNE SEULE FOIS, à
    // l'entrée : le post-frame attend que `didChangeDependencies` ait retenu le
    // contrôleur, et rien d'autre ne rearmera ce compteur.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _signaleSalleVisible(true);
    });
    _join();
  }

  Future<void> _join({bool forceAudio = false}) async {
    final ctrl = context.read<MeetingController>();
    // Ne rejoint que si on n'est pas déjà dans cette réunion (réouverture via
    // le bandeau) : le flux et la maille sont déjà en place.
    if (ctrl.activeMeetingId == widget.meetingId && ctrl.isActive) {
      if (mounted) setState(() => _joining = false);
      return;
    }
    final wantVideo = widget.isVideo && !forceAudio;
    try {
      await ctrl.join(
        widget.meetingId,
        isVideo: wantVideo,
        objet: widget.objet,
        plannedDurationSec: widget.plannedDurationSec,
        organiserId: widget.organiserId,
      );
      if (mounted) setState(() => _joining = false);
    } on Exception {
      // Permission refusée en vidéo : proposer de basculer en audio.
      if (wantVideo && mounted && !_joinAsAudio) {
        _joinAsAudio = true;
        final retry = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr(ctx, 'meet_camera_unavailable')),
            content: Text(
                tr(ctx, 'meet_camera_failed_body')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr(ctx, 'cancel')),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr(ctx, 'meet_join_audio')),
              ),
            ],
          ),
        );
        if (retry == true) {
          await _join(forceAudio: true);
          return;
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(wantVideo
                  ? tr(context, 'meet_join_failed')
                  : tr(context, 'meet_join_audio_failed'))),
        );
        Navigator.of(context).maybePop();
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _mc ??= context.read<MeetingController>();

    /* 🔴 LE COMPTEUR NE SE TOUCHE PLUS ICI, ET C'EST TOUT LE CORRECTIF.
     *
     * Ce corps-ci programmait un post-frame qui appelait
     * `_signaleSalleVisible(true)`. Or `didChangeDependencies` est rejoué à
     * CHAQUE `notifyListeners()` du contrôleur, et l'écran en dépend — mais
     * SEULEMENT EN VIDÉO : `_localVideo`, `_remoteVideoSingle` et
     * `_remoteVideoTile` appellent `context.watch<MeetingController>()` sur le
     * contexte de l'écran, là où la grille audio reçoit `ctrl` en paramètre et
     * passe par un `ListenableBuilder` qui n'inscrit rien.
     *
     * D'où un bandeau vert qui ne revenait QUE pour les réunions audio :
     *   1. on réduit → `onPopInvokedWithResult` désarme le drapeau, compteur 0 ;
     *   2. la salle vit encore le temps de l'animation de sortie, et en vidéo
     *      `_onMeshUpdated` notifie sans arrêt → `didChangeDependencies` →
     *      post-frame → `_signaleSalleVisible(true)` → compteur 1 ;
     *   3. le bandeau, qui s'affiche sur `isActive && !roomVisible`, se
     *      referme aussitôt.
     * En audio, rien ne notifie pendant ces quelques centaines de millisecondes,
     * la marche 2 n'existe pas, et le bandeau reste.
     *
     * ⚠️ NE PAS « RÉPARER » ÇA EN AJOUTANT UNE GARDE DE PLUS. Le drapeau
     * `_compteDansLeCompteur` en était déjà une, et elle ne suffit pas : le
     * retour la remet à faux, ce qui rouvre la porte au post-frame suivant. La
     * seule forme correcte est celle-ci — on arme UNE fois à l'entrée, on
     * désarme à la sortie, et la mise à jour des dépendances n'a pas voix au
     * chapitre.
     */

    // Une seule souscription, même si les dépendances changent plusieurs fois.
    _alertesSub ??= context.read<MeetingController>().alertes.listen(_onAlerte);
    _coupuresSub ??=
        context.read<MeetingController>().coupures.listen(_onCoupure);
    _refusSub ??= context.read<MeetingController>().refus.listen(_onRefus);
    _exclusionSub ??=
        context.read<MeetingController>().exclusions.listen((_) => _onExclu());
    _camerasPleinesSub ??= context
        .read<MeetingController>()
        .camerasPleines
        .listen(_onCamerasPleines);
  }

  /// L'organisateur m'a exclu : la salle se referme, et on dit pourquoi.
  ///
  /// ⚠️ LE MESSAGE PART APRÈS LA FERMETURE, pas avant. Affiché d'abord, il
  /// disparaîtrait avec l'écran qu'on quitte dans la même image ; posé après, il
  /// s'affiche sur la liste des réunions, où l'exclu se retrouve.
  ///
  /// Le contrôleur a déjà démonté la maille et arrêté le service de premier
  /// plan — il n'y a plus rien à couper ici.
  void _onExclu() {
    if (!mounted) return;
    Navigator.of(context).maybePop();
    showAppSnackBar(tr(context, 'meet_removed'));
  }

  /// Le serveur a refusé l'entrée — salle pleine, le plus souvent.
  ///
  /// 🔴 SANS CET ÉCRAN-CI, IL NE SE PASSAIT RIEN. `ctrl.join()` rend la main dès
  /// que le `meeting_join` est parti, sans attendre la réponse : `_joining`
  /// retombait à `false`, la grille s'affichait avec notre seule vignette, et on
  /// attendait indéfiniment des participants qui ne viendraient jamais — filmé,
  /// micro ouvert, dans une salle où l'on n'était jamais entré.
  ///
  /// UN DIALOGUE ET NON UN BANDEAU, contrairement aux coupures de micro. Un
  /// bandeau s'efface au bout de cinq secondes et laisse l'écran en place ; ici
  /// il n'y a plus rien derrière, la salle est déjà démontée. L'échec est
  /// bloquant, il se ferme d'un geste — c'est déjà ce que fait « Caméra
  /// indisponible » au-dessus.
  ///
  /// Un seul bouton : il n'y a rien à réessayer tant qu'une place ne s'est pas
  /// libérée, et un bouton « Réessayer » qui rejouerait le même refus ne serait
  /// qu'une promesse en l'air.
  Future<void> _onRefus(MeetingRefus refus) async {
    if (!mounted) return;
    // Le voile « Connexion en cours… » n'a plus lieu d'être : plus rien ne se
    // connecte. Il resterait sinon derrière le dialogue, à promettre une entrée
    // qui vient d'être refusée.
    setState(() => _joining = false);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(refus.titre),
        content: Text(refus.texte),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr(ctx, 'close')),
          ),
        ],
      ),
    );
    // On quitte la salle une fois le message lu, et pas avant : refermer
    // l'écran d'abord ferait disparaître le dialogue avec lui.
    if (mounted) Navigator.of(context).maybePop();
  }

  /// L'organisateur vient de couper mon micro ou ma caméra : on le DIT.
  ///
  /// La piste est déjà éteinte quand ce bandeau s'affiche — le contrôleur a
  /// obéi avant de prévenir. Il ne reste ici qu'à expliquer, faute de quoi un
  /// micro qui s'éteint seul passe pour une panne de l'application.
  ///
  /// Aucun bouton pour se rallumer : celui des contrôles est juste en dessous et
  /// n'a pas été verrouillé. En proposer un second ferait croire à une faveur
  /// que l'on accorde, alors que le droit n'a jamais été retiré.
  /// Quatre caméras sont déjà ouvertes : on le dit, et à l'organisateur ce
  /// qu'il peut faire.
  void _onCamerasPleines(bool organisateur) {
    if (!mounted) return;
    final n = '${context.read<MeetingController>().camerasMax}';
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      content: Text(tr(context, organisateur ? 'meet_cams_full_host' : 'meet_cams_full',
          {'n': n})),
      duration: const Duration(seconds: 5),
    ));
  }

  void _onCoupure(MeetingCoupure c) {
    if (!mounted) return;
    final par = c.parNom ?? tr(context, 'meet_the_organizer');
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(c.estAudio
            ? tr(context, 'meet_mic_muted_by', {'par': par})
            : c.partage
                ? tr(context, 'meet_cam_off_share', {'nom': par})
                : tr(context, 'meet_cam_off_by', {'par': par})),
        duration: const Duration(seconds: 5),
      ),
    );
  }

  /// Réagit au franchissement d'un seuil de la durée prévue : une tonalité et un
  /// bandeau, une seule fois — c'est le contrôleur qui garantit l'unicité.
  void _onAlerte(MeetingAlerte a) {
    if (!mounted) return;
    RingtoneService.instance.playAlerteReunion();
    final ctrl = context.read<MeetingController>();
    final organisateur = ctrl.jeSuisOrganisateur;
    final texte = a == MeetingAlerte.finProche
        ? tr(context, 'meet_2min_left')
        : tr(context, 'meet_time_reached');
    final messenger = ScaffoldMessenger.of(context);
    // Le bandeau précédent n'a plus lieu d'être : « il reste 2 minutes » devient
    // faux à l'instant où le terme est atteint.
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(texte),
        duration: const Duration(seconds: 10),
        // Part seule : depuis Flutter 3.32, un SnackBar avec un bouton reste
        // affiché tant qu'on ne le ferme pas (`persist` vaut alors vrai).
        persist: false,
        backgroundColor:
            a == MeetingAlerte.depassement ? AlanyaColors.terracotta : null,
        action: organisateur
            ? SnackBarAction(
                label: tr(context, 'meet_extend'),
                textColor: Colors.white,
                onPressed: () {
                  ctrl.prolonger();
                  // Aucun retour optimiste : la confirmation arrive par
                  // `meeting_extended`, et l'en-tête repasse alors au vert.
                },
              )
            : SnackBarAction(
                label: tr(context, 'meet_ignore'),
                textColor: Colors.white,
                onPressed: messenger.hideCurrentSnackBar,
              ),
      ),
    );
  }

  /// Ajoute des participants sans quitter la salle (organisateur seulement).
  ///
  /// Les personnes déjà présentes sont retirées de la liste proposée. La salle
  /// ne connaît que les participants CONNECTÉS — un invité qui n'a pas encore
  /// rejoint n'en fait pas partie — donc le serveur reste seul juge : il écarte
  /// sans erreur ceux qui sont déjà membres, et c'est son décompte qui est
  /// annoncé.
  Future<void> _ajouterParticipants() async {
    final ctrl = context.read<MeetingController>();
    if (!ctrl.jeSuisOrganisateur) return;

    final numeros = await ContactPickerSheet.show(
      context,
      title: tr(context, 'meet_add_to'),
      confirmLabel: tr(context, 'meet_add_btn'),
    );
    if (numeros == null || numeros.isEmpty || !mounted) return;

    try {
      final ajoutes = await context
          .read<MeetingsRepository>()
          .addParticipants(widget.meetingId, numeros);
      if (!mounted) return;
      showAppSnackBar(
        ajoutes == 0
            ? tr(context, 'meet_already_in')
            : ajoutes == 1
                ? tr(context, 'meet_added_one')
                : tr(context, 'meet_added_many', {'n': '$ajoutes'}),
      );
    } on ApiException catch (e) {
      if (mounted) showAppSnackBar(e.message);
    }
  }

  /// Un participant PROPOSE quelqu'un à l'organisateur, sans quitter la salle.
  ///
  /// ⚠️ L'intéressé n'est prévenu de rien tant que l'organisateur n'a pas
  /// accepté. Le message le dit, sans quoi le demandeur croirait avoir invité
  /// quelqu'un et s'étonnerait de ne pas le voir arriver.
  Future<void> _proposerParticipant() async {
    final numeros = await ContactPickerSheet.show(
      context,
      title: tr(context, 'meet_propose_to_org'),
      confirmLabel: tr(context, 'meet_propose'),
    );
    if (numeros == null || numeros.isEmpty || !mounted) return;

    try {
      final entreeDirecte = await context
          .read<MeetingsRepository>()
          .requestInvite(widget.meetingId, numeros.first);
      if (mounted) {
        // Le message suit ce qui s'est RÉELLEMENT passé. Il annonçait une
        // demande dans tous les cas, y compris quand la personne venait
        // d'entrer — et celui qui proposait attendait alors une décision qui
        // n'aurait jamais lieu.
        showAppSnackBar(entreeDirecte
            ? tr(context, 'meet_auto_added')
            : tr(context, 'meet_request_sent'));
      }
    } on ApiException catch (e) {
      if (mounted) showAppSnackBar(e.message);
    }
  }

  /// Vrai pendant qu'une décision part au serveur.
  ///
  /// ⚠️ IL BARRE LES BOUTONS DE TOUTES LES DEMANDES, pas seulement celle qu'on
  /// vient de toucher. C'est voulu : trancher en accepte une et peut faire
  /// franchir le plafond, ce qui rendrait la suivante irrecevable. Mieux vaut
  /// attendre la réponse que laisser enchaîner des gestes dont le serveur
  /// refusera la moitié.
  bool _trancheEnCours = false;

  /// L'organisateur tranche une demande SANS QUITTER LA SALLE (demande du user,
  /// 26/08/2026). Il devait auparavant sortir jusqu'à la fiche de la réunion.
  ///
  /// La liste n'est pas rapiécée ici : le serveur annonce le changement, le
  /// contrôleur relit, et la feuille se redessine d'elle-même. Retirer la ligne
  /// à la main en plus ferait deux vérités.
  Future<void> _trancheDepuisLaSalle(
      MeetingInviteRequest d, bool accepter) async {
    if (_trancheEnCours) return;
    setState(() => _trancheEnCours = true);
    try {
      await context.read<MeetingsRepository>().decideInviteRequest(
            widget.meetingId,
            d.id,
            accepter: accepter,
          );
      if (!mounted) return;
      showAppSnackBar(accepter
          ? tr(context, 'meet_invite_added', {'nom': d.invite.displayName})
          // La portée du refus est rappelée : il vaut pour tout le monde et
          // pour toujours, ce n'est pas un « pas maintenant ».
          : tr(context, 'meet_request_refused', {'nom': d.invite.displayName}));
    } on ApiException catch (e) {
      showAppSnackBar(e.message);
    } catch (_) {
      showAppSnackBar(tr(context, 'server_unreachable'));
    } finally {
      if (mounted) setState(() => _trancheEnCours = false);
    }
  }

  /// Le proposant retire sa demande depuis la salle.
  ///
  /// ⚠️ L'ÉCHEC EST NORMAL et doit se lire : si l'organisateur a tranché entre
  /// les deux, le serveur refuse et le dit. C'est lui qui arbitre la course.
  Future<void> _retireDepuisLaSalle(MeetingInviteRequest d) async {
    if (_trancheEnCours) return;
    setState(() => _trancheEnCours = true);
    try {
      await context
          .read<MeetingsRepository>()
          .cancelInviteRequest(widget.meetingId, d.id);
    } on ApiException catch (e) {
      showAppSnackBar(e.message);
    } catch (_) {
      showAppSnackBar(tr(context, 'server_unreachable'));
    } finally {
      if (mounted) setState(() => _trancheEnCours = false);
    }
  }

  /// Réduit la salle SANS quitter : la réunion continue, le bandeau prend le
  /// relais. C'est le geste de retour système comme du bouton dédié.
  void _minimize() {
    Navigator.of(context).maybePop();
  }

  Future<void> _leave() async {
    // Le contrôleur retenu, et non `context.read` : on part vers un `await`
    // puis vers un démontage, et le contexte n'a pas à survivre à ça.
    await _mc?.leave();
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  void dispose() {
    _alertesSub?.cancel();
    _coupuresSub?.cancel();
    _refusSub?.cancel();
    _exclusionSub?.cancel();
    _commandes.dispose();
    _camerasPleinesSub?.cancel();
    // L'écran disparaît : le bandeau global reprend si la réunion continue.
    // On ne quitte PAS la réunion ici — c'est le rôle du bouton rouge.
    _signaleSalleVisible(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // En plein écran, le retour du téléphone sort d'abord du plein écran.
      canPop: !_pleinEcran,
      // Le retour système RÉDUIT la réunion, il ne la quitte pas : l'audio doit
      // continuer. Pour raccrocher, le bouton rouge reste le geste explicite.
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _signaleSalleVisible(false);
        } else if (_pleinEcran) {
          setState(() => _pleinEcran = false);
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF1A1A1A),
        body: SafeArea(
          child: _joining
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(color: Colors.white),
                      const SizedBox(height: 16),
                      Text(tr(context, 'meet_connecting'),
                          style: const TextStyle(color: Colors.white70)),
                    ],
                  ),
                )
              // Plein écran : le grand cadre seul, sans en-tête ni boutons.
              : _pleinEcran
                  ? _avecReactions(_buildVideoGrid())
                  : Column(
                      children: [
                        _buildHeader(),
                        _buildMainsLevees(),
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _commandes.basculer,
                            child: _avecReactions(_buildVideoGrid()),
                          ),
                        ),
                        _buildBas(),
                      ],
                    ),
        ),
      ),
    );
  }

  /// Le bas de l'écran : les émojis s'ils sont ouverts, et les commandes, qui
  /// se replient quand on ne touche plus à rien.
  Widget _buildBas() {
    return Listener(
      // Tout appui sur la barre la garde affichée.
      onPointerDown: (_) => _commandes.montrer(),
      child: ListenableBuilder(
        listenable: _commandes,
        builder: (context, _) => AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: !_commandes.visibles
              ? const SizedBox(width: double.infinity)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_choixReaction)
                      ChoixReaction(
                        onChoix: (emoji) {
                          context.read<MeetingController>().envoyerReaction(emoji);
                          setState(() => _choixReaction = false);
                        },
                      ),
                    _buildControls(),
                  ],
                ),
        ),
      ),
    );
  }

  /// Les réactions montent par-dessus la salle, en plein écran aussi.
  Widget _avecReactions(Widget salle) {
    final ctrl = context.read<MeetingController>();
    return Stack(
      fit: StackFit.expand,
      children: [
        salle,
        ReactionsFlottantes(
          flux: ctrl.reactions,
          nomDe: (id) => id == null
              ? tr(context, 'you')
              : ctrl.participantNames[id] ?? tr(context, 'meet_participant'),
        ),
      ],
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white),
            tooltip: tr(context, 'meet_reduce'),
            onPressed: _minimize,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.objet,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                ListenableBuilder(
                  listenable: context.read<MeetingController>(),
                  builder: (_, __) {
                    final ctrl = context.read<MeetingController>();
                    return Text(
                      _subtitle(ctrl),
                      style: TextStyle(
                        color: _subtitleColor(ctrl),
                        fontSize: 12,
                        // Le gras n'arrive qu'avec la couleur : en régime
                        // normal, ce sous-titre ne doit pas tirer l'œil.
                        fontWeight: _subtitleColor(ctrl) == Colors.white54
                            ? FontWeight.normal
                            : FontWeight.w600,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          // Lever la main : en haut, à côté des membres (29/12/2026).
          ListenableBuilder(
            listenable: context.read<MeetingController>(),
            builder: (_, __) {
              final ctrl = context.read<MeetingController>();
              final levee = ctrl.myHandRaised;
              return IconButton(
                tooltip: tr(context, 'meet_hand'),
                isSelected: levee,
                style: levee
                    ? IconButton.styleFrom(
                        backgroundColor:
                            AlanyaColors.gold.withValues(alpha: 0.22))
                    : null,
                icon: Icon(
                  levee ? Icons.back_hand : Icons.back_hand_outlined,
                  color: levee ? AlanyaColors.gold : Colors.white,
                ),
                onPressed: ctrl.toggleHandRaised,
              );
            },
          ),
          // Bouton participants
          IconButton(
            icon: const Icon(Icons.people_outline, color: Colors.white),
            onPressed: _showParticipants,
          ),
          // Bouton chat
          ListenableBuilder(
            listenable: context.read<MeetingController>(),
            builder: (_, __) {
              final ctrl = context.read<MeetingController>();
              final unread = ctrl.unreadChatCount;
              return IconButton(
                tooltip: tr(context, 'meet_chat'),
                onPressed: _showChat,
                icon: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Icon(Icons.chat_bubble_outline, color: Colors.white),
                    if (unread > 0)
                      Positioned(
                        right: -4,
                        top: -4,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: const BoxDecoration(
                            color: Colors.red,
                            shape: BoxShape.circle,
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 16,
                            minHeight: 16,
                          ),
                          child: Text(
                            unread > 9 ? "9+" : "$unread",
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                                fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  /// Sous-titre d'en-tête : minuteur de participation une fois le flux local
  /// prêt, sinon nombre de participants. Le compteur retenu est
  /// [MeetingController.participantCount] (participants annoncés par le
  /// serveur), pas le nombre de flux média connectés — un nouveau venu doit
  /// être compté tout de suite, pas seulement après sa négociation WebRTC.
  String _subtitle(MeetingController ctrl) {
    final depuis = ctrl.connectedSince;
    final compte = ctrl.participantCount;
    if (depuis != null) {
      final d = DateTime.now().difference(depuis);
      String two(int n) => n.toString().padLeft(2, '0');
      final t = d.inHours > 0
          ? "${two(d.inHours)}:${two(d.inMinutes.remainder(60))}:${two(d.inSeconds.remainder(60))}"
          : "${two(d.inMinutes.remainder(60))}:${two(d.inSeconds.remainder(60))}";
      // Temps restant si une durée prévue est définie.
      final duree = ctrl.plannedDurationSec;
      if (duree > 0) {
        final restant = duree - d.inSeconds;
        String fmt(int sec) {
          final m = sec ~/ 60;
          final s = sec % 60;
          return m >= 60
              ? "${m ~/ 60}:${two(m % 60)}:${two(s)}"
              : "$m:${two(s)}";
        }

        if (restant >= 0) {
          return tr(context, 'meet_time_remaining', {'compte': '$compte', 'temps': t, 'restant': fmt(restant)});
        }
        return tr(context, 'meet_overtime', {'compte': '$compte', 'temps': t, 'depassement': fmt(-restant)});
      }
      return tr(context, 'meet_count_time', {'compte': '$compte', 'temps': t});
    }
    return trN(context, 'meet_n_participants', compte);
  }

  /// Couleur du sous-titre : elle seule signale l'approche du terme sans qu'on
  /// ait à lire les chiffres. Orange dans les deux dernières minutes, rouge en
  /// dépassement, et retour au gris habituel dès qu'une prolongation redonne du
  /// temps — c'est le même calcul qui gouverne les trois états.
  Color _subtitleColor(MeetingController ctrl) {
    final restant = ctrl.secondesRestantes;
    if (restant == null) return Colors.white54;
    if (restant <= 0) return AlanyaColors.terracotta;
    if (restant <= MeetingController.seuilFinProcheSec) return Colors.orange;
    return Colors.white54;
  }

  /// Bandeau des mains levées : QUI demande la parole, en une ligne.
  ///
  /// Les pastilles posées sur les vignettes ne suffisent pas sur un téléphone :
  /// une main levée peut se trouver dans une case minuscule, dans la bande d'une
  /// présentation, ou hors de l'écran quand la grille défile. Cette ligne, elle,
  /// est toujours au même endroit et se lit d'un coup d'œil.
  ///
  /// Elle DISPARAÎT complètement dès qu'aucune main n'est levée : c'est ce qui
  /// permet de la mettre là sans encombrer. Un toucher ouvre la fiche des
  /// participants, où chaque main est de nouveau signalée nom par nom.
  Widget _buildMainsLevees() {
    return ListenableBuilder(
      listenable: context.read<MeetingController>(),
      builder: (_, __) {
        final ctrl = context.read<MeetingController>();
        // Les autres d'abord, moi en dernier : ce bandeau sert surtout à
        // repérer qui attend la parole, pas à se relire soi-même.
        final noms = <String>[
          for (final id in ctrl.peerIds)
            if (ctrl.isHandRaised(id))
              ctrl.participantNames[id] ?? tr(context, 'meet_participant'),
          if (ctrl.myHandRaised) tr(context, 'you'),
        ];
        if (noms.isEmpty) return const SizedBox.shrink();

        return GestureDetector(
          onTap: _showParticipants,
          child: Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: AlanyaColors.gold.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                const Icon(Icons.back_hand, color: AlanyaColors.gold, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _texteMainsLevees(noms, ctrl.myHandRaised),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AlanyaColors.gold,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Phrase du bandeau des mains levées.
  ///
  /// Trois formes, et pas une de moins : au singulier la troisième personne
  /// (« Awa demande »), pour soi seul la deuxième (« Vous demandez »), et au
  /// pluriel un décompte suivi des noms — un verbe accordé sur une liste
  /// mêlant « Vous » et des tiers n'existe pas en français correct.
  String _texteMainsLevees(List<String> noms, bool laMienne) {
    if (noms.length == 1) {
      return laMienne
          ? tr(context, 'meet_hand_you')
          : tr(context, 'meet_hand_other', {'nom': noms.first});
    }
    return tr(context, 'meet_hands_raised', {'n': '${noms.length}', 'noms': noms.join(', ')});
  }

  /// Zone centrale : vignettes des participants.
  ///
  /// En RÉUNION AUDIO, on n'instancie AUCUN [RTCVideoRenderer] : le flux local
  /// ne contient qu'une piste audio, et créer des renderers vidéo réveillait la
  /// caméra sur certaines implémentations. On affiche à la place une liste
  /// d'avatars (le même style que la fiche participants). En vidéo, on rend les
  /// flux comme avant.
  Widget _buildVideoGrid() {
    return ListenableBuilder(
      listenable: context.read<MeetingController>(),
      builder: (_, __) {
        final ctrl = context.read<MeetingController>();

        if (!ctrl.activeIsVideo) {
          return _buildAudioGrid(ctrl);
        }

        // QUELQU'UN PRÉSENTE : son écran passe en grand tout seul, sans que
        // personne ait à le demander, et les autres se rangent dans une bande
        // dessous. C'est ce qu'on attend d'une réunion.
        //
        // ⚠️ Le présentateur est DÉSIGNÉ PAR LE SERVEUR (`meeting_screen`), il
        // n'est jamais deviné d'une piste vidéo : rien dans WebRTC ne distingue
        // un écran d'un visage, la piste emprunte le même tuyau que la caméra.
        // Sans cette annonce, un écran partagé arriverait ici comme une vignette
        // de plus, rognée pour remplir sa case.
        //
        // Participants présents (source de vérité = liste des IDs connectés), y
        // compris ceux dont le flux n'est pas encore négocié : une case avec un
        // avatar en attendant. Ceux qui parlent d'abord (23/12/2026).
        final ordre = _ordreDistants(ctrl);
        final total = 1 + ordre.length;

        final presentateurId = ctrl.presentateurId;
        final presentation = presentateurId != null &&
            ctrl.remoteStreams[presentateurId] != null;
        // Une NOUVELLE présentation passe en grand d'elle-même, même si l'on
        // avait agrandi quelqu'un d'autre.
        if (presentateurId != _dernierPresentateur) {
          _dernierPresentateur = presentateurId;
          if (presentateurId != null) _agrandi = null;
        }

        // LA SCÈNE (23/12/2026, demande du user) : un grand cadre en haut, les
        // autres dans la bande du bas. Toucher une vignette de la bande la met
        // en grand ; toucher le grand cadre l'ouvre en plein écran. Une vidéo
        // agrandie repart si son auteur quitte la salle.
        var vedette = _agrandi;
        if (vedette != null && vedette != _moi && !ordre.contains(vedette)) {
          vedette = null;
        }
        vedette ??= presentation ? presentateurId : null;
        if (vedette != null) {
          if (_pleinEcran) return _vuePleinEcran(ctrl, vedette);
          return _buildScene(ctrl, vedette, ordre);
        }
        // Le grand cadre a disparu (présentation finie, auteur parti) : on
        // sort du plein écran, sans quoi l'écran resterait sans boutons.
        if (_pleinEcran) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _pleinEcran = false);
          });
        }

        if (total <= 1) {
          // Seul dans la réunion
          // `Expanded` : ma vidéo prend toute la hauteur qu'on lui laisse, il
          // faut donc lui en donner une.
          return Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Column(
              children: [
                Expanded(child: _localVideo(isLarge: true)),
                const SizedBox(height: 12),
                Text(tr(context, 'meet_waiting_others'),
                    style: const TextStyle(color: Colors.white54)),
              ],
            ),
          );
        }

        if (total == 2) {
          // 1v1 : local en petit coin, remote en grand
          return Stack(
            children: [
              Positioned.fill(child: _remoteVideoTile(ordre.first)),
              Positioned(
                right: 16,
                top: 16,
                width: 120,
                height: 160,
                child: _localVideo(isLarge: false),
              ),
            ],
          );
        }

        // Grille : soi, puis les autres, ceux qui parlent en tête. HUIT
        // CARTES AU PLUS (23/12/2026) : au-delà, la neuvième case dit combien
        // d'autres et ouvre la liste de tous les participants.
        final deborde = total > _cartesMax;
        final visibles = deborde ? ordre.take(_cartesMax - 1).toList() : ordre;
        final cases = visibles.length + 1 + (deborde ? 1 : 0);
        final cols = cases <= 4 ? 2 : 3;
        final rows = (cases / cols).ceil();
        final tiles = <Widget>[
          GestureDetector(
            onTap: () => _commandes
                .toucher(() => setState(() => _agrandi = _moi)),
            child: _localVideo(isLarge: false),
          ),
          for (final id in visibles)
            GestureDetector(
              onTap: () => _commandes
                          .toucher(() => setState(() => _agrandi = id)),
              child: _remoteVideoTile(id),
            ),
          if (deborde) _caseAutres(total - _cartesMax, rond: false),
        ];
        // Les cases remplissent la hauteur : quand les commandes se cachent,
        // leur place revient aux vidéos. Bornées, pour rester des visages.
        return LayoutBuilder(
          builder: (_, c) {
            final largeur = (c.maxWidth - 16 - 4 * (cols - 1)) / cols;
            final hauteur = (c.maxHeight - 16 - 4 * (rows - 1)) / rows;
            return GridView.builder(
              padding: const EdgeInsets.all(8),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
                childAspectRatio: hauteur <= 0
                    ? 1
                    : (largeur / hauteur).clamp(0.55, 1.5).toDouble(),
              ),
              itemCount: tiles.length,
              itemBuilder: (_, i) => tiles[i],
            );
          },
        );
      },
    );
  }

  /// Grille affichée en réunion AUDIO : avatars uniquement, pas de renderer.
  Widget _buildAudioGrid(MeetingController ctrl) {
    final me = context.read<AuthController>().user;
    // Moi + participants présents. On itère sur la liste des IDs connectés
    // (source de vérité), et non sur les clés des noms : un participant déjà
    // présent à notre arrivée n'a pas encore son nom résolu, il doit quand même
    // s'afficher (repli « Participant »).
    final entries = <({
      String id,
      String name,
      String? avatar,
      bool muted,
      bool hand,
      bool partage,
      bool me
    })>[
      (
        id: "me",
        name: me?.pseudo ?? tr(context, 'you'),
        avatar: me?.avatarUrl,
        muted: ctrl.isMuted,
        hand: ctrl.myHandRaised,
        partage: false,
        me: true,
      ),
      // Ceux qui parlent d'abord, et HUIT CARTES AU PLUS : la neuvième ouvre
      // la liste (23/12/2026).
      for (final id in _ordreDistants(ctrl).take(
          1 + ctrl.peerIds.length > _cartesMax ? _cartesMax - 1 : ctrl.peerIds.length))
        (
          id: id,
          name: ctrl.participantNames[id] ?? tr(context, 'meet_participant'),
          avatar: ctrl.participantAvatars[id],
          muted: ctrl.isPeerMuted(id),
          hand: ctrl.isHandRaised(id),
          partage: ctrl.isSharingScreen(id),
          me: false,
        ),
    ];

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Wrap(
          spacing: 28,
          runSpacing: 28,
          alignment: WrapAlignment.center,
          children: [
            ...entries.map((e) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AvatarCircle(
                      name: e.name,
                      avatarUrl: e.avatar,
                      radius: 44,
                      backgroundColor:
                          e.me ? AlanyaColors.terracotta : AlanyaColors.forest,
                      // Il parle : un anneau vert (06/11/2026).
                      borderColor: (e.me ? ctrl.jeParle : ctrl.parle(e.id))
                          ? _vertParole
                          : null,
                      borderWidth:
                          (e.me ? ctrl.jeParle : ctrl.parle(e.id)) ? 3 : 0,
                    ),
                    if (e.muted)
                      Positioned(
                        right: -4,
                        bottom: -4,
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: const BoxDecoration(
                            color: Colors.red,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.mic_off,
                              color: Colors.white, size: 16),
                        ),
                      ),
                    if (e.hand)
                      Positioned(
                        left: -4,
                        top: -4,
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: const BoxDecoration(
                            color: AlanyaColors.gold,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.back_hand,
                              color: Colors.white, size: 16),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: 96,
                  child: Text(
                    e.name,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ),
                // Une MENTION et non une pastille : en réunion audio, aucune
                // piste vidéo n'est demandée au correspondant, l'écran partagé
                // ne nous parvient donc pas. On dit ce qui se passe plutôt que
                // de faire croire à une image qu'on pourrait ouvrir.
                if (e.partage)
                  SizedBox(
                    width: 96,
                    child: Text(
                      tr(context, 'meet_is_sharing'),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AlanyaColors.gold, fontSize: 10),
                    ),
                  ),
              ],
            );
          }),
            if (1 + ctrl.peerIds.length > _cartesMax)
              _caseAutres(1 + ctrl.peerIds.length - _cartesMax, rond: true),
          ],
        ),
      ),
    );
  }

  /// La case « Autres participants (N) » : elle ouvre la liste complète.
  Widget _caseAutres(int n, {required bool rond}) {
    final libelle = tr(context, 'meet_others', {'n': '$n'});
    if (rond) {
      return GestureDetector(
        onTap: _showParticipants,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text('+$n',
                  style: const TextStyle(
                      color: Colors.white, fontSize: 24, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: 96,
              child: Text(libelle,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ),
          ],
        ),
      );
    }
    return Material(
      color: Colors.white.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _showParticipants,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.people_outline, color: Colors.white, size: 28),
              const SizedBox(height: 6),
              Text('+$n',
                  style: const TextStyle(
                      color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(libelle,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: const TextStyle(color: Colors.white70, fontSize: 11)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// La scène : [vedette] en grand, tous les autres dans la bande du bas —
  /// moi compris, et le présentateur aussi quand quelqu'un d'autre a pris le
  /// grand cadre (sa vignette montre alors son écran).
  Widget _buildScene(MeetingController ctrl, String vedette, List<String> ordre) {
    final bande = <String>[
      if (vedette != _moi) _moi,
      ...ordre.where((id) => id != vedette),
    ];
    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  onTap: () => _commandes
                      .toucher(() => setState(() => _pleinEcran = true)),
                  child: _grandCadre(ctrl, vedette),
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Revenir à la grille, ou à la présentation en cours.
                      if (_agrandi != null)
                        IconButton.filledTonal(
                          tooltip: tr(context, 'meet_back_grid'),
                          icon: const Icon(Icons.grid_view),
                          onPressed: () => setState(() => _agrandi = null),
                        ),
                      const SizedBox(width: 6),
                      IconButton.filledTonal(
                        tooltip: tr(context, 'meet_full_screen'),
                        icon: const Icon(Icons.fullscreen),
                        onPressed: () => setState(() => _pleinEcran = true),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        // La bande défile horizontalement plutôt que de se comprimer : sur un
        // téléphone, six vignettes réparties de force sur la largeur ne
        // montreraient plus personne.
        SizedBox(
          height: 96,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            children: [
              for (final id in bande)
                SizedBox(
                  width: 124,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: GestureDetector(
                      onTap: () => _commandes
                          .toucher(() => setState(() => _agrandi = id)),
                      child: id == _moi
                          ? _localVideo(isLarge: false)
                          : _remoteVideoTile(id),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// Le contenu du grand cadre : un écran partagé (en entier, jamais rogné,
  /// avec la mention « Écran partagé »), ma vidéo, ou celle d'un participant.
  Widget _grandCadre(MeetingController ctrl, String id, {bool pleinEcran = false}) {
    if (id == _moi) return _localVideo(isLarge: true);
    final flux = ctrl.remoteStreams[id];
    if (!ctrl.isSharingScreen(id) || flux == null) {
      if (!pleinEcran || flux == null || !ctrl.cameraOuverte(id)) {
        return _remoteVideoTile(id);
      }
      return RTCVideoRendererObject(stream: flux, estUnEcran: true);
    }
    final nom = ctrl.participantNames[id] ?? tr(context, 'meet_participant');
    return ClipRRect(
      borderRadius: BorderRadius.circular(pleinEcran ? 0 : 12),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Fond NOIR sous l'écran : affiché en entier, il ne remplit pas la
          // case et laisse deux bandes. Du noir franc les rend muettes.
          const ColoredBox(color: Colors.black),
          RTCVideoRendererObject(stream: flux, estUnEcran: true),
          // CE QUI DIT « ÉCRAN » ET NON « CAMÉRA ».
          if (!pleinEcran)
            Positioned(
              left: 10,
              bottom: 10,
              right: 10,
              child: Row(
                children: [
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.screen_share, color: AlanyaColors.gold, size: 14),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              tr(context, 'meet_sharing_screen', {'nom': nom}),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Le plein écran : le grand cadre seul, en entier sur fond noir. Toucher
  /// l'image, la croix ou le retour du téléphone revient à la scène.
  Widget _vuePleinEcran(MeetingController ctrl, String id) {
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: () => setState(() => _pleinEcran = false),
            child: _grandCadre(ctrl, id, pleinEcran: true),
          ),
          Positioned(
            top: 8,
            right: 8,
            child: IconButton.filledTonal(
              tooltip: tr(context, 'meet_exit_full_screen'),
              icon: const Icon(Icons.fullscreen_exit),
              onPressed: () => setState(() => _pleinEcran = false),
            ),
          ),
        ],
      ),
    );
  }

  Widget _localVideo({required bool isLarge}) {
    final ctrl = context.watch<MeetingController>();
    final stream = ctrl.localStream;
    final Widget child;
    if (ctrl.partageParMoi) {
      // Pas mon propre écran : il se montrerait lui-même, à l'infini.
      child = Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: const Color(0xFF2A2A2A),
          borderRadius: BorderRadius.circular(isLarge ? 16 : 12),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.screen_share,
                color: AlanyaColors.gold, size: isLarge ? 40 : 22),
            const SizedBox(height: 6),
            Flexible(
              child: Text(
                tr(context, 'meet_share_mine'),
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: Colors.white70, fontSize: isLarge ? 14 : 11),
              ),
            ),
          ],
        ),
      );
    } else if (stream == null || ctrl.isCameraOff) {
      child = _avatarPlaceholder(
        name: context.read<AuthController>().user?.pseudo ?? "Moi",
        isLarge: isLarge,
      );
    } else {
      child = ClipRRect(
        borderRadius: BorderRadius.circular(isLarge ? 16 : 12),
        child: RTCVideoRendererObject(stream: stream),
      );
    }
    // Indicateur de main levée sur sa propre vignette (comme chez les pairs),
    // sinon en vidéo on ne voyait rien se passer quand on levait la main.
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        _cadreParole(ctrl.jeParle, isLarge ? 16 : 12),
        // Les commandes se cachent : mon micro coupé doit rester visible.
        if (ctrl.isMuted)
          const Positioned(
            right: 6,
            bottom: 6,
            child: CircleAvatar(
              radius: 12,
              backgroundColor: Colors.red,
              child: Icon(Icons.mic_off, color: Colors.white, size: 14),
            ),
          ),
        if (ctrl.myHandRaised)
          Positioned(
            left: 6,
            top: 6,
            child: Container(
              padding: const EdgeInsets.all(5),
              decoration: const BoxDecoration(
                color: AlanyaColors.gold,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.back_hand, color: Colors.white, size: 16),
            ),
          ),
      ],
    );
  }

  Widget _remoteVideoTile(String peerId) {
    final ctrl = context.watch<MeetingController>();
    final stream = ctrl.remoteStreams[peerId];
    final name = ctrl.participantNames[peerId] ?? tr(context, 'meet_participant');
    final avatarUrl = ctrl.participantAvatars[peerId];
    final muted = ctrl.isPeerMuted(peerId);
    final hand = ctrl.isHandRaised(peerId);
    // Le serveur accepte DEUX présentateurs à la fois et laisse le client
    // trancher : celui qui n'a pas le grand cadre garde sa vignette, mais son
    // écran y reste montré en entier, pas rogné comme un visage.
    final partage = ctrl.isSharingScreen(peerId);
    // Quatre caméras au plus (23/12/2026) : une caméra fermée d'après le
    // serveur montre la photo, pas une image noire.
    final hasVideo = stream != null && (partage || ctrl.cameraOuverte(peerId));

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (hasVideo) ...[
            if (partage) const ColoredBox(color: Colors.black),
            RTCVideoRendererObject(stream: stream, estUnEcran: partage),
          ] else
            _avatarPlaceholder(
                name: name, isLarge: false, avatarUrl: avatarUrl),
          _cadreParole(ctrl.parle(peerId), 12),
          // Bandeau nom + état muet
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                  ),
                ),
                if (muted) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(
                      color: Colors.red,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.mic_off,
                        color: Colors.white, size: 14),
                  ),
                ],
                if (hand) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(
                      color: AlanyaColors.gold,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.back_hand,
                        color: Colors.white, size: 14),
                  ),
                ],
                if (partage) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(
                      color: AlanyaColors.forest,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.screen_share,
                        color: Colors.white, size: 14),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Vert vif, le même que dans les appels.
  static const _vertParole = Color(0xFF34C759);

  /// Le cadre de la vignette de celui qui parle (06/11/2026), posé
  /// PAR-DESSUS l'image sans la réduire ni la décaler.
  Widget _cadreParole(bool parle, double rayon) {
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(rayon),
            border: Border.all(
              color: parle ? _vertParole : Colors.transparent,
              width: 3,
            ),
          ),
        ),
      ),
    );
  }

  Widget _avatarPlaceholder({
    required String name,
    required bool isLarge,
    String? avatarUrl,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF2A2A2A),
        borderRadius: BorderRadius.circular(isLarge ? 16 : 12),
      ),
      child: Center(
        child: AvatarCircle(
          name: name,
          avatarUrl: avatarUrl,
          radius: isLarge ? 40 : 24,
          backgroundColor: AlanyaColors.terracotta.withValues(alpha: 0.6),
        ),
      ),
    );
  }

  Widget _buildControls() {
    return ListenableBuilder(
      listenable: context.read<MeetingController>(),
      builder: (_, __) {
        final ctrl = context.read<MeetingController>();
        final video = ctrl.activeIsVideo;
        final arreterDAbord = tr(context, 'meet_share_camera');
        return CommandesSalle(
          microCoupe: ctrl.isMuted,
          onMicro: ctrl.toggleMute,
          cameraEteinte: ctrl.isCameraOff,
          demandeCamera: ctrl.demandeCamera,
          // Mon écran tient ma ligne vidéo : pas les deux à la fois.
          onCamera: !video
              ? null
              : ctrl.partageParMoi
                  ? () => showAppSnackBar(arreterDAbord)
                  : ctrl.toggleCamera,
          onRetourner: video ? () => ctrl.switchCamera() : null,
          partageEnCours: ctrl.partageParMoi,
          onPartage: ctrl.partagePossible ? ctrl.basculerPartage : null,
          hautParleur: ctrl.isSpeakerOn,
          onHautParleur: () => ctrl.toggleSpeaker(),
          reactionsOuvertes: _choixReaction,
          onReagir: () => setState(() => _choixReaction = !_choixReaction),
          onQuitter: _leave,
        );
      },
    );
  }

  /// Colonne de droite d'une ligne de la fiche participants : ce que fait la
  /// personne, dans l'ordre où on le cherche — sa main, son écran, son micro.
  ///
  /// Le micro y figure TOUJOURS, les deux autres seulement quand ils ont lieu
  /// d'être : c'est la fiche qu'on ouvre pour savoir qui demande la parole
  /// quand le bandeau n'annonce qu'un décompte.
  Widget _etatParticipant({
    required bool muted,
    required bool hand,
    required bool partage,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hand) ...[
          const Icon(Icons.back_hand, color: AlanyaColors.gold, size: 18),
          const SizedBox(width: 10),
        ],
        if (partage) ...[
          // `forestLight` et non `forest` : le vert du thème se lit mal sur le
          // fond sombre de la salle — la palette le dit déjà pour l'écran
          // d'appel. Ici l'icône n'a pas de pastille pleine pour la porter.
          const Icon(Icons.screen_share,
              color: AlanyaColors.forestLight, size: 18),
          const SizedBox(width: 10),
        ],
        Icon(
          muted ? Icons.mic_off : Icons.mic,
          color: muted ? Colors.red : Colors.white54,
          size: 20,
        ),
      ],
    );
  }

  /// Les actions de l'organisateur sur un participant : couper son micro, ou sa
  /// caméra.
  ///
  /// COUPER N'EST PAS BÂILLONNER. L'autre pourra se rallumer aussitôt, et c'est
  /// voulu : ce geste sert à faire taire un micro oublié dans une pièce
  /// bruyante. Les libellés le disent donc au présent — « Couper le micro » — et
  /// jamais « Interdire » ou « Verrouiller », qui promettraient un pouvoir que
  /// le protocole n'a pas.
  ///
  /// Pas de confirmation avant d'agir : le geste est immédiat et se répare d'un
  /// mot, comme dans Meet. Le bandeau qui suit sert d'accusé de réception, sans
  /// quoi l'organisateur ne saurait pas si sa demande est partie — le serveur,
  /// lui, ne répond rien quand il refuse.
  Widget _menuOrganisateur(MeetingController ctrl, String peerId, String nom) {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert, color: Colors.white54, size: 20),
      tooltip: tr(context, 'meet_actions'),
      color: const Color(0xFF2A2A2A),
      onSelected: (action) {
        if (action == "exclure") {
          _confirmeExclusion(peerId, nom);
          return;
        }
        ctrl.couperParticipant(peerId, action);
        showAppSnackBar(action == "audio"
            ? tr(context, 'meet_mic_of', {'nom': nom})
            : tr(context, 'meet_cam_of', {'nom': nom}));
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: "audio",
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.mic_off, color: Colors.white),
            title:
                Text(tr(context, 'meet_mute_mic'), style: const TextStyle(color: Colors.white)),
          ),
        ),
        // ⚠️ `widget.isVideo` ET NON `ctrl.activeIsVideo` : le second dit
        // comment MOI j'ai rejoint, pas ce qu'est la réunion. L'organisateur
        // dont la caméra a échoué au démarrage entre en audio seul, et ne
        // pourrait alors plus couper la caméra de personne dans une réunion qui
        // en est pourtant une.
        if (widget.isVideo)
          PopupMenuItem(
            value: "video",
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.videocam_off, color: Colors.white),
              title: Text(tr(context, 'meet_camera_off_action'),
                  style: const TextStyle(color: Colors.white)),
            ),
          ),
        const PopupMenuDivider(),
        // Séparé des deux coupures, et en rouge : couper se répare d'un geste,
        // exclure efface la place de quelqu'un. Deux gestes de nature
        // différente ne se ressemblent pas dans un menu.
        PopupMenuItem(
          value: "exclure",
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.person_remove, color: Colors.redAccent),
            title: Text(tr(context, 'meet_expel_action'),
                style: const TextStyle(color: Colors.redAccent)),
          ),
        ),
      ],
    );
  }

  /// Exclure demande confirmation — couper, non.
  ///
  /// 🔴 LA DIFFÉRENCE EST DANS CE QUI SE RÉPARE. Un micro coupé se rallume ;
  /// une exclusion efface la ligne du participant, et l'exclu ne peut plus
  /// rentrer par la porte du `join`. Un geste sans retour se confirme.
  Future<void> _confirmeExclusion(String peerId, String nom) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(ctx, 'meet_expel_q')),
        content: Text(
            tr(ctx, 'meet_expel_body', {'nom': nom})),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr(ctx, 'cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr(ctx, 'meet_expel_confirm'),
                style: TextStyle(color: dangerOf(context))),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context
          .read<MeetingsRepository>()
          .exclureParticipant(widget.meetingId, peerId);
      if (!mounted) return;
      // Rien n'est retiré de la grille ici : c'est le serveur qui annonce le
      // départ à toute la salle (`meeting_user_left`), et le contrôleur suit.
      // Le faire aussi localement ferait disparaître la vignette deux fois.
      showAppSnackBar(tr(context, 'meet_expelled', {'nom': nom}));
    } on ApiException catch (e) {
      showAppSnackBar(e.message);
    } catch (_) {
      showAppSnackBar(tr(context, 'server_unreachable'));
    }
  }

  void _showChat() {
    final ctrl = context.read<MeetingController>();
    ctrl.setChatOpen(true);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return _MeetingChatPanel(controller: ctrl);
      },
    ).whenComplete(() => ctrl.setChatOpen(false));
  }

  void _showParticipants() {
    final me = context.read<AuthController>().user;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return ListenableBuilder(
          listenable: context.read<MeetingController>(),
          builder: (_, __) {
            final ctrl = context.read<MeetingController>();
            // Liste des participants présents (et non des seuls noms résolus).
            final peerIds = ctrl.peerIds;
            // Et ceux qui sont ATTENDUS : invités, pas encore entrés. C'est la
            // seule partie de cette fiche qui bouge quand l'organisateur ajoute
            // quelqu'un en cours de séance — un ajouté n'est pas dans la salle
            // tant qu'il n'a pas franchi la porte, et le compteur du haut, qui
            // dit qui est là, n'a donc aucune raison de bouger avec lui.
            final attendus = ctrl.invitesAbsents;
            // Et ceux qui ne sont même pas encore invités : PROPOSÉS, en
            // attente que l'organisateur tranche. Le serveur ne rend cette
            // liste qu'à qui elle regarde — elle est donc vide pour les autres.
            final demandes = ctrl.demandesEnAttente;
            final microsCoupes = tr(context, 'meet_mute_all_done');
            final camerasCoupees = tr(context, 'meet_cams_off_all_done');
            return SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(tr(context, 'meet_participants'),
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold)),
                        ),
                        Text("${ctrl.participantCount}",
                            style: const TextStyle(color: Colors.white54)),
                        // Faire entrer quelqu'un EN COURS de réunion, sans la
                        // quitter. L'organisateur AJOUTE, un participant
                        // PROPOSE — deux gestes différents, deux libellés
                        // différents, et c'est le serveur qui tranche vraiment.
                        const SizedBox(width: 8),
                        IconButton(
                          tooltip: ctrl.jeSuisOrganisateur
                              ? tr(context, 'meet_add_one_participant')
                              : tr(context, 'meet_propose_one_participant'),
                          icon: Icon(
                            ctrl.jeSuisOrganisateur
                                ? Icons.person_add_alt_1
                                : Icons.person_add_alt,
                            color: Colors.white,
                          ),
                          onPressed: () {
                            // La feuille se referme d'abord : deux feuilles
                            // modales empilées laisseraient le sélecteur de
                            // contacts sous celle-ci.
                            Navigator.of(ctx).pop();
                            if (ctrl.jeSuisOrganisateur) {
                              _ajouterParticipants();
                            } else {
                              _proposerParticipant();
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                  // L'ORGANISATEUR COUPE TOUT LE MONDE (23/12/2026). Chacun peut
                  // se rallumer ensuite ; lui garde son micro et sa caméra. La
                  // feuille se referme : le message s'affiche dessous.
                  if (ctrl.jeSuisOrganisateur)
                    CouperTout(
                      onMicros: () {
                        Navigator.of(ctx).pop();
                        ctrl.couperTout("audio");
                        showAppSnackBar(microsCoupes);
                      },
                      onCameras: !widget.isVideo
                          ? null
                          : () {
                              Navigator.of(ctx).pop();
                              ctrl.couperTout("video");
                              showAppSnackBar(camerasCoupees);
                            },
                    ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        // Moi
                        ListTile(
                          leading: AvatarCircle(
                            name: me?.pseudo ?? "Moi",
                            avatarUrl: me?.avatarUrl,
                            radius: 18,
                            backgroundColor: AlanyaColors.terracotta,
                          ),
                          title: Text(me?.pseudo ?? tr(context, 'you'),
                              style: const TextStyle(color: Colors.white)),
                          trailing: _etatParticipant(
                            muted: ctrl.isMuted,
                            hand: ctrl.myHandRaised,
                            partage: false,
                          ),
                        ),
                        const Divider(color: Colors.white12, height: 1),
                        // Autres
                        ...peerIds.map((peerId) {
                          final name =
                              ctrl.participantNames[peerId] ?? tr(context, 'meet_participant');
                          final avatar = ctrl.participantAvatars[peerId];
                          final muted = ctrl.isPeerMuted(peerId);
                          return ListTile(
                            leading: AvatarCircle(
                              name: name,
                              avatarUrl: avatar,
                              radius: 18,
                              backgroundColor: AlanyaColors.forest,
                            ),
                            title: Text(name,
                                style: const TextStyle(color: Colors.white)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _etatParticipant(
                                  muted: muted,
                                  hand: ctrl.isHandRaised(peerId),
                                  partage: ctrl.isSharingScreen(peerId),
                                ),
                                // Réservé à l'organisateur, et c'est la fiche
                                // des participants qui l'accueille : c'est déjà
                                // là qu'on vient voir qui a la main levée et
                                // quel micro reste ouvert.
                                if (ctrl.jeSuisOrganisateur)
                                  _menuOrganisateur(ctrl, peerId, name),
                              ],
                            ),
                          );
                        }),
                        // --- Invités qui ne sont pas encore là ---
                        //
                        // Séparés des présents, et jamais mêlés à eux : on ne
                        // peut ni couper leur micro, ni leur donner la parole,
                        // ni les voir. Les fondre dans la même liste ferait
                        // croire à des gens muets plutôt qu'à des gens absents.
                        if (attendus.isNotEmpty) ...[
                          const Divider(color: Colors.white12, height: 1),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                            child: Text(
                              tr(context, 'meet_expected', {'n': '${attendus.length}'}),
                              style: const TextStyle(
                                color: Colors.white54,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                          ...attendus.map((invite) {
                            return ListTile(
                              leading: Opacity(
                                // L'absence se voit d'abord : une pastille
                                // seule se confondrait avec les autres états
                                // déjà posés sur les avatars présents.
                                opacity: 0.45,
                                child: AvatarCircle(
                                  name: invite.nom,
                                  avatarUrl: invite.avatarUrl,
                                  radius: 18,
                                  backgroundColor: AlanyaColors.forest,
                                ),
                              ),
                              title: Text(
                                invite.nom,
                                style: const TextStyle(color: Colors.white54),
                              ),
                              subtitle: Text(
                                tr(context, 'meet_guest_not_arrived'),
                                style: const TextStyle(
                                    color: Colors.white38, fontSize: 12),
                              ),
                            );
                          }),
                        ],

                        // --- Demandes en attente d'approbation ---
                        //
                        // 🔴 EN DERNIER, ET SÉPARÉES DES ATTENDUS. Un attendu
                        // est ACQUIS : il viendra ou pas, mais sa place est
                        // faite. Celui-ci n'est que PROPOSÉ — l'organisateur
                        // n'a pas tranché, et il pourrait ne jamais entrer.
                        // Les fondre ensemble ferait compter comme venant
                        // quelqu'un qui n'a même pas été accepté.
                        //
                        // ⚠️ QUI VOIT CETTE SECTION : l'organisateur, qui
                        // tranche, et le proposant, pour sa propre demande.
                        // Personne d'autre — et ce n'est pas cet écran qui le
                        // décide, c'est le serveur qui ne rend à chacun que ce
                        // qui le regarde. La personne proposée, elle, n'est au
                        // courant de rien : un refus doit lui rester invisible.
                        if (demandes.isNotEmpty) ...[
                          const Divider(color: Colors.white12, height: 1),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                            child: Text(
                              ctrl.jeSuisOrganisateur
                                  ? tr(context, 'meet_to_approve', {'n': '${demandes.length}'})
                                  : tr(context, 'meet_your_requests', {'n': '${demandes.length}'}),
                              style: const TextStyle(
                                color: Colors.white54,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                          ...demandes.map(
                            (d) => TuileDemandeInvitation(
                              demande: d,
                              jeSuisOrganisateur: ctrl.jeSuisOrganisateur,
                              jeSuisLeProposant: d.demandeur.id == me?.id,
                              actif: !_trancheEnCours,
                              surFondSombre: true,
                              onAccepter: () => _trancheDepuisLaSalle(d, true),
                              onRefuser: () => _trancheDepuisLaSalle(d, false),
                              onRetirer: () => _retireDepuisLaSalle(d),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// Panneau de chat de la réunion (éphémère, style Google Meet).
class _MeetingChatPanel extends StatefulWidget {
  const _MeetingChatPanel({required this.controller});
  final MeetingController controller;

  @override
  State<_MeetingChatPanel> createState() => _MeetingChatPanelState();
}

class _MeetingChatPanelState extends State<_MeetingChatPanel> {
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  /// Nombre de messages au dernier recalage du défilement. Voir [build].
  int _dernierCompte = 0;

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  /// Envoie et vide le champ. RIEN N'EST AFFICHÉ ICI : le message revient par le
  /// serveur, qui le renvoie à toute la salle, l'expéditeur compris. C'est ce
  /// retour qui l'ajoute au fil — et donc son arrivée, et non ce clic, qui fait
  /// descendre le défilement.
  void _send() {
    final text = _inputCtrl.text;
    if (text.trim().isEmpty) return;
    widget.controller.sendChatMessage(text);
    _inputCtrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ListenableBuilder(
        listenable: widget.controller,
        builder: (_, __) {
          final messages = widget.controller.chatMessages;
          /*
           * ⚠️ LE DÉFILEMENT NE SE RECALE QUE SI UN MESSAGE EST ARRIVÉ.
           *
           * Le contrôleur notifie CHAQUE SECONDE — c'est son minuteur de salle
           * qui bat — et ce panneau se reconstruit d'autant. Recaler à chaque
           * reconstruction arrachait le fil des mains de qui remontait le lire :
           * une seconde plus tard, il était rejeté tout en bas.
           */
          if (messages.length != _dernierCompte) {
            _dernierCompte = messages.length;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (_scrollCtrl.hasClients) {
                _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
              }
            });
          }
          return SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Poignée
                Container(
                  margin: const EdgeInsets.only(top: 12, bottom: 8),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(tr(context, 'meet_room_messages'),
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold)),
                  ),
                ),
                const Divider(color: Colors.white12, height: 1),
                Flexible(
                  child: messages.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              tr(context, 'meet_no_messages'),
                              style: const TextStyle(color: Colors.white54),
                            ),
                          ),
                        )
                      : ListView.builder(
                          controller: _scrollCtrl,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          itemCount: messages.length,
                          itemBuilder: (_, i) {
                            final m = messages[i];
                            return _ChatBubble(message: m);
                          },
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _inputCtrl,
                          style: const TextStyle(color: Colors.white),
                          textCapitalization: TextCapitalization.sentences,
                          minLines: 1,
                          maxLines: 4,
                          onSubmitted: (_) => _send(),
                          decoration: InputDecoration(
                            hintText: tr(context, 'meet_your_message'),
                            hintStyle: const TextStyle(color: Colors.white38),
                            filled: true,
                            fillColor: Colors.white.withValues(alpha: 0.08),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 10),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      CircleAvatar(
                        backgroundColor: AlanyaColors.forest,
                        child: IconButton(
                          icon: const Icon(Icons.send, color: Colors.white),
                          onPressed: _send,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({required this.message});
  final MeetingChatMessage message;

  String _time(DateTime dt) {
    final local = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return "${two(local.hour)}:${two(local.minute)}";
  }

  @override
  Widget build(BuildContext context) {
    final isMine = message.mine;
    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.75,
        ),
        decoration: BoxDecoration(
          color: isMine
              ? AlanyaColors.forest
              : Colors.white.withValues(alpha: 0.12),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(14),
            topRight: const Radius.circular(14),
            bottomLeft: isMine ? const Radius.circular(14) : Radius.zero,
            bottomRight: isMine ? Radius.zero : const Radius.circular(14),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isMine)
              Text(
                message.fromName,
                style: const TextStyle(
                  color: AlanyaColors.gold,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            Text(
              message.text,
              style: const TextStyle(color: Colors.white, fontSize: 14),
            ),
            const SizedBox(height: 2),
            Text(
              _time(message.sentAt),
              style: const TextStyle(color: Colors.white60, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }
}

/// Wrapper simple pour afficher un flux WebRTC.
class RTCVideoRendererObject extends StatefulWidget {
  const RTCVideoRendererObject({
    super.key,
    required this.stream,
    this.estUnEcran = false,
  });
  final MediaStream stream;

  /// Ce flux est un ÉCRAN PARTAGÉ, et non un visage. Deux conséquences, et
  /// c'est tout le sujet :
  ///
  ///  - l'image est montrée EN ENTIER (`contain`) au lieu d'être rognée pour
  ///    remplir la case. Un visage recadré reste un visage ; un écran recadré
  ///    perd la barre d'outils, la ligne de code ou la colonne du tableau
  ///    qu'on partageait justement ;
  ///  - elle n'est JAMAIS retournée en miroir : on y lit du texte.
  ///
  /// Le drapeau vient du verbe serveur `meeting_screen` et de nulle part
  /// ailleurs : la piste d'un écran emprunte le même tuyau que celle d'une
  /// caméra, et rien dans WebRTC ne dit ce qu'elle montre.
  final bool estUnEcran;

  @override
  State<RTCVideoRendererObject> createState() => _RTCVideoRendererObjectState();
}

class _RTCVideoRendererObjectState extends State<RTCVideoRendererObject> {
  final _renderer = RTCVideoRenderer();
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    // ⚠️ ORDRE IMPORTANT : il faut initialiser le renderer AVANT de lui affecter
    // un flux. Affecter srcObject avant initialize() ne crée pas de texture et
    // la vidéo ne s'affiche jamais (écran figé/chargement infini), même si le
    // flux circule. C'est l'ordre utilisé par l'écran d'appel, qui fonctionne.
    await _renderer.initialize();
    _pisteAffichee = _pisteVideo();
    _renderer.srcObject = widget.stream;
    if (mounted) setState(() => _initialized = true);
  }

  /// La piste vidéo que l'affichage montre, pour voir qu'elle a changé.
  String? _pisteAffichee;

  String? _pisteVideo() {
    final pistes = widget.stream.getVideoTracks();
    return pistes.isEmpty ? null : pistes.first.id;
  }

  @override
  void didUpdateWidget(covariant RTCVideoRendererObject oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_initialized) return;
    // Le flux peut changer (négociation qui aboutit, bascule de caméra) une
    // fois le renderer déjà initialisé : on réaffecte sans le recréer.
    //
    // 🐛 ET SA PISTE VIDÉO AUSSI (23/12/2026, signalé par le user) : un écran
    // partagé depuis le web arrive comme une NOUVELLE piste ajoutée au flux
    // déjà reçu du participant. Le flux restant le même objet, l'affichage ne
    // se rebranchait pas et montrait toujours l'ancienne image (ou rien) : il
    // fallait sortir de la réunion et revenir pour voir l'écran. On rebranche
    // donc dès que la piste vidéo du flux n'est plus la même.
    final piste = _pisteVideo();
    if (oldWidget.stream != widget.stream || piste != _pisteAffichee) {
      _pisteAffichee = piste;
      _renderer.srcObject = null;
      _renderer.srcObject = widget.stream;
    }
  }

  @override
  void dispose() {
    _renderer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_initialized) {
      return const Center(
          child: CircularProgressIndicator(color: Colors.white));
    }
    return RTCVideoView(
      _renderer,
      // Écrit noir sur blanc plutôt que laissé à la valeur par défaut : le jour
      // où l'on retournera la vignette de sa propre caméra — c'est l'usage —,
      // il faudra que ce faux-là reste vrai pour un écran.
      mirror: false,
      objectFit: widget.estUnEcran
          ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain
          : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
    );
  }
}
