/// LES SERRURES DE L'ARCHIVE, CÔTÉ MOBILE — ticket 4.14.
///
/// 🔴 JUMEAU DE `STAGE-WEB/src/services/e2ee-serrures.ts`. Le FORMAT doit être
/// identique au chiffre près : une archive créée sur le web doit s'ouvrir sur le
/// téléphone, et l'inverse. Sel de 16 octets, IV de 12, clé maîtresse de 32,
/// AES-GCM, paramètres rangés en JSON avec la serrure.
///
/// ⚠️ CE FORMAT EST IDENTIQUE PAR CONSTRUCTION, PAS ENCORE PAR MESURE. Le banc
/// d'interopérabilité éprouve le protocole Signal et le QR ; il ne fait pas
/// encore passer une archive d'un client à l'autre. C'est la prochaine chose à
/// prouver — et tant qu'elle ne l'est pas, on ne promet rien.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import 'mots_recuperation.dart';

/// D'où vient le secret qui ouvre une serrure.
/// `contacts` (27/11/2026, chantier 2) : un secret tiré au sort, partagé en 2
/// sur 3 entre les contacts de récupération. Personne ne le tape.
///
/// `code` (28/11/2026) : le CODE DE RÉCUPÉRATION DU COMPTE — celui que montre la
/// fin de l'inscription, et qui réinitialise aussi le mot de passe. Un seul
/// code pour tout : décision du user. `recuperation` (les 12 mots) ne se crée
/// plus, mais celles qui existent s'ouvrent toujours.
enum TypeSerrure { trousseau, motdepasse, recuperation, contacts, code }

/// Une serrure, telle qu'elle se range sur le serveur.
class Serrure {
  const Serrure({
    required this.type,
    required this.sel,
    required this.iv,
    required this.cleEnveloppee,
    required this.algo,
    required this.parametres,
    this.appareil = '',
    this.majLe,
  });

  final String type;
  final String sel;
  final String iv;
  final String cleEnveloppee;
  final String algo;
  final String parametres;

  /// ⚠️ VIDE SAUF POUR LE TROUSSEAU. Un mot de passe et une clé de récupération
  /// suivent la PERSONNE ; un trousseau appartient à UN APPAREIL. Le serveur
  /// porte cette règle par une contrainte, et la refuse autrement.
  final String appareil;

  /// Dernière pose, datée par le serveur (27/11/2026). Plus ancienne que le
  /// dernier changement de mot de passe : la serrure « mot de passe » est
  /// périmée. Nulle pour une serrure qu'on vient de fabriquer. Jamais envoyée.
  final DateTime? majLe;

  Map<String, dynamic> enJson() => {
        'type': type,
        'sel': sel,
        'iv': iv,
        'cleEnveloppee': cleEnveloppee,
        'algo': algo,
        'parametres': parametres,
        'appareil': appareil,
      };

  static Serrure depuisJson(Map<String, dynamic> j) => Serrure(
        type: j['type'] as String,
        sel: j['sel'] as String,
        iv: j['iv'] as String,
        cleEnveloppee: j['cleEnveloppee'] as String,
        algo: j['algo'] as String,
        parametres: j['parametres'] as String,
        appareil: (j['appareil'] as String?) ?? '',
        majLe: DateTime.tryParse((j['updatedAt'] as String?) ?? ''),
      );
}

/// Le réglage de dérivation, PAR TYPE DE SECRET.
///
/// 🔴 CE N'EST PAS UNE CONSTANTE UNIQUE, et c'est le point le plus subtil du
/// fichier. L'étirement compense le MANQUE D'ENTROPIE d'un secret :
///
///   · un mot de passe humain vaut peut-être 30 bits → il faut l'étirer, cher ;
///   · un secret de 256 bits tiré au sort ne se devine PAS → l'étirer ne protège
///     de rien et coûte une seconde à celui qui déverrouille son téléphone.
///
/// ⚠️ APPLIQUER LE RÉGLAGE FORT PARTOUT est l'erreur la plus fréquente : on paie
/// une protection inutile, on croit avoir mieux fait, et cela pousse à réduire
/// là où ça compte.
({String algo, Map<String, int> parametres}) reglagePour(TypeSerrure t) {
  switch (t) {
    case TypeSerrure.motdepasse:
    /*
     * ⚠️ LE CODE AUSSI (28/11/2026) : 50 bits seulement (10 caractères parmi
     * 32). Assez contre des essais EN LIGNE, que le serveur plafonne ; pas
     * contre une copie de la base attaquée hors ligne. Il s'étire donc comme
     * un mot de passe.
     */
    case TypeSerrure.code:
      /*
       * ⚠️ ARGON2ID, ET NON PBKDF2, pour le seul secret qui se devine. PBKDF2 se
       * parallélise sur carte graphique ; Argon2id exige de la MÉMOIRE — 64 Mio
       * par essai — ce qu'une carte graphique ne multiplie pas à l'infini. C'est
       * exactement la menace : quelqu'un qui a emporté une copie de la base.
       */
      return (
        algo: 'argon2id',
        parametres: {'memoireKio': 65536, 'passes': 3, 'parallelisme': 1},
      );
    case TypeSerrure.trousseau:
    case TypeSerrure.recuperation:
    case TypeSerrure.contacts:
      // Un secret TIRÉ AU SORT : 256 bits pour le trousseau, 132 pour la clé de
      // récupération (12 mots parmi 2 048). Une itération suffit — étirer ne
      // protège que ce qui se devine.
      //
      // 🐛 CE COMMENTAIRE DISAIT « 256 BITS » POUR LES DEUX, alors que la clé de
      // récupération n’en valait que 60 (12 mots parmi 32). Il justifiait une
      // itération unique par un chiffre qui n’était pas le bon.
      return (algo: 'pbkdf2-sha256', parametres: {'iterations': 1});
  }
}

final _sort = Random.secure();

Uint8List _auHasard(int n) =>
    Uint8List.fromList(List.generate(n, (_) => _sort.nextInt(256)));

/// Dérive la clé qui enveloppe — la KEK.
Uint8List _kek(String secret, Uint8List sel, String algo, Map<String, dynamic> p) {
  final octets = Uint8List.fromList(utf8.encode(secret));

  if (algo == 'argon2id') {
    final g = Argon2BytesGenerator()
      ..init(Argon2Parameters(
        Argon2Parameters.ARGON2_id,
        sel,
        version: Argon2Parameters.ARGON2_VERSION_13,
        iterations: p['passes'] as int,
        memory: p['memoireKio'] as int,
        lanes: p['parallelisme'] as int,
        // ⚠️ 32 OCTETS, comme la clé maîtresse et comme le web. Une longueur
        // différente donnerait une KEK incompatible, sans erreur explicite.
        desiredKeyLength: 32,
      ));
    return g.process(octets);
  }

  final d = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
    ..init(Pbkdf2Parameters(sel, p['iterations'] as int, 32));
  return d.process(octets);
}

/// Enveloppe la clé maîtresse, ou la désenveloppe.
///
/// ⚠️ PAS DE HACHÉ DE VÉRIFICATION rangé à côté. AES-GCM authentifie : un mauvais
/// secret fait échouer le déchiffrement, et c'est LE contrôle. En ranger un
/// offrirait une cible à casser hors ligne, sans même toucher à l'archive.
Uint8List _gcm(Uint8List cle, Uint8List iv, Uint8List entree, bool chiffrer) {
  final c = GCMBlockCipher(AESEngine())
    ..init(chiffrer, AEADParameters(KeyParameter(cle), 128, iv, Uint8List(0)));
  return c.process(entree);
}

/// Crée une archive : une clé maîtresse neuve, et une serrure par secret.
///
/// 🔴 LA CLÉ QUI CHIFFRE L'ARCHIVE EST TIRÉE AU SORT, jamais dérivée d'un
/// secret. C'est ce qui permet de l'envelopper autant de fois qu'on veut — et
/// de changer de mot de passe en ré-enveloppant 32 octets au lieu de rechiffrer
/// toute l'archive.
({Uint8List maitresse, List<Serrure> serrures}) creerArchive(
  Map<TypeSerrure, String> secrets, {
  String appareil = '',
}) {
  final maitresse = _auHasard(32);
  final serrures = <Serrure>[];

  secrets.forEach((type, secret) {
    serrures.add(poserSerrure(maitresse, type, secret, appareil: appareil));
  });

  return (maitresse: maitresse, serrures: serrures);
}

/// Pose une serrure sur une clé maîtresse déjà connue.
Serrure poserSerrure(
  Uint8List maitresse,
  TypeSerrure type,
  String secret, {
  String appareil = '',
}) {
  final r = reglagePour(type);
  final sel = _auHasard(16);
  final iv = _auHasard(12);
  final kek = _kek(secret, sel, r.algo, r.parametres);

  return Serrure(
    type: type.name,
    sel: base64.encode(sel),
    iv: base64.encode(iv),
    cleEnveloppee: base64.encode(_gcm(kek, iv, maitresse, true)),
    algo: r.algo,
    parametres: jsonEncode(r.parametres),
    appareil: type == TypeSerrure.trousseau ? appareil : '',
  );
}

/// Ouvre l'archive avec un secret.
///
/// ⚠️ LÈVE SI LE SECRET EST MAUVAIS, et c'est AES-GCM qui le dit. Il n'y a pas
/// de cas où la clé serait bonne et le déchiffrement échouerait : chercher une
/// autre cause fait perdre du temps.
/// Les réglages servis par le serveur — mais seulement s'ils sont les nôtres.
///
/// 🔴 LE CLIENT OBÉISSAIT AU SERVEUR SUR LA DÉRIVATION. `algo` et `parametres`
/// sont écrits par nous à la pose, puis RELUS TELS QUELS à l'ouverture : une
/// base modifiée pouvait donc choisir la fonction que le téléphone allait
/// exécuter.
///
/// ⚠️ CE N'EST PAS UNE DIVULGATION DE CLÉ, et il faut le dire honnêtement : le
/// paquet reste chiffré sous la vraie KEK. Ce qu'on évite, c'est le déni de
/// service — `memoireKio: 4000000` réclame quatre gigaoctets à un téléphone,
/// qui tombe — et le déclassement le jour où un algorithme plus faible sera
/// accepté pour lire d'anciennes serrures.
///
/// 🔴 ON NE FAIT JAMAIS TOURNER UNE DÉRIVATION DONT UN TIERS CHOISIT LES
/// PARAMÈTRES. La règle vaut même sans attaque visible.
///
/// ⚠️ ON COMPARE À `reglagePour`, déjà la vérité à la pose : une seconde liste
/// divergerait. Même contrôle, mêmes mots que sur le web.
Map<String, dynamic> _reglagesSurs(Serrure s) {
  /*
   * ⚠️ UN TYPE INCONNU EST REFUSÉ, PAS DEVINÉ. `Serrure.type` est une chaîne
   * venue du serveur : s'il en invente une, on ne sait pas quels réglages
   * appliquer, et « au plus proche » serait exactement le déclassement qu'on
   * cherche à empêcher.
   */
  final type = TypeSerrure.values.where((t) => t.name == s.type).firstOrNull;
  if (type == null) {
    throw StateError('Serrure refusée : type inconnu « ${s.type} ».');
  }
  final attendu = reglagePour(type);
  if (s.algo != attendu.algo) {
    throw StateError(
      'Serrure refusée : le serveur annonce « ${s.algo} » là où cette serrure '
      "s'écrit en « ${attendu.algo} ».",
    );
  }
  final recu = jsonDecode(s.parametres);
  if (recu is! Map ||
      recu.length != attendu.parametres.length ||
      attendu.parametres.entries.any((e) => recu[e.key] != e.value)) {
    throw StateError(
      'Serrure refusée : les paramètres de dérivation ne sont pas ceux '
      'attendus pour ce type de serrure.',
    );
  }
  return Map<String, dynamic>.from(attendu.parametres);
}

Uint8List ouvrirArchive(String secret, Serrure s) {
  final kek = _kek(
    secret,
    Uint8List.fromList(base64.decode(s.sel)),
    s.algo,
    _reglagesSurs(s),
  );
  return _gcm(
    kek,
    Uint8List.fromList(base64.decode(s.iv)),
    Uint8List.fromList(base64.decode(s.cleEnveloppee)),
    false,
  );
}

/* ══════════════ LA CLÉ DE RÉCUPÉRATION ══════════════ */

/// Tire une clé de récupération : 12 mots parmi 2 048, soit 132 bits.
///
/// 🐛 ELLE N’EN VALAIT QUE 60 : 12 mots parmi une liste de 32. Ce secret n’est
/// PAS étiré (PBKDF2, une itération — voir `reglagePour`), sa force est donc sa
/// seule protection. 2^60 essais d’un HMAC, c’est à la portée d’une ferme de
/// cartes graphiques louée pour quelques jours — et la serrure « récupération »
/// est justement celle qui devait tenir face à un serveur compromis.
///
/// ⚠️ L’ANCIEN RAISONNEMENT SE TROMPAIT DE LEVIER. Il disait : « 128 bits,
/// ce serait vingt-quatre mots à recopier ». C’est vrai avec 32 mots (5 bits
/// chacun) ; avec 2 048 mots, chacun en porte 11. La longueur de la LISTE fait
/// l’entropie, pas le nombre de mots.
///
/// ⚠️ LES CLÉS DÉJÀ DISTRIBUÉES S’OUVRENT TOUJOURS : une serrure dérive sa clé
/// du TEXTE saisi, jamais d’une position dans la liste.
///
/// ⚠️ `nextInt(2048)` : Random.secure tire sans biais sur une puissance de deux.
String tirerCleRecuperation() => List.generate(
        12, (_) => motsRecuperation[_sort.nextInt(motsRecuperation.length)])
    .join(' ');

/// Nettoie une saisie recopiée à la main.
///
/// ⚠️ MAJUSCULES, ESPACES EN TROP, RETOUR À LA LIGNE : c’est ainsi qu’elle
/// arrivera vraiment. Refuser pour cela ferait perdre l’archive pour une raison
/// qui n’a rien à voir avec la sécurité.
///
/// ⚠️ ET LES ACCENTS SONT RETIRÉS : la liste n’en contient aucun, mais la liste
/// BIP39 d’où elle vient en porte (« abîme », « élève »). Qui la connaît, ou
/// dont le clavier corrige, taperait un mot accentué que la serrure refuserait.
String normaliserCleRecuperation(String saisie) => _sansAccents(
        saisie.trim().toLowerCase())
    .split(RegExp(r'\s+'))
    .join(' ');

/// Remet un code de récupération du compte dans sa forme canonique — la même
/// que le serveur (`normaliserIdRecuperation`) et le web : majuscules, sans
/// espaces ni tirets, I et L lus 1, O lu 0 (28/11/2026).
///
/// ⚠️ LA SERRURE SE DÉRIVE DE CETTE FORME, JAMAIS DE LA SAISIE : « v9rr4-zfjgm »
/// et « V9RR4 ZFJGM » ouvrent la même porte.
String normaliserCodeRecuperation(String saisie) => saisie
    .toUpperCase()
    .replaceAll(RegExp(r'[^0-9A-Z]'), '')
    .replaceAll(RegExp(r'[IL]'), '1')
    .replaceAll('O', '0');

String _sansAccents(String s) {
  const avec = 'àâäáãéèêëíìîïóòôöõúùûüçñÿ';
  const sans = 'aaaaaeeeeiiiiooooouuuucny';
  final b = StringBuffer();
  for (final c in s.split('')) {
    final i = avec.indexOf(c);
    b.write(i < 0 ? c : sans[i]);
  }
  return b.toString();
}

/* ══════════════ LE CONTENU DE L'ARCHIVE ══════════════ */

/// Un IV neuf, à chaque bloc.
///
/// 🔴 JAMAIS RÉUTILISÉ. Deux blocs chiffrés avec le même IV et la même clé
/// laissent AES-GCM s'effondrer : leur différence révèle la différence des
/// clairs. C'est la faute la plus classique de ce mode, et la plus grave.
Uint8List ivNeuf() => _auHasard(12);

/// Chiffre un bloc d'archive avec la clé maîtresse.
Uint8List chiffrerAvec(Uint8List maitresse, Uint8List iv, Uint8List clair) =>
    _gcm(maitresse, iv, clair, true);

/// Déchiffre un bloc d'archive.
///
/// ⚠️ LÈVE SI LE BLOC A ÉTÉ TOUCHÉ : AES-GCM authentifie. L'appelant compte le
/// bloc comme illisible plutôt que de rendre des octets douteux.
Uint8List dechiffrerAvec(Uint8List maitresse, Uint8List iv, Uint8List chiffre) =>
    _gcm(maitresse, iv, chiffre, false);
