import '../../core/authed_api.dart';
import 'webrtc_sfu.dart' show SfuApi;
import '../../core/cache_ecrans.dart';
import '../../models/call_record.dart';

class CallCallee {
  final String userId;
  final String? pseudo;
  final String? publicNumber;
  final String? avatarUrl;
  CallCallee({
    required this.userId,
    required this.pseudo,
    required this.publicNumber,
    this.avatarUrl,
  });
}

class StartedCall {
  final String id;
  final String convId;
  final String type;
  final String callerName;
  final bool isGroup;
  final String? groupName;
  final int memberCount;
  final List<CallCallee> callees;

  /// `mesh` ou `sfu` (07/11/2026) : le moteur fixé par le serveur.
  final String moteur;

  /// Nombre de personnes au plus dans l'appel (3 pour un appel ordinaire),
  /// `null` pour un groupe ou un serveur plus ancien (23/12/2026).
  final int? placesMax;
  StartedCall({
    required this.id,
    required this.convId,
    required this.type,
    required this.callerName,
    required this.isGroup,
    required this.groupName,
    required this.memberCount,
    required this.callees,
    this.moteur = "mesh",
    this.placesMax,
  });
}

class AcceptCallResult {
  final String id;
  final bool isGroup;
  final String? groupName;
  final List<CallParticipantInfo> activeParticipants;

  /// Cette conversation est-elle à enregistrer, APRÈS l'annonce ?
  ///
  /// La réponse vient du serveur, qui lit `center.enregistrement` pour cet
  /// agent. L'enregistrement ne commence qu'une fois l'autre personne prévenue
  /// (12/12/2026) — voir `CallController._demanderAnnonce`.
  ///
  /// ⚠️ **Faux par défaut** : un serveur plus ancien n'envoie pas ce champ, et
  /// le défaut inverse ferait enregistrer des appels que personne n'a autorisés.
  final bool enregistrementAAnnoncer;

  /// L'entreprise qui recevra l'enregistrement. Nulle quand
  /// [enregistrementAAnnoncer] est
  /// faux.
  final int? enregistrementCompanyId;

  /// « VIDEO » ou « AUDIO » — le type de l'appel qu'on vient de rejoindre, ou
  /// `null` chez un serveur antérieur à ce champ.
  ///
  /// 🔴 C'EST LE SEUL MOYEN DE CONNAÎTRE LE TYPE QUAND ON DÉCROCHE DEPUIS
  /// L'ÉCRAN NATIF. Ce chemin-là n'a jamais vu la trame `incoming_call` : il ne
  /// dispose que de l'identifiant d'appel. Sans ce champ, un invité qui rejoint
  /// un appel vidéo y entrait en audio, caméra fermée.
  ///
  /// ⚠️ `null` ET NON « AUDIO » PAR DÉFAUT : il faut pouvoir distinguer « le
  /// serveur dit audio » de « le serveur ne dit rien », pour retomber dans ce
  /// second cas sur ce que l'écran natif, lui, savait déjà.
  final String? type;

  /// `mesh` ou `sfu` (07/11/2026). `null` chez un serveur antérieur : mesh.
  final String? moteur;

  /// Nombre de personnes au plus dans l'appel (3 pour un appel ordinaire),
  /// `null` pour un groupe ou un serveur plus ancien (23/12/2026).
  final int? placesMax;

  AcceptCallResult({
    required this.id,
    required this.isGroup,
    required this.groupName,
    required this.activeParticipants,
    this.enregistrementAAnnoncer = false,
    this.enregistrementCompanyId,
    this.type,
    this.moteur,
    this.placesMax,
  });
}

class CallsRepository {
  CallsRepository(this._api);
  final AuthedApi _api;

  /// Les routes du SFU de Cloudflare (07/11/2026), pour les appels de groupe
  /// en SFU.
  SfuApi get sfu => SfuApi(_api);

  Future<List<CallRecord>> history() async {
    final data = await _api.get("/api/calls");
    return ((data["calls"] as List?) ?? [])
        .map((c) => CallRecord.fromJson(c as Map<String, dynamic>))
        .toList();
  }

  /// Nombre d'appels manqués depuis [since], pour la pastille de l'onglet.
  ///
  /// Renvoie 0 plutôt que de lever : un serveur qui ne connaît pas encore la
  /// route répond 404, et une pastille absente vaut mieux qu'une erreur pour un
  /// compteur d'affichage.
  Future<int> missedCount({String? since}) async {
    try {
      final data = await _api.get(
        "/api/calls/missed${since != null ? "?since=$since" : ""}",
      );
      return (data["count"] as num?)?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Appels d'UNE conversation.
  ///
  /// Le fil de discussion utilisait [history], qui rapatrie les 50 derniers
  /// appels toutes conversations confondues, pour n'en garder que ceux de la
  /// conversation ouverte. Au-delà de ces 50, les appels de cette conversation
  /// disparaissaient du fil sans que rien ne l'indique — d'autant plus vite que
  /// l'utilisateur est actif ailleurs.
  Future<List<CallRecord>> forConversation(String convId) async {
    final data = await _api.get("/api/conversations/$convId/calls");
    // Gardés PAR CONVERSATION : le cache global des appels (`CallCache`) ne
    // tient que les derniers, toutes conversations confondues — les plus
    // anciens d'un fil n'y figurent pas.
    await CacheEcrans.ecrire('conv.$convId.appels', data["calls"]);
    return _appels(data["calls"]);
  }

  /// Les derniers appels reçus pour ce fil, sans réseau — `null` si aucun.
  Future<List<CallRecord>?> forConversationEnCache(String convId) async {
    final brut = await CacheEcrans.lire('conv.$convId.appels');
    if (brut is! List) return null;
    try {
      return _appels(brut);
    } catch (_) {
      return null;
    }
  }

  List<CallRecord> _appels(Object? brut) => ((brut as List?) ?? [])
      .map((c) => CallRecord.fromJson(c as Map<String, dynamic>))
      .toList();

  Future<StartedCall> start(String convId, String type) async {
    final data = await _api.post("/api/calls", {"convId": convId, "type": type});
    return _parseStartedCall(data);
  }

  /// Rappelle un client SOUS LE NOM DU CENTRE (demande user 15/08/2026) —
  /// typiquement un abandonné trouvé via [abandonedClients]. `centerAlanyaID`
  /// doit être un centre dont l'appelant est agent, sinon 403.
  Future<StartedCall> callback(String centerAlanyaID, String customerId,
      {String type = "AUDIO"}) async {
    final data = await _api.post("/api/queue/callback", {
      "centerAlanyaID": centerAlanyaID,
      "customerId": customerId,
      "type": type,
    });
    return _parseStartedCall(data);
  }

  StartedCall _parseStartedCall(Map<String, dynamic> data) {
    final callees = ((data["callees"] as List?) ?? [])
        .map((c) {
          final m = c as Map<String, dynamic>;
          return CallCallee(
            userId: m["userId"] as String,
            pseudo: m["pseudo"] as String?,
            publicNumber: m["publicNumber"] as String?,
            avatarUrl: m["avatarUrl"] as String?,
          );
        })
        .toList();
    return StartedCall(
      id: data["id"] as String,
      convId: data["convId"] as String,
      type: data["type"] as String,
      callerName: data["callerName"] as String? ?? "Moi",
      isGroup: (data["isGroup"] as bool?) ?? false,
      groupName: data["groupName"] as String?,
      memberCount: (data["memberCount"] as num?)?.toInt() ?? 2,
      callees: callees,
      moteur: data["moteur"] == "sfu" ? "sfu" : "mesh",
      placesMax: (data["placesMax"] as num?)?.toInt(),
    );
  }

  /// L'appelant est-il agent d'au moins un centre ? Sert UNIQUEMENT à
  /// décider si le menu « Clients abandonnés » doit être montré (demande
  /// user 15/08/2026 : un non-agent ne doit rien voir). La protection réelle
  /// reste sur [abandonedClients] (403).
  Future<bool> isAgent() async {
    try {
      final data = await _api.get("/api/queue/agent-status");
      return (data["isAgent"] as bool?) ?? false;
    } catch (_) {
      // Un menu qui disparaît sur une erreur réseau vaut mieux qu'un menu
      // qui plante — l'agent le retrouvera au prochain lancement.
      return false;
    }
  }

  /// Clients abandonnés/expirés, tous centres dont l'appelant est agent (ou
  /// un seul si `centerAlanyaID` est fourni). Réservé aux agents — 403 sinon.
  Future<List<Map<String, dynamic>>> abandonedClients({String? centerAlanyaID}) async {
    final qs = StringBuffer("excludeServed=1&limit=100");
    if (centerAlanyaID != null) qs.write("&centerAlanyaID=$centerAlanyaID");
    final data = await _api.get("/api/queue/history?$qs");
    return List<Map<String, dynamic>>.from(data["history"] as List? ?? []);
  }

  Future<AcceptCallResult> accept(String callId) async {
    final data = await _api.post("/api/calls/$callId/accept", {});
    final parts = ((data["activeParticipants"] as List?) ?? [])
        .map((p) => CallParticipantInfo.fromJson(p as Map<String, dynamic>))
        .toList();
    return AcceptCallResult(
      id: data["id"] as String,
      isGroup: (data["isGroup"] as bool?) ?? false,
      groupName: data["groupName"] as String?,
      activeParticipants: parts,
      enregistrementAAnnoncer: (data["enregistrementAAnnoncer"] as bool?) ?? false,
      enregistrementCompanyId: (data["enregistrementCompanyId"] as num?)?.toInt(),
      type: data["type"] as String?,
      moteur: data["moteur"] as String?,
      placesMax: (data["placesMax"] as num?)?.toInt(),
    );
  }

  Future<void> reject(String callId) async {
    await _api.post("/api/calls/$callId/reject", {});
  }

  Future<void> end(String callId) async {
    await _api.post("/api/calls/$callId/end", {});
  }

  Future<void> leave(String callId) async {
    await _api.post("/api/calls/$callId/leave", {});
  }

  /// Supprime un appel de l'historique.
  Future<void> deleteCall(String callId) async {
    await _api.delete("/api/calls/$callId/delete");
  }

  Future<List<Map<String, dynamic>>> iceServers() async {
    final data = await _api.get("/api/calls/ice");
    final list = (data["iceServers"] as List?) ?? [];
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }
}
