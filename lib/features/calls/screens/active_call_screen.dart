import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:provider/provider.dart';

import '../../../l10n/app_localizations.dart';
import '../../../core/app_snackbar.dart';
import '../../../core/authed_api.dart';
import '../../../core/in_app_notifier.dart';
import '../../../core/push_service.dart';
import '../../../theme/alanya_theme.dart';
import '../../../widgets/avatar_circle.dart';
import '../../../widgets/call_rating_sheet.dart';
import '../../../widgets/contact_picker_sheet.dart';
import '../../../services/e2ee/e2ee_fournisseur.dart';
import '../../auth/auth_controller.dart';
import '../../chat/chat_repository.dart';
import '../../chat/screens/chat_screen.dart';
import '../../media/media_repository.dart';
import '../../status/reponse_statut.dart';
import '../appel_entrant_reduit.dart';
import '../call_controller.dart';
import '../disposition_vignettes.dart';
import '../widgets/call_avatar_waves.dart';
import '../widgets/ivr_panel.dart';
import '../widgets/plainte_recorder.dart';
import '../widgets/queue_status_sheet.dart';

/// Le fond des écrans d'appel (07/11/2026) : la terre cuite de l'application,
/// du clair au soutenu. Le brun chocolat d'avant était jugé trop sombre. Même
/// dégradé que l'écran d'appel natif (`res/values/callkit_colors.xml`).
const degradeEcranAppel = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [AlanyaColors.terracottaLight, AlanyaColors.terracotta, Color(0xFF9C4B2C)],
);

class ActiveCallScreen extends StatefulWidget {
  const ActiveCallScreen({super.key, this.incoming = false});

  final bool incoming;

  @override
  State<ActiveCallScreen> createState() => _ActiveCallScreenState();
}

class _ActiveCallScreenState extends State<ActiveCallScreen>
    with WidgetsBindingObserver {
  CallController? _calls;
  Timer? _timer;
  int _elapsed = 0;
  final _localRenderer = RTCVideoRenderer();
  final Map<String, RTCVideoRenderer> _remoteRenderers = {};
  bool _renderersReady = false;
  bool _popping = false;
  bool _actionBusy = false;

  // Lot 3 — UI vidéo dynamique (1-1) : quel flux est en plein écran, et
  // position du cadre flottant (PiP) déplaçable.
  bool _localIsMain = false;

  /// La barre « Autres participants (N) » est dépliée (23/12/2026).
  bool _autresOuverts = false;
  Offset? _pipPos;

  // Lot 6 — polish : auto-masquage des contrôles (vidéo) + drag animé du PiP.
  bool _controlsVisible = true;
  bool _autoHideArmed = false;
  Timer? _hideTimer;
  bool _pipDragging = false;

  void _scheduleAutoHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _controlsVisible = false);
    });
  }

  void _onTapScreen(bool autoHideActive) {
    if (!autoHideActive)
      return; // audio / sonnerie : contrôles toujours visibles
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleAutoHide();
  }

  // Instant où l'appel est passé en "ongoing" (décrochage) — base du garde-fou
  // de connexion média (voir _timer).
  DateTime? _ongoingSince;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initRenderers();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final cc = _calls;
      if (cc == null || cc.activeRole != ActiveCallRole.ongoing) return;
      // Démarre le chrono de connexion au passage réel en "ongoing" (décrochage),
      // pas à l'ouverture de l'écran — sinon, chez l'appelant, il expirait pendant
      // la sonnerie et ne surveillait jamais la vraie phase de connexion.
      _ongoingSince ??= DateTime.now();
      if (cc.mediaConnected) {
        setState(() => _elapsed++);
      } else if (DateTime.now().difference(_ongoingSince!).inSeconds >= 35) {
        // Le média ne s'est pas connecté 35s après le décrochage → on abandonne.
        showAppSnackBar(tr(context, 'call_connect_failed'));
        _hangUp(cc);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final cc = context.read<CallController>();
    if (_calls == cc) return;
    _calls?.removeListener(_onCallChanged);
    _calls = cc;
    _calls!.addListener(_onCallChanged);
    // Lot 2 : prévient l'appelant que l'écran d'appel est affiché ici
    // (→ « En train de sonner… » chez lui).
    if (widget.incoming) {
      // L'écran plein remplace le bandeau réduit : jamais les deux à la fois.
      InAppNotifier.instance.dismissCall();
      _calls!.notifyRingingDisplayed();
      // La caméra déjà active pendant que ça sonne, comme sur WhatsApp.
      unawaited(_calls!.ouvrirApercuEntrant());
    }
    // Lot 2b : l'écran plein-écran est visible → masque le bandeau global.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _calls?.setCallScreenVisible(true);
    });
  }

  void _onCallChanged() {
    if (!mounted) return;
    final cc = _calls;
    if (cc != null && !cc.isBusy) {
      // Lu AVANT de fermer l'écran : `consumePendingRating` ne rend qu'une
      // fois, et un appel sans idHist (jamais atteint un agent) rend nul.
      final idHist = cc.consumePendingRating();
      _popScreen();
      if (idHist != null) _afficherNotePostAppel(idHist);
    }
    if (mounted) _syncStreams();
  }

  /// Affiche la feuille de notation une fois l'écran d'appel refermé.
  ///
  /// ⚠️ Sur le contexte GLOBAL (`PushService.navigatorKey`), pas `context` de
  /// cet écran : `_popScreen()` vient de le retirer de la pile, et un contexte
  /// démonté ne peut plus ouvrir de feuille modale. `addPostFrameCallback`
  /// laisse le temps à l'animation de fermeture de démarrer avant d'empiler
  /// la feuille par-dessus.
  void _afficherNotePostAppel(String idHist) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = PushService.navigatorKey.currentContext;
      if (ctx == null) return;
      CallRatingSheet.show(ctx, idHist: idHist, api: ctx.read<AuthedApi>());
    });
  }

  Future<void> _initRenderers() async {
    await _localRenderer.initialize();
    if (mounted) setState(() => _renderersReady = true);
    _syncStreams();
  }

  Future<RTCVideoRenderer> _rendererFor(String peerId) async {
    var r = _remoteRenderers[peerId];
    if (r == null) {
      r = RTCVideoRenderer();
      await r.initialize();
      _remoteRenderers[peerId] = r;
    }
    return r;
  }

  void _syncStreams() async {
    if (!_renderersReady || !mounted) return;
    final cc = _calls;
    if (cc == null) return;
    final local = cc.localStream ?? cc.apercuEntrant;
    if (_localRenderer.srcObject != local) {
      _localRenderer.srcObject = local;
    }

    final remotes = cc.remoteStreams;
    for (final id in remotes.keys) {
      final r = await _rendererFor(id);
      if (r.srcObject != remotes[id]) {
        r.srcObject = remotes[id];
      }
    }
    final stale = _remoteRenderers.keys
        .where((k) => !remotes.containsKey(k))
        .toList();
    for (final id in stale) {
      await _remoteRenderers.remove(id)?.dispose();
    }
    if (mounted) setState(() {});
  }

  /// Ferme CET écran, et lui seul.
  ///
  /// ⚠️ `Navigator.pop()` ferme la route DU DESSUS de la pile, qui n'est pas
  /// forcément celle-ci : une feuille de contacts, un menu ou une boîte de
  /// dialogue ouverte par-dessus l'appel se faisait fermer à sa place, et
  /// l'écran d'appel restait affiché sur un appel déjà terminé.
  ///
  /// `_popping` n'était par ailleurs jamais relâché : si la fermeture ne se
  /// produisait pas, l'écran devenait définitivement impossible à refermer.
  /// Il n'est désormais posé qu'une fois la fermeture réellement demandée.
  void _popScreen() {
    if (_popping || !mounted) return;
    final route = ModalRoute.of(context);
    if (route == null) return;
    final nav = Navigator.of(context);
    if (route.isCurrent) {
      _popping = true;
      nav.pop();
    } else if (route.isActive) {
      // Une autre route est passée par-dessus : on retire la nôtre de la pile
      // sans toucher à celle qui est au-dessus.
      _popping = true;
      nav.removeRoute(route);
    }
  }

  /// Réduit un appel QUI SONNE : l'écran se ferme, la sonnerie continue, et le
  /// bandeau d'appel entrant (Refuser / Répondre) apparaît en haut — la forme
  /// « en petit » de cet écran, comme le bandeau d'un appel en cours.
  ///
  /// La caméra de l'aperçu s'éteint : personne ne la regarde, et un voyant
  /// allumé sans écran inquiète à juste titre. Elle se rallume si l'on revient.
  void _reduireEntrant(CallController cc) {
    if (_popping) return;
    unawaited(cc.suspendreApercuEntrant());
    _popScreen();
    afficherAppelEntrantReduit(cc);
  }

  Future<void> _reject(CallController cc) async {
    if (_actionBusy) return;
    _actionBusy = true;
    try {
      await cc.rejectIncoming();
    } catch (_) {
      showAppSnackBar(tr(context, 'call_decline_failed'));
    } finally {
      _popScreen();
    }
  }

  Future<void> _accept(CallController cc) async {
    if (_actionBusy || _popping) return;
    _actionBusy = true;
    try {
      await cc.acceptIncoming();
      if (mounted) setState(() {});
    } on Object catch (e) {
      showAppSnackBar(tr(context, 'call_accept_failed'));
      debugPrint("[call] accept: $e");
    } finally {
      if (mounted) _actionBusy = false;
    }
  }

  Future<void> _hangUp(CallController cc) async {
    if (_actionBusy) return;
    _actionBusy = true;
    try {
      await cc.hangUp();
    } catch (_) {
      showAppSnackBar(tr(context, 'call_end_failed'));
    } finally {
      _popScreen();
    }
  }

  /*
   * 🔴 AU RETOUR AU PREMIER PLAN, ON RATTACHE LES IMAGES (guide du patron,
   * 31/10/2026). La surface de rendu peut avoir été détruite pendant
   * l'arrière-plan : le flux arrive encore, mais l'image affichée reste celle
   * d'avant. Détacher puis rattacher chaque flux relance l'affichage.
   */
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_rattacherLesImages());
  }

  Future<void> _rattacherLesImages() async {
    if (!_renderersReady || !mounted) return;
    final lecteurs = [_localRenderer, ..._remoteRenderers.values];
    final flux = [for (final r in lecteurs) r.srcObject];
    for (final r in lecteurs) {
      r.srcObject = null;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    if (!mounted) return;
    for (var i = 0; i < lecteurs.length; i++) {
      lecteurs[i].srcObject = flux[i];
    }
    setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _hideTimer?.cancel();
    // Lot 2b : l'écran n'est plus affiché → le bandeau reprend si l'appel continue.
    _calls?.setCallScreenVisible(false);
    _calls?.removeListener(_onCallChanged);
    _localRenderer.dispose();
    for (final r in _remoteRenderers.values) {
      r.dispose();
    }
    super.dispose();
  }

  /// Durée écoulée, calculée depuis `connectedSince` du contrôleur.
  ///
  /// ⚠️ UN COMPTEUR LOCAL REPART À ZÉRO à chaque construction de l'écran. Or
  /// l'écran se referme et se rouvre en cours d'appel — on le réduit, on
  /// revient par le bandeau — et le minuteur recommençait alors à 00:00 tandis
  /// que le bandeau, lui, affichait la vraie durée. Deux chiffres différents
  /// pour le même appel.
  ///
  /// `connectedSince` est la source unique documentée dans le contrôleur : la
  /// lire garantit que les deux affichages concordent toujours.
  String _formatElapsed(CallController cc) {
    final depuis = cc.connectedSince;
    final secondes = depuis == null
        ? 0
        : DateTime.now().difference(depuis).inSeconds;
    final m = secondes ~/ 60;
    final s = secondes % 60;
    return "${m.toString().padLeft(2, "0")}:${s.toString().padLeft(2, "0")}";
  }

  /// L'appel AFFICHÉ ICI est-il un appel vidéo ?
  ///
  /// ⚠️ La règle lisait `cc.incoming?.callType ?? cc.activeType`. Or `incoming`
  /// désigne l'appel qui SONNE, pas celui qui est affiché : si un second appel
  /// arrivait pendant une communication audio, son type prenait le dessus et
  /// l'interface basculait en vidéo pour l'appel en cours — caméra allumée
  /// comprise.
  ///
  /// `incoming` n'est donc consulté que tant qu'aucun appel n'est actif, c'est-
  /// à-dire pendant la sonnerie, qui est le cas qu'il servait à couvrir.
  bool _estVideo(CallController cc) {
    final enSonnerie =
        cc.activeRole != ActiveCallRole.ongoing && cc.incoming != null;
    final type = enSonnerie ? cc.incoming!.callType : cc.activeType;
    return type == "VIDEO";
  }

  /// Le pavé du standard est-il à l'écran ?
  ///
  /// Sert à rendre l'en-tête compact pour lui : c'est la seule situation où
  /// l'écran d'appel doit céder de la hauteur à ce qu'il contient. Pendant la
  /// mise en relation, le pavé a disparu au profit du rond de progression —
  /// l'avatar reprend donc sa taille normale.
  ///
  /// 🔴 **LA RÉPONSE VIENT DU PANNEAU LUI-MÊME** (`IvrPanel.afficheLePave`), et
  /// n'est plus redevinée ici. Cette fonction testait `etape == menu` : dès
  /// qu'une étape s'est ajoutée — la lecture d'un centre vocal —, le panneau
  /// montrait le pavé pendant que cet écran croyait le contraire. L'avatar
  /// repassait donc de 64 à 104 points au premier appui sur une touche, et le
  /// pavé, seul `Expanded` de la colonne, payait la différence en rétrécissant.
  /// C'est le défaut signalé par le user le 18/08/2026, de la même famille que
  /// celui du 17/08 : **tout ce qui varie au-dessus du pavé se prend sur lui**.
  bool _menuStandardAffiche(CallController cc) =>
      cc.ivr != null && IvrPanel.afficheLePave(cc.ivr!);

  String _statusText(CallController cc) {
    if (widget.incoming && cc.incoming != null) {
      final inc = cc.incoming!;
      if (inc.isGroup) {
        return tr(context, 'call_group_members', {'n': '${inc.memberCount}'});
      }
      return tr(context, 'incoming_call');
    }
    // Standard : personne ne sonne tant que l'appelant n'a pas choisi. Laisser
    // « Sonnerie… » dirait exactement le contraire de ce qui se passe.
    final ivr = cc.ivr;
    if (ivr != null) {
      /*
       * 🔴 `ivr.vocal` AUSSI, et pas seulement l'étape « menu » (18/08/2026).
       *
       * Sans lui, la ligne tombait sur `nomServiceChoisi ?? ""` dès qu'un son
       * se mettait à jouer — or ce champ n'est JAMAIS renseigné pour un centre
       * vocal, qui ne met en relation avec personne. Elle rendait donc "" et
       * disparaissait entièrement (le bloc appelant l'omet quand elle est vide,
       * volontairement, pour ne pas laisser un trou sous le nom).
       *
       * Deux dégâts d'un coup : le sous-titre s'évanouissait au premier appui,
       * et sa disparition rendait ~32 points au pavé, qui changeait donc de
       * taille — le second morceau du défaut signalé.
       *
       * Un centre vocal reste un serveur vocal du début à la fin de l'appel :
       * son sous-titre n'a aucune raison de bouger.
       */
      if (ivr.etape == IvrEtape.menu || ivr.vocal) {
        return tr(context, 'company_center_vocal');
      }
      /*
       * Sous le nom du centre : `nom_service`, et RIEN s'il est vide — demande
       * du user du 12/08/2026, qui remplace « Mise en relation — <libelle> ».
       *
       * On ne replie PAS sur `serviceChoisi` : ce serait remettre `libelle`,
       * c'est-à-dire le nom interne de la ligne `center`, sous les yeux de
       * l'appelant. Et l'information « on vous met en relation » n'est pas
       * perdue pour autant — le panneau juste en dessous l'écrit en toutes
       * lettres, sous le rond de progression.
       */
      return ivr.nomServiceChoisi ?? "";
    }
    if (cc.activeRole == ActiveCallRole.outgoing) {
      // Le serveur n'a pas encore créé l'appel : rien ne sonne encore.
      if (cc.enPreparation) return tr(context, 'call_calling');
      if (cc.isGroupCall) return tr(context, 'call_group_ringing');
      return cc.remoteRinging
          ? tr(context, 'call_ringing_remote')
          : tr(context, 'call_ringing');
    }
    if (cc.activeRole == ActiveCallRole.ongoing) {
      /*
       * ⚠️ « Reconnexion… » PASSE DEVANT LE CHRONOMÈTRE, et le chronomètre
       * n'est pas remis à zéro pour autant : l'appel n'a pas recommencé, il
       * traverse un trou. C'est aussi ce qui distingue cet état de
       * « Connexion en cours… », qui décrit un appel qui n'a jamais abouti.
       */
      if (cc.reconnexionEnCours) return tr(context, 'call_reconnecting');
      // « 02:15 · Connexion faible » (31/10/2026), comme WhatsApp.
      if (cc.mediaConnected) {
        return cc.connexionFaible
            ? "${_formatElapsed(cc)} · ${tr(context, 'call_weak_connection')}"
            : _formatElapsed(cc);
      }
      return tr(context, 'call_connecting');
    }
    return tr(context, 'call_connecting');
  }

  /// [afficheCommeGroupe] et non `cc.isGroupCall` : après un transfert, l'appel
  /// est techniquement multi-partie pendant un instant, mais celui qui reste doit
  /// continuer à vivre un tête-à-tête. Un décompte de participants lui
  /// apprendrait qu'un tiers est entré, ce que le badge « Invité » dit déjà,
  /// sans le nommer.
  String _mediaHint(CallController cc, bool afficheCommeGroupe) {
    if (cc.activeRole != ActiveCallRole.ongoing) return "";
    if (afficheCommeGroupe) {
      return tr(context, 'call_connected_in_call', {'a': '${cc.connectedPeerCount}', 'b': '${cc.joinedParticipantIds.length}'});
    }
    if (cc.mediaConnected) {
      // return cc.activeType == "VIDEO" ? "Vidéo connectée" : "Audio connectée";
      return tr(context, 'call_ongoing_dots');
    }
    return "";
  }

  @override
  Widget build(BuildContext context) {
    final cc = context.watch<CallController>();

    // --- Interlocuteur affiché : calculé depuis les participants RÉELLEMENT
    // présents (pas depuis activePeerName figé) → dès qu'une personne quitte
    // (ex. transfert), son nom disparaît et le nouvel interlocuteur s'affiche.
    final others = cc.joinedParticipantIds
        .where((id) => id != cc.myUserId)
        .toList();
    final invitedOthers = others
        .where((id) => cc.invitedParticipantIds.contains(id))
        .toList();

    // --- TRANSFERT VU PAR CELUI QUI RESTE ---
    //
    // A appelle B, B transfère à C. Pour A, rien ne doit changer à l'écran : il
    // reste « en communication avec B », le nom et la photo de B sont conservés,
    // et un badge « Invité » signale simplement que quelqu'un d'autre est entré.
    // Le nom de C ne lui est JAMAIS montré — A ne l'a pas choisi, ne le connaît
    // pas, et cette identité ne lui appartient pas.
    //
    // La règle générale est donc : on ne dévoile le nom d'un invité qu'à celui
    // qui l'a fait venir. Quand c'est A lui-même qui invite un tiers dans son
    // appel, il en voit le nom, comme avant.
    final origineId = cc.correspondantOrigineId;
    final inviteParUnAutre = invitedOthers.any((id) => !cc.jaiInvite(id));
    final transfereVersUnInvite = origineId != null && inviteParUnAutre;

    // Interlocuteur principal = le correspondant d'origine s'il est encore là,
    // sinon l'invité restant (cas transfert : l'origine a quitté).
    String? primaryId;
    for (final id in others) {
      if (!cc.invitedParticipantIds.contains(id)) {
        primaryId = id;
        break;
      }
    }
    primaryId ??= others.isNotEmpty ? others.first : null;
    bool primaryInvited =
        primaryId != null && cc.invitedParticipantIds.contains(primaryId);
    // Pastilles « invité » à afficher séparément (invités qui ne sont pas déjà
    // l'interlocuteur principal mis en évidence).
    var invitedChipIds = invitedOthers.where((id) => id != primaryId).toList();
    // Vrai groupe, à distinguer d'un tête-à-tête où un invité est entré : dans
    // ce second cas l'écran garde l'apparence d'un appel direct (photo du
    // correspondant, pas l'icône de groupe).
    var afficheCommeGroupe = cc.isGroupCall;

    if (transfereVersUnInvite) {
      // Le nom et la photo restent ceux de l'origine, même après son départ.
      primaryId = origineId;
      // Un seul badge anonyme, jamais de pastille nominative.
      primaryInvited = true;
      invitedChipIds = const [];
      afficheCommeGroupe = false;
    }

    // Photo de profil pour l'écran d'appel audio (sinon initiale).
    final String? callAvatarUrl = (widget.incoming && cc.incoming != null)
        ? cc.incoming!.callerAvatarUrl
        : (primaryId != null
              ? cc.participantAvatars[primaryId]
              : cc.activePeerAvatarUrl);

    // FIX appel entrant : après décroché, cc.incoming repasse à null (acceptIncoming)
    // alors que widget.incoming reste true. L'ancien code faisait
    // `cc.incoming?.displayTitle ?? "Appel"` → retombait sur "Appel" juste après
    // avoir décroché chez B. On utilise désormais activePeerName / participantNames
    // dès que l'appel n'est plus en sonnerie.
    final String name;
    if (widget.incoming && cc.incoming != null) {
      name = cc.incoming!.displayTitle;
    } else if (primaryId != null) {
      name =
          cc.participantNames[primaryId] ??
          cc.activePeerName ??
          cc.incoming?.displayTitle ??
          tr(context, 'call_contact_fallback');
    } else {
      name = cc.activePeerName ??
          cc.incoming?.displayTitle ??
          tr(context, 'call_contact_fallback');
    }
    // Après acceptation d'un appel entrant, cc.incoming repasse à null alors que
    // widget.incoming reste true : l'ancien code lisait donc cc.incoming?.callType
    // == null → isVideo=false → l'UI masquait la vidéo (distante ET auto-vue) même
    // pour un appel vidéo. On lit incoming.callType pendant la sonnerie, puis on
    // retombe sur activeType une fois l'appel actif.
    final isVideo = _estVideo(cc);
    final remotes = cc.remoteStreams;
    final showVideo =
        isVideo &&
        cc.activeRole == ActiveCallRole.ongoing &&
        remotes.isNotEmpty;
    final showIncoming = widget.incoming && cc.incoming != null;
    final showActive = cc.activeCallId != null && cc.activeRole != null;
    // Appel vidéo qui sonne : ma caméra en grand, derrière les boutons.
    final apercuPlein = showIncoming &&
        isVideo &&
        cc.apercuEntrant != null &&
        cc.cameraEntranteActive;

    // Lot 3 : appel vidéo 1-1 actif → plein écran dynamique (principal + PiP).
    // Les appels de groupe gardent la grille ; l'audio garde l'avatar.
    final useDynamic =
        isVideo &&
        showActive &&
        !cc.isGroupCall &&
        remotes.length <= 1 &&
        cc.localStream != null;
    RTCVideoRenderer? dynMain;
    bool dynMainMirror = false;
    // Le correspondant en grand, caméra coupée : son avatar à la place.
    var dynMainCameraCoupee = false;
    RTCVideoRenderer? dynPip;
    bool dynPipMirror = false;
    if (useDynamic) {
      final remoteId = remotes.keys.isNotEmpty ? remotes.keys.first : null;
      final remoteR = remoteId != null ? _remoteRenderers[remoteId] : null;
      if (remoteR == null) {
        // Pas encore de flux distant : on affiche sa propre caméra en grand.
        dynMain = _localRenderer;
        dynMainMirror = true;
      } else if (_localIsMain) {
        dynMain = _localRenderer;
        dynMainMirror = true;
        dynPip = remoteR;
      } else {
        dynMain = remoteR;
        dynPip = _localRenderer;
        dynPipMirror = true;
        dynMainCameraCoupee = !cc.cameraDistanteActive(remoteId!);
      }
    }

    /*
     * LA DISPOSITION « À PLUSIEURS » (23/12/2026, maquette du user) : appel
     * AUDIO en cours avec plus d'une autre personne — un invité dans un
     * tête-à-tête, ou un vrai groupe. En haut le minuteur ; au centre le
     * correspondant puis UNE CARTE PAR AUTRE PERSONNE, les suivantes repliées
     * dans « Autres participants (N) » ; en bas un panneau de commandes.
     *
     * 🔴 AUCUN DOUBLON (décision du user) : celui dont le nom est le titre
     * n'a pas de carte, et il n'y a pas de carte « Vous » — le bouton Muet dit
     * déjà l'état de mon micro. L'ancienne pastille « X (invité) » faisait en
     * plus doublon avec la puce « X » des présents.
     */
    final vueAPlusieurs = afficheCommeGroupe &&
        !showVideo &&
        !useDynamic &&
        !apercuPlein &&
        !showIncoming &&
        cc.ivr == null &&
        cc.activeRole == ActiveCallRole.ongoing;
    final autresParticipants =
        others.where((id) => id != primaryId).toList();
    // L'icône de groupe n'est que pour un VRAI groupe : un tête-à-tête où
    // quelqu'un a été invité garde la photo du correspondant (le user, le
    // 23/12/2026 : « ce n'est pas un appel de groupe mais une invitation »).
    final iconeGroupe = afficheCommeGroupe && cc.groupeDesLeDepart;

    // Lot 6 : auto-masquage des contrôles pendant un appel vidéo actif.
    final autoHideActive = isVideo && cc.activeRole == ActiveCallRole.ongoing;
    final showControls = !autoHideActive || _controlsVisible;
    if (autoHideActive && !_autoHideArmed) {
      _autoHideArmed = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scheduleAutoHide();
      });
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        // Le retour RÉDUIT l'appel, il ne le coupe jamais : l'écran se ferme,
        // l'appel continue et le bandeau prend le relais pour y revenir —
        // exactement ce que fait déjà le bouton « chat ». Pour raccrocher ou
        // refuser, il reste le bouton rouge, seul geste explicite.
        //
        // ⚠️ UN APPEL QUI SONNE AUSSI (06/11/2026, demande du user). Le retour
        // y valait refus : un geste machinal pour revenir à ce qu'on faisait
        // raccrochait au nez de l'appelant. L'appel continue désormais de
        // sonner dans le bandeau d'appel entrant, Refuser et Répondre compris.
        if (showIncoming) {
          _reduireEntrant(cc);
        } else {
          _popScreen();
        }
      },
      child: Scaffold(
        // Terre cuite claire en haut (07/11/2026) : le brun chocolat était
        // trop sombre. Même couleur sous la barre d'état que le haut du dégradé.
        backgroundColor: AlanyaColors.terracottaLight,
        body: SafeArea(
          child: Stack(
            children: [
              const Positioned.fill(
                child: DecoratedBox(
                    decoration: BoxDecoration(gradient: degradeEcranAppel)),
              ),
              if (apercuPlein)
                Positioned.fill(
                  child: RTCVideoView(
                    _localRenderer,
                    mirror: true,
                    objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                  ),
                ),
              if (useDynamic && dynMain != null)
                Positioned.fill(
                  child: RTCVideoView(
                    dynMain!,
                    mirror: dynMainMirror,
                    objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                  ),
                )
              else if (showVideo)
                _remoteGrid(
                  cc,
                  remotes,
                  anonymiseLesInvites: transfereVersUnInvite,
                  // Ma propre image devient UNE VIGNETTE PARMI LES AUTRES, au
                  // lieu de l'encart épinglé dans le coin. C'est ce que fait
                  // WhatsApp en appel de groupe, et cela règle le chevauchement
                  // : l'encart couvrait le haut de la première vignette.
                  local: cc.localStream != null ? _localRenderer : null,
                ),
              if (useDynamic && dynMainCameraCoupee)
                Positioned.fill(child: _cameraEnPause()),
              // « Connexion faible » quand les commandes sont masquées : le
              // texte sous le nom disparaît avec elles (31/10/2026).
              if (cc.connexionFaible && !showControls)
                Positioned(
                  top: 12,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(child: Center(child: _pastilleConnexionFaible())),
                ),
              // La mention d'enregistrement ne disparaît jamais, même quand les
              // commandes d'un appel vidéo s'effacent.
              if (cc.appelEnregistre && !showControls)
                Positioned(
                  top: cc.connexionFaible ? 48 : 12,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(child: Center(child: _mentionEnregistrement())),
                ),
              // Lot 6 : couche de tap plein écran (toggle des contrôles en vidéo).
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => _onTapScreen(autoHideActive),
                  child: const SizedBox.expand(),
                ),
              ),
              // Lot 6 : dégradés sombres haut/bas pour la lisibilité en vidéo.
              if (isVideo && (showVideo || useDynamic || apercuPlein))
                _scrims(showControls),
              AnimatedOpacity(
                opacity: showControls ? 1 : 0,
                duration: const Duration(milliseconds: 250),
                child: IgnorePointer(
                  ignoring: !showControls,
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          // Aligné sur le bouton retour : ce bouton RÉDUIT
                          // l'appel au lieu de le couper — y compris pendant la
                          // sonnerie, où il portait une croix qui refusait,
                          // doublon du bouton rouge Refuser (06/11/2026).
                          IconButton(
                            icon: const Icon(
                              Icons.keyboard_arrow_down,
                              color: Colors.white70,
                            ),
                            tooltip: tr(context, 'call_minimize'),
                            onPressed: () {
                              if (showIncoming) {
                                _reduireEntrant(cc);
                              } else {
                                _popScreen();
                              }
                            },
                          ),
                          // Uniquement pour un agent EN TRAIN de prendre un appel
                          // routé par un centre (demande user 15/08/2026) — nul
                          // pour un appel ordinaire, ou décroché app tuée
                          // (`acceptById` n'a pas cette info).
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            // Le minuteur monte en haut à droite dans la
                            // disposition à plusieurs : sous le nom, la place
                            // va au décompte des présents.
                            if (vueAPlusieurs && cc.mediaConnected)
                              Padding(
                                padding: const EdgeInsets.only(right: 12),
                                child: _pastilleMinuteur(cc),
                              ),
                            if (cc.activeIvrFromId != null)
                              IconButton(
                                icon: const Icon(
                                  Icons.groups_outlined,
                                  color: Colors.white70,
                                ),
                                tooltip: tr(context, 'queue'),
                                onPressed: () {
                                  QueueStatusSheet.show(
                                    context,
                                    centerAlanyaID: cc.activeIvrFromId!,
                                    api: context.read<AuthedApi>(),
                                  );
                                },
                              ),
                            // Caméra avant / arrière, en haut à droite
                            // (24/11/2026, demande du user) : elle n'encombre
                            // plus la rangée micro, haut-parleur, vidéo.
                            if (isVideo && !showIncoming)
                              IconButton(
                                icon: const Icon(
                                  Icons.cameraswitch,
                                  color: Colors.white,
                                ),
                                tooltip: tr(context, 'camera_short'),
                                onPressed: () => cc.switchCamera(),
                              ),
                          ]),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (!showVideo && !useDynamic && !apercuPlein)
                        // ⚠️ AVATAR RÉDUIT PENDANT LE MENU DU STANDARD, et lui
                        // seul. Le pavé n'occupe que la place que l'en-tête lui
                        // laisse : à 104 px d'avatar, il ne restait pas de quoi
                        // donner aux touches leur taille normale, et les rendre
                        // toutes visibles les rabougrissait. Ce qu'on regarde à
                        // cet instant, c'est le clavier — pas la photo d'un
                        // standard, qui n'a même pas de visage.
                        CallAvatarWaves(
                          diameter: _menuStandardAffiche(cc)
                              ? 64
                              : (vueAPlusieurs ? 84 : 104),
                          // Bleu clair et non vert (demande du user,
                          // 17/08/2026) : le vert du thème se distinguait mal
                          // du fond sombre de l'écran d'appel.
                          color: AlanyaColors.bleuAppel,
                          active:
                              cc.activeRole == ActiveCallRole.ongoing ||
                              cc.activeRole == ActiveCallRole.outgoing,
                          child: iconeGroupe
                              ? CircleAvatar(
                                  radius: _menuStandardAffiche(cc)
                                      ? 32
                                      : (vueAPlusieurs ? 42 : 52),
                                  // Foncée : se détache du fond terre cuite.
                                  backgroundColor: AlanyaColors.terracottaDark,
                                  child: Icon(
                                    Icons.groups,
                                    size: _menuStandardAffiche(cc) ? 30 : 48,
                                    color: Colors.white,
                                  ),
                                )
                              : AvatarCircle(
                                  name: name,
                                  avatarUrl: callAvatarUrl,
                                  radius: _menuStandardAffiche(cc)
                                      ? 32
                                      : (vueAPlusieurs ? 42 : 52),
                                  // Foncée : se détache du fond terre cuite.
                                  backgroundColor: AlanyaColors.terracottaDark,
                                  textColor: Colors.white,
                                ),
                        ),
                      // Espace avatar → nom, resserré pendant le standard
                      // (demande du user, 17/08/2026) : chaque point repris ici
                      // revient au pavé numérique.
                      if (!showVideo)
                        SizedBox(
                            height: _menuStandardAffiche(cc)
                                ? 6
                                : (vueAPlusieurs ? 14 : 20)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(
                          name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                      // Interlocuteur actif = un invité (ex. après transfert) :
                      // badge « invité » mis en évidence pour lever l'ambiguïté.
                      if (primaryInvited) ...[
                        const SizedBox(height: 8),
                        _invitedBadge(),
                      ],
                      // Ligne d'état omise ENTIÈREMENT quand elle est vide, et
                      // non rendue avec un texte nul : un `Text("")` occuperait
                      // quand même sa hauteur de ligne, et l'espacement au-dessus
                      // laisserait un trou sous le nom du centre — visible
                      // précisément dans le cas « pas de nom de service ».
                      if (vueAPlusieurs) ...[
                        // Le correspondant parle : dit sous son nom, puisqu'il
                        // n'a pas de carte. Le minuteur est en haut.
                        if (primaryId != null && cc.parle(primaryId)) ...[
                          const SizedBox(height: 8),
                          _pastilleParle(),
                        ],
                        if (cc.reconnexionEnCours) ...[
                          const SizedBox(height: 8),
                          Text(
                            tr(context, 'call_reconnecting'),
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 15),
                          ),
                        ] else if (cc.connexionFaible) ...[
                          const SizedBox(height: 8),
                          _pastilleConnexionFaible(),
                        ],
                      ] else if (_statusText(cc).isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          _statusText(cc),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 16,
                          ),
                        ),
                      ],
                      // L'enregistrement est dit aux deux personnes, pendant
                      // tout l'appel (12/12/2026).
                      if (cc.appelEnregistre) ...[
                        const SizedBox(height: 10),
                        _mentionEnregistrement(),
                      ],
                      // ── Message du standard, SOUS le libellé du service ──
                      //
                      // Emplacement demandé par le user (17/08/2026) après
                      // l'avoir vu entre l'avatar et le nom : il se lit mieux
                      // rattaché à ce qu'il commente — le service qu'on vient
                      // d'essayer.
                      //
                      // 🔴 **Sa hauteur reste CONSTANTE, et c'est tout l'enjeu**
                      // (voir `IvrMessageBand`). Le pavé numérique prend « ce qui
                      // reste » : si cette bande apparaissait et disparaissait
                      // avec le message, le pavé changerait de taille à chaque
                      // aller-retour vers l'attente — le défaut signalé. Ce qui
                      // compte n'est pas OÙ elle est posée, mais qu'elle occupe
                      // toujours la même place.
                      // 🔴 LE LECTEUR DE PLAINTE FLOTTE ICI, ET NE PREND AUCUNE
                      // HAUTEUR. Emplacement demandé par le user (20/08/2026) :
                      // l'espace entre le nom du centre et la bande « Accueil ».
                      //
                      // Il est posé en SURCOUCHE et non dans la colonne, parce
                      // que le pavé numérique est un `Expanded` qui prend « ce
                      // qui reste » : l'ajouter comme un frère lui aurait pris
                      // sa hauteur et l'aurait fait rétrécir — le défaut
                      // signalé deux fois (17/08 puis 18/08), qu'un test
                      // surveille depuis. `Clip.none` lui permet de déborder de
                      // la bande sans que la géométrie bouge d'un pixel.
                      //
                      // L'espace qu'il recouvre est vide pendant un
                      // enregistrement : le message est effacé par `ivr_record`,
                      // et aucune touche n'est maintenue.
                      // 🔴 LE LECTEUR OCCUPE LA PLACE DE LA BANDE, IL NE FLOTTE
                      // PLUS AU-DESSUS. Première version : un `Stack` en
                      // `Clip.none` qui débordait des 52 points de la bande. Le
                      // panneau était bien construit — c'est lui qui joue le bip,
                      // et le bip s'entendait — mais INVISIBLE : dans une
                      // `Column`, les enfants déclarés APRÈS se peignent
                      // par-dessus, et le pavé numérique recouvrait tout le
                      // débordement vers le bas. Signalé sur device le
                      // 20/08/2026 : « ni le minuteur ni rien ».
                      //
                      // Les deux se relaient donc dans la MÊME hauteur, qui
                      // était déjà réservée : le pavé ne perd pas un point, et
                      // rien ne peut plus recouvrir le lecteur. C'est aussi
                      // l'emplacement demandé — entre le nom du centre et la
                      // bande « Accueil ».
                      //
                      // Ils ne peuvent pas coexister : `ivr_record` efface le
                      // message en posant l'étape.
                      if (cc.ivr != null)
                        if (cc.ivr!.etape == IvrEtape.enregistrement)
                          PlainteRecorder(
                            // La clé porte l'identifiant de l'appel : un second
                            // appel dans la même session d'écran doit repartir
                            // d'un panneau NEUF, pas reprendre l'état du
                            // précédent.
                            key: ValueKey("plainte-${cc.ivr!.callId}"),
                            session: cc.ivr!,
                            onTermine: cc.retourAccueilIvr,
                          )
                        else
                          IvrMessageBand(message: cc.ivr!.message),
                      if (cc.activeRole == ActiveCallRole.ongoing) ...[
                        const SizedBox(height: 10),
                        Text(
                          _mediaHint(cc, afficheCommeGroupe),
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 13,
                          ),
                        ),
                      ],
                      if (cc.lastError != null) ...[
                        const SizedBox(height: 10),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Text(
                            cc.lastError!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.orangeAccent,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                      if (!vueAPlusieurs &&
                          invitedChipIds.isNotEmpty &&
                          cc.activeRole == ActiveCallRole.ongoing)
                        _invitedChips(cc, invitedChipIds),
                      // Qui parle, en groupe audio (06/11/2026). En vidéo, ce
                      // sont les vignettes qui s'encadrent.
                      if (!vueAPlusieurs &&
                          afficheCommeGroupe &&
                          !showVideo &&
                          cc.activeRole == ActiveCallRole.ongoing &&
                          cc.remoteStreams.isNotEmpty)
                        _presentsGroupe(cc),
                      // SERVEUR VOCAL — affiché DANS l'écran d'appel, et non sur
                      // un écran à part.
                      //
                      // Le guide recommande un écran dédié atteint par
                      // `pushReplacement`, et met en garde contre les pièges qui
                      // en découlent : écouteurs retirés par le `dispose` de
                      // l'ancien écran, ligne à réoccuper, mode « déjà décroché »
                      // à inventer sur l'écran d'appel. Aucun de ces problèmes
                      // n'existe ici parce qu'on ne change pas d'écran : le
                      // contrôleur tient déjà la ligne, l'abonnement au flux
                      // temps réel lui appartient, et quand l'agent décroche le
                      // panneau disparaît — l'écran d'appel était déjà là.
                      if (cc.ivr != null)
                        Expanded(
                          child: IvrPanel(
                            session: cc.ivr!,
                            onTouche: cc.envoyerToucheIvr,
                            onRetourAccueil: cc.retourAccueilIvr,
                          ),
                        )
                      else if (vueAPlusieurs)
                        Expanded(
                          child: _listeParticipants(cc, autresParticipants),
                        )
                      else
                        const Spacer(),
                      if (showIncoming)
                        _incomingActions(cc)
                      else if (vueAPlusieurs)
                        _panneauCommandes(cc)
                      else if (showActive)
                        _activeActions(cc)
                      else
                        _roundBtn(
                          icon: Icons.close,
                          color: Colors.grey,
                          label: tr(context, 'close'),
                          onPressed: () => _popScreen(),
                        ),
                      // Le panneau de commandes est ancré en bas, sans marge.
                      if (!vueAPlusieurs) const SizedBox(height: 40),
                    ],
                  ),
                ),
              ),
              // Auto-vue locale dans le COIN — uniquement quand il n'y a pas de
              // grille où se ranger.
              //
              // ⚠️ CE CAS EXISTE ENCORE, ne pas le supprimer : `showVideo`
              // exige au moins un flux distant. Entre le décrochage et
              // l'arrivée de la première image des autres, il n'y a aucune
              // grille — sans cet encart, on ne se verrait pas du tout pendant
              // toute la négociation WebRTC.
              //
              // Dès que la grille apparaît, on y est une vignette comme les
              // autres : c'est `_remoteGrid(local: …)` plus haut qui s'en
              // charge, et l'encart disparaît au lieu de la recouvrir.
              if (!useDynamic &&
                  !showVideo &&
                  isVideo &&
                  showActive &&
                  cc.localStream != null)
                Positioned(
                  // Sous le bouton de changement de caméra (24/11/2026).
                  top: 60,
                  right: 12,
                  width: 100,
                  height: 140,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: RTCVideoView(
                      _localRenderer,
                      mirror: true,
                      objectFit:
                          RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                    ),
                  ),
                ),
              // Lot 3 : cadre flottant (PiP) déplaçable, tap pour inverser.
              if (useDynamic && dynPip != null)
                _draggablePip(dynPip!, dynPipMirror),
            ],
          ),
        ),
      ),
    );
  }

  /// Dégradés sombres haut/bas : lisibilité du nom, du minuteur et des contrôles
  /// par-dessus la vidéo. S'estompe avec les contrôles.
  Widget _scrims(bool visible) {
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 250),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 150,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black54, Colors.transparent],
                  ),
                ),
              ),
              const Spacer(),
              Container(
                height: 220,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Colors.black54, Colors.transparent],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Cadre flottant (Picture-in-Picture) : déplaçable au doigt (aimanté au coin
  /// le plus proche au relâchement), tap pour permuter principal/secondaire.
  Widget _draggablePip(RTCVideoRenderer renderer, bool mirror) {
    const pipW = 112.0, pipH = 160.0, margin = 12.0;
    const topAnchor = 56.0;
    final size = MediaQuery.of(context).size;
    _pipPos ??= Offset(size.width - pipW - margin, topAnchor);
    final pos = _pipPos!;
    return AnimatedPositioned(
      duration: Duration(milliseconds: _pipDragging ? 0 : 250),
      curve: Curves.easeOut,
      left: pos.dx,
      top: pos.dy,
      child: GestureDetector(
        onTap: () => setState(() => _localIsMain = !_localIsMain),
        onPanStart: (_) => setState(() => _pipDragging = true),
        onPanUpdate: (d) {
          setState(() {
            final cur = _pipPos!;
            final nx = (cur.dx + d.delta.dx)
                .clamp(margin, size.width - pipW - margin)
                .toDouble();
            final ny = (cur.dy + d.delta.dy)
                .clamp(40.0, size.height - pipH - margin)
                .toDouble();
            _pipPos = Offset(nx, ny);
          });
        },
        onPanEnd: (_) {
          setState(() {
            _pipDragging = false;
            // Aimante au coin le plus proche (animé par AnimatedPositioned).
            final cur = _pipPos!;
            final toLeft = cur.dx < (size.width - pipW) / 2;
            final toTop = cur.dy < (size.height - pipH) / 2;
            _pipPos = Offset(
              toLeft ? margin : size.width - pipW - margin,
              toTop ? topAnchor : size.height - pipH - margin,
            );
          });
        },
        child: Container(
          width: pipW,
          height: pipH,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white30, width: 2),
            boxShadow: const [BoxShadow(blurRadius: 8, color: Colors.black54)],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: RTCVideoView(
              renderer,
              mirror: mirror,
              objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
            ),
          ),
        ),
      ),
    );
  }

  Widget _remoteGrid(
    CallController cc,
    Map<String, MediaStream> remotes, {
    required bool anonymiseLesInvites,
    RTCVideoRenderer? local,
  }) {
    final ids = remotes.keys.toList();
    if (ids.isEmpty) return const SizedBox.shrink();

    /*
     * MA PROPRE VIGNETTE EN DERNIER, ET NON DANS UN COIN.
     *
     * Avant, l'auto-vue était un encart de 100 × 140 épinglé en haut à droite,
     * PAR-DESSUS la grille : il recouvrait le coin de la première vignette, et
     * ne bougeait pas quand le nombre de participants changeait. WhatsApp ne
     * fait ça qu'en tête-à-tête ; en groupe, on est une tuile comme les autres.
     *
     * ⚠️ EN DERNIER, pas en premier : l'ordre des autres ne doit pas se
     * déplacer sous les yeux quand ma caméra s'ouvre avec un temps de retard.
     */
    final tuiles = <Widget>[
      for (final id in ids) _vignette(cc, id, anonymise: anonymiseLesInvites),
      if (local != null) _vignetteLocale(local),
    ];

    // Beaucoup de monde : on garde une grille qui défile, mais on la laisse
    // courir jusqu'en bas — les contrôles flottent par-dessus, comme ailleurs.
    if (tuiles.length > maxVignettesSansDefilement) {
      return Positioned.fill(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 96),
          child: GridView.builder(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
              childAspectRatio: 0.75,
            ),
            itemCount: tuiles.length,
            itemBuilder: (_, i) => tuiles[i],
          ),
        ),
      );
    }

    final rangees = dispositionVignettes(tuiles.length);
    var curseur = 0;
    final lignes = <Widget>[];
    for (final combien in rangees) {
      final deLaRangee = tuiles.sublist(curseur, curseur + combien);
      curseur += combien;
      lignes.add(
        Expanded(
          child: Row(
            children: [
              for (final tuile in deLaRangee)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: tuile,
                  ),
                ),
            ],
          ),
        ),
      );
    }

    /*
     * LES VIGNETTES VONT JUSQU'AUX BORDS, et passent SOUS les contrôles.
     *
     * L'ancienne version réservait 160 points en bas pour ne rien cacher. Le
     * remède coûtait plus cher que le mal : cette bande restait vide en
     * permanence, y compris quand les contrôles étaient masqués — c'est-à-dire
     * la plupart du temps, puisqu'ils s'effacent tout seuls.
     *
     * Les dégradés de `_scrims` assurent déjà la lisibilité par-dessus l'image,
     * et l'étiquette de nom est placée assez haut pour rester visible.
     */
    return Positioned.fill(
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Column(children: lignes),
      ),
    );
  }

  /// À la place d'une image figée : le correspondant a coupé sa caméra, ou son
  /// application est passée en arrière-plan (31/10/2026).
  Widget _cameraEnPause() => Container(
        decoration: const BoxDecoration(gradient: degradeEcranAppel),
        alignment: Alignment.center,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircleAvatar(
            radius: 48,
            backgroundColor: Colors.white12,
            child: Icon(Icons.videocam_off_outlined, size: 44, color: Colors.white70),
          ),
          const SizedBox(height: 12),
          Text(tr(context, 'call_camera_paused'),
              style: const TextStyle(color: Colors.white70, fontSize: 14)),
        ]),
      );

  /// « Cet appel est enregistré », un point rouge devant.
  Widget _mentionEnregistrement() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.fiber_manual_record, size: 12, color: Color(0xFFFF5A52)),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              tr(context, 'call_recorded_notice'),
              style: const TextStyle(
                  color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pastilleConnexionFaible() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.signal_cellular_connected_no_internet_4_bar,
              size: 14, color: Colors.amberAccent),
          const SizedBox(width: 6),
          Text(tr(context, 'call_weak_connection'),
              style: const TextStyle(color: Colors.white, fontSize: 12.5)),
        ]),
      );

  /// Une vignette de participant : son image, ou son initiale s'il n'a pas
  /// encore de flux, et son nom en bas à gauche.
  Widget _vignette(
    CallController cc,
    String id, {
    required bool anonymise,
  }) {
    final r = _remoteRenderers[id];
    final invited = cc.invitedParticipantIds.contains(id);
    // Même règle que pour le titre de l'écran, et seulement dans le même cas :
    // un tête-à-tête où un tiers a été amené par le correspondant. Dans un VRAI
    // groupe, savoir qui a rejoint reste utile — on ne masque donc rien.
    final label = anonymise && invited
        ? tr(context, 'guest')
        : (cc.participantNames[id] ?? tr(context, 'meet_participant'));
    // « Invité (invité) » quand le nom est déjà masqué : le libellé anonyme se
    // suffit à lui-même.
    final texte = invited && label != tr(context, 'guest')
        ? tr(context, 'label_guest', {'label': label})
        : label;

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Caméra coupée chez lui : son initiale, plutôt qu'une image figée.
          if (r != null && cc.cameraDistanteActive(id))
            RTCVideoView(
              r,
              objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
            )
          else
            // ⚠️ PAS UN APLAT DE COULEUR VIVE. Le fond doré d'avant se lisait
            // comme une erreur d'affichage ; un fond sombre portant l'initiale
            // dit « cette personne est là, sans image », ce qui est le cas
            // pendant toute la négociation WebRTC.
            _vignetteSansImage(label),
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: invited
                      ? AlanyaColors.forest.withValues(alpha: 0.92)
                      : Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  texte,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          ),
          _cadreParole(cc.parle(id)),
        ],
      ),
    );
  }

  /// Vert vif : il se voit sur une image comme sur le fond sombre de l'appel.
  static const _vertParole = Color(0xFF34C759);

  /// Le cadre de la vignette de celui qui parle (06/11/2026), comme WhatsApp.
  /// Posé PAR-DESSUS l'image, sans la réduire ni la décaler.
  Widget _cadreParole(bool parle) {
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: parle ? _vertParole : Colors.transparent,
              width: 3,
            ),
          ),
        ),
      ),
    );
  }

  /* ═══════════ LA DISPOSITION « À PLUSIEURS » (23/12/2026) ═══════════ */

  /// Couleur du texte sur les cartes et le panneau, fonds clairs.
  static const _texteClair = AlanyaColors.chocolate;

  /// Le minuteur, en haut à droite.
  Widget _pastilleMinuteur(CallController cc) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.22),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          _formatElapsed(cc),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      );

  /// « Parle », avec l'icône d'onde : l'état se lit en mots, pas qu'en vert.
  Widget _pastilleParle() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xFFDDF7E3),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.graphic_eq, size: 15, color: Color(0xFF1E7A3B)),
          const SizedBox(width: 5),
          Text(
            tr(context, 'call_parle'),
            style: const TextStyle(
              color: Color(0xFF1E7A3B),
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ]),
      );

  /// « Invité », pour une personne qu'on a fait entrer dans l'appel.
  Widget _pastilleInvite() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: AlanyaColors.forest,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.person_add_alt_1_rounded,
              size: 14, color: Colors.white),
          const SizedBox(width: 5),
          Text(
            tr(context, 'guest'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ]),
      );

  /// Une personne de l'appel : photo, nom, état (« En train de parler »,
  /// « Audio connecté » ou « Connexion… ») et, à droite, « Parle » ou
  /// « Invité ». Celui qui parle est entouré de vert — en plus du mot.
  Widget _carteParticipant(CallController cc, String id) {
    final nom = cc.participantNames[id] ?? tr(context, 'meet_participant');
    final parle = cc.parle(id);
    final connecte = cc.remoteStreams.containsKey(id);
    final invite = cc.invitedParticipantIds.contains(id);
    final etat = parle
        ? tr(context, 'call_en_train_de_parler')
        : connecte
            ? tr(context, 'call_audio_connecte')
            : tr(context, 'call_participant_connexion');
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: parle ? _vertParole : Colors.transparent,
          width: 2,
        ),
      ),
      child: Row(children: [
        AvatarCircle(
          name: nom,
          avatarUrl: cc.participantAvatars[id],
          radius: 20,
          backgroundColor: AlanyaColors.terracottaDark,
          textColor: Colors.white,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                nom,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _texteClair,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                etat,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _texteClair.withValues(alpha: 0.65),
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
        ),
        if (parle)
          _pastilleParle()
        else if (invite)
          _pastilleInvite(),
      ]),
    );
  }

  /// Les cartes des AUTRES personnes (ni le correspondant, déjà en titre, ni
  /// moi). Les trois premières sont visibles ; au-delà, elles se replient
  /// sous « Autres participants (N) », pour ne pas encombrer l'écran.
  Widget _listeParticipants(CallController cc, List<String> ids) {
    if (ids.isEmpty) return const SizedBox.shrink();
    const visibles = 3;
    final premiers = ids.take(visibles).toList();
    final reste = ids.skip(visibles).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      children: [
        for (final id in premiers)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _carteParticipant(cc, id),
          ),
        if (reste.isNotEmpty) ...[
          Material(
            color: AlanyaColors.terracottaDark.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _autresOuverts = !_autresOuverts),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(children: [
                  const Icon(Icons.groups_outlined,
                      size: 18, color: Colors.white),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      tr(context, 'call_autres_participants',
                          {'n': '${reste.length}'}),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  AnimatedRotation(
                    turns: _autresOuverts ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: const Icon(Icons.keyboard_arrow_down,
                        color: Colors.white),
                  ),
                ]),
              ),
            ),
          ),
          if (_autresOuverts)
            for (final id in reste)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _carteParticipant(cc, id),
              ),
        ],
      ],
    );
  }

  /// LE PANNEAU DE COMMANDES, ancré en bas : en haut les actions sur l'appel
  /// (Message, Inviter, Transférer), en bas celles sur la communication
  /// (Muet, Haut-parleur, Raccrocher), à portée du pouce.
  Widget _panneauCommandes(CallController cc) {
    Widget secondaire({
      required IconData icone,
      required String libelle,
      required VoidCallback onTap,
      bool actif = false,
      bool grise = false,
    }) =>
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: Opacity(
             opacity: grise ? 0.38 : 1,
             child: Material(
              color: actif
                  ? AlanyaColors.terracottaDark.withValues(alpha: 0.18)
                  : AlanyaColors.terracottaLight.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icone, color: _texteClair, size: 22),
                    const SizedBox(height: 4),
                    Text(
                      libelle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _texteClair,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ]),
                ),
              ),
             ),
            ),
          ),
        );

    Widget principal({
      required IconData icone,
      required String libelle,
      required VoidCallback onTap,
      required Color fond,
      required Color couleurIcone,
      Color? couleurLibelle,
    }) =>
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Material(
              color: fond,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: SizedBox(
                  width: 60,
                  height: 60,
                  child: Icon(icone, color: couleurIcone, size: 27),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              libelle,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: TextStyle(
                color: couleurLibelle ?? _texteClair,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ]),
        );

    final sortie = cc.sortieCourante;
    final sortieActive = sortie != SortieAudio.ecouteur;
    final libelleSortie = cc.aUnCasque
        ? _nomSortie(cc.sortiesAudio.firstWhere(
            (s) => s.id == sortie,
            orElse: () => SortieAudio(sortie, ''),
          ))
        : tr(context, 'speaker');
    const fondNeutre = Color(0xFFEFE6E1);
    const rouge = Color(0xFFC62828);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 18),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.97),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 18,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          secondaire(
            icone: Icons.chat_bubble_outline,
            libelle: tr(context, 'message'),
            onTap: () => _openChatDuringCall(cc),
          ),
          secondaire(
            icone: Icons.person_add_alt_1,
            libelle: tr(context, 'invite'),
            grise: !cc.peutInviter,
            onTap: () => _invite(cc),
          ),
          secondaire(
            icone: cc.isTransferring ? Icons.close : Icons.phone_forwarded,
            libelle: cc.isTransferring
                ? tr(context, 'cancel')
                : tr(context, 'transfer_action'),
            actif: cc.isTransferring,
            onTap: cc.isTransferring
                ? () {
                    cc.cancelTransfer(reason: tr(context, 'transfer_cancelled'));
                    showAppSnackBar(tr(context, 'transfer_cancelled'));
                  }
                : () => _transfer(cc),
          ),
        ]),
        const SizedBox(height: 18),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          principal(
            icone: cc.isMuted ? Icons.mic_off : Icons.mic,
            libelle: cc.isMuted ? tr(context, 'muted') : tr(context, 'microphone'),
            onTap: cc.toggleMute,
            fond: cc.isMuted ? AlanyaColors.terracottaDark : fondNeutre,
            couleurIcone: cc.isMuted ? Colors.white : _texteClair,
          ),
          principal(
            icone: _iconeSortie(sortie),
            libelle: libelleSortie,
            onTap: () => cc.aUnCasque ? _choisirSortie(cc) : cc.toggleSpeaker(),
            fond: sortieActive ? AlanyaColors.terracottaDark : fondNeutre,
            couleurIcone: sortieActive ? Colors.white : _texteClair,
          ),
          principal(
            icone: Icons.call_end,
            libelle: cc.isGroupCall && !cc.isCallInitiator
                ? tr(context, 'leave_action')
                : tr(context, 'end_call'),
            onTap: () => _hangUp(cc),
            fond: rouge,
            couleurIcone: Colors.white,
            couleurLibelle: rouge,
          ),
        ]),
      ]),
    );
  }

  /// Appel de groupe AUDIO : les présents, et qui parle (06/11/2026).
  Widget _presentsGroupe(CallController cc) {
    Widget puce(String nom, bool parle) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.fromLTRB(10, 5, 12, 5),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: parle ? _vertParole : Colors.transparent,
              width: 2,
            ),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(parle ? Icons.graphic_eq : Icons.person,
                size: 15, color: parle ? _vertParole : Colors.white60),
            const SizedBox(width: 6),
            Text(nom,
                style: const TextStyle(color: Colors.white, fontSize: 13)),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.center,
        children: [
          for (final id in cc.remoteStreams.keys)
            puce(cc.participantNames[id] ?? tr(context, 'meet_participant'),
                cc.parle(id)),
          puce(tr(context, 'you'), cc.jeParle),
        ],
      ),
    );
  }

  /// Ma propre vignette dans la grille — image en MIROIR, et « Vous » pour
  /// étiquette.
  ///
  /// ⚠️ LE MIROIR N'EST PAS UN DÉTAIL. Sans lui, on se voit inversé par rapport
  /// à ce qu'un miroir montre, et lever la main droite fait bouger celle de
  /// gauche à l'écran — c'est la seule vignette concernée, les autres doivent
  /// rester telles qu'elles arrivent.
  Widget _vignetteLocale(RTCVideoRenderer local) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Stack(
        fit: StackFit.expand,
        children: [
          RTCVideoView(
            local,
            mirror: true,
            objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
          ),
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  tr(context, 'you'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          ),
          _cadreParole(context.read<CallController>().jeParle),
        ],
      ),
    );
  }

  /// Le fond d'une vignette dont le flux vidéo n'est pas encore arrivé.
  Widget _vignetteSansImage(String label) {
    final initiale = label.trim().isNotEmpty ? label.trim()[0].toUpperCase() : "?";
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: degradeEcranAppel),
      child: Center(
        child: Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: 0.16),
          ),
          child: Center(
            child: Text(
              initiale,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Badge « invité » mis en évidence, affiché sous le nom quand l'interlocuteur
  /// actif est une personne invitée (ex. après un transfert supervisé).
  Widget _invitedBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: AlanyaColors.forest,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AlanyaColors.forest.withValues(alpha: 0.45),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.person_add_alt_1_rounded, color: Colors.white, size: 15),
          const SizedBox(width: 6),
          Text(
            tr(context, 'guest'),
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 12,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }

  /// Rangée LISIBLE des invités présents (remplace l'ancienne liste blanc sur
  /// blanc). Chaque invité : pastille accentuée, icône + « Nom (invité) ».
  Widget _invitedChips(CallController cc, List<String> ids) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.center,
        children: ids.map((id) {
          final label = cc.participantNames[id] ?? tr(context, 'guest');
          final connected = cc.remoteStreams.containsKey(id);
          return Container(
            padding: const EdgeInsets.fromLTRB(6, 4, 12, 4),
            decoration: BoxDecoration(
              color: AlanyaColors.forest.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 12,
                  backgroundColor: Colors.white.withValues(alpha: 0.25),
                  child: Text(
                    label.isNotEmpty ? label[0].toUpperCase() : "?",
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  tr(context, 'label_guest', {'label': label}),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                if (!connected) ...[
                  const SizedBox(width: 6),
                  const SizedBox(
                    width: 10,
                    height: 10,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.6,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white70),
                    ),
                  ),
                ],
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  /// Répondre par un message au lieu de décrocher (06/11/2026, comme
  /// WhatsApp) : l'appel est refusé, et le message part dans le tête-à-tête
  /// avec l'appelant — chiffré si le fil l'est.
  Future<void> _refuserAvecMessage(CallController cc) async {
    final inc = cc.incoming;
    if (inc == null) return;
    final chat = context.read<ChatRepository>();
    final medias = context.read<MediaRepository>();
    final pile = context.e2ee;
    final moi = context.read<AuthController>().user?.id;
    final envoye = trLu(context, 'call_message_sent');
    final echec = trLu(context, 'call_message_failed');
    final texte = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _FeuilleMessageRapide(),
    );
    if (texte == null || texte.trim().isEmpty || !mounted) return;
    await _reject(cc);
    try {
      await ReponseStatut.envoyer(
        chat: chat,
        medias: medias,
        pile: pile,
        moi: moi,
        auteurId: inc.callerId,
        texte: texte.trim(),
      );
      showAppSnackBar(envoye);
    } catch (_) {
      showAppSnackBar(echec);
    }
  }

  /*
   * LES BOUTONS DE LA SONNERIE, EN GRILLE (06/11/2026).
   *
   * 🔴 DEUX COLONNES DE MÊME LARGEUR, pas un `spaceEvenly` par rangée. Avec
   * `spaceEvenly`, chaque bouton occupait la largeur de SON libellé : le centre
   * de « Désactiver la vidéo » tombait loin de celui d'« Accepter », celui de
   * « Message » loin de celui de « Refuser », et la grille penchait (capture
   * du user). Chaque bouton est maintenant centré dans une moitié d'écran :
   * les deux rangées partagent exactement les mêmes axes.
   *
   * Les rangées s'alignent par le HAUT : un libellé qui passe sur deux lignes
   * allonge sa colonne vers le bas sans décaler les cercles de la rangée.
   */
  Widget _incomingActions(CallController cc) {
    final video = _estVideo(cc);
    Widget cellule(Widget bouton) => Expanded(child: Center(child: bouton));
    Widget rangee(List<Widget> boutons) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final b in boutons) cellule(b)],
        );
    final message = _controlBtn(
      icon: Icons.chat_bubble_outline,
      active: false,
      label: tr(context, 'call_message'),
      onPressed: () => _refuserAvecMessage(cc),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Vidéo : Message et Désactiver la vidéo, comme WhatsApp. Audio :
          // Message seul, centré — un bouton seul au milieu reste symétrique.
          if (video)
            rangee([
              message,
              _controlBtn(
                icon: cc.cameraEntranteActive
                    ? Icons.videocam_off_outlined
                    : Icons.videocam_outlined,
                active: !cc.cameraEntranteActive,
                label: tr(
                  context,
                  cc.cameraEntranteActive ? 'call_video_off' : 'call_video_on',
                ),
                onPressed: cc.basculerCameraEntrante,
              ),
            ])
          else
            rangee([message]),
          const SizedBox(height: 28),
          rangee([
            _roundBtn(
              icon: Icons.call_end,
              color: Colors.red,
              label: tr(context, 'decline'),
              onPressed: () => _reject(cc),
            ),
            _roundBtn(
              icon: video ? Icons.videocam : Icons.call,
              color: AlanyaColors.forest,
              label: tr(context, 'accept'),
              onPressed: () => _accept(cc),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _activeActions(CallController cc) {
    if (cc.activeRole == ActiveCallRole.outgoing) {
      /*
       * STANDARD : MICRO ET HAUT-PARLEUR, malgré un appel encore « sortant ».
       *
       * Demande du user, 12/08/2026. L'état est bien `outgoing` tant qu'aucun
       * agent n'a décroché, mais la situation n'a rien d'un appel qui sonne dans
       * le vide : l'appelant ÉCOUTE déjà — invite vocale puis musique d'attente —
       * et son micro est ouvert depuis `startOutgoing`, qui construit la mesh
       * d'emblée pour être prêt au décrochage. Les deux commandes agissent donc
       * réellement, et le haut-parleur est justement ce qu'on cherche quand on
       * écoute un menu en tenant son téléphone à la main.
       *
       * Les autres commandes restent absentes, et c'est volontaire : inviter,
       * transférer ou envoyer un message n'a pas de sens tant qu'il n'y a
       * personne en face.
       */
      if (cc.ivr != null) {
        /*
         * 🔴 UNE SEULE RANGÉE : micro — raccrocher — haut-parleur.
         *
         * Demande du user (17/08/2026), après constat sur device : les deux
         * commandes étaient EMPILÉES au-dessus du bouton rouge, et cette
         * colonne de trois étages recouvrait le texte du panneau.
         *
         * Le gain n'est pas cosmétique : la hauteur des commandes passe
         * d'environ 190 points (56 + libellé + écart + 72 + libellé) à 90, et
         * tout ce qui est repris ici revient au pavé numérique. C'est aussi la
         * disposition d'un téléphone — l'action destructrice au centre, les
         * bascules de part et d'autre, à égale distance du pouce.
         */
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _controlBtn(
              icon: cc.isMuted ? Icons.mic_off : Icons.mic,
              active: cc.isMuted,
              label: cc.isMuted ? tr(context, 'muted') : tr(context, 'microphone'),
              onPressed: cc.toggleMute,
              taille: 52,
            ),
            const SizedBox(width: 22),
            _roundBtn(
              icon: Icons.call_end,
              color: Colors.red,
              label: tr(context, 'end_call'),
              onPressed: () => _hangUp(cc),
              taille: 64,
            ),
            const SizedBox(width: 22),
            _boutonSortie(cc, taille: 52),
          ],
        );
      }
      // Appel sortant ordinaire : uniquement le bouton rouge Raccrocher
      // (« Annuler » supprimé — il faisait doublon).
      return _roundBtn(
        icon: Icons.call_end,
        color: Colors.red,
        label: tr(context, 'end_call'),
        onPressed: () => _hangUp(cc),
      );
    }
    // Appel actif (en connexion ou connecté) : barre de contrôles + raccrocher.
    final isVideo = _estVideo(cc);
    // Une rangée : chaque bouton dans une case de même largeur, centrée.
    Widget rangee(List<Widget> boutons) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final b in boutons) Expanded(child: Center(child: b))],
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (cc.passageVideoPar != null) _invitationVideo(cc),
        /*
         * DEUX RANGÉES FIXES (20/11/2026, demande du user) : en haut ce qui
         * agit sur la communication — micro, haut-parleur, vidéo (le
         * changement de caméra est monté en haut à droite le 24/11) ; en bas ce qui agit sur
         * l'appel — message, inviter, transférer. Chaque bouton garde sa place
         * d'un appel à l'autre, au lieu de glisser d'une ligne à l'autre selon
         * le nombre de boutons présents.
         */
        rangee([
          _controlBtn(
            icon: cc.isMuted ? Icons.mic_off : Icons.mic,
            active: cc.isMuted,
            label: cc.isMuted ? tr(context, 'muted') : tr(context, 'microphone'),
            onPressed: cc.toggleMute,
          ),
          _boutonSortie(cc),
          // Appel audio : passer en vidéo (06/11/2026).
          if (!isVideo && cc.peutPasserEnVideo)
            _controlBtn(
              icon: Icons.videocam_outlined,
              active: false,
              label: tr(context, 'video'),
              onPressed: () => cc.passerEnVideo(),
            ),
          if (isVideo)
            _controlBtn(
              icon: cc.isVideoEnabled ? Icons.videocam : Icons.videocam_off,
              active: !cc.isVideoEnabled,
              label: tr(context, 'video'),
              onPressed: cc.toggleVideo,
            ),
        ]),
        const SizedBox(height: 14),
        rangee([
          _controlBtn(
            icon: Icons.chat_bubble_outline,
            active: false,
            label: tr(context, 'message'),
            onPressed: () => _openChatDuringCall(cc),
          ),
          _controlBtn(
            icon: Icons.person_add_alt_1,
            active: false,
            grise: !cc.peutInviter,
            label: tr(context, 'invite'),
            onPressed: () => _invite(cc),
          ),
          _controlBtn(
            icon: cc.isTransferring ? Icons.close : Icons.phone_forwarded,
            active: cc.isTransferring,
            label: cc.isTransferring ? tr(context, 'cancel') : tr(context, 'transfer_action'),
            onPressed: cc.isTransferring
                ? () {
                    cc.cancelTransfer(reason: tr(context, 'transfer_cancelled'));
                    showAppSnackBar(tr(context, 'transfer_cancelled'));
                  }
                : () => _transfer(cc),
          ),
        ]),
        const SizedBox(height: 24),
        _roundBtn(
          icon: Icons.call_end,
          color: Colors.red,
          label: cc.isGroupCall && !cc.isCallInitiator
              ? tr(context, 'leave_action')
              : tr(context, 'end_call'),
          onPressed: () => _hangUp(cc),
        ),
      ],
    );
  }

  /// Invite un ou plusieurs contacts dans l'appel (appel de groupe dynamique).
  /// L'appelant reste dans l'appel ; chaque invité rejoint quand il décroche.
  static IconData _iconeSortie(String id) => switch (id) {
        SortieAudio.hautParleur => Icons.volume_up,
        SortieAudio.casqueFilaire => Icons.headset,
        SortieAudio.bluetooth => Icons.bluetooth_audio,
        _ => Icons.hearing,
      };

  String _nomSortie(SortieAudio s) => switch (s.id) {
        SortieAudio.hautParleur => tr(context, 'speaker'),
        SortieAudio.ecouteur => tr(context, 'audio_out_phone'),
        SortieAudio.casqueFilaire => tr(context, 'audio_out_wired'),
        // Le nom du casque, quand le système le donne.
        _ => s.nom.trim().isEmpty || s.nom.toLowerCase() == 'bluetooth'
            ? tr(context, 'audio_out_bluetooth')
            : s.nom,
      };

  /// Sortie audio (06/11/2026) : une bascule sans casque, une liste avec.
  Widget _boutonSortie(CallController cc, {double taille = 56}) {
    final courante = cc.sortieCourante;
    final libelle = cc.aUnCasque
        ? _nomSortie(cc.sortiesAudio.firstWhere(
            (s) => s.id == courante,
            orElse: () => SortieAudio(courante, ''),
          ))
        : tr(context, 'speaker');
    final btn = _controlBtn(
      icon: _iconeSortie(courante),
      active: courante != SortieAudio.ecouteur,
      label: libelle,
      onPressed: () => cc.aUnCasque ? _choisirSortie(cc) : cc.toggleSpeaker(),
      taille: taille,
    );
    return btn;
  }

  Future<void> _choisirSortie(CallController cc) async {
    final choix = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(tr(context, 'audio_out_title'),
                    style: Theme.of(ctx).textTheme.titleMedium),
              ),
            ),
            for (final s in cc.sortiesAudio)
              ListTile(
                leading: Icon(_iconeSortie(s.id)),
                title: Text(_nomSortie(s)),
                trailing: s.id == cc.sortieCourante
                    ? const Icon(Icons.check, color: AlanyaColors.forest)
                    : null,
                onTap: () => Navigator.of(ctx).pop(s.id),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (choix != null) await cc.choisirSortieAudio(choix);
  }

  /// Le correspondant est passé en vidéo : on le voit, il ne nous voit pas
  /// encore. Comme WhatsApp, l'écran propose d'allumer sa caméra.
  ///
  /// DEUX LIGNES (24/11/2026, demande du user) : sur une seule, le nom
  /// s'écrasait en une colonne d'une syllabe par ligne. En haut la phrase et
  /// l'icône de la caméra ; en bas « Plus tard » et « Activer la caméra ».
  /// Les deux lignes sont centrées (24/11/2026).
  Widget _invitationVideo(CallController cc) {
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  tr(context, 'call_peer_switched_video',
                      {'name': cc.passageVideoPar ?? ''}),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.videocam, color: Colors.white, size: 20),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextButton(
                onPressed: cc.ignorerPassageVideo,
                child: Text(tr(context, 'call_not_now'),
                    style: const TextStyle(color: Colors.white70)),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => cc.passerEnVideo(),
                child: Text(tr(context, 'call_turn_on_camera')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _invite(CallController cc) async {
    // Appel complet (trois personnes au plus, 23/12/2026) : le bouton est
    // grisé, et le toucher dit pourquoi au lieu de ne rien faire.
    final limite = tr(context, 'call_limit', {'n': '${cc.placesMax ?? 3}'});
    if (!cc.peutInviter) {
      showAppSnackBar(limite);
      return;
    }
    final numbers = await ContactPickerSheet.show(
      context,
      title: tr(context, 'invite_to_call'),
      confirmLabel: tr(context, 'invite'),
      maxSelection: cc.placesLibres,
      maxMessage: limite,
    );
    if (numbers == null || numbers.isEmpty || !mounted) return;
    // La place a pu être prise pendant le choix, par un autre participant.
    if (!cc.peutInviter) {
      showAppSnackBar(limite);
      return;
    }
    for (final n in numbers) {
      cc.inviteToCall(n);
    }
    showAppSnackBar(
      numbers.length == 1
          ? tr(context, 'invite_sent_one')
          : tr(context, 'invite_sent_many', {'n': '${numbers.length}'}),
    );
  }

  /// Transfert supervisé : choisit un contact, l'invite dans l'appel, puis
  /// l'appelant quittera automatiquement quand l'invité décroche.
  Future<void> _transfer(CallController cc) async {
    final numbers = await ContactPickerSheet.show(
      context,
      title: tr(context, 'transfer_call_to'),
      confirmLabel: tr(context, 'transfer_action'),
    );
    if (numbers == null || numbers.isEmpty || !mounted) return;
    cc.transferCall(numbers.first);
    showAppSnackBar(
      tr(context, 'transfer_pending'),
    );
  }

  /// Ouvre la conversation pendant l'appel : minimise l'écran d'appel (le
  /// bandeau global prend le relais) puis pousse le chat. L'appel continue
  /// (le CallController est global, le média n'est pas coupé).
  void _openChatDuringCall(CallController cc) {
    final convId = cc.activeConvId;
    if (convId == null) {
      showAppSnackBar(tr(context, 'conversation_unavailable'));
      return;
    }
    final title =
        cc.activePeerName ?? cc.incoming?.displayTitle ?? tr(context, 'conversation');
    final isGroup = cc.isGroupCall;
    final nav = Navigator.of(context, rootNavigator: true);
    if (nav.canPop()) nav.pop();
    nav.push(
      MaterialPageRoute(
        builder: (_) =>
            ChatScreen(convId: convId, title: title, isGroup: isGroup),
      ),
    );
  }

  /// Petit bouton de contrôle en overlay (semi-transparent) : allumé = teinté.
  /// [taille] permet de resserrer les commandes là où la place est comptée —
  /// la rangée du standard, où chaque point repris revient au pavé numérique.
  /// Les autres écrans gardent la taille d'origine par défaut.
  Widget _controlBtn({
    required IconData icon,
    required bool active,
    required String label,
    required VoidCallback onPressed,
    double taille = 56,
    bool grise = false,
  }) {
    if (grise) {
      return Opacity(
        opacity: 0.38,
        child: _controlBtn(
            icon: icon, active: active, label: label, onPressed: onPressed, taille: taille),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: active ? Colors.white : Colors.white24,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: taille,
              height: taille,
              child: Icon(
                icon,
                color: active ? AlanyaColors.chocolate : Colors.white,
                size: taille * 0.46,
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          // Centré sous le cercle, même sur deux lignes : la grille de la
          // sonnerie repose sur ces axes.
          textAlign: TextAlign.center,
          maxLines: 2,
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
      ],
    );
  }

  Widget _roundBtn({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onPressed,
    double taille = 72,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: color,
          shape: const CircleBorder(),
          elevation: 2,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: taille,
              height: taille,
              child: Icon(icon, color: Colors.white, size: taille * 0.44),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 2,
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
      ],
    );
  }
}

/// Les messages rapides d'un appel refusé, et un message libre. Rend le texte
/// choisi, ou `null` si l'on ferme.
class _FeuilleMessageRapide extends StatefulWidget {
  const _FeuilleMessageRapide();

  @override
  State<_FeuilleMessageRapide> createState() => _FeuilleMessageRapideState();
}

class _FeuilleMessageRapideState extends State<_FeuilleMessageRapide> {
  final _champ = TextEditingController();

  @override
  void dispose() {
    _champ.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final cle in const ['call_quick_busy', 'call_quick_later', 'call_quick_on_way'])
              ListTile(
                title: Text(tr(context, cle)),
                onTap: () => Navigator.of(context).pop(trLu(context, cle)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _champ,
                      minLines: 1,
                      maxLines: 3,
                      textInputAction: TextInputAction.send,
                      decoration: InputDecoration(hintText: tr(context, 'call_quick_custom')),
                      onSubmitted: (v) => Navigator.of(context).pop(v),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.send),
                    tooltip: tr(context, 'send'),
                    onPressed: () => Navigator.of(context).pop(_champ.text),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
