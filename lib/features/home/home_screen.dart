import '../../core/crash_journal.dart';
import '../parametres/code_recuperation_unique.dart';
import '../parametres/veille_sauvegarde.dart';
import '../chat/preparations_envoi.dart';
import '../media/media_repository.dart';
import 'dart:async';
import '../../l10n/app_localizations.dart';

import 'package:flutter/material.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/alanya_id_formatter.dart';
import '../../core/prechargement_ecrans.dart';
import '../../core/codes_connexion_web.dart';
import '../../core/whatsapp_text.dart';

import '../../core/connectivity_service.dart';
import '../../widgets/offline_banner.dart';
import '../../core/conversation_cache.dart';
import '../../core/message_cache.dart';
import '../../core/messages_systeme.dart';
import '../../core/geo_service.dart';
import '../geo/bandeau_suivi_direct.dart';
import '../geo/screens/geo_disclosure_screen.dart';
import '../../core/push_service.dart';
import '../../core/notification_settings.dart';
import '../../core/realtime_client.dart';
import '../../core/noms_donnes.dart';
import '../chat/widgets/activity_indicator.dart' show TypingDots;
import '../../core/authed_api.dart';
import '../../widgets/back_app_bar.dart';
import '../../widgets/chargement.dart';
import '../annuaire/annuaire_tab.dart';
import '../entreprises/screens/entreprises_tab.dart';
import '../../core/sonneries_listes.dart';
import '../../core/call_cache.dart';
import '../../core/call_status.dart';
import '../../core/missed_calls.dart';
import '../../models/call_record.dart';
import '../../models/ai_message.dart';
import '../../models/auth_user.dart';
import '../../core/texte_recherche.dart';
import '../../models/contact_list.dart';
import 'filtre_conversations.dart';
import '../../models/conversation.dart';
import '../../models/status.dart';
import '../../theme/alanya_theme.dart';
import '../../core/theme_controller.dart';
import '../../widgets/alanya_wordmark.dart';
import '../../widgets/alanya_nav_bar.dart';
import '../../widgets/badge_compte.dart';
import '../../widgets/avatar_circle.dart';
import '../../widgets/motif_background.dart';
import '../../widgets/multi_select_mixin.dart';
import '../account/screens/profile_screen.dart';
import '../settings/screens/repondeur_screen.dart';
import '../settings/screens/settings_screen.dart';
import '../settings/screens/devices_screen.dart';
import '../ai/ai_repository.dart';
import '../auth/auth_controller.dart';
import '../settings/deconnexion.dart';
import '../chat/chat_repository.dart';
import '../../services/e2ee/e2ee_fournisseur.dart';
import '../parametres/screens/sauvegarde_chiffree_screen.dart';
import '../../services/e2ee/e2ee_groupe_eclairage.dart';
import '../chat/screens/chat_screen.dart';
import '../calls/screens/dialer_screen.dart';
import '../contacts/teintes_listes.dart';
import '../../core/sonneries_livrees.dart';
import '../contacts/screens/contact_lists_screen.dart';
import '../chat/screens/new_group_screen.dart';
import '../signalement/signalement_sheet.dart';
import '../contacts/screens/contacts_screen.dart';
import '../contacts/fiche_lien_recu.dart';
import '../../core/liens_entrants.dart';
import '../../core/partage_entrant.dart';
import '../chat/partage_vers_alanya.dart';
import '../calls/call_controller.dart';
import '../calls/ouvrir_appel_en_cours.dart';
import '../calls/calls_repository.dart';
import '../calls/fiabilite_appels.dart';
import '../calls/screens/calls_screen.dart';
import '../calls/screens/abandoned_clients_screen.dart';
import '../meetings/meeting_controller.dart';
import '../meetings/screens/meetings_screen.dart';
import '../status/horodatage_statut.dart';
import '../status/statuts_persistes.dart';
import '../status/publication_statuts.dart';
import '../status/screens/audience_statuts_screen.dart';
import '../status/screens/create_status_screen.dart';
import '../status/screens/status_viewer_screen.dart';
import '../status/status_repository.dart';
import '../status/widgets/anneau_statuts.dart';
import '../status/ouvrir_statut.dart';
import '../chat/widgets/feuille_sourdine.dart';
import '../../models/groupe_reglages.dart';
import '../account/screens/avatar_viewer_screen.dart';
import '../status/statuts_en_direct.dart';
// L'aperçu d'une ligne d'un message, commun aux quatre écrans qui en affichent
// un — voir `apercuMessage`.
import '../../models/message_payload.dart';
import '../../widgets/marge_barre_nav.dart';
import '../demarrage/demarrage_application.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  /// Index d'onglet DEMANDÉ depuis un autre écran (24/10/2026) : le bouton
  /// « Statuts » d'un message officiel referme la conversation et pose ici
  /// l'onglet voulu ; l'accueil s'y rend et remet la demande à `null`.
  static final ValueNotifier<int?> ongletDemande = ValueNotifier<int?>(null);

  /// L'onglet des statuts, dans la liste des onglets ci-dessous.
  static const int ongletStatuts = 1;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;

  /// Vitesse à partir de laquelle un balayage change d'onglet, en pixels par
  /// seconde. En dessous, c'est une hésitation : on ne bouge pas.
  static const double _vitesseBalayage = 220;

  /// Va à l'onglet [i]. Passe par ici et non par `setState` direct : la
  /// pastille des appels manqués doit tomber quel que soit le geste — appui
  /// sur la barre du bas comme balayage.
  void _ongletDemande() {
    final i = HomeScreen.ongletDemande.value;
    if (i == null || !mounted) return;
    HomeScreen.ongletDemande.value = null;
    _allerOnglet(i);
  }

  void _allerOnglet(int i) {
    if (i == _tab) return;
    setState(() => _tab = i);
    // Ouvrir l'onglet Appels vaut consultation : la pastille tombe.
    if (i == 2) MissedCalls.instance.marquerVus();
  }

  /// Un balayage horizontal fait glisser d'un onglet, façon WhatsApp.
  ///
  /// ⚠️ LE SENS EST CELUI DU CONTENU, PAS DU DOIGT : glisser vers la GAUCHE
  /// tire l'onglet SUIVANT vers soi — de Chats vers Status. C'est l'inverse du
  /// signe de la vélocité, d'où la comparaison qui suit.
  ///
  /// Les extrémités ne bouclent pas : depuis le premier onglet, un balayage
  /// vers la droite ne fait rien. Boucler ferait atterrir sur l'onglet le plus
  /// éloigné en croyant reculer d'un cran.
  void _balayerOnglet(DragEndDetails d, int nombreOnglets) {
    final v = d.primaryVelocity ?? 0;
    if (v.abs() < _vitesseBalayage) return;
    final cible = v < 0 ? _tab + 1 : _tab - 1;
    if (cible < 0 || cible >= nombreOnglets) return;
    _allerOnglet(cible);
  }
  int _appelsManques = 0;
  // Décide seulement l'AFFICHAGE du menu « Clients abandonnés » — un
  // non-agent ne doit rien voir (demande user 15/08/2026), pas même un
  // message « réservé ». La protection réelle reste côté serveur (403 sur
  // /api/queue/history) : ce champ n'en est qu'un reflet, jamais la garde.
  bool _isAgent = false;

  void _onManquesChanges() {
    if (!mounted) return;
    setState(() => _appelsManques = MissedCalls.instance.count);
  }

  /*
   * 🔴 LA SAUVEGARDE CHIFFRÉE FERMÉE SUR CET APPAREIL SE DIT (14/11/2026).
   *
   * 🐛 Test du user dans « Test E2EE » : Chiwen, ajouté au groupe, ne pouvait
   * ni lire ni écrire. Il n'avait pas de clé de compte, parce que la clé
   * maîtresse manquait sur son téléphone : sa sauvegarde existait (mot de
   * passe posé le 16/10), mais n'avait jamais été ouverte ici. Rien ne le lui
   * disait ; seul un détour par les paramètres l'ouvrait. Un coffre réparé ou
   * un téléphone neuf se retrouvent dans le même cas.
   *
   * ⚠️ UNE FOIS PAR LANCEMENT, et jamais quand la sauvegarde a été refusée ou
   * n'existe pas : on ne pousse personne à en créer une ici.
   */
  static bool _sauvegardeProposee = false;

  Future<void> _proposerOuvertureSauvegarde() async {
    if (_sauvegardeProposee) return;
    // La pile démarre en fond : on lui laisse le temps de relire sa clé.
    await Future<void>.delayed(const Duration(seconds: 5));
    if (!mounted) return;
    final pile = context.e2ee;
    if (pile == null || pile.sauvegarde.estOuverte) return;
    if (await pile.coffre.lireMaitresse() != null) return;
    final etat = await pile.sauvegarde.lireCoffre();
    if (etat.refusee || etat.serrures.isEmpty || !mounted) return;
    _sauvegardeProposee = true;
    final ouvrir = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.lock_outline),
        title: Text(tr(ctx, 'svg_fermee_titre')),
        content: Text(tr(ctx, 'svg_fermee_texte')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr(ctx, 'svg_fermee_plus_tard')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr(ctx, 'svg_fermee_ouvrir')),
          ),
        ],
      ),
    );
    if (ouvrir != true || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SauvegardeChiffreeScreen()),
    );
  }

  @override
  void initState() {
    super.initState();
    MissedCalls.instance.addListener(_onManquesChanges);
    HomeScreen.ongletDemande.addListener(_ongletDemande);
    // Ouvre la connexion temps réel dès que l'utilisateur est sur l'accueil.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      /*
       * 🐛 UN PARTAGE REÇU N'ARRIVAIT JAMAIS DANS L'APPLICATION (signalé par le
       * user le 13/10/2026 : « ça ouvre l'application, mais on ne voit rien
       * qui a été envoyé »).
       *
       * 🔴 LA CAUSE : CE BLOC EST UNE FILE D'ATTENTE, et il se termine par
       * l'ouverture des liens et des partages. Un seul des appels réseau du
       * début — `isAgent()`, par exemple — qui LÈVE, et tout ce qui suit était
       * abandonné : `_pretPourLiens` restait faux pour toujours, et le partage
       * attendait indéfiniment. Or une application lancée PAR un partage l'est
       * souvent sur une connexion à peine réveillée : l'échec est le cas
       * normal, pas l'exception.
       *
       * ⚠️ LE `finally` EST LA CORRECTION, et il doit le rester : ce qui
       * dépend de l'utilisateur (son partage, son lien) ne doit jamais dépendre
       * de ce qui dépend du réseau.
       */
      try {
      context.read<RealtimeClient>().connect();
      unawaited(_proposerOuvertureSauvegarde());
      // Mise à jour et fenêtres de la console (09/12/2026).
      unawaited(DemarrageApplication.verifier(context, context.read<AuthedApi>()));
      // Les écrans du menu, mis en réserve en arrière-plan : chaque onglet
      // s'ouvrira aussitôt avec sa copie (voir `PrechargementEcrans`).
      PrechargementEcrans.lancer(context);
      // Le code d'une connexion web en deux étapes, où qu'on soit dans l'app.
      CodesConnexionWeb.instance.demarrer(
          context.read<RealtimeClient>(), context.read<AuthedApi>());
      // « On vous suit en direct » arrive par la même connexion (30/12/2026).
      GeoService.instance.ecouter(context.read<RealtimeClient>());
      final user = context.read<AuthController>().user;
      if (user != null) {
        // 🔴 LE NOM D'ABORD, comme partout ailleurs.
        //
        // C'est le nom sous lequel on se présente aux autres en appel comme en
        // réunion. Ces deux lignes disaient `pseudo ?? publicNumber`, alors que
        // la règle du projet — `nom ?? pseudo ?? numéro` — est écrite côté
        // serveur dans `display-name.mjs` et appliquée par toutes les routes.
        // Signalé par le user le 26/08/2026 : en réunion, chacun voyait le
        // pseudo des autres au lieu de leur nom.
        final nomAffiche = user.nomAffiche;
        context.read<CallController>().bindUser(user.id, nomAffiche);
        context.read<MeetingController>().bindUser(user.id, nomAffiche);
      }
      MissedCalls.instance
        ..bind(context.read<CallsRepository>())
        ..rafraichir();
      final estAgent = await context.read<CallsRepository>().isAgent();
      if (mounted) setState(() => _isAgent = estAgent);
      // Autorisation d'afficher l'appel par-dessus le verrouillage. Demandée
      // ICI et non au tout premier écran : la question n'a de sens qu'une fois
      // l'utilisateur connecté, donc susceptible de recevoir un appel.
      // ⚠️ ATTENDU, pas lancé en parallèle. Les deux demandes se font au même
      // instant, sur le même écran : sans cette attente, l'explication de
      // l'appel plein écran et l'écran de divulgation de la localisation
      // partaient dans le même cycle et se recouvraient — l'un masquant l'autre
      // selon lequel arrivait le dernier. Une question à la fois.
      // Réglages dont dépend l'affichage d'un appel (07/11/2026) : rappelés
      // tant qu'un point critique manque, voir FiabiliteAppels.
      await FiabiliteAppels.verifierAuDemarrage(context);
      if (!mounted) return;
      // La dernière fermeture brutale, s'il y en a eu une : montrée une fois,
      // à partager (voir CrashJournal).
      await CrashJournal.verifierAuDemarrage(context);
      if (!mounted) return;
      // Le code de récupération (28/11/2026) : relié en fond, ou fenêtre unique.
      await CodeRecuperationUnique.peutEtreProposer(context);
      if (!mounted) return;
      // La sauvegarde entre mes appareils : clé demandée, clé à transmettre,
      // serrure à refaire (27/11/2026).
      VeilleSauvegarde.instance.brancher(context);
      // Les envois qui attendaient la fin d'une compression quand
      // l'application a été fermée repartent (voir PreparationsEnvoi).
      unawaited(PreparationsEnvoi.instance.brancher(
        medias: context.read<MediaRepository>(),
        chat: context.read<ChatRepository>(),
        rt: context.read<RealtimeClient>(),
        conn: context.read<ConnectivityService>(),
        pile: () => mounted ? context.e2ee : null,
      ));
      await _assureLeSuiviDePosition();
      // Le lien Alanya qui a lancé l'application passe APRÈS les questions
      // ci-dessus, pour la même raison : une question à la fois.
      } catch (_) {
        // Réseau endormi, serveur injoignable : rien de tout cela n'empêche
        // d'ouvrir ce que l'utilisateur vient de partager.
      } finally {
        if (mounted) {
          _pretPourLiens = true;
          _traiterLienEnAttente();
          _traiterPartageEnAttente();
        }
      }
    });
    LiensEntrants.instance.enAttente.addListener(_traiterLienEnAttente);
    PartageEntrant.instance.enAttente.addListener(_traiterPartageEnAttente);
  }

  /// Une autre application a partagé quelque chose vers Alanya (07/10/2026) :
  /// on choisit la conversation — ou on y va droit si un contact Alanya a été
  /// choisi dans la feuille de partage. Après les questions du démarrage, comme
  /// un lien. Voir `traiterPartageRecu`.
  void _traiterPartageEnAttente() {
    if (!mounted || !_pretPourLiens) return;
    final partage = PartageEntrant.instance.prendre();
    if (partage != null) unawaited(traiterPartageRecu(context, partage));
  }

  /// Faux tant que les questions du démarrage ne sont pas passées.
  bool _pretPourLiens = false;

  /// Un lien Alanya (QR, lien partagé) a ouvert l'application : on propose
  /// la fiche de la personne. Voir `LiensEntrants` et `proposerLienRecu`.
  void _traiterLienEnAttente() {
    if (!mounted || !_pretPourLiens) return;
    final cible = LiensEntrants.instance.prendre();
    if (cible != null) proposerLienRecu(context, cible);
  }

  /// Met en place le relevé de position, si ce compte est concerné.
  ///
  /// ⚠️ ORDRE IMPOSÉ PAR LA RÈGLE DU PLAY STORE : divulgation d'abord, demande
  /// de permission ensuite, et seulement après un accord explicite. L'inverse
  /// est un motif de rejet.
  ///
  /// Trois filtres, dans cet ordre : le SERVEUR dit si le compte est concerné,
  /// l'utilisateur dit s'il accepte, le système dit si la permission est
  /// accordée. Un particulier ne voit donc jamais rien de tout ceci.
  Future<void> _assureLeSuiviDePosition() async {
    final user = context.read<AuthController>().user;
    if (user == null || !user.suiviPosition) return;

    final consentement = await GeoService.instance.consentement(user.id);
    if (!mounted) return;

    // Accord donné avant que le suivi en direct existe : il ne vaut pas pour
    // lui, on montre le nouvel écran une fois (30/12/2026).
    final aRedemander = consentement == ConsentementGeo.accepte &&
        await GeoService.instance.accordDirectManquant(user.id);
    if (!mounted) return;

    if (consentement == ConsentementGeo.jamaisDemande || aRedemander) {
      // Une seule fois. Un refus n'est jamais redemandé au lancement suivant :
      // la règle l'interdit, et harceler quelqu'un qui a dit non ne le fera pas
      // changer d'avis.
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => GeoDisclosureScreen(userId: user.id)),
      );
      if (!mounted) return;
    } else if (consentement == ConsentementGeo.refuse) {
      return;
    }

    await GeoService.instance.demarrer(
      userId: user.id,
      intervalleMin: user.suiviPositionIntervalleMin,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
  }

  @override
  void dispose() {
    VeilleSauvegarde.instance.debrancher();
    MissedCalls.instance.removeListener(_onManquesChanges);
    HomeScreen.ongletDemande.removeListener(_ongletDemande);
    LiensEntrants.instance.enAttente.removeListener(_traiterLienEnAttente);
    PartageEntrant.instance.enAttente.removeListener(_traiterPartageEnAttente);
    // FIX: NE PAS déconnecter la WS ici.
    // HomeScreen peut être démonté/remonté (changement de langue via
    // LocaleController.notifyListeners, rotation, hot restart, etc.).
    // Si on disconnect ici, la WS coupe pendant plusieurs secondes et
    // toute trame `incoming_call` reçue pendant ce trou est PERDUE côté
    // serveur (sendTo ne bufferise pas les users offline).
    // La WS doit vivre tant que l'utilisateur est loggué. Elle sera fermée
    // par AuthController.logout() ou par RealtimeClient.dispose() en fin
    // de vie de l'app.
    super.dispose();
  }

  void _openNewConversationMenu() {
    // Les options ont été déplacées vers l'écran Contacts (style WhatsApp).
  }

  @override
  Widget build(BuildContext context) {
    /*
     * 🔴 L'ONGLET COLLÈGUES N'EXISTE QUE POUR LES AGENTS (`type_compte = 2`).
     *
     * L'annuaire montre les services d'une ENTREPRISE et les gens qui les
     * tiennent : il n'a aucun sens pour un particulier, qui n'en a pas. Le
     * masquer vaut mieux que de l'afficher vide.
     *
     * ⚠️ CE N'EST PAS UN CONTRÔLE D'ACCÈS — un onglet caché ne protège rien.
     * C'est `GET /api/collegues` qui refuse par 403 aux non-agents.
     *
     * ⚠️ La liste des onglets et celle de la barre du bas doivent rester de
     * MÊME LONGUEUR ET DANS LE MÊME ORDRE : `_tab` sert d'index aux deux. Une
     * entrée ajoutée d'un seul côté décalerait silencieusement toute la
     * navigation.
     */
    /*
     * 🔴 LA CINQUIÈME PLACE DÉPEND DU TYPE DE COMPTE.
     *
     *   - PARTICULIER (type 0) → Entreprises : l'annuaire des standards qu'il
     *     peut appeler ;
     *   - AGENT (type 2)       → Collègues : l'annuaire interne de son
     *     employeur ;
     *   - standards (3 et 4)   → ni l'un ni l'autre. Ce sont des comptes de
     *     service, pas des personnes qui consultent un annuaire.
     *
     * Les deux ne cohabitent jamais : un agent n'a pas besoin de chercher un
     * service client depuis l'application avec laquelle il EST le service
     * client, et un particulier n'a pas de collègues.
     *
     * ⚠️ CE N'EST PAS UN CONTRÔLE D'ACCÈS. `GET /api/collegues` refuse par 403
     * aux non-agents parce qu'elle expose l'annuaire interne d'un employeur.
     * `GET /api/entreprises`, elle, NE refuse personne : c'est un annuaire
     * public, et masquer l'onglet n'est qu'un choix de produit.
     *
     * ⚠️ `typeCompte` VIENT DE `/api/me`, relu à chaque connexion depuis le
     * 25/08/2026. Il valait 0 pour tout le monde juste après un login — la
     * réponse de `/api/auth/login` ne le porte pas — et l'onglet n'apparaissait
     * qu'au redémarrage suivant. Ne pas revenir à la valeur mise en cache.
     *
     * ⚠️ La liste des onglets et celle de la barre du bas doivent rester de
     * MÊME LONGUEUR ET DANS LE MÊME ORDRE : `_tab` sert d'index aux deux.
     */
    final typeCompte = context.watch<AuthController>().user?.typeCompte ?? 0;
    final estAgent = typeCompte == 2;
    final estParticulier = typeCompte == 0;

    final tabs = [
      const _ConversationsTab(),
      // `actif` : l'onglet relit le fil quand on revient sur lui. L'`IndexedStack`
      // garde les onglets VIVANTS — sans ce drapeau, `initState` ne se rejoue
      // jamais et la liste reste celle de l'ouverture de l'application.
      _StatusTab(actif: _tab == HomeScreen.ongletStatuts),
      const CallsScreen(),
      const MeetingsScreen(),
      // L agent recoit l ANNUAIRE — ses collegues ET les entreprises, en deux
      // volets. Le particulier garde Entreprises seul : il n a pas de collegues,
      // et un selecteur a un seul volet ne serait qu un obstacle.
      if (estAgent) const AnnuaireTab(),
      if (estParticulier) const EntreprisesTab(),
    ];

    /*
     * 🐛 LE BOUTON RETOUR DU TÉLÉPHONE FERMAIT L'APPLICATION depuis n'importe
     * quel onglet (user, 18/10/2026). Comme WhatsApp : hors de Discussions, il
     * y ramène ; depuis Discussions, il sort.
     */
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (aQuitte, _) {
        if (!aQuitte) _allerOnglet(0);
      },
      child: Scaffold(
      // La barre du bas flotte au-dessus du contenu (20/11/2026, demande du
      // user) : la liste passe sous ses marges et se voit à côté et en dessous
      // d'elle, au lieu d'une bande pleine tout autour. La barre elle-même
      // reste opaque. Les listes reçoivent sa hauteur en marge basse par le
      // MediaQuery : leur dernier élément reste atteignable.
      extendBody: true,
      appBar: AppBar(
        // letterSpacing réduit de 4 à 2 : « ALANYA WORK » fait onze
        // caractères, et l'AppBar porte aussi des actions.
        title: const AlanyaWordmark(fontSize: 22, letterSpacing: 2, height: 1),
        actions: [
          // Hors ligne : la pastille rouge s'est repliée ici (06/11/2026).
          const IndicateurHorsLigne(),
          IconButton(
            icon: Icon(
              Theme.of(context).brightness == Brightness.dark
                  ? Icons.wb_sunny
                  : Icons.nightlight_round,
              color: Theme.of(context).brightness == Brightness.dark
                  ? AlanyaColors.terracottaNuit
                  : AlanyaColors.terracotta,
            ),
            tooltip: Theme.of(context).brightness == Brightness.dark
                ? tr(context, 'theme_to_light')
                : tr(context, 'theme_to_dark'),
            onPressed: () {
              final themeCtrl = context.read<ThemeController>();
              themeCtrl.basculerClairSombre(
                Theme.of(context).brightness == Brightness.dark,
              );
            },
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == "status_privacy") {
                Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) => const AudienceStatutsScreen()),
                );
              } else if (v == "settings") {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                );
              } else if (v == "devices") {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const DevicesScreen()),
                );
              } else if (v == "repondeur") {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const RepondeurScreen()),
                );
              } else if (v == "abandoned") {
                Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) => const AbandonedClientsScreen()),
                );
              } else if (v == "logout") {
                seDeconnecter(context);
              }
            },
            itemBuilder: (_) => [
              // Onglet Statuts : qui voit mes statuts, en tête du menu — comme
              // WhatsApp (demande du user, 18/10/2026). L'écran existait déjà,
              // mais on ne l'atteignait que par Paramètres → Confidentialité.
              if (_tab == 1)
                PopupMenuItem(
                    value: "status_privacy",
                    child: ListTile(
                      leading: const Icon(Icons.lock_outline),
                      title: Text(tr(context, 'status_privacy')),
                      contentPadding: EdgeInsets.zero,
                    )),
              PopupMenuItem(
                  value: "devices",
                  child: ListTile(
                    leading: const Icon(Icons.devices_outlined),
                    title: Text(tr(context, 'home_devices')),
                    contentPadding: EdgeInsets.zero,
                  )),
              // Le répondeur reste dans les Réglages — c'est là qu'on va le
              // chercher quand on sait ce qu'on veut. Il est AUSSI ici parce
              // qu'on l'allume et on l'éteint en partant, sans intention de
              // régler quoi que ce soit : trois écrans pour cocher une case,
              // c'est deux de trop (demande user 21/09/2026).
              PopupMenuItem(
                  value: "repondeur",
                  child: ListTile(
                    leading: const Icon(Icons.voicemail_outlined),
                    title: Text(tr(context, 'vm_title')),
                    contentPadding: EdgeInsets.zero,
                  )),
              // Un non-agent ne doit RIEN voir (demande user 15/08/2026) —
              // pas un message « réservé ». _isAgent n'est qu'un reflet
              // d'affichage ; la vraie garde reste le 403 serveur.
              if (_isAgent)
                PopupMenuItem(
                    value: "abandoned",
                    child: ListTile(
                      leading: const Icon(Icons.person_search_outlined),
                      title: Text(tr(context, 'home_abandoned_clients')),
                      contentPadding: EdgeInsets.zero,
                    )),
              PopupMenuItem(
                  value: "settings",
                  child: ListTile(
                    leading: const Icon(Icons.settings_outlined),
                    title: Text(tr(context, 'settings')),
                    contentPadding: EdgeInsets.zero,
                  )),
              PopupMenuItem(
                  value: "logout", child: Text(tr(context, 'logout'))),
            ],
          ),
        ],
      ),
      /*
       * BALAYAGE HORIZONTAL ENTRE ONGLETS (demande du user, 04/09/2026).
       *
       * 🔴 UN `GestureDetector` PAR-DESSUS L'`IndexedStack`, ET NON UN
       * `PageView`. Le `PageView` aurait été la voie évidente, et c'est un
       * piège ici pour deux raisons :
       *   - il CONSTRUIT LES PAGES VOISINES d'avance — le même défaut que la
       *     visionneuse de statuts, où les statuts des personnes suivantes
       *     défilaient en arrière-plan. Ici, cela réveillerait l'annuaire et
       *     les réunions à chaque passage sur Appels ;
       *   - il DÉTRUIT les pages éloignées, alors que l'`IndexedStack` garde
       *     l'état de chaque onglet — position de défilement, recherche en
       *     cours, filtre choisi. On les perdrait toutes.
       *
       * ⚠️ Les listes horizontales des onglets (la rangée de filtres, le
       * bandeau des collègues) GAGNENT l'arène quand le doigt part sur elles :
       * un `GestureDetector` de haut niveau ne l'emporte que sur le vide. C'est
       * exactement le partage voulu.
       */
      body: GestureDetector(
        // `onHorizontalDragEnd` seul : sans `onHorizontalDragStart`, le
        // détecteur ne réclame pas le geste tant qu'il n'est pas horizontal,
        // et le défilement vertical des listes n'est jamais gêné.
        onHorizontalDragEnd: (d) => _balayerOnglet(d, tabs.length),
        child: Column(
          children: [
            const BandeauSuiviDirect(),
            Expanded(child: IndexedStack(index: _tab, children: tabs)),
          ],
        ),
      ),
      /*
       * DEUX BOUTONS EMPILÉS, l'IA au-dessus de l'écriture.
       *
       * 🔴 L'IA a quitté la barre du bas (elle a laissé sa place à Collègues) et
       * devient ce bouton rond, exactement comme Meta AI dans WhatsApp.
       *
       * ⚠️ Le bouton IA est VOLONTAIREMENT PLUS PETIT et discret : le geste
       * principal de cet écran reste d'écrire à quelqu'un. Deux boutons de même
       * poids feraient hésiter, et l'IA n'est pas ce qu'on vient chercher en
       * ouvrant ses discussions.
       *
       * ⚠️ `mainAxisSize.min` : sans lui, la Column prend toute la hauteur de
       * l'écran et l'emplacement du bouton flottant part en haut.
       *
       * ⚠️ `heroTag` distincts — deux `FloatingActionButton` à l'écran partagent
       * sinon la même étiquette d'animation, et Flutter lève à la construction.
       */
      floatingActionButton: _tab == 0
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FloatingActionButton.small(
                  heroTag: "fab-ia",
                  // Même nom que le titre de l'écran qu'il ouvre : un bouton
                  // qui s'annonce autrement que l'endroit où il mène.
                  tooltip: tr(context, 'home_assistant'),
                  backgroundColor:
                      Theme.of(context).colorScheme.surfaceContainerHighest,
                  foregroundColor: accentOf(context),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const AiScreen()),
                  ),
                  child: const Icon(Icons.auto_awesome_outlined),
                ),
                const SizedBox(height: 12),
                FloatingActionButton(
                  heroTag: "fab-ecrire",
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const ContactsScreen()),
                  ),
                  // Nuit : icône sombre sur la terre cuite (contraste du modèle).
                  child: Icon(Icons.edit,
                      color: Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFF160B06)
                          : Colors.white),
                ),
              ],
            )
          : null,
      bottomNavigationBar: AlanyaNavBar(
        currentIndex: _tab,
        onTap: _allerOnglet,
        items: [
          AlanyaNavItem(
            icon: Icons.chat_bubble_outline,
            activeIcon: Icons.chat_bubble,
            label: tr(context, 'chats'),
          ),
          AlanyaNavItem(
            icon: Icons.radio_button_unchecked,
            activeIcon: Icons.adjust,
            label: tr(context, 'status'),
          ),
          AlanyaNavItem(
            icon: Icons.call_outlined,
            activeIcon: Icons.call,
            label: tr(context, 'calls'),
            badge: _appelsManques,
          ),
          AlanyaNavItem(
            icon: Icons.videocam_outlined,
            activeIcon: Icons.videocam,
            label: tr(context, 'meetings'),
          ),
          // L Annuaire prend la place qu occupait l IA, et disparaît avec elle
          // pour un non-agent : voir la note sur `tabs`, les deux listes doivent
          // rester de même longueur.
          //
          // « Annuaire » et non « Collègues » : l onglet porte désormais deux
          // volets. Le libellé est aussi le plus court des deux, ce qui compte
          // à 60 dp de large.
          if (estAgent)
            AlanyaNavItem(
              icon: Icons.menu_book_outlined,
              activeIcon: Icons.menu_book,
              label: tr(context, 'directory'),
            ),
          // Entreprises prend la MÊME place pour un particulier — voir la note
          // sur `tabs` : les deux listes doivent rester de même longueur.
          if (estParticulier)
            AlanyaNavItem(
              icon: Icons.domain_outlined,
              activeIcon: Icons.domain,
              label: tr(context, 'directory_companies'),
            ),
        ],
      ),
    ));
  }
}

class _ConversationsTab extends StatefulWidget {
  const _ConversationsTab();

  @override
  State<_ConversationsTab> createState() => _ConversationsTabState();
}

class _ConversationsTabState extends State<_ConversationsTab>
    with MultiSelectMixin<_ConversationsTab>, WidgetsBindingObserver {
  List<Conversation>? _convs;
  List<Conversation>? _archivedConvs;
  Map<String, CallRecord> _lastCallPerConv = {};
  bool _error = false;
  Timer? _pollTimer;
  StreamSubscription<Map<String, dynamic>>? _rtSub;
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';
  int _tabFilter = 0;

  /// Les listes de contacts de l'utilisateur, pour la rangée de filtres.
  ///
  /// 🐛 **ELLE NE SE METTAIT À JOUR QU'AU DÉMARRAGE** (signalé le 19/08/2026).
  /// Cet écran gardait sa PROPRE copie, chargée une seule fois dans `initState` :
  /// une liste créée ou renommée depuis le carnet n'apparaissait qu'au
  /// redémarrage de l'application. La copie est supprimée — la source est
  /// désormais `SonneriesDeListes`, qui prévient tout le monde quand elle change.
  List<ListeContacts> get _listes => context.watch<SonneriesDeListes>().listes;

  /// L'identifiant de la liste qui filtre, ou `null` — un seul filtre de liste
  /// actif à la fois, comme sur le web.
  String? _listeActive;
  bool _wasBusy = false;

  // Formalisme centralisé – voir lib/core/call_status.dart
  String _preciseCallStatus(CallRecord c) =>
      CallStatusFormalisme.preciseLabel(c);
  IconData _callIconFor(CallRecord c) => CallStatusFormalisme.iconFor(c);
  Color _callColorFor(CallRecord c, BuildContext context) =>
      CallStatusFormalisme.colorFor(c,
          danger: dangerOf(context), positive: positiveOf(context));
  String _formatDateTimeShort(DateTime dt) =>
      CallStatusFormalisme.formatDateTime(dt);

  /// Recharge les appels : le cache pour l'affichage immédiat, puis le serveur
  /// qui fait autorité.
  ///
  /// ⚠️ La version précédente n'interrogeait le serveur QUE si le cache était
  /// vide. Elle ne pouvait donc jamais découvrir un appel nouveau : dès qu'un
  /// seul appel était en cache, tous les rechargements relisaient ce même
  /// cache. C'est ce qui rendait le rafraîchissement inopérant ici, alors même
  /// que l'événement WebSocket arrivait bien.
  Future<void> _loadCalls() async {
    try {
      final caches = await CallCache.getAll();
      if (caches.isNotEmpty && mounted) _appliqueCalls(caches);
    } catch (_) {}
    try {
      final calls = await context.read<CallsRepository>().history();
      if (!mounted) return;
      _appliqueCalls(calls);
      // Le cache est réalimenté ici, sinon il resterait figé sur ce que
      // l'écran Appels y a déposé la dernière fois.
      await CallCache.putAll(calls);
    } catch (_) {}
  }

  void _appliqueCalls(List<CallRecord> calls) {
    final map = <String, CallRecord>{};
    for (final call in calls) {
      final convId = call.convId;
      if (convId == null) continue;
      final existing = map[convId];
      if (existing == null || call.startedAt.isAfter(existing.startedAt)) {
        map[convId] = call;
      }
    }
    if (mounted) setState(() => _lastCallPerConv = map);
  }

  /// Insère un appel poussé par le serveur, sans requête.
  ///
  /// N'écrase l'aperçu de la conversation que si cet appel est plus RÉCENT que
  /// celui déjà retenu : un appel clos tardivement ne doit pas repasser devant
  /// un appel plus frais.
  ///
  /// Réarme le garde anti-rafale, l'état étant déjà à jour.
  void _integreAppel(CallRecord c) {
    final convId = c.convId;
    if (convId == null) return;
    _dernierRafraichissementAppels = DateTime.now();
    final connu = _lastCallPerConv[convId];
    if (connu != null && connu.startedAt.isAfter(c.startedAt)) return;
    if (!mounted) return;
    setState(() {
      _lastCallPerConv = {..._lastCallPerConv, convId: c};
    });
  }

  /// Point d'entrée des rafraîchissements AUTOMATIQUES (retour au premier plan,
  /// reconnexion WebSocket, fin d'appel). Ils se déclenchent souvent ensemble —
  /// revenir dans l'app reconnecte le WebSocket dans la foulée — d'où ce garde
  /// qui évite deux requêtes coup sur coup. Le pull-to-refresh, lui, appelle
  /// `_loadCalls` directement : une action explicite ne doit jamais être ignorée.
  DateTime? _dernierRafraichissementAppels;
  void _rafraichitAppels() {
    final maintenant = DateTime.now();
    final dernier = _dernierRafraichissementAppels;
    if (dernier != null &&
        maintenant.difference(dernier) < const Duration(milliseconds: 1500)) {
      return;
    }
    _dernierRafraichissementAppels = maintenant;
    _loadCalls();
  }

  void _onCallActivity() {
    try {
      final busy = context.read<CallController>().isBusy;
      if (_wasBusy && !busy) {
        // Un appel vient de se terminer => l'historique contient un nouveau MISSED/ENDED
        _loadCalls();
        _poll();
      }
      _wasBusy = busy;
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _loadCalls();
    _chargerListes();
    // Rafraîchit la liste + affiche une notification locale pour les nouveaux messages.
    // Les anneaux de statut autour des avatars (01/11/2026).
    unawaited(StatutsEnDirect.instance.charger(context.read<StatusRepository>()));
    _rtSub = context.read<RealtimeClient>().events.listen((e) {
      final t = e["type"];
      // Vues et « J'aime » de mes statuts, en direct (01/11/2026).
      if (t == "statut_vu" || t == "statut_aime") {
        StatutsEnDirect.instance.recevoir(e);
        return;
      }
      if (t == "typing") {
        _recevoirFrappe(e);
        return;
      }
      if (t == "message") {
        _poll();
        // Notification locale si l'utilisateur n'est PAS dans cette conversation
        final msg = e["message"] as Map<String, dynamic>?;
        final convId = msg?["convId"] as String?;
        final senderId = msg?["senderId"] as String?;
        final myId = context.read<AuthController>().user?.id;
        // Ne pas notifier si c'est mon propre message OU si je suis dans cette conv
        if (senderId != myId &&
            convId != null &&
            convId != ChatScreen.activeConvId) {
          _showMessageNotification(e);
        }
      } else if (t == "e2ee_arrivee") {
        /*
         * 🔴 UN MESSAGE CHIFFRÉ N'ÉMET PAS `message` — seulement cette sonnette.
         *
         * 🐛 La liste ne bougeait donc pas à son arrivée, et son aperçu restait
         * vide : le serveur n'a pas le texte (demande du user, 28/09/2026).
         *
         * On relève — le texte est déchiffré et rangé dans le cache de son fil,
         * où `avecDerniersTextesLocaux` ira le chercher — puis on recharge la
         * liste, qui ramène aussi le compteur de non-lus du serveur (il
         * l'incrémente pour un message chiffré comme pour un autre).
         *
         * ⚠️ AUCUN CONFLIT AVEC L'ÉCRAN DE CONVERSATION OUVERT : les relèves
         * passent une par une, et chacune est diffusée à tous les écrans
         * (`PileE2ee.releves`) — celle-ci remplit aussi le fil ouvert.
         */
        final pile = context.e2ee;
        unawaited(() async {
          try {
            await pile?.releverEtRanger();
          } catch (_) {}
          if (mounted) await _poll();
        }());
      } else if (t == "e2ee_trousseau") {
        // Une clé de groupe m'attend (lot 7) : relevée tout de suite, fil
        // ouvert ou non. Pas de notification : ce n'est pas un message.
        final pile = context.e2ee;
        unawaited(() async {
          try {
            await pile?.releverEtRanger();
          } catch (_) {}
        }());
      } else if (t == "e2ee_renvoi") {
        // Piste B : un correspondant attend un de mes messages sur un nouvel
        // appareil. Je le rechiffre pour lui.
        unawaited(context.e2ee?.servirRenvois() ?? Future.value(0));
      } else if (t == "e2ee_emballage" || t == "e2ee_manquants") {
        /*
         * Chiffrement des groupes v2 (lot 3) : une clé de groupe vient de
         * m'être emballée — je la relis ; ou des membres attendent la leur —
         * je la leur emballe si je l'ai.
         */
        final convId = e["convId"];
        final pile = context.e2ee;
        if (convId is String && pile != null) {
          unawaited((t == "e2ee_emballage"
                  ? pile.fil.groupe.releverEmballages(convId)
                  : pile.fil.groupe.rattraper(convId, force: true))
              .then((_) {}, onError: (_) {}));
        }
      } else if (t == "e2ee_membre_parti") {
        /*
         * Parti ou exclu d'un groupe chiffré (lot 3, chapitre 34) : ce
         * téléphone oublie la clé du groupe. Les messages déjà lus restent
         * dans le cache, comme sur WhatsApp (décision du user).
         */
        final convId = e["convId"];
        final pile = context.e2ee;
        if (convId is String && pile != null) {
          unawaited(pile.fil.groupe.oublier(convId).then((_) {}, onError: (_) {}));
        }
      } else if (t == "read") {
        _poll();
      } else if (t == "message_deleted") {
        /*
         * 🔴 LE CACHE LOCAL DOIT OUBLIER LE TEXTE, MÊME CONVERSATION FERMÉE.
         *
         * Il garde désormais les textes déchiffrés anciens (`putConv`) : un
         * message supprimé pour tous y resterait lisible, et resterait l'aperçu
         * de la liste s'il était le dernier. L'écran de conversation ne le
         * reçoit que s'il est ouvert ; l'accueil, lui, est toujours là.
         */
        final id = e["messageId"] as String?;
        if (id != null) {
          unawaited(() async {
            try {
              await MessageCache.appliquerSuppression(
                  id, e["scope"] as String? ?? "me");
            } catch (_) {}
            if (mounted) await _poll();
          }());
        }
      } else if (t == "message_edited") {
        // Un message modifié peut être le DERNIER de sa conversation : le libellé
        // de la liste change alors, et il vient du serveur (voir
        // `apercu-conversation.mjs`). `lastMessage` absent ou nul dit que la
        // modification portait sur un message plus ancien — la liste n'a rien à
        // montrer de nouveau, on s'épargne la requête.
        //
        // Sans cette branche, la correction finissait tout de même par
        // apparaître, mais au prochain tour du `Timer.periodic` : jusqu'à cinq
        // secondes pendant lesquelles l'utilisateur voit son ancien texte et
        // croit sa modification perdue.
        if (e["lastMessage"] != null) _poll();
      } else if (t == "call_ended") {
        // Le serveur pousse l'appel COMPLET : on l'insère, sans rien recharger.
        final brut = e["call"];
        if (brut is Map) {
          _integreAppel(CallRecord.fromJson(Map<String, dynamic>.from(brut)));
        }
        // L'appel qui vient de se clore peut être un manqué de plus.
        MissedCalls.instance.rafraichir();
      } else if (t == "call_state" || t == "incoming_call") {
        // Repli : un serveur qui n'envoie pas encore `call_ended` ne signale que
        // le changement d'état, il faut alors aller chercher l'appel. Le garde
        // de `_rafraichitAppels` absorbe le doublon quand les deux arrivent.
        Future.delayed(const Duration(milliseconds: 800), () {
          if (mounted) _rafraichitAppels();
        });
      } else if (t == "ws_connected") {
        // La connexion vient de se rétablir : tout ce qui s'est passé pendant
        // la coupure n'a jamais été reçu et ne le sera jamais, un événement
        // WebSocket ne se rejoue pas. On rattrape par une requête.
        _rafraichitAppels();
        _poll();
      }
    });
    // Rafraîchissement de repli (dernier message, non-lus) si le WS est coupé.
    /*
     * 🐛 « LE SCROLL CALE, ÇA NE RÉPOND PAS QUELQUES MILLISECONDES » (user,
     * 30/10/2026). Le commentaire ci-dessus le disait, le code ne le faisait
     * pas : toutes les 5 s, connexion temps réel ou non, l'accueil rechargeait
     * les conversations, les archivées et les appels — trois requêtes, une
     * écriture du cache, et la reconstruction de tout l'accueil, qui reste
     * vivant SOUS la conversation ouverte. Mesuré au téléphone : 17 % d'images
     * en retard, jusqu'à 150 ms, fil de l'interface en cause.
     *
     * Connexion établie, les événements (message, e2ee_arrivee, read…) et le
     * rattrapage de `ws_connected` suffisent : comme l'écran de conversation,
     * on ne sonde que lorsqu'elle est coupée.
     */
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || context.read<RealtimeClient>().connected) return;
      _poll();
    });
    // Ecoute fin d'appel pour auto-refresh sans pull-to-refresh
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        context.read<CallController>().addListener(_onCallActivity);
      } catch (_) {}
    });
  }

  /// Affiche une notification locale pour un message entrant.
  void _showMessageNotification(Map<String, dynamic> e) {
    // Confidentialité/réglages : notifications de messages désactivées → rien.
    if (!NotificationSettings.instance.messagesOn) return;
    final msg = e["message"] as Map<String, dynamic>?;
    if (msg == null) return;

    final convId = msg["convId"] as String? ?? "";
    final content = msg["content"] as String?;
    final type = msg["type"] as String? ?? "TEXT";
    if (type == "SYSTEM") return; // pas de notif pour les messages système

    // Aucun son joué ici : c'est la notification système, affichée plus bas,
    // qui le porte désormais (`playSound: true`).
    //
    // Il y en avait un tant que l'annonce passait par le bandeau interne, qui
    // était muet. Le bandeau retiré, ce son s'ajoutait à celui de la
    // notification — deux sonneries pour un seul message.
    //
    // La conversation OUVERTE reste le seul cas où l'application sonne
    // elle-même : aucune notification n'y est affichée, le son y est donc le
    // seul signal (voir `chat_screen`).

    // Trouve la conversation (titre + avatar)
    Conversation? conv;
    for (final c in _convs ?? <Conversation>[]) {
      if (c.id == convId) {
        conv = c;
        break;
      }
    }
    /*
     * 🔴 LA SOURDINE VAUT AUSSI POUR CETTE NOTIFICATION-CI.
     *
     * Le serveur écarte le destinataire de la POUSSÉE, mais celle-ci est
     * fabriquée par l'application elle-même, à la réception d'une trame temps
     * réel : elle passe donc à côté du filtre du serveur. Sans cette garde,
     * mettre une conversation en sourdine n'aurait aucun effet tant que
     * l'application reste ouverte — c'est-à-dire précisément quand on la
     * regarde.
     */
    if (conv?.sourdine == true) return;
    // Tête-à-tête : le nom que J'AI donné à l'expéditeur (`NomsDonnes`).
    final title = conv?.titreAffiche(context.read<AuthController>().user?.id) ??
        tr(context, 'notif_new_message');

    // Aperçu du message selon le type — on retire les marqueurs pour les
    // notifications système, qui ne peuvent pas afficher de rich text.
    String body;
    switch (type) {
      case "IMAGE":
        body = tr(context, 'media_photo');
        break;
      case "AUDIO":
        body = tr(context, 'media_voice');
        break;
      case "FILE":
        body = tr(context, 'media_file');
        break;
      case "VIDEO":
        body = tr(context, 'video');
        break;
      default:
        // Si c'est un message formaté, on n'affiche pas les * _ ~ dans la notif
        body = content == null
            ? tr(context, 'notif_new_message')
            : sansMarqueursWhatsApp(content);
        if (body.trim().isEmpty) body = tr(context, 'notif_new_message');
    }

    // Aperçu désactivé → texte générique (dans le bandeau ET la notif système).
    if (!NotificationSettings.instance.previewOn) {
      body = tr(context, 'notif_new_message');
    }

    // Le bandeau interne a été retiré : il faisait DOUBLON avec la notification
    // système, annoncée juste en dessous et par le push. Trois annonces pour un
    // même message, dont deux simultanées à l'écran.
    //
    // C'est la notification système qui reste, parce qu'elle est la seule à
    // fonctionner application fermée. Elle a reçu en échange ce qui faisait
    // l'intérêt du bandeau : l'avatar de l'expéditeur et le regroupement par
    // conversation (voir `PushService.show`).
    // Le son de la LISTE de l'expediteur, quand elle en a un.
    //
    // ⚠️ ICI ON RESOUT EN LOCAL, la ou le chemin FCM recoit le canal deja
    // choisi par le serveur : ce chemin-ci ne passe PAS par un push. Il vient du
    // WebSocket, application ouverte, donc le cache des listes est sous la main
    // et une requete de plus serait inutile. La regle d'arbitrage est la meme
    // des deux cotes — elle vit dans `SonneriesDeListes`.
    //
    // ⚠️ UN SON IMPORTE RETOMBE SUR LE CANAL PAR DEFAUT : `canalMessagePour`
    // ne rend un canal que pour un son LIVRE, seul cas ou Android sait lire le
    // fichier depuis l'interface systeme.
    final expediteur =
        (e["message"] as Map<String, dynamic>?)?["senderId"] as String?;
    final sonDeListe = expediteur == null
        ? null
        : context
            .read<SonneriesDeListes>()
            .listePourExpediteur(expediteurId: expediteur)
            ?.ringtoneMessage;

    PushService.instance.show(
      title: title,
      body: body,
      convId: convId,
      avatarUrl: conv?.avatarUrl,
      payload: {"type": "message", "convId": convId},
      canal: canalMessagePour(sonDeListe),
    );
  }

  /// Retour au premier plan : le cas le plus fréquent pour un appel manqué,
  /// puisqu'on n'était par définition pas devant l'écran quand il est arrivé.
  ///
  /// Ne fait pas doublon avec `ws_connected` : si l'app n'est restée en
  /// arrière-plan que quelques secondes, la connexion n'est pas tombée et aucun
  /// événement de reconnexion n'arrivera. Quand les deux se déclenchent
  /// ensemble, le garde de `_rafraichitAppels` absorbe le second.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _rafraichitAppels();
      _poll();
      // Une liste a pu être créée ou renommée depuis un autre appareil — ou
      // depuis le carnet, sur celui-ci.
      _chargerListes();
      // Les anneaux de statut autour des avatars : ils venaient du seul fil
      // chargé à l'`initState`, et un statut publié ailleurs — sur le web, ou
      // sur un autre appareil — n'entourait aucun avatar jusqu'au prochain
      // lancement. Même défaut que l'onglet Statuts, même remède.
      unawaited(StatutsEnDirect.instance.charger(context.read<StatusRepository>()));
    }
  }

  /// Qui écrit, par discussion (14/11/2026) : le dernier à s'y être mis, avec
  /// son filet — effacé si aucun « stop » n'arrive dans les 6 secondes.
  final Map<String, ({String uid, Timer filet})> _ecrivent = {};

  void _recevoirFrappe(Map<String, dynamic> e) {
    final convId = e["convId"];
    final uid = e["userId"];
    if (convId is! String || uid is! String) return;
    if (uid == context.read<AuthController>().user?.id) return;
    final avant = _ecrivent[convId];
    if (e["isTyping"] == true) {
      avant?.filet.cancel();
      _ecrivent[convId] = (
        uid: uid,
        filet: Timer(const Duration(seconds: 6), () {
          if (mounted) setState(() => _ecrivent.remove(convId));
        }),
      );
      setState(() {});
    } else if (avant != null && avant.uid == uid) {
      // Seul celui qu'on affiche efface l'indicateur.
      avant.filet.cancel();
      setState(() => _ecrivent.remove(convId));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    for (final f in _ecrivent.values) {
      f.filet.cancel();
    }
    _rtSub?.cancel();
    try {
      context.read<CallController>().removeListener(_onCallActivity);
    } catch (_) {}
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Vrai pendant que la version du serveur arrive : la fine barre en haut.
  bool _miseAJour = false;

  Future<void> _load() async {
    // 1) Charge d'abord le cache local (affichage instantané, offline-first).
    // Les fils chiffrés prennent leur dernier texte dans le cache local des
    // messages — le serveur ne l’a pas. Voir `avecDerniersTextesLocaux`.
    final cached =
        await avecDerniersTextesLocaux(await ConversationCache.getAll());
    if (cached.isNotEmpty && mounted) {
      setState(() {
        _convs = cached;
        _error = false;
      });
    }

    // 2) Synchronise avec le serveur en arrière-plan.
    if (mounted) setState(() => _miseAJour = true);
    try {
      final convs = await context.read<ChatRepository>().listConversations();
      if (!mounted) return;
      setState(() {
        _convs = convs;
        _error = false;
      });
      // Met à jour le cache pour la prochaine fois.
      await ConversationCache.putAll(convs);
      unawaited(_eclairerGroupesJamaisOuverts(convs));
      unawaited(_chargerArchives());
      // Signale à l'app qu'on est bien online.
      if (mounted) context.read<ConnectivityService>().markHttpSucceeded();

      // L'aperçu d'appel arrive maintenant AVEC la conversation : plus besoin
      // du second appel qui rapatriait tout l'historique pour le redécouper par
      // conversation. On ne le déclenche que face à un serveur qui n'envoie pas
      // encore le champ — d'où `lastCallFourni`, qui teste la présence de la
      // clé et non sa valeur : une conversation sans appel renvoie
      // légitimement nul.
      final serveurAJour = convs.any((c) => c.lastCallFourni);
      if (!serveurAJour) _loadCalls();
      return;
    } catch (_) {
      // Réseau KO : on garde le cache, on n'affiche l'erreur que si on n'a
      // vraiment rien du tout à montrer.
      if (mounted) {
        context.read<ConnectivityService>().markHttpFailed();
        setState(() => _error = _convs == null || _convs!.isEmpty);
      }
    } finally {
      if (mounted) setState(() => _miseAJour = false);
    }
    // Chemin d'échec seulement : le cache local n'a pas d'aperçu d'appel plus
    // récent que ce qu'il contient déjà.
    _loadCalls();
  }

  /// Combien de GROUPES chiffrés sans aperçu on ouvre en silence, au plus.
  ///
  /// ⚠️ UNE BORNE, PARCE QUE C'EST UNE REQUÊTE PAR GROUPE. Trente groupes et un
  /// téléphone neuf feraient trente appels d'un coup sur une connexion lente.
  /// Les premiers de la liste sont ceux qu'on regarde ; les autres se
  /// rempliront au prochain affichage, ou à l'ouverture.
  static const int _groupesAEclairerMax = 8;

  /// Donne leur aperçu aux GROUPES chiffrés jamais ouverts sur cet appareil.
  ///
  /// 🐛 ILS N'EN AVAIENT AUCUN (trouvé le 12/10/2026). Le pourquoi est dans
  /// `e2ee_groupe_eclairage.dart` : le corps d'un message de groupe ne se
  /// déchiffre qu'en chargeant les messages de son fil, là où un message de
  /// tête-à-tête arrive par la relève de fond.
  ///
  /// ⚠️ EN ARRIÈRE-PLAN, ET SANS JAMAIS LEVER : la liste est déjà affichée, et
  /// un groupe qui échoue garde l'aperçu qu'il avait — c'est-à-dire aucun.
  Future<void> _eclairerGroupesJamaisOuverts(List<Conversation> convs) async {
    final pile = context.e2ee;
    if (pile == null) return;
    final sansApercu = [
      for (final c in convs)
        if (c.e2eeActif && c.isGroup && (c.lastMessage?.content ?? '').isEmpty) c,
    ].take(_groupesAEclairerMax).toList();
    if (sansApercu.isEmpty) return;

    final repo = context.read<ChatRepository>();
    var change = false;
    for (final c in sansApercu) {
      try {
        // Cinq : de quoi tomber sur un message qui porte du texte, même si les
        // derniers sont des photos ou des messages effacés.
        final page = await repo.getMessages(c.id, limit: 5);
        final r = await ouvrirMessagesGroupe(pile: pile, convId: c.id, page: page);
        if (r.messages.any((m) => (m.content ?? '').isNotEmpty)) change = true;
      } catch (_) {
        /* Hors ligne, clé pas encore reçue : la liste reste comme elle était. */
      }
    }
    if (!change || !mounted) return;
    // Le cache vient d'être rempli : on relit les aperçus et on rafraîchit.
    final avecTextes = await avecDerniersTextesLocaux(convs);
    if (mounted) setState(() => _convs = avecTextes);
  }

  Future<void> _poll() async {
    if (!mounted) return;
    // Skip si offline : évite les timeouts qui figent l'UI.
    if (context.read<ConnectivityService>().isOffline) return;
    try {
      final convs = await context.read<ChatRepository>().listConversations();
      if (mounted) setState(() => _convs = convs);
      await ConversationCache.putAll(convs);
      if (mounted) context.read<ConnectivityService>().markHttpSucceeded();

      // Charge les archivées en arrière-plan
      await _chargerArchives();

      // Rafraîchit les appels pour l'aperçu
      _loadCalls();
    } catch (_) {
      if (mounted) context.read<ConnectivityService>().markHttpFailed();
    }
  }

  Future<void> _refresh() async {
    await _load();
    await _loadCalls();
    // Tirer pour rafraîchir doit rafraîchir CE QUE L'ÉCRAN MONTRE, rangée de
    // filtres comprise : c'est le geste que l'utilisateur fait quand quelque
    // chose lui paraît périmé.
    await _chargerListes();
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthController>().user;
    final searchIconColor =
        themed(context, light: AlanyaColors.grey400, dark: AlanyaColors.craie2);
    final searchBorder =
        themed(context, light: AlanyaColors.grey200, dark: AlanyaColors.ligne);

    // Mode sélection : AppBar dédiée
    if (isSelecting) {
      return Scaffold(
        appBar: selectAppBar(
          title: tr(context, 'home_conversations'),
          onDelete: _deleteSelected,
          onCancel: clearSelection,
          onSelectAll: () =>
              selectAll((_convs ?? []).map((c) => c.id).toList()),
        ),
        body: MotifBackground(
          overlayOpacity: 0.92,
          plainInDark: true,
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: _buildList(),
          ),
        ),
      );
    }

    // Plus de `DefaultTabController` : il n'existait que pour le `TabBar` des
    // trois filtres système, remplacé par la rangée unique de puces. Un
    // contrôleur sans onglet à piloter est du décor qui survit à son objet.
    return MotifBackground(
        overlayOpacity: 0.92,
        plainInDark: true,
        child: Column(
          children: [
            if (user != null)
              // IntrinsicHeight + stretch : sans lui, la Row centrerait le
              // bouton sur sa hauteur et il ne s'alignerait ni en haut ni en bas
              // avec la carte. Ici les deux blocs font exactement la même
              // hauteur, celle imposée par la carte de profil.
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _carteProfil(context, user)),
                    _boutonSaisirId(context),
                    const SizedBox(width: 12),
                  ],
                ),
              ),
            // --- Barre de recherche ---
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) =>
                    setState(() => _searchQuery = v.trim().toLowerCase()),
                decoration: InputDecoration(
                  hintText: tr(context, 'home_search_hint'),
                  prefixIcon:
                      Icon(Icons.search, color: searchIconColor, size: 20),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: Icon(Icons.close,
                              color: searchIconColor, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  filled: true,
                  fillColor: themed(context,
                      light: Colors.white, dark: surfacesOf(context).surface),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: searchBorder, width: 0.5),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: searchBorder, width: 0.5),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(
                        color: themed(context,
                            light: AlanyaColors.terracotta,
                            dark: AlanyaColors.terracottaNuit),
                        width: 1),
                  ),
                ),
                style: const TextStyle(fontSize: 14),
              ),
            ),
            // --- Une SEULE rangée : Tous / Non lues / Groupes / les listes ---
            _rangeeFiltres(),
            // La copie du téléphone est affichée, la version à jour arrive.
            BarreMiseAJour(visible: _miseAJour && _convs != null),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _refresh,
                child: _buildList(),
              ),
            ),
          ],
        ),
    );
  }

  /// Charge les listes de contacts, en échec silencieux.
  ///
  /// ⚠️ Un échec ne doit RIEN casser : la rangée disparaît, les conversations
  /// restent. Ce n'est pas une donnée dont dépend l'écran, c'est un confort.
  Future<void> _chargerListes() async {
    // L'échec est silencieux et sans effet : la rangée garde ce qu'elle
    // affichait, plutôt que de disparaître sur une coupure réseau passagère.
    await context.read<SonneriesDeListes>().rafraichir();
  }

  /// TOUTES LES LISTES DU COMPTE, dans l'ordre de priorité choisi.
  ///
  /// 🔴 ELLES ÉTAIENT FILTRÉES SUR « a-t-elle une conversation en cours ? »,
  /// et une liste vide n'apparaissait pas. La raison était défendable — quatre
  /// listes existent dès la création du compte, et quatre boutons qui ne filtrent
  /// rien poussaient les filtres système hors de vue.
  ///
  /// Le user a tranché l'inverse le 15/09/2026 : **toutes** les listes se
  /// montrent, vides comprises, celles créées d'office comprises. Une liste qu'on
  /// vient de créer est vide par construction : la faire disparaître de la rangée
  /// au moment même où on la crée est ce qui se comprend le moins.
  ///
  /// ⚠️ L'ORDRE EST CELUI DE LA PRIORITÉ, pas l'alphabétique : c'est celui que
  /// l'utilisateur a posé lui-même dans l'écran des sonneries, et le même qui
  /// décide quelle sonnerie gagne. Deux ordres différents pour les mêmes listes
  /// n'auraient rien voulu dire. Tant que rien n'est ordonné, il se réduit à
  /// l'ancienneté — l'ordre où les listes ont été créées.
  List<ListeContacts> get _listesPourFiltres =>
      List<ListeContacts>.from(_listes)
        ..sort(SonneriesDeListes.comparePriorite);

  /// Restreint les conversations à la liste active, s'il y en a une.
  List<Conversation> _appliqueListe(List<Conversation> convs) {
    final id = _listeActive;
    if (id == null) return convs;
    final liste = _listes.where((l) => l.id == id).firstOrNull;
    // ⚠️ Une liste supprimée — ou dont la dernière conversation vient de
    // disparaître — laisse un filtre actif sur un bouton absent. On rend alors
    // TOUTES les conversations plutôt qu'un écran vide sans moyen d'en sortir.
    if (liste == null) return convs;

    // Construits UNE FOIS : la liste se refiltre à chaque message reçu.
    final filtre = MembresDuFiltre(
      liste.members.map((m) => m.id.toLowerCase()).toSet(),
      liste.members
          .map((m) => chiffresSeuls(m.publicNumber))
          .where((n) => n.isNotEmpty)
          .toSet(),
    );
    final monId = context.read<AuthController>().user?.id;

    return convs
        .where((c) => estDansListe(
              estGroupe: c.isGroup,
              membres: c.members
                  .map((m) => (id: m.id, numero: m.publicNumber))
                  .toList(),
              monId: monId,
              filtre: filtre,
            ))
        .toList();
  }

  /// UNE SEULE RANGÉE : les filtres système, puis les listes, puis « + ».
  ///
  /// 🔴 ELLES ÉTAIENT SUR DEUX LIGNES, et c'était un choix assumé : un filtre
  /// système décrit un ÉTAT de la conversation — non lue, groupe — quand une
  /// liste désigne un CERCLE DE PERSONNES que l'utilisateur a constitué. La
  /// séparation disait cette différence de nature. Le user a tranché l'inverse le
  /// 13/09/2026 : une ligne rendue à la liste des conversations, et un seul geste
  /// pour passer d'un filtre à l'autre.
  ///
  /// ⚠️ CE QU'ON Y PERD : les deux filtres se CUMULAIENT. On pouvait voir « les
  /// non lues de Famille ». Sur une rangée unique, choisir c'est remplacer.
  ///
  /// 🔴 CHAQUE PUCE SYSTÈME PORTE UNE ICÔNE (15/09/2026, maquette du user), et
  /// c'est une ICÔNE MATÉRIELLE, jamais un emoji — règle du dépôt. Un emoji change
  /// de dessin d'un téléphone à l'autre, ne suit pas la couleur du texte, et ne
  /// se met pas à l'échelle avec la police.
  ///
  /// ⚠️ LES CINQ SYSTÈMES PASSENT DEVANT, toujours : « Tous » est le retour à
  /// l'état neutre, il doit rester la chose la plus facile à atteindre.
  ///
  /// ⚠️ « + » FERME LA RANGÉE et ne se sélectionne pas : ce n'est pas un filtre
  /// mais une action. Il est donc dessiné autrement — un cercle bordé, sans
  /// libellé — pour qu'on ne le prenne pas pour une liste qu'on aurait ratée.
  Widget _rangeeFiltres() {
    final sombre = Theme.of(context).brightness == Brightness.dark;
    final listes = _listesPourFiltres;
    // Meme grise que le reste de l'accueil : `muted2` y est une variable locale
    // a chaque methode, pas un champ.
    final muted2 =
        themed(context, light: AlanyaColors.grey500, dark: AlanyaColors.craie2);

    // Une puce système : sélectionnée seulement si AUCUNE liste ne filtre —
    // sans quoi « Tous » resterait allumé pendant qu'on regarde « Famille ».
    Widget systeme(int index, String cle, IconData icone) {
      final actif = _listeActive == null && _tabFilter == index;
      return FilterChip(
        selected: actif,
        // Pas de second appui qui désélectionne : contrairement à une liste,
        // il faut toujours qu'un filtre système soit choisi. Le retour au
        // neutre, c'est « Tous ».
        onSelected: (_) => setState(() {
          _tabFilter = index;
          _listeActive = null;
        }),
        // 🔴 SANS COCHE, ET C'EST INDISPENSABLE ICI : une `FilterChip`
        // sélectionnée remplace son `avatar` par une coche. L'icône — la seule
        // chose que ce lot ajoute — aurait donc disparu au moment précis où on
        // appuie dessus. Le fond teinté dit déjà la sélection.
        showCheckmark: false,
        // L'icône prend la place de l'`avatar`, celle qu'occupe le point coloré
        // d'une liste : les deux familles de puces gardent ainsi le même gabarit.
        //
        // ⚠️ Elle SUIT la couleur du libellé — `null` laisse le thème décider —
        // sans quoi elle resterait sombre sur une puce sélectionnée.
        avatar: Icon(icone, size: 16, color: actif ? null : muted2),
        label: Text(tr(context, cle), style: const TextStyle(fontSize: 13)),
      );
    }

    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          /*
           * Toutes · Non lues · Groupes, puis les listes — comme WhatsApp
           * (demande du user, 18/10/2026). « Discussions » a disparu, et
           * « Archivés » n'est plus une puce : c'est la ligne « Archivées »
           * en tête de « Toutes », qui ouvre son propre écran.
           */
          systeme(0, 'filter_all', Icons.apps_rounded),
          const SizedBox(width: 8),
          systeme(3, 'filter_unread', Icons.mail_outline_rounded),
          const SizedBox(width: 8),
          systeme(2, 'filter_groups', Icons.groups_outlined),
          for (final l in listes) ...[
            const SizedBox(width: 8),
            _puceListe(l, sombre),
          ],
          const SizedBox(width: 8),
          _boutonNouvelleListe(),
        ],
      ),
    );
  }

  /// « + » en fin de rangée : crée une liste sans quitter l'accueil.
  ///
  /// ⚠️ La rangée se remet à jour toute seule — `ouvrirCreationListe` rafraîchit
  /// `SonneriesDeListes`, dont cet écran est un `watch`. Pas de `setState` ici.
  Widget _boutonNouvelleListe() {
    final muted2 =
        themed(context, light: AlanyaColors.grey500, dark: AlanyaColors.craie2);
    return Tooltip(
      message: tr(context, 'list_new'),
      child: InkWell(
        onTap: () => ouvrirCreationListe(context),
        customBorder: const CircleBorder(),
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: faintOf(context, Colors.black38)),
          ),
          child: Icon(Icons.add_rounded, size: 18, color: muted2),
        ),
      ),
    );
  }

  /*
   * 🔴 APPUI LONG SUR UNE LISTE (18/11/2026, demande du user) : ajouter et
   * supprimer, sans passer par Paramètres › Listes de contacts.
   *
   * La règle métier tient en une phrase : UNE LISTE NE CONTIENT QUE DES
   * PERSONNES. Un groupe n'y entre jamais (`estDansListe` rend faux pour un
   * groupe). D'où les deux ajouts offerts :
   *   - « Ajouter des contacts » : les membres de la liste ;
   *   - « Créer un groupe avec ces contacts » : un nouveau groupe, membres de
   *     la liste déjà cochés — l'ajout d'un groupe qui a un sens ici.
   * La suppression reprend celle de l'écran des listes, et n'est pas offerte
   * pour les quatre listes créées d'office (le serveur la refuse).
   *
   * ⚠️ HORS LIGNE, RIEN QUI ÉCRIVE : la liste est une copie de l'appareil.
   */
  Future<void> _menuListe(ListeContacts l) async {
    HapticFeedback.selectionClick();
    final choix = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(l.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(ctx).textTheme.titleMedium),
          ),
          ListTile(
            leading: const Icon(Icons.person_add_alt_1_outlined),
            title: Text(tr(ctx, 'liste_ajouter_contacts')),
            onTap: () => Navigator.pop(ctx, 'contacts'),
          ),
          ListTile(
            leading: const Icon(Icons.group_add_outlined),
            title: Text(tr(ctx, 'liste_creer_groupe')),
            subtitle: l.members.isEmpty ? Text(tr(ctx, 'list_no_members')) : null,
            enabled: l.members.isNotEmpty,
            onTap: () => Navigator.pop(ctx, 'groupe'),
          ),
          if (!l.estParDefaut)
            ListTile(
              leading: Icon(Icons.delete_outline, color: Theme.of(ctx).colorScheme.error),
              title: Text(tr(ctx, 'liste_supprimer'),
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
              onTap: () => Navigator.pop(ctx, 'supprimer'),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (choix == null || !mounted) return;
    switch (choix) {
      case 'contacts':
        await ContactListsScreen.modifierListe(context, l);
      case 'groupe':
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => NewGroupScreen(
            numerosInitiaux: [for (final m in l.members) m.publicNumber],
            nomInitial: l.name,
          ),
        ));
        if (mounted) _refresh();
      case 'supprimer':
        if (await ContactListsScreen.supprimerListe(context, l) &&
            mounted &&
            _listeActive == l.id) {
          setState(() => _listeActive = null);
        }
    }
  }

  Widget _puceListe(ListeContacts l, bool sombre) {
    final actif = l.id == _listeActive;
    final teinte = couleurDeListe(l.color, sombre: sombre);
    return GestureDetector(
      onLongPress: () => _menuListe(l),
      child: FilterChip(
      selected: actif,
      // Même raison que pour les puces système : la coche mangerait le point
      // coloré, qui est justement ce qui identifie la liste.
      showCheckmark: false,
      // ⚠️ LA SÉLECTION PREND LA COULEUR DE LA LISTE, et retombe sur le ton du
      // thème quand aucune n'a été choisie. `couleurDeListe` rend déjà la
      // variante qui convient au mode courant : rien n'est à décider ici, et le
      // mode clair n'est pas touché.
      selectedColor: teinte?.withValues(alpha: sombre ? 0.22 : 0.14),
      side: actif && teinte != null
          ? BorderSide(color: teinte.withValues(alpha: 0.55))
          : null,
      // Un second appui sur la liste active la RETIRE, et ramène à « Tous ».
      // C'est le geste attendu, et il évite de chercher un bouton de sortie.
      onSelected: (_) => setState(() {
        _listeActive = actif ? null : l.id;
        // La liste REMPLACE le filtre système, elle ne s'y ajoute pas : deux
        // sélections visibles au même niveau ne doivent pas se combiner en
        // secret.
        if (!actif) _tabFilter = 0;
      }),
      avatar: Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          // Sans couleur choisie, un CONTOUR vide plutôt qu'un point couleur
          // d'accent — repris du web : un point coloré ferait croire à une
          // teinte qui n'a pas été choisie.
          color: teinte,
          border: teinte == null
              ? Border.all(color: faintOf(context, Colors.black38))
              : null,
        ),
      ),
      label: Text(l.name, style: const TextStyle(fontSize: 13)),
      ),
    );
  }

  /// Carte d'identité de l'utilisateur : avatar, nom, Alanya ID.
  ///
  /// Extraite du `build` pour partager sa ligne avec le bouton « Saisir ID ».
  /// La marge droite tombe de 12 à 8 : l'écart avec le bouton est repris par le
  /// `SizedBox` de la ligne, sinon les deux se toucheraient.
  ///
  /// Appui : l'écran Profil. Appui long : copie l'Alanya ID (demande du user,
  /// 28/09/2026). Toute la carte réagit, photo comprise — la photo ouvrait sa
  /// visionneuse, un second geste au même endroit qui aurait rendu le premier
  /// imprévisible ; on la change et on la voit désormais depuis le profil.
  Widget _carteProfil(BuildContext context, AuthUser user) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 8, 0),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const ProfileScreen()),
          ),
          onLongPress: () {
            // L'ID brut, sans espaces : c'est ce que « Saisir ID » attend.
            Clipboard.setData(ClipboardData(text: user.publicNumber));
            HapticFeedback.selectionClick();
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(tr(context, 'alanya_number_copied'))));
          },
          child: _contenuCarteProfil(context, user),
        ),
      ),
    );
  }

  Widget _contenuCarteProfil(BuildContext context, AuthUser user) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: themed(context,
            light: Colors.white, dark: surfacesOf(context).surface),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: themed(context,
                light: AlanyaColors.grey200, dark: AlanyaColors.ligne),
            width: 0.5),
      ),
      child: Row(
        children: [
          // Toucher sa photo l'affiche (01/11/2026, demande du user).
          AvatarCircle(
            name: user.nom ?? user.pseudo ?? "?",
            avatarUrl: user.avatarUrl,
            radius: 22,
            backgroundColor: AlanyaColors.terracotta,
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => AvatarViewerScreen(
                name: user.nom ?? user.pseudo ?? "?",
                avatarUrl: user.avatarUrl,
              ),
            )),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // La carte identifie l'utilisateur par son nom. `nom` est
                // nullable : repli sur le pseudo pour les comptes qui
                // n'en ont pas encore, plutôt qu'un « Moi » anonyme.
                Text(user.nom ?? user.pseudo ?? tr(context, 'home_me'),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                Text(
                    tr(context, 'home_alanya_id',
                        {'id': formatAlanyaId(user.publicNumber)}),
                    style: TextStyle(
                        color: alanyaIdOf(context, Colors.black54),
                        fontSize: 13)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Bouton « Saisir ID » : ouvre le clavier d'appel, exactement comme le
  /// bouton de l'écran Appels. Même symbole des deux côtés — ici avec son
  /// libellé, là-bas sans.
  ///
  /// Sa hauteur n'est pas fixée : l'`IntrinsicHeight` de la ligne l'étire sur
  /// celle de la carte de profil. La marge haute reprend celle de la carte,
  /// pour que les deux blocs commencent au même niveau.
  Widget _boutonSaisirId(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      // Fond plein dans le vert du logotype, identique sur les quatre thèmes :
      // c'est la couleur de la marque, elle ne doit pas dériver. Icône et
      // libellé passent au blanc — sur #098084 le contraste est de 4,74:1,
      // au-dessus du seuil de lisibilité. Plus de bordure : elle n'avait de
      // sens que sur le fond clair d'origine.
      child: Material(
        color: AlanyaColors.logoVert,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const DialerScreen()),
          ),
          // Tout le contenu est littéral depuis que les couleurs ne dépendent
          // plus du thème : le sous-arbre entier devient constant, donc
          // construit une seule fois.
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.phone, color: Colors.white, size: 24),
                const SizedBox(height: 2),
                Text(
                  tr(context, 'home_enter_id'),
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildList() {
    final muted =
        themed(context, light: Colors.black54, dark: AlanyaColors.craie2);
    final muted2 =
        themed(context, light: AlanyaColors.grey500, dark: AlanyaColors.craie2);
    // Rien encore sur ce téléphone : un squelette, pas une roue.
    if (_convs == null && !_error) return const SqueletteListe();
    if (_error) {
      return ListView(children: [
        const SizedBox(height: 80),
        Center(child: Text(tr(context, 'home_load_error'))),
      ]);
    }
    final allConvs = _convs ?? [];
    // Les cinq filtres système, dans l'ordre de la rangée.
    //
    // ⚠️ « Archivés » NE PUISE PAS DANS LA MÊME SOURCE : `_convs` ne porte que
    // les conversations actives — le serveur les rend séparément
    // (`?archived=true`), et `_archivedConvs` les tient. Les chercher dans
    // `allConvs` aurait rendu un écran vide, sans erreur pour l'expliquer.
    //
    // ⚠️ Les archivées se chargent EN TÂCHE DE FOND, après le premier rendu :
    // `null` vaut « pas encore là », et rendre une liste vide est ici la bonne
    // réponse — le message « aucune conversation » s'affichera une fraction de
    // seconde plutôt qu'une erreur.
    final List<Conversation> parOnglet;
    switch (_tabFilter) {
      case 1:
        // « Discussions » : les échanges à deux, par opposition aux groupes.
        parOnglet = allConvs.where((c) => !c.isGroup).toList();
        break;
      case 2:
        parOnglet = allConvs.where((c) => c.isGroup).toList();
        break;
      case 3:
        parOnglet = allConvs.where((c) => c.unread > 0).toList();
        break;
      case 4:
        parOnglet = _archivedConvs ?? const <Conversation>[];
        break;
      default:
        parOnglet = allConvs;
    }
    // La liste s'applique APRÈS le filtre système, jamais à sa place : les deux
    // répondent à des questions différentes et se cumulent naturellement.
    final baseConvs = _appliqueListe(parOnglet);
    if (baseConvs.isEmpty) {
      final archives = _archivedConvs?.length ?? 0;
      return ListView(children: [
        // Tout archivé : la ligne reste, sinon les archives seraient
        // introuvables.
        if (_ligneArchives(archives)) _tuileArchives(archives, muted2),
        const SizedBox(height: 100),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              tr(context, 'home_no_chats'),
              textAlign: TextAlign.center,
              style: TextStyle(color: muted),
            ),
          ),
        ),
      ]);
    }

    // Filtre les conversations selon la recherche (WhatsApp-like)
    final moi = context.read<AuthController>().user?.id;
    final convs = _searchQuery.isEmpty
        ? baseConvs
        : baseConvs.where((c) {
            // Le nom donné se cherche aussi : c'est celui qu'on a en tête.
            final title = (c.titreAffiche(moi) ?? '').toLowerCase();
            if (title.contains(_searchQuery)) return true;
            // Cherche dans les numéros des membres
            for (final m in c.members) {
              if (m.publicNumber.toLowerCase().contains(_searchQuery))
                return true;
            }
            // Cherche dans le dernier message
            final content = (c.lastMessage?.content ?? '').toLowerCase();
            if (content.contains(_searchQuery)) return true;
            return false;
          }).toList();

    if (convs.isEmpty && _searchQuery.isNotEmpty) {
      return ListView(children: [
        const SizedBox(height: 80),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search_off,
                  size: 48,
                  color: themed(context,
                      light: AlanyaColors.grey300, dark: AlanyaColors.craie2)),
              const SizedBox(height: 12),
              Text(
                tr(context, 'home_no_results', {'q': _searchQuery}),
                style: TextStyle(color: muted2),
              ),
            ],
          ),
        ),
      ]);
    }

    // WhatsApp-style : section archivées en haut si présentes
    final archivedCount = _archivedConvs?.length ?? 0;

    return ListView(
      children: [
        // Bouton tr(context, 'home_archived') style WhatsApp
        // ⚠️ Masquée sous le filtre « Archivés » : proposer d'ouvrir les
        // archivées alors qu'on les a sous les yeux n'aurait rien voulu dire.
        if (_ligneArchives(archivedCount)) _tuileArchives(archivedCount, muted2),
        if (_ligneArchives(archivedCount)) const Divider(height: 1),
        // Liste des conversations
        ...convs.map((c) => _tile(c)),
      ],
    );
  }

  /// La ligne « Archivées (N) » en tête de « Toutes ».
  Widget _tuileArchives(int archivedCount, Color muted2) => ListTile(
            leading: Icon(Icons.archive_outlined, color: muted2, size: 24),
            title: Text(
              tr(context, 'home_archived'),
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: muted2,
                fontSize: 15,
              ),
            ),
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: AlanyaColors.terracotta.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                "$archivedCount",
                style: const TextStyle(
                  color: AlanyaColors.terracotta,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ),
            onTap: _showArchived,
          );

  /// L'aperçu d'un message, avec ses `@mentions` en gras.
  ///
  /// 🔴 ICI ON DÉTECTE LES MENTIONS AU MOTIF, contrairement à la bulle de
  /// discussion qui s'appuie sur la liste portée par le message. La raison est
  /// dans la charge : la liste des conversations ne reçoit QUE le texte du
  /// dernier message (`lastMessage`), jamais ses mentions. Les faire remonter
  /// demanderait de charger, pour chaque conversation, les mentions d'un
  /// message qu'on ne montre qu'en résumé.
  ///
  /// ⚠️ CE QUE CE CHOIX ACCEPTE : un `@` écrit à la main se met en gras ici
  /// alors qu'il ne désigne personne. C'est une différence de STYLE dans un
  /// aperçu d'une ligne — aucune notification, aucun compte visé n'en dépend.
  /// Le `@` doit tout de même ouvrir un mot, ce qui écarte les adresses
  /// électroniques.
  List<InlineSpan> _spansApercuAvecMentions(String texte, TextStyle base) {
    final motif = RegExp(r'(^|\s)(@[^\s@]{1,40})');
    final taille = base.fontSize ?? 12;
    if (!motif.hasMatch(texte)) return spansWhatsApp(texte, tailleBase: taille);

    final spans = <InlineSpan>[];
    var position = 0;
    for (final m in motif.allMatches(texte)) {
      final debutMention = m.start + m.group(1)!.length;
      if (debutMention > position) {
        spans.addAll(spansWhatsApp(texte.substring(position, debutMention),
            tailleBase: taille));
      }
      spans.add(TextSpan(
        text: m.group(2),
        style: base.copyWith(fontWeight: FontWeight.w700),
      ));
      position = m.end;
    }
    if (position < texte.length) {
      spans.addAll(spansWhatsApp(texte.substring(position), tailleBase: taille));
    }
    return spans;
  }

  /*
   * 🔴 L'ANNEAU DE STATUT DANS LA LISTE DES DISCUSSIONS (01/11/2026, repris
   * d'Alanya). Un contact qui a des statuts porte l'anneau segmenté de
   * l'onglet Statuts — vert ce qui reste à voir, sable ce qui est vu.
   *
   * UN TOUCHER SUR LA PHOTO (demande du user, 01/11/2026) :
   *   - pas de statut → sa photo de profil ;
   *   - des statuts pas encore vus → les statuts ;
   *   - des statuts déjà vus → on demande : le statut ou la photo ?
   *
   * ⚠️ LA PLACE EST LA MÊME AVEC OU SANS ANNEAU : sinon les noms ne seraient
   * plus alignés d'une ligne à l'autre.
   */
  Widget _avatarAvecStatuts(String? userId, String title, String? avatarUrl) {
    final avatar = AvatarCircle(
      name: title,
      avatarUrl: avatarUrl,
      radius: 22,
      backgroundColor: AlanyaColors.gold,
    );
    return ListenableBuilder(
      listenable: StatutsEnDirect.instance,
      builder: (context, _) {
        final groupe = StatutsEnDirect.instance.groupeDe(userId);
        void voirPhoto() => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => AvatarViewerScreen(name: title, avatarUrl: avatarUrl),
            ));
        if (groupe == null) {
          // Un groupe garde son geste d'avant : le toucher ouvre la discussion.
          if (userId == null) {
            return Padding(padding: const EdgeInsets.all(3), child: avatar);
          }
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: voirPhoto,
            child: Padding(padding: const EdgeInsets.all(3), child: avatar),
          );
        }
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () async {
            if (groupe.hasUnviewed) {
              await ouvrirStatutsDe(context, groupe);
              return;
            }
            final choix = await showModalBottomSheet<String>(
              context: context,
              builder: (ctx) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  ListTile(
                    leading: const Icon(Icons.donut_large_rounded),
                    title: Text(tr(ctx, 'avatar_view_status')),
                    onTap: () => Navigator.of(ctx).pop('statut'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.account_circle_outlined),
                    title: Text(tr(ctx, 'avatar_view_profile_photo')),
                    onTap: () => Navigator.of(ctx).pop('photo'),
                  ),
                ]),
              ),
            );
            if (!context.mounted) return;
            if (choix == 'statut') {
              await ouvrirStatutsDe(context, groupe);
            } else if (choix == 'photo') {
              voirPhoto();
            }
          },
          child: AnneauStatuts(
            vus: groupe.statuses.map((s) => s.viewed).toList(),
            couleurNonVu:
                isDark ? AlanyaColors.terracottaNuit : AlanyaColors.forest,
            couleurVu: isDark ? AlanyaColors.ligne : AlanyaColors.sand,
            epaisseur: 2,
            ecart: 1,
            child: avatar,
          ),
        );
      },
    );
  }

  Widget _tile(Conversation c) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final last = c.lastMessage;
    // Le serveur fournit désormais `lastCall` avec la conversation. La table
    // locale ne sert plus qu'à deux choses : recevoir les appels poussés en
    // temps réel entre deux chargements, et servir de repli face à un serveur
    // qui n'envoie pas encore le champ. Elle prime quand elle a une entrée,
    // étant par construction plus fraîche.
    final lastCall = _lastCallPerConv[c.id] ?? c.lastCall;

    // Détermine si l'appel est plus récent que le dernier message
    bool useCallPreview = false;
    if (lastCall != null) {
      if (last == null) {
        useCallPreview = true;
      } else {
        // Compare dates : si l'appel est après le dernier message, on affiche l'appel
        try {
          if (lastCall.startedAt.isAfter(last.createdAt)) {
            useCallPreview = true;
          }
        } catch (_) {}
      }
    }

    // Libellés pour les types non-texte.
    //
    // 🔴 `apercuMessage` et non une liste de cas locale (18/08/2026). Le
    // `default:` d'origine rendait `last.content`, c'est-à-dire la charge JSON
    // BRUTE d'un CONTACT ou d'une LOCATION — le défaut signalé par le user,
    // identique à celui de la barre de réponse. La règle vit désormais dans
    // `message_payload.dart`, seul endroit qui décide de cet aperçu pour les
    // quatre écrans qui l'affichent.
    //
    // ⚠️ `LastMessage` ne porte PAS le média, donc pas de nom de fichier ici :
    // un document apparaît en « 📎 Fichier », ou avec sa légende s'il en a une.
    // L'ajouter demanderait de le faire remonter par l'API des conversations.
    String typeLabel() {
      if (last == null) return "—";
      /*
       * 🔴 UN MESSAGE SYSTÈME PORTE DU JSON, et la liste l'affichait tel quel :
       * le serveur recopie la charge `{"code":"member_added",…}` dans
       * `conversation.lastMessage`, parce que la phrase dépend de la langue du
       * lecteur et ne peut donc pas être figée en base.
       *
       * Le fil de discussion compose déjà cette phrase ; la liste doit passer
       * par le MÊME composeur, sans quoi le défaut reste visible à l'endroit le
       * plus regardé de l'application.
       */
      /*
       * ⚠️ ON RECONNAÎT L'AVIS À SA CHARGE, PAS À SON TYPE — et c'est ce qui
       * manquait (défaut signalé le 01/09/2026 : le JSON s'affichait encore).
       *
       * La liste reçoit le type du dernier message sous forme de NOMBRE
       * (`lastMessageType`), et le serveur range tout ce qui n'est ni texte ni
       * média sous le 2, que `_typeToString` traduit par « FILE ». Un avis
       * système arrive donc étiqueté « FILE » : le test `type == "SYSTEM"` ne
       * pouvait jamais se déclencher.
       *
       * `estAvisSysteme` regarde le contenu : `{"code": …}` et rien d'autre.
       * Un CONTACT ou une LOCATION porte aussi du JSON, mais sans clé `code` —
       * ils gardent donc leur aperçu habituel.
       */
      if (estAvisSysteme(last.content)) {
        return composerMessageSysteme(
          context,
          last.content,
          context.read<AuthController>().user?.id,
          auteurId: last.senderId,
        );
      }

      /*
       * 🔴 LA COLONNE EST DÉJÀ DÉCORÉE — ON L'AFFICHE TELLE QUELLE.
       *
       * Défaut signalé sur device le 04/09/2026 : « deux icônes avant
       * Photo/Vidéo ». `conversation.lastMessage` contient DÉJÀ le libellé
       * complet, emoji compris — c'est `apercuMessage` qui l'y écrit, côté
       * SERVEUR, et la colonne est faite pour être lue telle quelle par les
       * trois clients (dont l'application de l'équipe, qu'on ne recompile
       * pas). La redécorer ici donnait « 📷 📷 Photo ».
       *
       * ⚠️ CE N'ÉTAIT PAS UNE QUESTION DE NOMBRE DE MÉDIAS, contrairement à ce
       * que le symptôme laissait croire : c'est qui a ÉCRIT la ligne. Relevé en
       * production — `lastMessage` vaut « 📷 Ok » sur les lignes récentes et
       * « Ok » sur une ligne antérieure au 18/08/2026, quand la colonne
       * recevait encore le texte brut. Les anciennes n'avaient qu'une icône,
       * les récentes deux. Elles se corrigent d'elles-mêmes au message suivant.
       *
       * 🚫 NE PAS APPLIQUER CE RAISONNEMENT AUX TROIS AUTRES ÉCRANS qui
       * affichent un aperçu (citation d'une réponse, bandeau du message
       * épinglé, barre du composeur) : eux reçoivent le contenu BRUT d'un
       * message et doivent continuer de passer par `apercuMessage`.
       */
      final libelle = last.content?.trim() ?? "";
      if (libelle.isNotEmpty) return libelle;
      // Colonne vide : on retombe sur la règle commune, qui sait nommer un
      // média sans légende.
      return apercuMessage(last.type, last.content);
    }

    /*
     * Groupe : « Awa : » devant l'aperçu, le nom de qui a écrit le dernier
     * message — « Vous : » si c'est moi.
     *
     * 🐛 ON PRÉFIXAIT LE NOMBRE DE MEMBRES (« 12 membres · Ok ») : signalé par
     * le user le 18/10/2026, le nombre se lit déjà sur la pastille de l'avatar,
     * et c'est l'auteur qu'on cherche des yeux dans une liste de groupes.
     *
     * Rien devant un avis système (« Awa a ajouté Paul » nomme déjà les
     * siens), ni pour un auteur sorti du groupe dont on n'a plus le nom :
     * mieux vaut pas de nom qu'un numéro brut.
     */
    String prefixeAuteur() {
      if (!c.isGroup || last == null || estAvisSysteme(last.content)) return '';
      final moi = context.read<AuthController>().user?.id;
      final nom = last.senderId == moi
          ? tr(context, 'you')
          : c.memberNames[last.senderId];
      return (nom == null || nom.isEmpty)
          ? ''
          : tr(context, 'group_author_prefix', {'nom': nom});
    }

    // Construit l'aperçu formaté : si TEXT on affiche en formaté (sans *),
    // sinon libellé simple. Pour les groupes on préfixe avec l'auteur.
    // Si un appel est plus récent, on affiche le statut d'appel façon WhatsApp.
    Widget buildPreview({required TextStyle? style}) {
      final baseStyle = style ??
          TextStyle(
            fontSize: 13,
            color: themed(context,
                light: AlanyaColors.grey600, dark: AlanyaColors.craie2),
          );

      // Quelqu'un écrit dans cette discussion (14/11/2026, comme l'application
      // de référence) : l'aperçu cède la place aux trois points et au nom.
      final ecrit = _ecrivent[c.id];
      if (ecrit != null) {
        final accent = isDark ? AlanyaColors.indigoLight : AlanyaColors.forest;
        String libelle = tr(context, 'typing_hint');
        if (c.isGroup) {
          final membre = c.members.where((m) => m.id == ecrit.uid).firstOrNull;
          final nom = membre == null
              ? null
              : NomsDonnes.nomPour(membre.id, membre.pseudo ?? membre.publicNumber);
          if (nom != null && nom.trim().isNotEmpty) {
            libelle = tr(context, 'typing_name_hint', {'nom': nom.trim()});
          }
        }
        return Row(children: [
          TypingDots(color: accent, dotSize: 5, amplitude: 3),
          const SizedBox(width: 8),
          Expanded(
            child: Text('$libelle…',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: baseStyle.copyWith(
                    color: accent, fontStyle: FontStyle.italic, fontWeight: FontWeight.w500)),
          ),
        ]);
      }

      // Si on doit afficher l'appel comme dernier événement (WhatsApp-like)
      if (useCallPreview && lastCall != null) {
        final callStatus = _preciseCallStatus(lastCall);
        final icon = _callIconFor(lastCall);
        final time = _formatDateTimeShort(lastCall.startedAt);
        final color = _callColorFor(lastCall, context);
        return Row(
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                "$callStatus · $time",
                style: baseStyle.copyWith(
                  color: color,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );
      }

      if (last == null) {
        return Text("—",
            style: baseStyle, maxLines: 1, overflow: TextOverflow.ellipsis);
      }
      final isText = last.type == "TEXT" && (last.content?.isNotEmpty ?? false);
      if (!isText) {
        final full = prefixeAuteur() + typeLabel();
        return Text(full,
            style: baseStyle, maxLines: 1, overflow: TextOverflow.ellipsis);
      }
      // TEXT formaté
      final raw = last.content!.trim();
      // Coupe à 120 char pour ne pas surcharger le ListTile avec un pavé
      final trimmed = raw.length > 120 ? "${raw.substring(0, 120)}…" : raw;
      final spans = _spansApercuAvecMentions(trimmed, baseStyle);
      final prefix = prefixeAuteur();
      if (prefix.isNotEmpty) {
        return Text.rich(
          TextSpan(
            style: baseStyle,
            children: [
              TextSpan(text: prefix),
              ...spans,
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
      }
      return Text.rich(
        TextSpan(style: baseStyle, children: spans),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    final myId = context.read<AuthController>().user?.id;
    // En tête-à-tête, le nom que J'AI donné à l'autre (`NomsDonnes`).
    final title = c.titreAffiche(myId) ?? tr(context, 'chat_untitled');
    final other = c.isGroup
        ? null
        : c.members.firstWhere(
            (m) => m.id != myId,
            orElse: () =>
                c.members.isNotEmpty ? c.members.first : c.members.first,
          );

    final subtitleStyle = TextStyle(
      fontSize: 13,
      color: themed(context,
          light: AlanyaColors.grey600, dark: AlanyaColors.craie2),
    );

    return ListTile(
      leading: isSelecting
          ? selectCheckbox(c.id)
          : (c.isGroup
              /*
               * 🐛 LA PHOTO DU GROUPE ÉTAIT IGNORÉE (user, 03/10/2026 :
               * « aligne sur le web »). Le serveur l'envoie dans `avatarUrl`,
               * l'écran dessinait toujours la même icône. Comme le web : la
               * photo, ou les initiales du nom, et une pastille du nombre de
               * membres en bas à droite (`.group-stack`).
               */
              ? SizedBox(
                  width: 46,
                  height: 46,
                  child: Stack(clipBehavior: Clip.none, children: [
                    AvatarCircle(
                      name: title,
                      avatarUrl: c.avatarUrl,
                      radius: 22,
                      // Nuit : l'indigo porte l'identité (avatars, groupes).
                      backgroundColor:
                          isDark ? AlanyaColors.indigo : AlanyaColors.forest,
                      textColor: Colors.white,
                    ),
                    Positioned(
                      right: -3,
                      bottom: -2,
                      child: Container(
                        constraints:
                            const BoxConstraints(minWidth: 20, minHeight: 20),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: isDark
                              ? AlanyaColors.craie2
                              : AlanyaColors.grey200,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: Theme.of(context).scaffoldBackgroundColor,
                              width: 2),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          c.members.isEmpty ? '+' : '${c.members.length}',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            color: isDark
                                ? const Color(0xFF140A06)
                                : AlanyaColors.grey600,
                          ),
                        ),
                      ),
                    ),
                  ]),
                )
              : _avatarAvecStatuts(other?.id, title, c.avatarUrl)),
      title: Row(
        children: [
          Flexible(
            child: Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          // Badge décidé par le serveur : l'application le dessine tel quel.
          if (c.badgeAffiche != null) BadgeCompteWidget(c.badgeAffiche!),
          // Étiquette « Groupe », comme le web : à côté du nom, discrète.
          if (c.isGroup)
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: isDark ? AlanyaColors.indigo : AlanyaColors.grey200,
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                tr(context, 'group_label'),
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w500,
                  color: isDark ? AlanyaColors.craie2 : AlanyaColors.grey600,
                ),
              ),
            ),
          const Spacer(),
          // F8 : badge épinglé
          if (c.isPinned)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Icon(Icons.push_pin,
                  size: 14,
                  color: isDark ? AlanyaColors.craie2 : AlanyaColors.grey400),
            ),
          // Cloche barrée : sans elle, une conversation en sourdine ne se
          // distingue en rien d'une conversation où personne n'écrit. C'est le
          // seul endroit où l'on peut s'en apercevoir sans ouvrir le menu.
          if (c.sourdine)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Icon(Icons.notifications_off,
                  size: 14,
                  color: isDark ? AlanyaColors.craie2 : AlanyaColors.grey400),
            ),
        ],
      ),
      subtitle: buildPreview(style: subtitleStyle),
      trailing: isSelecting
          ? null
          : (c.unread > 0
              // Modèle Nuit : le non-lu est un accent terre cuite sur texte sombre.
              ? CircleAvatar(
                  radius: 11,
                  backgroundColor: isDark
                      ? AlanyaColors.terracottaNuit
                      : AlanyaColors.forest,
                  child: Text("${c.unread}",
                      style: TextStyle(
                        color: isDark ? const Color(0xFF140A06) : Colors.white,
                        fontSize: 12,
                      )),
                )
              : null),
      onLongPress: isSelecting ? null : () => _showConversationOptions(c),
      onTap: () async {
        if (isSelecting) {
          toggleSelect(c.id);
          return;
        }
        // Un appel en cours sur cette conversation ramene a son ecran : la
        // ligne affiche « En cours », appuyer dessus doit y conduire.
        if (ouvrirSiAppelEnCours(context, lastCall?.id)) return;
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ChatScreen(
              convId: c.id,
              title: title,
              isGroup: c.isGroup,
              memberNames: c.memberNames,
              avatarUrl: c.avatarUrl,
              otherUserId: other?.id,
              otherPublicNumber: other?.publicNumber,
              otherIsOnline: other?.isOnline ?? 0,
              otherLastSeen: other?.lastSeen,
            ),
          ),
        );
        _refresh();
      },
    );
  }

  /// Menu contextuel d'une conversation (long press).
  void _showConversationOptions(Conversation c) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(c.titreAffiche(context.read<AuthController>().user?.id) ?? tr(context, 'chat_untitled'),
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold)),
            ),
            const Divider(height: 1),
            ListTile(
              leading: Icon(
                c.isPinned ? Icons.push_pin_outlined : Icons.push_pin,
                color: AlanyaColors.terracotta,
              ),
              title: Text(c.isPinned ? tr(context, 'unpin') : tr(context, 'pin')),
              onTap: () async {
                Navigator.pop(ctx);
                await context
                    .read<ChatRepository>()
                    .pinConversation(c.id, !c.isPinned);
                _load();
              },
            ),
            /*
             * SOURDINE — rattrapage du web (31/08/2026).
             *
             * ⚠️ ÊTRE EN SOURDINE, C'EST NE PAS ÊTRE DÉRANGÉ, pas cesser de
             * recevoir : le serveur écarte le destinataire de la POUSSÉE, mais
             * les messages arrivent, le compteur monte et le temps réel
             * continue. Le libellé le dit — « notifications », pas
             * « conversation ».
             *
             * L'état affiché est CELUI QUE REND LE SERVEUR, jamais celui qu'on
             * espérait : c'est le défaut exact que le web venait de corriger,
             * un interrupteur qui basculait localement et n'envoyait rien.
             */
            ListTile(
              leading: Icon(
                c.sourdine
                    ? Icons.notifications_active_outlined
                    : Icons.notifications_off_outlined,
                color: AlanyaColors.terracotta,
              ),
              title: Text(c.sourdine
                  ? tr(context, 'unmute')
                  : tr(context, 'mute')),
              /*
               * 8 HEURES, UNE SEMAINE OU TOUJOURS — et « mentions seulement »
               * en groupe (01/11/2026, repris d'Alanya2026). La feuille rend
               * l'état retenu par le serveur à chaque changement.
               */
              onTap: () {
                Navigator.pop(ctx);
                FeuilleSourdine.ouvrir(
                  context,
                  convId: c.id,
                  enGroupe: c.isGroup,
                  actuel: EtatSourdine(
                    sourdine: c.sourdine,
                    jusqua: c.sourdineJusqua,
                    mentionsSeulement: c.mentionsSeulement,
                  ),
                  onChange: (e) {
                    if (!mounted) return;
                    // Mise à jour en place : recharger toute la liste ferait
                    // clignoter l'écran, et le serveur vient de dire l'état.
                    setState(() {
                      final liste = _convs;
                      if (liste == null) return;
                      final i = liste.indexWhere((x) => x.id == c.id);
                      if (i >= 0) {
                        liste[i] = liste[i].copieAvecEtatSourdine(
                          sourdine: e.sourdine,
                          jusqua: e.jusqua,
                          mentionsSeulement: e.mentionsSeulement,
                        );
                      }
                    });
                  },
                );
              },
            ),
            ListTile(
              leading: Icon(
                c.isArchived ? Icons.unarchive : Icons.archive_outlined,
                color: AlanyaColors.chocolate,
              ),
              title: Text(c.isArchived ? tr(context, 'home_unarchive') : tr(context, 'archive')),
              onTap: () {
                Navigator.pop(ctx);
                _archiver(c, !c.isArchived);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title:
                  Text(tr(context, 'delete'), style: const TextStyle(color: Colors.red)),
              onTap: () async {
                Navigator.pop(ctx);
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: Text(tr(context, 'home_delete_conversation_q')),
                    content: Text(tr(context, 'suppr_pour_vous_d')),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: Text(tr(context, 'cancel'))),
                      TextButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: Text(tr(context, 'delete'),
                              style: const TextStyle(color: Colors.red))),
                    ],
                  ),
                );
                if (ok == true) {
                  await context.read<ChatRepository>().deleteConversation(c.id);
                  _load();
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  /// La ligne « Archivées » : en tête de « Toutes », hors recherche et hors
  /// liste, dès qu'il y a au moins une archivée.
  bool _ligneArchives(int nombre) =>
      nombre > 0 &&
      _searchQuery.isEmpty &&
      _tabFilter == 0 &&
      _listeActive == null;

  /// Les archivées, aussi pour l'écran « Archivées » qui les suit en direct.
  final ValueNotifier<List<Conversation>> _archivesVues = ValueNotifier(const []);

  void _poserArchives(List<Conversation> archives) {
    if (!mounted) return;
    setState(() => _archivedConvs = archives);
    _archivesVues.value = archives;
  }

  /// Les archivées : la copie du téléphone d'abord, puis le serveur.
  Future<void> _chargerArchives() async {
    final repo = context.read<ChatRepository>();
    if (_archivedConvs == null) {
      final copie = await repo.listArchivedEnCache();
      if (copie != null && _archivedConvs == null) _poserArchives(copie);
    }
    try {
      _poserArchives(await repo.listArchived());
    } catch (_) {
      // Hors ligne : la copie reste.
    }
  }

  /// Archive (ou désarchive) [c] : la ligne change de place AUSSITÔT, puis un
  /// message bref permet d'annuler — comme WhatsApp (user, 18/10/2026).
  ///
  /// ⚠️ ÉCHEC DU SERVEUR : la ligne revient où elle était, et on le dit.
  Future<void> _archiver(Conversation c, bool archiver) async {
    final repo = context.read<ChatRepository>();
    final messager = ScaffoldMessenger.of(context);
    final texteFait =
        tr(context, archiver ? 'conv_archived_toast' : 'conv_unarchived_toast');
    final texteAnnuler = tr(context, 'undo_action');
    final texteEchec = tr(context, 'home_server_unreachable');

    void deplacer(bool versArchives) {
      final actives = List<Conversation>.from(_convs ?? const <Conversation>[])
        ..removeWhere((x) => x.id == c.id);
      final archives = List<Conversation>.from(_archivedConvs ?? const <Conversation>[])
        ..removeWhere((x) => x.id == c.id);
      if (versArchives) {
        archives.insert(0, c.copieArchivee(true));
      } else {
        actives.insert(0, c.copieArchivee(false));
        actives.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      }
      setState(() => _convs = actives);
      _poserArchives(archives);
    }

    deplacer(archiver);
    messager.hideCurrentSnackBar();
    messager.showSnackBar(SnackBar(
      content: Text(texteFait),
      duration: const Duration(seconds: 4),
      // 🐛 « ANNULER » NE PARTAIT PAS SEUL (user, 18/10/2026) : depuis
      // Flutter 3.32, un SnackBar avec un bouton reste affiché tant qu'on ne
      // le ferme pas (`persist` vaut vrai dès qu'il y a une action).
      persist: false,
      action: SnackBarAction(
        label: texteAnnuler,
        onPressed: () => _archiver(c.copieArchivee(archiver), !archiver),
      ),
    ));
    try {
      await repo.archiveConversation(c.id, archiver);
    } catch (_) {
      if (!mounted) return;
      deplacer(!archiver);
      messager.hideCurrentSnackBar();
      messager.showSnackBar(SnackBar(content: Text(texteEchec)));
      return;
    }
    if (mounted) unawaited(_load());
  }

  /// Ouvre l'écran des conversations archivées.
  Future<void> _showArchived() async {
    if (_archivedConvs == null || _archivedConvs!.isEmpty) return;
    _archivesVues.value = _archivedConvs!;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => _EcranArchives(
        archives: _archivesVues,
        tuile: (c) => _tile(c),
      ),
    ));
    if (mounted) unawaited(_load());
  }

  Future<void> _deleteSelected() async {
    final count = selectedCount;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr(context, 'home_delete_n_q', {'n': '$count'})),
        // Pour moi seul depuis le 27/11/2026 (route du serveur).
        content: Text(tr(context, 'suppr_pour_vous_d')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr(context, 'cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child:
                  Text(tr(context, 'delete'), style: const TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;

    final repo = context.read<ChatRepository>();
    for (final id in selectedIds) {
      try {
        await repo.deleteConversation(id);
      } catch (_) {}
    }
    clearSelection();
    _load();
  }
}

/// Diamètre de la vignette d'une ligne de statut, anneau compris.
///
/// Il est figé pour que la ligne « Mon statut » ne change pas de largeur selon
/// qu'elle porte l'anneau ou la pastille « + » : sans ça, publier un statut
/// décale toute la liste.
const double _tailleVignetteStatut = 57;

/// Rayon de l'avatar quand il est cerclé — l'anneau occupe le reste.
const double _rayonAvatarCercle = 23;

class _StatusTab extends StatefulWidget {
  const _StatusTab({required this.actif});

  /// Vrai quand c'est CET onglet qu'on regarde. Voir [_StatusTabState].
  final bool actif;

  @override
  State<_StatusTab> createState() => _StatusTabState();
}

class _StatusTabState extends State<_StatusTab> with WidgetsBindingObserver {
  StatusFeed? _feed;
  bool _error = false;

  /// Statuts qui attendent le réseau — voir [_compterAttente].
  int _enAttente = 0;

  /*
   * 🐛 « LES STATUTS PUBLIÉS SUR LE WEB NE SE VOIENT PAS SUR LE TÉLÉPHONE »
   * (un testeur, rapporté le 28/11/2026).
   *
   * LA CAUSE. Cet onglet ne lisait le fil qu'à son `initState`, et
   * l'`IndexedStack` du bas garde les onglets VIVANTS : `initState` ne se
   * rejoue donc jamais de toute la session. Revenir sur l'onglet, ou revenir
   * dans l'application, ne demandait rien au serveur — et le serveur ne
   * prévient pas d'un nouveau statut. Un statut publié depuis le web
   * n'apparaissait qu'après avoir tué et relancé l'application.
   *
   * Le web avait la MÊME MALADIE, dans l'autre sens, corrigée le 27/11 : on
   * reprend ici exactement son remède, pour que les deux se comportent pareil.
   *
   *  - on relit en revenant sur l'onglet (`didUpdateWidget`) ;
   *  - on relit en revenant au premier plan (`resumed`) ;
   *  - et chaque minute tant que l'onglet est devant.
   *
   * ⚠️ LE MINUTEUR NE TOURNE QUE DEVANT. Un onglet caché, ou une application
   * en arrière-plan, n'interroge plus rien : ce serait de la batterie et des
   * données pour une liste que personne ne regarde.
   */
  Timer? _minuteur;

  /// Entre deux relectures automatiques. La même minute que sur le web.
  static const Duration _intervalle = Duration(minutes: 1);

  void _reglerMinuteur() {
    _minuteur?.cancel();
    _minuteur = null;
    if (!widget.actif) return;
    _minuteur = Timer.periodic(_intervalle, (_) {
      if (mounted) unawaited(_load(silencieux: true));
    });
  }

  @override
  void didUpdateWidget(_StatusTab ancien) {
    super.didUpdateWidget(ancien);
    if (ancien.actif == widget.actif) return;
    // On vient d'arriver sur l'onglet : la liste peut avoir des heures.
    if (widget.actif) unawaited(_load(silencieux: true));
    _reglerMinuteur();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      // En arrière-plan, plus une seule requête : ni minuteur, ni relecture.
      _minuteur?.cancel();
      _minuteur = null;
      return;
    }
    if (widget.actif) unawaited(_load(silencieux: true));
    // Un statut a pu partir, ou se mettre en attente, pendant que l'écran
    // était éteint : la publication se poursuit hors de l'application.
    unawaited(_compterAttente());
    _reglerMinuteur();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _reglerMinuteur();
    // La publication continue APRÈS la fermeture de l'écran de composition, et
    // même après la sortie de l'application : la liste ne peut donc pas se
    // contenter de se recharger au retour de cet écran. Le publieur la prévient.
    PublicationStatuts.instance.surPublication = () {
      if (mounted) _load();
    };
    // Un statut qui se met à attendre le réseau — ou qui repart — change le
    // compte affiché, sans rien changer au fil lui-même.
    PublicationStatuts.instance.surAttente = _compterAttente;
    _compterAttente();
  }

  /// Combien de statuts attendent le réseau.
  ///
  /// ⚠️ UN COMPTE, PAS UNE VIGNETTE FANTÔME dans « Mon statut ». Un statut en
  /// attente n'existe encore nulle part côté serveur : l'insérer dans le fil
  /// obligerait à lui inventer un identifiant, une expiration et un compteur de
  /// vues qu'il n'a pas. Un compte dit la même chose sans mentir sur ce qui
  /// existe.
  Future<void> _compterAttente() async {
    final n = await StatutsPersistes.compter();
    if (mounted && n != _enAttente) setState(() => _enAttente = n);
  }

  @override
  void dispose() {
    _minuteur?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    PublicationStatuts.instance.surPublication = null;
    PublicationStatuts.instance.surAttente = null;
    super.dispose();
  }

  /// Vrai pendant que la version du serveur arrive : la fine barre en haut.
  bool _miseAJour = false;

  /// [silencieux] : sans la fine barre du haut. Une relecture automatique ne
  /// doit pas faire clignoter l'écran de quelqu'un qui n'a rien demandé.
  Future<void> _load({bool silencieux = false}) async {
    final repo = context.read<StatusRepository>();
    // La copie du téléphone d'abord, seulement si rien n'est encore affiché.
    if (_feed == null) {
      final copie = await repo.feedEnCache();
      if (copie != null && mounted && _feed == null) {
        setState(() => _feed = copie);
        StatutsEnDirect.instance.retenirFil(copie);
      }
    }
    if (mounted && !silencieux) setState(() => _miseAJour = true);
    try {
      final feed = await repo.feed();
      if (!mounted) return;
      setState(() {
        _feed = feed;
        _error = false;
      });
      // Partagé avec la liste des discussions (anneaux) — 01/11/2026.
      StatutsEnDirect.instance.retenirFil(feed);
    } catch (_) {
      // Hors ligne avec une copie : on la garde, sans message d'erreur.
      if (mounted) setState(() => _error = _feed == null);
    } finally {
      if (mounted && !silencieux) setState(() => _miseAJour = false);
    }
  }

  Future<void> _openCreate([SourceStatut source = SourceStatut.texte]) async {
    final published = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => CreateStatusScreen(source: source)),
    );
    if (published == true) _load();
  }

  /// Le bouton « + » : par où l'on ajoute un statut.
  ///
  /// 🔴 DEMANDE DU USER (03/09/2026). Le seul accès était l'icône d'appareil
  /// photo de la ligne « Mon statut », et elle n'apparaît que si l'on a DÉJÀ un
  /// statut en ligne — sinon il fallait deviner qu'on appuie sur la ligne
  /// elle-même. Un bouton flottant, toujours là, à l'endroit où WhatsApp le
  /// met.
  ///
  /// Les quatre sources sont proposées ICI plutôt que dans l'écran suivant :
  /// choisir « Appareil photo » puis voir l'éditeur de texte s'ouvrir avant la
  /// caméra donne l'impression de s'être trompé de bouton.
  Future<void> _menuNouveauStatut() async {
    final source = await showModalBottomSheet<SourceStatut>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(tr(context, 'status_new'),
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.text_fields),
              title: Text(tr(context, 'text')),
              subtitle: Text(tr(context, 'status_colored_bg')),
              onTap: () => Navigator.pop(ctx, SourceStatut.texte),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(tr(context, 'gallery')),
              subtitle: Text(tr(context, 'status_from_device')),
              onTap: () => Navigator.pop(ctx, SourceStatut.galerie),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(tr(context, 'camera')),
              onTap: () => Navigator.pop(ctx, SourceStatut.cameraPhoto),
            ),
            ListTile(
              leading: const Icon(Icons.videocam_outlined),
              title: Text(tr(context, 'video')),
              subtitle: Text(
                  tr(context, 'status_max_duration', {'n': '${dureeVideoStatutMax.inSeconds}'})),
              onTap: () => Navigator.pop(ctx, SourceStatut.cameraVideo),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    await _openCreate(source);
  }

  /// Ouvre la visionneuse sur TOUTE la liste, pas sur une seule personne :
  /// c'est ce qui lui permet d'enchaîner sur la suivante quand les statuts de
  /// celle qu'on regarde sont épuisés.
  Future<void> _openViewer(List<StatusGroup> groups,
      {required int index, required bool isMine}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StatusViewerScreen(
            groups: groups, initialGroup: index, isMine: isMine),
      ),
    );
    _load();
  }

  /// Date du statut le PLUS RÉCENT d'une personne : c'est elle qui date la
  /// ligne et qui range la liste.
  ///
  /// Elle est recalculée plutôt que lue sur le dernier élément : rien dans le
  /// format d'échange ne promet que le serveur les envoie triés.
  static DateTime _dernierStatut(StatusGroup g) {
    if (g.statuses.isEmpty) return DateTime.fromMillisecondsSinceEpoch(0);
    var d = g.statuses.first.createdAt;
    for (final s in g.statuses) {
      if (s.createdAt.isAfter(d)) d = s.createdAt;
    }
    return d;
  }

  /// Du plus récent au plus ancien.
  static int _parRecence(StatusGroup a, StatusGroup b) =>
      _dernierStatut(b).compareTo(_dernierStatut(a));

  @override
  Widget build(BuildContext context) {
    final me = _feed?.me;
    final others = _feed?.others ?? [];
    final muted =
        themed(context, light: Colors.black54, dark: AlanyaColors.craie2);

    // Deux sections, comme WhatsApp : ce qui reste à voir d'abord, le reste
    // ensuite, chacune de la plus récente à la plus ancienne. Le serveur ne
    // fait que remonter les non-vus en tête — à l'intérieur, il rend l'ordre
    // d'ajout des contacts, qui ne veut rien dire pour qui regarde.
    final nonVus = others.where((g) => g.hasUnviewed).toList()
      ..sort(_parRecence);
    final dejaVus = others.where((g) => !g.hasUnviewed).toList()
      ..sort(_parRecence);
    // La visionneuse enchaîne d'une personne à la suivante DANS L'ORDRE qu'on
    // lui passe : ce doit être exactement celui affiché, sections comprises.
    final ordonnes = <StatusGroup>[...nonVus, ...dejaVus];

    return Scaffold(
      appBar: AppBar(
        title: Text(tr(context, 'status')),
      ),
      // Au-dessus de la barre du bas flottante (21/11/2026).
      floatingActionButton: AuDessusDeLaBarre(
        marge: margeBasseBarre(context),
        child: FloatingActionButton(
          onPressed: _menuNouveauStatut,
          backgroundColor: themed(context,
              light: AlanyaColors.forest, dark: AlanyaColors.terracottaNuit),
          tooltip: tr(context, 'status_new'),
          child: const Icon(Icons.add, color: Colors.white),
        ),
      ),
      body: MotifBackground(
        overlayOpacity: 0.92,
        plainInDark: true,
        child: _feed == null && !_error
            // Rien encore sur ce téléphone : un squelette, pas une liste vide.
            ? const SqueletteListe(lignes: 6)
            : Column(children: [
                BarreMiseAJour(visible: _miseAJour),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: _load,
                    child: ListView(
                      children: [
                        _myStatusTile(me),
                        // Ce qui attend encore le réseau. Absent quand il n'y a rien :
                        // un compteur à zéro n'apprend rien et occupe une ligne.
                        if (_enAttente > 0)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                            child: Row(children: [
                              Icon(Icons.schedule, size: 15, color: muted),
                              const SizedBox(width: 6),
                              Text(
                                tr(context, 'statut_en_attente_n', {'n': '$_enAttente'}),
                                style: TextStyle(fontSize: 12.5, color: muted),
                              ),
                            ]),
                          ),
                        if (_error)
                          Padding(
                            padding: const EdgeInsets.all(24),
                            child: Center(
                                child:
                                    Text(tr(context, 'home_load_error'))),
                          ),
                        if (nonVus.isNotEmpty) ...[
                          _enteteSection(tr(context, 'status_recent'), muted),
                          for (var i = 0; i < nonVus.length; i++)
                            _statusTile(ordonnes, i),
                        ],
                        if (dejaVus.isNotEmpty) ...[
                          _enteteSection(tr(context, 'status_seen'), muted),
                          for (var i = 0; i < dejaVus.length; i++)
                            _statusTile(ordonnes, nonVus.length + i),
                        ],
                        if (others.isEmpty && !_error && _feed != null && me == null)
                          Padding(
                            padding: const EdgeInsets.all(24),
                            child: Center(
                              child: Text(
                                tr(context, 'home_no_status'),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: muted),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ]),
      ),
    );
  }

  Widget _enteteSection(String titre, Color muted) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text(titre,
            style: TextStyle(color: muted, fontWeight: FontWeight.bold)),
      );

  Widget _myStatusTile(StatusGroup? me) {
    // Une variable locale `final` plutôt qu'un booléen : elle seule permet à
    // l'analyse de promouvoir le type et d'écrire `mien.statuses` sans `!`.
    final mien = (me != null && me.statuses.isNotEmpty) ? me : null;
    final user = context.read<AuthController>().user;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return ListTile(
      leading: SizedBox(
        width: _tailleVignetteStatut,
        height: _tailleVignetteStatut,
        child: Center(
          child: mien != null
              ? AnneauStatuts(
                  // Mes propres statuts ne sont jamais marqués vus par le
                  // serveur : l'anneau les montre donc tous en accent, et
                  // compte simplement ce qui est encore en ligne.
                  vus: mien.statuses.map((s) => s.viewed).toList(),
                  couleurNonVu: isDark
                      ? AlanyaColors.terracottaNuit
                      : AlanyaColors.forest,
                  couleurVu:
                      isDark ? AlanyaColors.ligne : AlanyaColors.sand,
                  child: AvatarCircle(
                    name: user?.pseudo ?? "?",
                    avatarUrl: user?.avatarUrl,
                    radius: _rayonAvatarCercle,
                    backgroundColor: AlanyaColors.terracotta,
                  ),
                )
              // Sans statut en ligne, pas d'anneau : la pastille « + » dit
              // qu'il n'y a rien et invite à publier, comme WhatsApp.
              : Stack(
                  children: [
                    AvatarCircle(
                      name: user?.pseudo ?? "?",
                      avatarUrl: user?.avatarUrl,
                      radius: 26,
                      backgroundColor: AlanyaColors.terracotta,
                    ),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: isDark
                              ? AlanyaColors.terracottaNuit
                              : AlanyaColors.forest,
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: themed(context,
                                  light: Colors.white,
                                  dark: surfacesOf(context).fond),
                              width: 2),
                        ),
                        child:
                            const Icon(Icons.add, color: Colors.white, size: 12),
                      ),
                    ),
                  ],
                ),
        ),
      ),
      title: Text(tr(context, 'status_mine'),
          style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(mien != null
          ? horodatageStatut(_dernierStatut(mien), context)
          : tr(context, 'status_tap_to_add')),
      onTap: mien != null
          ? () => _openViewer([mien], index: 0, isMine: true)
          : _openCreate,
      trailing: mien != null
          ? IconButton(
              icon: Icon(Icons.camera_alt,
                  color: isDark
                      ? AlanyaColors.terracottaNuit
                      : AlanyaColors.terracotta),
              onPressed: _openCreate,
            )
          : null,
    );
  }

  Widget _statusTile(List<StatusGroup> groups, int index) {
    final g = groups[index];
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final unviewedRing =
        isDark ? AlanyaColors.terracottaNuit : AlanyaColors.forest;
    final viewedRing = isDark ? AlanyaColors.ligne : AlanyaColors.sand;
    return ListTile(
      leading: SizedBox(
        width: _tailleVignetteStatut,
        height: _tailleVignetteStatut,
        child: Center(
          child: AnneauStatuts(
            vus: g.statuses.map((s) => s.viewed).toList(),
            couleurNonVu: unviewedRing,
            couleurVu: viewedRing,
            // La photo de profil, et non plus une initiale : la vignette
            // ignorait `avatarUrl` alors que le serveur l'envoie depuis
            // toujours.
            child: AvatarCircle(
              name: g.displayName,
              avatarUrl: g.avatarUrl,
              radius: _rayonAvatarCercle,
              backgroundColor: AlanyaColors.gold,
            ),
          ),
        ),
      ),
      title: Text(g.displayName,
          style: const TextStyle(fontWeight: FontWeight.w600)),
      // L'heure remplace « Nouveau »/« Vu » : l'anneau et la section portent
      // désormais cette information, la ligne peut dire quelque chose de plus.
      subtitle: Text(horodatageStatut(_dernierStatut(g), context)),
      onTap: () => _openViewer(groups, index: index, isMine: false),
    );
  }
}

/// L'assistant, ouvert EN PLEIN ÉCRAN depuis le bouton flottant.
///
/// 🔴 L'IA A QUITTÉ LA BARRE DU BAS le 25/08/2026, pour laisser sa place à
/// l'onglet Collègues. Elle est désormais un bouton rond posé au-dessus du
/// bouton d'écriture, comme Meta AI dans WhatsApp.
///
/// ⚠️ `_AiTab` ne porte PAS de `Scaffold` — il était conçu pour vivre dans un
/// `IndexedStack`. C'est cette enveloppe qui lui en donne un, avec sa barre de
/// retour ; l'ouvrir directement en route afficherait un écran sans aucun moyen
/// d'en sortir.
class AiScreen extends StatelessWidget {
  const AiScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // « Assistant Alanya » et non « IA » : c'est le nom du produit, celui que
      // porte déjà l'en-tête d'une conversation partagée. Il ne se traduit pas,
      // d'où la chaîne en clair plutôt qu'un libellé dans les neuf langues.
      appBar: backAppBar(context, tr(context, 'home_assistant')),
      body: const _AiTab(),
    );
  }
}

class _AiTab extends StatefulWidget {
  const _AiTab();

  @override
  State<_AiTab> createState() => _AiTabState();
}

class _AiTabState extends State<_AiTab> with TickerProviderStateMixin {
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  List<AiMessage> _messages = [];
  String? _threadId; // conversation courante ; null = nouvelle conversation
  bool _loading = true;
  bool _sending = false;
  late final TabController _tabCtrl;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _tabCtrl.addListener(() {
      if (_tabCtrl.indexIsChanging) return;
      setState(() {});
    });
    _load();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  /// Ouvre la conversation la plus récente (ou une nouvelle si aucune).
  Future<void> _load() async {
    try {
      final repo = context.read<AiRepository>();
      final threads = await repo.threads();
      if (!mounted) return;
      if (threads.isEmpty) {
        setState(() {
          _threadId = null;
          _messages = [];
          _loading = false;
        });
        return;
      }
      final tid = threads.first.id;
      final msgs = await repo.threadMessages(tid);
      if (!mounted) return;
      setState(() {
        _threadId = tid;
        _messages = msgs;
        _loading = false;
      });
      _scrollToBottom();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _newConversation() {
    setState(() {
      _threadId = null;
      _messages = [];
    });
    _inputCtrl.clear();
    _switchToDiscussion();
  }

  Future<void> _openThread(String threadId) async {
    setState(() => _loading = true);
    try {
      final msgs = await context.read<AiRepository>().threadMessages(threadId);
      if (!mounted) return;
      setState(() {
        _threadId = threadId;
        _messages = msgs;
        _loading = false;
      });
      _switchToDiscussion();
      _scrollToBottom();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _switchToDiscussion() {
    if (_tabCtrl.index != 0) {
      _tabCtrl.animateTo(0);
    }
  }

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    final repo = context.read<AiRepository>();
    final mine = AiMessage(
      id: "local-${DateTime.now().microsecondsSinceEpoch}",
      role: "USER",
      content: text,
      createdAt: DateTime.now(),
    );
    setState(() {
      _messages = [..._messages, mine];
      _sending = true;
    });
    _inputCtrl.clear();
    _scrollToBottom();
    try {
      final (tid, reply) = await repo.send(text, threadId: _threadId);
      if (!mounted) return;
      setState(() {
        _threadId = tid;
        _messages = [..._messages, reply];
      });
      _scrollToBottom();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr(context, 'ai_no_answer'))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return MotifBackground(
      overlayOpacity: 0.9,
      child: Column(
        children: [
          // --- Onglets Discussion / Mes Conversations ---
          TabBar(
            controller: _tabCtrl,
            tabs: [
              Tab(text: tr(context, 'ai_tab_chat')),
              Tab(text: tr(context, 'ai_my_conversations')),
            ],
            labelColor: AlanyaColors.terracotta,
            unselectedLabelColor: AlanyaColors.craie2,
            indicatorColor: AlanyaColors.terracotta,
            indicatorWeight: 2.5,
          ),
          Expanded(
            child:
                _tabCtrl.index == 0 ? _buildDiscussion() : _buildThreadsList(),
          ),
          if (_tabCtrl.index == 0) _composer(),
        ],
      ),
    );
  }

  /// Supprime la conversation IA courante (après confirmation).
  Future<void> _clearConversation() async {
    final tid = _threadId;
    if (tid == null) {
      _newConversation();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr(context, 'home_delete_conversation_q')),
        content:
            Text(tr(context, 'ai_delete_conversation_body')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr(context, 'cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr(context, 'delete'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await context.read<AiRepository>().deleteThread(tid);
      if (mounted) _newConversation();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr(context, 'delete_failed'))),
        );
      }
    }
  }

  /// Feuille listant les conversations IA (ouvrir / nouvelle / supprimer).
  void _showThreads() {
    final repo = context.read<AiRepository>();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (_, scroll) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(tr(context, 'ai_my_conversations'),
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            ),
            const Divider(height: 1),
            Expanded(
              child: FutureBuilder<List<AiThreadSummary>>(
                future: repo.threads(),
                builder: (fctx, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final threads = snap.data ?? const [];
                  if (threads.isEmpty) {
                    return Center(
                        child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(tr(context, 'ai_empty')),
                    ));
                  }
                  return ListView.separated(
                    controller: scroll,
                    itemCount: threads.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final t = threads[i];
                      return ListTile(
                        leading: const Icon(Icons.chat_bubble_outline,
                            color: AlanyaColors.terracotta),
                        title: Text(t.title,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: t.lastMessage != null
                            ? Text(t.lastMessage!,
                                maxLines: 1, overflow: TextOverflow.ellipsis)
                            : null,
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.red, size: 20),
                          onPressed: () async {
                            try {
                              await repo.deleteThread(t.id);
                            } catch (_) {}
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (_threadId == t.id) _newConversation();
                          },
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          _openThread(t.id);
                          _switchToDiscussion();
                        },
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Partage la conversation (copie le texte dans le presse-papier).
  Future<void> _shareConversation() async {
    final text = _messages.map((m) {
      final who = m.isUser ? tr(context, 'home_me') : "IA";
      return "$who: ${m.content}";
    }).join("\n\n");
    await Clipboard.setData(ClipboardData(text: '${tr(context, 'home_assistant')}\n\n$text'));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(tr(context, 'ai_conversation_copied'))),
      );
    }
  }

  Widget _bubble(String text, bool mine,
      {bool typing = false, AiMessage? msg}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      onLongPress: msg == null ? null : () => _showAiMessageOptions(msg),
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          constraints: const BoxConstraints(maxWidth: 300),
          decoration: BoxDecoration(
            // Nuit : envoyé = indigo (identité), reçu = nuit-3.
            color: mine
                ? (isDark ? AlanyaColors.indigo : AlanyaColors.terracotta)
                : (isDark ? surfacesOf(context).surfaceHaute : Colors.white),
            borderRadius: BorderRadius.circular(14),
            border: mine
                ? null
                : Border.all(
                    color: isDark ? AlanyaColors.ligne : AlanyaColors.sand),
          ),
          child: typing
              ? Text(tr(context, 'ai_typing'),
                  style: TextStyle(
                      color: isDark ? AlanyaColors.craie2 : Colors.black54,
                      fontStyle: FontStyle.italic))
              : mine
                  ? Text(text, style: const TextStyle(color: Colors.white))
                  // La réponse de l'assistant, MISE EN FORME (01/11/2026) :
                  // titres, listes, gras, code, tableaux, formules. Elle
                  // arrivait en texte brut, astérisques et dièses compris.
                  : GptMarkdown(
                      text,
                      style: TextStyle(
                          color: isDark ? AlanyaColors.craie : AlanyaColors.ink),
                      onLinkTap: (url, _) {
                        final uri = Uri.tryParse(url);
                        if (uri != null) {
                          launchUrl(uri, mode: LaunchMode.externalApplication);
                        }
                      },
                    ),
        ),
      ),
    );
  }

  Widget _buildDiscussion() {
    return _loading
        ? Center(
            child: CircularProgressIndicator(
                color: Theme.of(context).brightness == Brightness.dark
                    ? AlanyaColors.terracottaNuit
                    : AlanyaColors.terracotta))
        : (_messages.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.auto_awesome,
                          size: 56, color: AlanyaColors.gold),
                      const SizedBox(height: 12),
                      Text(tr(context, 'ai_start_hint'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              color: Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? AlanyaColors.craie2
                                  : Colors.black54)),
                    ],
                  ),
                ),
              )
            : ListView.builder(
                controller: _scrollCtrl,
                padding: const EdgeInsets.all(12),
                itemCount: _messages.length + (_sending ? 1 : 0),
                itemBuilder: (_, i) {
                  if (_sending && i == _messages.length) {
                    return _bubble("…", false, typing: true);
                  }
                  final m = _messages[i];
                  return _bubble(m.content, m.isUser, msg: m);
                },
              ));
  }

  Widget _buildThreadsList() {
    final repo = context.read<AiRepository>();
    return FutureBuilder<List<AiThreadSummary>>(
      future: repo.threads(),
      builder: (fctx, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final threads = snap.data ?? const [];
        return Column(
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: const CircleAvatar(
                backgroundColor: AlanyaColors.terracotta,
                child: Icon(Icons.add, color: Colors.white),
              ),
              title: Text(tr(context, 'ai_new_conversation'),
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              onTap: _newConversation,
            ),
            const Divider(height: 1),
            Expanded(
              child: threads.isEmpty
                  ? Center(
                      child: Text(tr(context, 'ai_empty')))
                  : ListView.separated(
                      itemCount: threads.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final t = threads[i];
                        return ListTile(
                          leading: const Icon(Icons.chat_bubble_outline,
                              color: AlanyaColors.terracotta),
                          title: Text(t.title,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: t.lastMessage != null
                              ? Text(t.lastMessage!,
                                  maxLines: 1, overflow: TextOverflow.ellipsis)
                              : null,
                          trailing: PopupMenuButton<String>(
                            icon: const Icon(Icons.more_vert, size: 20),
                            onSelected: (v) async {
                              if (v == 'delete') {
                                await repo.deleteThread(t.id);
                                if (_threadId == t.id) _newConversation();
                              } else if (v == 'share') {
                                final text = tr(context, 'ai_conversation_label', {'titre': t.title});
                                await Clipboard.setData(
                                    ClipboardData(text: text));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(tr(context, 'ai_link_copied'))),
                                );
                              }
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                  value: 'share', child: Text(tr(context, 'share'))),
                              PopupMenuItem(
                                  value: 'delete',
                                  child: Text(tr(context, 'delete'),
                                      style: const TextStyle(color: Colors.red))),
                            ],
                          ),
                          onTap: () => _openThread(t.id),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }

  /// Menu contextuel pour un message IA (copier, partager, supprimer).
  static final _idServeur = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', caseSensitive: false);

  void _showAiMessageOptions(AiMessage msg) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.copy,
                  color: isDark ? AlanyaColors.craie2 : AlanyaColors.chocolate),
              title: Text(tr(context, 'copy')),
              onTap: () {
                Navigator.pop(ctx);
                Clipboard.setData(ClipboardData(text: msg.content));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr(context, 'ai_copied'))),
                );
              },
            ),
            ListTile(
              leading: Icon(Icons.share,
                  color:
                      isDark ? AlanyaColors.indigoLight : AlanyaColors.forest),
              title: Text(tr(context, 'share')),
              onTap: () {
                Navigator.pop(ctx);
                Clipboard.setData(ClipboardData(text: msg.content));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr(context, 'ai_message_shared'))),
                );
              },
            ),
            // SIGNALER UNE RÉPONSE (18/11/2026, exigence du Play Store pour
            // l'IA générative) : seulement une réponse enregistrée.
            if (msg.role == 'MODEL' && _idServeur.hasMatch(msg.id))
              ListTile(
                leading: Icon(Icons.flag_outlined,
                    color: isDark ? AlanyaColors.erreurNuit : Colors.red),
                title: Text(tr(context, 'sig_signaler')),
                onTap: () {
                  Navigator.pop(ctx);
                  SignalementSheet.ouvrir(context, SignalerReponseIa(msg.id));
                },
              ),
            ListTile(
              leading: Icon(Icons.delete_outline,
                  color: isDark ? AlanyaColors.erreurNuit : Colors.red),
              title: Text(tr(context, 'ai_delete_message')),
              onTap: () {
                Navigator.pop(ctx);
                _deleteAiMessage(msg);
              },
            ),
          ],
        ),
      ),
    );
  }

  /// Supprime un message IA local (optimiste).
  Future<void> _deleteAiMessage(AiMessage msg) async {
    setState(() {
      _messages = _messages.where((m) => m.id != msg.id).toList();
    });
    // Note : l'API ne permet pas de supprimer un message individuel, seulement
    // toute la conversation. On supprime localement pour l'UX.
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr(context, 'ai_message_deleted')),
        // Part seule : depuis Flutter 3.32, un SnackBar avec un bouton reste
        // affiché tant qu'on ne le ferme pas (`persist` vaut alors vrai).
        persist: false,
        action: SnackBarAction(
          label: tr(context, 'cancel'),
          textColor: Colors.white,
          onPressed: () {
            setState(() {
              _messages = [..._messages, msg]
                ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
            });
          },
        ),
      ),
    );
  }

  Widget _composer() {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.all(8),
        color: themed(context,
            light: surfacesOf(context).fond, dark: surfacesOf(context).surface),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _inputCtrl,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(
                  hintText: tr(context, 'ai_input_hint'),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                ),
              ),
            ),
            const SizedBox(width: 8),
            CircleAvatar(
              backgroundColor: AlanyaColors.forest,
              child: IconButton(
                icon: const Icon(Icons.send, color: Colors.white),
                onPressed: _sending ? null : _send,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder(
      {required this.icon, required this.label, required this.soon});
  final IconData icon;
  final String label;
  final String soon;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 64, color: AlanyaColors.gold),
          const SizedBox(height: 12),
          Text(label,
              style:
                  const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(tr(context, 'home_soon', {'feature': soon}),
              style: TextStyle(
                  color: themed(context,
                      light: Colors.black54, dark: AlanyaColors.craie2))),
        ],
      ),
    );
  }
}

/// L'écran des conversations archivées — comme WhatsApp : un écran à part,
/// où chaque discussion s'ouvre et se désarchive (appui long).
///
/// 🔴 LES MÊMES LIGNES QUE L'ACCUEIL ([tuile]) : aperçu, badge, non-lus et
/// menu sont ceux de la liste principale, sans second dessin à maintenir.
/// [archives] suit les changements en direct : désarchiver fait partir la
/// ligne aussitôt.
class _EcranArchives extends StatelessWidget {
  const _EcranArchives({required this.archives, required this.tuile});

  final ValueListenable<List<Conversation>> archives;
  final Widget Function(Conversation c) tuile;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'home_archived'))),
      body: ValueListenableBuilder<List<Conversation>>(
        valueListenable: archives,
        builder: (context, liste, _) => liste.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(tr(context, 'home_no_chats'),
                      textAlign: TextAlign.center),
                ),
              )
            : ListView(children: [for (final c in liste) tuile(c)]),
      ),
    );
  }
}
