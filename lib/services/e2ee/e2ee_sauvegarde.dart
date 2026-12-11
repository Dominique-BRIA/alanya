/// LA SAUVEGARDE CHIFFRÉE, CÔTÉ MOBILE — ticket 4.14.
///
/// 🔴 JUMEAU DE `STAGE-WEB/src/services/e2ee-sauvegarde.ts`. Les deux clients
/// parlent aux mêmes routes et au même format : une archive créée sur le web
/// doit s'ouvrir sur le téléphone, et l'inverse.
///
/// ⚠️ ACTIVÉE PAR DÉFAUT, comme sur le web (décision du user, 23/09/2026).
/// Perdre son historique en changeant d'appareil est un piège que personne ne
/// voit venir : le défaut doit protéger, pas attendre qu'on sache qu'il faut se
/// protéger.
///
/// ⚠️ ET UN REFUS TIENT. Le serveur mémorise « refusée » sur le COMPTE : un
/// téléphone neuf ne doit pas recréer la sauvegarde que quelqu'un vient de
/// supprimer depuis le web.
library;

import 'dart:async';
import 'e2ee_media.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, debugPrint, visibleForTesting;

import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart' show Curve;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api_client.dart' show ApiException;
import 'e2ee_coffre.dart';
import 'e2ee_compte.dart' show aadCleCompte;
import 'e2ee_groupe.dart' show ContexteEmballage, deballerCle, emballerCle;
import 'e2ee_serrures.dart';
import 'e2ee_trousseau_perso.dart' show chiffrerCopie, dechiffrerCopie;
import '../../core/message_cache.dart';
import 'e2ee_service.dart';

typedef AppelApi = Future<Map<String, dynamic>> Function(
  String methode,
  String chemin,
  Map<String, dynamic>? corps,
);

/* ══════════════ LA RESTAURATION, VUE DE L'ÉCRAN ══════════════ */

/// Les étapes que l'écran de restauration montre, dans l'ordre.
enum EtapeRestauration { ouverture, telechargement, dechiffrement, rangement }

/// Où en est la restauration. [total] nul : on ne sait pas encore combien.
class ProgressionRestauration {
  const ProgressionRestauration(this.etape, this.fait, [this.total]);
  final EtapeRestauration etape;
  final int fait;
  final int? total;
}

typedef SuiviRestauration = void Function(ProgressionRestauration p);

/// Ce qu'a donné l'ouverture de l'archive à la connexion.
///
/// ⚠️ « FERMÉE » ET « ÉCHEC » NE SE CONFONDENT PAS. Fermée : l'archive existe
/// mais ce mot de passe ne l'ouvre pas (il a changé, ou seule la clé de
/// récupération la protège) — réessayer ne changera rien, il faut la clé.
/// Échec : le réseau ou le serveur — réessayer peut marcher.
enum IssueConnexion { rienARestaurer, restauree, fermee, echec }

/// Ouvre une serrure par mot de passe HORS du fil de l'écran.
///
/// 🐛 ARGON2ID RÉCLAME 64 MIO ET TROIS PASSES : en Dart pur sur le fil de
/// l'écran, le téléphone restait figé plusieurs secondes — barre de
/// progression comprise. `compute` le fait tourner dans un isolat.
Uint8List _ouvrirIsole((String, Serrure) a) => ouvrirArchive(a.$1, a.$2);

Serrure _poserIsole((Uint8List, String) a) =>
    poserSerrure(a.$1, TypeSerrure.motdepasse, a.$2);

({Uint8List maitresse, List<Serrure> serrures}) _creerIsole((String, String?) a) =>
    creerArchive({
      TypeSerrure.motdepasse: a.$1,
      if (a.$2 != null && a.$2!.isNotEmpty) TypeSerrure.code: a.$2!,
    });

Serrure _poserCodeIsole((Uint8List, String) a) =>
    poserSerrure(a.$1, TypeSerrure.code, a.$2);

/* ══════════════ LE CODE EN ATTENTE (28/11/2026) ══════════════ */

/*
 * 🔴 UN SEUL CODE POUR TOUT — décision du user, 28/11/2026. Le code de
 * récupération du compte, montré à la fin de l'inscription, réinitialise le
 * mot de passe ET rouvre la sauvegarde. Les 12 mots ne se créent plus ; celles
 * qui existent s'ouvrent toujours. Jumeau du web (`e2ee-sauvegarde.ts`).
 *
 * Le code en clair ne vit qu'ici, EN MÉMOIRE, le temps qu'il serve : entre la
 * fin de l'inscription et la création de la sauvegarde, ou entre une reprise
 * par le code et la connexion qui suit. Jamais sur le disque. Il s'efface de
 * lui-même au bout de dix minutes.
 */
String? _codeEnAttente;
Timer? _minuteurCode;

/// Garde le code en mémoire, le temps qu'il serve à la sauvegarde.
void retenirCodePourSauvegarde(String code) {
  final propre = normaliserCodeRecuperation(code);
  _codeEnAttente = propre.isEmpty ? null : propre;
  _minuteurCode?.cancel();
  _minuteurCode = Timer(const Duration(minutes: 10), _oublierCodeRetenu);
}

void _oublierCodeRetenu() {
  _codeEnAttente = null;
  _minuteurCode?.cancel();
  _minuteurCode = null;
}

/// Ce que la veille doit faire du code — voir `relierCodeSiPossible`.
enum IssueCode { fait, rien, attendre, aGenerer }

/* ══════════════ LE BLOC DE CONTRÔLE (27/11/2026) ══════════════ */

/// Le texte connu que chiffre le bloc de contrôle. Jumeau du web.
const texteControle = 'alanya-controle-archive-v1';

Uint8List aadControle(String compte) =>
    Uint8List.fromList(utf8.encode('alanya.e2ee.controle\n$compte'));

/// Fabrique le bloc de contrôle de [maitresse] : même forme que les copies de
/// trousseau, base64( 0x01 | nonce 12 | AES-256-GCM ).
String creerControle(Uint8List maitresse, String compte) =>
    chiffrerCopie(maitresse, texteControle, aadControle(compte));

/// [maitresse] ouvre-t-elle le bloc de contrôle ? Faux en cas de doute.
bool controleValide(Uint8List maitresse, String controle, String compte) {
  try {
    return dechiffrerCopie(maitresse, controle, aadControle(compte)) == texteControle;
  } catch (_) {
    return false;
  }
}

/// Le contexte d'une demande de clé : celui des emballages de groupe, la
/// demande tenant lieu de conversation. Jumeau du web.
ContexteEmballage contexteDemande(String id, String compte) =>
    ContexteEmballage(convId: id, destinataireId: compte, version: 1, versionCompte: 1);

/// Ce qu'a donné la relecture de MA demande de clé.
enum IssueDemande { aucune, attente, recue, refusee, expiree, rejetee }

/// Une demande d'un AUTRE appareil du compte, vue par celui qui a la clé.
class DemandeCle {
  const DemandeCle({
    required this.id,
    required this.appareil,
    required this.libelle,
    required this.clePublique,
    required this.auto,
  });

  final String id;
  final String appareil;
  final String libelle;
  final String clePublique;

  /// La clé peut partir sans rien demander (le serveur en décide).
  final bool auto;

  static DemandeCle depuisJson(Map<String, dynamic> j) => DemandeCle(
        id: j['id'] as String,
        appareil: (j['appareil'] as String?) ?? '',
        libelle: (j['libelle'] as String?) ?? '',
        clePublique: j['clePublique'] as String,
        auto: j['auto'] == true,
      );
}

class E2eeSauvegarde {
  E2eeSauvegarde(this._api);

  final AppelApi _api;

  /// L'appel à l'API, pour les contacts de récupération (chantier 2).
  AppelApi get api => _api;

  Uint8List? _maitresse;

  bool get estOuverte => _maitresse != null;

  /// Les conversations dont l'archive vient de ranger des textes dans le cache.
  ///
  /// 🐛 « APRÈS UNE MISE À JOUR, LES MESSAGES CHIFFRÉS NE SORTENT EN CLAIR
  /// QU'À LA DEUXIÈME OUVERTURE » (user, 28/09/2026). La reprise de l'archive
  /// tourne en fond au démarrage ; si la conversation est ouverte avant
  /// qu'elle finisse, l'écran a déjà lu le cache — vide — et rien ne lui
  /// disait de le relire. C'est la réouverture qui le faisait.
  ///
  /// ⚠️ ÉMIS APRÈS L'ÉCRITURE, jamais avant : l'écran qui écoute relit le cache.
  Stream<Set<String>> get restaurations => _restaurations.stream;
  final _restaurations = StreamController<Set<String>>.broadcast();

  /* ══════════════ LE COFFRE ══════════════ */

  /// Les serrures posées sur ce compte, et si la sauvegarde a été REFUSÉE.
  ///
  /// ⚠️ « PAS ENCORE ACTIVÉE » ET « REFUSÉE » NE SE CONFONDENT PAS : la première
  /// appelle une activation, la seconde l'interdit. Les traiter pareil ferait
  /// réapparaître la sauvegarde chez quelqu'un qui vient de la supprimer.
  Future<({List<Serrure> serrures, bool refusee})> lireCoffre() async {
    try {
      final r = await _api('GET', '/api/e2ee/coffre', null);
      final liste = (r['serrures'] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .map(Serrure.depuisJson)
          .toList();
      // La date du dernier changement de mot de passe (27/11/2026) : voir
      // `_aEprouver`. Absente d'un serveur plus ancien.
      _changeLeFourni = r.containsKey('motDePasseChangeLe');
      _motDePasseChangeLe =
          DateTime.tryParse((r['motDePasseChangeLe'] as String?) ?? '');
      // Le bloc de contrôle : `_controleFourni` faux = serveur d'avant lui.
      _controleFourni = r.containsKey('controle');
      _controle = r['controle'] as String?;
      return (serrures: liste, refusee: r['refusee'] == true);
    } catch (_) {
      /*
       * ⚠️ UN ÉCHEC RÉSEAU VAUT « REFUSÉE », PAS « À ACTIVER ». Dans le doute on
       * ne crée rien : activer par erreur envoie l'historique sur nos serveurs
       * sans que personne l'ait demandé, et c'est irréversible.
       */
      return (serrures: <Serrure>[], refusee: true);
    }
  }

  Future<void> _poser(Serrure s) =>
      _api('PUT', '/api/e2ee/coffre', s.enJson());

  /// Ce que la dernière lecture du coffre a dit du dernier changement de mot
  /// de passe. `_changeLeFourni` faux : serveur d'avant cette date.
  bool _changeLeFourni = false;
  DateTime? _motDePasseChangeLe;

  /// Faut-il éprouver la serrure « mot de passe » ? (27/11/2026)
  ///
  /// 🔴 SEULEMENT SI ELLE EST PLUS ANCIENNE QUE LE DERNIER CHANGEMENT. L'éprouver
  /// coûte un Argon2id — une à deux secondes et 64 Mio — à chaque connexion,
  /// pour rien la plupart du temps. Un serveur plus ancien ne date rien : on
  /// éprouve comme avant.
  bool _aEprouver(Serrure s, {bool dejaEprouveeIci = false}) {
    if (!_changeLeFourni) return true;
    if (_perimeeSelonDates(s)) return true;
    /*
     * ⚠️ DATE VIDE : mot de passe jamais changé depuis l'ajout de la colonne.
     * Une serrure posée AVANT a pu se périmer sans laisser de trace : on
     * l'éprouve UNE fois sur cet appareil, en silence.
     */
    return _motDePasseChangeLe == null && !dejaEprouveeIci;
  }

  /// La serrure est-elle plus ancienne que le dernier changement de mot de passe ?
  bool _perimeeSelonDates(Serrure s) {
    final change = _motDePasseChangeLe;
    if (!_changeLeFourni || change == null) return false;
    final posee = s.majLe;
    return posee == null || posee.isBefore(change);
  }

  static String _cleEprouvee(String compte) => 'serrure_eprouvee_$compte';

  Future<bool> _eprouveeIci(String? compte) async {
    if (compte == null) return false;
    try {
      return (await SharedPreferences.getInstance()).getBool(_cleEprouvee(compte)) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _marquerEprouvee(String? compte) async {
    if (compte == null) return;
    try {
      await (await SharedPreferences.getInstance()).setBool(_cleEprouvee(compte), true);
    } catch (_) {}
  }

  /* ── Le bloc de contrôle, côté appareil ── */

  bool _controleFourni = false;
  String? _controle;

  /// Dépose le bloc de contrôle — une fois prouvée la clé. Ne lève jamais.
  Future<void> _deposerControle(Uint8List maitresse, String? compte) async {
    if (compte == null || !_controleFourni || _controle != null) return;
    try {
      await _api('PUT', '/api/e2ee/controle', {'controle': creerControle(maitresse, compte)});
    } catch (_) {}
  }

  /// La clé de cet appareil, PROUVÉE — ou `null`. À appeler après `lireCoffre`.
  ///
  /// Par le bloc de contrôle s'il existe. Sinon par la copie de la clé de
  /// compte, chiffrée par la même clé maîtresse : l'ouvrir prouve la clé, et le
  /// bloc est alors posé pour les suivants. Sans l'un ni l'autre, rien.
  Future<Uint8List?> _cleProuvee(String compte) async {
    final m = _maitresse;
    if (m == null || !_controleFourni) return null;
    final controle = _controle;
    if (controle != null) return controleValide(m, controle, compte) ? m : null;
    try {
      final r = await _api('GET', '/api/e2ee/compte', null);
      final cle = r['cle'] as Map<String, dynamic>?;
      if (cle == null) return null;
      dechiffrerCopie(m, cle['priveeChiffree'] as String, aadCleCompte(compte, cle['version'] as int));
    } catch (_) {
      return null;
    }
    await _deposerControle(m, compte);
    return m;
  }

  /// Réessaie [travail] sur une erreur passagère : la plupart des échecs à
  /// faire suivre la serrure sont des coupures réseau.
  Future<T> _avecReessais<T>(Future<T> Function() travail) async {
    const attentes = [Duration(milliseconds: 1500), Duration(seconds: 4)];
    for (var i = 0;; i++) {
      try {
        return await travail();
      } catch (_) {
        if (i >= attentes.length) rethrow;
        await Future<void>.delayed(attentes[i]);
      }
    }
  }

  /* ══════════════ ACTIVER / OUVRIR ══════════════ */

  /// À la connexion : ouvre l'archive, complète ses serrures, et restaure.
  ///
  /// 🔴 TROIS CHOSES, ET L'ORDRE COMPTE.
  ///
  ///   ① OUVRIR — par la clé maîtresse gardée sur l'appareil si elle y est,
  ///      sinon par la serrure « mot de passe ». La première voie est celle qui
  ///      permet d'ouvrir une archive créée avec la SEULE clé de récupération :
  ///      sans elle, cette archive resterait fermée pour toujours sur cet
  ///      appareil, et les nouveaux messages cesseraient d'être sauvegardés.
  ///
  ///   ② COMPLÉTER — si l'archive s'ouvre mais n'a pas de serrure « mot de
  ///      passe », on en pose une MAINTENANT. C'est le seul moment du cycle de
  ///      vie où ce secret existe, et poser une serrure ne demande que la clé
  ///      maîtresse, qu'on vient d'obtenir.
  ///
  ///   ③ RESTAURER — l'historique revient tout seul. Sans cette étape, un
  ///      téléphone neuf reste vide alors que l'archive est là : elle serait
  ///      alimentée sans jamais être relue.
  ///
  /// ⚠️ NE LÈVE JAMAIS ET NE BLOQUE PAS LA CONNEXION : empêcher quelqu'un
  /// d'entrer parce qu'une sauvegarde a échoué serait bien pire que l'absence
  /// d'historique.
  ///
  /// ⚠️ LE MOT DE PASSE N'EST GARDÉ NULLE PART. Il traverse cette fonction et
  /// en sort.
  Future<({int restaures, int illisibles})> aLaConnexion(
    String motDePasse,
    CoffreE2ee coffre,
  ) async {
    final r = await ouvrirEtRestaurer(motDePasse, coffre);
    return (restaures: r.restaures, illisibles: r.illisibles);
  }

  /// [aLaConnexion], vu de l'écran de restauration : chaque étape est
  /// annoncée à [suivi], et l'issue dit ce qui s'est passé.
  ///
  /// 🐛 « UN NOUVEL APPAREIL NE CHARGE PAS L'ARCHIVE » (user, 28/09/2026).
  /// Tout se faisait en fond, et chaque échec était avalé : un mot de passe
  /// changé, une archive protégée par la seule clé de récupération, une
  /// coupure réseau donnaient le même résultat — rien, sans un mot.
  ///
  /// ⚠️ LES OPÉRATIONS ARGON2ID TOURNENT DANS UN ISOLAT (`compute`) : sur le
  /// fil de l'écran, elles le figeaient plusieurs secondes.
  Future<({IssueConnexion issue, int restaures, int illisibles})> ouvrirEtRestaurer(
    String motDePasse,
    CoffreE2ee coffre, {
    SuiviRestauration? suivi,
    // Le compte (27/11/2026) : il lie le bloc de contrôle. Sans lui, pas de bloc.
    String? compte,
  }) async {
    const rien = (issue: IssueConnexion.rienARestaurer, restaures: 0, illisibles: 0);
    const echec = (issue: IssueConnexion.echec, restaures: 0, illisibles: 0);
    const fermee = (issue: IssueConnexion.fermee, restaures: 0, illisibles: 0);

    suivi?.call(const ProgressionRestauration(EtapeRestauration.ouverture, 0));

    final ({List<Serrure> serrures, bool refusee}) etat;
    try {
      etat = await lireCoffre();
    } catch (_) {
      return echec;
    }

    /* ── ① OUVRIR ────────────────────────────────────────────────── */
    if (etat.serrures.isEmpty) {
      // Pas d'archive : on la crée, en silence (décision du 23/09/2026) —
      // sauf si le compte l'a refusée. Rien à restaurer dans les deux cas.
      if (etat.refusee) return rien;
      try {
        // Le code de l'inscription, s'il attend encore : la sauvegarde naît
        // avec ses deux serrures (28/11/2026).
        final code = _codeEnAttente;
        final a = await compute(_creerIsole, (motDePasse, code));
        for (final s in a.serrures) {
          await _poser(s);
        }
        if (code != null) _oublierCodeRetenu();
        _maitresse = a.maitresse;
        await coffre.rangerMaitresse(a.maitresse);
        // La clé vient d'être tirée : la bonne par définition (27/11/2026).
        unawaited(_deposerControle(a.maitresse, compte));
      } catch (_) {
        return echec;
      }
      return rien;
    }

    _maitresse = await coffre.lireMaitresse();
    /*
     * 🔴 LA CLÉ DE CET APPAREIL EST-ELLE ENCORE LA BONNE ? (27/11/2026) Si le
     * bloc de contrôle la refuse, elle vient d'une sauvegarde supprimée puis
     * recréée ailleurs : on l'oublie, et l'on rouvre par le mot de passe.
     */
    final controleLu = _controle;
    if (_maitresse != null &&
        compte != null &&
        controleLu != null &&
        !controleValide(_maitresse!, controleLu, compte)) {
      debugPrint('[e2ee] la clé de cet appareil n\'est plus celle de la sauvegarde : oubliée.');
      _maitresse = null;
    }
    final dejaEprouvee = await _eprouveeIci(compte);
    // La clé maîtresse vient-elle de l'appareil (et non du mot de passe) ?
    // Alors la serrure « mot de passe » n'a pas été éprouvée : voir ②.
    final dejaSurAppareil = _maitresse != null;

    if (_maitresse == null) {
      final mdp = etat.serrures.where((s) => s.type == 'motdepasse');
      /*
       * ⚠️ ARCHIVE FERMÉE : ce mot de passe n'est plus le sien, ou elle n'a
       * que des serrures que cet appareil ne sait pas ouvrir seul. L'écran
       * propose alors le code de récupération.
       */
      var parMotDePasse = false;
      if (mdp.isNotEmpty) {
        try {
          // AES-GCM authentifie : un échec ici veut dire « mauvais mot de passe ».
          _maitresse = await compute(_ouvrirIsole, (motDePasse, mdp.first));
          parMotDePasse = true;
        } catch (_) {
          _maitresse = null;
        }
      }
      if (!parMotDePasse) {
        /*
         * 🔴 MOT DE PASSE OUBLIÉ, REPRIS PAR LE CODE (28/11/2026). La serrure
         * « mot de passe » garde l'ANCIEN ; le code qui vient de servir à la
         * reprise ouvre la serrure « code ». On relie ensuite la sauvegarde au
         * NOUVEAU mot de passe : les appareils suivants n'auront rien à faire.
         */
        final code = _codeEnAttente;
        final serrureCode = etat.serrures.where((s) => s.type == 'code');
        if (code == null || serrureCode.isEmpty) return fermee;
        try {
          _maitresse = await compute(_ouvrirIsole, (code, serrureCode.first));
        } catch (_) {
          _maitresse = null;
          return fermee;
        }
        _oublierCodeRetenu();
      }
      await coffre.rangerMaitresse(_maitresse!);
      if (!parMotDePasse) {
        await relierAuMotDePasse(motDePasse, compte: compte);
      } else if (_perimeeSelonDates(mdp.first)) {
        // Elle vient de s'ouvrir avec ce mot de passe : la clé est la bonne. Si
        // le serveur la dit antérieure au dernier changement, on la repose pour
        // que la question ne revienne pas (27/11/2026).
        unawaited(relierAuMotDePasse(motDePasse));
      }
      unawaited(_marquerEprouvee(compte));
      // Ouverte par une serrure : la clé est prouvée, le bloc peut se poser.
      unawaited(_deposerControle(_maitresse!, compte));
    }

    final serruresMdp = etat.serrures.where((s) => s.type == 'motdepasse').toList();

    /* ── ③ RESTAURER ─────────────────────────────────────────────── */
    try {
      final r = await restaurer(suivi: suivi);
      /*
       * 🔴 UNE SERRURE PÉRIMÉE SE RÉPARE ICI (27/11/2026). Après un mot de
       * passe oublié, ou un changement dont la serrure n'a pas suivi, la
       * serrure garde l'ANCIEN mot de passe : tout nouvel appareil trouvait
       * l'archive fermée. Cet appareil-ci l'ouvre avec sa clé maîtresse, sans
       * passer par la serrure — personne ne la réparait.
       *
       * On l'éprouve avec le mot de passe qu'on vient de taper ; si elle
       * refuse, on la refait. EN FOND : Argon2id prend une à deux secondes,
       * l'entrée n'attend pas.
       *
       * ⚠️ SEULEMENT SI LA CLÉ A LU QUELQUE CHOSE. Une clé restée d'une
       * archive supprimée puis recréée ailleurs n'est plus la bonne : refaire
       * la serrure avec elle fermerait l'archive pour de bon. Un message
       * déchiffré prouve que c'est la bonne. Même règle que le web.
       */
      // Prouvée par le bloc (vérifié plus haut), ou par un message déchiffré.
      final prouvee = _controle != null || r.messages.isNotEmpty;
      if (dejaSurAppareil && prouvee) {
        final m = _maitresse;
        if (m != null) unawaited(_deposerControle(m, compte));
        if (serruresMdp.isEmpty) {
          /*
           * ── ② COMPLÉTER LES SERRURES ── Le seul moment où le mot de passe
           * existe : on pose sa serrure s'il n'y en a pas. APRÈS la
           * restauration et sous la même garde (27/11/2026) : la poser avec une
           * clé qui n'est plus la bonne enverrait les appareils suivants vers
           * une archive qu'ils ne liraient pas.
           */
          unawaited(relierAuMotDePasse(motDePasse));
        } else if (_aEprouver(serruresMdp.first, dejaEprouveeIci: dejaEprouvee)) {
          unawaited(_reparerSerrureSiPerimee(
            motDePasse,
            serruresMdp.first,
            refaireSiOuvre: _perimeeSelonDates(serruresMdp.first),
            compte: compte,
          ));
        }
      }
      return (
        issue: IssueConnexion.restauree,
        restaures: r.messages.length,
        illisibles: r.illisibles,
      );
    } catch (_) {
      return echec;
    }
  }

  /// Ouvre l'archive avec la clé de récupération, et pose la serrure manquante.
  ///
  /// 🔴 LA SEULE SORTIE quand une archive n'a QUE sa clé de récupération et que
  /// l'appareil ne l'a jamais eue. C'est à l'utilisateur de la fournir : nous ne
  /// l'avons jamais eue non plus, et c'est tout l'intérêt.
  Future<bool> ouvrirParRecuperation(
    String saisie,
    CoffreE2ee coffre, {
    String? motDePasse,
  }) async {
    try {
      final etat = await lireCoffre();
      final rec = etat.serrures.where((s) => s.type == 'recuperation');
      final serrureCode = etat.serrures.where((s) => s.type == 'code');
      /*
       * Le code du compte (28/11/2026) ou les 12 mots, selon ce qui est saisi :
       * un ou deux groupes de caractères, c'est le code ; une douzaine de mots,
       * c'est l'ancienne clé.
       */
      final nbMots = saisie.trim().split(RegExp(r'\s+')).where((m) => m.isNotEmpty).length;
      final code = normaliserCodeRecuperation(saisie);
      Uint8List? cle;
      if (serrureCode.isNotEmpty && code.length == 10 && nbMots <= 3) {
        try {
          cle = await compute(_ouvrirIsole, (code, serrureCode.first));
        } catch (_) {
          cle = null;
        }
      }
      if (cle == null) {
        if (rec.isEmpty || nbMots <= 3) return false;
        cle = ouvrirArchive(normaliserCleRecuperation(saisie), rec.first);
      }
      _maitresse = cle;
      await coffre.rangerMaitresse(cle);

      /*
       * ⚠️ ON EN PROFITE POUR POSER LA SERRURE DU MOT DE PASSE si on l'a : sans
       * elle, la prochaine connexion sur un AUTRE appareil redemanderait les
       * douze mots.
       */
      /*
       * 🔴 MÊME SI UNE SERRURE EXISTE (27/11/2026) : après un mot de passe
       * oublié, celle qui existe est PÉRIMÉE — c'est justement pour cela qu'on
       * a eu besoin des 12 mots. La garder ferait redemander les 12 mots sur
       * chaque nouvel appareil.
       */
      if (motDePasse != null && motDePasse.isNotEmpty) {
        await _poser(await compute(_poserIsole, (cle, motDePasse)));
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// La serrure « mot de passe » refuse-t-elle [motDePasse] ? Alors elle est
  /// périmée : on la refait avec la clé maîtresse de cet appareil. Ne lève
  /// jamais.
  ///
  /// [refaireSiOuvre] : le serveur la dit antérieure au dernier changement —
  /// même si elle s'ouvre, on la repose (sel neuf, date neuve), sans quoi la
  /// question reviendrait à chaque connexion.
  Future<void> _reparerSerrureSiPerimee(
    String motDePasse,
    Serrure serrure, {
    bool refaireSiOuvre = false,
    String? compte,
  }) async {
    try {
      await compute(_ouvrirIsole, (motDePasse, serrure));
      if (refaireSiOuvre) await relierAuMotDePasse(motDePasse);
      await _marquerEprouvee(compte);
      return; // Elle s'ouvre : rien à réparer.
    } catch (_) {
      // Elle refuse ce mot de passe : périmée.
    }
    final cle = _maitresse;
    if (cle == null) return;
    try {
      await _poser(await compute(_poserIsole, (cle, motDePasse)));
      await _marquerEprouvee(compte);
      debugPrint('[e2ee] serrure « mot de passe » périmée, refaite.');
    } catch (e) {
      debugPrint('[e2ee] serrure périmée, réparation impossible : $e');
    }
  }

  /// Relie l'archive ouverte au mot de passe [motDePasse] — déjà vérifié par
  /// l'appelant — en refaisant sa serrure, même si une autre existe.
  ///
  /// [compte] : la clé est d'abord éprouvée contre le bloc de contrôle — la
  /// poser fausse fermerait la sauvegarde aux autres appareils.
  Future<bool> relierAuMotDePasse(String motDePasse, {String? compte}) async {
    final cle = _maitresse;
    if (cle == null) return false;
    if (compte != null) {
      await lireCoffre();
      final controle = _controle;
      if (controle != null && !controleValide(cle, controle, compte)) return false;
    }
    try {
      await _poser(await compute(_poserIsole, (cle, motDePasse)));
      return true;
    } catch (_) {
      return false;
    }
  }

  /* ══════════════ COUCHE A : LA SERRURE AVEC LE MOT DE PASSE ══════════════ */

  /// Fabrique, AVANT le changement de mot de passe, la serrure du nouveau
  /// (27/11/2026). Elle part dans la même requête que lui, et le serveur écrit
  /// les deux ensemble : une coupure ne peut plus les séparer.
  ///
  /// La clé vient de l'ancienne serrure ouverte par l'ancien mot de passe — ce
  /// qui la prouve — ou, si celle-ci est déjà périmée, de cet appareil, prouvée
  /// par le bloc de contrôle. `null` : rien à joindre.
  Future<Serrure?> preparerSerrureMotDePasse(String ancien, String nouveau, String compte) async {
    try {
      final etat = await lireCoffre();
      if (etat.serrures.isEmpty) return null;
      final ancienne = etat.serrures.where((s) => s.type == 'motdepasse');
      if (ancienne.isNotEmpty) {
        try {
          final m = await compute(_ouvrirIsole, (ancien, ancienne.first));
          return await compute(_poserIsole, (m, nouveau));
        } catch (_) {
          // Périmée : on passe à la clé de cet appareil.
        }
      }
      final m = await _cleProuvee(compte);
      return m == null ? null : await compute(_poserIsole, (m, nouveau));
    } catch (_) {
      return null;
    }
  }

  /* ══════════════ CHANTIER 2 : LA SERRURE « CONTACTS » ══════════════ */

  /// Pose (ou remplace) la serrure « contacts » avec [secret]. La clé doit
  /// être prouvée : une serrure sur une clé fausse rendrait les parts inutiles.
  Future<bool> poserSerrureContacts(String secret, String compte) async {
    try {
      await lireCoffre();
      final m = await _cleProuvee(compte);
      if (m == null) return false;
      await _poser(poserSerrure(m, TypeSerrure.contacts, secret));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Ouvre l'archive avec le secret refait par les contacts, la range, et
  /// refait la serrure « mot de passe » si [motDePasse] est connu.
  Future<bool> ouvrirParContacts(
    String secret,
    CoffreE2ee coffre, {
    String? motDePasse,
    String? compte,
  }) async {
    try {
      final etat = await lireCoffre();
      final s = etat.serrures.where((x) => x.type == 'contacts');
      if (s.isEmpty) return false;
      final cle = ouvrirArchive(secret, s.first);
      _maitresse = cle;
      await coffre.rangerMaitresse(cle);
      if (motDePasse != null && motDePasse.isNotEmpty) {
        unawaited(relierAuMotDePasse(motDePasse, compte: compte));
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /* ══════════════ LA SERRURE « CODE » (28/11/2026) ══════════════ */

  /// Pose (ou remplace) la serrure « code ». La clé doit être prouvée, comme
  /// pour la serrure « contacts ». Faux sinon. Argon2id, dans un isolat.
  Future<bool> poserSerrureCode(String code, String compte, {String? motDePasse}) async {
    final propre = normaliserCodeRecuperation(code);
    if (propre.isEmpty) return false;
    try {
      final etat = await lireCoffre();
      if (etat.serrures.isEmpty) return false;
      var m = await _cleProuvee(compte);
      /*
       * 🐛 UN COMPTE NEUF N'A PAS ENCORE DE QUOI PROUVER SA CLÉ (test du
       * 28/11/2026, jumeau du web) : ni bloc de contrôle ni clé de compte tant
       * qu'aucun message n'est passé. Le mot de passe qu'on vient de taper
       * ouvre la serrure « mot de passe » : c'est une preuve, et le bloc
       * manquant se pose au passage.
       */
      final serrureMdp = etat.serrures.where((s) => s.type == 'motdepasse');
      if (m == null && motDePasse != null && motDePasse.isNotEmpty && serrureMdp.isNotEmpty) {
        try {
          final ouverte = await compute(_ouvrirIsole, (motDePasse, serrureMdp.first));
          m = ouverte;
          if (_controle == null) unawaited(_deposerControle(ouverte, compte));
        } catch (_) {
          m = null;
        }
      }
      if (m == null) return false;
      await _poser(await compute(_poserCodeIsole, (m, propre)));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Ce qui peut rouvrir la sauvegarde sans mot de passe : le code, les 12 mots.
  Future<({bool code, bool mots})> secretsDeRecuperation() async {
    try {
      final serrures = (await lireCoffre()).serrures;
      return (
        code: serrures.any((s) => s.type == 'code'),
        mots: serrures.any((s) => s.type == 'recuperation'),
      );
    } catch (_) {
      return (code: false, mots: false);
    }
  }

  /// Ce que la veille doit faire du code (28/11/2026). Jumeau du web.
  ///
  ///  - `fait` / `rien` : relié, ou rien à relier ;
  ///  - `attendre` : une sauvegarde existe sans serrure « code », mais elle
  ///    n'est pas (encore) ouverte ici : on repassera ;
  ///  - `aGenerer` : le compte n'a pas de code, ou la sauvegarde ouverte ici
  ///    n'a pas de serrure « code » et le code ne se lit plus (haché) : il faut
  ///    en générer un neuf, mot de passe à l'appui — la fenêtre unique.
  ///
  /// Les trois cas des comptes d'avant :
  ///  ① un code d'avant, encore en clair : relié en fond, puis haché (PUT) ;
  ///  ② pas de code : `aGenerer` ;
  ///  ③ les 12 mots : leur serrure reste et s'ouvre toujours ; le code
  ///    s'ajoute par ① ou ②.
  ///
  /// ⚠️ NE LÈVE JAMAIS. La route du code n'admet que 10 appels par minute : on
  /// ne l'interroge que si la sauvegarde n'a pas déjà sa serrure « code ».
  Future<IssueCode> relierCodeSiPossible(String compte) async {
    try {
      final etat = await lireCoffre();
      final serrures = etat.serrures;
      final sauvegardeIci = _maitresse != null && serrures.isNotEmpty;

      final enAttente = _codeEnAttente;
      if (sauvegardeIci && enAttente != null && await poserSerrureCode(enAttente, compte)) {
        _oublierCodeRetenu();
        return IssueCode.fait;
      }
      if (serrures.any((s) => s.type == 'code')) return IssueCode.rien;

      final r = await _api('GET', '/api/account/recovery-id', null);
      if (r['aCode'] == false) return IssueCode.aGenerer;
      if (serrures.isEmpty) return IssueCode.rien;
      if (!sauvegardeIci) return IssueCode.attendre;
      final aRelier = r['codeARelier'];
      if (aRelier is String && aRelier.isNotEmpty) {
        if (!await poserSerrureCode(aRelier, compte)) return IssueCode.attendre;
        await _api('PUT', '/api/account/recovery-id', null);
        return IssueCode.fait;
      }
      return IssueCode.aGenerer;
    } catch (_) {
      return IssueCode.rien;
    }
  }

  /// Le code neuf (réglages, fenêtre unique) : relié tout de suite si la
  /// sauvegarde est ouverte ici, sinon gardé en mémoire pour la veille.
  Future<bool> relierCodeNeuf(String code, String compte, {String? motDePasse}) async {
    if (await poserSerrureCode(code, compte, motDePasse: motDePasse)) return true;
    retenirCodePourSauvegarde(code);
    return false;
  }

  /* ══════════════ COUCHE B : LA SERRURE PÉRIMÉE ══════════════ */

  /// Cet appareil a-t-il la clé, alors que la serrure « mot de passe » ne suit
  /// plus le mot de passe du compte ? Les autres appareils trouvent alors la
  /// sauvegarde fermée ; celui-ci peut la réparer s'il connaît le mot de passe
  /// actuel — d'où le bandeau qui le demande. Faux en cas de doute.
  Future<bool> serrureMotDePassePerimee(String compte) async {
    if (_maitresse == null) return false;
    final etat = await lireCoffre();
    if (etat.serrures.isEmpty) return false;
    if (await _cleProuvee(compte) == null) return false;
    final s = etat.serrures.where((x) => x.type == 'motdepasse');
    return s.isEmpty || _perimeeSelonDates(s.first);
  }

  /* ══════════════ COUCHE C : LA CLÉ PASSE D'UN APPAREIL À L'AUTRE ══════════════ */

  /*
   * 🔴 LE CAS QUE TOUT CELA RÈGLE (27/11/2026) : le mot de passe a changé, la
   * serrure n'a pas suivi, et l'on se connecte sur un NOUVEL appareil — la
   * sauvegarde y reste fermée. Un appareil déjà connecté, lui, a la clé.
   *
   * Le nouvel appareil tire une paire éphémère et dépose la publique ; l'autre
   * lui scelle la clé maîtresse (le format des emballages de groupe, éprouvé
   * et jumeau du web) ; le nouvel appareil la vérifie par le bloc de contrôle,
   * la range et refait la serrure avec le mot de passe qu'il vient de taper.
   *
   * 🔴 LA CLÉ PRIVÉE ÉPHÉMÈRE EST RANGÉE DANS LE COFFRE depuis le 11/12/2026
   * (`CoffreE2ee.rangerDemandeCle`, par sa file d'accès). Elle ne vivait
   * qu'en mémoire : une application fermée par Android avant la réponse ne
   * pouvait plus l'ouvrir, et redemandait toutes les 12 h — la fenêtre « Un
   * appareil demande vos anciens messages » revenait sans fin sur le site.
   * [reprendreDemande] la relit après un redémarrage.
   */
  ({String id, Uint8List priv})? _demande;

  /// Une demande de cet appareil attend-elle la clé ?
  bool get demandeEnAttente => _demande != null;

  /// Demande la clé aux autres appareils du compte. [motDePasse] : celui qu'on
  /// vient de taper, vérifié par le serveur — c'est ce qui rend l'accord
  /// automatique possible. Rend l'identifiant de la demande, ou `null`.
  Future<String?> demanderCleAuxAppareils({
    required String appareil,
    required String libelle,
    String? motDePasse,
    CoffreE2ee? coffre,
  }) async {
    try {
      final paire = Curve.generateKeyPair();
      final r = await _api('POST', '/api/e2ee/demandes-cle', {
        'appareil': appareil,
        'libelle': libelle,
        'clePublique': base64.encode(paire.publicKey.serialize()),
        if (motDePasse != null && motDePasse.isNotEmpty) 'motDePasse': motDePasse,
      });
      final id = r['id'] as String;
      _demande = (id: id, priv: Uint8List.fromList(paire.privateKey.serialize()));
      if (coffre != null) {
        try {
          await coffre.rangerDemandeCle(id, _demande!.priv);
        } catch (e) {
          // Sans le coffre, on retombe sur la mémoire : comme avant.
          debugPrint('[e2ee] clé de la demande non rangée : $e');
        }
      }
      return id;
    } catch (e) {
      debugPrint('[e2ee] demande de clé impossible : $e');
      return null;
    }
  }

  /// Efface la clé temporaire rangée ; ne lève jamais.
  Future<void> _oublierDemande(CoffreE2ee coffre) async {
    try {
      await coffre.oublierDemandeCle();
    } catch (_) {}
  }

  /// Une demande de cet appareil attend-elle, en mémoire OU rangée dans le
  /// coffre (application relancée depuis) ? La reprend en mémoire si besoin.
  Future<bool> reprendreDemande(CoffreE2ee coffre) async {
    if (_demande != null) return true;
    try {
      _demande = await coffre.lireDemandeCle();
    } catch (_) {}
    return _demande != null;
  }

  /// Relit MA demande. `recue` : la clé est là, vérifiée et rangée.
  /// [motDePasse] : s'il est connu, la serrure est refaite avec lui aussitôt.
  ///
  /// `rejetee` : la clé reçue ne passe pas le bloc de contrôle. On ne s'en sert
  /// pas — une clé fausse, rangée puis posée, fermerait la sauvegarde pour tous.
  Future<IssueDemande> relireDemandeCle(
    CoffreE2ee coffre,
    String compte, {
    String? motDePasse,
  }) async {
    var d = _demande;
    if (d == null) {
      try {
        d = await coffre.lireDemandeCle();
      } catch (_) {}
    }
    if (d == null) return IssueDemande.aucune;
    _demande = d;
    final Map<String, dynamic> r;
    try {
      r = await _api('GET', '/api/e2ee/demandes-cle/${Uri.encodeComponent(d.id)}', null);
    } on ApiException catch (e) {
      if (e.statusCode == 404) {
        _demande = null;
        await _oublierDemande(coffre);
        return IssueDemande.aucune;
      }
      return IssueDemande.attente;
    } catch (_) {
      return IssueDemande.attente;
    }
    final etat = r['etat'] as String? ?? '';
    if (etat == 'ouverte') return IssueDemande.attente;
    // Close, quelle qu'en soit l'issue : la clé temporaire n'a plus d'usage.
    _demande = null;
    await _oublierDemande(coffre);
    if (etat == 'servie' && r['enveloppe'] is String) {
      final Uint8List m;
      try {
        m = deballerCle(r['enveloppe'] as String, d.priv, contexteDemande(d.id, compte));
      } catch (_) {
        return IssueDemande.rejetee;
      }
      await lireCoffre();
      final controle = _controle;
      // L'appareil qui sert dépose le bloc avant de servir : sans lui, refus.
      if (controle == null || !controleValide(m, controle, compte)) return IssueDemande.rejetee;
      _maitresse = m;
      await coffre.rangerMaitresse(m);
      if (motDePasse != null && motDePasse.isNotEmpty) {
        unawaited(relierAuMotDePasse(motDePasse, compte: compte));
      }
      return IssueDemande.recue;
    }
    if (etat == 'refusee') return IssueDemande.refusee;
    return IssueDemande.expiree;
  }

  /// Les demandes ouvertes des AUTRES appareils — seulement si la clé est ici.
  Future<List<DemandeCle>> demandesCleOuvertes(String appareil) async {
    if (_maitresse == null) return const [];
    try {
      final r = await _api(
        'GET',
        '/api/e2ee/demandes-cle?appareil=${Uri.encodeQueryComponent(appareil)}',
        null,
      );
      return (r['demandes'] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .map(DemandeCle.depuisJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Scelle la clé maîtresse pour l'appareil qui la demande.
  ///
  /// ⚠️ SEULEMENT UNE CLÉ PROUVÉE (bloc de contrôle, ou copie de la clé de
  /// compte — le bloc est alors posé). Transmettre une clé fausse ferait plus
  /// de mal que de ne rien transmettre.
  Future<bool> servirDemandeCle(DemandeCle d, String compte) async {
    await lireCoffre();
    final m = await _cleProuvee(compte);
    if (m == null) return false;
    try {
      final enveloppe = emballerCle(m, base64.decode(d.clePublique), contexteDemande(d.id, compte));
      await _api('POST', '/api/e2ee/demandes-cle/${Uri.encodeComponent(d.id)}/reponse',
          {'enveloppe': enveloppe});
      return true;
    } catch (e) {
      debugPrint('[e2ee] clé non transmise : $e');
      return false;
    }
  }

  /// « Ce n'est pas moi » : refuse, et le serveur déconnecte l'appareil. Rend
  /// son identifiant, à annoncer au temps réel, ou `null`.
  Future<String?> refuserDemandeCle(DemandeCle d) async {
    try {
      final r = await _api('POST', '/api/e2ee/demandes-cle/${Uri.encodeComponent(d.id)}/refus', {});
      return r['appareil'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Une archive existe-t-elle pour ce compte ? Faux en cas de doute.
  Future<bool> aUneArchive() async {
    try {
      return (await lireCoffre()).serrures.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// L'archive a-t-elle une clé de récupération ? Faux en cas de doute.
  Future<bool> aUneCleDeRecuperation() async {
    try {
      return (await lireCoffre()).serrures.any((s) => s.type == 'recuperation');
    } catch (_) {
      return false;
    }
  }

  /// Ajoute une clé de récupération à une archive déjà ouverte.
  ///
  /// ⚠️ RIEN N'EST RECHIFFRÉ : on ré-enveloppe 32 octets. Une archive de cent
  /// mégaoctets gagne une serrure en quelques millisecondes.
  Future<String?> ajouterCleRecuperation() async {
    final cle = _maitresse;
    if (cle == null) return null;
    final mots = tirerCleRecuperation();
    await _poser(poserSerrure(cle, TypeSerrure.recuperation, mots));
    return mots;
  }


  /// Crée l'archive avec SES DEUX SERRURES, et rend la clé de récupération.
  ///
  /// 🔴 DEUX SERRURES D'UN COUP. Le mot de passe rouvre l'archive à chaque
  /// connexion sans rien demander ; la clé de récupération la rouvre sur un
  /// appareil neuf, ou si le mot de passe est oublié. Avec une seule des deux,
  /// il resterait toujours un cas où l'archive se referme pour de bon.
  ///
  /// ⚠️ LA CLÉ MAÎTRESSE EST AUSSI RANGÉE SUR L'APPAREIL : c'est ce qui permet
  /// d'ajouter une serrure plus tard sans redemander quoi que ce soit.
  ///
  /// ⚠️ SI UNE ARCHIVE EXISTE DÉJÀ, ON N'EN CRÉE PAS UNE SECONDE — on poserait
  /// une archive orpheline, et l'ancienne deviendrait illisible. On rend alors
  /// `null` : il n'y a pas de nouvelle clé à montrer.
  Future<String?> activerAvecDeuxSerrures(
    String motDePasse,
    CoffreE2ee coffre,
  ) async {
    final etat = await lireCoffre();
    if (etat.serrures.isNotEmpty) {
      /*
       * 🔴 UNE ARCHIVE EXISTE : ON L'OUVRE. On ne la remplace pas, mais sortir
       * sans rien faire était tout aussi mauvais.
       *
       * 🐛 C'ÉTAIT UN `return null` SEC, et voici ce qu'il coûtait. Quelqu'un
       * qui avait déjà une archive — créée depuis le web — activait le
       * chiffrement sur son téléphone, tapait son mot de passe... et la clé
       * maîtresse n'était JAMAIS rangée sur l'appareil.
       *
       * Conséquence exacte, observée le 27/09 : les messages REÇUS revenaient
       * (ils passent par les enveloppes) mais pas ceux qu'on avait ENVOYÉS, ni
       * aucune conversation menée d'un navigateur à l'autre — tout ce qui
       * dépend de l'archive, et rien d'autre.
       *
       * ⚠️ LE MOT DE PASSE VIENT D'ÊTRE TAPÉ, ET C'EST TOUT L'INTÉRÊT DE SA
       * SERRURE. La demander puis ne pas s'en servir était le pire des deux
       * mondes : on dérange la personne et on n'ouvre rien.
       *
       * ⚠️ ON REND TOUJOURS `null` : il n'y a pas de NOUVELLE clé de
       * récupération à montrer, celle de l'archie d'origine reste la bonne.
       */
      final mdp = etat.serrures.where((s) => s.type == 'motdepasse');
      if (mdp.isNotEmpty && _maitresse == null) {
        try {
          _maitresse = ouvrirArchive(motDePasse, mdp.first);
          await coffre.rangerMaitresse(_maitresse!);
        } catch (_) {
          /*
           * ⚠️ MOT DE PASSE QUI NE CORRESPOND PAS À LA SERRURE — le cas
           * arrive quand il a changé depuis. Le chiffrement de la conversation
           * s'active quand même : il ne dépend pas de l'archive. C'est
           * l'historique qui restera fermé, et la clé de récupération est là
           * pour ça.
           */
        }
      }
      return null;
    }

    /*
     * ⚠️ PLUS DE 12 MOTS (28/11/2026) : un seul code pour tout, celui du
     * compte. La sauvegarde naît avec la serrure « mot de passe », et la
     * serrure « code » si le code attend encore en mémoire ; sinon la veille
     * la reliera. Rend donc toujours `null`.
     */
    final code = _codeEnAttente;
    final a = await compute(_creerIsole, (motDePasse, code));
    for (final s in a.serrures) {
      await _poser(s);
    }
    if (code != null) _oublierCodeRetenu();
    _maitresse = a.maitresse;
    await coffre.rangerMaitresse(a.maitresse);
    return null;
  }

  /// Ré-enveloppe la serrure « mot de passe » avec le nouveau.
  ///
  /// 🐛 SANS CECI, CHANGER DE MOT DE PASSE CASSE LA SAUVEGARDE EN SILENCE : la
  /// serrure garde l'ANCIEN, et l'ouverture automatique échoue à la connexion
  /// suivante. L'utilisateur le découvre au pire moment — en changeant
  /// d'appareil.
  ///
  /// ⚠️ RIEN N'EST RECHIFFRÉ : on ré-enveloppe 32 octets.
  ///
  /// ⚠️ IL FAUT QUE L'ARCHIVE SOIT OUVERTE. Elle l'est si cet appareil a déjà
  /// sa clé maîtresse — c'est le cas normal après une connexion réussie.
  ///
  /// ⚠️ NE LÈVE JAMAIS : le mot de passe du compte a DÉJÀ changé quand on
  /// arrive ici. Échouer bruyamment laisserait croire que le changement n'a pas
  /// eu lieu.
  ///
  /// 🐛 ARGON2ID HORS DE L'ÉCRAN (27/11/2026) : la serrure se fabriquait sur le
  /// fil de l'interface, qui se figeait une à deux secondes. Et l'envoi
  /// réessaie deux fois — le nouveau mot de passe n'est connu que maintenant.
  Future<bool> suivreChangementMotDePasse(String nouveau) async {
    final cle = _maitresse;
    if (cle == null) return false;
    try {
      final serrure = await compute(_poserIsole, (cle, nouveau));
      await _avecReessais(() => _poser(serrure));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Pose la serrure « trousseau » de cet appareil.
  ///
  /// ⚠️ ELLE EST PAR APPAREIL, pas par compte : le serveur l'exige, et c'est ce
  /// qui permet au téléphone et au navigateur d'en avoir chacun une. Sans cette
  /// distinction, poser la sienne effacerait celle de l'autre.
  Future<bool> poserTrousseau(String secret, String appareil) async {
    final cle = _maitresse;
    if (cle == null) return false;
    try {
      await _poser(poserSerrure(cle, TypeSerrure.trousseau, secret,
          appareil: appareil));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Ouvre l'archive par le trousseau de cet appareil.
  Future<bool> ouvrirParTrousseau(
    String secret,
    String appareil,
    CoffreE2ee coffre,
  ) async {
    try {
      final etat = await lireCoffre();
      /*
       * ⚠️ ON CHERCHE LA SERRURE DE CET APPAREIL, pas « la » serrure trousseau.
       * Celle du téléphone n'ouvre rien depuis la tablette, et essayer avec le
       * mauvais secret échouerait sans qu'on sache pourquoi.
       */
      final sienne = etat.serrures.where(
        (s) => s.type == 'trousseau' && s.appareil == appareil,
      );
      if (sienne.isEmpty) return false;

      final cle = ouvrirArchive(secret, sienne.first);
      _maitresse = cle;
      await coffre.rangerMaitresse(cle);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Referme — déconnexion, ou changement de compte.
  void refermer() => _maitresse = null;

  /* ══════════════ DÉPOSER ══════════════ */

  /// Dépose un lot de messages dans l'archive.
  ///
  /// ⚠️ PAR LOTS, PAS PAR MESSAGE. Un bloc par message ferait une requête réseau
  /// par message, et 200 octets de chiffré pour 30 de texte — l'en-tête AES-GCM
  /// et le JSON pèsent plus que la charge.
  Future<bool> deposer(List<Map<String, dynamic>> messages) async {
    final cle = _maitresse;
    if (cle == null || messages.isEmpty) return false;

    try {
      final clair = Uint8List.fromList(
        utf8.encode(jsonEncode({'v': 1, 'messages': messages})),
      );
      final iv = ivNeuf();
      await _api('POST', '/api/e2ee/archive', {
        'iv': base64.encode(iv),
        'contenu': base64.encode(chiffrerAvec(cle, iv, clair)),
        'nbMessages': messages.length,
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Relit toute l'archive.
  ///
  /// ⚠️ UN BLOC ILLISIBLE NE BLOQUE PAS LES AUTRES : on le compte et on continue.
  /// Une restauration silencieusement partielle est pire qu'un échec net, donc
  /// le nombre remonte à l'appelant.
  /// Tous les blocs de l'archive, page après page.
  ///
  /// 🐛 ON NE LISAIT QUE LA PREMIÈRE PAGE. Le serveur rend au plus 2 000 blocs
  /// par appel et donne `suivant` quand il en reste : au-delà, les messages
  /// les plus RÉCENTS manquaient à la restauration, en silence. Prouvé côté
  /// serveur (`e2ee-archive-banc.mjs` ⑧) et ici par
  /// `test/e2ee_archive_pages_test.dart`.
  ///
  /// ⚠️ 50 TOURS AU PLUS : un serveur qui rendrait toujours le même `suivant`
  /// ferait tourner la boucle sans fin. 50 pages = 100 000 blocs.
  Future<List<Map<String, dynamic>>> lireTousLesBlocs({SuiviRestauration? suivi}) async {
    final blocs = <Map<String, dynamic>>[];
    String? suivant;
    // `totalArchive` n'est rendu qu'en première page, par un serveur récent
    // (backend 5c1c7e0). Sans lui, la barre avance sans total connu.
    int? total;
    for (var tour = 0; tour < 50; tour++) {
      final r = await _api(
        'GET',
        suivant == null
            ? '/api/e2ee/archive'
            : '/api/e2ee/archive?apres=${Uri.encodeQueryComponent(suivant)}',
        null,
      );
      total ??= (r['totalArchive'] as num?)?.toInt();
      blocs.addAll((r['blocs'] as List? ?? const []).cast<Map<String, dynamic>>());
      suivi?.call(ProgressionRestauration(
          EtapeRestauration.telechargement, blocs.length, total));
      suivant = r['suivant'] as String?;
      if (suivant == null) break;
    }
    return blocs;
  }

  Future<({List<Map<String, dynamic>> messages, int illisibles})> restaurer({
    SuiviRestauration? suivi,
  }) async {
    final cle = _maitresse;
    if (cle == null) return (messages: <Map<String, dynamic>>[], illisibles: 0);

    final blocs = await lireTousLesBlocs(suivi: suivi);

    final vus = <String, Map<String, dynamic>>{};
    var illisibles = 0;

    for (var i = 0; i < blocs.length; i++) {
      final b = blocs[i];
      /*
       * ⚠️ UN TOUR DE BOUCLE TOUS LES 25 BLOCS : le déchiffrement est
       * synchrone, et sans cette pause l'écran ne se redessinerait qu'à la
       * fin — la barre sauterait de 0 à 100 %.
       */
      if (suivi != null && i % 25 == 0) {
        suivi(ProgressionRestauration(
            EtapeRestauration.dechiffrement, i, blocs.length));
        await Future<void>.delayed(Duration.zero);
      }
      try {
        final clair = dechiffrerAvec(
          cle,
          Uint8List.fromList(base64.decode(b['iv'] as String)),
          Uint8List.fromList(base64.decode(b['contenu'] as String)),
        );
        final charge = jsonDecode(utf8.decode(clair)) as Map<String, dynamic>;
        /*
         * ⚠️ LA VERSION SE VÉRIFIE ET ON S'ARRÊTE SI ELLE EST INCONNUE. Un
         * client ancien rendrait sinon des messages tronqués sans le dire.
         */
        if (charge['v'] != 1) {
          illisibles++;
          continue;
        }
        for (final m in listeDe(charge, 'messages')) {
          // Du plus ancien au plus récent : une correction déposée plus tard
          // l'emporte sur la version d'origine.
          vus[m['id'] as String] = m;
        }
      } catch (_) {
        illisibles++;
      }
    }
    /*
     * 🔴 ON ÉCRIT ICI, ET NON CHEZ CHAQUE APPELANT.
     *
     * 🐛 L'écriture vivait dans `aLaConnexion`. L'écran de sauvegarde, lui,
     * appelle `restaurer()` directement — pour la clé de récupération comme
     * pour le trousseau. Il annonçait « 42 message(s) restauré(s) » et n'en
     * rangeait AUCUN : deux chemins sur trois jetaient ce qu'ils venaient de
     * déchiffrer.
     *
     * ⚠️ UNE OPÉRATION QUI N'EST COMPLÈTE QU'À CONDITION QUE L'APPELANT AJOUTE
     * UNE LIGNE finira par rencontrer un appelant qui l'oublie. La remonter ici
     * supprime la question.
     */
    final messages = vus.values.toList();
    await _ecrireDansLeCache(messages, suivi: suivi);
    final fils = {
      for (final m in messages)
        if (m['convId'] is String) m['convId'] as String,
    };
    if (fils.isNotEmpty && !_restaurations.isClosed) _restaurations.add(fils);
    return (messages: messages, illisibles: illisibles);
  }

  /// Supprime tout — blocs ET serrures — et mémorise le refus.
  Future<void> toutEffacer() async {
    await _api('DELETE', '/api/e2ee/archive', null);
    refermer();
  }
  /// Range dans le cache local ce que l'archive vient de rendre.
  ///
  /// ⚠️ UN MESSAGE MAL FORMÉ N'ARRÊTE PAS LES AUTRES. Une archive écrite par un
  /// client plus ancien peut porter un champ de moins ; refuser le lot entier
  /// pour une ligne ferait perdre toute une conversation.
  ///
  /// ⚠️ ON NE SAIT PAS TOUJOURS QUI A ÉCRIT. Les archives posées avant que
  /// l'expéditeur ne soit enregistré n'ont pas ce champ : la bulle s'affichera
  /// alors du côté des messages reçus. Mieux vaut un message du mauvais côté
  /// qu'un message absent.
  Future<void> _ecrireDansLeCache(
    List<Map<String, dynamic>> messages, {
    SuiviRestauration? suivi,
  }) async {
    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (suivi != null && i % 25 == 0) {
        suivi(ProgressionRestauration(
            EtapeRestauration.rangement, i, messages.length));
      }
      try {
        final id = m['id'] as String?;
        final convId = m['convId'] as String?;
        final texte = m['texte'] as String?;
        // Le média d'un message — absent des archives d'avant le 03/10/2026.
        // Un descripteur mal formé est écarté seul : le texte passe quand même.
        DescripteurMedia? media;
        try {
          if (m['media'] != null) media = DescripteurMedia.depuisJson(m['media']);
        } catch (_) {}
        if (id == null || convId == null || (texte == null && media == null)) {
          continue;
        }

        /*
         * 🔴 DEUX FORMATS COEXISTENT DANS L'ARCHIVE, ET IL FAUT LES DEUX.
         *
         * Le web écrit `quand` en MILLISECONDES depuis 1970 ; d'anciens blocs
         * peuvent porter une date ISO. Ne lire que l'une des deux ferait
         * retomber l'autre sur « maintenant » — et toute une conversation
         * restaurée se serait empilée à la date du jour, dans le désordre.
         *
         * ⚠️ L'ORDRE COMPTE : on essaie le nombre d'abord. `DateTime.tryParse`
         * accepte certaines suites de chiffres et rendrait une date absurde.
         */
        final brut = m['quand'];
        final quand = brut is num
            ? DateTime.fromMillisecondsSinceEpoch(brut.toInt())
            : DateTime.tryParse('$brut') ?? DateTime.now();
        /*
         * 🐛 C'ÉTAIT UN `upsert` — un `INSERT OR REPLACE` de la ligne entière.
         * Il remettait à zéro la suppression, l'expiration et le statut, à
         * chaque lancement où l'archive avait grossi : un message supprimé
         * pour tous ou éphémère ressortait en clair. Voir
         * `restauration_archive.dart`.
         */
        await MessageCache.restaurerDepuisArchive(
          id: id,
          convId: convId,
          expediteurId: (m['expediteurId'] as String?) ?? '',
          texte: texte ?? '',
          quand: quand,
          media: media,
          // Absents des archives d'avant le 06/10/2026.
          genre: genresCharge.contains(m['genre']) ? m['genre'] as String : null,
          replyToId: m['reponseA'] is String ? m['reponseA'] as String : null,
        );
      } catch (_) {
        // Ligne illisible : on passe à la suivante.
      }
    }
  }

  /// Le nombre de blocs de l'archive, d'après la première page du serveur.
  ///
  /// 🐛 ON COMPTAIT LA PAGE, PAS L'ARCHIVE. La première page s'arrête à 2 000
  /// blocs : au-delà, ce compte restait figé, et la reprise au démarrage
  /// croyait l'archive inchangée pour toujours. `totalArchive` est le compte
  /// du serveur (première page seulement) ; un serveur antérieur ne le donne
  /// pas, et la page fait alors foi, comme avant.
  @visibleForTesting
  static int nombreDeBlocs(Map<String, dynamic> premierePage) =>
      (premierePage['totalArchive'] as num?)?.toInt() ??
      (premierePage['blocs'] as List? ?? const []).length;

  /// Reprend l'archive au démarrage, sans rien demander.
  ///
  /// 🔴 `aLaConnexion` NE TOURNE QU'À LA CONNEXION, et c'était le trou.
  /// Quelqu'un qui reste connecté — le cas normal — ne repasse jamais par cet
  /// écran. Les messages arrivés entre-temps sur un AUTRE appareil restaient
  /// donc dans l'archive, intacts, sans que rien n'aille les chercher.
  ///
  /// ⚠️ LE MOT DE PASSE N'EST PAS NÉCESSAIRE ICI : la clé maîtresse est déjà
  /// dans le coffre sécurisé depuis la première ouverture. C'est ce qui permet
  /// de le faire à chaque lancement, en silence.
  ///
  /// ⚠️ ON NE REFAIT RIEN SI L'ARCHIVE N'A PAS GROSSI. Déchiffrer deux mille
  /// blocs à chaque lancement coûterait cher pour rien ; on retient le nombre
  /// de blocs déjà repris. Les écritures étant de toute façon idempotentes,
  /// se tromper ici ne coûte qu'un tour de travail, jamais une donnée.
  ///
  /// ⚠️ NE LÈVE JAMAIS : c'est un rattrapage de fond, pas un préalable.
  /// Relit la clé maîtresse gardée sur l'appareil, sans réseau : c'est tout
  /// ce qu'il faut à [deposer] (relève d'arrière-plan, 14/11/2026).
  Future<void> chargerMaitresse(CoffreE2ee coffre) async {
    try {
      _maitresse ??= await coffre.lireMaitresse();
    } catch (_) {}
  }

  Future<int> reprendreAuDemarrage(CoffreE2ee coffre, {bool force = false}) async {
    try {
      _maitresse ??= await coffre.lireMaitresse();
      if (_maitresse == null) return 0;

      final r = await _api('GET', '/api/e2ee/archive', null);
      final blocs = nombreDeBlocs(r);
      if (blocs == 0) return 0;

      /*
       * ⚠️ `force` CONTOURNE CE RACCOURCI, ET IL LE FAUT. Le compte de blocs
       * dit si l'ARCHIVE a bougé ; il ne dit rien du cache LOCAL, qui peut
       * avoir été vidé, remplacé par les lignes sans texte du serveur, ou
       * n'avoir jamais reçu ce que l'archive contient.
       *
       * 🔴 UN RACCOURCI QUI SUPPOSE L'ÉTAT DE L'AUTRE CÔTÉ finit par se
       * tromper. Celui-ci économise un déchiffrement au démarrage ; il ne doit
       * pas pouvoir empêcher une conversation ouverte de se remplir.
       */
      final dejaVus = int.tryParse(await coffre.lireBlocsRepris() ?? '') ?? -1;
      if (!force && blocs == dejaVus) return 0;

      final restaure = await restaurer();
      await coffre.noterBlocsRepris(blocs);
      return restaure.messages.length;
    } catch (_) {
      // Réseau coupé, archive fermée : on réessaiera au lancement suivant.
      return 0;
    }
  }

  /// Rouvre l'archive avec le mot de passe du compte.
  ///
  /// 🔴 IL MANQUAIT, ET C'ÉTAIT LA SORTIE LA PLUS ÉVIDENTE. L'écran ne
  /// proposait que les douze mots — qui sont sur un papier, quelque part — et
  /// le trousseau, lié à un appareil qu'on n'a peut-être plus. Le mot de passe,
  /// lui, est dans la tête de la personne, et sa serrure existe déjà.
  ///
  /// ⚠️ REND `false` SUR UN MAUVAIS MOT DE PASSE, sans autre explication :
  /// AES-GCM authentifie, il n'y a pas de cas où la clé serait bonne et
  /// l'ouverture échouerait.
  Future<bool> ouvrirParMotDePasse(String motDePasse, CoffreE2ee coffre) async {
    try {
      final etat = await lireCoffre();
      final mdp = etat.serrures.where((s) => s.type == 'motdepasse');
      if (mdp.isEmpty) return false;

      final cle = ouvrirArchive(motDePasse, mdp.first);
      _maitresse = cle;
      await coffre.rangerMaitresse(cle);
      return true;
    } catch (_) {
      return false;
    }
  }

}
