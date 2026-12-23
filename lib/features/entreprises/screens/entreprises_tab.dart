import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../l10n/app_localizations.dart';
import '../../../theme/alanya_theme.dart';
import '../../../widgets/chargement.dart';
import '../../../widgets/drapeau_pays.dart';
import '../../auth/auth_controller.dart';
import '../entreprises_repository.dart';
import 'fiche_entreprise_screen.dart';
import '../../../widgets/marge_barre_nav.dart';

/// Onglet **Entreprises** : l'annuaire des standards qu'on peut appeler.
///
/// Deux niveaux, plus un raccourci :
///   1. les types d'entreprise ;
///   2. les entreprises de ce type ;
///   +  une RECHERCHE.
///
/// 🔴 UN FILTRE PAR PAYS COMMANDE TOUT L'ÉCRAN depuis le 31/08/2026 (demande du
/// user). L'annuaire ne montrait auparavant que le pays du compte, sans moyen
/// d'en changer. Le filtre part sur ce même pays — le comportement d'avant
/// devient donc son cas par défaut — et l'on peut désormais regarder ailleurs.
///
/// 🔴 LA RECHERCHE SUIT LE FILTRE, elle aussi (même demande, formulée juste
/// après : « je pense que c'est mieux si la recherche est alignée sur le
/// filtrage »). Elle ignorait le pays jusque-là, à la demande du user
/// également : **ne pas revenir en arrière sans lui**.
///
/// 🔴 UNE ENTREPRISE SANS PAYS NE S'AFFICHE NULLE PART — tranché par le user,
/// en connaissance de cause : la recherche était son dernier chemin d'accès, et
/// la production compte 1 entreprise sans pays sur 2 (mesuré le 31/08/2026).
/// Elle n'est pas perdue, elle est invisible tant que son pays n'est pas
/// renseigné. Ne pas « réparer » ça en la réintroduisant : le remède est de
/// renseigner le pays de l'entreprise.
///
/// Le menu ne propose QUE des pays qui ont au moins une entreprise : c'est le
/// serveur qui le dit, lui seul le sait.
///
/// ⚠️ Aucun emoji ni sticker — règle du projet.
class EntreprisesTab extends StatefulWidget {
  const EntreprisesTab({super.key});

  @override
  State<EntreprisesTab> createState() => _EntreprisesTabState();
}

class _EntreprisesTabState extends State<EntreprisesTab> {
  final _rechercheCtrl = TextEditingController();
  Timer? _debounce;

  List<TypeEntreprise>? _types;
  bool _erreur = false;

  /// Le type ouvert, ou `null` quand on est sur la liste des types.
  TypeEntreprise? _typeOuvert;
  List<Entreprise>? _entreprises;

  /// Résultats de la recherche serveur. `null` = on n'est pas en recherche.
  List<Entreprise>? _resultats;
  bool _recherche = false;

  /// Les pays proposés par le filtre — ceux qui ont au moins une entreprise.
  List<PaysEntreprise> _pays = const [];

  /// Le pays sélectionné, ou `null` tant qu'on n'a rien choisi.
  ///
  /// 🔴 `null` NE VEUT PAS DIRE « TOUS LES PAYS » : il veut dire « le serveur
  /// décide », et le serveur retombe alors sur le pays du compte. C'est ce qui
  /// donne au filtre sa valeur par défaut sans que le client ait à connaître le
  /// pays de l'utilisateur ni à l'annoncer.
  int? _paysChoisi;

  @override
  void initState() {
    super.initState();
    _charger();
    _chargerPays();
  }

  /// Charge la liste du filtre, et y repère le pays de l'utilisateur.
  ///
  /// ⚠️ ÉCHEC SILENCIEUX : sans la liste, le filtre ne s'affiche pas et
  /// l'annuaire se comporte comme avant. Une erreur en travers de l'écran pour
  /// un menu qui n'est pas la fonction principale serait disproportionnée.
  Future<void> _chargerPays() async {
    try {
      final liste = await context.read<EntreprisesRepository>().paysDisponibles();
      if (!mounted) return;
      final mien = context.read<AuthController>().user?.idPays;
      setState(() {
        _pays = liste;
        // Le pays du compte devient la sélection affichée — mais seulement
        // s'il est dans la liste : le montrer alors qu'il n'a aucune entreprise
        // afficherait un menu pointant sur une liste vide.
        if (_paysChoisi == null &&
            mien != null &&
            liste.any((p) => p.idPays == mien)) {
          _paysChoisi = mien;
        }
      });
    } catch (_) {
      // Filtre indisponible : l'annuaire reste utilisable tel quel.
    }
  }

  /// Rejoue ce qui est à l'écran avec le pays courant.
  ///
  /// Les trois vues en dépendent : les types, les entreprises d'un type ouvert,
  /// et la recherche en cours. N'en rafraîchir qu'une laisserait les autres
  /// afficher le pays précédent sans que rien ne le dise.
  /*
   * ⚠️ UN SEUL NUMÉRO POUR TOUTE LA SÉQUENCE, et c'est une correction.
   *
   * 🐛 Chaque étape prenait le SIEN. Changer de pays pendant qu'une application
   * était en cours donnait alors : la première séquence invalidait la seconde en
   * incrémentant au milieu, et la vue finissait sur le pays ABANDONNÉ. Les trois
   * étapes forment une seule intention — elles doivent partager un seul numéro.
   *
   * On revérifie ENTRE les étapes : une séquence périmée doit s'arrêter là où
   * elle en est, pas finir de poser un pays que personne ne regarde plus.
   */
  Future<void> _appliquePays(int? idPays) async {
    final mien = ++_demande;
    setState(() {
      _paysChoisi = idPays;
      _types = null;
      _entreprises = null;
    });
    await _charger(jeton: mien);
    if (!mounted || _demande != mien) return;
    final ouvert = _typeOuvert;
    if (ouvert != null) await _ouvrirType(ouvert, jeton: mien);
    if (!mounted || _demande != mien) return;
    final q = _rechercheCtrl.text.trim();
    if (q.isNotEmpty) await _chercher(q, jeton: mien);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _rechercheCtrl.dispose();
    super.dispose();
  }

  /*
   * 🔴 CHAQUE DEMANDE PREND UN NUMÉRO ; SEULE LA DERNIÈRE A LE DROIT D'ÉCRIRE.
   *
   * 🐛 `_chercher` se protégeait déjà, en comparant le texte courant à celui
   * qu'il avait envoyé. Ces deux chemins-ci ne se protégeaient pas : toucher le
   * type A puis le type B lance deux requêtes, et si celle de A revient après
   * celle de B, l'écran affiche les entreprises de A sous l'en-tête de B. Rien
   * ne le signale — les deux réponses sont valides, seul leur ordre est faux.
   *
   * ⚠️ MOINS PROBABLE QUE POUR LA RECHERCHE, PAS IMPOSSIBLE. La recherche part à
   * chaque frappe ; ceci part à chaque toucher. Sur un réseau lent, deux
   * touchers rapprochés suffisent.
   *
   * ⚠️ `mounted` NE SUFFIT PAS. Il dit que l'écran vit encore, pas que la réponse
   * est celle qu'on attend.
   */
  int _demande = 0;

  /// [jeton] est fourni quand l'appel fait partie d'une séquence plus large —
  /// voir `_appliquePays`. Sans lui, l'appel est une intention à lui seul.
  /// Vrai pendant que la version du serveur arrive : la fine barre en haut.
  bool _miseAJour = false;

  Future<void> _charger({int? jeton}) async {
    final mien = jeton ?? ++_demande;
    final repo = context.read<EntreprisesRepository>();
    final pays = _paysChoisi;
    setState(() => _erreur = false);
    // La copie du téléphone pour CE pays, seulement si rien n'est affiché.
    if (_types == null) {
      final copie = await repo.typesEnCache(idPays: pays);
      if (copie != null && mounted && _demande == mien && _types == null) {
        setState(() => _types = copie);
      }
    }
    if (mounted) setState(() => _miseAJour = true);
    try {
      final liste = await repo.types(idPays: pays);
      if (!mounted || _demande != mien) return;
      setState(() => _types = liste);
    } catch (_) {
      // Hors ligne avec une copie : on la garde, sans message d'erreur.
      if (mounted && _demande == mien) setState(() => _erreur = _types == null);
    } finally {
      if (mounted && _demande == mien) setState(() => _miseAJour = false);
    }
  }

  Future<void> _ouvrirType(TypeEntreprise t, {int? jeton}) async {
    final mien = jeton ?? ++_demande;
    setState(() {
      _typeOuvert = t;
      _entreprises = null;
    });
    final repo = context.read<EntreprisesRepository>();
    final pays = _paysChoisi;
    final copie = await repo.duTypeEnCache(t.id, idPays: pays);
    if (copie != null && mounted && _demande == mien && _entreprises == null) {
      setState(() => _entreprises = copie);
    }
    if (mounted && _demande == mien) setState(() => _miseAJour = true);
    try {
      final liste = await repo.duType(t.id, idPays: pays);
      if (!mounted || _demande != mien) return;
      setState(() => _entreprises = liste);
    } catch (_) {
      if (mounted && _demande == mien) {
        setState(() => _entreprises ??= const []);
      }
    } finally {
      if (mounted && _demande == mien) setState(() => _miseAJour = false);
    }
  }

  /// La recherche part APRÈS une pause de frappe.
  ///
  /// ⚠️ Sans ce délai, chaque caractère déclenche une requête : huit lettres
  /// tapées normalement lancent huit appels dont sept sont périmés à leur
  /// arrivée — et rien ne garantit qu'ils reviennent dans l'ordre.
  void _surSaisie(String valeur) {
    _debounce?.cancel();
    final q = valeur.trim();
    if (q.isEmpty) {
      setState(() {
        _resultats = null;
        _recherche = false;
      });
      return;
    }
    setState(() => _recherche = true);
    _debounce = Timer(const Duration(milliseconds: 350), () => _chercher(q));
  }

  Future<void> _chercher(String q, {int? jeton}) async {
    final mien = jeton ?? ++_demande;
    try {
      final trouves = await context.read<EntreprisesRepository>().chercher(q, idPays: _paysChoisi);
      if (!mounted || _demande != mien) return;
      // La saisie a pu changer pendant l'aller-retour : on ne pose le résultat
      // que s'il correspond ENCORE à ce qui est écrit.
      //
      // ⚠️ DEUX CONTRÔLES, ET LES DEUX SERVENT. Le texte écarte une frappe
      // dépassée ; le numéro écarte un CHANGEMENT DE PAYS survenu pendant
      // l'aller-retour, que le texte ne voit pas — il n'a pas bougé.
      if (_rechercheCtrl.text.trim() != q) return;
      setState(() {
        _resultats = trouves;
        _recherche = false;
      });
    } catch (_) {
      if (mounted) setState(() => _recherche = false);
    }
  }

  /// LE FILTRE PAR PAYS, à droite de la barre de recherche.
  ///
  /// Un bouton et non un menu déroulant étalé : la liste peut compter des
  /// dizaines de pays, et un `DropdownButton` de cette taille écraserait la
  /// barre de recherche à côté de laquelle il vit.
  ///
  /// ⚠️ RIEN NE S'AFFICHE TANT QUE LA LISTE EST VIDE — serveur plus ancien qui
  /// ne connaît pas la route, ou aucune entreprise nulle part. Un filtre qui
  /// n'offre aucun choix n'est pas un filtre, c'est une impasse.
  Widget _filtrePays() {
    if (_pays.isEmpty) return const SizedBox.shrink();
    final choisi = _pays.where((p) => p.idPays == _paysChoisi).firstOrNull;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: PopupMenuButton<int>(
        tooltip: tr(context, 'filter_by_country'),
        onSelected: _appliquePays,
        itemBuilder: (_) => [
          for (final p in _pays)
            PopupMenuItem<int>(
              value: p.idPays,
              child: Row(children: [
                Icon(
                  p.idPays == _paysChoisi
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 18,
                  color: accentOf(context),
                ),
                const SizedBox(width: 10),
                // Le drapeau devant le nom du pays (23/12/2026).
                DrapeauPays(p.iso2, largeur: 22),
                const SizedBox(width: 8),
                Flexible(child: Text(p.libelle, overflow: TextOverflow.ellipsis)),
              ]),
            ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(
            border: Border.all(color: mutedOf(context, Colors.black26)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            // Le drapeau du pays retenu ; le globe tant qu'aucun ne l'est.
            choisi == null
                ? Icon(Icons.public, size: 18, color: accentOf(context))
                : DrapeauPays(choisi.iso2, largeur: 20),
            const SizedBox(width: 6),
            // Le nom du pays, borné : « République démocratique du Congo » ne
            // doit pas repousser la barre de recherche hors de l'écran.
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 90),
              child: Text(
                choisi?.libelle ?? tr(context, 'country'),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: const TextStyle(fontSize: 13),
              ),
            ),
            const Icon(Icons.arrow_drop_down, size: 18),
          ]),
        ),
      ),
    );
  }

  void _ouvrirFiche(Entreprise e) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            FicheEntrepriseScreen(idEntreprise: e.id, titre: e.libelle),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final muted = mutedOf(context, Colors.black54);
    final enRecherche = _resultats != null || _recherche;

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _rechercheCtrl,
                  onChanged: _surSaisie,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: tr(context, 'company_search_hint'),
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    suffixIcon: _rechercheCtrl.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _rechercheCtrl.clear();
                              _surSaisie("");
                            },
                          ),
                  ),
                ),
              ),
              _filtrePays(),
            ]),
          ),

          // Fil d'Ariane du second niveau. Masqué en recherche : celle-ci
          // traverse les types, on n'est plus « dans » l'un d'eux.
          if (_typeOuvert != null && !enRecherche)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() {
                  _typeOuvert = null;
                  _entreprises = null;
                }),
                icon: const Icon(Icons.arrow_back, size: 18),
                label: Text(_typeOuvert!.libelle),
              ),
            ),

          BarreMiseAJour(visible: _miseAJour && !enRecherche),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _charger,
              child: enRecherche
                  ? _vueEntreprises(
                      _recherche ? null : _resultats,
                      tr(context, 'company_no_match'),
                      muted,
                    )
                  : _typeOuvert != null
                      ? _vueEntreprises(
                          _entreprises,
                          tr(context, 'company_none_here'),
                          muted,
                        )
                      : _vueTypes(muted),
            ),
          ),
        ],
      ),
    );
  }

  // ── Les types ───────────────────────────────────────────────────────────
  Widget _vueTypes(Color muted) {
    if (_erreur) return _message(tr(context, 'server_unreachable'), muted, true);
    final types = _types;
    // Rien encore sur ce téléphone : un squelette, pas une roue.
    if (types == null) return const SqueletteListe(lignes: 6);
    if (types.isEmpty) return _message(tr(context, 'company_no_type'), muted, false);

    return ListView.builder(
      // Le dernier type reste au-dessus de la barre du bas (21/11/2026).
      padding: EdgeInsets.only(top: 6, bottom: 6 + margeBasseBarre(context)),
      itemCount: types.length,
      itemBuilder: (_, i) {
        final t = types[i];
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: accentOf(context).withValues(alpha: 0.15),
              child: Icon(Icons.domain_outlined, color: accentOf(context)),
            ),
            title: Text(t.libelle,
                style: const TextStyle(fontWeight: FontWeight.w600)),
            /*
             * L'effectif est ANNONCÉ, y compris à zéro — le serveur le calcule
             * APRÈS le filtre par pays. Zéro ne veut pas dire « ce type n'existe
             * pas » mais « aucune dans ton pays », et le sous-titre le dit :
             * l'utilisateur sait alors que la recherche peut encore trouver.
             */
            subtitle: Text(
              t.nbEntreprises == 0
                  ? tr(context, 'company_count_none')
                  : (t.nbEntreprises == 1
                      ? tr(context, 'company_count_one')
                      : tr(context, 'company_count_many')
                          .replaceFirst('{n}', '${t.nbEntreprises}')),
              style: TextStyle(color: muted, fontSize: 13),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _ouvrirType(t),
          ),
        );
      },
    );
  }

  // ── Les entreprises ─────────────────────────────────────────────────────
  Widget _vueEntreprises(List<Entreprise>? liste, String messageVide, Color muted) {
    if (liste == null) return const SqueletteListe(lignes: 6);
    if (liste.isEmpty) return _message(messageVide, muted, false);

    return ListView.builder(
      padding: EdgeInsets.only(top: 6, bottom: 6 + margeBasseBarre(context)),
      itemCount: liste.length,
      itemBuilder: (_, i) {
        final e = liste[i];
        // En recherche, le pays est montré : il n'est plus garanti d'être le
        // sien, et c'est précisément ce que la recherche permet de trouver.
        final sousTitre = [e.ville, e.pays].whereType<String>().join(", ");
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: accentOf(context).withValues(alpha: 0.15),
              child: Icon(Icons.business_outlined, color: accentOf(context)),
            ),
            title: Text(e.libelle,
                style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: sousTitre.isEmpty
                ? null
                : Text(sousTitre,
                    style: TextStyle(color: muted, fontSize: 13),
                    overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _ouvrirFiche(e),
          ),
        );
      },
    );
  }

  Widget _message(String texte, Color muted, bool avecReessai) {
    // `ListView` et non `Center` : le message doit rester tirable pour
    // rafraîchir, sinon un écran d'erreur devient un cul-de-sac.
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        const SizedBox(height: 80),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(texte,
              textAlign: TextAlign.center, style: TextStyle(color: muted)),
        ),
        if (avecReessai) ...[
          const SizedBox(height: 16),
          Center(
            child: TextButton(
                onPressed: _charger, child: Text(tr(context, 'retry'))),
          ),
        ],
      ],
    );
  }
}
