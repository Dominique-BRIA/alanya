import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../core/api_client.dart' show ApiException;
import '../../core/authed_api.dart';
import '../../core/debug_overlay.dart';
import '../../core/partage_ecran.dart';
import 'moteur_media.dart';
import 'qualite_video.dart';
import 'webrtc_group_mesh.dart';
import 'webrtc_peer_session.dart';

typedef PisteDemandee = ({String userId, String nom});

/// `depuis` : l'ouverture de la session d'où vient la piste (serveur du
/// 23/12/2026), `null` avant.
typedef PisteDeSalle = ({String userId, String nom, String genre, int? depuis});

/// CE QUI MANQUE (23/12/2026) : les pistes publiées par ceux qui sont là et
/// qu'on ne reçoit pas, ou qu'on reçoit d'une session remplacée depuis.
List<PisteDemandee> pistesADemander({
  required List<PisteDeSalle> salle,
  required Map<String, Map<String, String>> recues,
  required Map<String, int> depuisRecu,
  required Set<String> presents,
}) =>
    [
      for (final p in salle)
        if (presents.contains(p.userId) &&
            (recues[p.userId]?.containsKey(p.nom) != true ||
                (p.depuis != null &&
                    depuisRecu["${p.userId}/${p.nom}"] != null &&
                    depuisRecu["${p.userId}/${p.nom}"] != p.depuis)))
          (userId: p.userId, nom: p.nom),
    ];

/// Les routes `/api/sfu/...` du serveur, qui seul parle à Cloudflare : le
/// jeton de l'application SFU ne quitte jamais le serveur.
class SfuApi {
  SfuApi(this._api);
  final AuthedApi _api;

  Future<String> creerSession(String salle) async {
    final d = await _api.post("/api/sfu/sessions", {"salle": salle});
    return d["sessionId"] as String;
  }

  /// → la réponse de Cloudflare à notre offre.
  Future<String> publier(String sessionId, String offreSdp, List<Map<String, String>> pistes) async {
    final d = await _api.post("/api/sfu/sessions/$sessionId/publier", {
      "offre": {"type": "offer", "sdp": offreSdp},
      "pistes": pistes,
    });
    return ((d["reponse"] as Map?)?["sdp"] as String?) ?? "";
  }

  /// → l'offre de Cloudflare (ou `null`) et, pour chaque piste, son `mid`.
  Future<({String? offre, List<({String mid, String userId, String nom, int? depuis})> pistes})> recevoir(
    String sessionId,
    List<({String userId, String nom})> pistes,
  ) async {
    final d = await _api.post("/api/sfu/sessions/$sessionId/recevoir", {
      "pistes": [for (final p in pistes) {"userId": p.userId, "nom": p.nom}],
    });
    final offre = (d["offre"] as Map?)?["sdp"] as String?;
    final liste = <({String mid, String userId, String nom, int? depuis})>[];
    for (final p in (d["pistes"] as List?) ?? const []) {
      final m = p as Map;
      liste.add((
        mid: "${m["mid"]}",
        userId: "${m["userId"]}",
        nom: "${m["nom"]}",
        depuis: (m["depuis"] as num?)?.toInt(),
      ));
    }
    return (offre: offre, pistes: liste);
  }

  Future<void> renegocier(String sessionId, String reponseSdp) async {
    await _api.put("/api/sfu/sessions/$sessionId/renegocier", {
      "reponse": {"type": "answer", "sdp": reponseSdp},
    });
  }

  /// → une offre de Cloudflare à laquelle répondre, ou `null`.
  Future<String?> fermer(String sessionId, List<String> mids) async {
    final d = await _api.post("/api/sfu/sessions/$sessionId/fermer", {"mids": mids});
    return (d["offre"] as Map?)?["sdp"] as String?;
  }

  Future<void> raccrocher(String sessionId) async {
    await _api.post("/api/sfu/sessions/$sessionId/fermer", {"tout": true});
  }

  /// Ce que les AUTRES publient déjà dans la salle.
  Future<List<PisteDeSalle>> pistesDeLaSalle(String salle) async {
    final d = await _api.get("/api/sfu/salles/${Uri.encodeComponent(salle)}/pistes");
    return [
      for (final p in (d["pistes"] as List?) ?? const [])
        (
          userId: "${(p as Map)["userId"]}",
          nom: "${p["nom"]}",
          genre: "${p["genre"]}",
          depuis: (p["depuis"] as num?)?.toInt(),
        ),
    ];
  }
}

/// LE MOTEUR SFU (07/11/2026) — le SFU de Cloudflare, pour les appels de
/// groupe et les réunions.
///
/// UNE seule connexion WebRTC, vers Cloudflare :
///  1. on y PUBLIE nos pistes (micro, caméra) : notre offre, sa réponse ;
///  2. le serveur prévient les autres (trame `sfu_pistes`), qui viennent les
///     chercher ; nous faisons de même pour les leurs ([surPistes], et la
///     liste de la salle en arrivant) : Cloudflare rend alors SON offre, à
///     laquelle nous répondons.
///
/// Chaque piste reçue arrive sous un `mid` que le serveur nous a donné avec
/// le nom de son auteur : c'est ce qui rattache chaque voix et chaque image à
/// un participant.
///
/// ⚠️ LES NÉGOCIATIONS PASSENT UNE PAR UNE ([_enFile]). Une connexion WebRTC ne
/// supporte qu'une négociation à la fois : une publication et une réception
/// qui se croisent laisseraient la connexion dans un état incohérent.
///
/// Ce qui ne change pas par rapport au mesh : les petits messages de contrôle
/// (caméra coupée, passage en vidéo) passent toujours par le socket, de pair
/// à pair ([onSendSignal]).
class WebrtcSfu implements MoteurMedia {
  WebrtcSfu({
    required this.myUserId,
    required this.isVideo,
    required this.iceServers,
    required this.salle,
    required this.api,
    required this.onSendSignal,
    required this.onUpdated,
    this.qualite = QualiteVideo.standard,
    MediaStream? fluxInitial,
    this.onPeerLost,
    this.onPeerReconnecting,
    this.onPeerReconnected,
    this.onPeerPassageVideo,
  }) : _local = fluxInitial;

  final String myUserId;
  @override
  bool isVideo;
  final List<Map<String, dynamic>> iceServers;

  /// `call:<id>` ou `meeting:<id>`.
  final String salle;
  final SfuApi api;
  final void Function(String peerId, Map<String, dynamic> signal) onSendSignal;
  final VoidCallback onUpdated;
  final QualiteVideo qualite;
  final void Function(String peerId)? onPeerLost;
  final void Function(String peerId)? onPeerReconnecting;
  final void Function(String peerId)? onPeerReconnected;
  final void Function(String peerId)? onPeerPassageVideo;

  MediaStream? _local;
  RTCPeerConnection? _pc;
  String? _sessionId;
  bool _ferme = false;

  /// Les participants que l'appel nous a présentés ([connectToPeer]).
  final Set<String> _pairs = {};

  /// Ceux qui sont partis ([removePeer]) : on ne va plus chercher leurs pistes.
  final Set<String> _partis = {};

  /// Ce que chacun publie, par nom de piste → genre (« audio », « video »).
  final Map<String, Map<String, String>> _publiees = {};

  /// Les pistes reçues : `mid` → auteur, et auteur → (nom → `mid`).
  final Map<String, String> _auteurDuMid = {};

  /// Pistes arrivées avant qu'on sache à qui elles sont, par `mid`.
  final Map<String, RTCTrackEvent> _sansAuteur = {};
  final Map<String, Map<String, String>> _midsDe = {};

  /// Le flux affiché pour chacun : celui qui porte sa vidéo s'il en a une.
  final Map<String, MediaStream> _flux = {};
  final Map<String, MediaStream> _fluxAudio = {};
  final Map<String, bool> _cameraDistante = {};

  /// Les noms des pistes que nous publions (uniques dans notre session).
  final Set<String> _nosPistes = {};
  int _numeroPiste = 0;

  bool _micEnabled = true;
  bool _cameraEnabled = true;
  bool _connexionFaible = false;
  int _reprises = 0;

  /// Attente avant de redemander ce qui manque, puis le contrôle ordinaire.
  static const _delaisReprise = [1, 2, 4, 8, 10];
  static const _controle = Duration(seconds: 10);

  /// Échecs de suite (réseau, refus) avant de rouvrir toute la connexion.
  static const _echecsAvantReprise = 4;

  final Map<String, int> _depuisRecu = {};

  /// Ceux dont le flux affiché vient d'une réception close (reprise de la
  /// connexion, participant reconnecté) : la prochaine piste repart d'un flux
  /// neuf. Une piste neuve peut porter l'identifiant de l'ancienne, terminée ;
  /// rangée dans le même flux, elle passait pour déjà là et l'image restait
  /// morte.
  final List<MediaStream> _fluxFinis = [];

  /// L'ancienne connexion, et l'ancienne image de chacun, restent ouvertes le
  /// temps que la neuve soit vraiment là.
  static const _relais = Duration(seconds: 8);
  final Map<PisteDemandee, String> _remplacees = {};
  ({RTCPeerConnection pc, String? session})? _reserve;
  Future<void> _rangement = Future.value();
  Timer? _minuteur;
  int _essais = 0;

  /// Qui montre une image (caméra ouverte, écran partagé) ; nul : inconnu.
  Set<String>? _imagesAttendues;
  int _paquetsVideo = -1;
  int _echecs = 0;

  Future<void> _file = Future.value();

  // ── Ce que voient les contrôleurs ─────────────────────────────────────────

  @override
  MediaStream? get localStream => _local;
  @override
  Map<String, MediaStream> get remoteStreams => Map.unmodifiable(_flux);
  @override
  int get connectedCount => _flux.length;
  @override
  Set<String> get peerIds => {..._pairs, ..._flux.keys};
  @override
  bool get micEnabled => _micEnabled;
  @override
  bool get cameraEnabled => _cameraEnabled;
  @override
  bool get aUneCamera => _local?.getVideoTracks().isNotEmpty ?? false;
  @override
  bool get connexionFaible => _connexionFaible;
  @override
  bool cameraDistanteActive(String peerId) => _cameraDistante[peerId] ?? true;

  /// Les petits messages de contrôle vont à tous ceux qu'on connaît.
  Set<String> get _destinataires => {..._pairs, ..._publiees.keys}..remove(myUserId);

  // ── File des négociations ─────────────────────────────────────────────────

  Future<T> _enFile<T>(Future<T> Function() operation) {
    final fait = Completer<T>();
    _file = _file.then((_) async {
      try {
        fait.complete(await operation());
      } catch (e, pile) {
        fait.completeError(e, pile);
      }
    });
    return fait.future;
  }

  // ── Média local ───────────────────────────────────────────────────────────

  static const _contraintesAudio = {
    "echoCancellation": true,
    "noiseSuppression": true,
    "autoGainControl": true,
  };

  /// Ouvre le micro (et la caméra en vidéo), puis la connexion au SFU, où nos
  /// pistes sont publiées. Une erreur remonte : le contrôleur la traite comme
  /// un échec du mesh (« Connexion WebRTC impossible »).
  @override
  Future<void> ensureLocal() async {
    final deja = _local;
    if (deja != null && deja.getAudioTracks().isEmpty) {
      // L'aperçu de l'appel entrant n'a ouvert que la caméra.
      try {
        final audio = await navigator.mediaDevices.getUserMedia({"audio": _contraintesAudio, "video": false});
        for (final t in audio.getAudioTracks()) {
          await deja.addTrack(t);
        }
      } catch (e) {
        traceAppel("SFU : micro non ajouté à l'aperçu ($e) → flux rouvert");
        for (final t in deja.getTracks()) {
          await t.stop();
        }
        await deja.dispose();
        _local = null;
      }
    }
    _local ??= await navigator.mediaDevices.getUserMedia({
      "audio": _contraintesAudio,
      "video": isVideo ? WebrtcGroupMesh.contraintesVideo(qualite) : false,
    });
    onUpdated();
    if (_pc != null) return;
    // Le micro (et la caméra) sont ouverts : c'est ce que l'appelant attend.
    // Le relais injoignable un instant ne fait plus échouer l'entrée, on
    // réessaie seul (23/12/2026).
    try {
      await _enFile(_connecter);
    } catch (e) {
      traceAppel("SFU : connexion impossible, nouvel essai ($e)");
      _connexionFaible = true;
      onUpdated();
      if (_minuteur == null) _bientot();
    }
  }

  // ── Ce qui manque est redemandé (23/12/2026) ──────────────────────────────

  void _planifier(Duration delai) {
    _minuteur?.cancel();
    _minuteur = _ferme ? null : Timer(delai, () => unawaited(_verifier()));
  }

  /// QUI DOIT ÊTRE VU (23/12/2026). Une caméra fermée peut avoir une ligne que
  /// le relais refuse : la redemander sans fin faisait passer TOUS les essais à
  /// dix secondes, y compris pour ceux qui filment. Elle ne compte plus comme
  /// un manque ; et dès qu'une image s'ouvre, on va la chercher tout de suite.
  void definirImagesAttendues(Set<String>? ids) {
    final avant = _imagesAttendues;
    final attendues = ids?.where((id) => id != myUserId).toSet();
    _imagesAttendues = attendues;
    if (attendues == null || _pc == null) return;
    final nouvelles = attendues.difference(avant ?? const {});
    if (nouvelles.any((id) => !_recoitImage(id))) {
      _essais = 0;
      _planifier(const Duration(milliseconds: 100));
    }
  }

  bool _recoitImage(String userId) =>
      _midsDe[userId]?.keys.any((nom) => _publiees[userId]?[nom] == "video") ?? false;

  bool _indispensable(PisteDemandee p) =>
      _publiees[p.userId]?[p.nom] != "video" ||
      (_imagesAttendues?.contains(p.userId) ?? true);

  /// MON image part-elle ? Nul : pas encore de quoi le dire. Aucun paquet entre
  /// deux lectures, c'est une ligne muette : le relais la refuse alors à tout
  /// nouveau venu, qui ne voit que ma photo.
  Future<bool?> envoieVideo() async {
    final pc = _pc;
    if (pc == null ||
        pc.connectionState != RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
      _paquetsVideo = -1;
      return null;
    }
    var paquets = 0;
    for (final r in await pc.getStats()) {
      if (r.type != 'outbound-rtp') continue;
      if ((r.values['kind'] ?? r.values['mediaType']) != 'video') continue;
      paquets += (r.values['packetsSent'] as num?)?.toInt() ?? 0;
    }
    final avant = _paquetsVideo;
    _paquetsVideo = paquets;
    return avant < 0 ? null : paquets != avant;
  }

  /// L'écran partagé, à la place de la caméra tant qu'il n'est pas nul.
  MediaStreamTrack? _ecran;

  /// Ce que notre ligne vidéo doit porter : l'écran, sinon la caméra.
  MediaStreamTrack? get _image => _ecran ?? _local?.getVideoTracks().firstOrNull;

  @override
  Future<void> definirEcran(MediaStreamTrack? ecran) {
    // Posé tout de suite : une connexion qui se rouvre entre-temps publiera
    // déjà la bonne image.
    _ecran = ecran;
    return _enFile(() async {
      final pc = _pc;
      if (pc == null) return;
      final image = _image;
      RTCRtpSender? emetteur;
      for (final s in await pc.getSenders()) {
        if (s.track?.kind == "video") emetteur = s;
      }
      if (emetteur != null) {
        if (emetteur.track?.id != image?.id) await emetteur.replaceTrack(image);
        await _reglerEmission();
      } else if (image != null) {
        await _publierLocal([image]);
      }
    });
  }

  /// Rouvre la caméra et la remet sur la même ligne. L'ancienne est fermée
  /// D'ABORD : Android refuse d'ouvrir deux fois le même objectif.
  Future<void> rouvrirCamera() => _enFile(() async {
        final pc = _pc;
        final local = _local;
        if (pc == null || local == null || _ecran != null) return;
        final anciennes = local.getVideoTracks().toList();
        RTCRtpSender? emetteur;
        for (final s in await pc.getSenders()) {
          if (s.track?.kind == "video") emetteur = s;
        }
        for (final t in anciennes) {
          await local.removeTrack(t);
          await t.stop();
        }
        final flux = await navigator.mediaDevices
            .getUserMedia({"audio": false, "video": WebrtcGroupMesh.contraintesVideo(qualite)});
        final neuve = flux.getVideoTracks().first;
        await local.addTrack(neuve);
        if (emetteur != null) {
          await emetteur.replaceTrack(neuve);
        } else {
          await _publierLocal([neuve]);
        }
        onUpdated();
      });

  /// Rouvre toute la connexion et republie : le dernier recours.
  void republier() {
    _reprises = 0;
    _paquetsVideo = -1;
    unawaited(_reprendre());
  }

  void _bientot() {
    final rang = _essais < _delaisReprise.length ? _essais : _delaisReprise.length - 1;
    _essais++;
    _planifier(Duration(seconds: _delaisReprise[rang]));
  }

  /// Compare ce que la salle publie à ce qu'on reçoit, et va chercher le reste.
  ///
  /// 🐛 Une réception refusée (le nouveau venu est annoncé avant que sa
  /// connexion soit prête), une requête coupée ou une annonce perdue n'étaient
  /// JAMAIS rejouées : l'image et la voix manquaient jusqu'à ce qu'on sorte et
  /// revienne, et ceux qui étaient déjà là y perdaient plus souvent que le
  /// dernier entré.
  Future<void> _verifier() async {
    if (_ferme) return;
    try {
      final pc = _pc;
      if (pc == null) {
        // `_connecter` va chercher tout le monde et programme la suite.
        await _enFile(_connecter);
        return;
      }
      if (pc.connectionState == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _reprises = 0;
        await _reprendre();
        return;
      }
      final liste = await api.pistesDeLaSalle(salle);
      await _enFile(() async {
        final manquent = pistesADemander(
            salle: liste, recues: _midsDe, depuisRecu: _depuisRecu, presents: _pairs);
        for (final p in liste) {
          _publiees.putIfAbsent(p.userId, () => {})[p.nom] = p.genre;
        }
        if (manquent.isNotEmpty) {
          _mettreDeCote(manquent);
          if (!await _demander(manquent)) return;
        }
        _essais = 0;
        _planifier(_controle);
      });
    } catch (e) {
      traceAppel("SFU : contrôle impossible, nouvel essai ($e)");
      _bientot();
    }
  }

  /// Reçoit [pistes] ; faux s'il en manque, et un nouvel essai est programmé.
  Future<bool> _demander(List<PisteDemandee> pistes) async {
    if (_pc == null || pistes.isEmpty) return true;
    try {
      await _recevoir(pistes);
      _echecs = 0;
    } catch (e) {
      traceAppel("SFU : réception impossible ($e)");
      _echecs++;
      // Le serveur dit cette connexion perdue : inutile d'insister dessus.
      final perdue = e is ApiException && e.code == "SFU_SESSION_A_ROUVRIR";
      if (perdue || _echecs >= _echecsAvantReprise) {
        _echecs = 0;
        _reprises = 0;
        unawaited(_reprendre());
        return false;
      }
    }
    _fermerRemplacees();
    final complet = pistes.every(
        (p) => _midsDe[p.userId]?.containsKey(p.nom) == true || !_indispensable(p));
    if (!complet) {
      traceAppel("SFU : des pistes manquent, nouvel essai");
      _bientot();
    }
    return complet;
  }

  /// Marque ces pistes à redemander ; l'ancienne reste à l'écran d'ici là.
  void _mettreDeCote(List<PisteDemandee> pistes) {
    for (final p in pistes) {
      final mid = _midsDe[p.userId]?.remove(p.nom);
      if (mid != null) _remplacees.putIfAbsent(p, () => mid);
    }
  }

  void _fermerRemplacees() {
    final mids = <String>[];
    _remplacees.removeWhere((p, mid) {
      if (_midsDe[p.userId]?.containsKey(p.nom) != true) return false;
      mids.add(mid);
      return true;
    });
    if (mids.isEmpty) return;
    final pc = _pc;
    Timer(_relais, () {
      if (_ferme || !identical(pc, _pc)) return;
      for (final m in mids) {
        _auteurDuMid.remove(m);
      }
      unawaited(_enFile(() => _fermerMids(mids)));
    });
  }

  /// La réponse à l'offre du relais : perdue, la connexion resterait bancale.
  Future<void> _repondre(RTCPeerConnection pc, String sessionId, String offre) async {
    try {
      await pc.setRemoteDescription(RTCSessionDescription(offre, "offer"));
      final reponse = await pc.createAnswer();
      await pc.setLocalDescription(reponse);
      for (var essai = 0;; essai++) {
        try {
          await api.renegocier(sessionId, reponse.sdp ?? "");
          return;
        } catch (_) {
          if (essai >= 2 || _ferme) rethrow;
          await Future<void>.delayed(Duration(milliseconds: 500 * (essai + 1)));
        }
      }
    } catch (_) {
      // Les deux côtés ne sont plus d'accord : seule une connexion neuve répare.
      if (!_ferme && identical(pc, _pc)) unawaited(_reprendre());
      rethrow;
    }
  }

  /// ON OUVRE LA NEUVE AVANT DE FERMER L'ANCIENNE (24/12/2026).
  ///
  /// 🐛 Rouvrir sa connexion pour réparer sa RÉCEPTION coupait aussi son ENVOI :
  /// son image, qui marchait, disparaissait chez tous les autres. Tant qu'elle
  /// tient, l'ancienne continue d'envoyer pendant que la neuve se met en place.
  void _oublierConnexion() {
    final pc = _pc;
    final session = _sessionId;
    if (pc != null &&
        _reserve == null &&
        pc.connectionState == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
      _reserve = (pc: pc, session: session);
    } else {
      _fermerConnexion(pc, session);
    }
    _pc = null;
    _sessionId = null;
    _auteurDuMid.clear();
    _sansAuteur.clear();
    _midsDe.clear();
    _remplacees.clear();
    _depuisRecu.clear();
    _nosPistes.clear();
  }

  void _fermerConnexion(RTCPeerConnection? pc, String? session) {
    if (pc != null) unawaited(pc.close().catchError((_) {}));
    if (session != null) unawaited(api.raccrocher(session).catchError((_) {}));
  }

  void _fermerReserve({bool toutDeSuite = false}) {
    final reserve = _reserve;
    if (reserve == null) return;
    void fermer() {
      if (!identical(_reserve?.pc, reserve.pc)) return;
      _reserve = null;
      _fermerConnexion(reserve.pc, reserve.session);
    }

    if (toutDeSuite) return fermer();
    Timer(_relais, fermer);
  }

  Future<void> _connecter() async {
    if (_ferme || _pc != null) return;
    final sessionId = await api.creerSession(salle);
    final raw = iceServers.isNotEmpty ? iceServers : WebrtcPeerSession.fallbackIce;
    final pc = await createPeerConnection({
      // Le STUN de Cloudflare d'abord : c'est vers son réseau que l'on va.
      "iceServers": [
        {"urls": "stun:stun.cloudflare.com:3478"},
        ...WebrtcPeerSession.normalizeIceServers(raw),
      ],
      "bundlePolicy": "max-bundle",
      "rtcpMuxPolicy": "require",
      "sdpSemantics": "unified-plan",
    });
    pc.onTrack = (e) => _surPisteRecue(pc, e);
    pc.onConnectionState = (etat) {
      // L'ancienne, fermée après coup, ne doit pas déclencher une reprise.
      if (identical(pc, _pc)) _surEtatConnexion(etat);
    };
    _pc = pc;
    _sessionId = sessionId;
    traceAppel("SFU : session ouverte pour $salle");

    final local = _local;
    if (local != null) {
      try {
        final image = _image;
        await _publierLocal([...local.getAudioTracks(), if (image != null) image]);
      } catch (_) {
        // À moitié ouverte, elle bloquait tout nouvel essai (`_pc` posé).
        _oublierConnexion();
        rethrow;
      }
    }
    _fermerReserve();
    // Ceux qui publient déjà : personne ne nous les annoncera.
    try {
      final deja = await api.pistesDeLaSalle(salle);
      for (final p in deja) {
        _publiees.putIfAbsent(p.userId, () => {})[p.nom] = p.genre;
      }
      final aRecevoir = [
        for (final p in deja)
          if (!_partis.contains(p.userId)) (userId: p.userId, nom: p.nom),
      ];
      if (aRecevoir.isNotEmpty && !await _demander(aRecevoir)) return;
      _essais = 0;
      _planifier(_controle);
    } catch (e) {
      traceAppel("SFU : pistes de la salle illisibles ($e)");
      _bientot();
    }
  }

  /// Publie [pistes] : une transceiver « envoi seul » chacune, notre offre,
  /// la réponse de Cloudflare.
  Future<void> _publierLocal(List<MediaStreamTrack> pistes) async {
    final pc = _pc;
    final sessionId = _sessionId;
    final local = _local;
    if (pc == null || sessionId == null || local == null || pistes.isEmpty) return;

    final noms = <String, String>{}; // id de la piste → nom publié
    for (final t in pistes) {
      await pc.addTransceiver(
        track: t,
        kind: t.kind == "video" ? RTCRtpMediaType.RTCRtpMediaTypeVideo : RTCRtpMediaType.RTCRtpMediaTypeAudio,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.SendOnly, streams: [local]),
      );
      final base = t.kind == "video" ? "video" : "audio";
      var nom = base;
      while (_nosPistes.contains(nom)) {
        nom = "$base${++_numeroPiste}";
      }
      _nosPistes.add(nom);
      noms[t.id ?? nom] = nom;
    }
    // 🐛 `{}` ET NON RIEN (24/12/2026). Sans options, le module demande « recevoir
    // un son et une image » : deux lignes vides s'ouvraient, sans auteur connu.
    // Le relais y rangeait ensuite la voix et l'image de ceux qui étaient déjà
    // là, et la ligne étant déjà ouverte, plus rien ne nous l'annonçait : celui
    // qui entrait ne voyait que leurs photos, écran partagé compris.
    final offre = await pc.createOffer(const <String, dynamic>{});
    await pc.setLocalDescription(offre);

    final declarees = <Map<String, String>>[];
    for (final tr in await pc.getTransceivers()) {
      final piste = tr.sender.track;
      final nom = piste == null ? null : noms[piste.id];
      if (nom == null || tr.mid.isEmpty) continue;
      declarees.add({"mid": tr.mid, "nom": nom, "genre": piste!.kind == "video" ? "video" : "audio"});
    }
    final locale = await pc.getLocalDescription();
    final reponse = await api.publier(sessionId, locale?.sdp ?? offre.sdp ?? "", declarees);
    await pc.setRemoteDescription(RTCSessionDescription(reponse, "answer"));
    await _reglerEmission();
    traceAppel("SFU : publié ${declarees.map((d) => d["nom"]).join(", ")}");
  }

  /// Son prioritaire, vidéo plafonnée à la qualité de l'appel — comme le mesh.
  Future<void> _reglerEmission() async {
    final pc = _pc;
    if (pc == null) return;
    try {
      for (final emetteur in await pc.getSenders()) {
        final nature = emetteur.track?.kind;
        if (nature == null) continue;
        final parametres = emetteur.parameters;
        if (parametres.encodings == null || parametres.encodings!.isEmpty) {
          parametres.encodings = [RTCRtpEncoding()];
        }
        for (final e in parametres.encodings!) {
          if (nature == "audio") {
            e.priority = RTCPriorityType.high;
            e.networkPriority = RTCPriorityType.high;
          } else {
            e.maxBitrate = qualite.debitMax;
            e.maxFramerate = qualite.cadence;
            e.scaleResolutionDownBy = 1;
            e.priority = RTCPriorityType.low;
            e.networkPriority = RTCPriorityType.low;
          }
        }
        if (nature == "video") {
          parametres.degradationPreference = RTCDegradationPreference.BALANCED;
          if (_ecran != null) PartageEcran.reglerEncodage(parametres);
        }
        await emetteur.setParameters(parametres);
      }
    } catch (e) {
      traceAppel("SFU : réglage de l'émission impossible — $e");
    }
  }

  /// Va chercher [pistes] chez Cloudflare. Les `mid` sont notés AVANT
  /// d'appliquer l'offre : les pistes arrivent pendant `setRemoteDescription`.
  Future<void> _recevoir(List<({String userId, String nom})> pistes) async {
    final pc = _pc;
    final sessionId = _sessionId;
    if (pc == null || sessionId == null || pistes.isEmpty) return;
    final r = await api.recevoir(sessionId, pistes);
    for (final p in r.pistes) {
      _auteurDuMid[p.mid] = p.userId;
      _midsDe.putIfAbsent(p.userId, () => {})[p.nom] = p.mid;
      final depuis = p.depuis;
      if (depuis == null) {
        _depuisRecu.remove("${p.userId}/${p.nom}");
      } else {
        _depuisRecu["${p.userId}/${p.nom}"] = depuis;
      }
    }
    final offre = r.offre;
    if (offre == null) return;
    await _repondre(pc, sessionId, offre);
    // Une ligne ouverte avant qu'on sache à qui elle servirait : son arrivée ne
    // sera plus annoncée, on la range maintenant.
    for (final p in r.pistes) {
      final e = _sansAuteur.remove(p.mid);
      if (e != null) unawaited(_poserQuandPrete(pc, p.mid, p.userId, e));
    }
    traceAppel("SFU : reçu ${r.pistes.map((p) => "${p.userId}/${p.nom}").join(", ")}");
  }

  void _surPisteRecue(RTCPeerConnection pc, RTCTrackEvent e) {
    final mid = e.transceiver?.mid;
    final auteur = mid == null ? null : _auteurDuMid[mid];
    if (mid == null || auteur == null) {
      traceAppel("SFU : piste reçue sans auteur connu (mid=$mid)");
      if (mid != null) _sansAuteur[mid] = e;
      return;
    }
    _sansAuteur.remove(mid);
    unawaited(_poserQuandPrete(pc, mid, auteur, e));
  }

  /// Une image s'affiche déjà : on ne la remplace que par une image qui arrive
  /// vraiment, sans quoi la photo clignoterait entre les deux (24/12/2026).
  Future<void> _poserQuandPrete(
      RTCPeerConnection pc, String mid, String auteur, RTCTrackEvent e) async {
    final genre = e.track.kind;
    if (_flux[auteur]?.getTracks().any((t) => t.kind == genre) ?? false) {
      final limite = DateTime.now().add(_relais - const Duration(seconds: 1));
      while (DateTime.now().isBefore(limite) && !_ferme && identical(pc, _pc)) {
        if (await _arrive(pc, mid, genre)) break;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
    // Une à la fois : la voix et l'image d'une même personne arrivent ensemble.
    _rangement = _rangement.then((_) async {
      if (_ferme || !identical(pc, _pc) || _auteurDuMid[mid] != auteur) return;
      try {
        await _rangerPiste(auteur, e.track, e.streams);
      } catch (e) {
        traceAppel("SFU : piste de $auteur non rangée ($e)");
      }
    });
  }

  Future<bool> _arrive(RTCPeerConnection pc, String mid, String? genre) async {
    try {
      for (final r in await pc.getStats()) {
        if (r.type != 'inbound-rtp' || "${r.values['mid']}" != mid) continue;
        final n = r.values[genre == "video" ? 'framesDecoded' : 'packetsReceived'];
        return n is num && n > 0;
      }
    } catch (_) {}
    return false;
  }

  /// Range la piste de [auteur] dans SON flux. Cloudflare peut livrer la voix
  /// et l'image d'une même personne dans deux flux distincts : on les réunit,
  /// pour que l'écran n'ait qu'un flux par participant, comme en mesh.
  Future<void> _rangerPiste(String auteur, MediaStreamTrack piste, List<MediaStream> flux) async {
    final actuel = _flux[auteur];
    // La voix et l'image d'un même flux arrivent en deux annonces : à la seconde,
    // la piste y est déjà. La « remplacer » par elle-même couperait la voix.
    if (actuel != null &&
        flux.any((f) => f.id == actuel.id && f.ownerTag == actuel.ownerTag) &&
        actuel.getTracks().any((t) => t.id == piste.id)) {
      onPeerReconnected?.call(auteur);
      onUpdated();
      return;
    }
    final remplacees =
        actuel?.getTracks().where((t) => t.kind == piste.kind).toList() ?? const <MediaStreamTrack>[];
    try {
      if (actuel == null) {
        final cible = flux.isNotEmpty ? flux.first : await createLocalMediaStream("sfu-$auteur");
        _flux[auteur] = cible;
        if (!cible.getTracks().any((t) => t.id == piste.id)) await cible.addTrack(piste);
      } else if (remplacees.isEmpty) {
        await actuel.addTrack(piste);
      } else {
        // UN FLUX NEUF : la piste neuve peut porter l'identifiant de
        // l'ancienne, terminée. Dans le même flux, elle passait pour déjà là et
        // l'image restait morte. L'autre piste (voix ou image) est reprise.
        final neuf = await createLocalMediaStream("sfu-$auteur");
        for (final t in actuel.getTracks()) {
          if (t.kind != piste.kind) await neuf.addTrack(t);
        }
        await neuf.addTrack(piste);
        _flux[auteur] = neuf;
        _fluxFinis.add(actuel);
      }
    } catch (e) {
      // Certaines versions refusent d'ajouter une piste distante à un flux
      // créé localement : on garde alors un flux par genre.
      traceAppel("SFU : piste ${piste.kind} de $auteur gardée à part ($e)");
      if (piste.kind == "audio") {
        if (flux.isNotEmpty) _fluxAudio[auteur] = flux.first;
      } else if (flux.isNotEmpty) {
        _flux[auteur] = flux.first;
      }
    }
    // Le téléphone joue TOUTES les voix qu'il reçoit : l'ancienne, encore
    // ouverte quelques secondes, ferait entendre la personne en double.
    for (final t in remplacees) {
      if (t.kind == "audio" && !identical(t, piste)) t.enabled = false;
    }
    onPeerReconnected?.call(auteur);
    onUpdated();
  }

  void _surEtatConnexion(RTCPeerConnectionState etat) {
    traceAppel("SFU : connexion $etat");
    switch (etat) {
      case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
        _reprises = 0;
        if (_connexionFaible) {
          _connexionFaible = false;
          for (final p in _destinataires) {
            onPeerReconnected?.call(p);
          }
          onUpdated();
        }
      case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
        _connexionFaible = true;
        for (final p in _destinataires) {
          onPeerReconnecting?.call(p);
        }
        onUpdated();
      case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
        unawaited(_reprendre());
      default:
        break;
    }
  }

  /// La connexion au SFU est perdue : on en ouvre une nouvelle, on republie
  /// et l'on va rechercher les pistes de chacun. Trois essais, puis l'appel
  /// est déclaré perdu pour tous.
  Future<void> _reprendre() async {
    if (_ferme) return;
    if (_reprises >= 3) {
      for (final p in _destinataires) {
        onPeerLost?.call(p);
      }
      return;
    }
    _reprises++;
    _connexionFaible = true;
    for (final p in _destinataires) {
      onPeerReconnecting?.call(p);
    }
    onUpdated();
    await _enFile(() async {
      _oublierConnexion();
      try {
        await _connecter();
      } catch (e) {
        traceAppel("SFU : reprise $_reprises impossible ($e)");
        _bientot();
      }
    });
  }

  // ── Participants ──────────────────────────────────────────────────────────

  @override
  Future<void> connectToPeer(String peerId, {required bool asOfferer}) async {
    if (peerId == myUserId) return;
    final nouveau = _pairs.add(peerId);
    final revenu = _partis.remove(peerId);
    await ensureLocal();
    // Décroché caméra coupée : le nouveau venu doit le savoir tout de suite.
    if (nouveau && isVideo && !_cameraEnabled) {
      onSendSignal(peerId, {"kind": "camera_state", "enabled": false});
    }
    // Revenu après un départ : ses pistes ont pu être annoncées pendant son
    // absence, on va les chercher.
    final connues = _publiees[peerId];
    if (revenu && connues != null && connues.isNotEmpty) {
      await _enFile(() => _demander([for (final nom in connues.keys) (userId: peerId, nom: nom)]));
    }
  }

  /// Trame `sfu_pistes` : [userId] vient de publier des pistes dans [salle].
  /// Une nouvelle annonce remplace la précédente (il a pu se reconnecter avec
  /// une nouvelle session) : les anciennes réceptions sont fermées d'abord.
  Future<void> surPistes(Map<String, dynamic> trame) async {
    if (_ferme || trame["salle"] != salle) return;
    final auteur = "${trame["userId"]}";
    if (auteur.isEmpty || auteur == myUserId) return;
    final pistes = <({String userId, String nom})>[];
    for (final p in (trame["pistes"] as List?) ?? const []) {
      final m = p as Map;
      final nom = "${m["nom"]}";
      _publiees.putIfAbsent(auteur, () => {})[nom] = "${m["genre"]}";
      pistes.add((userId: auteur, nom: nom));
    }
    if (pistes.isEmpty || _partis.contains(auteur)) return;
    await _enFile(() async {
      _mettreDeCote(pistes);
      await _demander(pistes);
    });
  }

  Future<void> _fermerMids(List<String> mids) async {
    final pc = _pc;
    final sessionId = _sessionId;
    if (pc == null || sessionId == null || mids.isEmpty) return;
    try {
      final offre = await api.fermer(sessionId, mids);
      if (offre != null) await _repondre(pc, sessionId, offre);
    } catch (e) {
      traceAppel("SFU : fermeture de pistes impossible ($e)");
    }
  }

  @override
  Future<void> handleSignal(String fromPeerId, Map<String, dynamic> signal) async {
    switch (signal["kind"]) {
      case "camera_state":
        _cameraDistante[fromPeerId] = signal["enabled"] != false;
        onUpdated();
      case "video_upgrade":
        onPeerPassageVideo?.call(fromPeerId);
      default:
        // Offre, réponse, candidat ICE : rien de pair à pair en SFU.
        break;
    }
  }

  @override
  Future<void> removePeer(String peerId) async {
    _pairs.remove(peerId);
    _partis.add(peerId);
    _cameraDistante.remove(peerId);
    final flux = _flux.remove(peerId);
    _fluxAudio.remove(peerId);
    final mids = [...?_midsDe.remove(peerId)?.values];
    _remplacees.removeWhere((p, mid) {
      if (p.userId == peerId) mids.add(mid);
      return p.userId == peerId;
    });
    for (final m in mids) {
      _auteurDuMid.remove(m);
    }
    onUpdated();
    if (flux != null && flux.id.startsWith("sfu-")) {
      unawaited(flux.dispose().catchError((_) {}));
    }
    if (mids.isNotEmpty) await _enFile(() => _fermerMids(mids));
  }

  // ── Contrôles locaux ──────────────────────────────────────────────────────

  @override
  void setMic(bool on) {
    _micEnabled = on;
    for (final t in _local?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = on;
    }
    onUpdated();
  }

  @override
  void setCamera(bool on) {
    _cameraEnabled = on;
    for (final t in _local?.getVideoTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = on;
    }
    envoyerEtatCamera(on);
    onUpdated();
  }

  @override
  Future<void> switchCamera() async {
    final pistes = _local?.getVideoTracks() ?? <MediaStreamTrack>[];
    if (pistes.isEmpty) return;
    await Helper.switchCamera(pistes.first);
  }

  @override
  void envoyerEtatCamera(bool active) {
    for (final p in _destinataires) {
      onSendSignal(p, {"kind": "camera_state", "enabled": active});
    }
  }

  @override
  void suspendreVideoLocale(bool suspendue) {
    for (final t in _local?.getVideoTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = !suspendue;
    }
  }

  @override
  Future<void> rafraichirVideoLocale() async {
    final pistes = _local?.getVideoTracks() ?? const <MediaStreamTrack>[];
    for (final t in pistes) {
      t.enabled = false;
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    for (final t in pistes) {
      t.enabled = true;
    }
  }

  /// Passe en vidéo : la caméra est ouverte et PUBLIÉE comme une piste de
  /// plus ; les autres la reçoivent par la trame `sfu_pistes`.
  @override
  Future<void> passerEnVideo({required bool camera, bool annoncer = false}) async {
    isVideo = true;
    final local = _local;
    if (!camera || local == null) {
      _cameraEnabled = false;
      onUpdated();
      return;
    }
    var piste = local.getVideoTracks().isEmpty ? null : local.getVideoTracks().first;
    if (piste == null) {
      final fluxCamera = await navigator.mediaDevices
          .getUserMedia({"audio": false, "video": WebrtcGroupMesh.contraintesVideo(qualite)});
      piste = fluxCamera.getVideoTracks().first;
      await local.addTrack(piste);
      if (annoncer) {
        for (final p in _destinataires) {
          onSendSignal(p, {"kind": "video_upgrade"});
        }
      }
      final nouvelle = piste;
      await _enFile(() => _publierLocal([nouvelle]));
    }
    piste.enabled = true;
    _cameraEnabled = true;
    envoyerEtatCamera(true);
    onUpdated();
  }

  @override
  void relancerLesLiaisons() {
    // Le réseau a changé : une relance ICE ne suffit pas toujours vers un
    // SFU, on rouvre la connexion — sauf si elle tient encore.
    final etat = _pc?.connectionState;
    if (etat == RTCPeerConnectionState.RTCPeerConnectionStateConnected) return;
    unawaited(_reprendre());
  }

  // ── Qui parle ─────────────────────────────────────────────────────────────

  @override
  Future<Map<String, double>?> niveauxAudio(String moiCle) async {
    final pc = _pc;
    if (pc == null) return null;
    final niveaux = <String, double>{};
    final rapports = await pc.getStats();
    for (final r in rapports) {
      final v = r.values;
      if (v['kind'] != 'audio') continue;
      final niveau = (v['audioLevel'] as num?)?.toDouble();
      if (niveau == null) continue;
      if (r.type == 'inbound-rtp') {
        final auteur = _auteurDuMid["${v['mid']}"];
        if (auteur != null) niveaux[auteur] = niveau;
      } else if (r.type == 'media-source') {
        niveaux[moiCle] = niveau;
      }
    }
    return niveaux;
  }

  // ── Fin ───────────────────────────────────────────────────────────────────

  @override
  Future<void> close() async {
    _ferme = true;
    _minuteur?.cancel();
    _minuteur = null;
    _fermerReserve(toutDeSuite: true);
    final session = _sessionId;
    _sessionId = null;
    if (session != null) unawaited(api.raccrocher(session).catchError((_) {}));
    await _pc?.close();
    _pc = null;
    for (final f in [..._flux.values, ..._fluxFinis]) {
      if (f.id.startsWith("sfu-")) await f.dispose().catchError((_) {});
    }
    _flux.clear();
    _fluxFinis.clear();
    _fluxAudio.clear();
    for (final t in _local?.getTracks() ?? <MediaStreamTrack>[]) {
      await t.stop();
    }
    await _local?.dispose();
    _local = null;
  }
}
