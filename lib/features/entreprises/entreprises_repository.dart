import '../../core/authed_api.dart';
import '../../core/cache_ecrans.dart';

/// Un type d'entreprise, avec le nombre d'entreprises visibles derrière.
/// Un pays proposé par le filtre de l'annuaire.
///
/// Seuls les pays qui ont au moins une entreprise arrivent ici — c'est le
/// serveur qui le décide, lui seul le sait.
class PaysEntreprise {
  final int idPays;
  final String libelle;

  /// Code ISO (« CM »), pour le drapeau du filtre (23/12/2026). Absent d'un
  /// serveur plus ancien : le filtre affiche alors un globe à la place.
  final String? iso2;

  const PaysEntreprise({required this.idPays, required this.libelle, this.iso2});

  factory PaysEntreprise.fromJson(Map<String, dynamic> j) => PaysEntreprise(
        idPays: (j["idPays"] as num?)?.toInt() ?? 0,
        libelle: j["libelle"] as String? ?? "",
        iso2: j["iso2"] as String?,
      );
}

class TypeEntreprise {
  final int id;
  final String libelle;

  /// ⚠️ COMPTE D'APRÈS FILTRE, pays compris — c'est le serveur qui le calcule.
  /// Zéro veut dire « aucune dans ton pays », pas « aucune du tout » : la
  /// recherche, elle, peut encore en trouver.
  final int nbEntreprises;

  const TypeEntreprise({
    required this.id,
    required this.libelle,
    required this.nbEntreprises,
  });

  factory TypeEntreprise.fromJson(Map<String, dynamic> j) => TypeEntreprise(
        id: (j["idTypeCompany"] as num?)?.toInt() ?? 0,
        libelle: j["libelle"] as String? ?? "",
        nbEntreprises: (j["nbEntreprises"] as num?)?.toInt() ?? 0,
      );
}

/// Une entreprise de l'annuaire.
class Entreprise {
  final int id;
  final String libelle;
  final String? description;
  final String? adresse;

  /// Le pays, `null` quand il n'est pas renseigné en base.
  ///
  /// ⚠️ Une entreprise sans pays n'apparaît QUE dans la recherche : elle ne
  /// peut être rattachée à aucune liste filtrée. Le cas est réel en production.
  final String? pays;
  final String? ville;

  const Entreprise({
    required this.id,
    required this.libelle,
    required this.description,
    required this.adresse,
    required this.pays,
    required this.ville,
  });

  factory Entreprise.fromJson(Map<String, dynamic> j) => Entreprise(
        id: (j["idCompany"] as num?)?.toInt() ?? 0,
        libelle: j["libelle"] as String? ?? "",
        description: _texte(j["description"]),
        adresse: _texte(j["adresse"]),
        pays: _texte((j["pays"] as Map<String, dynamic>?)?["libelle"]),
        ville: _texte((j["ville"] as Map<String, dynamic>?)?["nom"]),
      );

  /// Les colonnes valent `""` aussi souvent que `null` en base — les deux
  /// disent la même chose, et l'écran ne doit afficher ni l'une ni l'autre.
  static String? _texte(Object? v) {
    final s = (v as String?)?.trim() ?? "";
    return s.isEmpty ? null : s;
  }
}

/// Un service, derrière une touche du menu.
class ServiceTouche {
  /// Le chiffre à composer une fois le standard décroché.
  final int touche;

  /// Le nom du service, ou `null` s'il n'est pas renseigné.
  ///
  /// 🔴 L'ÉCRAN AFFICHE ALORS « Sans nom », traduit — jamais un libellé
  /// fabriqué. Le serveur ne renvoie volontairement rien : « Touche 2 »
  /// ressemblerait à un vrai intitulé, et serait du français servi aux neuf
  /// langues.
  final String? nom;

  const ServiceTouche({required this.touche, required this.nom});

  factory ServiceTouche.fromJson(Map<String, dynamic> j) => ServiceTouche(
        touche: (j["touche"] as num?)?.toInt() ?? 0,
        nom: (j["nom"] as String?)?.trim().isEmpty ?? true
            ? null
            : (j["nom"] as String).trim(),
      );
}

/// Un standard : centre d'appel (humain) ou centre vocal.
class CentreEntreprise {
  /// `appel` ou `vocal`.
  final String type;
  final String nom;

  /// 🔴 L'ALANYA ID À COMPOSER. C'est lui qu'on appelle pour tomber sur le
  /// standard, jamais le numéro court de l'entreprise — qui ne distingue pas
  /// les centres entre eux.
  final String alanyaId;

  final List<ServiceTouche> services;

  const CentreEntreprise({
    required this.type,
    required this.nom,
    required this.alanyaId,
    required this.services,
  });

  bool get estVocal => type == "vocal";

  factory CentreEntreprise.fromJson(Map<String, dynamic> j) => CentreEntreprise(
        type: j["type"] as String? ?? "appel",
        nom: j["nom"] as String? ?? "",
        alanyaId: j["alanyaId"] as String? ?? "",
        services: ((j["services"] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(ServiceTouche.fromJson)
            .toList(),
      );
}

/// La fiche d'une entreprise : l'entreprise et ses standards.
class FicheEntreprise {
  final Entreprise entreprise;
  final List<CentreEntreprise> centres;
  const FicheEntreprise({required this.entreprise, required this.centres});
}

/// L'annuaire des entreprises.
///
/// ⚠️ Le contrat vit côté serveur (`src/lib/annuaire-entreprises.ts`). Ce dépôt
/// ne fait que le traduire ; en particulier ce n'est pas lui qui décide quelles
/// entreprises sont visibles — le filtre par pays est appliqué au serveur, qui
/// lit le pays du compte plutôt que de le croire sur parole.
class EntreprisesRepository {
  EntreprisesRepository(this._api);
  final AuthedApi _api;

  /// Les pays qui ont AU MOINS UNE entreprise — ce que propose le filtre.
  ///
  /// 🔴 DEMANDÉ AU SERVEUR, jamais construit depuis la table des pays : sur 67
  /// pays, deux seulement mènent quelque part aujourd'hui. Un menu qui
  /// proposerait les 67 rendrait 65 listes vides.
  Future<List<PaysEntreprise>> paysDisponibles() async {
    final data = await _api.get("/api/entreprises?pays-disponibles=1");
    return ((data["pays"] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(PaysEntreprise.fromJson)
        .toList();
  }

  /// Les types d'entreprise, dans [idPays] — ou dans mon pays si `null`.
  Future<List<TypeEntreprise>> types({int? idPays}) async {
    final data = await _api.get("/api/entreprises${_pays(idPays)}");
    // Gardé PAR PAYS pour la prochaine ouverture : l'onglet l'affiche avant
    // le réseau. « defaut » = le pays du compte, que le serveur choisit.
    await CacheEcrans.ecrire('entreprises.types.${idPays ?? 'defaut'}', data);
    return _types(data);
  }

  /// Les derniers types reçus pour ce pays, sans réseau — `null` si aucun.
  Future<List<TypeEntreprise>?> typesEnCache({int? idPays}) async {
    final data = await CacheEcrans.lire('entreprises.types.${idPays ?? 'defaut'}');
    if (data is! Map<String, dynamic>) return null;
    try {
      return _types(data);
    } catch (_) {
      return null;
    }
  }

  List<TypeEntreprise> _types(Map<String, dynamic> data) {
    return ((data["types"] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(TypeEntreprise.fromJson)
        .toList();
  }

  /// Les entreprises d'un type, dans [idPays] — ou dans mon pays si `null`.
  Future<List<Entreprise>> duType(int idType, {int? idPays}) async {
    final data =
        await _api.get("/api/entreprises?type=$idType${_pays(idPays, suite: true)}");
    await CacheEcrans.ecrire(
        'entreprises.type.$idType.${idPays ?? 'defaut'}', data);
    return _entreprises(data);
  }

  /// Les dernières entreprises reçues pour ce type, sans réseau — `null` si
  /// aucune.
  Future<List<Entreprise>?> duTypeEnCache(int idType, {int? idPays}) async {
    final data = await CacheEcrans.lire(
        'entreprises.type.$idType.${idPays ?? 'defaut'}');
    if (data is! Map<String, dynamic>) return null;
    try {
      return _entreprises(data);
    } catch (_) {
      return null;
    }
  }

  /// Recherche, DANS LE PAYS SÉLECTIONNÉ.
  ///
  /// 🔴 ELLE SUIT LE FILTRE depuis le 31/08/2026 (demande du user). Elle
  /// ignorait le pays auparavant, à sa demande également — ne pas revenir en
  /// arrière sans lui. Une entreprise SANS pays n'est donc plus trouvable du
  /// tout : le user l'a tranché le même jour.
  Future<List<Entreprise>> chercher(String requete, {int? idPays}) async {
    final data = await _api.get(
      "/api/entreprises?q=${Uri.encodeQueryComponent(requete)}"
      "${_pays(idPays, suite: true)}",
    );
    return _entreprises(data);
  }

  /// Le fragment `pays=…`, ou rien. Sans lui, le serveur retombe sur le pays du
  /// compte — c'est ce qui rend l'ancien comportement inchangé.
  String _pays(int? idPays, {bool suite = false}) {
    if (idPays == null) return "";
    return suite ? "&pays=$idPays" : "?pays=$idPays";
  }

  /// La fiche d'une entreprise : ses centres et leurs services.
  Future<FicheEntreprise> fiche(int idEntreprise) async {
    final data = await _api.get("/api/entreprises?entreprise=$idEntreprise");
    return FicheEntreprise(
      entreprise:
          Entreprise.fromJson(data["entreprise"] as Map<String, dynamic>? ?? const {}),
      centres: ((data["centres"] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(CentreEntreprise.fromJson)
          .toList(),
    );
  }

  List<Entreprise> _entreprises(Map<String, dynamic> data) =>
      ((data["entreprises"] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(Entreprise.fromJson)
          .toList();
}
