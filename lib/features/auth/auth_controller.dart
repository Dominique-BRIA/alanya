import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/api_client.dart';
import '../../core/cache_ecrans.dart';
import '../../core/prechargement_ecrans.dart';
import '../../core/codes_connexion_web.dart';
import '../../core/noms_donnes.dart';
import '../../core/call_cache.dart';
import '../../core/call_ui_native.dart';
import '../../core/contact_cache.dart';
import '../../core/verdicts_session.dart';
import '../../core/verrou_rafraichissement.dart';
import '../../core/memoire_langues.dart';
import '../../core/conversation_cache.dart';
import '../../core/message_cache.dart';
import '../../core/device_registry.dart';
import '../../core/effacement_distant.dart';
import '../../core/geo_service.dart';
import '../../core/push_service.dart';
import '../../core/realtime_client.dart';
import '../../core/comptes_telephone.dart';
import '../../core/token_storage.dart';
import '../../models/auth_user.dart';
import '../contacts/contact_lists_repository.dart';
import 'auth_repository.dart';

enum AuthStatus { unknown, unauthenticated, authenticated }

/// Les seuls verdicts qui ferment une session.
///
/// 🔴 UNE LISTE EXPLICITE, ET NON « UN 4xx QUELCONQUE ». C'est le changement de
/// fond : la règle précédente détruisait la session sur n'importe quelle
/// réponse 4xx du rafraîchissement, `BAD_REFRESH` compris. Or `BAD_REFRESH`
/// tombait sur le cas le plus banal qui soit — un jeton déjà tourné, donc un
/// simple réessai. L'utilisateur se retrouvait devant l'écran de connexion
/// alors que RIEN n'avait expiré.
///
/// Chacun de ces codes est une décision que le serveur a prise SUR CETTE
/// SESSION, et qu'il nomme :
const codesSessionFermee = {
  /// Le compte a été ouvert sur un autre appareil de la même famille.
  "SESSION_EVINCEE",

  /// Un jeton copié a circulé : la chaîne de cet appareil a été coupée.
  "JETON_REJOUE",

  /// L'utilisateur a fermé cette session depuis « Appareils connectés ».
  "SESSION_REVOQUEE",

  /// Jeton inconnu du serveur, ou validité de sept jours écoulée.
  ///
  /// ⚠️ SANS CE CODE, UNE SESSION VRAIMENT PÉRIMÉE NE SE FERMERAIT JAMAIS :
  /// l'application réessaierait indéfiniment avec un jeton mort. C'est le
  /// revers de la nouvelle règle — ne plus se fier au statut HTTP oblige le
  /// serveur à nommer AUSSI les fins normales, pas seulement les incidents.
  "SESSION_EXPIREE",

  /// La réponse de la dernière rotation s'est perdue pour de bon : l'appli a
  /// été tuée (installation d'une mise à jour, le plus souvent) entre la
  /// rotation côté serveur et l'écriture du nouveau jeton, et rouverte bien
  /// après la fenêtre de grâce de 30 s.
  ///
  /// 🐛 AVANT CE CODE (10/10/2026), le serveur répondait `BAD_REFRESH` — un
  /// doute, donc on gardait la session et on réessayait… sans fin : ~1 200
  /// requêtes en dix minutes, toutes en 401. Le serveur SAIT que ce jeton ne
  /// reviendra pas ; il le nomme désormais.
  "JETON_DEJA_TOURNE",
};

/// Ce qu'on explique à l'utilisateur ramené à l'écran de connexion, selon le
/// verdict du serveur. `null` : rien à expliquer (il a fermé la session
/// lui-même, ou elle a simplement expiré au bout de sept jours).
String? messageFermeture(String? code) {
  switch (code) {
    // L'appareil ÉTEINT au moment de l'éviction ne l'apprend qu'ici, en
    // tentant de se rafraîchir : sans ce message, il retomberait sur l'écran
    // de connexion sans la moindre explication.
    case "SESSION_EVINCEE":
      return "Votre compte a été ouvert sur un autre appareil.";
    // Un jeton copié a circulé. On ne dit PAS « ouvert sur un autre appareil » :
    // laisser croire à une simple seconde connexion masquerait un incident de
    // sécurité.
    case "JETON_REJOUE":
      return "Session fermée par sécurité. Reconnecte-toi.";
    // Ni une intrusion, ni un incident : seulement une réponse perdue.
    case "JETON_DEJA_TOURNE":
      return "Ta session doit être rouverte. Reconnecte-toi.";
  }
  return null;
}

/// Ce rafraîchissement raté doit-il DÉTRUIRE la session ?
///
/// 🔴 LA RÈGLE QUI A RÉGRESSÉ DEUX FOIS, ET LA RAISON DE CETTE FONCTION.
///
/// Premier temps (26/08/2026) : les clients confondaient « le serveur a REFUSÉ
/// mon jeton » avec « je n'ai pas pu joindre le serveur ». Une coupure réseau,
/// un 502 pendant un redéploiement, un lancement hors ligne : la session était
/// perdue. Corrigé en n'agissant que sur un 4xx.
///
/// Second temps, corrigé ici : « un 4xx » était encore beaucoup trop large.
/// La rotation révoque l'ancien jeton à CHAQUE rafraîchissement ; tout réessai
/// — réponse perdue, application tuée avant l'écriture du nouveau jeton, deux
/// chemins qui se rafraîchissent ensemble — recevait 401 `BAD_REFRESH` et
/// déclenchait une déconnexion. C'est la cause des « déconnexions alors que le
/// jeton n'est pas expiré ».
///
/// ⚠️ EN CAS DE DOUTE, ON GARDE — la règle n'a pas changé, seule la liste des
/// certitudes s'est resserrée. Une session gardée à tort se corrige au
/// rafraîchissement suivant ; une session détruite à tort oblige à retaper son
/// mot de passe et fait perdre le cache hors ligne.
///
/// ⚠️ LE SERVEUR DÉCIDE, PAS LE CODE HTTP. Un 401 sans code nommé n'est plus
/// qu'un échec de plus : on réessaiera.
bool sessionMorteApresEchec(Object erreur) {
  if (erreur is! ApiException) return false;
  return codesSessionFermee.contains(erreur.code);
}

class AuthController extends ChangeNotifier {
  AuthController(this._repo, this._storage, {RealtimeClient? realtime})
      : _realtime = realtime {
    _verdictsSub = VerdictsSession.flux.listen(_surVerdict);
  }

  final AuthRepository _repo;
  final TokenStorage _storage;
  final RealtimeClient? _realtime;

  AuthStatus status = AuthStatus.unknown;
  AuthUser? user;

  /// Pourquoi la session s'est fermée, quand ce n'est pas l'utilisateur qui
  /// l'a voulu. Affiché une seule fois sur l'écran de connexion, puis effacé
  /// par [messageDeconnexionLu].
  ///
  /// Nul dans le cas ordinaire : une déconnexion volontaire n'a rien à
  /// expliquer.
  String? messageDeconnexion;

  /// À appeler dès que le message a été montré : il ne doit pas réapparaître à
  /// la prochaine ouverture de l'écran de connexion.
  void messageDeconnexionLu() {
    if (messageDeconnexion == null) return;
    messageDeconnexion = null;
    notifyListeners();
  }

  /// Raison envoyée avec `session_revoked` quand c'est une nouvelle connexion
  /// qui ferme les autres, et non un ménage volontaire.
  static const raisonEviction = "eviction";

  /// Raison envoyée avec `session_revoked` quand le compte a été dissocié de
  /// ce téléphone depuis un autre appareil (le web, le plus souvent).
  static const raisonDissociation = "dissociation";

  static const messageBlocage =
      "Votre compte a été suspendu. Contactez votre administrateur.";
  static const messageEffacement =
      "Votre compte a été suspendu et ses données ont été effacées de ce téléphone. Contactez votre administrateur.";

  StreamSubscription<Map<String, dynamic>>? _revocationSub;

  StreamSubscription<ApiException>? _verdictsSub;
  bool _fermetureEnCours = false;

  /// Un renouvellement a été refusé EN COURS D'UTILISATION (`AuthedApi`).
  ///
  /// 🔴 SANS CETTE ÉCOUTE, SEUL LE DÉMARRAGE LISAIT LE VERDICT : une session
  /// condamnée pendant qu'on se servait de l'application ne revenait jamais à
  /// l'écran de connexion. Voir `VerdictsSession`.
  ///
  /// ⚠️ UNE SEULE FERMETURE : `logout` fait lui-même des requêtes, qui peuvent
  /// reprendre un 401 et relancer ce verdict pendant qu'il s'exécute.
  Future<void> _surVerdict(ApiException e) async {
    if (status != AuthStatus.authenticated || _fermetureEnCours) return;
    if (!sessionMorteApresEchec(e)) return;
    _fermetureEnCours = true;
    try {
      // La session a peut-être été fermée pour effacer ce téléphone.
      if (await _effacerSurOrdre()) return;
      messageDeconnexion = messageFermeture(e.code);
      await logout();
    } finally {
      _fermetureEnCours = false;
    }
  }

  /// Exécute un ordre d'effacement venu de l'administration, s'il y en a un.
  /// Vrai si le compte ouvert vient d'être effacé et fermé.
  Future<bool> _effacerSurOrdre() => EffacementDistant.appliquer(
        ouvert: () => user?.id,
        fermer: () async {
          messageDeconnexion = messageEffacement;
          await logout(garder: false);
        },
      );

  /// Déconnexion à distance : une autre session du compte a révoqué un
  /// appareil. Chaque client compare l'identifiant reçu au sien ; seul celui
  /// qui est visé s'efface.
  ///
  /// La révocation en base reste la garantie de fond — cet événement évite
  /// simplement d'attendre l'expiration du jeton d'accès (15 minutes).
  void _ecouterRevocation() {
    final rt = _realtime;
    if (rt == null || _revocationSub != null) return;
    _revocationSub = rt.events.listen((e) async {
      if (e["type"] != "session_revoked") return;
      final vise = e["deviceId"] as String?;
      if (vise == null) return;
      if (vise != await DeviceRegistry.instance.deviceId()) return;
      // Deux causes passent par le même événement, et elles n'appellent pas le
      // même message : une connexion ailleurs, ou un ménage que l'utilisateur a
      // fait lui-même depuis « Appareils connectés ». Sans la raison, on
      // annoncerait une intrusion à quelqu'un qui vient de ranger ses appareils.
      if (e["raison"] == raisonEviction) {
        messageDeconnexion = "Votre compte a été ouvert sur un autre appareil.";
      }
      // Sans ce message, le téléphone dissocié depuis le web retomberait sur
      // l'écran de connexion sans explication — et son utilisateur, en
      // voulant se reconnecter, découvrirait qu'il le peut : le compte est
      // libre. Il doit savoir que c'était voulu.
      if (e["raison"] == EffacementDistant.raison) {
        if (await _effacerSurOrdre()) return;
      }
      if (e["raison"] == EffacementDistant.raison ||
          e["raison"] == EffacementDistant.raisonBlocage) {
        messageDeconnexion = messageBlocage;
      }
      if (e["raison"] == raisonDissociation) {
        messageDeconnexion =
            "Ce téléphone a été dissocié de votre compte depuis un autre appareil.";
        // Le compte n'est plus lié à ce téléphone : il quitte la liste des
        // comptes gardés, comme après « Dissocier » fait ici.
        await logout(garder: false);
        return;
      }
      await logout();
    });
  }

  @override
  void dispose() {
    _revocationSub?.cancel();
    _verdictsSub?.cancel();
    super.dispose();
  }

  /// Au démarrage : tente de restaurer une session depuis les tokens stockés.
  /// - Si un access_token est présent, on tente /api/me
  /// - Si 401 (token expiré), on tente un refresh avec le refresh_token
  /// - Si le refresh réussit, on rejoue /api/me
  /// - En cas d'échec total, on efface et on passe en unauthenticated
  /// - On restaure aussi le profil utilisateur en cache pour un affichage instantané
  Future<void> bootstrap() async {
    await _restaurer();
    // SANS ATTENDRE : le premier écran n'a pas à attendre le réseau. L'ordre
    // concerne aussi un compte gardé ici mais déconnecté.
    unawaited(_effacerSurOrdre());
  }

  Future<void> _restaurer() async {
    try {
      // 1. Restaure le profil en cache pour un démarrage instantané (optionnel)
      final cachedUser = await _storage.userJson;
      if (cachedUser != null) {
        try {
          user =
              AuthUser.fromJson(jsonDecode(cachedUser) as Map<String, dynamic>);
          notifyListeners();
        } catch (_) {}
      }

      final access = await _storage.accessToken;
      final refresh = await _storage.refreshToken;

      if (access == null && refresh == null) {
        _set(AuthStatus.unauthenticated, null);
        return;
      }

      /*
       * 🔴 L'ACCUEIL TOUT DE SUITE, LA VÉRIFICATION EN ARRIÈRE-PLAN (demande du
       * user, 12/10/2026 : « supprime ce chargement »).
       *
       * Avant, l'application restait sur une roue (`AuthStatus.unknown`) tant
       * que le serveur n'avait pas répondu à `/api/me` — et, jeton expiré, à un
       * renouvellement de plus. Sur un réseau lent, jusqu'au délai maximal de
       * 30 s, alors que le profil était déjà là, en cache. Avec un profil ET une
       * session enregistrés, on ouvre l'accueil immédiatement ; la suite de
       * cette méthode valide la session en arrière-plan.
       *
       * ⚠️ RIEN N'EST PERDU EN SÛRETÉ : si le serveur CONDAMNE la session
       * (`sessionMorteApresEchec`), l'étape 4 efface les jetons et bascule sur
       * l'écran de connexion, avec son explication — comme avant, quelques
       * secondes plus tard. Les écrans, eux, attendent le renouvellement sous le
       * même verrou (`VerrouRafraichissement`) : un seul part.
       */
      if (user != null) _set(AuthStatus.authenticated, user);

      // 2. Essaye avec l'access token courant
      if (access != null) {
        try {
          final u = await _repo.me(access);
          await _saveUserCache(u);
          _set(AuthStatus.authenticated, u);
          return;
        } on ApiException catch (e) {
          // Si ce n'est pas une 401, c'est une vraie erreur réseau – on garde la session en cache si possible
          if (e.statusCode != 401 || refresh == null) {
            // Si on a un user en cache, reste authentifié en mode offline
            if (user != null) {
              _set(AuthStatus.authenticated, user);
              return;
            }
            rethrow;
          }
          // 401 → on va tenter le refresh ci-dessous
        }
      }

      // 3. Access expiré ou manquant → tente refresh
      if (refresh != null) {
        try {
          /*
           * ⚠️ PAR LE VERROU PARTAGÉ, et non plus en direct.
           *
           * 🔴 C'ÉTAIT LA COURSE LA PLUS FRÉQUENTE. Ce chemin s'exécute au
           * démarrage — exactement quand tout part en même temps : restauration
           * de session, notifications en attente, premiers écrans qui
           * interrogent l'API. `AuthedApi` avait bien un verrou ; celui-ci
           * l'ignorait. Les deux se rafraîchissaient donc avec le MÊME jeton,
           * la rotation serveur en condamnait un, et la session tombait alors
           * que rien n'avait expiré.
           */
          final access = await VerrouRafraichissement.partage(() async {
            final tokens = await _repo.refresh(refresh);
            await _storage.saveTokens(
                access: tokens.accessToken, refresh: tokens.refreshToken);
            return tokens.accessToken;
          });
          /*
           * 🔴 `null` NE VEUT PAS DIRE « SESSION MORTE ».
           *
           * Le verrou rend `null` quand le rafraîchissement n'a pas abouti sans
           * que le serveur ait rien condamné — ou quand c'est un AUTRE appelant
           * qui tenait le verrou et que son travail n'a rien rendu. Basculer en
           * « non authentifié » ici afficherait l'écran de connexion à quelqu'un
           * dont la session est parfaitement valide : c'est exactement le
           * symptôme « on me redemande mes identifiants alors que je suis en
           * règle ».
           *
           * On retombe donc sur le profil en cache, comme partout ailleurs dans
           * cette méthode.
           */
          if (access == null) {
            if (user != null) {
              _set(AuthStatus.authenticated, user);
              return;
            }
            // Rien en cache : on ne sait pas. On montre la connexion SANS
            // effacer les jetons — le prochain démarrage pourra restaurer.
            _set(AuthStatus.unauthenticated, null);
            return;
          }
          final u = await _repo.me(access);
          await _saveUserCache(u);
          _set(AuthStatus.authenticated, u);
          return;
        } on ApiException catch (e) {
          // L'explication à montrer sur l'écran de connexion : une seule
          // table pour le démarrage et pour l'usage (`messageFermeture`).
          final explication = messageFermeture(e.code);
          if (explication != null) messageDeconnexion = explication;

          // Le serveur en panne n'est pas un refus — voir
          // [sessionMorteApresEchec], qui porte la règle et ses raisons.
          if (!sessionMorteApresEchec(e)) {
            if (user != null) {
              _set(AuthStatus.authenticated, user);
              return;
            }
            /*
             * ⚠️ PAS DE `rethrow` : il tombait dans le `catch` final, qui
             * EFFACE le stockage. Un démarrage sans profil en cache — première
             * ouverture après installation, cache vidé — pendant une panne
             * passagère détruisait donc des jetons parfaitement valides.
             *
             * On montre la connexion, mais on GARDE les jetons : le prochain
             * démarrage, réseau revenu, restaurera la session tout seul.
             */
            _set(AuthStatus.unauthenticated, null);
            return;
          }
        } catch (e) {
          /*
           * ⚠️ RÉSEAU COUPÉ, DÉLAI DÉPASSÉ, DNS : aucune réponse du serveur.
           *
           * Ces pannes-là arrivent en `SocketException` ou `ClientException`,
           * PAS en `ApiException` — elles ne passent donc pas par la branche
           * ci-dessus. Elles tombaient dans « Échec total », et démarrer
           * l'application hors réseau déconnectait.
           *
           * On garde la session : le profil en cache suffit à travailler, et le
           * rafraîchissement réussira au prochain réseau.
           */
          if (!sessionMorteApresEchec(e)) {
            if (user != null) {
              _set(AuthStatus.authenticated, user);
              return;
            }
            // Même raison que ci-dessus : on n'efface pas ce qu'on n'a pas pu
            // vérifier.
            _set(AuthStatus.unauthenticated, null);
            return;
          }
        }
      }

      /*
       * 4. Le serveur a NOMMÉ son refus — session évincée, jeton rejoué,
       *    révoquée, expirée — ou il n'y avait rien à restaurer.
       *
       * ⚠️ C'EST LE SEUL ENDROIT QUI A LE DROIT D'EFFACER. Tous les autres
       * chemins montrent la connexion en gardant les jetons : ils n'ont pas de
       * certitude, et effacer par précaution est précisément ce qui obligeait
       * des gens en règle à retaper leur mot de passe.
       */
      await _storage.clear();
      _set(AuthStatus.unauthenticated, null);
    } catch (_) {
      // Erreur de lecture du stockage sécurisé, ou réseau : si on a un profil
      // en cache, on reste authentifié.
      if (user != null) {
        _set(AuthStatus.authenticated, user);
        return;
      }
      /*
       * ⚠️ ON N'EFFACE PLUS ICI. On arrive dans ce `catch` pour des pannes qui
       * ne disent RIEN du jeton — le stockage sécurisé illisible au démarrage
       * en est le cas typique, et il est transitoire : le trousseau Android
       * n'est pas toujours prêt à la première milliseconde. Effacer alors
       * détruisait une session valide sur un incident de lecture.
       */
      _set(AuthStatus.unauthenticated, null);
    }
  }

  /// Un compte neuf : les fichiers en place, s'il en reste, ne sont à personne
  /// et sont effacés (voir `ComptesTelephone.reprendre`).
  Future<void> completeSetup(AuthSession session) async {
    await ComptesTelephone.reprendre(session.user.id);
    await _persist(session);
  }

  /// Ouvre la session. Rend vrai si le compte était gardé sur ce téléphone et y
  /// retrouve ses messages : la restauration de l'archive est alors inutile.
  ///
  /// 🔴 LES DONNÉES DU COMPTE REVIENNENT AVANT LA SESSION : `_persist` passe
  /// l'application à l'accueil, dont les écrans lisent aussitôt le cache.
  Future<bool> completeLogin(AuthSession session) async {
    final retrouve = await ComptesTelephone.reprendre(session.user.id);
    await _persist(session);
    // Un message resté d'une éviction précédente n'a plus lieu d'être : on
    // vient de se reconnecter, l'incident est clos.
    messageDeconnexion = null;
    _annonceLesEvictions(session.sessionsFermees);
    return retrouve;
  }

  /// Prévient TOUT DE SUITE les appareils que cette connexion vient de fermer.
  ///
  /// Le serveur les a déjà coupés en base — c'est la garantie de fond. Mais
  /// l'API et le serveur temps réel sont deux process sans canal entre eux :
  /// sans cette annonce, les appareils sortants resteraient utilisables jusqu'à
  /// l'expiration de leur jeton d'accès, soit un quart d'heure.
  ///
  /// La trame part alors que le WebSocket vient tout juste d'être ouvert par
  /// `_persist` : c'est pour ce moment précis que `session_revoked` a rejoint
  /// les types mis en attente jusqu'à la connexion.
  void _annonceLesEvictions(List<String> appareils) {
    final rt = _realtime;
    if (rt == null || appareils.isEmpty) return;
    for (final deviceId in appareils) {
      rt.sendSessionRevoked(deviceId, raison: raisonEviction);
    }
  }

  /// Met à jour localement le profil après une modification réussie côté API.
  /// Applique le profil que le serveur vient de confirmer.
  ///
  /// 🐛 « ON NE PEUT PAS CHANGER SON NOM » — LA MOITIÉ TÉLÉPHONE (28/11/2026).
  ///
  /// Le compte porte DEUX noms, ici comme en base : `nom` et `pseudo`, et
  /// `AuthUser.nomAffiche` rend le premier, le second seulement en repli —
  /// même règle que `display-name.mjs`. Cette méthode n'écrivait que `pseudo` :
  /// le serveur enregistrait bien le nouveau nom (corrigé le 27/11), le
  /// rendait bien dans sa réponse, et l'écran affichait quand même l'ANCIEN,
  /// parce que le `nom` gardé sur l'appareil n'avait pas bougé.
  ///
  /// ⚠️ ET CE NOM-LÀ PART SUR LE RÉSEAU. `nomAffiche` est ce que `bindUser`
  /// annonce au serveur temps réel : sans cette ligne, quelqu'un qui venait de
  /// changer de nom se présentait encore sous l'ancien en appel et en réunion,
  /// chez tout le monde.
  ///
  /// Le champ `pseudo` de la réponse EST le nom d'affichage (`nomAffichage`),
  /// la clé n'ayant gardé que son nom d'origine : les deux champs locaux
  /// reçoivent donc la même valeur, exactement comme les deux colonnes.
  void applyProfile({String? pseudo, String? avatarUrl, String? statusMsg}) {
    final current = user;
    if (current == null) return;
    user = current.copyWith(
        pseudo: pseudo, nom: pseudo, avatarUrl: avatarUrl, statusMsg: statusMsg);
    _saveUserCache(user!); // fire-and-forget
    notifyListeners();
  }

  /// Ferme la session sur ce téléphone.
  ///
  /// [garder] (le cas ordinaire) : le compte reste sur le téléphone, avec ses
  /// messages ; il y revient avec son seul mot de passe. Faux quand le compte
  /// QUITTE le téléphone (dissocié, supprimé) : tout ce qui est à lui est
  /// effacé, et il sort de la liste des comptes gardés.
  Future<void> logout({bool garder = true}) async {
    final compte = user;
    // Ferme tout écran d'appel natif encore affiché.
    //
    // CallKit vit HORS de l'application : ses écrans survivent à la
    // déconnexion, et même à la fermeture. Sans ce nettoyage, un appel du
    // compte qu'on vient de quitter continuait de sonner sur le téléphone
    // après connexion avec un AUTRE compte — l'écran natif ne sait pas qu'on a
    // changé d'utilisateur.
    //
    // En premier, avant même le jeton push : si la suite échoue, l'écran
    // fantôme aura au moins disparu.
    await CallUiNative.toutMasquer();

    // Arrête le relevé de position. Sans cela, le téléphone continuerait de
    // rapporter la position d'un compte qui n'est plus connecté — et les envois
    // échoueraient en boucle, faute de jeton.
    GeoService.instance.arreter();

    // Désenregistre le token FCM avant de nettoyer les tokens locaux
    await PushService.instance.unregister();
    final refresh = await _storage.refreshToken;
    if (refresh != null) {
      try {
        await _repo.logout(refresh);
      } catch (_) {
        // on ignore : on déconnecte localement de toute façon
      }
    }
    await _storage.clear();
    // Le temps réel d'abord : un message reçu pendant le rangement rouvrirait
    // une base à la place de celle qu'on range (voir `ComptesTelephone.ranger`).
    _realtime?.disconnect();
    if (garder && compte != null) {
      /*
       * 🔴 LE COMPTE RESTE SUR CE TÉLÉPHONE (11/12/2026). Ses messages, ses
       * conversations et ses réglages sont rangés à part, et reviendront à sa
       * prochaine connexion ; le compte suivant n'en voit rien.
       */
      await ComptesTelephone.retenir(compte);
      await ComptesTelephone.ranger(compte.id);
    } else {
      // Purge des caches offline : le compte quitte ce téléphone.
      await MessageCache.clear();
      await ConversationCache.clear();
      await CallCache.clear();
      await ContactCache.clear();
      await ContactListsRepository.oublierCache();
      await CacheEcrans.clear();
      await NomsDonnes.vider();
      // Les langues observées chez les correspondants d'un compte ne doivent
      // pas servir d'indice au compte suivant sur le même téléphone.
      await MemoireLangues.clear();
      if (compte != null) await ComptesTelephone.retirer(compte.id);
    }
    PrechargementEcrans.arreter();
    CodesConnexionWeb.instance.arreter();
    _set(AuthStatus.unauthenticated, null);
  }

  Future<void> _persist(AuthSession session) async {
    await _storage.saveTokens(
      access: session.accessToken,
      refresh: session.refreshToken,
    );

    /*
     * 🔴 LE PROFIL EST RELU SUR `/api/me`, ET NON PRIS DANS LA RÉPONSE DE
     * CONNEXION — qui est INCOMPLÈTE.
     *
     * `POST /api/auth/login` ne rend que six champs : id, email, publicNumber,
     * pseudo, avatarUrl, isOnline. Tout le reste manque, et `AuthUser.fromJson`
     * le remplace donc par ses valeurs par défaut : `typeCompte` tombe à 0,
     * `nom`, `idPays`, `mobile`, `statusMsg` à null, `suiviPosition` à faux.
     *
     * Constaté le 25/08/2026 : l'onglet Collègues, conditionné à
     * `typeCompte == 2`, restait invisible pour l'agent `chiwen` — qui EST de
     * type 2 en base. Il n'apparaissait qu'au redémarrage suivant, quand le
     * démarrage appelle `/api/me` et corrige le profil. Le même piège attendait
     * le suivi de position et tout écran qui lirait un de ces champs.
     *
     * Relire ici règle la famille entière plutôt qu'un champ : la session juste
     * ouverte porte le MÊME profil que celui d'un démarrage.
     *
     * ⚠️ L'ÉCHEC N'EST PAS BLOQUANT. Sans réseau à cet instant précis, on
     * retombe sur le profil partiel de la connexion : mieux vaut entrer avec un
     * profil incomplet — que le prochain démarrage complétera — que de refuser
     * une connexion pourtant accordée par le serveur.
     */
    var profil = session.user;
    try {
      profil = await _repo.me(session.accessToken);
    } catch (_) {}

    await _saveUserCache(profil);
    user = profil;
    _set(AuthStatus.authenticated, profil);
    // Ré-enregistre le token FCM : maintenant qu'on est authentifié,
    // le backend peut associer le token à l'utilisateur.
    PushService.instance.registerTokenIfAuthenticated();
    // Inscrit l'appareil au registre du compte (écran « Appareils connectés »).
    DeviceRegistry.instance.registerIfAuthenticated();
    // Reconnecte le WebSocket avec le nouveau token (empêche le bug où
    // le WS reste ouvert avec le token du précédent utilisateur).
    _realtime?.connect();
  }

  Future<void> _saveUserCache(AuthUser u) async {
    try {
      final json = jsonEncode({
        'id': u.id,
        'email': u.email,
        'publicNumber': u.publicNumber,
        'pseudo': u.pseudo,
        'avatarUrl': u.avatarUrl,
        'statusMsg': u.statusMsg,
      });
      await _storage.saveUserJson(json);
    } catch (_) {}
  }

  void _set(AuthStatus s, AuthUser? u) {
    final wasAuth = status == AuthStatus.authenticated;
    status = s;
    user = u;
    CompteActif.id = s == AuthStatus.authenticated ? u?.id : null;
    // Le compte ouvert entre dans la liste des comptes gardés — c'est aussi ce
    // qui y fait entrer celui qui était connecté avant la mise à jour.
    if (s == AuthStatus.authenticated && u != null) {
      unawaited(ComptesTelephone.adopter(u));
    }
    notifyListeners();
    // Déclenche l'enregistrement du token FCM dès qu'on devient authentifié.
    // Corrige le bug de timing : le token n'était jamais enregistré car
    // tryInitialize() s'exécutait avant l'authentification.
    if (s == AuthStatus.authenticated && !wasAuth) {
      PushService.instance.registerTokenIfAuthenticated();
      // Couvre aussi le redémarrage à froid : la session est restaurée sans
      // repasser par _persist, l'appareil doit quand même se signaler.
      DeviceRegistry.instance.registerIfAuthenticated();
      _realtime?.connect();
      _ecouterRevocation();
    } else if (s == AuthStatus.unauthenticated && wasAuth) {
      _revocationSub?.cancel();
      _revocationSub = null;
      _realtime?.disconnect();
    }
  }
}
