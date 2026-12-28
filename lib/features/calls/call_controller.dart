import 'dart:async';
import 'dart:io' show Platform;

// `widgets.dart` plutôt que `foundation.dart`, qu'il réexporte :
// `WidgetsBinding.lifecycleState` sert à distinguer l'application ouverte
// (bandeau interne) de l'application réduite ou fermée (écran d'appel natif).
import 'package:alanya_telecom/alanya_telecom.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/alanya_id_formatter.dart';
import '../../core/appel_natif_prefs.dart';
import '../../core/app_snackbar.dart';
import '../../core/api_client.dart';
import '../../core/noms_donnes.dart';
import '../../core/call_permissions.dart';
import '../../core/debug_overlay.dart';
import '../../core/call_foreground_service.dart';
import '../../core/call_ui_native.dart';
import '../../core/lock_screen_call.dart';
import '../../core/proximite_appel.dart';
import '../../core/push_service.dart';
import '../../core/realtime_client.dart';
import '../../core/refus_en_attente.dart';
import '../../core/enregistreur_appel.dart';
import '../../core/ringtone_service.dart';
import '../../core/sonneries_listes.dart';
import '../../l10n/app_localizations.dart';
import 'enregistrements_repository.dart';
import '../../models/call_record.dart';
import 'calls_repository.dart';
import 'prechargement_accueil.dart';
import 'repondeur_repository.dart';
import '../../core/server_config.dart';
import '../../core/token_storage.dart';
import 'qualite_video.dart';
import 'detecteur_parole.dart';
import 'fenetre_video.dart';
import 'moteur_media.dart';
import 'webrtc_group_mesh.dart';
import 'webrtc_peer_session.dart';
import 'webrtc_sfu.dart';

/// Traduit une chaîne du module appels depuis n'importe où dans ce fichier
/// (parseurs JSON, sessions IVR, contrôleur), sans BuildContext : pendant un
/// appel, le navigateur de l'application est monté (l'écran d'appel en
/// dépend). Repli français s'il ne l'est pas — même logique que
/// `CallUiNative._libelle`.
String _trAppel(String cle, String repliFrancais,
    [Map<String, String>? params]) {
  final ctx = PushService.navigatorKey.currentContext;
  if (ctx == null) return repliFrancais;
  try {
    return tr(ctx, cle, params);
  } catch (_) {
    return repliFrancais;
  }
}

enum ActiveCallRole { outgoing, incoming, ongoing }

/// Étape d'un appel passé à un standard (centre d'appels).
///
/// Il n'y en a que deux, et c'est voulu : dès que l'agent décroche, la session
/// disparaît et l'appel redevient un appel ordinaire. Un troisième état
/// « en communication » ferait doublon avec [ActiveCallRole].
/// Les étapes d'un standard, les deux sortes confondues.
///
/// [attente] n'existe que pour un centre d'APPELS (on attend un agent), [lecture]
/// que pour un centre VOCAL (un son tourne en boucle). Une même énumération pour
/// les deux : l'écran, lui, ne veut savoir qu'une chose — que montrer.
/// ⚠️ `enregistrement` est l'étape de la PLAINTE VOCALE (touche 0 d'un centre
/// vocal). Elle se comporte comme `lecture` pour tout ce qui touche à la mise
/// en page — le pavé reste affiché et à la même taille — et s'en distingue
/// pour ce qui se joue dessus. Voir `IvrPanel`.
enum IvrEtape { menu, attente, lecture, enregistrement }

/// Une touche du menu d'un standard.
///
/// [disponible] est calculé par le serveur : un service peut être ANNONCÉ par
/// l'invite vocale sans qu'aucun agent ne le desserve encore. On l'affiche
/// quand même — l'appelant vient de l'entendre, le masquer serait déroutant —
/// mais grisé, et l'appui dessus reçoit son propre message.
class IvrOption {
  const IvrOption({
    required this.digit,
    required this.label,
    required this.disponible,
    this.nomService,
  });

  final int digit;

  /// `center.libelle` — le nom interne de la ligne. Repli, jamais le premier
  /// choix pour l'affichage.
  final String label;
  final bool disponible;

  /// `center.nom_service` — le nom du service tel qu'il doit être MONTRÉ.
  ///
  /// ⚠️ Nul quand la colonne est vide, et le serveur ne renvoie jamais de chaîne
  /// vide : il normalise à `null` dès la lecture. Les deux règles d'affichage
  /// demandées en dépendent, et elles ne sont pas les mêmes — sur le pavé, on
  /// retombe sur [label] ; sous le nom du centre, on n'affiche RIEN.
  final String? nomService;

  /// Ce qu'on montre pour désigner cette touche sur le pavé.
  String get nomAffiche => nomService ?? label;

  static IvrOption? depuisJson(dynamic brut) {
    if (brut is! Map) return null;
    final digit = (brut["digit"] as num?)?.toInt();
    if (digit == null) return null;
    return IvrOption(
      digit: digit,
      label: brut["label"] as String? ?? _trAppel('ivr_service_n', "Service $digit", {'n': '$digit'}),
      // Absent = disponible : un serveur plus ancien ne connaît pas ce champ,
      // et griser toutes les options serait pire que de laisser essayer.
      disponible: brut["disponible"] as bool? ?? true,
      // Une chaîne vide vaut absence : le serveur normalise déjà, mais un serveur
      // plus ancien — ou une donnée saisie autrement — ne le ferait pas, et un
      // nom vide afficherait une ligne blanche sous le nom du centre.
      nomService: _texteOuNull(brut["nomService"]),
    );
  }

  static String? _texteOuNull(dynamic brut) {
    final s = brut is String ? brut.trim() : "";
    return s.isEmpty ? null : s;
  }

  static List<IvrOption> listeDepuisJson(dynamic brut) {
    if (brut is! List) return const [];
    return brut
        .map(IvrOption.depuisJson)
        .whereType<IvrOption>()
        .toList(growable: false);
  }
}

/// Ce que le client sait d'un appel en cours vers un standard.
///
/// ⚠️ On n'y trouvera JAMAIS l'identité d'un agent. Le serveur n'en envoie
/// aucune, et c'est la seule garantie qui tienne : un identifiant qui arrive
/// jusqu'au client est un identifiant public, même s'il n'est pas affiché.
class IvrSession {
  IvrSession({
    required this.callId,
    required this.centerId,
    required this.centerName,
    this.centerNumber,
    this.promptUrl,
    this.holdUrl,
    this.queueUrls = const [],
    this.vocal = false,
    required this.options,
  });

  final String callId;
  final String centerId;
  final String centerName;
  final String? centerNumber;

  /// Les trois peuvent être nuls : l'écran doit rester utilisable en silence.
  final String? promptUrl;
  final String? holdUrl;
  final List<String> queueUrls;

  /// Ce standard est-il un CENTRE VOCAL ? (`mode: "vocal"` sur `ivr_menu`.)
  ///
  /// ⚠️ Faux par défaut, et c'est délibéré : un serveur plus ancien n'envoie pas
  /// ce champ, et le seul standard qu'il sache ouvrir est un centre d'appels.
  /// Le défaut inverse aurait transformé tous les standards existants en centres
  /// vocaux le jour d'un retour en arrière du serveur.
  final bool vocal;

  List<IvrOption> options;
  IvrEtape etape = IvrEtape.menu;

  /// Ce qui joue en ce moment, pendant [IvrEtape.lecture] — nul hors de cet état.
  ///
  /// Vient d'`ivr_play` et non d'une recherche dans [options] par la touche : un
  /// retour à l'accueil peut avoir remplacé la liste entre-temps. Même raison
  /// que `nomServiceChoisi` pour un centre d'appels.
  String? titreEnLecture;

  /// La touche dont le son joue, pour la mettre en évidence sur le pavé.
  int? toucheEnLecture;

  /// Le bip à jouer AVANT de démarrer l'enregistrement d'une plainte, ou nul.
  ///
  /// ⚠️ Nul est un cas NORMAL, pas une panne : la variable d'environnement peut
  /// ne pas être renseignée. L'enregistrement démarre alors sans annonce plutôt
  /// que de ne pas démarrer — voir `urlBipEnregistrement` côté serveur.
  String? bipEnregistrementUrl;

  /// Plafond de durée d'une plainte, donné par le serveur avec `ivr_record`.
  ///
  /// Reçu et non codé en dur : la borne pourra changer sans nouvel APK, comme
  /// la règle de boucle d'`ivr_play`. Le défaut ne sert qu'au cas où un serveur
  /// plus ancien l'omettrait.
  int plainteMaxMs = 3 * 60 * 1000;

  /// Libellé du service choisi, pendant que l'agent sonne.
  String? serviceChoisi;

  /// `nom_service` du service choisi, ou nul si la colonne est vide.
  ///
  /// Affiché sous le nom du centre pendant la mise en relation — et **rien**
  /// n'est affiché quand il est nul, à la demande du user. C'est pour cela qu'il
  /// est distinct de [serviceChoisi] : replier sur le libellé ici mettrait un
  /// nom interne sous les yeux de l'appelant.
  String? nomServiceChoisi;

  /// Dernier message du serveur (« … n'est pas encore disponible »).
  String? message;

  /// Instant d'entrée en attente d'un agent, ou nul hors de cet état.
  ///
  /// ⚠️ C'est un HORODATAGE, et non un compteur incrémenté par un minuteur : le
  /// temps affiché doit être le temps RÉELLEMENT écoulé. Un compteur dériverait
  /// dès que l'application est mise en veille — or attendre un agent, écran
  /// éteint, est exactement ce que font les gens. Mesuré sur device le
  /// 17/08/2026 : 95 secondes entre `ivr_hold` et `ivr_error`.
  DateTime? attenteDepuis;

  /// Touche envoyée, réponse pas encore arrivée → clavier verrouillé.
  bool envoiEnCours = false;
}

/// LE REPONDEUR DU CORRESPONDANT, vu par l'appelant.
///
/// 🔴 CE CHEMIN N'EXISTAIT PAS SUR MOBILE. Quand quelqu'un posait une
/// absence, le serveur cloturait l'appel et envoyait `repondeur_direct` — que
/// l'application ne connaissait pas. Aucun `call_ended` ne suivait (l'appel
/// etait deja `NO_ANSWER`, le balayage ne ramasse que les `RINGING`) : l'ecran
/// sonnait donc SOIXANTE SECONDES dans le vide, jusqu'a son propre minuteur,
/// sans accueil et sans pouvoir laisser de message.
class SessionRepondeur {
  SessionRepondeur({
    required this.callId,
    required this.nomCorrespondant,
    required this.accueilUrl,
    required this.absence,
  });

  final String callId;
  final String nomCorrespondant;

  /// L'accueil, DEJA JOUABLE : adresse absolue et jeton joints. Nul quand le
  /// correspondant n'a pas d'accueil enregistre — on peut alors encore laisser
  /// un message, il n'y a simplement rien a ecouter d'abord.
  final String? accueilUrl;

  /// Vrai : le correspondant a pose une ABSENCE. Faux : il n'a pas repondu.
  /// La nuance se dit a l'ecran, elle ne change aucun comportement.
  final bool absence;

  /// Un message a-t-il deja ete depose ? Le serveur n'en accepte qu'un par
  /// appel (index unique partiel sur `callID`), autant ne pas le proposer deux
  /// fois.
  bool depose = false;
}

/// Appels directs et de groupe — mesh WebRTC (une connexion par participant).
class CallController extends ChangeNotifier with WidgetsBindingObserver {
  CallController(
    this._calls,
    this._rt,
    this._sonneriesListes,
    this._enregistrements,
    this._repondeurDepot,
  ) {
    _sub = _rt.events.listen(_onEvent);
    // Sans préchargement, le PREMIER appel de la session sonnerait toujours par
    // défaut : les listes n'arrivent qu'avec l'écran d'accueil.
    _sonneriesListes.prechargerSiBesoin();
    // Reprise des enregistrements qu'une session précédente n'a pas pu déposer
    // (coupure réseau, app tuée). Non attendu : c'est un rattrapage de fond.
    unawaited(_enregistrements.traiterEnAttente());
    // Pause de la vidéo en arrière-plan (31/10/2026). Hors application (tests
    // sans liaison Flutter), il n'y a pas de cycle de vie à suivre.
    try {
      WidgetsBinding.instance.addObserver(this);
    } catch (_) {}
  }

  /*
   * 🔴 L'APPLICATION PASSE EN ARRIÈRE-PLAN EN PLEIN APPEL VIDÉO (guide du
   * patron, 31/10/2026). Android coupe alors l'accès à la caméra : le
   * correspondant gardait la dernière image, figée, sans savoir pourquoi.
   * On suspend donc nous-mêmes l'émission et on le PRÉVIENT — il voit notre
   * avatar. Au retour, on rallume, on le prévient, et on force une image clé
   * pour que son décodeur reparte tout de suite.
   *
   * ⚠️ LE CHOIX DE L'UTILISATEUR N'EST PAS TOUCHÉ : une caméra qu'il avait
   * coupée reste coupée au retour.
   */
  bool _videoSuspendue = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final m = _mesh;
    if (m == null || activeCallId == null || activeType != "VIDEO") return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_videoSuspendue || !m.cameraEnabled) return;
      // Fenêtre flottante du système : on reste vu, la caméra continue.
      if (FenetrePip.instance.enFenetre) return;
      _videoSuspendue = true;
      m.suspendreVideoLocale(true);
      m.envoyerEtatCamera(false);
      traceAppel("arrière-plan → vidéo en pause, correspondant prévenu");
    } else if (state == AppLifecycleState.resumed && _videoSuspendue) {
      _videoSuspendue = false;
      if (m.cameraEnabled) {
        m.suspendreVideoLocale(false);
        m.envoyerEtatCamera(true);
        unawaited(m.rafraichirVideoLocale());
      }
      traceAppel("premier plan → vidéo reprise");
      notifyListeners();
    }
  }

  /// Chaque changement d'état dit au système si quitter l'application doit
  /// ouvrir la fenêtre flottante : seulement pendant un appel vidéo établi.
  /// Android exige de le savoir AVANT l'appui sur Accueil — voir [FenetrePip].
  @override
  void notifyListeners() {
    unawaited(FenetrePip.instance.definirEligible(videoEtablie));
    super.notifyListeners();
  }

  /// Un appel vidéo est en cours, décroché.
  bool get videoEtablie =>
      activeCallId != null &&
      activeType == "VIDEO" &&
      activeRole == ActiveCallRole.ongoing;

  /// Une liaison est dégradée : l'écran affiche « Connexion faible ».
  bool get connexionFaible => _mesh?.connexionFaible ?? false;

  /// La caméra de [peerId] est-elle allumée ? Sinon, l'écran montre son avatar.
  bool cameraDistanteActive(String peerId) =>
      _mesh?.cameraDistanteActive(peerId) ?? true;

  final CallsRepository _calls;
  final RealtimeClient _rt;
  final RepondeurRepository _repondeurDepot;

  /// Combien de temps on accepte d'attendre l'accueil préchargé.
  ///
  /// ⚠️ DEUX VALEURS, POUR DEUX SITUATIONS QUI N'ONT RIEN À VOIR. Après trente
  /// secondes de sonnerie, le fichier est arrivé depuis longtemps : le court
  /// délai ne couvre qu'un serveur qui a répondu au ralenti. En mode absence on
  /// vient de lancer l'appel, le téléchargement commence à l'instant, et c'est
  /// la tonalité qui fait patienter — on accepte d'attendre plus, mais pas
  /// indéfiniment, sinon un réseau lent ferait sonner une minute dans le vide.
  static const Duration _attenteAccueilCourte = Duration(milliseconds: 1500);
  static const Duration _attenteAccueilLongue = Duration(seconds: 9);

  /// Le temps minimal de tonalité avant que le répondeur ne prenne, en absence.
  ///
  /// 🔴 SANS LUI, L'APPEL PARAÎT CASSÉ : le serveur répond instantanément, la
  /// feuille surgissait sans qu'aucune sonnerie n'ait eu lieu, et l'on croyait
  /// à un défaut de l'application. Une seconde et demie suffit à dire « on a
  /// essayé de joindre quelqu'un ».
  static const Duration _tonaliteMinimale = Duration(milliseconds: 1500);

  /// Le repondeur en cours de consultation, ou `null`.
  ///
  /// ⚠️ SURVIT VOLONTAIREMENT A `_clear()`. L'appel est termine — c'est meme
  /// la condition pour qu'un repondeur ait un sens — et l'ecran d'appel se
  /// referme : si cet etat partait avec lui, la feuille disparaitrait a
  /// l'instant meme ou elle devrait s'ouvrir. Il se ferme par
  /// [fermerRepondeur], et par lui seul.
  SessionRepondeur? repondeur;
  final SonneriesDeListes _sonneriesListes;
  final EnregistrementsRepository _enregistrements;
  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _ringTimeout;

  /// Combien de temps on laisse sonner avant de passer au répondeur.
  ///
  /// ⚠️ MÊME VALEUR QUE `RING_TIMEOUT_MS` CÔTÉ WEB, et c'est tout l'objet de
  /// cette constante. Le mobile attendait 60 s quand le web en attendait 30 :
  /// appeler la même personne depuis l'un ou l'autre ne donnait pas la même
  /// attente avant d'entendre son accueil (aligné sur demande du user le
  /// 21/09/2026).
  ///
  /// ⚠️ ELLE EST NOMMÉE PARCE QUE DEUX MINUTEURS L'UTILISENT — départ ordinaire
  /// et reprise. Écrite deux fois en clair, elle avait déjà tout pour diverger.
  static const _dureeSonnerie = Duration(seconds: 30);

  /// Délai de lecture d'un message de fin du standard, avant de raccrocher.
  ///
  /// Le serveur n'envoie jamais `ivr_error` ET `call_ended` : le second
  /// fermerait l'écran avant que le premier ne soit lu. C'est donc au client de
  /// tenir l'écran ouvert le temps du message.
  Timer? _finIvr;

  /// Délai accordé à la négociation UNE FOIS l'appel décroché.
  ///
  /// `_ringTimeout` ne couvre que la sonnerie : passé le décrochage, plus rien
  /// ne bornait l'attente et un appel dont le média ne s'établissait pas
  /// affichait « Connexion en cours… » indéfiniment. Le modèle de référence
  /// borne cette phase à 30 s puis annonce l'échec — mieux vaut une fin claire
  /// qu'un écran qui ment.
  Timer? _connectingTimeout;

  String? myUserId;
  String? myDisplayName;

  IncomingCallInfo? incoming;

  /// Standard en cours, ou nul. Non nul ⇒ l'appel sortant a été intercepté par
  /// un centre d'appels et l'écran d'appel affiche le menu à la place.
  IvrSession? ivr;

  /// `idHist` reçu via `queue_rating_available`, en attente d'être montré.
  ///
  /// Ne PAS le vider dans `_clear()` : le message serveur arrive quasi
  /// toujours après notre propre nettoyage local (voir le handler). Consommé
  /// une seule fois par [consumePendingRating], appelé par l'écran d'appel
  /// juste après s'être refermé.
  String? _pendingRatingIdHist;

  /// Lit puis efface l'évaluation en attente — à appeler au plus une fois par
  /// appel, après la fermeture de l'écran.
  String? consumePendingRating() {
    final v = _pendingRatingIdHist;
    _pendingRatingIdHist = null;
    return v;
  }

  String? activeCallId;
  String? activeConvId;
  String? activePeerName;
  String? activePeerAvatarUrl;

  /// Centre qui a routé l'appel EN COURS vers moi (agent) — voir
  /// [IncomingCallInfo.ivrFromId]. Nul pour un appel ordinaire, ou pour un
  /// appel décroché depuis l'écran natif application tuée (`acceptById` n'a
  /// pas cette information, seule la trame WebSocket la porte).
  String? activeIvrFromId;
  String? activeIvrFromName;
  final Map<String, String> participantAvatars = {};
  String activeType = "AUDIO";
  ActiveCallRole? activeRole;
  bool isGroupCall = false;

  /// L'appel était un appel de GROUPE dès le départ (lancé depuis un groupe,
  /// ou annoncé comme tel en arrivant) — à la différence d'un tête-à-tête dans
  /// lequel quelqu'un a été INVITÉ, que [inviteToCall] et l'arrivée d'un
  /// troisième passent aussi en [isGroupCall] (23/12/2026). L'écran s'en sert
  /// pour garder la photo du correspondant au lieu de l'icône de groupe.
  bool groupeDesLeDepart = false;
  bool isCallInitiator = false;
  final Map<String, String> participantNames = {};
  final Set<String> joinedParticipantIds = {};
  // Participants ayant rejoint un appel DÉJÀ en cours (invitation / transfert).
  // Sert à les marquer « (invité) » et à mettre en évidence le nouvel
  // interlocuteur, pour éviter la confusion après un transfert.
  final Set<String> invitedParticipantIds = {};
  // Membres connus au démarrage de l'appel (correspondant 1-1 ou membres du
  // groupe). Un « invité » = quelqu'un qui rejoint un appel en cours ET qui
  // n'était PAS un membre initial (évite de taguer un membre de groupe qui
  // décroche en retard).
  final Set<String> _initialMemberIds = {};
  // Qui a fait venir qui, renseigné par `call_state "inviting"` : clé =
  // l'invité, valeur = celui qui l'a invité.
  //
  // Sert à décider si le NOM d'un invité peut être montré. Quand B transfère
  // son appel à C, A n'a pas choisi C, ne le connaît pas et n'a aucune raison
  // d'apprendre son identité : pour lui, ce sera « Invité ». Celui qui a lancé
  // l'invitation, lui, voit le nom.
  final Map<String, String> _inviteParUserId = {};

  /// Correspondant d'ORIGINE d'un appel engagé en tête-à-tête, ou nul si
  /// l'appel était un groupe dès le départ.
  ///
  /// Il reste le visage de l'appel même après avoir passé la main : c'est lui
  /// qu'on a appelé, ou qui nous a appelés.
  String? get correspondantOrigineId {
    final autres = _initialMemberIds.where((id) => id != myUserId).toList();
    return autres.length == 1 ? autres.first : null;
  }

  /// Est-ce MOI qui ai fait venir cette personne ?
  bool jaiInvite(String userId) => _inviteParUserId[userId] == myUserId;

  /// TROIS PERSONNES AU PLUS dans un appel ordinaire (23/12/2026, demande du
  /// user) : A appelle B, l'un d'eux invite C, et le bouton « Inviter » se
  /// grise chez TOUS. Quand quelqu'un sort, refuse ou ne répond pas, il
  /// revient. `null` : pas de limite (appel de groupe). Le serveur la dit dans
  /// `/api/calls` et `/accept`, et refuse de toute façon l'invitation de trop.
  int? placesMax;

  /// Les invitations qui sonnent encore, par invité, apprises par
  /// `call_state "inviting"` — chez TOUS les participants, pas seulement chez
  /// celui qui invite. Chacune s'oublie quand l'invité arrive, refuse, ou au
  /// bout de [_invitationSonne] (même délai que le serveur).
  final Map<String, Timer> _invitationsEnCours = {};
  static const _invitationSonne = Duration(seconds: 45);

  /// Invitations envoyées par moi dont le serveur n'a pas encore accusé
  /// réception : le bouton se grise dès le choix, sans attendre l'aller-retour.
  int _envoisSansAccuse = 0;
  Timer? _minuteurEnvois;

  /// Personnes dans l'appel ou qu'on y fait sonner, moi compris.
  int get personnesDansLAppel {
    final ids = <String>{...joinedParticipantIds, ..._invitationsEnCours.keys};
    // Appel pas encore décroché : le correspondant qui sonne a sa place.
    if (activeRole == ActiveCallRole.outgoing) ids.addAll(_initialMemberIds);
    if (myUserId != null) ids.add(myUserId!);
    return ids.length + _envoisSansAccuse;
  }

  /// Places encore libres, ou `null` si l'appel n'a pas de limite.
  int? get placesLibres {
    final max = placesMax;
    if (max == null) return null;
    final libres = max - personnesDansLAppel;
    return libres < 0 ? 0 : libres;
  }

  /// Le bouton « Inviter » est-il actif ?
  bool get peutInviter => activeCallId != null && (placesLibres ?? 1) > 0;

  void _marquerInvitation(String userId) {
    if (userId == myUserId || joinedParticipantIds.contains(userId)) return;
    _invitationsEnCours.remove(userId)?.cancel();
    _invitationsEnCours[userId] = Timer(_invitationSonne, () {
      _invitationsEnCours.remove(userId);
      notifyListeners();
    });
  }

  void _oublierInvitation(String userId) {
    _invitationsEnCours.remove(userId)?.cancel();
  }

  void _viderInvitations() {
    for (final t in _invitationsEnCours.values) {
      t.cancel();
    }
    _invitationsEnCours.clear();
    _envoisSansAccuse = 0;
    _minuteurEnvois?.cancel();
    _minuteurEnvois = null;
  }

  /// Le moteur média de l'appel : le mesh d'origine, ou le SFU de Cloudflare
  /// pour un groupe que le serveur a placé en SFU (07/11/2026). Le nom
  /// `_mesh` est resté : tout le contrôleur passe par l'interface commune.
  MoteurMedia? _mesh;

  /// `mesh` ou `sfu` : fixé par le serveur à la création de l'appel.
  String moteurAppel = "mesh";
  final Map<String, Map<String, List<Map<String, dynamic>>>> _signalBuffer = {};
  List<Map<String, dynamic>>? _iceServers;
  String? lastError;

  // --- Contrôles d'appel (Lot 1) ---
  bool get isMuted => _mesh != null && !_mesh!.micEnabled;
  bool get isVideoEnabled => _mesh?.cameraEnabled ?? (activeType == "VIDEO");
  bool isSpeakerOn = false;

  /*
   * 🔴 LA SORTIE AUDIO AU CHOIX (06/11/2026), comme WhatsApp et comme
   * l'application de référence.
   *
   * Le bouton ne connaissait que haut-parleur allumé ou éteint : avec un casque
   * Bluetooth, on ne savait ni où sortait le son, ni comment le ramener dans le
   * téléphone. `flutter_webrtc` liste les sorties présentes — écouteur,
   * haut-parleur, casque filaire, Bluetooth — et sait en choisir une.
   *
   * Sans casque, le bouton reste une bascule. Avec un casque, il ouvre la liste.
   *
   * ⚠️ UN CASQUE QUI SE CONNECTE PREND LE SON, comme sur tous les téléphones :
   * c'est ce que fait déjà la bibliothèque (Bluetooth, puis filaire, en tête de
   * ses préférences). [sortieAudio] suit donc ce choix au lieu de mentir.
   */
  List<SortieAudio> sortiesAudio = const [];

  /// La sortie choisie. Nulle : celle du haut-parleur ([isSpeakerOn]) ou, à
  /// défaut, l'écouteur.
  String? sortieAudio;

  bool _ecouteSortiesBranchee = false;

  /// Un casque (filaire ou Bluetooth) est-il là ? Le bouton ouvre alors la liste.
  bool get aUnCasque => sortiesAudio.any((s) => s.estUnCasque);

  /// La sortie actuelle, pour l'icône et la coche de la liste.
  String get sortieCourante =>
      sortieAudio ?? (isSpeakerOn ? SortieAudio.hautParleur : SortieAudio.ecouteur);

  Future<void> rafraichirSortiesAudio() async {
    if (!_ecouteSortiesBranchee) {
      _ecouteSortiesBranchee = true;
      try {
        navigator.mediaDevices.ondevicechange = (_) {
          if (activeCallId != null || enPreparation) {
            unawaited(rafraichirSortiesAudio());
          }
        };
      } catch (_) {}
    }
    final List<SortieAudio> lues;
    try {
      final peripheriques = await Helper.audiooutputs;
      final vus = <String>{};
      lues = [
        for (final p in peripheriques)
          if (SortieAudio.connues.contains(p.deviceId) && vus.add(p.deviceId))
            SortieAudio(p.deviceId, p.label),
      ];
    } catch (_) {
      return;
    }
    final avant = sortiesAudio.map((s) => s.id).toSet();
    final nouveauCasque = lues
        .where((s) => s.estUnCasque && !avant.contains(s.id))
        .map((s) => s.id)
        .firstOrNull;
    sortiesAudio = lues;
    if (nouveauCasque != null && avant.isNotEmpty) {
      // Branché pendant l'appel : la bibliothèque y a déjà basculé le son.
      sortieAudio = nouveauCasque;
      isSpeakerOn = false;
      _majProximite();
    } else if (sortieAudio != null && !lues.any((s) => s.id == sortieAudio)) {
      // Casque retiré : le son retombe sur l'appareil.
      sortieAudio = null;
    }
    notifyListeners();
  }

  /// Envoie le son vers [id] — un des identifiants de [SortieAudio].
  Future<void> choisirSortieAudio(String id) async {
    sortieAudio = id;
    isSpeakerOn = id == SortieAudio.hautParleur;
    try {
      await Helper.selectAudioOutput(id);
    } catch (_) {}
    // Telecom APRÈS, comme pour le haut-parleur : quand il porte l'appel,
    // c'est lui qui doit avoir le dernier mot.
    await AlanyaTelecom.setRoute(id);
    unawaited(RingtoneService.instance.reglerHautParleurIvr(isSpeakerOn));
    _majProximite();
    notifyListeners();
  }
  // Passe à true quand l'écran d'appel s'affiche chez le correspondant (Lot 2).
  bool remoteRinging = false;

  /*
   * 🔴 QUI VACILLE, ET POURQUOI ON LE GARDE PAR PAIR.
   *
   * Deux sources alimentent cet ensemble, et elles ne voient pas la même chose :
   * le MÉDIA (la session WebRTC a perdu son chemin et le rerétablit) et le
   * SERVEUR (`call_state: "reconnecting"`, quand c'est la socket du pair qui
   * est tombée). L'une peut survenir sans l'autre — un téléphone qui change de
   * cellule garde souvent sa socket — et l'appel n'est redevenu normal que
   * lorsque les DEUX se sont tues.
   *
   * Un ensemble et non un booléen : en groupe, un pair qui vacille ne doit pas
   * effacer l'état d'un autre qui vacille encore.
   */
  final Set<String> _pairsEnReconnexion = {};

  /// Vrai tant qu'au moins un correspondant est en cours de reprise.
  bool get reconnexionEnCours => _pairsEnReconnexion.isNotEmpty;

  void _marqueEnReconnexion(String? peerId, bool actif) {
    if (peerId == null || peerId.isEmpty) return;
    final avant = _pairsEnReconnexion.length;
    if (actif) {
      _pairsEnReconnexion.add(peerId);
    } else {
      _pairsEnReconnexion.remove(peerId);
    }
    if (_pairsEnReconnexion.length != avant) notifyListeners();
  }

  /// Vrai quand l'appel entrant est porté par l'ÉCRAN NATIF plein écran.
  ///
  /// L'interface s'en sert pour ne pas superposer son bandeau interne : celui-ci
  /// n'est plus qu'un repli, pour les appareils où la déclaration au système
  /// échoue. Mieux vaut un bandeau que pas d'appel du tout.
  bool ecranNatifAffiche = false;

  // Lot 2b — minimisation : l'écran plein-écran d'appel est-il affiché ?
  // Quand false pendant un appel actif, on montre le bandeau global.
  // Dérivé du compteur `_ecransAppelOuverts` — voir `setCallScreenVisible`.
  bool get callScreenVisible => _ecransAppelOuverts > 0;
  // Début de la connexion média (source unique pour le minuteur, écran + bandeau).
  DateTime? connectedSince;

  // Lot 4 — transfert supervisé : on a invité une cible et on attend qu'elle
  // rejoigne pour quitter automatiquement.
  bool _pendingTransfer = false;
  String? _transferTargetId;
  bool get isTransferring => _pendingTransfer;
  Timer? _transferTimeout;

  /// Nombre d'écrans d'appel affichés, et non un simple booléen.
  ///
  /// ⚠️ L'écran d'appel peut être empilé deux fois — l'utilisateur revient par
  /// le bandeau pendant qu'une ouverture automatique est en cours, par exemple.
  /// Avec un booléen, le `dispose` du premier écran remettait `false` alors que
  /// le second était toujours affiché : le bandeau global réapparaissait
  /// PAR-DESSUS l'écran d'appel.
  ///
  /// Un compteur ne retombe à zéro que lorsque le dernier écran est parti.
  int _ecransAppelOuverts = 0;

  void setCallScreenVisible(bool v) {
    final avant = callScreenVisible;
    if (v) {
      _ecransAppelOuverts++;
    } else if (_ecransAppelOuverts > 0) {
      _ecransAppelOuverts--;
    }
    if (callScreenVisible == avant) return;
    notifyListeners();
  }

  MediaStream? get localStream => _mesh?.localStream;

  /*
   * L'ÉCRAN D'APPEL VIDÉO ENTRANT, COMME WHATSAPP (06/11/2026) : la caméra est
   * déjà active pendant que ça sonne, et « Désactiver la vidéo » permet de
   * décrocher sans se montrer. Ce flux, sans micro, passe tel quel au maillage
   * au décrochage (voir `_ensureMesh`).
   */
  MediaStream? _apercuEntrant;
  MediaStream? get apercuEntrant => _apercuEntrant;
  bool _apercuEnCours = false;

  /// La caméra sera-t-elle allumée au décrochage ?
  bool cameraEntranteActive = true;

  /// Ouvre l'aperçu. ⚠️ SANS DEMANDER LA PERMISSION : une fenêtre système
  /// surgissant pendant la sonnerie gênerait le décrochage. Sans permission,
  /// pas d'aperçu ; elle sera demandée au décrochage, comme avant.
  Future<void> ouvrirApercuEntrant() async {
    final inc = incoming;
    if (inc == null ||
        inc.callType != "VIDEO" ||
        _apercuEntrant != null ||
        _apercuEnCours) {
      return;
    }
    _apercuEnCours = true;
    try {
      if (!await Permission.camera.isGranted) return;
      await ReglageQualiteVideo.instance.charger();
      final qualite = ReglageQualiteVideo.pourAppel(
        ReglageQualiteVideo.instance.qualite,
        groupe: inc.isGroup,
      );
      final flux = await navigator.mediaDevices.getUserMedia({
        "audio": false,
        "video": WebrtcGroupMesh.contraintesVideo(qualite),
      });
      // L'appel a pu prendre fin, ou être décroché, pendant l'ouverture.
      if (incoming?.callId != inc.callId) {
        await _arreterFlux(flux);
        return;
      }
      for (final t in flux.getVideoTracks()) {
        t.enabled = cameraEntranteActive;
      }
      _apercuEntrant = flux;
      notifyListeners();
    } catch (e) {
      traceAppel("aperçu de l'appel entrant impossible : $e");
    } finally {
      _apercuEnCours = false;
    }
  }

  void basculerCameraEntrante() {
    cameraEntranteActive = !cameraEntranteActive;
    for (final t in _apercuEntrant?.getVideoTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = cameraEntranteActive;
    }
    notifyListeners();
  }

  /// L'appel dont la sonnerie INTERNE joue déjà : jamais deux fois.
  String? _sonnerieInternePour;

  /*
   * L'ÉCRAN FLUTTER PREND LA SONNERIE (06/11/2026), comme le « passage de
   * relais vers Flutter » de l'application de référence.
   *
   * Hors de l'écran, l'appel sonne sur l'écran natif CallKit. Quand
   * l'application revient au premier plan pendant la sonnerie, son écran
   * Flutter s'ouvre : l'écran natif est alors retiré SILENCIEUSEMENT — ni fin
   * d'appel, ni refus (retrait signalé programmatique au natif) — et la
   * sonnerie interne prend la suite, sans trou : les deux gestes se suivent.
   *
   * ⚠️ JAMAIS DE COUPURE SANS RELAIS IMMÉDIAT. Mesuré sur TECNO KL5 : couper
   * la sonnerie native au démarrage, en attendant la trame socket, laissait
   * huit secondes de silence. Ici le relais suit le retrait dans la foulée.
   */
  Future<void> prendreLaSonnerie(String callId) async {
    final inc = incoming;
    if (inc == null || inc.callId != callId) return;
    if (_sonnerieInternePour == callId) return;
    _sonnerieInternePour = callId;
    final natif = await CallUiNative.appelActif();
    if (natif != null &&
        natif['callId'] == callId &&
        natif['isAccepted'] != true) {
      traceAppel("écran natif repris par l'écran Flutter ($callId)");
      await CallUiNative.masquerSilencieusement(callId);
    }
    if (incoming?.callId != callId) return;
    // Sonnerie propre à la LISTE DE CONTACTS de l'appelant, s'il y en a une.
    // ⚠️ Le délai est BORNÉ et l'échec vaut « pas de sonnerie personnalisée » :
    // un appel ne doit jamais attendre le réseau pour sonner.
    final sonnerieListe = await _sonneriesListes
        .sonneriePourAppelant(callerId: inc.callerId)
        .timeout(const Duration(milliseconds: 400), onTimeout: () => null)
        .catchError((_) => null);
    if (incoming?.callId != callId) return;
    // Livrée : elle se joue depuis le paquet, sans réseau ni jeton.
    RingtoneService.instance.startIncoming(
      asset: sonnerieListe != null && sonnerieListe.estLivree
          ? sonnerieListe.valeur
          : null,
      url: sonnerieListe != null && !sonnerieListe.estLivree
          ? sonnerieListe.valeur
          : null,
    );
  }

  /// L'application QUITTE l'écran pendant que ça sonne : l'appel passe à
  /// l'écran natif CallKit, seul visible hors de l'application et par-dessus
  /// le verrouillage — le « passage de relais vers le natif » de la référence.
  /// La sonnerie interne s'arrête : c'est le natif qui sonne désormais.
  Future<void> confierAuNatif() async {
    final inc = incoming;
    if (inc == null || activeCallId != null || enPreparation) return;
    // Acceptation en cours : l'appel n'est plus à présenter.
    if (_acceptationEnCours == inc.callId) return;
    await RingtoneService.instance.stop();
    _sonnerieInternePour = null;
    traceAppel("appel ${inc.callId} confié à l'écran natif (arrière-plan)");
    try {
      await CallUiNative.afficherAppelEntrant(
        callId: inc.callId,
        nom: inc.displayTitle,
        avatarUrl: inc.callerAvatarUrl,
        video: inc.callType == "VIDEO",
        appelant: {
          'callerId': inc.callerId,
          'convId': inc.convId ?? '',
          'isGroup': '${inc.isGroup}',
          'groupName': inc.groupName ?? '',
        },
      );
      ecranNatifAffiche = true;
    } catch (e) {
      debugPrint("[CallController] écran d'appel natif indisponible: $e");
      // Pas d'écran natif : la sonnerie interne reprend plutôt que le silence.
      unawaited(prendreLaSonnerie(inc.callId));
    }
  }

  /// Fin d'appel signalée par le NATIF (`onCallEnded`, écouteur ACTIVE_CALLS) :
  /// refusé, expiré, ou raccroché depuis la notification. L'état local suit ;
  /// rien n'est renvoyé au serveur — le natif s'en est chargé, ou le minuteur
  /// du serveur tranche (expiration).
  Future<void> finSignaleeParLeNatif(String callId) async {
    if (callId.isEmpty) return;
    if (incoming?.callId == callId) {
      _signalBuffer.remove(callId);
      _clear();
      notifyListeners();
    } else if (activeCallId == callId) {
      await hangUp();
    }
  }

  /// Éteint l'aperçu quand on RÉDUIT l'écran de sonnerie (06/11/2026). Le
  /// choix « caméra coupée » est gardé ; l'aperçu se rouvre au retour.
  Future<void> suspendreApercuEntrant() async {
    final apercu = _apercuEntrant;
    if (apercu == null) return;
    _apercuEntrant = null;
    notifyListeners();
    await _arreterFlux(apercu);
  }

  /// L'appel dont l'utilisateur a RÉDUIT l'écran de sonnerie, ou `null`. Le
  /// retour au premier plan ne le rouvre pas en grand : il l'a mis de côté.
  String? entrantReduit;

  /*
   * L'APPEL QUI SONNE SUR L'ÉCRAN NATIF, REPRIS AVANT LA CONNEXION (06/11/2026).
   *
   * On ouvre l'application pendant que l'écran CallKit sonne. Or `incoming`
   * n'était posé que par la trame WebSocket — une dizaine de secondes après un
   * démarrage à froid. Pendant tout ce temps : la sonnerie, l'accueil de
   * l'application, et aucun bouton pour décrocher.
   *
   * L'entrée CallKit garde ce que le push a transmis (identifiant de l'appel,
   * nom, photo, type) : c'est assez pour afficher l'écran de sonnerie tout de
   * suite — comme l'application de référence au démarrage à froid. La trame
   * WebSocket, à son arrivée, remplace ces informations par les siennes —
   * même `callId`, donc même écran.
   */
  bool adopterAppelNatif(Map<String, dynamic> data) {
    if (incoming != null || activeCallId != null || enPreparation) {
      return false;
    }
    String? texte(String cle) {
      final v = data[cle]?.toString().trim() ?? '';
      return v.isEmpty ? null : v;
    }

    // Entrée CallKit (`CallUiNative.appelActif`). L'identifiant de
    // l'appelant peut manquer — le push du serveur ne le porte pas encore :
    // l'appel s'affiche quand même, et la trame socket complète l'identité à
    // son arrivée (même `callId`, même écran).
    final callId = texte('callId');
    if (callId == null) return false;
    final callerId = texte('callerId') ?? '';
    incoming = IncomingCallInfo(
      callId: callId,
      convId: texte('convId'),
      callType: data['isVideo'] == true || texte('isVideo') == 'true'
          ? "VIDEO"
          : "AUDIO",
      callerId: callerId,
      callerName: NomsDonnes.nomPour(callerId.isEmpty ? null : callerId,
          texte('callerName') ?? _trAppel('call_word', "Appel")),
      callerAvatarUrl: texte('callerPhoto'),
      isGroup: data['isGroup'] == true || texte('isGroup') == 'true',
      groupName: texte('groupName'),
      memberCount: 2,
    );
    ecranNatifAffiche = true;
    LockScreenCall.activer();
    traceAppel("appel $callId repris de l'écran natif, avant la connexion");
    notifyListeners();
    return true;
  }

  Future<void> _arreterFlux(MediaStream flux) async {
    for (final t in flux.getTracks()) {
      await t.stop();
    }
    await flux.dispose();
  }
  Map<String, MediaStream> get remoteStreams => _mesh?.remoteStreams ?? {};
  int get connectedPeerCount => _mesh?.connectedCount ?? 0;
  bool get mediaConnected => connectedPeerCount > 0;

  /// FIX: activeRole est inclus pour éviter que isBusy == false
  /// pendant la transition incoming → activeCallId dans acceptIncoming().
  bool get isBusy =>
      activeCallId != null ||
      incoming != null ||
      activeRole != null ||
      enPreparation;

  /*
   * 🔴 L'ÉCRAN D'APPEL S'OUVRE AVANT LA RÉPONSE DU SERVEUR (06/11/2026), comme
   * WhatsApp et comme l'application de référence.
   *
   * Il s'ouvrait APRÈS `createDirect` puis `_calls.start` : deux allers-retours
   * réseau pendant lesquels rien ne bougeait après l'appui sur « Appeler ». Sur
   * un réseau lent, on croyait l'appui perdu et on appuyait de nouveau.
   *
   * [enPreparation] tient l'écran ouvert (`isBusy`) tant que le serveur n'a
   * pas répondu. Raccrocher pendant ce temps ne peut rien terminer côté
   * serveur — l'appel n'existe pas encore : [_preparationAbandonnee] le note,
   * et `startOutgoing` termine l'appel dès sa création, sans le faire sonner.
   */
  bool enPreparation = false;
  bool _preparationAbandonnee = false;

  /// Ouvre l'appel côté écran, avant toute requête. Faux si un appel occupe
  /// déjà l'appareil : l'appelant laisse alors `startOutgoing` refuser.
  bool preparerAppelSortant({
    required String type,
    required String titre,
    String? avatarUrl,
  }) {
    if (isBusy) return false;
    _preparationAbandonnee = false;
    enPreparation = true;
    activeType = type;
    activePeerName = titre;
    activePeerAvatarUrl = avatarUrl;
    activeRole = ActiveCallRole.outgoing;
    isCallInitiator = true;
    lastError = null;
    notifyListeners();
    return true;
  }

  /// La préparation a échoué (conversation ou appel refusés) : l'écran se ferme.
  void annulerPreparation() {
    if (!enPreparation) return;
    enPreparation = false;
    _preparationAbandonnee = false;
    _clear();
  }

  void bindUser(String userId, String displayName) {
    myUserId = userId;
    myDisplayName = displayName;
    // Nettoie les appels bloqués en base de données (l'app a crashé pendant un appel)
    _cleanupStaleCalls();
  }

  /// Nettoie les anciens appels restés en statut RINGING/ONGOING pour cet user.
  /// Évite l'erreur "Vous êtes déjà en appel" (409 BUSY) après un crash.
  Future<void> _cleanupStaleCalls() async {
    if (myUserId == null) return;
    try {
      // Marque tous les appels non terminés de cet user comme ENDED
      final stale = await _calls.history();
      // Pas besoin de cleanup si pas d'appels récents
    } catch (_) {}
  }

  Future<void> startOutgoing(String convId, String type, String title) async {
    // Écran déjà ouvert par `preparerAppelSortant` : c'est NOTRE préparation
    // qui rend l'appareil « occupé », elle ne doit pas se refuser elle-même.
    final occupe = enPreparation
        ? (activeCallId != null || incoming != null)
        : isBusy;
    if (occupe) {
      lastError = _trAppel('call_busy_start', "Termine l'appel en cours avant d'en lancer un autre");
      notifyListeners();
      throw StateError("BUSY");
    }
    lastError = null;
    final started = await _calls.start(convId, type);
    if (_preparationAbandonnee) {
      // Raccroché pendant que le serveur créait l'appel : on le termine aussitôt,
      // avant qu'il ne fasse sonner qui que ce soit.
      _preparationAbandonnee = false;
      unawaited(_calls.end(started.id).catchError((_) {}));
      return;
    }
    enPreparation = false;
    debugPrint(
        "[CallController] Appel créé sur le backend, envoi du signal call_ring...");
    traceAppel("APPEL SORTANT cree ${started.id} — moi=$myUserId");
    _rt.callRing(started.id);
    activeCallId = started.id;
    activeConvId = convId;
    isGroupCall = started.isGroup;
    groupeDesLeDepart = started.isGroup;
    placesMax = started.placesMax ?? (started.isGroup ? null : 3);
    moteurAppel = started.moteur;
    isCallInitiator = true;
    activePeerName = started.isGroup ? (started.groupName ?? title) : title;
    activePeerAvatarUrl = started.isGroup
        ? null
        : (started.callees.isNotEmpty ? started.callees.first.avatarUrl : null);
    activeType = type;
    activeRole = ActiveCallRole.outgoing;
    participantNames.clear();
    joinedParticipantIds.clear();
    invitedParticipantIds.clear();
    _initialMemberIds.clear();
    _inviteParUserId.clear();
    if (myUserId != null) {
      joinedParticipantIds.add(myUserId!);
      _initialMemberIds.add(myUserId!);
    }
    for (final c in started.callees) {
      participantNames[c.userId] = c.pseudo ??
          (c.publicNumber == null ? null : formatAlanyaId(c.publicNumber!)) ??
          _trAppel('grp_member', "Membre");
      if (c.avatarUrl != null) participantAvatars[c.userId] = c.avatarUrl!;
      _initialMemberIds.add(c.userId); // membres appelés dès le départ
    }
    /*
     * 🔴 L'ACCUEIL SE TÉLÉCHARGE PENDANT QUE ÇA SONNE.
     *
     * Trente secondes d'attente qu'on ne peut pas raccourcir, et un fichier
     * qu'il faudra jouer au bout : les faire l'un APRÈS l'autre était du temps
     * perdu, et c'est ce qui laissait la feuille muette le temps d'une requête.
     * Menés ensemble, le fichier est là AVANT qu'on en ait besoin.
     *
     * ⚠️ IL S'ANNULE DÈS QUE L'APPEL ABOUTIT OU QU'ON RACCROCHE — voir `_clear`.
     * Sans cela on paierait les données d'un accueil que personne n'entendra, à
     * chaque appel décroché.
     */
    PrechargementAccueil.instance
        .demarrer(started.id, depot: _repondeurDepot);

    _ringTimeout?.cancel();
    _ringTimeout = Timer(_dureeSonnerie, () async {
      if (activeRole != ActiveCallRole.outgoing || activeCallId == null) {
        return;
      }
      /*
       * 🐛 LE REPONDEUR NE S'OUVRAIT JAMAIS SUR UN SIMPLE « PERSONNE NE
       * DECROCHE » (signale par le user le 21/09/2026).
       *
       * `_proposerRepondeurApresEchec` n'etait appele que depuis la reception
       * d'un `call_state ended`. Or cet evenement-la est ECARTE quand il vient
       * de nous : `fromUserId == myUserId` le traite comme l'echo de notre
       * propre raccrochage et sort aussitot.
       *
       * Et c'est bien NOUS qui raccrochons : le serveur ne balaie les appels
       * restes en sonnerie qu'a la CREATION d'un autre appel, sans rien
       * diffuser. Passe le delai, ce minuteur est donc le seul a agir — et il
       * se contentait de couper.
       *
       * Resultat : repondeur allume, sans absence ni plage, l'appel sonnait
       * puis retombait dans le vide. Le web, lui, demande l'accueil depuis SON
       * propre minuteur de sonnerie ; le mobile ne le faisait pas.
       *
       * ⚠️ RETENUS AVANT `hangUp`, qui les efface : c'est exactement la raison
       * pour laquelle l'autre appelant de cette fonction les capture aussi.
       */
      final id = activeCallId!;
      final nom = activePeerName;
      await hangUp();
      // ⚠️ APRES `hangUp`, jamais avant : la fonction refuse de se poser
      // par-dessus un appel encore actif, et se retirerait d'elle-meme.
      await _proposerRepondeurApresEchec(id, nom);
    });
    // Sonnerie sortante (bip d'attente) tant que le destinataire n'a pas
    // décroché. Arrêtée dans _onPeerJoined / _clear / hangUp.
    //
    // ⚠️ La route audio est posée AVANT la tonalité, et celle-ci la suit :
    // écouteur pour un appel audio, haut-parleur pour la vidéo. Le « bip bip »
    // partait auparavant toujours au haut-parleur, quel que soit l'affichage.
    await _routeAudioInitiale();
    RingtoneService.instance.startOutgoing(hautParleur: isSpeakerOn);
    notifyListeners();
    // Initialise le stream local immédiatement pour que l'appelant soit prêt
    // à envoyer de l'audio/vidéo dès que le destinataire accepte.
    try {
      await _ensureMesh();
    } catch (e) {
      // Permission refusée : annule l'appel proprement
      await RingtoneService.instance.stop();
      await _calls.end(started.id);
      _rt.callState(started.id, "ended",
          userId: myUserId, displayName: myDisplayName);
      _clear();
      rethrow;
    }
    notifyListeners();
  }

  /// Rappelle un client SOUS LE NOM DU CENTRE (demande user 15/08/2026),
  /// depuis l'écran « Clients abandonnés ». Même déroulé que [startOutgoing]
  /// — seule la création de l'appel diffère (`/api/queue/callback` au lieu de
  /// `/api/calls`) : le reste (mesh, sonnerie sortante, minuteur) est
  /// identique, l'agent est ici aussi l'appelant réel.
  Future<void> startCallback(
      String centerAlanyaID, String customerId, String title) async {
    if (isBusy) {
      lastError = _trAppel('call_busy_start', "Termine l'appel en cours avant d'en lancer un autre");
      notifyListeners();
      throw StateError("BUSY");
    }
    lastError = null;
    final started = await _calls.callback(centerAlanyaID, customerId);
    _rt.callRing(started.id);
    activeCallId = started.id;
    activeConvId = started.convId;
    isGroupCall = false;
    groupeDesLeDepart = false;
    placesMax = started.placesMax ?? 3;
    moteurAppel = "mesh";
    isCallInitiator = true;
    activePeerName = title;
    activePeerAvatarUrl =
        started.callees.isNotEmpty ? started.callees.first.avatarUrl : null;
    activeType = "AUDIO";
    activeRole = ActiveCallRole.outgoing;
    participantNames.clear();
    joinedParticipantIds.clear();
    invitedParticipantIds.clear();
    _initialMemberIds.clear();
    _inviteParUserId.clear();
    if (myUserId != null) {
      joinedParticipantIds.add(myUserId!);
      _initialMemberIds.add(myUserId!);
    }
    for (final c in started.callees) {
      participantNames[c.userId] = c.pseudo ??
          (c.publicNumber == null ? null : formatAlanyaId(c.publicNumber!)) ??
          _trAppel('grp_member', "Membre");
      if (c.avatarUrl != null) participantAvatars[c.userId] = c.avatarUrl!;
      _initialMemberIds.add(c.userId);
    }
    /*
     * 🔴 L'ACCUEIL SE TÉLÉCHARGE PENDANT QUE ÇA SONNE.
     *
     * Trente secondes d'attente qu'on ne peut pas raccourcir, et un fichier
     * qu'il faudra jouer au bout : les faire l'un APRÈS l'autre était du temps
     * perdu, et c'est ce qui laissait la feuille muette le temps d'une requête.
     * Menés ensemble, le fichier est là AVANT qu'on en ait besoin.
     *
     * ⚠️ IL S'ANNULE DÈS QUE L'APPEL ABOUTIT OU QU'ON RACCROCHE — voir `_clear`.
     * Sans cela on paierait les données d'un accueil que personne n'entendra, à
     * chaque appel décroché.
     */
    PrechargementAccueil.instance
        .demarrer(started.id, depot: _repondeurDepot);

    _ringTimeout?.cancel();
    _ringTimeout = Timer(_dureeSonnerie, () async {
      if (activeRole != ActiveCallRole.outgoing || activeCallId == null) {
        return;
      }
      /*
       * 🐛 LE REPONDEUR NE S'OUVRAIT JAMAIS SUR UN SIMPLE « PERSONNE NE
       * DECROCHE » (signale par le user le 21/09/2026).
       *
       * `_proposerRepondeurApresEchec` n'etait appele que depuis la reception
       * d'un `call_state ended`. Or cet evenement-la est ECARTE quand il vient
       * de nous : `fromUserId == myUserId` le traite comme l'echo de notre
       * propre raccrochage et sort aussitot.
       *
       * Et c'est bien NOUS qui raccrochons : le serveur ne balaie les appels
       * restes en sonnerie qu'a la CREATION d'un autre appel, sans rien
       * diffuser. Passe le delai, ce minuteur est donc le seul a agir — et il
       * se contentait de couper.
       *
       * Resultat : repondeur allume, sans absence ni plage, l'appel sonnait
       * puis retombait dans le vide. Le web, lui, demande l'accueil depuis SON
       * propre minuteur de sonnerie ; le mobile ne le faisait pas.
       *
       * ⚠️ RETENUS AVANT `hangUp`, qui les efface : c'est exactement la raison
       * pour laquelle l'autre appelant de cette fonction les capture aussi.
       */
      final id = activeCallId!;
      final nom = activePeerName;
      await hangUp();
      // ⚠️ APRES `hangUp`, jamais avant : la fonction refuse de se poser
      // par-dessus un appel encore actif, et se retirerait d'elle-meme.
      await _proposerRepondeurApresEchec(id, nom);
    });
    // Même règle que sur un départ ordinaire : la route d'abord, la tonalité
    // ensuite, et elle la suit.
    await _routeAudioInitiale();
    RingtoneService.instance.startOutgoing(hautParleur: isSpeakerOn);
    notifyListeners();
    try {
      await _ensureMesh();
    } catch (e) {
      await RingtoneService.instance.stop();
      await _calls.end(started.id);
      _rt.callState(started.id, "ended",
          userId: myUserId, displayName: myDisplayName);
      _clear();
      rethrow;
    }
    notifyListeners();
  }

  /// Envoie une touche au standard.
  ///
  /// Le clavier se verrouille jusqu'à la réponse du serveur : sur un réseau
  /// lent, l'utilisateur insiste, et deux appuis lanceraient deux sonneries
  /// d'agent pour une seule intention. Le serveur tient la même garde de son
  /// côté — celle-ci n'est que le confort qui évite d'en arriver là.
  ///
  /// On envoie même une touche marquée indisponible : c'est le serveur qui dit
  /// pourquoi, et son message est plus juste que tout ce qu'on pourrait deviner
  /// ici.
  Future<void> envoyerToucheIvr(int digit) async {
    final session = ivr;
    if (session == null) return;
    /*
     * ⚠️ UN CENTRE VOCAL ACCEPTE UNE TOUCHE PENDANT LA LECTURE, demande du user
     * du 18/08/2026 : on passe d'un son à l'autre sans repasser par l'accueil.
     * Un centre d'appels, lui, n'accepte rien pendant qu'un agent sonne — la
     * touche relancerait une seconde mise en relation.
     */
    final peutTaper = session.etape == IvrEtape.menu ||
        (session.vocal && session.etape == IvrEtape.lecture);
    if (!peutTaper) return;
    if (session.envoiEnCours) return;
    session.envoiEnCours = true;
    session.message = null;
    notifyListeners();
    /*
     * ⚠️ ON NE COUPE RIEN SUR UN CENTRE VOCAL, et c'est ce qui rend le refus
     * indolore. Si la touche est acceptée, `ivr_play` déclenche
     * `playIvrPrompt`, qui remplace lui-même ce qui jouait (son compteur de
     * génération l'y oblige) : aucune superposition possible. Si elle est
     * refusée, l'accueil ou le son en cours n'a jamais été interrompu — alors
     * que couper d'abord aurait laissé un silence définitif derrière un simple
     * appui à côté.
     *
     * Sur un centre d'appels le geste reste nécessaire : l'invite tournerait
     * sinon sous la musique d'attente, deux sons superposés.
     */
    if (!session.vocal) await RingtoneService.instance.stopIvr();
    _rt.ivrDtmf(session.callId, digit);
  }

  /// « Retour à l'accueil » d'un centre vocal.
  ///
  /// Ne change RIEN localement : le serveur répond par un `ivr_menu` complet,
  /// qui rebâtit la session et relance l'invite. Anticiper l'état ici ferait
  /// diverger les deux si le message se perdait — et laisserait surtout un
  /// écran sans son, l'invite n'étant relancée que par la réponse.
  /// Retour au menu d'accueil d'un centre vocal.
  ///
  /// 🔴 **`enregistrement` DOIT ÊTRE ACCEPTÉ ICI AUSSI.** La garde ne laissait
  /// passer que `lecture` : après une plainte envoyée, l'étape vaut
  /// `enregistrement`, la fonction sortait sans rien émettre, le serveur ne
  /// renvoyait jamais le menu — et le panneau tournait indéfiniment sur
  /// « Envoi… ». Le bouton « Accueil » était inerte pour la même raison.
  ///
  /// ⚠️ **J'AVAIS CORRIGÉ LA MÊME GARDE CÔTÉ SERVEUR** (`handleIvrBack`) et
  /// laissé celle-ci. Une règle partagée entre deux bouts se corrige des DEUX
  /// côtés — c'est la troisième fois que ce projet paie cet oubli.
  Future<void> retourAccueilIvr() async {
    final session = ivr;
    if (session == null || !session.vocal) return;
    if (session.etape != IvrEtape.lecture &&
        session.etape != IvrEtape.enregistrement) {
      return;
    }
    _rt.ivrBack(session.callId);
  }

  /// « Désactiver la vidéo » pressé sur l'écran d'appel NATIF (20/11/2026) :
  /// l'appel commence caméra coupée, comme depuis l'écran Flutter.
  Future<void> _appliquerChoixCameraNatif(String callId) async {
    final choix = await CallUiNative.choixCamera(callId);
    if (choix.coupee) {
      cameraEntranteActive = false;
      traceAppel("appel $callId décroché caméra coupée (écran natif)");
    }
  }

  Future<void> acceptIncoming() async {
    final inc = incoming;
    if (inc == null || myUserId == null) return;
    await _appliquerChoixCameraNatif(inc.callId);

    // ⚠️ MÊME GARDE QUE `acceptById`, et pour la même raison. Ces deux méthodes
    // acceptent le même appel par des chemins différents — l'interface pour
    // celle-ci, l'écran natif pour l'autre — et peuvent partir presque en même
    // temps au démarrage. Le garde n'existait que dans `acceptById` : ce chemin
    // -ci restait donc exposé au 409 ALREADY_JOINED qui détruisait un appel
    // pourtant établi.
    if (activeCallId == inc.callId) return;
    if (_acceptationEnCours == inc.callId) return;
    _acceptationEnCours = inc.callId;

    // Coupe la sonnerie entrante dès qu'on accepte.
    await RingtoneService.instance.stop();
    PushService.instance.cancelIncomingCall(inc.callId); // retire la notif
    // Fait passer l'écran natif de « appel entrant » à « appel en cours ».
    // Sans cela il garde ses boutons Répondre / Refuser pendant toute la
    // communication et ne réagit plus à rien.
    CallUiNative.marquerConnecte(inc.callId);

    final AcceptCallResult result;
    try {
      result = await _calls.accept(inc.callId);
    } on ApiException catch (e) {
      _acceptationEnCours = null;
      // Déjà accepté par l'autre chemin : la communication EST établie. On
      // aligne l'état local et on laisse la suite se faire — surtout pas de
      // `_clear()`, qui couperait un appel en cours.
      if (e.code == "ALREADY_JOINED") {
        isGroupCall = inc.isGroup;
        groupeDesLeDepart = inc.isGroup;
        moteurAppel = inc.moteur;
        activeCallId = inc.callId;
        activeConvId = inc.convId;
        activePeerName = inc.displayTitle;
        activeIvrFromId = inc.ivrFromId;
        activeIvrFromName = inc.ivrFrom;
        activeType = inc.callType;
        activeRole = ActiveCallRole.ongoing;
        incoming = null;
        notifyListeners();
        await _ensureMesh();
        notifyListeners();
        return;
      }
      // Vraie fin : appelant qui a renoncé, délai expiré, appel déjà clos.
      lastError = _trAppel('call_no_longer_available', "Cet appel n'est plus disponible");
      _clear();
      notifyListeners();
      return;
    } catch (_) {
      // Réseau coupé pendant la requête. Sans ce filet, l'exception remontait
      // et laissait l'état à mi-chemin : sonnerie coupée, notification retirée,
      // mais ni appel actif ni appel entrant — plus aucun moyen d'en sortir.
      _acceptationEnCours = null;
      lastError = _trAppel('call_join_failed', "Impossible de rejoindre l'appel");
      _clear();
      notifyListeners();
      return;
    }
    _acceptationEnCours = null;
    isGroupCall = result.isGroup || inc.isGroup;
    groupeDesLeDepart = isGroupCall;
    // D'après la CONVERSATION (`result`), pas d'après la sonnerie : un invité
    // reçoit toujours `isGroup: true`, même dans un appel en tête-à-tête.
    placesMax = result.placesMax ?? (result.isGroup ? null : 3);
    moteurAppel = result.moteur ?? inc.moteur;
    isCallInitiator = false;
    activeCallId = inc.callId; // activeCallId défini AVANT incoming = null
    activeConvId = inc.convId;
    activePeerName = inc.displayTitle;
    activeIvrFromId = inc.ivrFromId;
    activeIvrFromName = inc.ivrFrom;
    activePeerAvatarUrl = inc.isGroup ? null : inc.callerAvatarUrl;
    if (inc.callerAvatarUrl != null) {
      participantAvatars[inc.callerId] = inc.callerAvatarUrl!;
    }
    // Sécurité : le nom de l'appelant doit survivre après la nullification de incoming
    // (écran ActiveCallScreen lisait incoming?.displayTitle ?? "Appel" et retombait sur "Appel")
    participantNames[inc.callerId] = inc.callerName;
    _initialMemberIds.clear();
    _initialMemberIds.add(myUserId!);
    _initialMemberIds.add(inc.callerId);
    _inviteParUserId.clear();
    joinedParticipantIds.add(inc.callerId);

    activeType = inc.callType;
    activeRole = ActiveCallRole.ongoing;
    incoming = null; // incoming mis à null APRÈS

    _rt.callState(
      inc.callId,
      "joined",
      userId: myUserId,
      displayName: myDisplayName,
    );

    for (final p in result.activeParticipants) {
      participantNames[p.userId] = p.displayName;
      joinedParticipantIds.add(p.userId);
      _initialMemberIds.add(p.userId); // membres déjà présents à l'acceptation
    }
    joinedParticipantIds.add(myUserId!);
    notifyListeners();

    await _ensureMesh();
    traceAppel(
        "acceptIncoming — moi=$myUserId, participants actifs renvoyes par /accept : "
        "${result.activeParticipants.map((p) => p.userId).toList()}, mesh=${_mesh != null ? "pret" : "ABSENT"}");
    _prevoirEnregistrement(inc.callId, result);
    for (final p in result.activeParticipants) {
      if (p.userId != myUserId) {
        // J'ARRIVE dans l'appel : ceux qui y sont déjà m'enverront leur offre.
        await _mesh?.connectToPeer(p.userId, asOfferer: false);
      }
    }
    // La mesh existe enfin : rejouer l'offre arrivée pendant sa construction.
    await _viderTamponSignaux(inc.callId);
    _armerMinuteurConnexion();
    // ⚠️ APRÈS que `activeType` a pris le type de l'appel entrant : c'est lui
    // qui décide de la sortie. Sans cet appel, un appel vidéo REÇU sortait par
    // l'écouteur comme un appel audio.
    await _routeAudioInitiale();
    notifyListeners();
  }

  /// Accepte un appel dont on ne connaît QUE l'identifiant.
  ///
  /// C'est le cas quand l'utilisateur décroche depuis l'écran natif ou la
  /// notification alors que l'application était fermée : décrocher la démarre,
  /// et à cet instant `incoming` est vide — la trame WebSocket n'est pas encore
  /// arrivée. [acceptIncoming] sortirait donc sans rien faire.
  ///
  /// Attendre cette trame était l'ancienne approche, et elle est fragile : si
  /// elle tarde ou ne vient pas, l'application s'ouvre sur l'accueil et l'appel
  /// semble perdu. Ici le serveur est appelé directement, avec le seul
  /// identifiant. Les informations d'affichage manquantes — nom, avatar —
  /// viennent de ce que le serveur renvoie, et la trame WebSocket, si elle
  /// arrive ensuite, ne fait que confirmer un état déjà établi.
  /// Acceptation en cours, pour empêcher deux tentatives simultanées.
  ///
  /// ⚠️ DEUX CHEMINS acceptent le même appel au démarrage : la reprise qui lit
  /// les appels natifs actifs, et l'événement du paquet. Les deux partent
  /// presque en même temps, si bien que le garde `activeCallId == callId` ne
  /// suffit pas — aucun des deux n'a encore eu le temps de le renseigner.
  String? _acceptationEnCours;

  Future<bool> acceptById(String callId, {String? nomAffiche}) async {
    if (myUserId == null) return false;
    await _appliquerChoixCameraNatif(callId);
    // Un appel déjà en cours signifie que la trame est arrivée entre-temps et
    // que le chemin normal a fait le travail : ne rien refaire.
    if (activeCallId == callId) return true;
    if (_acceptationEnCours == callId) return true;
    _acceptationEnCours = callId;

    await RingtoneService.instance.stop();
    PushService.instance.cancelIncomingCall(callId);

    try {
      final result = await _calls.accept(callId);
      isGroupCall = result.isGroup;
      groupeDesLeDepart = result.isGroup;
      placesMax = result.placesMax ?? (result.isGroup ? null : 3);
      moteurAppel = result.moteur ?? "mesh";
      isCallInitiator = false;
      activeCallId = callId;
      activePeerName =
          result.groupName ?? nomAffiche ?? activePeerName ?? _trAppel('call_word', "Appel");
      activeRole = ActiveCallRole.ongoing;

      /*
       * 🔴 SANS CETTE LIGNE, QUI REJOINT UN APPEL VIDÉO Y ENTRE EN AUDIO.
       *
       * Ce chemin-ci n'a JAMAIS vu la trame `incoming_call` : il sert quand
       * l'application était fermée et qu'on décroche depuis l'écran natif. Il
       * ne reçoit qu'un identifiant d'appel. `activeType` restait donc sur sa
       * valeur de naissance — « AUDIO » —, et `_ensureMesh` ouvrait le micro
       * seul, sans jamais demander la caméra.
       *
       * C'est le cas ORDINAIRE d'un invité : on l'ajoute à un appel en cours
       * pendant qu'il fait autre chose, son application n'est donc pas au
       * premier plan.
       *
       * ⚠️ L'ORDRE COMPTE : `_ensureMesh()` plus bas lit `activeType` pour
       * décider s'il demande la caméra, et il ne repasse pas — un mesh déjà
       * créé le fait sortir aussitôt. Poser le type APRÈS n'aurait rien changé.
       */
      activeType = result.type ??
          // Serveur antérieur au champ : l'écran natif, lui, savait. C'est ce
          // même drapeau qui lui a fait afficher « appel vidéo ».
          (await _typeSelonEcranNatif() ?? activeType);

      incoming = null;
      // Même raison que dans `acceptIncoming` : sans ce signal, l'écran natif
      // reste sur « appel entrant » pendant toute la communication.
      CallUiNative.marquerConnecte(callId);

      _initialMemberIds
        ..clear()
        ..add(myUserId!);
      joinedParticipantIds
        ..clear()
        ..add(myUserId!);
      for (final p in result.activeParticipants) {
        participantNames[p.userId] = p.displayName;
        // La photo ne pouvait venir que de l'événement WebSocket d'appel
        // entrant — jamais reçu quand on décroche application fermée. L'écran
        // restait donc sans avatar dans ce cas précis, alors qu'il en affiche
        // un quand l'application était ouverte. `/accept` la fournit désormais.
        final avatar = p.avatarUrl;
        if (avatar != null && avatar.isNotEmpty) {
          participantAvatars[p.userId] = avatar;
        }
        joinedParticipantIds.add(p.userId);
        _initialMemberIds.add(p.userId);
        // Sans correspondant nommé, l'écran afficherait « Appel » : le premier
        // participant actif qui n'est pas moi est l'interlocuteur.
        if (p.userId != myUserId && !result.isGroup) {
          if (nomAffiche == null) activePeerName = p.displayName;
          // L'avatar principal suit le correspondant, que son nom vienne du
          // serveur ou de l'écran natif.
          if (avatar != null && avatar.isNotEmpty) activePeerAvatarUrl = avatar;
        }
      }

      _rt.callState(callId, "joined",
          userId: myUserId, displayName: myDisplayName);
      notifyListeners();

      await _ensureMesh();
      traceAppel(
          "acceptById — moi=$myUserId, participants actifs renvoyes par /accept : "
          "${result.activeParticipants.map((p) => p.userId).toList()}, mesh=${_mesh != null ? "pret" : "ABSENT"}");
      _prevoirEnregistrement(callId, result);
      for (final p in result.activeParticipants) {
        // Même règle que dans `acceptIncoming` : j'arrive, je ne suis pas
        // l'offreur — ceux déjà présents m'offriront.
        if (p.userId != myUserId) {
          await _mesh?.connectToPeer(p.userId, asOfferer: false);
        }
      }
      // Même raison que dans `acceptIncoming` : l'offre de l'appelant est déjà
      // arrivée, et elle attend dans le tampon.
      await _viderTamponSignaux(callId);
      _armerMinuteurConnexion();
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      // ⚠️ ALREADY_JOINED N'EST PAS UN ÉCHEC. Il signifie que l'autre chemin a
      // déjà accepté cet appel — la communication est donc ÉTABLIE. La version
      // précédente traitait tout 409 comme une perte et appelait `_clear()`,
      // ce qui détruisait un appel en cours : l'audio passait, le minuteur
      // tournait dans la notification, et l'application annonçait pourtant
      // « Cet appel n'est plus disponible » sans ouvrir l'écran.
      if (e.code == "ALREADY_JOINED") {
        activeCallId = callId;
        activeRole = ActiveCallRole.ongoing;
        // ⚠️ Ce chemin ne renseignait AUCUN nom, et c'est ce qui affichait
        // « Contact » à la place du correspondant. La cascade de l'écran
        // d'appel — `participantNames`, puis `activePeerName`, puis
        // `incoming.displayTitle` — ne trouvait rien et retombait sur son
        // dernier repli.
        //
        // Le nom est pourtant disponible : l'écran d'appel natif nous l'a
        // passé dans `nomAffiche`. On le retient donc AVANT d'effacer
        // `incoming`, dont le titre sert de second recours.
        activePeerName = nomAffiche ?? incoming?.displayTitle ?? activePeerName;
        activePeerAvatarUrl ??= incoming?.callerAvatarUrl;
        incoming = null;
        CallUiNative.marquerConnecte(callId);
        notifyListeners();
        return true;
      }
      // Les autres 409 sont de vraies fins : appelant qui a renoncé pendant le
      // démarrage, délai expiré, appel déjà clos.
      lastError = _trAppel('call_no_longer_available', "Cet appel n'est plus disponible");
      _clear(idAppel: callId);
      notifyListeners();
      return false;
    } catch (_) {
      lastError = _trAppel('call_no_longer_available', "Cet appel n'est plus disponible");
      _clear(idAppel: callId);
      notifyListeners();
      return false;
    } finally {
      _acceptationEnCours = null;
    }
  }

  /// Un essai d'envoi de refus, pour [RefusEnAttente] : vrai dès que le
  /// serveur a tranché, faux (ou exception) quand il faudra réessayer.
  Future<bool> _envoyerRefus(String callId) async {
    try {
      await _calls.reject(callId);
      return RefusEnAttente.envoye;
    } on ApiException catch (e) {
      return e.statusCode >= 500 ? RefusEnAttente.aRefaire : RefusEnAttente.envoye;
    }
  }

  /// Garde le refus de [callId] et le renvoie tant que l'appel peut sonner.
  Future<void> refuserPlusTard(String callId) =>
      RefusEnAttente.refuser(callId, _envoyerRefus);

  /// Renvoie les refus restés en attente — dans cet isolate ou dans celui du
  /// push, application fermée.
  Future<void> rejouerRefusEnAttente() => RefusEnAttente.rejouer(_envoyerRefus);

  /// [transmettre] faux : le refus est DÉJÀ parti — pris sur l'écran ou la
  /// notification natifs, qui l'envoient eux-mêmes (`RefusNatif.kt`). Seul
  /// l'état local est nettoyé : un refus n'est jamais envoyé deux fois.
  Future<void> rejectIncoming({bool transmettre = true}) async {
    final inc = incoming;
    if (inc == null) return;
    // Coupe la sonnerie entrante dès qu'on rejette.
    await RingtoneService.instance.stop();
    if (!transmettre) {
      _rt.callState(
        inc.callId,
        inc.isGroup ? "declined" : "rejected",
        userId: myUserId,
        displayName: myDisplayName,
      );
      _signalBuffer.remove(inc.callId);
      _clear();
      notifyListeners();
      return;
    }

    // ⚠️ L'ÉCHEC NE DOIT PAS INTERROMPRE LA SORTIE. Sans ce try/catch, une
    // coupure réseau ou un appel déjà expiré faisait remonter l'exception AVANT
    // la remise à zéro : la sonnerie était coupée, la notification retirée,
    // mais `incoming` restait posé — l'appel semblait figé, sans moyen d'en
    // sortir. Refuser est une décision de l'utilisateur : elle s'applique
    // localement même si le serveur ne répond pas.
    try {
      await _calls.reject(inc.callId);
    } catch (e) {
      DebugOverlay.log("CC ❌ refus non transmis : $e");
      // Pas de réseau, ou serveur en panne : le refus est gardé et renvoyé
      // (06/11/2026). Une réponse 4xx, elle, est définitive (appel déjà clos).
      if (e is! ApiException || e.statusCode >= 500) {
        unawaited(refuserPlusTard(inc.callId));
      }
    }
    _rt.callState(
      inc.callId,
      inc.isGroup ? "declined" : "rejected",
      userId: myUserId,
      displayName: myDisplayName,
    );
    _signalBuffer.remove(inc.callId);
    // `_clear()` plutôt qu'un `incoming = null` isolé : c'est LE point de sortie
    // commun à toutes les fins d'appel. Il coupe la sonnerie, retire la
    // notification, ferme l'écran natif, rend la main au verrouillage et arrête
    // le service de premier plan. En s'en passant, ce chemin laissait
    // l'application accessible écran verrouillé et l'écran natif affiché après
    // un refus.
    _clear();
    notifyListeners();
  }

  Future<void> hangUp() async {
    if (enPreparation && activeCallId == null) {
      // L'appel n'existe pas encore côté serveur : voir [enPreparation].
      _preparationAbandonnee = true;
      enPreparation = false;
      _clear();
      return;
    }
    final id = activeCallId ?? incoming?.callId;
    // Coupe TOUTE sonnerie (sortante ou entrante) : on raccroche.
    await RingtoneService.instance.stop();
    // Neutralise immédiatement pour bloquer les échos entrants pendant le nettoyage
    final wasGroup = isGroupCall;
    final wasInitiator = isCallInitiator;
    final wasRole = activeRole;
    activeCallId =
        null; // bloque _onEvent de traiter des états pendant le nettoyage
    try {
      if (id != null) {
        if (wasGroup && !wasInitiator && wasRole == ActiveCallRole.ongoing) {
          await _calls.leave(id);
          _rt.callState(id, "left",
              userId: myUserId, displayName: myDisplayName);
        } else {
          await _calls.end(id);
          _rt.callState(id, "ended",
              userId: myUserId, displayName: myDisplayName);
        }
      }
    } catch (_) {
    } finally {
      await _stopMesh();
      // `id` explicitement : `activeCallId` vient d'être neutralisé ci-dessus.
      _clear(idAppel: id);
    }
  }

  /// Un autre appareil connecté au **même compte** a pris la main sur cet appel
  /// (décroché ou refusé). Le serveur nous relaie son `call_state`, portant
  /// notre propre identifiant — d'où la confusion possible avec l'écho de nos
  /// propres actions.
  ///
  /// Deux garde-fous distinguent les deux cas : l'appel doit être en cours de
  /// sonnerie chez nous (`incoming`), et ne pas être celui que nous venons
  /// nous-mêmes d'accepter (`activeCallId`).
  ///
  /// On se contente de nettoyer localement : **rien n'est envoyé au serveur**,
  /// sans quoi on raccrocherait l'appel que l'autre appareil vient de prendre.
  bool _takenByAnotherDevice(String callId) {
    if (incoming == null || incoming!.callId != callId) return false;
    if (callId == activeCallId) return false; // c'est nous qui avons agi
    _clear(); // coupe la sonnerie, retire la notification, notifie l'UI
    return true;
  }

  /// [idAppel] : identifiant à refermer, quand l'appelant l'a déjà neutralisé.
  ///
  /// ⚠️ `hangUp` met `activeCallId` à `null` AVANT d'appeler ce nettoyage, pour
  /// bloquer les échos entrants. `incoming` étant lui aussi nul sur un appel
  /// décroché, il ne restait ici plus aucun identifiant : l'écran natif n'était
  /// jamais refermé. La notification d'appel survivait donc au raccrochage,
  /// minuteur compris, et le paquet gardait l'appel dans ses « appels actifs ».
  /// La reprise au démarrage y retrouvait alors un appel fantôme et tentait de
  /// l'accepter — d'où « Cet appel n'est plus disponible » à l'appel suivant.
  // ── « Cet appel est enregistré » (12/12/2026, demande du user) ──────────
  //
  // L'enregistrement est ANNONCÉ AUX DEUX PERSONNES, par un message vocal et
  // une mention à l'écran, AVANT de commencer :
  //   1. le serveur dit à l'agent que cet appel est à enregistrer (`/accept`) ;
  //   2. une fois la conversation établie, l'agent demande l'annonce ;
  //   3. l'application de l'autre personne affiche la mention, joue le message,
  //      puis confirme (`recu`) ;
  //   4. à la confirmation — et seulement là — l'agent voit et entend la même
  //      chose, et l'enregistrement commence.
  // Une application d'avant ne confirme jamais : l'appel n'est pas enregistré.

  /// L'appel à enregistrer et l'entreprise destinataire, posés au décrochage.
  ({String callId, int companyId})? _enregistrementPrevu;

  /// L'appel dont l'annonce est affichée ici (agent ou correspondant).
  String? _appelAnnonce;
  bool _annonceEnLecture = false;

  /// MON enregistrement a commencé. Distinct de [appelEnregistre] : pendant un
  /// transfert entre deux agents enregistrés, la mention peut venir de l'autre.
  bool _enregistrementLance = false;
  Timer? _relanceAnnonce;
  int _annoncesEnvoyees = 0;

  /// Faut-il afficher « Cet appel est enregistré » ?
  bool get appelEnregistre =>
      _appelAnnonce != null && _appelAnnonce == activeCallId;

  void _prevoirEnregistrement(String callId, AcceptCallResult result) {
    if (!result.enregistrementAAnnoncer) return;
    // Sans entreprise de destination, le dépôt ne pourra JAMAIS aboutir (le
    // serveur l'exige) : ne rien enregistrer plutôt que produire des fichiers
    // qu'on ne saurait où déposer. Cas réel : un centre `enregistrement = true`
    // dont l'`idCompany` est nul.
    final entreprise = result.enregistrementCompanyId;
    if (entreprise == null) {
      traceAppel("enregistrement REFUSÉ (entreprise absente)");
      return;
    }
    // iPhone : pas d'enregistreur. Annoncer ce qui n'aura pas lieu serait faux.
    if (!Platform.isAndroid) return;
    _enregistrementPrevu = (callId: callId, companyId: entreprise);
  }

  /// Demande l'annonce, et la redemande toutes les 4 s tant que l'autre
  /// application n'a pas confirmé — cinq fois au plus.
  ///
  /// [arrivee] : quelqu'un vient d'entrer dans l'appel ; il doit être prévenu
  /// lui aussi, même si l'enregistrement a déjà commencé.
  void _demanderAnnonce({bool arrivee = false}) {
    final prevu = _enregistrementPrevu;
    if (prevu == null || prevu.callId != activeCallId || !mediaConnected) return;
    if (arrivee && _enregistrementLance) {
      _rt.callRecording(prevu.callId, "annonce");
      return;
    }
    if (_enregistrementLance || (_relanceAnnonce != null && !arrivee)) return;
    _relanceAnnonce?.cancel();
    _annoncesEnvoyees = 1;
    _rt.callRecording(prevu.callId, "annonce");
    _relanceAnnonce = Timer.periodic(const Duration(seconds: 4), (t) {
      if (_annoncesEnvoyees >= 5 || activeCallId != prevu.callId) {
        t.cancel();
        if (!_enregistrementLance) {
          traceAppel("enregistrement ABANDONNÉ (annonce non confirmée)");
        }
        return;
      }
      _annoncesEnvoyees++;
      _rt.callRecording(prevu.callId, "annonce");
    });
  }

  Future<bool> _direAnnonce() {
    final langue = PushService.navigatorKey.currentContext == null
        ? 'fr'
        : _trAppel('call_recorded_voice', 'fr');
    return RingtoneService.instance
        .playAnnonceEnregistrement(langue, hautParleur: isSpeakerOn);
  }

  /// La trame `call_recording` du serveur.
  Future<void> _surAnnonceEnregistrement(String callId, String action) async {
    if (callId != activeCallId) return; // un autre de mes appareils est en ligne
    if (action == "annonce") {
      if (_annonceEnLecture) return;
      // Déjà prévenu pour cet appel (transfert, nouvelle demande) : on confirme
      // sans rejouer le message.
      if (_appelAnnonce != callId) {
        _appelAnnonce = callId;
        notifyListeners();
        _annonceEnLecture = true;
        final joue = await _direAnnonce();
        _annonceEnLecture = false;
        if (activeCallId != callId) return;
        if (!joue) {
          // Le message n'a pas été entendu : on ne confirme pas. La prochaine
          // demande de l'agent le rejouera.
          _appelAnnonce = null;
          notifyListeners();
          return;
        }
      }
      _rt.callRecording(callId, "recu");
    } else if (action == "recu") {
      final prevu = _enregistrementPrevu;
      if (prevu == null || prevu.callId != callId || _enregistrementLance) return;
      _enregistrementLance = true;
      _relanceAnnonce?.cancel();
      _relanceAnnonce = null;
      if (_appelAnnonce != callId) {
        _appelAnnonce = callId;
        notifyListeners();
        unawaited(_direAnnonce());
      }
      _demarrerEnregistrement(callId, prevu.companyId);
    } else if (action == "fin") {
      if (_appelAnnonce != callId || _enregistrementLance) return;
      _appelAnnonce = null;
      notifyListeners();
    }
  }

  /// L'enregistrement n'a pas pu commencer : la mention ne doit pas rester,
  /// ni ici ni chez l'autre personne.
  void _renoncerEnregistrement(String callId, String raison) {
    traceAppel("enregistrement REFUSÉ ($raison)");
    _companyEnregistrement = null;
    _enregistrementPrevu = null;
    _enregistrementLance = false;
    _rt.callRecording(callId, "fin");
    if (_appelAnnonce == callId) {
      _appelAnnonce = null;
      notifyListeners();
    }
  }

  /// Démarre l'enregistrement. Appelée UNIQUEMENT quand l'autre personne a
  /// confirmé avoir reçu l'annonce.
  ///
  /// Non attendu : l'appel ne doit pas attendre le micro.
  void _demarrerEnregistrement(String callId, int entreprise) {
    // La voix de l'agent, c'est la piste audio locale. Sans elle, rien à
    // enregistrer — le natif refuserait de toute façon.
    final pistesLocales =
        _mesh?.localStream?.getAudioTracks() ?? const <MediaStreamTrack>[];
    if (pistesLocales.isEmpty) {
      _renoncerEnregistrement(callId, "aucune piste audio locale");
      return;
    }
    final localTrackId = pistesLocales.first.id;
    if (localTrackId == null || localTrackId.isEmpty) {
      _renoncerEnregistrement(callId, "piste audio sans identifiant");
      return;
    }
    _companyEnregistrement = entreprise;
    unawaited(EnregistreurAppel.instance.demarrer(callId, localTrackId).then((ok) {
      if (!ok) {
        // Refus du natif : on oublie l'entreprise, sinon `_clore` croirait
        // avoir des pistes à déposer et chercherait des fichiers absents.
        _renoncerEnregistrement(callId, "le téléphone n'a pas pu enregistrer");
        return;
      } else {
        // La voix du correspondant n'existe peut-être pas encore (négociation
        // en cours) ; on tente tout de suite, `_onMeshUpdated` retentera dès
        // que le flux distant apparaît.
        _brancherVoixDistanteSiPossible();
      }
      traceAppel("enregistrement démarré");
    }));
  }

  /// Branche la voix du correspondant sur l'enregistrement en cours, si sa
  /// piste distante est déjà là. Idempotent (la façade native garde l'état) :
  /// on peut l'appeler à chaque mise à jour du mesh sans risque de doublon.
  void _brancherVoixDistanteSiPossible() {
    if (!EnregistreurAppel.instance.enCours) return;
    for (final flux in (_mesh?.remoteStreams ?? const {}).values) {
      final audios = flux.getAudioTracks();
      if (audios.isEmpty) continue;
      final id = audios.first.id;
      if (id == null || id.isEmpty) continue;
      unawaited(EnregistreurAppel.instance.attacherDistant(id));
      return;
    }
  }

  /// L'entreprise qui recevra l'enregistrement de l'appel en cours, ou nulle.
  ///
  /// Retenue au décrochage : à la fin de l'appel, `activeCallId` est déjà
  /// neutralisé et le serveur ne nous redemandera rien.
  int? _companyEnregistrement;

  /// Arrête l'enregistrement et dépose les deux pistes, s'il y en a un.
  ///
  /// ⚠️ **N'ATTEND RIEN ET NE LÈVE RIEN.** L'appel est terminé : ni l'écran ni
  /// l'utilisateur n'attendent cette opération, et un échec de téléversement ne
  /// doit surtout pas remonter dans un chemin de fin d'appel.
  void _cloreEnregistrement(String? callId) {
    final entreprise = _companyEnregistrement;
    _companyEnregistrement = null;
    if (!EnregistreurAppel.instance.enCours) return;
    unawaited(() async {
      try {
        final fichiers = await EnregistreurAppel.instance.arreter();
        if (fichiers == null || entreprise == null) return;
        // On INSCRIT en file plutôt que de déposer directement : ce qui échoue
        // ici (réseau coupé au raccrochage) sera repris plus tard, et les
        // fichiers restent sur disque jusqu'à confirmation du serveur.
        await _enregistrements.enfiler(
          callId: callId,
          companyId: entreprise,
          cheminAgent: fichiers.agent,
          cheminClient: fichiers.client,
          dureeMs: fichiers.dureeMs,
        );
      } catch (e) {
        debugPrint("[CallController] mise en file de l'enregistrement : $e");
      }
    }());
  }

  void _clear({String? idAppel}) {
    enPreparation = false;
    _sonnerieInternePour = null;
    _paroleSuivie = false;
    _parole.arreter();
    sortieAudio = null;
    passageVideoPar = null;
    /*
     * ⚠️ LE PRÉCHARGEMENT S'ARRÊTE ICI, et c'est sans danger pour la feuille :
     * `attendre` lui a déjà transféré le fichier, qui ne dépend plus de ce
     * téléchargement. Ce qu'on annule, c'est un accueil que plus personne
     * n'entendra — on décroche, on raccroche — et qu'on paierait pour rien sur
     * un forfait mobile.
     */
    PrechargementAccueil.instance.annuler();
    // L'appel refusé ou annulé coupe l'aperçu : la caméra ne reste pas allumée.
    final apercu = _apercuEntrant;
    _apercuEntrant = null;
    if (apercu != null) unawaited(_arreterFlux(apercu));
    cameraEntranteActive = true;
    _ringTimeout?.cancel();
    _ringTimeout = null;
    _finIvr?.cancel();
    _finIvr = null;
    // Le standard meurt avec l'appel. `_clear` étant le point de passage de
    // TOUTES les fins d'appel, c'est le seul endroit où l'oubli est impossible.
    ivr = null;
    // L'enregistrement s'arrête ICI pour la MÊME raison : raccroché, refusé,
    // expiré, terminé d'en face — tout passe par `_clear`. Le poser dans
    // `hangUp` aurait laissé le micro tourner sur toutes les autres sorties.
    //
    // Volontairement NON attendu : `_clear` est synchrone et appelé depuis des
    // chemins qui ne peuvent pas l'attendre. Le téléversement se poursuit tout
    // seul, l'appel est déjà fini.
    _cloreEnregistrement(idAppel ?? activeCallId);
    // La mention aussi : le serveur la retire de lui-même chez l'autre.
    _relanceAnnonce?.cancel();
    _relanceAnnonce = null;
    _enregistrementPrevu = null;
    _enregistrementLance = false;
    _appelAnnonce = null;
    RingtoneService.instance.stopIvr();
    _annulerMinuteurConnexion();
    // Filet de sécurité : coupe toute sonnerie encore en cours.
    // (Doublon sûr des stop() éparpillés — mieux vaut couper 2 fois que 0.)
    RingtoneService.instance.stop();
    final idAFermer = idAppel ?? activeCallId ?? incoming?.callId;
    PushService.instance.cancelIncomingCall(idAFermer); // retire la notif
    // Referme aussi l'ÉCRAN D'APPEL NATIF. Sans cela il continuerait de sonner
    // par-dessus le verrouillage alors que l'appelant a déjà raccroché : le
    // paquet ne sait pas que l'appel est terminé, personne ne le lui a dit.
    if (idAFermer != null) CallUiNative.masquer(idAFermer);
    // Un push de cet appel encore en route ne le fera plus sonner.
    unawaited(AppelsTermines.marquer(idAFermer));
    // Ni un push en retard de CETTE invitation (23/12/2026) — une nouvelle
    // invitation, elle, a une autre clé et sonnera.
    final invitationFermee = incoming?.invitationId;
    if (idAFermer != null && invitationFermee != null && invitationFermee.isNotEmpty) {
      unawaited(AppelsTermines.marquer(AppelsTermines.cle(idAFermer, invitationFermee)));
    }
    // Rend la main au verrouillage : sans ce retour, l'application resterait
    // accessible écran verrouillé bien après la fin de l'appel.
    LockScreenCall.desactiver();
    // Relâche les verrous CPU et Wi-Fi, et retire la notification persistante.
    // `_clear` est le point de passage de TOUTES les fins d'appel — raccroché,
    // refusé, expiré, terminé d'en face : c'est le seul endroit où l'arrêt ne
    // peut pas être oublié.
    CallForegroundService.arreter();
    // Retrait du chip, au même point de passage obligé. Le natif le retire déjà
    // de son côté quand Telecom porte l'appel (`cleanupUi`) ; ici on couvre les
    // cas où Telecom n'a jamais rien porté — appel décroché application ouverte,
    // appel sortant. Idempotent : sans effet si aucun chip n'est posé.
    AlanyaTelecom.chipArreter();
    incoming = null;
    activeCallId = null;
    activeConvId = null;
    activePeerName = null;
    activeIvrFromId = null;
    activeIvrFromName = null;
    activePeerAvatarUrl = null;
    participantAvatars.clear();
    activeRole = null;
    isGroupCall = false;
    groupeDesLeDepart = false;
    placesMax = null;
    _viderInvitations();
    moteurAppel = "mesh";
    isCallInitiator = false;
    participantNames.clear();
    joinedParticipantIds.clear();
    invitedParticipantIds.clear();
    _initialMemberIds.clear();
    _inviteParUserId.clear();
    remoteRinging = false;
    _pairsEnReconnexion.clear();
    /*
     * ⚠️ LA ROUTE AUDIO SE REMET AUSSI, PAS SEULEMENT LE DRAPEAU.
     *
     * Le drapeau seul suffisait tant que le haut-parleur était rare : depuis que
     * tout appel à un centre l'allume, un appel ordinaire suivant aurait
     * démarré avec le bouton affiché « écouteur » et le son sortant en fait par
     * le haut-parleur — un décalage entre ce qu'on montre et ce qu'on fait, qui
     * se paierait la première fois qu'on appelle quelqu'un en public.
     */
    if (isSpeakerOn) {
      isSpeakerOn = false;
      unawaited(Helper.setSpeakerphoneOn(false).catchError((_) {}));
    }
    // L'état audio du standard ne doit pas survivre à l'appel qui l'a produit.
    RingtoneService.instance.reinitialiserIvr();
    // Relâché sans condition : l'appel est fini, et un verrou oublié
    // éteindrait l'écran au premier objet passant devant le capteur.
    unawaited(ProximiteAppel.regler(false));
    // L'écran peut de nouveau se mettre en veille.
    unawaited(ProximiteAppel.garderEcranAllume(false));
    _videoSuspendue = false;
    connectedSince = null;
    // Remise à zéro du compteur : l'appel est fini, plus aucun écran ne le
    // concerne. Les `dispose` qui suivront décrémenteraient dans le vide, ce
    // que `setCallScreenVisible` absorbe en ne descendant jamais sous zéro.
    _ecransAppelOuverts = 0;
    _pendingTransfer = false;
    _transferTargetId = null;
    _transferTimeout?.cancel();
    _transferTimeout = null;
    notifyListeners();
  }

  // Démarre le minuteur dès que le média est réellement connecté.
  /*
   * QUI PARLE, EN GROUPE (06/11/2026) : la vignette de celui qui parle est
   * encadrée, comme sur WhatsApp. En tête-à-tête, l'information n'apporte
   * rien — on sait qui parle — et la sonde coûterait de la batterie pour rien.
   */
  late final DetecteurParole _parole =
      DetecteurParole(onChange: notifyListeners);

  /// [id] parle-t-il en ce moment ? (appel de groupe seulement)
  bool parle(String id) => _parole.parle(id);

  /// Est-ce moi qui parle ? (appel de groupe seulement)
  bool get jeParle => _parole.parle(DetecteurParole.moi) && !isMuted;

  bool _paroleSuivie = false;

  void _majDetecteurParole() {
    final suivre = isGroupCall && _mesh != null && activeCallId != null;
    if (suivre == _paroleSuivie) return;
    _paroleSuivie = suivre;
    if (suivre) {
      _parole.demarrer(() async => _mesh?.niveauxAudio(DetecteurParole.moi));
    } else {
      _parole.arreter();
    }
  }

  void _onMeshUpdated() {
    _majDetecteurParole();
    if (mediaConnected && connectedSince == null) {
      connectedSince = DateTime.now();
      // Le média circule : la négociation a abouti, le délai n'a plus lieu d'être.
      _annulerMinuteurConnexion();
      // Le média circule : à partir d'ici, l'appel doit survivre à un écran
      // éteint ou à un passage en arrière-plan. Démarré ICI et non à
      // l'acceptation — tant qu'aucun flux n'est établi, il n'y a rien à
      // protéger, et la notification persistante ferait doublon avec celle de
      // l'appel entrant.
      CallForegroundService.demarrer(
        titre: activePeerName ?? _trAppel('call_ongoing', "Appel en cours"),
        // Type « caméra » en plus du micro (31/10/2026) : sans lui, Android
        // retire l'accès à la caméra dès que l'application quitte l'écran.
        video: activeType == "VIDEO",
      );
      // Chip vert de la barre d'état, au MÊME endroit et pour la même raison :
      // c'est ici, et nulle part ailleurs, qu'on sait qu'une communication est
      // réellement établie — quel que soit son sens et quel que soit l'état de
      // l'application.
      //
      // Le chip natif ne couvrait qu'un cas : un appel ENTRANT reçu
      // application en arrière-plan, seul cas où Telecom porte l'appel et où
      // `onAnswer` se déclenche. Application déjà ouverte, l'appel n'est jamais
      // déclaré au système (voir plus bas dans ce fichier) ; un appel SORTANT
      // ne l'est pas non plus, faute d'`onCreateOutgoingConnection`. Ce point
      // d'appel-ci couvre les trois.
      //
      // Sans risque de doublon : quand Telecom a DÉJÀ posé le chip au décroché,
      // cet appel-ci ne fait que rafraîchir la notification — le natif garde
      // l'instant de départ du chronomètre.
      AlanyaTelecom.chipDemarrer(nom: activePeerName ?? _trAppel('call_ongoing', "Appel en cours"));
    }
    // Ce rappel porte AUSSI les changements de caméra : c'est donc le bon
    // endroit pour réévaluer la proximité, qu'il s'agisse de la connexion du
    // média ou d'un passage audio ↔ vidéo en cours d'appel.
    _majProximite();
    // Le flux distant peut apparaître ICI, après le décrochage : c'est le seul
    // moment fiable pour brancher la voix du correspondant sur un enregistrement
    // déjà démarré. Sans coût si elle l'est déjà, ou s'il n'y a rien à enregistrer.
    _brancherVoixDistanteSiPossible();
    // La conversation est établie : c'est le moment d'annoncer l'enregistrement.
    _demanderAnnonce();
    notifyListeners();
  }

  // --- Contrôles média (Lot 1) ---
  void toggleMute() {
    final m = _mesh;
    if (m == null) return;
    m.setMic(!m.micEnabled);
    notifyListeners();
  }

  Future<void> toggleSpeaker() => _appliqueHautParleur(!isSpeakerOn);

  /// Pose la route audio À L'OUVERTURE de l'appel, selon son type.
  ///
  /// 🔴 ELLE MANQUAIT, et c'est ce qui rendait la vidéo inutilisable sans un
  /// appui supplémentaire : `isSpeakerOn` valait `false` quel que soit le type,
  /// donc on lançait un appel vidéo, on éloignait le téléphone pour voir
  /// l'écran, et le son restait dans l'écouteur.
  ///
  /// Ce que l'incohérence avait de démontrable : l'application SAIT déjà que la
  /// vidéo n'est pas un usage à l'oreille — `_majProximite` refuse d'éteindre
  /// l'écran quand `activeType == "VIDEO"`. Elle refusait donc d'éteindre
  /// l'écran parce qu'on ne colle pas le téléphone à sa joue, tout en envoyant
  /// le son là où il aurait fallu le coller.
  ///
  /// ⚠️ Appelée APRÈS que `activeType` est posé, jamais avant : c'est lui qui
  /// décide.
  Future<void> _routeAudioInitiale() async {
    unawaited(rafraichirSortiesAudio());
    final vise = activeType == "VIDEO";
    if (isSpeakerOn == vise) {
      // Le drapeau est déjà bon, mais la ROUTE SYSTÈME, elle, appartient à
      // l'appel précédent. On la repose quand même — c'est exactement l'oubli
      // qui fait mentir le bouton des réunions.
      try {
        await Helper.setSpeakerphoneOn(vise);
      } catch (_) {}
      // Telecom aussi : un appel entrant accepté depuis l'écran natif arrive
      // ici avec un `Connection` déjà ouvert, qui possède la route.
      await AlanyaTelecom.setSpeaker(vise);
      return;
    }
    await _appliqueHautParleur(vise);
  }

  Future<void> _appliqueHautParleur(bool actif) async {
    isSpeakerOn = actif;
    // La bascule rend la main au choix automatique : haut-parleur, ou à défaut
    // le meilleur casque présent puis l'écouteur.
    sortieAudio = actif
        ? SortieAudio.hautParleur
        : sortiesAudio.where((s) => s.estUnCasque).map((s) => s.id).firstOrNull;
    try {
      await Helper.setSpeakerphoneOn(actif);
    } catch (_) {}

    /*
     * 🔴 ET TELECOM AUSSI — sans quoi le bouton ne marche QUE sur les appels
     * sortants.
     *
     * Un appel ENTRANT passe par `reportIncomingCall`, qui crée un `Connection`
     * self-managed. À partir de là, c'est le système Telecom qui POSSÈDE la
     * route audio : `Helper.setSpeakerphoneOn` agit sur `AudioManager`, et
     * Telecom la réécrit au premier changement d'état qu'il observe. Le réglage
     * partait donc, puis revenait tout seul — ou ne prenait jamais.
     *
     * Un appel SORTANT n'ouvre aucun `Connection` : `Helper` seul suffisait, et
     * le bouton fonctionnait. D'où le « parfois » du symptôme, qui ne suivait
     * pas le type d'appel mais son SENS.
     *
     * ⚠️ APRÈS `Helper`, JAMAIS AVANT : quand Telecom est actif, c'est son
     * routage qui doit avoir le dernier mot. Dans l'ordre inverse, `Helper`
     * écraserait ce que Telecom vient de poser.
     *
     * ⚠️ SANS EFFET QUAND AUCUN APPEL NATIF N'EXISTE — le natif fait
     * `current?.setAudioRoute(...)`, et `current` est remis à `null` à la fin de
     * chaque appel. On peut donc l'appeler sans condition, y compris pendant une
     * réunion : c'est un no-op qui coûte un aller-retour de plateforme.
     */
    await AlanyaTelecom.setSpeaker(actif);
    /*
     * 🔴 LE SON DU STANDARD DOIT SUIVRE, et c'est ce qui manquait.
     *
     * `Helper.setSpeakerphoneOn` route la session WebRTC. Or pendant un
     * standard — et pendant TOUT l'appel d'un centre vocal, qui n'établit
     * jamais de conversation — le son est joué par `audioplayers`, avec son
     * propre contexte audio. La bascule agissait donc sur un flux muet, et
     * couper le haut-parleur ne changeait rien (signalé par le user le
     * 18/08/2026).
     */
    unawaited(RingtoneService.instance.reglerHautParleurIvr(actif));
    _majProximite();
    notifyListeners();
  }

  /// Verrou de proximité : écran éteint ET tactile ignoré quand le téléphone
  /// est à l'oreille.
  ///
  /// Il n'est tenu que dans le seul cas où il protège : conversation établie,
  /// en audio, à l'écouteur.
  ///
  ///  * au HAUT-PARLEUR, le téléphone est posé ou tenu à distance — l'éteindre
  ///    parce qu'une main passe devant le capteur serait une gêne, pas une
  ///    protection ;
  ///  * en VIDÉO, l'utilisateur regarde l'écran, c'est tout l'objet de l'appel ;
  ///
  /// ⚠️ LE TYPE D'APPEL SE LIT SUR [activeType], PAS SUR [isVideoEnabled].
  /// Ce dernier retombe sur `_mesh.cameraEnabled`, qui vaut `true` DÈS LE
  /// DÉPART (`webrtc_group_mesh.dart:42`) et n'est modifié que par `setCamera`.
  /// Dans un appel audio aucune caméra n'est jamais démarrée, le drapeau reste
  /// donc à `true` — et la première version de ce code n'a jamais tenu le
  /// verrou, en croyant chaque appel audio filmé.
  ///  * AVANT la connexion du média, il n'y a encore rien à protéger, et
  ///    l'utilisateur manipule justement son écran.
  ///
  /// Appelé depuis les trois endroits qui changent l'une de ces conditions,
  /// plus la fin d'appel. [ProximiteAppel] absorbe les répétitions.
  void _majProximite() {
    final vise = mediaConnected && !isSpeakerOn && activeType != "VIDEO";
    traceAppel("proximité → $vise (média=$mediaConnected, "
        "hp=$isSpeakerOn, type=$activeType)");
    unawaited(ProximiteAppel.regler(vise));
    // 🐛 En VIDÉO, l'écran ne doit jamais se mettre en veille (user,
    // 30/10/2026) : Android coupait la caméra, l'image se figeait chez l'autre.
    unawaited(ProximiteAppel.garderEcranAllume(activeType == "VIDEO"));
  }

  /// 🐛 LE STANDARD ALLUME LE HAUT-PARLEUR, ET C'EST UN CORRECTIF, PAS UN CONFORT.
  ///
  /// Symptôme rapporté le 12/08/2026 : « quand j'appelle ça ne sonne pas, c'est
  /// quand j'active puis réactive le haut-parleur que la musique commence ». Les
  /// traces ont montré que la lecture DÉMARRAIT normalement, sans erreur — le son
  /// était produit, mais envoyé à l'ÉCOUTEUR, ce minuscule haut-parleur qu'on
  /// colle à l'oreille. L'audio du standard part sur le flux voix
  /// (`usageType: voiceCommunication`), et WebRTC, déjà en mode conversation,
  /// route ce flux vers l'écouteur. Or personne ne tient son téléphone contre
  /// l'oreille pendant qu'il regarde un pavé numérique pour choisir un service.
  ///
  /// ⚠️ **ON NE REVIENT PLUS À L'ÉCOUTEUR AU DÉCROCHAGE** (règle du user, 12/08) :
  /// « par défaut le son sort par le haut-parleur, et c'est à l'utilisateur de
  /// basculer à l'écouteur lors de l'appel d'un centre ». Le retour automatique
  /// que j'avais posé la remplaçait par une décision de l'application, au pire
  /// moment : l'agent se met à parler dans un téléphone tenu à la main, et sa
  /// première phrase se perd le temps qu'on comprenne pourquoi.
  ///
  /// Rien à défaire non plus si l'appelant coupe le haut-parleur pendant le
  /// menu : plus personne ne le rallume derrière lui.
  Future<void> _hautParleurPourStandard() async {
    if (isSpeakerOn) return;
    await _appliqueHautParleur(true);
  }

  void toggleVideo() {
    final m = _mesh;
    if (m == null) return;
    // Passé en vidéo par le correspondant, sans caméra encore ouverte : la
    // rallumer, c'est l'ouvrir — et l'ajouter à la liaison.
    if (!m.cameraEnabled && !m.aUneCamera) {
      unawaited(passerEnVideo());
      return;
    }
    m.setCamera(!m.cameraEnabled);
    notifyListeners();
  }

  /*
   * 🔴 PASSER EN VIDÉO PENDANT UN APPEL AUDIO (06/11/2026), comme WhatsApp et
   * comme l'application de référence.
   *
   * Celui qui appuie ouvre sa caméra, l'ajoute à la liaison et envoie une
   * nouvelle offre, précédée d'un signal `video_upgrade`. Le correspondant
   * bascule alors en vidéo CAMÉRA COUPÉE — il voit l'autre sans être vu — et
   * l'écran lui propose « Activer ma caméra ». Rien ne s'allume chez lui sans
   * son accord.
   *
   * ⚠️ EN TÊTE-À-TÊTE SEULEMENT : pas en groupe (chacun renégocierait avec
   * chacun), ni avec un standard, qui n'a pas de caméra.
   */

  /// Nom du correspondant qui vient de passer en vidéo, tant qu'on n'a pas
  /// répondu : l'écran propose d'allumer sa caméra.
  String? passageVideoPar;

  bool get peutPasserEnVideo =>
      activeCallId != null &&
      activeRole == ActiveCallRole.ongoing &&
      activeType != "VIDEO" &&
      !isGroupCall &&
      ivr == null &&
      _mesh != null &&
      _mesh!.peerIds.length == 1;

  /// Allume notre caméra : passe l'appel en vidéo, ou répond au correspondant
  /// qui l'a fait.
  Future<void> passerEnVideo() async {
    final m = _mesh;
    if (m == null || activeCallId == null) return;
    final perms = await ensureCallPermissions(video: true);
    if (!perms) {
      lastError = _trAppel('call_perms_video', "Micro et caméra requis pour l'appel");
      notifyListeners();
      return;
    }
    final avant = activeType;
    activeType = "VIDEO";
    passageVideoPar = null;
    try {
      await m.passerEnVideo(camera: true, annoncer: avant != "VIDEO");
    } catch (e) {
      traceAppel("passage en vidéo impossible : $e");
      activeType = avant;
      lastError = _trAppel('call_webrtc_failed',
          "Connexion impossible : micro ou caméra inaccessible");
      notifyListeners();
      return;
    }
    traceAppel("appel passé en vidéo (caméra allumée)");
    if (connectedSince != null) {
      // Type « caméra » ajouté au service : sans lui, Android retire l'accès
      // à la caméra dès qu'on quitte l'écran (fenêtre flottante comprise).
      CallForegroundService.demarrer(
        titre: activePeerName ?? _trAppel('call_ongoing', "Appel en cours"),
        video: true,
      );
    }
    await _sortiePourVideo();
    _majProximite();
    notifyListeners();
  }

  void _onPassageVideoDistant(String peerId) {
    final m = _mesh;
    if (m == null || activeType == "VIDEO") return;
    activeType = "VIDEO";
    passageVideoPar = participantNames[peerId] ?? activePeerName;
    unawaited(m.passerEnVideo(camera: false));
    m.envoyerEtatCamera(false);
    traceAppel("le correspondant passe en vidéo → caméra proposée");
    unawaited(_sortiePourVideo());
    _majProximite();
    notifyListeners();
  }

  /// « Plus tard » : on regarde sans être vu, la caméra reste coupée.
  void ignorerPassageVideo() {
    passageVideoPar = null;
    notifyListeners();
  }

  /// La vidéo ne s'écoute pas à l'oreille : au haut-parleur, sauf casque.
  Future<void> _sortiePourVideo() async {
    if (isSpeakerOn || aUnCasque) return;
    await _appliqueHautParleur(true);
  }

  Future<void> switchCamera() async {
    await _mesh?.switchCamera();
  }

  /// Émis par l'appelé quand son écran d'appel s'affiche : informe l'appelant
  /// que « ça sonne » réellement chez lui (état « En train de sonner »).
  void notifyRingingDisplayed() {
    final id = incoming?.callId;
    if (id != null) _rt.callState(id, "ringing", userId: myUserId);
  }

  // --- Lot 5 : inviter dans l'appel (appel de groupe dynamique) ---
  /// Invite `publicNumber` dans l'appel en cours SANS quitter (contrairement au
  /// transfert). L'appel devient multi-partie ; le mesh connectera l'invité à
  /// tous les participants dès qu'il décroche.
  void inviteToCall(String publicNumber) {
    final id = activeCallId;
    if (id == null || !peutInviter) return;
    isGroupCall = true; // devient un appel de groupe
    _envoisSansAccuse++;
    // Filet : un accusé perdu ne doit pas laisser le bouton grisé.
    _minuteurEnvois?.cancel();
    _minuteurEnvois = Timer(const Duration(seconds: 15), () {
      _envoisSansAccuse = 0;
      notifyListeners();
    });
    _rt.callInvite(id, publicNumber);
    notifyListeners();
  }

  /// Traduit un code de raison renvoyé par `call_invite_result` en message
  /// affichable.
  String _inviteErrorText(String? reason) {
    switch (reason) {
      case "NOT_FOUND":
        return _trAppel('invite_not_found', "Numéro introuvable");
      case "ALREADY_IN":
        return _trAppel('invite_already_in', "Ce correspondant est déjà dans l'appel");
      case "BLOCKED":
        return _trAppel('invite_blocked', "Ce correspondant vous a bloqué");
      case "CALL_FULL":
        return _trAppel('call_limit', "Appel limité à ${placesMax ?? 3} personnes",
            {'n': '${placesMax ?? 3}'});
      default:
        return _trAppel('invite_failed', "Invitation impossible");
    }
  }

  // --- Lot 4 : transfert d'appel supervisé ---
  /// Invite `publicNumber` dans l'appel puis, dès qu'il rejoint, quitte
  /// automatiquement (l'appel continue entre le correspondant et l'invité).
  ///
  /// L'identité de la cible est apprise de deux manières redondantes pour
  /// éviter la course qui laissait l'initiateur `leftAt = null` côté serveur :
  ///  1. l'accusé direct `call_invite_result` (le plus fiable, porte `userId`) ;
  ///  2. le broadcast `call_state "inviting"` (repli).
  /// Un minuteur annule le transfert si la cible ne rejoint pas.
  void transferCall(String publicNumber) {
    final id = activeCallId;
    if (id == null) return;
    _pendingTransfer = true;
    _transferTargetId = null;
    lastError = null;
    _rt.callInvite(id, publicNumber, transfert: true);
    _armTransferTimeout();
    notifyListeners();
  }

  /// Annule un transfert en cours (utilisateur qui change d'avis, cible qui
  /// refuse ou qui ne répond pas).
  void cancelTransfer({String? reason}) {
    if (!_pendingTransfer) return;
    _transferTimeout?.cancel();
    _transferTimeout = null;
    _pendingTransfer = false;
    _transferTargetId = null;
    if (reason != null) {
      lastError = reason;
    }
    notifyListeners();
  }

  /// Au bout de ce délai sans que la cible ait rejoint, on annule le transfert
  /// et on reste dans l'appel (plutôt que d'attendre éternellement).
  static const _transfertDelai = Duration(seconds: 45);

  void _armTransferTimeout() {
    _transferTimeout?.cancel();
    _transferTimeout = Timer(_transfertDelai, () {
      if (!_pendingTransfer) return;
      DebugOverlay.log("CC ⏱ transfert: la cible n'a pas rejoint, annulation");
      cancelTransfer(reason: _trAppel('transfer_no_answer', "Transfert annulé : la cible n'a pas répondu"));
    });
  }

  /// L'initiateur quitte SANS terminer l'appel pour les autres (transfert).
  Future<void> _completeTransfer(String callId) async {
    _transferTimeout?.cancel();
    _transferTimeout = null;
    _pendingTransfer = false;
    _transferTargetId = null;
    activeCallId = null; // bloque les échos pendant le nettoyage

    // Le /leave est ce qui libère l'initiateur côté serveur (pose leftAt). On
    // NE l'avale plus silencieusement : on réessaie, sinon il reste marqué
    // occupé jusqu'à la fin de l'appel.
    var delivered = false;
    for (var attempt = 0; attempt < 3 && !delivered; attempt++) {
      try {
        await _calls.leave(callId);
        delivered = true;
      } catch (e) {
        DebugOverlay.log(
            "CC ❌ /leave de transfert échoué (tentative ${attempt + 1}): $e");
        if (attempt < 2) {
          await Future<void>.delayed(Duration(seconds: attempt + 1));
        }
      }
    }

    _rt.callState(callId, "left", userId: myUserId, displayName: myDisplayName);
    await _stopMesh();
    // Même raison que dans `hangUp` : `activeCallId` vient d'être neutralisé,
    // sans cet identifiant l'écran natif resterait affiché après le transfert.
    _clear(idAppel: callId);
  }

  /// Le type d'appel tel que l'écran natif le connaît — « VIDEO », « AUDIO »,
  /// ou `null` s'il ne porte aucun appel.
  ///
  /// Sert de SECOURS à [acceptById] quand le serveur ne renvoie pas encore le
  /// type dans sa réponse d'`/accept`. L'écran natif, lui, l'a toujours su :
  /// c'est ce drapeau qui lui a fait annoncer « appel vidéo ». La donnée est
  /// donc déjà sur l'appareil — il suffit de la relire.
  ///
  /// L'écran natif est celui de CallKit (06/11/2026) : son entrée, acceptée
  /// ou non, porte `isVideo`.
  Future<String?> _typeSelonEcranNatif() async {
    try {
      final natif = await CallUiNative.appelActif();
      if (natif == null) return null;
      return natif["isVideo"] == true ? "VIDEO" : "AUDIO";
    } catch (e) {
      // Le natif est indisponible sur ce téléphone : on ne sait pas, et on le
      // dit. L'appelant gardera la valeur qu'il avait.
      debugPrint("[CallController] type natif illisible: $e");
      return null;
    }
  }

  Future<void> _ensureMesh() async {
    if (myUserId == null || activeCallId == null) return;

    final isVideo = activeType == "VIDEO";
    final perms = await ensureCallPermissions(video: isVideo);
    if (!perms) {
      lastError = isVideo
          ? _trAppel('call_perms_video', "Micro et caméra requis pour l'appel")
          : _trAppel('call_perms_audio', "Micro requis pour l'appel");
      notifyListeners();
      throw Exception(
          "PERMISSION_DENIED"); // ← FIX: throw au lieu de return silencieux
    }
    lastError = null;

    // Si le mesh existe déjà et le stream local est prêt, ne rien faire.
    if (_mesh != null && _mesh!.localStream != null) return;

    // FIX: utilise directement les serveurs ICE codés en dur dans l'application.
    // Plus d'appel réseau vers le backend pour récupérer /api/calls/ice.
    List<Map<String, dynamic>> ice;
    try {
      ice = await _loadIceServers();
      debugPrint(
          "[CallController] ICE servers chargés depuis le backend: ${ice.length} serveurs");
    } catch (e) {
      debugPrint(
          "[CallController] Backend ICE indisponible, fallback hardcodé: $e");
      ice = WebrtcPeerSession.fallbackIce;
    }
    // Réinitialise si la mesh précédente était en erreur
    if (_mesh == null) {
      final callId = activeCallId!;
      // La qualité choisie dans le profil, plafonnée en groupe (01/11/2026).
      await ReglageQualiteVideo.instance.charger();
      final qualite = ReglageQualiteVideo.pourAppel(
        ReglageQualiteVideo.instance.qualite,
        groupe: isGroupCall,
      );
      traceAppel("qualité vidéo : ${qualite.name} (${qualite.detail})");
      // L'aperçu de l'appel entrant devient le flux de l'appel.
      final apercu = _apercuEntrant;
      _apercuEntrant = null;
      // Groupe placé en SFU par le serveur (07/11/2026) : une seule connexion,
      // vers Cloudflare. Sinon, le mesh d'origine.
      traceAppel("moteur de l'appel : $moteurAppel");
      _mesh = moteurAppel == "sfu"
          ? WebrtcSfu(
              myUserId: myUserId!,
              isVideo: isVideo,
              qualite: qualite,
              fluxInitial: apercu,
              iceServers: ice,
              salle: "call:$callId",
              api: _calls.sfu,
              onSendSignal: (peerId, sig) => _rt.callSignal(callId, peerId, sig),
              onUpdated: _onMeshUpdated,
              onPeerLost: _onPeerConnectionLost,
              onPeerReconnecting: (peerId) => _marqueEnReconnexion(peerId, true),
              onPeerReconnected: (peerId) => _marqueEnReconnexion(peerId, false),
              onPeerPassageVideo: _onPassageVideoDistant,
            )
          : WebrtcGroupMesh(
              myUserId: myUserId!,
              isVideo: isVideo,
              qualite: qualite,
              fluxInitial: apercu,
              iceServers: ice,
              onSendSignal: (peerId, sig) => _rt.callSignal(callId, peerId, sig),
              onUpdated: _onMeshUpdated,
              onPeerLost: _onPeerConnectionLost,
              onPeerReconnecting: (peerId) => _marqueEnReconnexion(peerId, true),
              onPeerReconnected: (peerId) => _marqueEnReconnexion(peerId, false),
              onPeerPassageVideo: _onPassageVideoDistant,
            );
    }

    try {
      await _mesh!.ensureLocal();
      // Décroché avec « Désactiver la vidéo » : la caméra reste coupée.
      if (!cameraEntranteActive) _mesh!.setCamera(false);
      cameraEntranteActive = true;
      notifyListeners();
    } catch (e) {
      lastError = _trAppel('call_webrtc_failed', "Connexion impossible : micro ou caméra inaccessible");
      debugPrint("[webrtc] mesh ensureLocal: $e");
      // Nettoie la mesh cassée pour permettre une nouvelle tentative
      await _mesh?.close();
      _mesh = null;
      notifyListeners();
    }
  }

  Future<void> _onPeerJoined(String userId, String? displayName) async {
    if (userId == myUserId || userId.isEmpty) return;
    // Rejoint alors que l'appel est DÉJÀ connecté (ongoing) → c'est un invité
    // (invitation ou transfert), pas le correspondant d'origine. On capture
    // l'état AVANT la bascule outgoing→ongoing faite plus bas.
    final joinedWhileOngoing = activeRole == ActiveCallRole.ongoing;
    if (displayName != null && displayName.isNotEmpty) {
      participantNames[userId] = displayName;
    }
    final isNew = joinedParticipantIds.add(userId);
    _oublierInvitation(userId);
    if (isNew) _demanderAnnonce(arrivee: true);
    // Invité = rejoint un appel en cours ET n'était pas un membre initial.
    if (joinedWhileOngoing && isNew && !_initialMemberIds.contains(userId)) {
      invitedParticipantIds.add(userId);
    }
    // Transfert supervisé : la cible vient de rejoindre → l'initiateur quitte
    // automatiquement (l'appel continue entre le correspondant et l'invité).
    //
    // Filet de sécurité : si on n'a pas reçu l'ID de la cible (accusé
    // `call_invite_result` ou broadcast `inviting` perdus/traités dans le
    // mauvais ordre), on déduit qu'il s'agit d'elle si c'est un NOUVEL
    // utilisateur, non membre initial, qui rejoint pendant un transfert.
    // Sans ça, A n'appelait jamais /leave et restait marqué occupé.
    if (_pendingTransfer) {
      final isTarget = _transferTargetId != null && userId == _transferTargetId;
      final isFallbackTarget = _transferTargetId == null &&
          joinedWhileOngoing &&
          isNew &&
          !_initialMemberIds.contains(userId);
      if (isTarget || isFallbackTarget) {
        final id = activeCallId;
        if (id != null) {
          await _completeTransfer(id);
          return;
        }
      }
    }
    // Dès qu'il y a plus d'un autre participant, c'est un appel de groupe
    // (invitation dynamique) → UI grille + liste des participants.
    if (joinedParticipantIds.where((id) => id != myUserId).length > 1) {
      isGroupCall = true;
    }
    if (activeRole == ActiveCallRole.outgoing) {
      activeRole = ActiveCallRole.ongoing;
      // Le destinataire a décroché : arrête la sonnerie sortante.
      await RingtoneService.instance.stop();
    }
    notifyListeners();
    await _ensureMesh();
    // QUELQU'UN ARRIVE alors que je suis déjà là : c'est à moi d'offrir.
    // En 1-à-1 cet événement est le décrochage de l'appelé, et c'est donc
    // l'appelant qui offre — le chemin direct, celui qui a toujours marché.
    await _mesh?.connectToPeer(userId, asOfferer: true);
    _armerMinuteurConnexion();
    notifyListeners();
  }

  /// Rejoue les signaux arrivés AVANT que la mesh n'existe.
  ///
  /// ⚠️ C'est le chemin de l'APPELÉ, et il n'en existait aucun. L'appelant émet
  /// son offre dès qu'il apprend le décrochage, or à cet instant l'appelé est
  /// encore dans `acceptIncoming` : sa mesh n'est pas construite, et l'offre
  /// tombe dans `_signalBuffer`. Le seul vidage écrit jusqu'ici se trouvait
  /// dans le handler de `call_state 'joined'` — inaccessible ici, puisque le
  /// « joined » que reçoit l'appelé est LE SIEN et ressort aussitôt par
  /// `_takenByAnotherDevice`. L'offre restait donc dans le tampon pour
  /// toujours ; les candidats ICE, arrivant plus tard, trouvaient la mesh prête
  /// et passaient — d'où un appel qui semblait négocier alors que rien ne
  /// répondait.
  Future<void> _viderTamponSignaux(String callId) async {
    final mesh = _mesh;
    final tampon = _signalBuffer[callId];
    if (mesh == null || tampon == null || tampon.isEmpty) return;
    _signalBuffer.remove(callId);
    traceAppel("tampon rejoue — ${tampon.length} pair(s)");
    for (final parPair in tampon.entries) {
      for (final sig in parPair.value) {
        await mesh.handleSignal(parPair.key, sig);
      }
    }
  }

  /// Arme le délai de négociation. Sans effet si le média circule déjà.
  void _armerMinuteurConnexion() {
    traceAppel(
        "minuteur 30s ARME (media=${mediaConnected ? "deja ok" : "absent"})");
    if (mediaConnected) return;
    _connectingTimeout?.cancel();
    _connectingTimeout = Timer(const Duration(seconds: 30), () {
      if (mediaConnected || activeCallId == null) return;
      traceAppel("30 s sans media etabli → echec de connexion");
      lastError = _trAppel('call_connect_failed', "Connexion impossible");
      hangUp();
    });
  }

  void _annulerMinuteurConnexion() {
    _connectingTimeout?.cancel();
    _connectingTimeout = null;
  }

  /// Connexion média définitivement perdue avec un pair.
  ///
  /// Le serveur finira par le confirmer quand sa socket tombera, mais il peut
  /// s'écouler des dizaines de secondes : sans cette réaction locale, l'appel
  /// restait affiché alors que plus rien ne circulait. Dernier pair → l'appel
  /// est fini ; sinon on retire ce participant et la communication continue.
  Future<void> _onPeerConnectionLost(String userId) async {
    // La reprise a épuisé ses tentatives : ce pair ne « vacille » plus, il est
    // perdu. Laisser « Reconnexion… » à l'écran après coup mentirait.
    _marqueEnReconnexion(userId, false);
    if (activeCallId == null) return;
    final autres = joinedParticipantIds.where((id) => id != myUserId).toSet();
    if (autres.length <= 1) {
      traceAppel("perte du dernier pair ($userId) → raccrochage");
      lastError = _trAppel('call_connection_lost', "Connexion perdue");
      await hangUp();
      return;
    }
    traceAppel(
        "perte du pair $userId → l'appel continue a ${autres.length - 1}");
    await _onPeerLeft(userId);
  }

  Future<void> _onPeerLeft(String userId) async {
    joinedParticipantIds.remove(userId);
    invitedParticipantIds.remove(userId);
    // On garde participantNames (historique) mais l'affichage se base sur
    // joinedParticipantIds → le nom du partant disparaît immédiatement.
    await _mesh?.removePeer(userId);
    notifyListeners();
  }

  Future<List<Map<String, dynamic>>> _loadIceServers() async {
    _iceServers ??= await _calls.iceServers();
    return _iceServers!;
  }

  Future<void> _stopMesh() async {
    await _mesh?.close();
    _mesh = null;
    _iceServers = null; // FIX: clear le cache ICE pour le prochain appel
  }

  void _bufferSignal(String callId, String from, Map<String, dynamic> signal) {
    _signalBuffer.putIfAbsent(callId, () => {})[from] ??= [];
    _signalBuffer[callId]![from]!.add(signal);
  }

  Future<void> _onEvent(Map<String, dynamic> e) async {
    final type = e["type"];
    debugPrint("[CallController] Événement reçu: $type");
    if (type == "incoming_call") {
      final callId = e["callId"] as String;
      DebugOverlay.log("CC 📞 APPEL: ${e["callerName"]}");
      debugPrint("[CallController] 📞 APPEL ENTRANT de ${e["callerName"]} !");
      // DÉJÀ EN COMMUNICATION (06/11/2026) : ni plein écran ni sonnerie par-
      // dessus la conversation en cours — une ligne discrète dans le tiroir.
      // `incoming` n'est PAS posé : il remplacerait l'état de l'appel en cours
      // et ferait ouvrir l'écran de sonnerie. Le même appel rejoué (reprise
      // après coupure) garde son chemin : `activeCallId == callId`.
      final enCommunication = activeCallId != null ||
          enPreparation ||
          CallForegroundService.communicationActive;
      if (enCommunication && activeCallId != callId) {
        final nom = NomsDonnes.nomPour(e["callerId"] as String?,
            e["callerName"] as String? ?? _trAppel('call_word', "Appel"));
        traceAppel("appel de $nom pendant une communication — en sourdine");
        unawaited(PushService.instance.afficherAppelPendantCommunication(
          callId: callId,
          nom: nom,
          texte: _trAppel('call_during_communication',
              "Vous appelle pendant votre communication"),
        ));
        return;
      }
      incoming = IncomingCallInfo(
        callId: callId,
        convId: e["convId"] as String?,
        callType: e["callType"] as String? ?? "AUDIO",
        callerId: e["callerId"] as String,
        // Le nom que J'AI donné à l'appelant, s'il y en a un (18/10/2026).
        callerName: NomsDonnes.nomPour(e["callerId"] as String?,
            e["callerName"] as String? ?? _trAppel('call_word', "Appel")),
        callerAvatarUrl: e["callerAvatarUrl"] as String?,
        isGroup: (e["isGroup"] as bool?) ?? false,
        groupName: e["groupName"] as String?,
        memberCount: (e["memberCount"] as num?)?.toInt() ?? 2,
        ivrFrom: e["ivrFrom"] as String?,
        ivrFromId: e["ivrFromId"] as String?,
        moteur: e["moteur"] == "sfu" ? "sfu" : "mesh",
        invitationId: e["invitationId"] as String?,
      );
      // COMMENT ANNONCER L'APPEL — cela dépend de l'état de l'application.
      //
      // Application OUVERTE : son bandeau interne et sa sonnerie, comme
      // toujours. L'utilisateur regarde déjà l'écran, il n'y a rien à réveiller
      // et l'interface de l'application est plus soignée que celle du système.
      //
      // Application EN ARRIÈRE-PLAN OU FERMÉE : écran d'appel natif. C'est le
      // cas qui manquait — le bandeau interne y était invisible, et seul le
      // push d'arrière-plan déclarait cet écran, donc uniquement application
      // fermée. Un appel reçu application simplement réduite n'arrivait alors
      // que sous la forme d'une notification ordinaire.
      final auPremierPlan =
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

      var natifAffiche = false;
      if (!auPremierPlan) {
        try {
          await CallUiNative.afficherAppelEntrant(
            callId: callId,
            invitationId: incoming!.invitationId,
            nom: incoming!.displayTitle,
            avatarUrl: incoming!.callerAvatarUrl,
            video: incoming!.callType == "VIDEO",
            appelant: {
              'callerId': incoming!.callerId,
              'convId': incoming!.convId ?? '',
              'isGroup': '${incoming!.isGroup}',
              'groupName': incoming!.groupName ?? '',
            },
          );
          natifAffiche = true;
        } catch (e) {
          debugPrint("[CallController] écran d'appel natif indisponible: $e");
        }
      }
      ecranNatifAffiche = natifAffiche;

      // Application à l'écran : c'est l'écran Flutter qui porte l'appel, et
      // donc la sonnerie interne (voir [prendreLaSonnerie]).
      if (!natifAffiche) await prendreLaSonnerie(callId);
      // Autorise l'écran d'appel à passer par-dessus le verrouillage, et allume
      // l'écran. Activé ICI et non au montage de l'écran d'appel : quand le
      // téléphone est verrouillé, il faut que la fenêtre porte déjà l'attribut
      // au moment où Android l'affiche.
      LockScreenCall.activer();
      notifyListeners();
    } else if (type == "sfu_pistes") {
      // Un participant d'un appel en SFU vient de publier ses pistes : on va
      // les chercher (07/11/2026). Sans effet en mesh.
      final moteur = _mesh;
      if (moteur is WebrtcSfu) await moteur.surPistes(e);
    } else if (type == "call_signal") {
      final callId = e["callId"] as String?;
      final from = e["from"] as String?;
      final signal = e["signal"];
      if (callId == null || from == null || signal is! Map<String, dynamic>)
        return;
      if (callId != activeCallId) {
        _bufferSignal(callId, from, signal);
        return;
      }
      final mesh = _mesh;
      traceAppel(
          "call_signal ${signal["kind"]} recu de $from — mesh=${mesh != null ? "pret" : "ABSENT → tampon"}");
      if (mesh != null) {
        // `await` : deux signaux qui se suivent (offre puis candidats ICE)
        // doivent être appliqués dans leur ordre d'arrivée.
        await mesh.handleSignal(from, signal);
      } else {
        _bufferSignal(callId, from, signal);
      }
    } else if (type == "repondeur_direct") {
      /*
       * ABSENCE : le serveur repond a la place de la sonnerie.
       *
       * JUMEAU EXACT D'`ivr_menu` juste en dessous — meme forme, meme raison
       * d'etre : le serveur repond quelque chose au lieu de faire sonner. Le
       * serveur le dit lui-meme dans `ws-server.mjs`.
       *
       * 🔴 IL N'Y A RIEN A ATTENDRE ET RIEN A RACCROCHER : l'appel est deja
       * cloture en base (`NO_ANSWER`) et n'a jamais sonne chez personne. C'est
       * pour cela qu'aucun `call_ended` ne viendra, et donc que ce message DOIT
       * etre traite ici — sans lui, l'ecran sonne dans le vide jusqu'a son
       * propre minuteur.
       */
      final callId = e["callId"] as String?;
      if (callId == null || callId != activeCallId) return;

      // ⚠️ COUPER LE MINUTEUR DE SONNERIE, comme pour un standard : arme
      // pour soixante secondes d'attente qui n'auront pas lieu, il raccrocherait
      // en plein milieu de l'accueil.
      _ringTimeout?.cancel();
      _ringTimeout = null;
      /*
       * 🔴 LA TONALITÉ CONTINUE, ET LE RÉPONDEUR PREND ENSUITE.
       *
       * En mode absence — durée fixe ou plage programmée — le serveur répond
       * INSTANTANÉMENT. La tonalité était coupée ici, et la feuille surgissait
       * dans la seconde : on appuyait sur « appeler » et il ne s'était rien
       * passé d'audible. On ne comprenait pas qu'un appel avait été lancé.
       *
       * Le téléphone d'en face reste silencieux — c'est ce que la personne a
       * demandé — mais l'APPELANT entend ce qu'il entend toujours. Et pendant
       * qu'il l'entend, L'ACCUEIL SE TÉLÉCHARGE : quand la tonalité s'arrête,
       * le fichier est là et part sans latence.
       *
       * ⚠️ DEUX BORNES, CHACUNE SA RAISON. Un plancher, sinon la tonalité
       * clignote et l'on n'a rien entendu. Un plafond, sinon un réseau lent
       * ferait sonner une minute dans le vide pour un appel sans issue.
       */
      final accueilTrame = e["accueil"] is Map ? e["accueil"] as Map : null;
      final urlDirecte = accueilTrame?["url"] as String?;
      // L'adresse fixe du bucket ouvert, quand l'accueil y est : le
      // préchargement l'essaie d'abord, et retombe sur `urlDirecte` sinon.
      final urlPublique = accueilTrame?["urlPublique"] as String?;
      PrechargementAccueil.instance.demarrer(
        callId,
        urlDirecte: urlDirecte,
        urlPubliqueDirecte: urlPublique,
      );

      final debut = DateTime.now();
      final localAbsence = await PrechargementAccueil.instance
          .attendre(callId, _attenteAccueilLongue);
      final reste = _tonaliteMinimale - DateTime.now().difference(debut);
      if (reste > Duration.zero) await Future<void>.delayed(reste);

      // L'appel a pu etre raccroche pendant la tonalite : on ne pose pas une
      // feuille de repondeur sur un ecran qu'on vient de quitter.
      if (activeCallId != null && activeCallId != callId) {
        return;
      }

      await RingtoneService.instance.stop();

      repondeur = SessionRepondeur(
        callId: callId,
        nomCorrespondant: (e["peerName"] as String?)?.trim().isNotEmpty == true
            ? e["peerName"] as String
            : activePeerName ?? "",
        accueilUrl: localAbsence ?? await _accueilJouable(e["accueil"]),
        absence: true,
      );
      traceAppel("repondeur direct — accueil ${repondeur?.accueilUrl ?? "absent"}");

      // L'appel est fini : on rend l'ecran d'appel, mais PAS la session de
      // repondeur, que `_clear` ne touche pas.
      await _stopMesh();
      _clear(idAppel: callId);
      notifyListeners();
    } else if (type == "ivr_menu") {
      // Le serveur répond « voici le menu » au lieu de faire sonner : ce numéro
      // était un centre d'appels. Le client ne l'avait pas demandé et n'avait
      // aucun contrôle à faire avant d'appeler — c'est le serveur qui décide.
      final callId = e["callId"] as String?;
      if (callId == null || callId != activeCallId) return;
      // ⚠️ COUPER LE MINUTEUR DE SONNERIE. `startOutgoing` arme 60 s pour un
      // appel que personne ne décroche ; laissé en place, il raccrocherait
      // l'appelant en plein milieu de son choix.
      _ringTimeout?.cancel();
      _ringTimeout = null;
      // Le bip d'attente sortant n'a plus lieu d'être : personne ne sonne.
      await RingtoneService.instance.stop();
      final rawQueue = e["queueUrls"];
      final queueUrls = rawQueue is List
          ? rawQueue.map((x) => x.toString()).toList()
          : <String>[];
      final session = IvrSession(
        callId: callId,
        centerId: e["centerId"] as String? ?? "",
        centerName: e["centerName"] as String? ?? activePeerName ?? _trAppel('call_standard_fallback', "Standard"),
        centerNumber: e["centerNumber"] as String?,
        promptUrl: e["promptUrl"] as String?,
        holdUrl: e["holdUrl"] as String?,
        queueUrls: queueUrls,
        // ⚠️ CE MESSAGE ARRIVE AUSSI AU RETOUR À L'ACCUEIL d'un centre vocal :
        // le serveur y répond en renvoyant `ivr_menu` plutôt qu'en inventant un
        // message dédié. Tout ce qui suit — session neuve, invite relancée en
        // boucle, route audio reposée — est exactement ce qu'on veut alors, et
        // c'est un chemin déjà éprouvé sur device.
        vocal: e["mode"] == "vocal",
        options: IvrOption.listeDepuisJson(e["options"]),
      );
      ivr = session;
      activePeerName = session.centerName;
      final avatarCentre = e["centerAvatarUrl"] as String?;
      if (avatarCentre != null) activePeerAvatarUrl = avatarCentre;
      DebugOverlay.log(
          "CC ☎️ standard ${session.centerName} — ${session.options.length} option(s)");
      notifyListeners();
      // ⚠️ LA ROUTE AUDIO D'ABORD, LA LECTURE ENSUITE. Poser le haut-parleur
      // après avoir lancé l'invite laisserait ses premières secondes sortir par
      // l'écouteur — soit exactement le symptôme qu'on corrige, en plus court.
      await _hautParleurPourStandard();
      final prompt = session.promptUrl;
      // Tracé AVANT la lecture : c'est la seule façon de distinguer « le serveur
      // n'a envoyé aucune invite » de « l'invite n'a pas pu être lue ». Sans
      // cette ligne, les deux se présentent de la même manière — le silence.
      DebugOverlay.log(prompt == null
          ? "CC ☎️ AUCUNE invite envoyée par le serveur"
          : "CC ☎️ invite : $prompt");
      if (prompt != null) {
        unawaited(RingtoneService.instance.playIvrPrompt(prompt, loop: true));
      }
    } else if (type == "ivr_play") {
      // Centre vocal : la touche ne fait sonner personne, elle joue un son.
      final session = ivr;
      if (session == null || e["callId"] != session.callId) return;
      final url = e["audioUrl"] as String?;
      if (url == null) return;
      session.etape = IvrEtape.lecture;
      session.toucheEnLecture = (e["digit"] as num?)?.toInt();
      // `nomService` d'abord, `label` en repli — le second est le nom du centre
      // vocal, que le serveur envoie précisément pour les touches sans titre.
      session.titreEnLecture =
          IvrOption._texteOuNull(e["nomService"]) ?? e["label"] as String?;
      session.message = null;
      session.envoiEnCours = false;
      notifyListeners();
      DebugOverlay.log("CC ☎️ lecture vocale : $url");
      // ⚠️ EN BOUCLE, sur décision du user (18/08/2026), et la règle vient du
      // SERVEUR (`loop`) plutôt que d'être écrite ici : la changer ne demandera
      // pas un nouvel APK. `playIvrPrompt` remplace ce qui jouait — l'invite
      // d'accueil, ou le son d'une autre touche — par son compteur de
      // génération, donc sans risque de superposition.
      unawaited(RingtoneService.instance
          .playIvrPrompt(url, loop: e["loop"] != false));
    } else if (type == "ivr_record") {
      // Touche 0 d'un centre vocal : l'appelant va dicter une plainte.
      //
      // ⚠️ ON NE DÉMARRE PAS LE MICRO ICI. Le serveur donne le départ, le
      // panneau enchaîne : bip d'abord, enregistrement ensuite. C'est le seul
      // endroit qui sache quand la lecture se termine — le serveur ne connaît
      // ni la durée du fichier ni le temps de mise en cache.
      final session = ivr;
      if (session == null || e["callId"] != session.callId) return;
      session.etape = IvrEtape.enregistrement;
      session.toucheEnLecture = null;
      session.titreEnLecture = null;
      session.bipEnregistrementUrl = e["bipUrl"] as String?;
      final borne = (e["maxMs"] as num?)?.toInt();
      if (borne != null && borne > 0) session.plainteMaxMs = borne;
      session.message = null;
      session.envoiEnCours = false;
      notifyListeners();
      DebugOverlay.log(
          "CC ☎️ plainte vocale — bip ${session.bipEnregistrementUrl ?? "ABSENT"}");
    } else if (type == "ivr_hold") {
      final session = ivr;
      if (session == null || e["callId"] != session.callId) return;
      session.etape = IvrEtape.attente;
      session.serviceChoisi = e["label"] as String?;
      session.nomServiceChoisi = IvrOption._texteOuNull(e["nomService"]);
      session.message = null;
      session.envoiEnCours = false;
      // Départ du minuteur d'attente : ici et nulle part ailleurs, c'est
      // l'instant précis où l'agent commence à sonner.
      session.attenteDepuis = DateTime.now();
      notifyListeners();
      // L'URL est arrivée dès `ivr_menu` : le client a eu toute la durée de
      // l'invite pour la mettre en cache, la musique démarre donc à l'instant
      // de l'appui au lieu de laisser trois secondes de silence.
      final hold = e["holdUrl"] as String? ?? session.holdUrl;
      if (hold != null) {
        unawaited(RingtoneService.instance.playIvrHold(hold, loop: true));
      }
    } else if (type == "ivr_error") {
      final callId = e["callId"] as String?;
      final retry = e["retry"] == true;
      final message =
          e["message"] as String? ?? _trAppel('ivr_standard_failed', "Le standard n'a pas pu aboutir");
      final enCours = ivr;

      /*
       * ⚠️ UN REFUS QUI NE CHANGE RIEN NE DOIT RIEN COUPER (centre vocal).
       *
       * Une touche invalide ou indisponible laisse le serveur EXACTEMENT dans
       * l'état où il était — au menu, ou en train de jouer un son. Couper
       * l'audio et repasser au menu comme pour un centre d'appels ferait deux
       * dégâts : le son en cours s'arrêterait pour une touche qui n'a rien
       * lancé, et le client afficherait une étape que le serveur ne partage
       * pas. Le message s'affiche, et c'est tout.
       *
       * `retry: false` (aucun menu, plafond de lecture atteint) reste traité
       * comme partout ailleurs : c'est une vraie fin.
       */
      final refusSansEffet =
          enCours != null && enCours.vocal && retry && callId == enCours.callId;
      if (!refusSansEffet) await RingtoneService.instance.stopIvr();

      final session = ivr;
      if (refusSansEffet) {
        session!.message = message;
        session.envoiEnCours = false;
        final maj = IvrOption.listeDepuisJson(e["options"]);
        if (maj.isNotEmpty) session.options = maj;
        notifyListeners();
        return;
      }
      if (session == null || callId != session.callId) {
        // Refus AVANT toute session : le centre n'a aucun service joignable.
        lastError = message;
        notifyListeners();
        await hangUp();
        return;
      }
      final options = IvrOption.listeDepuisJson(e["options"]);
      if (options.isNotEmpty) session.options = options;
      session.message = message;
      session.envoiEnCours = false;
      if (retry) {
        // Un agent occupé, absent ou qui refuse ne raccroche PAS au nez de
        // l'appelant : il revient au menu et choisit un autre service. C'est ce
        // que fait un vrai standard.
        session.etape = IvrEtape.menu;
        session.serviceChoisi = null;
        // L'attente est finie : le minuteur s'arrête, il ne doit pas repartir
        // du même point si l'utilisateur choisit un autre service.
        session.attenteDepuis = null;
        notifyListeners();

        // Si tous les agents sont occupés et qu'on a des musiques d'attente (vocal_attente),
        // on les joue en boucle pour faire patienter agréablement l'utilisateur.
        final rawQueue = e["queueUrls"];
        final queueList = rawQueue is List
            ? rawQueue.map((x) => x.toString()).toList()
            : session.queueUrls;
        if (e["code"] == "busy" && queueList.isNotEmpty) {
          DebugOverlay.log(
              "CC ☎️ Musique d'attente en boucle (${queueList.length} titre(s))");
          unawaited(
              RingtoneService.instance.playIvrQueueList(queueList, loop: true));
        }
        return;
      }
      // Fin sans retour possible. Le message reste affiché : le serveur n'envoie
      // volontairement AUCUN `call_ended` avec, sinon l'écran se fermerait dans
      // la même milliseconde et le texte serait illisible. C'est donc à nous de
      // laisser le temps de lire avant de raccrocher.
      notifyListeners();
      _finIvr?.cancel();
      _finIvr = Timer(const Duration(seconds: 4), () {
        if (ivr?.callId == callId) hangUp();
      });
    } else if (type == "queue_rating_available") {
      // Envoyé par le serveur à la clôture d'un appel passé par un centre
      // (voir `handleCallState` de ws-server.mjs), une fois que l'appel a
      // réellement atteint un agent. Arrive quasi toujours APRÈS `_clear()` :
      // notre propre raccrochage nettoie l'état localement avant que le
      // serveur ait fini de traiter l'`ended` qu'on vient de lui envoyer.
      // On garde l'`idHist` sans condition sur l'appel actif ; c'est
      // `ActiveCallScreen` qui décide quand le montrer, après la fermeture
      // de l'écran.
      final idHist = e["idHist"] as String?;
      if (idHist != null) _pendingRatingIdHist = idHist;
    } else if (type == "call_invite_result") {
      // Accusé de réception direct du serveur après un call_invite. C'est le
      // moyen le plus fiable de connaître l'ID de la cible : il arrive même si
      // le broadcast `inviting` est perdu ou traité dans le mauvais ordre.
      final ok = e["ok"] == true;
      final userId = e["userId"] as String?;
      if (!_pendingTransfer && _envoisSansAccuse > 0) {
        _envoisSansAccuse--;
        if (ok && userId != null) _marquerInvitation(userId);
        // Une invitation refusée par le serveur se disait nulle part : celui
        // qui invitait croyait que ça sonnait.
        if (!ok) {
          final texte = _inviteErrorText(e["reason"] as String?);
          WidgetsBinding.instance.addPostFrameCallback((_) => showAppSnackBar(texte));
        }
        notifyListeners();
      }
      if (_pendingTransfer) {
        if (ok && userId != null && userId != myUserId) {
          _transferTargetId = userId;
        } else if (!ok) {
          final reason = e["reason"] as String?;
          cancelTransfer(reason: _inviteErrorText(reason));
        }
        notifyListeners();
      }
    } else if (type == "ws_connected") {
      /*
       * 🔴 LA SOCKET EST REVENUE : ON SE RÉANNONCE DANS L'APPEL.
       *
       * Le serveur tient l'appel ouvert 45 s après la chute d'une socket, mais
       * il ne saura qu'on est revenu que si on le dit — et c'est cette trame
       * qui lève son sursis et prévient le correspondant. Sans elle, l'appel
       * mourrait à l'échéance alors que le réseau est déjà de retour.
       *
       * Le même modèle que les réunions (`meeting_join`), et pour la même
       * raison : c'est idempotent, donc l'envoyer sur une socket qui n'était
       * pas tombée ne coûte rien.
       */
      final enCours = activeCallId;
      if (enCours != null) {
        traceAppel("socket revenue → call_rejoin sur $enCours");
        _rt.sendCallRejoin(enCours);
        // 🔴 31/10/2026 : la socket revient presque toujours parce que le
        // réseau a changé. Les liaisons WebRTC se relancent sans attendre que
        // leur propre état s'en aperçoive — 10 à 30 s d'image figée évitées.
        _mesh?.relancerLesLiaisons();
      }
    } else if (type == "call_rejoined") {
      // Le serveur confirme qu'on est toujours dans l'appel. Rien à reconstruire
      // ici : les sessions WebRTC ne sont pas tombées avec la socket, et si leur
      // chemin réseau a lâché, chacune mène déjà sa propre reprise.
      traceAppel("call_rejoined confirmé par le serveur");
    } else if (type == "call_recording") {
      final callId = e["callId"] as String?;
      final action = e["action"] as String?;
      if (callId != null && action != null) {
        await _surAnnonceEnregistrement(callId, action);
      }
    } else if (type == "call_state") {
      final state = e["state"] as String?;
      final callId = e["callId"] as String?;
      final fromUserId = e["from"] as String?;
      final userId = e["userId"] as String? ?? fromUserId;
      final displayName = e["displayName"] as String?;

      if (callId == null) return;

      // Trace posée AVANT toute garde : c'est le point où l'on saura si
      // l'appelant apprend, ou non, que son correspondant a décroché.
      traceAppel("call_state '$state' de ${userId ?? "?"} — moi=$myUserId, "
          "actif=${callId == activeCallId}, entrant=${callId == incoming?.callId}");

      if (state == "joined" || state == "accepted") {
        // Notre propre identifiant : soit l'écho de notre « joined », soit un
        // autre appareil du même compte qui vient de décrocher — auquel cas il
        // faut couper la sonnerie ici.
        if (userId == myUserId) {
          traceAppel("→ ignore : c'est mon propre identifiant");
          _takenByAnotherDevice(callId);
          return;
        }
        if (callId == activeCallId || callId == incoming?.callId) {
          // Standard : quelqu'un a décroché. La session n'a plus de raison
          // d'être, l'écran redevient un écran d'appel ordinaire — au nom du
          // CENTRE. Le serveur a réécrit `userId` pour nous : le pair qu'on
          // s'apprête à connecter est le centre, jamais l'agent.
          if (ivr != null && callId == ivr!.callId) {
            _finIvr?.cancel();
            _finIvr = null;
            ivr = null;
            unawaited(RingtoneService.instance.stopIvr());
            // ⚠️ LE HAUT-PARLEUR RESTE COMME IL EST. On ne rend pas l'écouteur
            // à la conversation : c'est le choix de l'appelant, pas le nôtre.
          }
          // ⚠️ ATTENDRE la fin de `_onPeerJoined` avant de toucher au tampon.
          // C'est elle qui construit la mesh (`_ensureMesh`) et ouvre la session
          // du pair. Sans `await`, la ligne suivante s'exécutait alors que
          // `_mesh` était encore nul : le tampon était vidé par `remove` puis
          // abandonné faute de mesh où le rejouer, et l'offre SDP disparaissait
          // définitivement. C'est ce qui rendait un sens d'appel systématique-
          // ment muet — l'offreur étant fixé par comparaison d'identifiants,
          // la paire échouait toujours dans le même sens.
          await _onPeerJoined(userId ?? "", displayName);

          // Ne retirer du tampon que ce qu'on est réellement capable de
          // rejouer : si la mesh n'a pas pu être créée (permission refusée,
          // micro indisponible), les signaux restent en attente.
          final mesh = _mesh;
          traceAppel(
              "peer_joined de $userId traite — mesh=${mesh != null ? "pret" : "ABSENT"} tampon=${_signalBuffer[callId]?.length ?? 0} pair(s)");
          if (mesh != null) {
            final bufferedForCall = _signalBuffer.remove(callId);
            for (final peerEntry in bufferedForCall?.entries ??
                const <MapEntry<String, List<Map<String, dynamic>>>>[]) {
              for (final sig in peerEntry.value) {
                await mesh.handleSignal(peerEntry.key, sig);
              }
            }
          }
        }
      } else if (state == "reconnecting" || state == "resumed") {
        // Le pair a perdu (ou retrouvé) sa socket. C'est le serveur qui le dit,
        // et lui seul peut le savoir : une socket tombée ne coupe pas
        // forcément le média tout de suite, l'écran doit pourtant le montrer.
        if (userId == myUserId) return;
        if (callId != activeCallId) return;
        _marqueEnReconnexion(userId, state == "reconnecting");
      } else if (state == "ringing") {
        // L'appelé signale que son écran d'appel est affiché → « En train de sonner ».
        if (userId == myUserId) return;
        if (callId == activeCallId && activeRole == ActiveCallRole.outgoing) {
          remoteRinging = true;
          notifyListeners();
        }
      } else if (state == "locked_elsewhere") {
        // Verrou de conversation : un AUTRE appareil de ce compte a réservé la
        // discussion, et le serveur refuse notre appel sortant.
        //
        // Sans ce cas, l'appel restait à sonner dans le vide jusqu'au délai :
        // le serveur ne le diffusait à personne, et rien ne nous le disait. On
        // raccroche donc tout de suite, avec une raison affichable — c'est la
        // seule façon de comprendre pourquoi ça n'aboutit pas.
        //
        // La réservation ne se périme plus : elle tient jusqu'à ce que le poste
        // qui l'a posée la rende. Inutile de laisser espérer en réessayant.
        if (callId == activeCallId) {
          lastError = _trAppel('call_locked_elsewhere',
              "Cette conversation est réservée par un autre appareil de ce compte");
          notifyListeners();
          await hangUp();
        }
      } else if (state == "inviting") {
        // Un participant invite quelqu'un : l'inviteur mémorise l'identité de
        // l'invité (pour le transfert supervisé).
        if (_pendingTransfer && userId != null && userId != myUserId) {
          _transferTargetId = userId;
        }
        // Qui a fait venir qui. Seul celui qui invite verra le nom de l'invité
        // — voir `_inviteParUserId`.
        if (userId != null && fromUserId != null) {
          _inviteParUserId[userId] = fromUserId;
        }
        // Une place est prise, chez tout le monde (limite de 3 personnes).
        if (userId != null && callId == activeCallId) {
          _marquerInvitation(userId);
          notifyListeners();
        }
      } else if (state == "left" || state == "declined") {
        // L'invité refuse ou part : sa place se libère.
        if (userId != null && userId != myUserId && _invitationsEnCours.containsKey(userId)) {
          _oublierInvitation(userId);
          notifyListeners();
        }
        // Notre propre départ est géré localement dans hangUp — sauf s'il vient
        // d'un autre appareil qui a refusé l'appel pendant qu'on sonne.
        if (userId == myUserId) {
          _takenByAnotherDevice(callId);
          return;
        }
        // Cible du transfert qui refuse/quitte. Le transfert étant en 1-à-1,
        // l'invité qui refuse émet "rejected" ; en groupe il émet "declined".
        // On accepte aussi le cas où on n'a pas encore l'ID cible.
        final isTransferDecline =
            (state == "declined" || state == "rejected") &&
                _pendingTransfer &&
                (_transferTargetId == null || userId == _transferTargetId);
        if (isTransferDecline) {
          cancelTransfer(reason: _trAppel('transfer_refused_word', "Transfert refusé"));
          return;
        }
        // La cible a quitté prématurément après avoir rejoint : on annule.
        if (state == "left" &&
            _pendingTransfer &&
            _transferTargetId != null &&
            userId == _transferTargetId) {
          cancelTransfer(reason: _trAppel('transfer_target_left', "La cible a quitté l'appel"));
          return;
        }
        if (callId == activeCallId && userId != null) {
          _onPeerLeft(userId);
        }
      } else if (state == "rejected" || state == "ended") {
        // « ended » émis par nous-mêmes via hangUp : écho à ignorer. Mais un
        // autre appareil du même compte peut aussi avoir refusé l'appel.
        if (fromUserId == myUserId) {
          _takenByAnotherDevice(callId);
          return;
        }
        final isOurCall = callId == activeCallId ||
            callId == incoming?.callId ||
            (activeCallId == null && activeRole != null);
        if (isOurCall) {
          // Retenus AVANT `_clear`, qui les efface : le repondeur se demande
          // apres, avec l'identifiant et le nom de celui qu'on appelait.
          final etaitSortant = activeRole == ActiveCallRole.outgoing;
          final nomAppele = activePeerName;
          await _stopMesh();
          _signalBuffer.remove(callId);
          // L'identifiant vient de l'événement : le troisième cas de
          // `isOurCall` couvre justement un `activeCallId` déjà nul.
          _clear(idAppel: callId);
          // Personne n'a decroche : son repondeur a peut-etre quelque chose a
          // dire. Non attendu — l'ecran d'appel doit se refermer tout de suite,
          // la feuille s'ouvrira quand la reponse arrivera.
          //
          // ⚠️ `rejected` EST EXCLU : un refus expres n'est pas une absence,
          // et proposer de laisser un message a quelqu'un qui vient de decliner
          // serait deplace. Le serveur le refuserait d'ailleurs — l'appel est
          // alors `DECLINED`, pas `NO_ANSWER`.
          if (etaitSortant && state == "ended") {
            unawaited(_proposerRepondeurApresEchec(callId, nomAppele));
          }
        }
      }
    }
  }

  /// Rend jouable l'accueil que le serveur envoie dans `repondeur_direct`.
  ///
  /// ⚠️ L'URL EST RELATIVE ET LA ROUTE DES MEDIAS EXIGE UN JETON, que le
  /// lecteur audio ne sait pas joindre en en-tete : il passe en parametre,
  /// comme partout ailleurs (sonneries de liste, invites de standard).
  ///
  /// Rend `null` plutot qu'une adresse batie au hasard : sans accueil, la
  /// feuille propose quand meme de laisser un message, ce qui vaut mieux qu'un
  /// lecteur qui tourne dans le vide.
  Future<String?> _accueilJouable(dynamic media) async {
    if (media is! Map) return null;
    final url = media["url"]?.toString();
    if (url == null || url.isEmpty || !url.startsWith("/")) return null;
    final jeton = await TokenStorage().accessToken;
    if (jeton == null || jeton.isEmpty) return null;
    return "${ServerConfig.apiBase}$url?token=$jeton";
  }

  /// Referme la feuille du repondeur.
  ///
  /// C'est le SEUL chemin qui l'efface : `_clear()` ne la touche pas, l'appel
  /// etant deja termine quand elle s'ouvre.
  void fermerRepondeur() {
    if (repondeur == null) return;
    // Le fichier d'accueil n'a plus de raison d'occuper le cache : sans cela,
    // chaque appel manqué y laisserait le sien, que rien ne reprendrait jamais.
    unawaited(PrechargementAccueil.instance.libererAdopte());
    repondeur = null;
    unawaited(RingtoneService.instance.stop());
    notifyListeners();
  }

  /// Depose un message vocal sur l'appel manque.
  ///
  /// [mediaId] designe un media DEJA TELEVERSE : le serveur ne recoit pas
  /// d'octets ici, il rattache un media existant a l'appel.
  ///
  /// ⚠️ LEVE SI LE SERVEUR REFUSE, et l'appelant doit le dire : la personne
  /// a parle, elle ne doit pas croire son message parti. Les refus attendus
  /// portent un code lisible (`CALL_ANSWERED`, `ALREADY_LEFT`, `CALL_TOO_OLD`).
  Future<void> deposerMessage(String mediaId) async {
    final session = repondeur;
    if (session == null) return;
    await _repondeurDepot.deposerMessagerie(
      callId: session.callId,
      mediaId: mediaId,
    );
    session.depose = true;
    notifyListeners();
  }

  /// Apres un appel SANS REPONSE, propose le repondeur s'il y en a un.
  ///
  /// 🔴 CE CHEMIN EST DISTINCT DE `repondeur_direct`, et les deux sont
  /// necessaires. L'absence est decidee AVANT que ca sonne, et le serveur
  /// l'annonce. Le simple « personne n'a decroche » n'est annonce par rien :
  /// au bout de trente secondes le serveur cloture et diffuse `call_state
  /// ended`, sans un mot du repondeur. C'est donc a l'appelant de demander.
  ///
  /// ⚠️ LE SERVEUR SEUL JUGE. On ne verifie ici NI que l'appel etait
  /// sortant, NI qu'il n'a pas ete decroche : la route repond 404 des que l'une
  /// des quatre conditions manque — appel initie par moi, jamais decroche,
  /// recent, et a deux. Refaire ce controle ici en donnerait une seconde
  /// version, qui finirait par diverger.
  ///
  /// ⚠️ NE LEVE JAMAIS : ne pas proposer le repondeur est un repli
  /// acceptable, faire remonter une exception a la fin d'un appel ne l'est pas.
  Future<void> _proposerRepondeurApresEchec(String callId, String? nom) async {
    if (repondeur != null) return;
    final accueil = await _repondeurDepot.accueilDeLAppel(callId);
    if (accueil == null) return;
    // L'ecran a pu repartir dans un autre appel entre-temps : on ne s'y
    // superpose pas.
    if (activeCallId != null || repondeur != null) return;
    /*
     * 🔴 L'ACCUEIL EST DÉJÀ LÀ — il s'est téléchargé pendant les trente
     * secondes de sonnerie. On obtient un FICHIER LOCAL, ce qui change tout au
     * moment de jouer : aucune requête, aucune latence, aucun jeton, donc aucun
     * refus possible. C'est ce qui permet à l'accueil de démarrer sans le
     * silence qu'on prenait pour un bouton en panne.
     *
     * ⚠️ ON N'ATTEND QUE TRÈS PEU ICI : le fichier est normalement arrivé
     * depuis longtemps. Ce court délai ne couvre que le cas d'un serveur qui a
     * répondu au ralenti — au-delà, on retombe sur l'adresse réseau.
     */
    final local = await PrechargementAccueil.instance
        .attendre(callId, _attenteAccueilCourte);
    final jeton = await TokenStorage().accessToken;
    repondeur = SessionRepondeur(
      callId: callId,
      nomCorrespondant: nom ?? "",
      accueilUrl: local ??
          ((jeton == null || jeton.isEmpty)
              ? null
              : "${ServerConfig.apiBase}${accueil.url}?token=$jeton"),
      absence: accueil.absence,
    );
    notifyListeners();
  }

  @override
  void dispose() {
    try {
      WidgetsBinding.instance.removeObserver(this);
    } catch (_) {}
    _sub?.cancel();
    _ringTimeout?.cancel();
    _annulerMinuteurConnexion();
    _stopMesh();
    super.dispose();
  }
}

/// Une sortie audio d'appel, telle que `flutter_webrtc` la nomme sur Android.
class SortieAudio {
  const SortieAudio(this.id, this.nom);

  static const hautParleur = 'speaker';
  static const ecouteur = 'earpiece';
  static const casqueFilaire = 'wired-headset';
  static const bluetooth = 'bluetooth';
  static const connues = {hautParleur, ecouteur, casqueFilaire, bluetooth};

  final String id;

  /// Nom donné par le système — pour le Bluetooth, celui du casque.
  final String nom;

  bool get estUnCasque => id == casqueFilaire || id == bluetooth;
}
