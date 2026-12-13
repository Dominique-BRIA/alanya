import 'dart:async';

import 'package:flutter/foundation.dart';

import 'realtime_client.dart';

/// Présence (en ligne / dernière connexion) des interlocuteurs, tenue à jour en
/// TEMPS RÉEL par les événements WebSocket `presence` (émis par le serveur à la
/// connexion/déconnexion d'un utilisateur). Remplace le polling : les écrans
/// lisent ici pour un affichage live.
///
/// Repli : si le store ne connaît pas encore un utilisateur, les écrans
/// retombent sur les données REST déjà chargées (ex. liste des conversations).
class PresenceStore extends ChangeNotifier {
  PresenceStore(this._rt) {
    _sub = _rt.events.listen(_onEvent);
  }

  final RealtimeClient _rt;
  StreamSubscription<Map<String, dynamic>>? _sub;

  final Map<String, bool> _online = {};
  final Map<String, DateTime?> _lastSeen = {};

  /// `null` = présence inconnue du store (l'écran utilise son repli REST).
  bool? isOnline(String userId) => _online[userId];
  DateTime? lastSeen(String userId) => _lastSeen[userId];

  void _onEvent(Map<String, dynamic> e) {
    /*
     * 🔴 À LA RECONNEXION, ON OUBLIE TOUT (13/12/2026).
     *
     * Cette carte n'était jamais vidée. Un événement temps réel n'est jamais
     * rejoué : si un contact s'est déconnecté pendant que NOTRE connexion était
     * tombée — un tunnel, un passage Wi-Fi → 4G, l'application en arrière-plan —
     * sa trame `presence: 0` est partie dans le vide, et sa pastille restait
     * verte pour le reste de la vie du processus. Plus rien ne venait jamais la
     * contredire.
     *
     * On repart donc de « je ne sais pas » : les écrans retombent une fraction
     * de seconde sur les données REST, puis le serveur redit la vérité — depuis
     * le 13/12/2026 son instantané de reconnexion annonce AUSSI les absents,
     * avec leur dernière connexion (`sendPresenceSnapshot`).
     *
     * `_lastSeen` n'est pas vidé : une date passée reste vraie.
     */
    if (e['type'] == 'ws_connected') {
      if (_online.isEmpty) return;
      _online.clear();
      notifyListeners();
      return;
    }
    if (e['type'] != 'presence') return;
    final uid = e['userId'] as String?;
    if (uid == null) return;
    _online[uid] = (e['isOnline'] as num?)?.toInt() == 1;
    final ls = e['lastSeen'] as String?;
    if (ls != null) _lastSeen[uid] = DateTime.tryParse(ls);
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
