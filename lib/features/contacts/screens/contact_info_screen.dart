import 'package:flutter/material.dart';
import '../../../l10n/app_localizations.dart';
import '../../../services/e2ee/e2ee_fournisseur.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api_client.dart';
import '../../../core/alanya_id_formatter.dart';
import '../../../core/app_snackbar.dart';
import '../../../core/contact_cache.dart';
import '../../../core/conversation_cache.dart';
import '../../../models/conversation.dart';
import '../../../core/noms_donnes.dart';
import '../../../models/contact.dart';
import '../../../core/memoire_langues.dart';
import '../../../core/traduction_appareil.dart';
import '../../../theme/alanya_theme.dart';
import '../../../models/badge_compte.dart';
import '../../../widgets/avatar_circle.dart';
import '../../../widgets/badge_compte.dart';
import '../../../widgets/choix_langue_interlocuteur.dart';
import '../../../widgets/glass_card.dart';
import '../../../widgets/media/cached_media.dart';
import '../../account/screens/avatar_viewer_screen.dart';
import '../../calls/call_controller.dart';
import '../../calls/message_erreur_appel.dart';
import '../../calls/ouvrir_appel_en_cours.dart';
import '../../auth/auth_controller.dart';
import '../../chat/chat_repository.dart';
import '../../chat/screens/chat_screen.dart';
import '../../chat/medias_partages.dart';
import '../../chat/screens/media_gallery_viewer.dart';
import '../../chat/screens/shared_content_screen.dart';
import '../../chat/widgets/bulle_media_chiffre.dart';
import '../contacts_repository.dart';
import '../../signalement/signalement_sheet.dart';
import '../verification_cle.dart';

/// Écran "Info Contact" — design premium glassmorphism, mode sombre prioritaire.
///
/// Sections :
///  - Header collapsible (dégradé + glass, avatar qui se réduit au scroll,
///    nom, statut en ligne / dernière connexion)
///  - Actions rapides : Appeler, Message, Vidéo (boutons ronds)
///  - Informations : numéro, bio, username (optionnel) — cartes glass
///  - Médias partagés : liste horizontale de miniatures arrondies
///  - Paramètres : sourdine (locale) + bloquer le contact
///
/// [contactId] est optionnel — présent quand on ouvre depuis la liste des
/// contacts (requis pour bloquer). [isOnline]/[lastSeen] alimentent le statut
/// (snapshot, pas de présence temps réel). [username] est optionnel.
class ContactInfoScreen extends StatefulWidget {
  const ContactInfoScreen({
    super.key,
    required this.userId,
    required this.name,
    required this.publicNumber,
    this.avatarUrl,
    this.statusMsg,
    this.username,
    this.convId,
    this.contactId,
    this.isBlocked = false,
    this.isOnline = false,
    this.lastSeen,
    this.badge,
    this.depuisGroupe = false,
  });

  /// Ouverte depuis un GROUPE : « Message » ouvre la discussion à deux au
  /// lieu de revenir en arrière (ce qui ramènerait au groupe).
  final bool depuisGroupe;

  final String userId;
  final String name;
  final String publicNumber;
  final String? avatarUrl;
  final String? statusMsg;
  final String? username;
  final String? convId;
  final String? contactId;
  final bool isBlocked;
  final bool isOnline;
  final DateTime? lastSeen;

  /// Le badge à côté du nom (compte officiel, entreprise vérifiée), tel que
  /// la discussion l'affiche — absent : pas de badge.
  final BadgeCompte? badge;

  @override
  State<ContactInfoScreen> createState() => _ContactInfoScreenState();

  /*
   * 🔴 UNE SEULE FICHE CONTACT (15/11/2026, décision du user : « je veux que
   * ce soit le même écran, sinon on va se perdre »).
   *
   * Ouverte depuis un groupe, la fiche ne recevait que le nom, la photo et
   * parfois le numéro : ni présence, ni badge, ni médias partagés, et un
   * « Bloquer » qui ne connaissait pas l'état réel. Depuis un groupe, on
   * retrouve donc la DISCUSSION À DEUX avec ce membre et on ouvre la fiche
   * exactement comme elle l'ouvre (`ChatScreen._openContactInfo`).
   *
   * ⚠️ RIEN N'EST CRÉÉ : regarder une fiche ne doit pas faire apparaître une
   * discussion vide dans la liste. Sans discussion à deux, la fiche s'ouvre
   * sans elle — il n'y a de toute façon aucun média partagé à montrer — et
   * « Message » la créera.
   */
  static Future<void> ouvrirPourMembre(
    BuildContext context, {
    required String userId,
    required String nom,
    String? avatarUrl,
    String publicNumber = '',
  }) async {
    final chats = context.read<ChatRepository>();
    final nav = Navigator.of(context);

    Conversation? directe(List<Conversation> convs) {
      for (final c in convs) {
        if (!c.isGroup && c.members.any((m) => m.id == userId)) return c;
      }
      return null;
    }

    var conv = directe(await ConversationCache.getAll());
    if (conv == null) {
      try {
        conv = directe(await chats.listConversations());
      } catch (_) {
        // Hors ligne : la fiche s'ouvre avec ce que le groupe connaît.
      }
    }
    final membre = conv?.members.where((m) => m.id == userId).firstOrNull;
    final badge = conv == null ? null : await ConversationCache.badgeDe(conv.id);
    final numero = (membre?.publicNumber.isNotEmpty ?? false) ? membre!.publicNumber : publicNumber;

    await nav.push(MaterialPageRoute(
      builder: (_) => ContactInfoScreen(
        userId: userId,
        name: nom,
        badge: badge,
        publicNumber: numero,
        avatarUrl: avatarUrl ?? conv?.avatarUrl,
        convId: conv?.id,
        isOnline: (membre?.isOnline ?? 0) == 1,
        lastSeen: membre?.lastSeen,
        depuisGroupe: true,
      ),
    ));
  }
}

class _ContactInfoScreenState extends State<ContactInfoScreen> {
  static const double _expandedHeight = 300;

  late bool _isBlocked = widget.isBlocked;
  /// Les photos et vidéos du fil, en clair ou chiffrées, du plus récent au
  /// plus ancien (voir `medias_partages.dart`).
  List<ConvMediaItem>? _sharedMedia;
  bool _loadingMedia = false;

  /// Garde-fou : l'appel peut passer par une création de conversation, donc
  /// par un aller-retour réseau. Sans ça, deux appuis lancent deux appels.
  bool _callStarting = false;
  String _baseUrl = "";
  String? _token;

  bool _muted = false;

  /// La langue FIXÉE pour ce correspondant, ou `null` pour « auto ».
  String? _langueFixee;

  String get _muteKey => "mute_${widget.convId ?? widget.userId}";

  @override
  void initState() {
    super.initState();
    _loadMuted();
    _loadLangue();
    _loadSharedMedia();
    _chargerFiche();
    _chargerGroupesCommuns();
    _chargerEtat();
  }

  /*
   * 🔴 L'ÉTAT RÉEL DU BLOCAGE ET LE STATUT (15/11/2026, user).
   *
   * Aucun écran ne les transmettait à la fiche, ni la discussion à deux ni le
   * groupe : « Bloquer » s'affichait même pour quelqu'un de déjà bloqué (le
   * toucher l'aurait débloqué), et le statut restait vide. La fiche les lit
   * elle-même, au serveur, quel que soit l'écran qui l'ouvre.
   */
  String? _statut;

  Future<void> _chargerEtat() async {
    final f = await context.read<ChatRepository>().fiche(widget.userId);
    if (f == null || !mounted) return;
    setState(() {
      _isBlocked = f.bloque;
      _statut = f.statusMsg;
    });
  }

  /// Les groupes que je partage avec cette personne (14/11/2026, comme
  /// l'application de référence). `null` : pas encore chargés.
  List<Map<String, dynamic>>? _groupesCommuns;

  Future<void> _chargerGroupesCommuns() async {
    final moi = context.read<AuthController>().user?.id;
    if (moi == null || moi == widget.userId) return;
    try {
      final g = await context.read<ChatRepository>().groupesCommuns(widget.userId);
      if (mounted) setState(() => _groupesCommuns = g);
    } catch (_) {
      // Serveur plus ancien ou hors ligne : la carte ne s'affiche pas.
    }
  }

  /// La carte « N groupes en commun » : chaque ligne ouvre le groupe.
  Widget _groupesCommunsCard() {
    final groupes = _groupesCommuns;
    if (groupes == null || groupes.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: GlassCard(
        radius: 22,
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.groups_rounded, size: 20, color: accentOf(context)),
              const SizedBox(width: 10),
              Text(trN(context, 'groupes_communs', groupes.length),
                  style: TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 15, color: cs.onSurface)),
            ]),
            const SizedBox(height: 6),
            for (final g in groupes)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: AvatarCircle(
                    name: (g['nom'] as String?) ?? '',
                    avatarUrl: g['avatarUrl'] as String?,
                    radius: 18),
                title: Text((g['nom'] as String?) ?? '',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(trN(context, 'grp_members', (g['membres'] as int?) ?? 0),
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ChatScreen(
                    convId: g['id'] as String,
                    title: (g['nom'] as String?) ?? '',
                    isGroup: true,
                    avatarUrl: g['avatarUrl'] as String?,
                    memberNames: const {},
                  ),
                )),
              ),
          ],
        ),
      ),
    );
  }

  // ── Le nom que JE donne à ce contact (18/10/2026) ───────────────────────
  //
  // 🔴 DEMANDE DU PATRON : « le nom que je lui donne, c'est celui-là qui doit
  // s'afficher partout chez moi ». Comme Talky, la fiche montre les deux : le
  // nom donné (modifiable, privé) et le nom du profil (celui de la personne).

  /// Sa fiche dans mon répertoire, s'il y est : nom donné, nom du profil,
  /// et s'il refuse d'être renommé.
  Contact? _fiche;

  /// Le serveur a répondu : on sait si la personne est dans mes contacts.
  /// Tant qu'il ne l'a pas fait, le bouton « Ajouter » ne s'affiche pas —
  /// il apparaîtrait puis disparaîtrait pour quelqu'un qui y est déjà.
  bool _ficheConnue = false;
  bool _ajoutEnCours = false;

  Future<void> _chargerFiche() async {
    final repo = context.read<ContactsRepository>();
    // La copie du téléphone d'abord, puis le serveur.
    try {
      final copie = (await ContactCache.getAll())
          .where((c) => c.userId == widget.userId);
      if (copie.isNotEmpty && mounted) setState(() => _fiche = copie.first);
    } catch (_) {}
    try {
      final liste = await repo.list();
      final trouve = liste.where((c) => c.userId == widget.userId);
      if (mounted) {
        setState(() {
          _fiche = trouve.isEmpty ? null : trouve.first;
          _ficheConnue = true;
        });
      }
    } catch (_) {}
  }

  /// Le bouton « Ajouter / Retirer » se montre-t-il ? Pas pour moi-même, pas
  /// pour un compte à sens unique (il ne s'ajoute pas), pas sans numéro.
  ///
  /// 🔁 14/11/2026 (demande du user) : il ne DISPARAÎT plus une fois la
  /// personne ajoutée, il devient « Retirer ». Sa forme suit [_fiche].
  bool get _boutonContact {
    if (!_ficheConnue) return false;
    if (_fiche == null && widget.publicNumber.isEmpty) return false;
    if (const ['officiel', 'organisation'].contains(widget.badge?.type)) return false;
    final moi = context.read<AuthController>().user?.id;
    return moi == null || moi != widget.userId;
  }

  /// RETIRER DEPUIS LA FICHE : même confirmation que dans la liste des
  /// contacts. Le bouton redevient « Ajouter ».
  Future<void> _retirer() async {
    final fiche = _fiche;
    if (fiche == null || _ajoutEnCours) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(ctx, 'contact_delete_q')),
        content: Text(tr(ctx, 'contact_delete_body', {'nom': fiche.displayName})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr(ctx, 'cancel'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr(ctx, 'delete'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _ajoutEnCours = true);
    final repo = context.read<ContactsRepository>();
    try {
      await repo.remove(fiche.id);
      if (!mounted) return;
      setState(() => _fiche = null);
      // La copie du téléphone suit, sinon la fiche rouverte le croirait encore là.
      try {
        await ContactCache.putAll(await repo.list());
      } catch (_) {}
    } catch (_) {
      if (mounted) showAppSnackBar(tr(context, 'delete_failed'));
    } finally {
      if (mounted) setState(() => _ajoutEnCours = false);
    }
  }

  /// AJOUTER DEPUIS LA FICHE (11/11/2026), comme dans l'application de
  /// référence : un appui, et la personne entre dans mes contacts.
  Future<void> _ajouter() async {
    if (_ajoutEnCours) return;
    setState(() => _ajoutEnCours = true);
    final repo = context.read<ContactsRepository>();
    try {
      final ajoute = await repo.add(widget.publicNumber);
      if (!mounted) return;
      setState(() => _fiche = ajoute);
      showAppSnackBar(tr(context, 'contact_saved'));
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'ALREADY_CONTACT') {
        // Déjà là (ajouté depuis un autre appareil) : on relit la fiche.
        await _chargerFiche();
      } else {
        showAppSnackBar(e.message);
      }
    } catch (_) {
      if (mounted) showAppSnackBar(tr(context, 'save_failed'));
    } finally {
      if (mounted) setState(() => _ajoutEnCours = false);
    }
  }

  String? get _nomDonne => NomsDonnes.de(widget.userId);

  /// Le nom de la personne, tel qu'ELLE l'a choisi.
  String get _nomProfil {
    final p = _fiche?.pseudo;
    if (p != null && p.isNotEmpty) return p;
    // Ouvert depuis une discussion, [widget.name] peut être mon nom donné.
    if (widget.name == _nomDonne && widget.publicNumber.isNotEmpty) {
      return formatAlanyaId(widget.publicNumber);
    }
    return widget.name;
  }

  /// Le nom en tête de fiche : le mien s'il y en a un, sinon le sien.
  String get _nomEnTete => _nomDonne ?? _nomProfil;

  Future<void> _renommer() async {
    if (_fiche?.nomVerrouille == true) {
      showAppSnackBar(tr(context, 'ci_name_locked', {'nom': _nomProfil}));
      return;
    }
    final ctrl = TextEditingController(text: _nomDonne ?? '');
    final nouveau = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(context, 'ci_rename_title')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr(context, 'ci_rename_hint', {'profil': _nomProfil}),
              style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            autofocus: true,
            maxLength: 100,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(hintText: _nomProfil),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
        ]),
        actions: [
          if (_nomDonne != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, ''),
              child: Text(tr(context, 'ci_rename_clear')),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr(context, 'cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: Text(tr(context, 'save')),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (nouveau == null || !mounted) return;
    final nom = nouveau.trim();
    final repo = context.read<ContactsRepository>();
    try {
      final fiche = _fiche;
      if (fiche != null) {
        await repo.setAlias(fiche.id, nom);
      } else {
        // Pas encore dans mon répertoire : le nommer l'y ajoute.
        if (nom.isEmpty) return;
        if (widget.publicNumber.isEmpty) {
          showAppSnackBar(tr(context, 'ci_rename_no_number'));
          return;
        }
        final ajoute = await repo.add(widget.publicNumber, alias: nom);
        if (mounted) setState(() => _fiche = ajoute);
      }
      await NomsDonnes.poser(widget.userId, nom);
      if (!mounted) return;
      setState(() {});
      showAppSnackBar(tr(context, 'ci_rename_saved'));
    } on ApiException catch (e) {
      if (!mounted) return;
      showAppSnackBar(e.code == 'NOM_VERROUILLE'
          ? tr(context, 'ci_name_locked', {'nom': _nomProfil})
          : e.message);
    } catch (_) {
      if (mounted) showAppSnackBar(tr(context, 'home_server_unreachable'));
    }
  }

  /// La carte « Votre nom pour ce contact », et le nom du profil dessous.
  Widget _carteNomDonne() {
    final verrouille = _fiche?.nomVerrouille == true;
    final donne = _nomDonne;
    return GlassCard(
      radius: 22,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Column(children: [
        _infoRow(
          icon: Icons.drive_file_rename_outline_rounded,
          label: tr(context, 'ci_given_name'),
          value: verrouille
              ? tr(context, 'ci_name_locked', {'nom': _nomProfil})
              : (donne ?? tr(context, 'ci_given_name_empty')),
          onTap: verrouille ? null : _renommer,
          trailing: verrouille ? Icons.lock_outline_rounded : Icons.edit_outlined,
        ),
        _divider(),
        _infoRow(
          icon: Icons.person_outline_rounded,
          label: tr(context, 'ci_profile_name'),
          value: _nomProfil,
        ),
      ]),
    );
  }

  Future<void> _loadLangue() async {
    final fixee = await MemoireLangues.langueFixee(widget.userId);
    if (mounted) setState(() => _langueFixee = fixee);
  }

  Future<void> _loadMuted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) setState(() => _muted = prefs.getBool(_muteKey) ?? false);
    } catch (_) {}
  }

  Future<void> _toggleMuted(bool value) async {
    setState(() => _muted = value);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_muteKey, value);
    } catch (_) {}
    // ⚠️ `tr()` LIT LE CONTEXTE, ce qu'un libellé en dur ne faisait pas :
    // l'écriture des préférences est asynchrone, l'écran a pu être quitté
    // entre-temps.
    if (!mounted) return;
    showAppSnackBar(
        value ? tr(context, 'ci_muted') : tr(context, 'ci_unmuted'));
  }

  Future<void> _loadSharedMedia() async {
    final convId = widget.convId;
    if (convId == null) return;
    setState(() => _loadingMedia = true);
    _baseUrl = context.read<ApiClient>().baseUrl;
    // Le cache local d'abord : les aperçus s'affichent sans attendre le réseau.
    try {
      final local = await filPourMediasEnCache(context, convId);
      if (mounted) {
        final medias = mediasGalerie(local.messages,
            baseUrl: _baseUrl, token: local.token, chiffreDe: local.chiffreDe);
        if (medias.isNotEmpty) {
          setState(() {
            _token = local.token;
            _sharedMedia = medias;
            _loadingMedia = false;
          });
        }
      }
    } catch (_) {}
    if (!mounted) return;
    try {
      /*
       * 🐛 LES APERÇUS NE S'AFFICHAIENT PAS ICI, mais bien dans « Médias
       * partagés » (user, 03/10/2026). Cet écran avait sa propre copie du
       * chargement, restée avec les trois défauts que l'autre venait de
       * perdre : jeton lu AVANT les messages (401), une seule page, et les
       * médias chiffrés passés tels quels à `CachedMedia` — le fichier
       * illisible du serveur. Le chargement est désormais commun.
       */
      final fil = await chargerFilPourMedias(context, convId);
      if (!mounted) return;
      setState(() {
        _token = fil.token;
        _sharedMedia = mediasGalerie(fil.messages,
            baseUrl: _baseUrl, token: fil.token, chiffreDe: fil.chiffreDe);
        _loadingMedia = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMedia = false);
    }
  }

  Future<void> _toggleBlock() async {
    // Ajouté depuis cette fiche : son identifiant de contact vient de `_fiche`.
    final contactId = widget.contactId ?? _fiche?.id;
    if (contactId == null) {
      showAppSnackBar(
          tr(context, 'ci_add_first_to_block'));
      return;
    }
    final newState = !_isBlocked;
    try {
      await context.read<ContactsRepository>().setBlocked(contactId, newState);
      if (!mounted) return;
      setState(() => _isBlocked = newState);
      showAppSnackBar(newState ? tr(context, 'ci_blocked') : tr(context, 'ci_unblocked'));
    } on ApiException catch (e) {
      showAppSnackBar(e.message);
    } catch (_) {
      showAppSnackBar(tr(context, 'action_failed'));
    }
  }

  /// Lance un appel depuis la fiche contact.
  ///
  /// La conversation est créée à la volée quand elle n'existe pas encore :
  /// [CallController.startOutgoing] exige un `convId`, et refuser d'appeler
  /// tant qu'on n'a pas ouvert une discussion (l'ancien comportement) n'avait
  /// aucune raison d'être — `createDirect` récupère la conversation existante
  /// ou la crée, sans effet de bord visible.
  Future<void> _startCall(String type) async {
    if (_callStarting) return;
    final cc = context.read<CallController>();
    final chats = context.read<ChatRepository>();
    setState(() => _callStarting = true);
    try {
      // L'écran s'ouvre AVANT la réponse du serveur (06/11/2026) ; la fiche
      // peut disparaître pendant ce temps, d'où les dépôts saisis plus haut.
      final convIdConnu = widget.convId;
      await lancerAppelSortant(
        cc,
        type: type,
        titre: widget.name,
        avatarUrl: widget.avatarUrl,
        conversation: () async =>
            convIdConnu ?? await chats.createDirect(widget.publicNumber),
      );
    } catch (e) {
      if (!mounted) return;
      showAppSnackBar(messageErreurAppel(e, context: context));
    } finally {
      if (mounted) setState(() => _callStarting = false);
    }
  }

  /*
   * 🐛 « DEPUIS UN GROUPE, MESSAGE RAMÈNE AU GROUPE » (user, 14/11/2026).
   * Le bouton faisait toujours `pop` : juste quand la fiche vient de la
   * discussion à deux (elle porte alors son `convId`), faux depuis un groupe,
   * d'où la fiche s'ouvre sans `convId`. On ouvre alors la discussion à deux,
   * retrouvée ou créée par le serveur, à la place de la fiche.
   */
  Future<void> _openMessage() async {
    final nav = Navigator.of(context);
    if (widget.convId != null && !widget.depuisGroupe && nav.canPop()) {
      nav.pop();
      return;
    }
    try {
      final convId =
          widget.convId ?? await context.read<ChatRepository>().directAvec(widget.userId);
      if (!mounted) return;
      await nav.pushReplacement(MaterialPageRoute(
        builder: (_) => ChatScreen(
          convId: convId,
          title: widget.name,
          avatarUrl: widget.avatarUrl,
          otherUserId: widget.userId,
          otherPublicNumber: widget.publicNumber.isEmpty ? null : widget.publicNumber,
          otherStatusMsg: _statut ?? widget.statusMsg,
          contactId: widget.contactId,
          isBlocked: _isBlocked,
          otherIsOnline: widget.isOnline ? 1 : 0,
          otherLastSeen: widget.lastSeen,
        ),
      ));
    } catch (e) {
      if (mounted) showAppSnackBar(tr(context, 'ci_open_from_home'));
    }
  }

  void _openAvatarViewer() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AvatarViewerScreen(
          name: widget.name,
          avatarUrl: widget.avatarUrl,
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // BUILD
  // ---------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          _buildHeader(context),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
              child: Column(
                children: [
                  _actionsRow(),
                  const SizedBox(height: 18),
                  _carteNomDonne(),
                  const SizedBox(height: 16),
                  _infoCard(),
                  const SizedBox(height: 16),
                  _sharedMediaCard(),
                  const SizedBox(height: 16),
                  _groupesCommunsCard(),
                  _settingsCard(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // HEADER collapsible (dégradé + glass, avatar qui se réduit au scroll)
  // ---------------------------------------------------------------------------
  Widget _buildHeader(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final topPad = MediaQuery.of(context).padding.top;
    final gradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: dark
          // Plus de `const` ici : surfacesOf() est un appel, pas une constante.
          // Le `const` de la branche claire est conservé, elle n'a pas changé.
          ? [AlanyaColors.indigo, surfacesOf(context).surface]
          : const [AlanyaColors.terracotta, AlanyaColors.forest],
    );

    return SliverAppBar(
      pinned: true,
      stretch: true,
      expandedHeight: _expandedHeight,
      backgroundColor:
          dark ? surfacesOf(context).surface : AlanyaColors.terracottaDark,
      foregroundColor: Colors.white,
      elevation: 0,
      systemOverlayStyle: SystemUiOverlayStyle.light,
      flexibleSpace: LayoutBuilder(
        builder: (context, constraints) {
          final maxH = _expandedHeight + topPad;
          final minH = kToolbarHeight + topPad;
          final h = constraints.maxHeight;
          // t = 1 (déployé) → 0 (replié).
          final t = ((h - minH) / (maxH - minH)).clamp(0.0, 1.0);
          final avatarRadius = 34 + 24 * t; // 34 → 58
          return Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(decoration: BoxDecoration(gradient: gradient)),
              // Voile sombre en bas pour la lisibilité du texte.
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.center,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black26],
                  ),
                ),
              ),
              // Titre replié (apparaît quand le header se réduit).
              Positioned(
                top: topPad,
                left: 56,
                right: 56,
                height: kToolbarHeight,
                child: Opacity(
                  opacity: (1 - t * 1.6).clamp(0.0, 1.0),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(child: Text(
                      _nomEnTete,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                      ),
                    )),
                    if (widget.badge != null)
                      BadgeCompteWidget(widget.badge!, taille: 17),
                    ]),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 20,
                child: Opacity(
                  opacity: (t * 1.4 - 0.15).clamp(0.0, 1.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      GestureDetector(
                        onTap: _openAvatarViewer,
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.85),
                              width: 3,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.25),
                                blurRadius: 16,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: AvatarCircle(
                            name: widget.name,
                            avatarUrl: widget.avatarUrl,
                            radius: avatarRadius,
                            backgroundColor:
                                Colors.white.withValues(alpha: 0.22),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Flexible(
                              child: Text(
                                _nomEnTete,
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 23,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                  letterSpacing: -0.3,
                                ),
                              ),
                            ),
                            if (widget.badge != null)
                              BadgeCompteWidget(widget.badge!, taille: 22),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      _presenceLine(),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _presenceLine() {
    final label = _presenceLabel();
    if (label == null) return const SizedBox.shrink();
    final online = widget.isOnline;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (online) ...[
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              color: AlanyaColors.forestLight,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
        ],
        Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: Colors.white.withValues(alpha: 0.92),
          ),
        ),
      ],
    );
  }

  String? _presenceLabel() {
    if (widget.isOnline) return tr(context, 'presence_online');
    final ls = widget.lastSeen;
    if (ls == null) return null;
    final diff = DateTime.now().difference(ls);
    if (diff.inMinutes < 1) return tr(context, 'presence_just_now');
    if (diff.inMinutes < 60) return tr(context, 'presence_min', {'n': '${diff.inMinutes}'});
    if (diff.inHours < 24) return tr(context, 'presence_hour', {'n': '${diff.inHours}'});
    return tr(context, 'presence_day', {'n': '${diff.inDays}'});
  }

  // ---------------------------------------------------------------------------
  // ACTIONS RAPIDES
  // ---------------------------------------------------------------------------
  Widget _actionsRow() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _RoundAction(
          icon: Icons.call_rounded,
          label: tr(context, 'call_action'),
          onTap: () => _startCall("AUDIO"),
        ),
        _RoundAction(
          icon: Icons.chat_bubble_rounded,
          label: tr(context, 'message_action'),
          onTap: _openMessage,
        ),
        _RoundAction(
          icon: Icons.videocam_rounded,
          label: tr(context, 'video'),
          onTap: () => _startCall("VIDEO"),
        ),
        if (_boutonContact)
          _fiche == null
              ? _RoundAction(
                  icon: Icons.person_add_alt_1_rounded,
                  label: tr(context, 'add_action'),
                  onTap: _ajouter,
                  occupe: _ajoutEnCours,
                )
              : _RoundAction(
                  icon: Icons.person_remove_alt_1_rounded,
                  label: tr(context, 'remove'),
                  onTap: _retirer,
                  occupe: _ajoutEnCours,
                ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // INFORMATIONS
  // ---------------------------------------------------------------------------
  Widget _infoCard() {
    final statut = _statut ?? widget.statusMsg;
    final bio = statut?.isNotEmpty == true
        ? statut!
        : tr(context, 'ci_default_invite');
    final username = widget.username;
    return GlassCard(
      radius: 22,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Column(
        children: [
          _infoRow(
            icon: Icons.phone_rounded,
            // Ce n'est PAS un numero de telephone : c'est l'Alanya ID, que
            // l'application affiche partout ailleurs sous ce nom. L'etiquette
            // « Telephone » venait d'un copier-coller et promettait au lecteur
            // un numero qu'il pourrait composer sur un reseau classique.
            // La cle 'phone' reste juste ailleurs : l'ecran Pays / Mobile
            // montre, lui, un vrai numero de telephone.
            label: tr(context, 'alanya_id'),
            value: "#${_formatNumber(widget.publicNumber)}",
            onTap: () {
              Clipboard.setData(ClipboardData(text: widget.publicNumber));
              showAppSnackBar(tr(context, 'number_copied'));
            },
            trailing: Icons.copy_rounded,
          ),
          _divider(),
          _infoRow(
            icon: Icons.info_outline_rounded,
            label: tr(context, 'about'),
            value: bio,
          ),
          /*
           * 🔴 C'EST ICI QU'ON VA CHERCHER LE CODE DE SÉCURITÉ — modèle
           * WhatsApp, décision du user. La vérification n'a de sens que dans la
           * fiche du correspondant : c'est SA clé qu'on compare, pas un réglage
           * de l'application.
           */
          if (context.e2ee != null) ...[
            _divider(),
            /*
             * ⚠️ AUCUNE ACTIVATION ICI, ET C'EST TOUT LE CHANGEMENT DU
             * 16/10/2026 (demande du user). Cette rangée menait à l'ACTIVATION
             * du chiffrement quand la conversation n'était pas encore chiffrée :
             * elle réclamait donc le mot de passe du compte pour un geste qui
             * s'appelle « vérifier le code de sécurité ».
             *
             * Le chiffrement s'active désormais en UN SEUL endroit — les
             * réglages de l'application — et la sauvegarde se crée dans l'écran
             * « Sauvegarde chiffrée ». Ici, on MONTRE le code : pas de mot de
             * passe, rien qui change d'état.
             */
            _infoRow(
              icon: Icons.verified_user_outlined,
              label: tr(context, 'e2ee_reglage_titre'),
              value: tr(context, 'e2ee_verifier_membre'),
              trailing: Icons.chevron_right_rounded,
              onTap: _ouvrirVerification,
            ),
          ],
          if (username != null && username.isNotEmpty) ...[
            _divider(),
            _infoRow(
              icon: Icons.alternate_email_rounded,
              label: tr(context, 'username'),
              value: username,
            ),
          ],
        ],
      ),
    );
  }

  /// Ouvre l'écran de comparaison des codes de sécurité.
  ///
  /// ⚠️ IL N'EXIGE PLUS QU'UN MESSAGE AIT ÉTÉ ÉCHANGÉ : `ouvrirVerificationCle`
  /// ouvre la session lui-même — il va chercher le paquet de pré-clés et vérifie
  /// sa signature. Vérifier AVANT d'écrire est précisément à quoi sert un code
  /// de sécurité.
  ///
  /// Partagée avec le bandeau « code de sécurité modifié » : voir
  /// `verification_cle.dart`.
  Future<void> _ouvrirVerification() => ouvrirVerificationCle(context,
      pairId: widget.userId, nomPair: widget.name);

  Widget _infoRow({
    required IconData icon,
    required String label,
    required String value,
    VoidCallback? onTap,
    IconData? trailing,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 22, color: accentOf(context)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      value,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurface,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 10),
                Icon(trailing, size: 18, color: cs.onSurfaceVariant),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _divider() {
    final cs = Theme.of(context).colorScheme;
    return Divider(
      height: 1,
      thickness: 0.5,
      indent: 48,
      endIndent: 12,
      color: cs.onSurface.withValues(alpha: 0.08),
    );
  }

  // ---------------------------------------------------------------------------
  // MÉDIAS PARTAGÉS
  // ---------------------------------------------------------------------------
  Widget _sharedMediaCard() {
    final cs = Theme.of(context).colorScheme;
    final hasConv = widget.convId != null;
    final recent = (_sharedMedia ?? const <ConvMediaItem>[]).take(8).toList();
    return GlassCard(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      onTap: hasConv
          ? () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => SharedContentScreen(
                    convId: widget.convId!, title: widget.name),
              ))
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.perm_media_rounded,
                  size: 20, color: accentOf(context)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr(context, 'shared_media'),
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                    color: cs.onSurface,
                  ),
                ),
              ),
              if (_loadingMedia)
                const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2))
              else
                Text("${_sharedMedia?.length ?? 0}",
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14)),
              Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
            ],
          ),
          if (recent.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: SizedBox(
                height: 76,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  itemCount: recent.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final it = recent[i];
                    final d = it.chiffre;
                    // Toucher une vignette ouvre la galerie sur elle.
                    void ouvrir() => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => MediaGalleryViewer(
                                items: _sharedMedia!, initialIndex: i),
                          ),
                        );
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: SizedBox(
                        width: 76,
                        height: 76,
                        child: d != null
                            ? TuileMediaChiffre(
                                descripteur: d,
                                baseUrl: _baseUrl,
                                token: _token,
                                onOuvrir: ouvrir,
                              )
                            : GestureDetector(
                        onTap: ouvrir,
                        child: it.isVideo
                            ? const ColoredBox(
                                color: Color(0xFF1A1A2E),
                                child: Icon(Icons.play_circle_fill_rounded,
                                    color: Colors.white70, size: 30),
                              )
                            : CachedMedia(
                                url: it.url,
                                width: 76,
                                height: 76,
                                fit: BoxFit.cover),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          if (_sharedMedia != null && _sharedMedia!.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(tr(context, 'no_shared_media'),
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // PARAMÈTRES
  // ---------------------------------------------------------------------------
  /// LA LANGUE DU CORRESPONDANT — « auto » par défaut.
  ///
  /// 🔴 POURQUOI CE RÉGLAGE EXISTE (demande du user, 31/08/2026). La détection
  /// automatique se trompe souvent : « merci » est français, portugais et
  /// proche de l'italien, et un message de trois mots n'a pas de quoi trancher.
  /// L'utilisateur, lui, SAIT dans quelle langue son interlocuteur écrit. Le
  /// lui demander une fois vaut mieux que le deviner cent fois.
  ///
  /// ⚠️ « AUTO » N'EST PAS UNE LANGUE : c'est l'absence de consigne, et donc le
  /// mécanisme actuel — détection, puis mémoire de ce qu'on a observé chez
  /// cette personne. Le défaut ne s'écrit nulle part : ne rien stocker dit
  /// déjà « devine ».
  ///
  /// Une langue fixée PRIME sur tout, et l'observation cesse de la corriger
  /// (voir `core/memoire_langues.dart`).
  Widget _ligneLangue(ColorScheme cs) {
    return Material(
      type: MaterialType.transparency,
      child: ListTile(
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        leading: Icon(Icons.translate_rounded, color: accentOf(context)),
        title: Text(
          tr(context, 'ci_language_of', {'nom': widget.name}),
          style: TextStyle(
              fontSize: 15, fontWeight: FontWeight.w500, color: cs.onSurface),
        ),
        subtitle: Text(
          _langueFixee == null
              ? tr(context, 'lang_auto')
              : nomAutonyme(_langueFixee!),
          style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
        ),
        trailing: const Icon(Icons.chevron_right_rounded, size: 20),
        onTap: _choisirLangue,
      ),
    );
  }

  Future<void> _choisirLangue() async {
    // La liste, l'enregistrement et l'installation vivent dans
    // `widgets/choix_langue_interlocuteur.dart` : le bandeau de la conversation
    // ouvre exactement la même chose.
    final choix = await choisirLangueInterlocuteur(
      context,
      userId: widget.userId,
      nom: widget.name,
    );
    if (choix == null || !mounted) return;
    setState(() => _langueFixee = choix.langue);
    if (choix.langue != null) {
      await installerCoupleSiNecessaire(context, choix.langue!);
    }
  }

  Widget _settingsCard() {
    final cs = Theme.of(context).colorScheme;
    return GlassCard(
      radius: 22,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Column(
        children: [
          SwitchListTile.adaptive(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            secondary: Icon(
              _muted
                  ? Icons.notifications_off_rounded
                  : Icons.notifications_rounded,
              color: accentOf(context),
            ),
            title: Text(
              tr(context, 'set_notifications'),
              style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: cs.onSurface),
            ),
            subtitle: Text(
              _muted ? tr(context, 'ci_muted_state') : tr(context, 'ci_active_state'),
              style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
            ),
            value: !_muted,
            activeColor: positiveOf(context),
            onChanged: (on) => _toggleMuted(!on),
          ),
          _divider(),
          _ligneLangue(cs),
          _divider(),
          Material(
            type: MaterialType.transparency,
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: Icon(
                _isBlocked ? Icons.lock_open_rounded : Icons.block_rounded,
                color: AlanyaColors.error,
              ),
              title: Text(
                _isBlocked
                    ? tr(context, 'ci_unblock_name', {'nom': widget.name})
                    : tr(context, 'ci_block_name', {'nom': widget.name}),
                style: const TextStyle(
                    color: AlanyaColors.error,
                    fontWeight: FontWeight.w500,
                    fontSize: 15),
              ),
              onTap: _toggleBlock,
            ),
          ),
          _divider(),
          // SIGNALER (18/11/2026, exigence du Play Store).
          Material(
            type: MaterialType.transparency,
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: const Icon(Icons.flag_outlined, color: AlanyaColors.error),
              title: Text(
                tr(context, 'sig_titre_compte'),
                style: const TextStyle(
                    color: AlanyaColors.error,
                    fontWeight: FontWeight.w500,
                    fontSize: 15),
              ),
              onTap: () => SignalementSheet.ouvrir(
                context,
                SignalerCompte(
                  userId: widget.userId,
                  numero: _isBlocked || widget.publicNumber.isEmpty ? null : widget.publicNumber,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatNumber(String n) => formatAlanyaId(n);
}

/// Bouton d'action rond avec icône + label (micro-interaction au tap).
class _RoundAction extends StatelessWidget {
  const _RoundAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.occupe = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Action en cours : une roue à la place de l'icône, et plus d'appui.
  final bool occupe;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: accentOf(context).withValues(alpha: 0.12),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: occupe ? null : onTap,
            child: SizedBox(
              width: 60,
              height: 60,
              child: occupe
                  ? Padding(
                      padding: const EdgeInsets.all(19),
                      child: CircularProgressIndicator(
                          strokeWidth: 2.2, color: accentOf(context)),
                    )
                  : Icon(icon, color: accentOf(context), size: 26),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: cs.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
