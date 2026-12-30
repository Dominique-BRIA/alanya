// chat_screen.dart — WhatsApp previews COMPLET (thumbnails vidéo, PDF, waveform, grille)
import 'dart:async';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';
import '../../../widgets/texte_en_lignes.dart';
import '../../../core/lignes_message.dart';
import '../../../services/e2ee/e2ee_fil.dart' show MessageClair;
import '../../../services/e2ee/e2ee_fournisseur.dart';
import '../../../services/e2ee/e2ee_groupe_eclairage.dart';
import '../../../services/e2ee/e2ee_groupe_fil.dart' show CleGroupeAbsente, EchecGroupe;
import '../../../services/e2ee/e2ee_media.dart';
import '../../../services/e2ee/e2ee_media_envoi.dart';
import '../../../widgets/e2ee/e2ee_widgets.dart';
import '../frontiere_chiffrement.dart';
import '../envois_chiffres_fil.dart';
import '../envoi_morceaux/envoi_morceaux_chiffre.dart';
import '../fusion_releve.dart';
import '../statut_envoi.dart';
import 'dart:convert' show base64Decode;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;

import '../../../core/device_registry.dart';
import '../../../core/avec_reprises.dart';
import '../../../core/detecteur_capture.dart';
import '../../../core/compression_image.dart';
import '../../../core/connectivity_service.dart';
import '../../../core/conversation_cache.dart';
import '../../../core/delais_message.dart';
import '../../../core/detecteur_copie_signee.dart';
import '../../../core/signature_document.dart' show NatureSignature, natureSignature;
import '../../../core/memoire_langues.dart';
import '../../../core/message_cache.dart';
import '../../../core/texte_recherche.dart';
import '../../../core/messages_systeme.dart';
import '../../../core/whatsapp_text.dart';
import '../../../core/whatsapp_format_input.dart';
import '../../../core/whatsapp_editing_controller.dart';
import '../../../core/outbox.dart';
import '../../../core/call_cache.dart';
import '../../../core/call_status.dart';
import '../../../models/call_record.dart';
import '../../calls/calls_repository.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../../core/api_client.dart';
import '../../../core/app_snackbar.dart';
import '../../../core/audio_player.dart';
import '../../../core/downloader.dart';
import '../../../core/telechargement_suivi.dart';
import '../../../core/notification_settings.dart';
import '../../../core/presence_store.dart';
import '../../../core/realtime_client.dart';
import '../../../core/ringtone_service.dart';
import '../../../core/sonneries_listes.dart';
import '../../../core/token_storage.dart';
import '../../../core/voice_recorder.dart';
import '../../../core/locale_controller.dart';
import '../../../core/traduction_appareil.dart';
import '../../../core/traduction_auto.dart';
import '../../../l10n/app_localizations.dart';
import '../../../models/message.dart';
import '../../../models/message_payload.dart';
import '../../../models/conversation.dart';
import '../../../theme/alanya_theme.dart';
import '../../../models/groupe_reglages.dart';
import '../../../widgets/auth_network_image.dart';
import '../../../widgets/avatar_circle.dart';
import '../../../widgets/badge_compte.dart';
import '../../../widgets/chargement.dart';
import '../../../core/noms_donnes.dart';
import '../../../models/badge_compte.dart';
import '../../../widgets/choix_langue_interlocuteur.dart';
import '../../../widgets/contact_share_sheet.dart';
import '../../../widgets/dialogue_protection_pdf.dart';
import '../../../widgets/dialogues_traduction.dart';
import '../../../widgets/motif_background.dart';
import '../../../widgets/selecteur_emojis.dart';
import '../widgets/bulle_media_chiffre.dart';
import '../widgets/bulle_boutons.dart';
import '../../stickers/bulle_sticker.dart';
import '../../stickers/stickers_service.dart';
import '../widgets/bulle_vue_unique.dart';
import 'visionneur_vue_unique.dart';
import '../../account/screens/avatar_viewer_screen.dart';
import '../../auth/auth_controller.dart';
import '../../calls/call_controller.dart';
import '../../calls/message_erreur_appel.dart';
import '../../calls/ouvrir_appel_en_cours.dart';
import '../../contacts/contacts_repository.dart';
import '../../contacts/screens/contact_info_screen.dart';
import '../../account/screens/profile_screen.dart';
import '../../contacts/verification_cle.dart';
import '../../group/screens/group_info_screen.dart';
import '../../media/media_repository.dart';
import '../../status/ouvrir_statut.dart';
import '../../settings/screens/translation_screen.dart';
import '../chat_repository.dart';
import '../envoi_media.dart';
import '../envoi_media_store.dart';
import '../groupe_medias.dart';
import '../medias_partages.dart';
import '../widgets/activity_indicator.dart';
import 'pdf_viewer_screen.dart';
import 'media_caption_screen.dart';
import '../../../core/compression_envoi.dart';
import '../../../core/partage_entrant.dart';
import '../../../core/plafond_media.dart';
import 'media_gallery_picker_screen.dart';
import 'location_share_screen.dart';

// ── Imports previews WhatsApp ──
import '../../../widgets/media/image_bubble.dart';
import '../../../widgets/media/video_bubble.dart';
import '../../../widgets/media/document_bubble.dart';
import '../../../widgets/media/audio_bubble.dart';
import '../../../widgets/media/reply_media_preview.dart';
import '../../../widgets/media/media_grid.dart';
import '../../../widgets/media/contact_bubble.dart';
import '../../../widgets/media/location_bubble.dart';
import '../../../widgets/media/sending_media_bubble.dart';
import '../chat_media_integration.dart';
import '../../../widgets/media/gps_preview.dart';
import 'media_gallery_viewer.dart';
import '../preparations_envoi.dart';
import '../transfert_appareil.dart';
import '../sortie_document_sensible.dart';
import '../../../services/e2ee/e2ee_media_ouverture.dart';
import 'dart:io' show File;
import 'package:path_provider/path_provider.dart' show getTemporaryDirectory;
import 'package:share_plus/share_plus.dart';
import '../../../widgets/media/media_picker_sheet.dart';
import '../../../core/erreur_lisible.dart';
import '../../signalement/signalement_sheet.dart';

class ChatScreen extends StatefulWidget {
  static String? activeConvId;
  const ChatScreen({
    super.key,
    required this.convId,
    required this.title,
    this.isGroup = false,
    this.memberNames = const {},
    this.avatarUrl,
    this.otherUserId,
    this.otherPublicNumber,
    this.otherStatusMsg,
    this.contactId,
    this.isBlocked = false,
    this.otherIsOnline = 0,
    this.otherLastSeen,
    this.partage,
  });
  final String convId;

  /// Ce qu'une autre application vient de partager vers cette conversation
  /// (07/10/2026) : envoyé dès l'ouverture — aperçu pour un fichier, champ
  /// pré-rempli pour un texte. Voir `partage_vers_alanya.dart`.
  final PartageRecu? partage;
  final String title;
  final bool isGroup;
  final Map<String, String> memberNames;
  final String? avatarUrl;
  final String? otherUserId;
  final String? otherPublicNumber;
  final String? otherStatusMsg;
  final String? contactId;
  final bool isBlocked;
  final int otherIsOnline;
  final DateTime? otherLastSeen;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen>
    with
        ChatMediaIntegrationMixin,
        WidgetsBindingObserver,
        SingleTickerProviderStateMixin {
  /// Battement du chevron au-dessus du micro, qui indique « glisse vers le
  /// haut pour verrouiller ». Il tourne en boucle tant que l'écran vit ; le
  /// chevron n'est de toute façon affiché que pendant un enregistrement non
  /// verrouillé, donc rien ne s'anime à l'écran le reste du temps.
  ///
  /// Créé dans initState et NON par un initialiseur `late final` : celui-ci
  /// est paresseux, et si l'utilisateur n'enregistre aucun vocal, le premier
  /// accès serait `dispose()` — qui créerait alors un ticker sur un State en
  /// cours de destruction.
  late final AnimationController _lockPulse;
  final _inputCtrl = WhatsappFormattingController();
  final _inputFocus = FocusNode();
  final _scrollCtrl = ScrollController();
  List<Message> _messages = [];
  List<CallRecord> _callsForConv = [];
  List<dynamic> _combined = [];
  /// Indice du premier message chiffré dans `_combined` — là où se place la
  /// bande « à partir d’ici, chiffré ». Recalculé avec `_combined`, pas à
  /// chaque bulle affichée.
  int? _frontiere;
  bool _loading = true;

  /// Barre de mise en forme dépliée par le bouton « A » du composeur.
  bool _formatBarOpen = false;

  /// Le champ contient-il quelque chose ? Pilote le bouton rond du composeur,
  /// qui montre le micro quand le champ est vide et l'envoi dès qu'on écrit.
  bool _hasText = false;

  /// Panneau d'emojis déplié par le bouton smiley, à gauche du champ.
  bool _emojiPanelOpen = false;

  /// Doigt posé sur le micro. Distinct de `_recording`, qui ne passe à vrai
  /// qu'une fois l'enregistrement réellement démarré : l'agrandissement doit
  /// répondre à l'appui, pas attendre l'ouverture du fichier audio.
  bool _micHeld = false;
  Timer? _pollTimer;
  StreamSubscription<Map<String, dynamic>>? _rtSub;
  /// Les relèves lancées ailleurs (l’accueil, pour l’aperçu de la liste).
  StreamSubscription<List<MessageClair>>? _relevesSub;
  StreamSubscription<Set<String>>? _restaurationsSub;
  bool _wasBusy = false;
  // _myId reflète TOUJOURS l'utilisateur courant. Un getter (au lieu d'un champ
  // figé au chargement) évite un état périmé/null : si l'auth se charge en
  // différé, l'ancien code laissait _myId = null, ce qui inversait l'alignement
  // des bulles (nos propres messages affichés côté « reçu »).
  String? get _myId {
    try {
      return context.read<AuthController>().user?.id;
    } catch (_) {
      return null;
    }
  }

  /// Noms des membres du GROUPE, lus sur le serveur à l'ouverture.
  ///
  /// 🔴 « MEMBRE » S'AFFICHAIT À LA PLACE DES NOMS (signalé sur device le
  /// 30/08/2026). Le nom d'un expéditeur ne vient PAS du message — le serveur
  /// n'envoie que `senderId` — mais d'une carte `id → nom` que l'écran reçoit à
  /// sa construction, `widget.memberNames`. Elle a deux trous :
  ///   1. **elle est figée** : quelqu'un ajouté au groupe après l'ouverture de
  ///      l'écran n'y est jamais, et reste « Membre » tant qu'on ne ressort pas ;
  ///   2. **elle est parfois vide** : l'écran s'ouvre aussi depuis l'écran
  ///      d'appel, qui ne la passe pas — là, TOUT LE MONDE est « Membre ».
  ///
  /// On lit donc les membres à l'ouverture, et cette carte-ci prime. Elle ne
  /// remplace pas `widget.memberNames` : celle-ci sert pendant le temps de
  /// l'aller-retour réseau, et de repli si l'appel échoue.
  Map<String, String> _membresCharges = const {};

  /// Vrai pendant une relecture des membres, pour ne pas en lancer dix.
  bool _relitLesMembres = false;

  /// JUSQU'OÙ CHAQUE MEMBRE A LU, en millisecondes.
  ///
  /// 🔴 UN COMPTEUR, ET NON DES COCHES BLEUES, et ce n'est pas cosmétique : la
  /// règle « tous ont lu » se laisse BLOQUER PAR UN SEUL membre qui a coupé ses
  /// accusés de lecture. Son horodatage n'avance jamais, et les coches du
  /// groupe entier ne passeraient plus — sans que personne comprenne pourquoi.
  /// Un compteur, lui, ne se bloque pas : le discret n'est simplement pas
  /// compté.
  ///
  /// Semée par les membres à l'ouverture, avancée par les trames `read`.
  /// Même règle que le web (`260ccd2`), à qui elle est reprise.
  final Map<String, int> _lecturesParMembre = {};

  /// Note qu'un membre a lu jusqu'à [quandMs], sans jamais reculer.
  ///
  /// ⚠️ LE `max` COMPTE : les trames arrivent dans le désordre, et une trame
  /// ancienne rejouée ferait reculer un membre, donc baisser le compteur sous
  /// les yeux de l'expéditeur.
  void _avanceLecture(String userId, int quandMs) {
    final connu = _lecturesParMembre[userId] ?? 0;
    if (quandMs > connu) _lecturesParMembre[userId] = quandMs;
  }

  /// Combien de membres ont lu ce message — hors moi.
  ///
  /// Rend `0` hors groupe : la bulle n'affiche alors rien, les deux coches
  /// suffisent à deux.
  int _nbLectures(Message m) {
    if (!widget.isGroup || m.senderId != _myId) return 0;
    final envoye = m.createdAt.millisecondsSinceEpoch;
    var n = 0;
    for (final entree in _lecturesParMembre.entries) {
      if (entree.key == _myId) continue;
      if (entree.value >= envoye) n++;
    }
    return n;
  }

  /// Relit les membres du groupe.
  ///
  /// Silencieux en cas d'échec : un nom manquant se replie sur « Membre », ce
  /// qui reste lisible — alors qu'une erreur à l'ouverture d'une conversation
  /// ne servirait à rien à personne.
  Future<void> _chargeMembres() async {
    if (_relitLesMembres) return;
    _relitLesMembres = true;
    final repo = context.read<ChatRepository>();
    // La copie du téléphone d'abord : noms, rôle d'administrateur et lectures
    // sont là tout de suite, la version du serveur les corrige ensuite.
    final copie = await repo.getGroupMembersEnCache(widget.convId);
    if (copie != null && mounted && _membresCharges.isEmpty) {
      _appliqueMembres(copie);
    }
    final reglagesCopie = await repo.reglagesGroupeEnCache(widget.convId);
    if (reglagesCopie != null && mounted && _reglagesGroupe == null) {
      setState(() => _reglagesGroupe = reglagesCopie);
    }
    try {
      final membres = await repo.getGroupMembers(widget.convId);
      if (!mounted) return;
      _appliqueMembres(membres);
      final reglages = repo.reglagesConnus[widget.convId];
      if (reglages != null) setState(() => _reglagesGroupe = reglages);
    } catch (_) {
      // Repli sur `widget.memberNames` : rien à dire à l'utilisateur.
    } finally {
      _relitLesMembres = false;
    }
  }

  /// Les noms de PROFIL des membres, sans les noms que je leur ai donnés : une
  /// mention part dans le texte du message, chez tout le groupe — elle ne doit
  /// jamais révéler un nom privé (même règle que Talky).
  Map<String, String> _nomsProfil = {};

  /// Photo et Alanya ID de chaque membre (14/11/2026) : la photo se pose à côté
  /// du nom de l'expéditeur, le numéro ouvre sa fiche avec « Ajouter ».
  Map<String, String> _photosMembres = {};
  Map<String, String> _numerosMembres = {};

  void _appliqueMembres(List<Map<String, dynamic>> membres) {
    _photosMembres = {
      for (final m in membres)
        if (m["id"] is String && (m["avatarUrl"] as String?)?.isNotEmpty == true)
          m["id"] as String: m["avatarUrl"] as String,
    };
    _numerosMembres = {
      for (final m in membres)
        if (m["id"] is String && (m["publicNumber"] as String?)?.isNotEmpty == true)
          m["id"] as String: m["publicNumber"] as String,
    };
    _nomsProfil = {
      for (final m in membres)
        if (m["id"] is String)
          m["id"] as String:
              (m["pseudo"] as String?) ?? (m["publicNumber"] as String? ?? ""),
    };
    setState(() {
      _membresCharges = {
        for (final m in membres)
          if (m["id"] is String)
            // Le nom que J'AI donné à ce membre passe devant (`NomsDonnes`).
            m["id"] as String: NomsDonnes.nomPour(m["id"] as String,
                (m["pseudo"] as String?) ?? (m["publicNumber"] as String? ?? "")),
      };
      // Suis-je ADMINISTRATEUR de ce groupe ? Seul lui peut écrire
      // « @tout le monde » — la route des membres rend déjà le rôle.
      _jeSuisAdmin = membres.any((m) =>
          m["id"] == _myId && (m["role"] as String?)?.toUpperCase() == "ADMIN");
      /*
       * SEMENCE DU COMPTEUR DE LECTURES : ce que les membres avaient déjà lu
       * AVANT qu'on ouvre. Les trames `read` ne racontent que la suite.
       *
       * Sans elle, le compteur repartirait de zéro à chaque ouverture du
       * groupe, et tout ce qui a été lu pendant qu'on regardait ailleurs
       * serait invisible.
       */
      for (final m in membres) {
        final id = m["id"];
        final brut = m["lastReadAt"];
        if (id is! String || brut is! String) continue;
        final quand = DateTime.tryParse(brut);
        if (quand == null) continue;
        _avanceLecture(id, quand.millisecondsSinceEpoch);
      }
    });
  }

  /// Nom à afficher pour un expéditeur, dans un groupe.
  ///
  /// ⚠️ Une seule relecture est déclenchée par identifiant inconnu, et jamais
  /// depuis `build` — un appel réseau dans une méthode de construction
  /// repartirait à chaque image. D'où le report par `addPostFrameCallback`.
  String _nomExpediteur(String? senderId) {
    if (senderId == null) return "Membre";
    final connu = _membresCharges[senderId] ?? widget.memberNames[senderId];
    if (connu != null && connu.isNotEmpty) return connu;
    // Inconnu : c'est probablement quelqu'un qui vient d'être ajouté au groupe.
    if (!_relitLesMembres) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _chargeMembres());
    }
    return "Membre";
  }

  // Couleurs theme-aware (mode Nuit).
  bool get _dark => Theme.of(context).brightness == Brightness.dark;

  /// Vrai en thème Noir. Ne sert QUE dans la branche `_dark` des getters
  /// ci-dessous : le mode clair ne passe jamais par ici et reste donc figé.
  bool get _noir => estNoir(context);

  /// Vrai en thème Blanc. Symétrique de [_noir] : n'intervient que dans la
  /// branche CLAIRE, donc le thème Clair d'origine reste figé.
  bool get _blanc => estBlanc(context);

  // En Blanc, l'en-tête est blanc à texte sombre — comme la référence — et non
  // terre cuite à texte blanc.
  Color get _appBarBg => _dark
      ? surfacesOf(context).surface
      : (_blanc ? Colors.white : AlanyaColors.terracotta);
  Color get _onAppBar => _dark
      ? (_noir ? AlanyaColors.noirTexte : AlanyaColors.craie)
      : (_blanc ? AlanyaColors.blancTexte : Colors.white);
  Color get _onAppBarSub => _dark
      ? (_noir ? AlanyaColors.noirTexte2 : AlanyaColors.craie2)
      : (_blanc ? AlanyaColors.blancTexte2 : Colors.white70);
  Color get _composerBg => _dark
      ? surfacesOf(context).surface
      : (_blanc ? Colors.white : AlanyaColors.cream);
  // Les bulles viennent désormais de la ThemeExtension. Les valeurs y ont été
  // relevées sur ce code, pas choisies : Nuit et Clair rendent à l'identique.
  Color get _sentBubbleColor => surfacesOf(context).bulleEnvoyee;
  Color get _recvBubbleColor => surfacesOf(context).bulleRecue;
  Color _bubbleTextColor(bool mine) => mine
      ? surfacesOf(context).texteBulleEnvoyee
      : surfacesOf(context).texteBulleRecue;
  // Le mode clair reste EXACTEMENT ce qu'il était : seules les branches Nuit
  // et Noir varient (cf. helper themed() dans alanya_theme.dart).
  Color get _muted => _dark
      ? (_noir ? AlanyaColors.noirTexte2 : AlanyaColors.craie2)
      : (_blanc ? AlanyaColors.blancTexte2 : Colors.black54);
  Color get _muted45 => _dark
      ? (_noir ? AlanyaColors.noirTexte2 : AlanyaColors.craie2)
      : (_blanc ? AlanyaColors.blancTexte2 : Colors.black45);
  Color get _mutedIcon => _dark
      ? (_noir ? AlanyaColors.noirTexte2 : AlanyaColors.craie2)
      : (_blanc ? AlanyaColors.blancTexte2 : AlanyaColors.grey400);
  Color get _accent => _dark
      ? (_noir ? AlanyaColors.teal : AlanyaColors.terracottaNuit)
      : (_blanc ? AlanyaColors.teal : AlanyaColors.terracotta);
  Color get _accentSoft => _dark
      ? (_noir ? AlanyaColors.teal : AlanyaColors.terracottaNuitLight)
      : (_blanc ? AlanyaColors.teal : AlanyaColors.terracotta);
  Color get _iconNeutral => _dark
      ? (_noir ? AlanyaColors.noirTexte2 : AlanyaColors.craie2)
      : (_blanc ? AlanyaColors.blancTexte2 : AlanyaColors.chocolate);
  Color get _positive => _dark
      ? (_noir ? AlanyaColors.teal : AlanyaColors.indigoLight)
      : AlanyaColors.forest;
  Color get _danger => _dark
      ? (_noir ? AlanyaColors.erreurNoir : AlanyaColors.erreurNuit)
      : Colors.red;
  Color get _hairline => _dark
      ? (_noir ? AlanyaColors.noirLigne : AlanyaColors.ligne)
      : (_blanc ? AlanyaColors.blancLigne : AlanyaColors.sand);
  Color get _cardBg => _dark ? surfacesOf(context).surface : Colors.white;

  /// Fond des pastilles système du fil (date, message éphémère…).
  Color get _pillBg => _dark
      ? surfacesOf(context).surfaceHaute.withValues(alpha: 0.9)
      : Colors.black.withValues(alpha: 0.06);

  /// Fond du bloc de citation dans une bulle reçue. En Nuit, le modèle demande
  /// un creux plus sombre que la bulle ; en clair on garde le sable et son
  /// opacité d'origine, qui diffère selon l'emplacement d'où l'appel vient.
  // Le fond d'une citation dans une bulle REÇUE. En Noir, la bulle est
  // blanche et la citation y fait un bloc SOMBRE, à texte BLANC (10/12/2026,
  // demande du user : « le texte doit être du blanc ») — voir [_citationTexte].
  // Avant : un voile noir à 35 % sous du texte foncé, peu lisible.
  Color _quoteBgRecv(double lightAlpha) => estNoir(context)
      ? AlanyaColors.noir3
      : _dark
          ? surfacesOf(context).fond.withValues(alpha: 0.35)
          : AlanyaColors.sand.withOpacity(lightAlpha);

  /// Bandeau d'enregistrement vocal en cours.
  Color get _recordBg => _dark
      ? AlanyaColors.erreurNuit.withValues(alpha: 0.16)
      : Colors.red.shade50;

  // Le jeton connu dès le premier tracé (01/11/2026) : les images n'attendent
  // pas la lecture du coffre sécurisé pour s'afficher.
  String? _token = TokenStorage.accesConnu;

  /// Les envois de médias CHIFFRÉS en cours, par identifiant provisoire : le
  /// fichier (pour la vignette), l'avancement de la PRÉPARATION (chiffrement)
  /// et celui du téléversement.
  final Map<
      String,
      ({
        MediaPickResult fichier,
        ValueNotifier<double> preparation,
        ValueNotifier<double> progression,
      })> _envoisChiffres = {};

  /// Envoi chiffré en morceaux : identifiant du message → bulle d'attente de
  /// CET écran (27/10/2026). Tant qu'elle existe, la copie du message ne
  /// s'affiche pas en double à côté d'elle.
  final Map<String, String> _bulleDeMessage = {};

  /// Les envois que j'ai annulés : leur fin en erreur ne mérite pas d'alerte.
  final Set<String> _annulesParMoi = {};

  /// Envois chiffrés annulés PENDANT leur préparation (21/11/2026), par
  /// identifiant de bulle : l'envoi s'arrête à l'étape suivante, sans que le
  /// cliquet avance ni qu'aucun message parte.
  final Set<String> _annuleesEnPreparation = {};

  /// L'envoi en morceaux derrière une bulle d'attente, une fois confié.
  EnvoiMorceauxSuivi? _envoiDeBulle(String tempId) {
    for (final e in _bulleDeMessage.entries) {
      if (e.value == tempId) return _envoiEnCoursDe(e.key);
    }
    return null;
  }

  /// ✕ sur un envoi chiffré (29/10/2026) : Android cesse d'envoyer, le serveur
  /// efface le fichier partiel et la publication prévue, et la copie locale
  /// du message disparaît — il ne partira jamais.
  Future<void> _annulerEnvoiChiffre(EnvoiMorceauxSuivi s) async {
    _annulesParMoi.add(s.reservation.id);
    final id = s.messageId;
    final tempId = id == null ? null : _bulleDeMessage[id];
    await SuiviEnvoisMorceaux.instance.abandonner(s.reservation);
    if (id != null) await MessageCache.remove(id);
    if (!mounted) return;
    setState(() {
      _messages =
          _messages.where((m) => m.id != id && m.id != tempId).toList();
      _rebuildCombined();
    });
  }

  /// L'envoi en morceaux encore en cours de ce message, s'il y en a un.
  EnvoiMorceauxSuivi? _envoiEnCoursDe(String messageId) {
    for (final s in SuiviEnvoisMorceaux.instance.enCoursPour(widget.convId)) {
      if (s.messageId == messageId) return s;
    }
    return null;
  }
  String _baseUrl = "";
  bool _uploading = false;

  // Les envois de médias ne sont plus un état de cet écran : ils vivent dans
  // `EnvoiMediaStore`, qui leur survit (voir l'en-tête de ce magasin).

  final _voiceRecorder = VoiceRecorder();
  bool _recording = false;
  DateTime? _recordStarted;
  bool _recordLocked = false;

  /// Le vocal verrouillé partira à VUE UNIQUE (le « 1 » de la barre
  /// d'enregistrement). Remis à faux à chaque nouvel enregistrement.
  bool _vocalVueUnique = false;
  Duration _recordDuration = Duration.zero;
  Timer? _recordTimer;
  bool _voiceActive = false;
  // Indicateurs temps réel (émission) : "en train d'écrire" / "enregistre".
  late final RealtimeClient _rt;
  Timer? _typingDebounce;
  bool _typingSent = false;
  bool _recordingSent = false;
  // Réception : activité du correspondant.
  //
  // 🔁 14/11/2026 : PAR PERSONNE, et non un simple oui/non. Dans un groupe,
  // plusieurs membres peuvent écrire à la fois, et l'écran doit dire QUI
  // (« Ana écrit… », comme l'application de référence). Chaque entrée porte
  // son filet de sécurité : effacée si aucun « stop » n'arrive.
  final Map<String, Timer> _ecrivent = {};
  final Map<String, Timer> _enregistrent = {};

  /// Le dernier membre qui s'est mis à écrire ou à enregistrer : c'est lui
  /// qu'on nomme quand plusieurs le font.
  String? _dernierActif;

  bool get _peerTyping => _ecrivent.isNotEmpty;
  bool get _peerRecording => _enregistrent.isNotEmpty;

  /// Le nom à afficher pour l'activité en cours, dans un groupe seulement.
  String? _nomActif(Map<String, Timer> actifs) {
    if (!widget.isGroup || actifs.isEmpty) return null;
    final uid = actifs.containsKey(_dernierActif) ? _dernierActif! : actifs.keys.last;
    return uid.isEmpty ? null : _nomExpediteur(uid);
  }
  Message? _replyTo;
  Message? _editing; // message en cours d'édition (compose = mode édition)
  /*
   * Ce que l'écran a déjà affiché et que le serveur peut encore REFUSER —
   * délai de 2 h ou de 24 h franchi selon SON horloge (07/10/2026). On garde
   * le message d'avant jusqu'à la confirmation (`message_edited`,
   * `message_deleted`), pour le remettre si le refus arrive.
   */
  final Map<String, Message> _modifsEnAttente = {};
  final Map<String, Message> _suppressionsEnAttente = {};

  // ── Sélection d'un message (interaction long-press façon WhatsApp) ──
  String? _selectedMessageId;
  OverlayEntry? _actionsOverlay;

  // ── Message épinglé (partagé à la conversation) ──
  String? _pinnedMessageId;

  // ── Messages éphémères : minuteur de la conversation (0 = désactivé) ──
  int _disappearingSeconds = 0;

  // ── Recherche dans la conversation ──
  bool _searchMode = false;
  final _searchCtrl = TextEditingController();
  Timer? _searchDebounce;
  List<String> _searchResultIds = [];
  int _searchIndex = 0;
  bool _searchLoading = false;
  String? _highlightedMessageId;
  final Map<String, GlobalKey> _messageKeys = {};
  final Map<String, ReplyPreview> _replySnapshots = {};
  /// Les traductions AFFICHÉES, par identifiant de message.
  ///
  /// 🔴 ELLES SURVIVENT À L'ÉCRAN depuis le 31/08/2026 : la carte est semée
  /// depuis `MessageCache` à l'ouverture et écrite à chaque traduction. Avant,
  /// elle ne vivait que le temps de la conversation ouverte — sortir et revenir
  /// effaçait tout, et il fallait retraduire chaque message un par un.
  final Map<String, String> _translations = {};

  /// La langue D'ORIGINE de chaque message traduit, pour l'afficher.
  ///
  /// Absente quand il n'y avait rien à traduire : la bulle n'annonce alors
  /// aucune traduction, puisqu'il n'y en a pas eu.
  final Map<String, String> _sourceTraduction = {};

  /// Charge les traductions déjà faites pour cette conversation.
  ///
  /// ⚠️ FILTRÉ SUR LA LANGUE DE LECTURE COURANTE : une traduction faite vers
  /// une autre langue n'est pas affichée. Elle reste en base — revenir à sa
  /// langue précédente y retrouve son fil déjà traduit.
  Future<void> _chargeTraductions() async {
    if (!mounted) return;
    final cible = context.read<LocaleController>().languageCode;
    try {
      final connues = await MessageCache.traductionsDe(widget.convId, cible);
      if (!mounted || connues.isEmpty) return;
      setState(() {
        for (final e in connues.entries) {
          _translations[e.key] = e.value.texte;
          final src = e.value.source;
          if (src != null) _sourceTraduction[e.key] = src;
        }
      });
    } catch (_) {
      // Cache illisible : on repart sans traduction, elles se referont à la
      // demande. Rien à dire à l'utilisateur.
    }
  }
  final Set<String> _translating = {};

  // Lot D — scroll infini (chargement des messages plus anciens).
  bool _loadingOlder = false;
  bool _hasMoreOlder = true;
  bool _loadedOlder = false;

  @override
  void initState() {
    super.initState();
    _lockPulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    ChatScreen.activeConvId = widget.convId;
    // « X a fait une capture d'écran » (29/10/2026) : cette conversation est
    // au sommet de la pile tant qu'elle est ouverte, fichiers ouverts compris.
    final repoCapture = context.read<ChatRepository>();
    _jetonCapture = DetecteurCapture.instance.entrer(widget.convId, () async {
      await repoCapture.signalerCapture(widget.convId);
      if (mounted) await _load();
    });
    if (widget.isGroup) _chargeMembres();
    // Avant `_load()` : les traductions n'attendent pas le réseau, et une bulle
    // qui s'affiche traduite dès la première image vaut mieux qu'une bulle qui
    // se traduit sous les yeux une seconde plus tard.
    _chargeTraductions();
    _lireOfficiel();
    _load();
    _loadPinned();
    _loadDisappearing();
    if (widget.partage != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _traiterPartage());
    }
    _scrollCtrl.addListener(_onScroll);
    // Le basculement micro ↔ envoi écoute le CONTRÔLEUR et non `onChanged` :
    // le texte change aussi sans frappe — mise en forme WhatsApp appliquée à
    // la sélection, insertion d'un emoji, vidage après envoi. `onChanged` ne
    // voit aucun de ces cas et le bouton resterait sur le mauvais symbole.
    _inputCtrl.addListener(_onInputTextChanged);
    final rt = context.read<RealtimeClient>();
    _rt = rt;
    rt.connect();
    // Envois en cours dans CETTE conversation, éventuellement lancés avant
    // qu'on n'en sorte : on s'abonne pour suivre leur progression, et
    // `_rebuildCombined` en refait les bulles.
    EnvoiMediaStore.instance.addListener(_surEnvois);
    PreparationsEnvoi.instance.addListener(_surEnvois);
    _rtSub = rt.events.listen(_onRealtimeEvent);
    unawaited(_chargerVerrou());
    // ⚠️ Une relève faite par un AUTRE écran doit aussi remplir ce fil : une
    // enveloppe ne se relève qu’une fois. Voir `PileE2ee.releves`.
    _relevesSub = context.e2ee?.releves.listen(_appliquerReleve);
    // ⚠️ La reprise de l'archive au démarrage peut finir APRÈS l'ouverture du
    // fil : elle le dit ici. Voir `E2eeSauvegarde.restaurations`.
    _restaurationsSub =
        context.e2ee?.sauvegarde.restaurations.listen(_surRestauration);
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) => _poll());
    // Comme pour les messages : on utilise le serveur temps réel (WebSocket / WebRTC signaling)
    // pas de Timer polling pour les appels, juste event-driven
    context.read<CallController>().addListener(_onCallActivity);
    WidgetsBinding.instance.addObserver(this);
  }

  /// Suit le remplissage du champ pour choisir le symbole du bouton rond.
  ///
  /// `setState` n'est appelé que sur un vrai changement d'état (vide ↔ rempli),
  /// pas à chaque caractère : le listener se déclenche aussi à chaque
  /// déplacement du curseur.
  void _onInputTextChanged() {
    _majRequeteMention();
    final rempli = _inputCtrl.text.trim().isNotEmpty;
    if (rempli == _hasText) return;
    setState(() => _hasText = rempli);
  }

  // ══════════════════════════════════════════════
  // MENTIONS @ — GROUPES SEULEMENT
  // ══════════════════════════════════════════════

  /// Les comptes désignés par un `@` dans le texte en cours de rédaction.
  ///
  /// 🔴 UNE MENTION DÉSIGNE UNE PERSONNE, PAS UNE CHAÎNE. Le texte porte
  /// « @Dominique » en clair — lisible partout, y compris par un client qui
  /// ignore les mentions — et cette liste retient QUI a été choisi. Sans elle,
  /// notifier reviendrait à deviner un pseudo, ce qui échoue dès que deux
  /// membres portent le même nom.
  final List<MentionMessage> _mentionsEnCours = [];

  /// Ce qui suit le `@` en cours de frappe, ou `null` si l'on n'est pas dans
  /// une mention. Chaîne VIDE = « @ » seul, la liste s'affiche entière.
  String? _requeteMention;

  /// Vrai si je suis ADMINISTRATEUR de ce groupe.
  ///
  /// Conditionne la seule entrée réservée : « @tout le monde ». Le reste des
  /// mentions est ouvert à tous les membres, comme sur WhatsApp.
  bool _jeSuisAdmin = false;

  /// Le groupe lui-même (01/11/2026) : mode annonce et bannière d'arrivée.
  ReglagesGroupe? _reglagesGroupe;

  /// Groupe en mode annonce et je n'en suis pas admin : pas de champ de
  /// saisie, un avis à la place — le serveur refuserait de toute façon.
  bool get _annonceSansMoi =>
      widget.isGroup && (_reglagesGroupe?.adminsSeulsEcrivent ?? false) && !_jeSuisAdmin;

  /// JE NE FAIS PLUS PARTIE DE CE GROUPE (recette du 10/12/2026). Retiré ou
  /// parti : les messages déjà lus restent, mais la zone de saisie laisse la
  /// place à une phrase qui le dit. Appris par le serveur (`PLUS_MEMBRE`) au
  /// chargement du fil, ou en direct par `groupe_retire`. Jumeau du site.
  ({bool exclu, String? par})? _depart;

  /// Le libellé de la mention collective.
  ///
  /// 🔴 CE N'EST PAS UN COMPTE : c'est un raccourci qui se DÉPLIE en une
  /// mention par membre au moment de l'insertion. Le serveur n'a donc aucun cas
  /// particulier à connaître, et un client plus ancien reçoit des mentions
  /// ordinaires plutôt qu'un code qu'il ne saurait pas lire.
  ///
  /// ⚠️ Le texte du message, lui, garde « @tout le monde » — une phrase, pas
  /// vingt noms collés. C'est ce que voit le lecteur.
  static const String _libelleTousLesMembres = "tout le monde";

  /// Position du `@` qui a ouvert la liste, pour savoir quoi remplacer.
  int _debutMention = -1;

  /// Détecte si le curseur est dans un `@…` et met la liste à jour.
  ///
  /// ⚠️ ON REMONTE DEPUIS LE CURSEUR, jamais depuis le début du texte : un
  /// message peut contenir plusieurs mentions déjà posées, et repartir du début
  /// rouvrirait la liste sur la première d'entre elles pendant qu'on écrit à la
  /// fin.
  ///
  /// La mention s'arrête à la première ESPACE : « @Jean Dupont » n'est donc pas
  /// cherché en entier. C'est le comportement de WhatsApp, et il évite qu'une
  /// phrase entière soit prise pour une requête après un `@` isolé.
  void _majRequeteMention() {
    if (!widget.isGroup) return;
    final sel = _inputCtrl.selection;
    final texte = _inputCtrl.text;
    if (!sel.isValid || !sel.isCollapsed || sel.start > texte.length) {
      if (_requeteMention != null) setState(() => _requeteMention = null);
      return;
    }
    final avant = texte.substring(0, sel.start);
    final at = avant.lastIndexOf('@');
    if (at < 0) {
      if (_requeteMention != null) setState(() => _requeteMention = null);
      return;
    }
    // Le `@` doit ouvrir un mot : « alanya@exemple.com » n'est pas une mention.
    if (at > 0 && !RegExp(r'\s').hasMatch(avant[at - 1])) {
      if (_requeteMention != null) setState(() => _requeteMention = null);
      return;
    }
    final requete = avant.substring(at + 1);
    if (requete.contains(RegExp(r'\s'))) {
      if (_requeteMention != null) setState(() => _requeteMention = null);
      return;
    }
    if (_requeteMention == requete && _debutMention == at) return;
    setState(() {
      _requeteMention = requete;
      _debutMention = at;
    });
  }

  /// Les membres proposés, filtrés par ce qui suit le `@`.
  ///
  /// Se mentionner soi-même est écarté : on ne se notifie pas.
  List<MapEntry<String, String>> _membresProposes() {
    final requete = (_requeteMention ?? "").toLowerCase();
    final source = <String, String>{
      ...widget.memberNames,
      // Les noms relus priment : ils sont plus frais que ceux passés à l'écran.
      ..._membresCharges,
    };
    final entrees = source.entries
        .where((e) => e.key != _myId && e.value.trim().isNotEmpty)
        .where((e) => requete.isEmpty || e.value.toLowerCase().contains(requete))
        .toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    return entrees;
  }

  /// Remplace le `@requête` en cours par `@Nom `, et retient le compte visé.
  void _insereMention(String userId, String nomAffiche) {
    // Le nom du PROFIL dans le texte, jamais le nom que je lui ai donné.
    final nomProfil = _nomsProfil[userId];
    final nom = (nomProfil != null && nomProfil.isNotEmpty) ? nomProfil : nomAffiche;
    final texte = _inputCtrl.text;
    final sel = _inputCtrl.selection;
    final fin = sel.isValid ? sel.start : texte.length;
    if (_debutMention < 0 || _debutMention > fin) return;

    // L'espace final n'est pas cosmétique : sans lui, le curseur reste DANS la
    // mention et la liste se rouvre aussitôt sur le nom qu'on vient de choisir.
    final remplacement = "@$nom ";
    final nouveau = texte.replaceRange(_debutMention, fin, remplacement);
    _inputCtrl.value = TextEditingValue(
      text: nouveau,
      selection:
          TextSelection.collapsed(offset: _debutMention + remplacement.length),
    );
    setState(() {
      _requeteMention = null;
      _debutMention = -1;
      // Une même personne ne figure qu'une fois : la mentionner deux fois dans
      // un message ne doit pas la notifier deux fois.
      _mentionsEnCours.removeWhere((m) => m.userId == userId);
      _mentionsEnCours.add(MentionMessage(userId: userId, libelle: nom));
    });
  }

  /// Insère « @tout le monde » et vise TOUS les membres du groupe.
  ///
  /// 🔴 LE RACCOURCI SE DÉPLIE ICI, pas au serveur. Le message part donc avec
  /// une mention par membre — ce que tout client sait déjà lire — et le serveur
  /// n'a aucun cas particulier à connaître. Un code spécial aurait demandé de
  /// modifier les trois clients ET le serveur pour le même résultat.
  ///
  /// ⚠️ LE TEXTE PORTE UNE SEULE PHRASE, « @tout le monde », et non vingt noms
  /// collés : c'est ce que lit le destinataire. La mise en évidence retrouve ce
  /// libellé parce que chaque mention le porte à l'identique.
  void _insereMentionTous() {
    final tous = _membresProposes();
    if (tous.isEmpty) return;
    final texte = _inputCtrl.text;
    final sel = _inputCtrl.selection;
    final fin = sel.isValid ? sel.start : texte.length;
    if (_debutMention < 0 || _debutMention > fin) return;

    final remplacement = "@$_libelleTousLesMembres ";
    final nouveau = texte.replaceRange(_debutMention, fin, remplacement);
    _inputCtrl.value = TextEditingValue(
      text: nouveau,
      selection:
          TextSelection.collapsed(offset: _debutMention + remplacement.length),
    );
    setState(() {
      _requeteMention = null;
      _debutMention = -1;
      for (final m in tous) {
        _mentionsEnCours.removeWhere((x) => x.userId == m.key);
        // Tous portent le MÊME libellé : c'est lui qui sera retrouvé dans le
        // texte, aussi bien pour l'envoi que pour la mise en évidence.
        _mentionsEnCours.add(MentionMessage(
            userId: m.key, libelle: _libelleTousLesMembres));
      }
    });
  }

  /// Les mentions à ENVOYER, réduites à celles encore présentes dans le texte.
  ///
  /// 🔴 SANS CE FILTRE, EFFACER « @Dominique » DU TEXTE LE NOTIFIERAIT QUAND
  /// MÊME : la liste retient ce qui a été choisi, pas ce qui reste écrit.
  /// Quelqu'un qui se ravise et supprime la mention ne doit déranger personne.
  List<Map<String, String>> _mentionsAEnvoyer(String texte) {
    final vues = <String>{};
    final sortie = <Map<String, String>>[];
    for (final m in _mentionsEnCours) {
      if (vues.contains(m.userId)) continue;
      if (!texte.contains("@${m.libelle}")) continue;
      vues.add(m.userId);
      sortie.add({"userId": m.userId, "libelle": m.libelle});
    }
    return sortie;
  }

  /// La liste des membres, au-dessus du champ de saisie.
  Widget _panneauMentions() {
    if (!widget.isGroup || _requeteMention == null) {
      return const SizedBox.shrink();
    }
    final membres = _membresProposes();
    // « @tout le monde » n'apparaît que pour un administrateur, et seulement
    // si la frappe le désigne encore.
    final proposeTous = _jeSuisAdmin &&
        _libelleTousLesMembres
            .toLowerCase()
            .contains((_requeteMention ?? "").toLowerCase());
    // Aucun membre ne correspond : on referme plutôt que d'afficher un panneau
    // vide au-dessus du clavier.
    if (membres.isEmpty && !proposeTous) return const SizedBox.shrink();
    return Container(
      constraints: const BoxConstraints(maxHeight: 200),
      decoration: BoxDecoration(
        color: _composerBg,
        border: Border(top: BorderSide(color: _muted45.withValues(alpha: 0.3))),
      ),
      child: ListView.builder(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        // +1 pour l'entrée collective, quand elle est proposée.
        itemCount: membres.length + (proposeTous ? 1 : 0),
        itemBuilder: (_, i) {
          if (proposeTous && i == 0) {
            return ListTile(
              dense: true,
              leading: Icon(Icons.groups_outlined, color: _accent),
              title: Text("@$_libelleTousLesMembres",
                  style: TextStyle(
                      color: _iconNeutral, fontWeight: FontWeight.w600)),
              subtitle: Text(tr(context, 'notify_members', {'n': '${_membresProposes().length}'}),
                  style: TextStyle(color: _muted45, fontSize: 11)),
              onTap: _insereMentionTous,
            );
          }
          final e = membres[proposeTous ? i - 1 : i];
          return ListTile(
            dense: true,
            leading: AvatarCircle(name: e.value, avatarUrl: null, radius: 16),
            title: Text(e.value, style: TextStyle(color: _iconNeutral)),
            onTap: () => _insereMention(e.key, e.value),
          );
        },
      ),
    );
  }

  /// Insère un emoji à la position du curseur, ou à la fin si le champ n'a
  /// jamais eu le focus (la sélection vaut alors -1).
  void _insereEmoji(String emoji) {
    final texte = _inputCtrl.text;
    final sel = _inputCtrl.selection;
    final debut = sel.start < 0 ? texte.length : sel.start;
    final fin = sel.end < 0 ? texte.length : sel.end;
    _inputCtrl.value = TextEditingValue(
      text: texte.replaceRange(debut, fin, emoji),
      selection: TextSelection.collapsed(offset: debut + emoji.length),
    );
  }

  // ── Indicateurs temps réel : émission (débounce + cycle de vie) ──
  void _emitTyping(bool on) {
    if (on == _typingSent) return;
    _typingSent = on;
    _rt.sendTyping(widget.convId, on);
  }

  void _emitRecording(bool on) {
    if (on == _recordingSent) return;
    _recordingSent = on;
    _rt.sendRecording(widget.convId, on);
  }

  void _onInputChanged(String text) {
    // typing_start dès 3 caractères ; typing_stop après ~1,5 s d'inactivité.
    if (text.trim().length >= 3) {
      _emitTyping(true);
      _typingDebounce?.cancel();
      _typingDebounce =
          Timer(const Duration(milliseconds: 1500), () => _emitTyping(false));
    } else {
      _typingDebounce?.cancel();
      _emitTyping(false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // App en arrière-plan → on coupe les indicateurs (évite un état figé chez
    // le correspondant). Au retour, on ré-émet si un enregistrement est en cours.
    if (state != AppLifecycleState.resumed) {
      _typingDebounce?.cancel();
      _emitTyping(false);
      _emitRecording(false);
    } else {
      if (_recording) _emitRecording(true);
      // Un appel a pu se terminer pendant que l'app était en arrière-plan :
      // l'événement WebSocket est alors passé sans que personne l'entende, et
      // il ne sera pas rejoué. On rattrape au retour.
      _rafraichitAppels();
    }
  }

  void _onCallActivity() {
    // Fin d'appel local (busy->!busy) : serveur va émettre call_state, on recharge via WS
    // + reload immédiat au cas où WS a un léger délai
    try {
      final busy = context.read<CallController>().isBusy;
      if (_wasBusy && !busy) {
        Future.delayed(const Duration(milliseconds: 600), () {
          if (mounted) _loadCalls();
        });
      }
      _wasBusy = busy;
    } catch (_) {}
  }

  @override
  void dispose() {
    final jeton = _jetonCapture;
    if (jeton != null) DetecteurCapture.instance.sortir(jeton);
    /*
     * 🔴 LE BANDEAU « CLÉ CHANGÉE » PART AVEC LA CONVERSATION. Il est posé sur
     * le messager de toute l'application : sans ceci, il restait sur l'accueil
     * (capture du user, 29/09/2026), à propos d'une conversation qu'on ne
     * regarde plus. Tant qu'on n'y a pas répondu, il revient à la prochaine
     * ouverture du fil.
     *
     * ⚠️ APRÈS LA TRAME : pendant `dispose`, l'arbre est verrouillé et le
     * messager ne peut pas se reconstruire.
     */
    final messager = _messagerBandeau;
    if (messager != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (messager.mounted) messager.clearMaterialBanners();
      });
    }
    ChatScreen.activeConvId = null;
    WidgetsBinding.instance.removeObserver(this);
    _typingDebounce?.cancel();
    for (final t in [..._ecrivent.values, ..._enregistrent.values]) {
      t.cancel();
    }
    _emitTyping(false);
    _emitRecording(false);
    _pollTimer?.cancel();
    _recordTimer?.cancel();
    // ⚠️ On se DÉSABONNE de la file d'envois, on ne l'arrête pas : les
    // téléversements en cours doivent continuer quand l'écran meurt. C'est tout
    // l'objet du magasin.
    EnvoiMediaStore.instance.removeListener(_surEnvois);
    PreparationsEnvoi.instance.removeListener(_surEnvois);
    _rtSub?.cancel();
    _relevesSub?.cancel();
    _restaurationsSub?.cancel();
    try {
      context.read<CallController>().removeListener(_onCallActivity);
    } catch (_) {}
    _lockPulse.dispose();
    _voiceRecorder.cancel();
    // Libère les traducteurs ML Kit gardés en mémoire. Les modèles téléchargés
    // sur l'appareil, eux, restent — c'est tout l'intérêt.
    libererTraducteurs();
    InlineAudioPlayer.stop();
    _inputCtrl.removeListener(_onInputTextChanged);
    _inputCtrl.dispose();
    _inputFocus.dispose();
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    _searchDebounce?.cancel();
    _actionsOverlay?.remove();
    super.dispose();
  }

  // ══════════════════════════════════════════════
  // RECHERCHE DANS LA CONVERSATION
  // ══════════════════════════════════════════════
  void _openSearch() {
    setState(() {
      _searchMode = true;
      _searchResultIds = [];
      _searchIndex = 0;
    });
  }

  void _closeSearch() {
    _searchDebounce?.cancel();
    // Une recherche encore en vol ne doit pas réécrire l'écran qu'on vient de
    // quitter.
    _jetonRecherche++;
    _searchCtrl.clear();
    setState(() {
      _searchMode = false;
      _searchResultIds = [];
      _searchLoading = false;
    });
  }

  /// En deçà, presque tout le fil correspond : la recherche ne servirait à
  /// rien et ferait sauter l'écran à chaque lettre.
  static const int _rechercheMin = 2;

  /// Chaque recherche prend un numéro ; seule la dernière a le droit d'écrire.
  int _jetonRecherche = 0;

  void _onSearchChanged(String q) {
    _searchDebounce?.cancel();
    final query = q.trim();
    if (query.length < _rechercheMin) {
      _jetonRecherche++;
      setState(() {
        _searchResultIds = [];
        _searchLoading = false;
      });
      return;
    }
    setState(() => _searchLoading = true);
    _searchDebounce =
        Timer(const Duration(milliseconds: 250), () => _runSearch(query));
  }

  /// Cherche dans la conversation : d'abord ICI, puis sur le serveur.
  ///
  /// 🐛 « LA RECHERCHE NE FONCTIONNE PAS » (user, 10/10/2026). Elle ne
  /// demandait qu'au serveur — qui, dans un fil CHIFFRÉ, n'a jamais le texte :
  /// zéro résultat, toujours. Le texte en clair n'existe que sur l'appareil
  /// (messages affichés et cache local) : c'est là qu'il faut chercher d'abord.
  ///
  /// ⚠️ LE SERVEUR GARDE SON RÔLE pour l'historique en clair qui n'est pas
  /// encore descendu sur l'appareil : ses résultats s'ajoutent après, sans
  /// doublon. Son échec (hors ligne) n'efface pas ce qu'on a trouvé ici.
  ///
  /// 🐛 TROIS DÉFAUTS CORRIGÉS (18/10/2026, « la recherche dérange ») :
  /// * les résultats d'ici ATTENDAIENT le serveur — ils s'affichent maintenant
  ///   aussitôt (cache d'abord), ceux du serveur s'ajoutent ensuite ;
  /// * une réponse lente pouvait écraser la recherche suivante — le numéro
  ///   (`_jetonRecherche`) écarte toute réponse dépassée ;
  /// * l'arrivée des résultats du serveur remettait au premier résultat et
  ///   refaisait sauter l'écran, même si l'on avait déjà navigué — on garde
  ///   désormais sa place.
  Future<void> _runSearch(String query) async {
    final jeton = ++_jetonRecherche;
    final ici = <String, Message>{for (final m in _messages) m.id: m};
    try {
      final cache = await MessageCache.getConv(widget.convId)
          .timeout(const Duration(seconds: 3), onTimeout: () => const []);
      for (final m in cache) {
        ici.putIfAbsent(m.id, () => m);
      }
    } catch (_) {}
    final trouves = ici.values
        .where((m) => !m.isDeleted && contientRecherche(m.content ?? '', query))
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final ids = [for (final m in trouves) m.id];
    if (!mounted || jeton != _jetonRecherche) return;
    // Ce qu'on a trouvé ICI s'affiche tout de suite.
    setState(() {
      _searchResultIds = List.of(ids);
      _searchIndex = 0;
    });
    if (ids.isNotEmpty) unawaited(_scrollToMessage(ids.first));

    final repo = context.read<ChatRepository>();
    try {
      final results = await repo.searchMessages(widget.convId, query);
      if (!mounted || jeton != _jetonRecherche) return;
      final avaitDesResultats = _searchResultIds.isNotEmpty;
      final fusion = List.of(_searchResultIds);
      for (final id in results.map((r) => r["id"] as String?).whereType<String>()) {
        if (!fusion.contains(id)) fusion.add(id);
      }
      setState(() => _searchResultIds = fusion);
      // On ne saute que si rien n'avait encore été trouvé : sinon le lecteur
      // est peut-être déjà sur un autre résultat.
      if (!avaitDesResultats && fusion.isNotEmpty) {
        unawaited(_scrollToMessage(fusion.first));
      }
    } catch (_) {
      // Hors ligne : ce qu'on a trouvé ici reste.
    } finally {
      if (mounted && jeton == _jetonRecherche) {
        setState(() => _searchLoading = false);
      }
    }
  }

  void _searchNav(int delta) {
    // Un saut est déjà en route : un second appui le contrarierait.
    if (_searchResultIds.isEmpty || _sautEnCours) return;
    final next =
        (_searchIndex + delta).clamp(0, _searchResultIds.length - 1).toInt();
    if (next == _searchIndex) return;
    setState(() => _searchIndex = next);
    _scrollToMessage(_searchResultIds[next]);
  }

  // ══════════════════════════════════════════════
  // REALTIME
  // ══════════════════════════════════════════════
  /// Le serveur REFUSE une modification ou une suppression que l'écran a déjà
  /// affichée. On remet le message d'avant et on le dit. Rend `false` quand la
  /// trame ne concerne aucune action en attente : d'autres la traitent.
  bool _surRefus(Map<String, dynamic> e) {
    final code = e["code"] as String?;
    final messageId = e["messageId"] as String?;
    if (code == null || messageId == null) return false;
    final avant = _modifsEnAttente.remove(messageId);
    final supprime = _suppressionsEnAttente.remove(messageId);
    final retour = avant ?? supprime;
    if (retour == null) return false;
    setState(() {
      final idx = _messages.indexWhere((x) => x.id == messageId);
      if (idx >= 0) {
        _messages[idx] = retour;
        _rebuildCombined();
      }
    });
    _cacheMsg(retour);
    _showError(tr(
        context,
        code == delaiSuppressionDepasse
            ? 'msg_suppr_trop_tard'
            : code == delaiModificationDepasse
                ? 'msg_modif_trop_tard'
                : 'send_failed'));
    return true;
  }

  void _onRealtimeEvent(Map<String, dynamic> e) {
    if (!mounted) return;
    final type = e["type"];
    if (type == "conversation_lock") {
      _surVerrou(e);
      return;
    }
    // La socket revient : la réservation a pu changer pendant la coupure.
    if (type == "ws_connected") unawaited(_chargerVerrou());
    if (type == "error" && e["code"] == "COMPTE_OFFICIEL") {
      _surRefusOfficiel(tempId: e["tempId"] as String?);
      return;
    }
    if (type == "error" && _surRefus(e)) return;
    if (type == "message") {
      final recu = e["message"] as Map<String, dynamic>?;
      if (recu == null || recu["convId"] != widget.convId) return;
      /*
       * 🔴 DANS UN FIL CHIFFRÉ, UN TEXTE ARRIVÉ EN CLAIR NE S'AFFICHE PAS.
       *
       * Le serveur refuse tout texte en clair dans un fil chiffré ; un texte
       * qui arrive quand même ne peut venir que de lui — erreur ou
       * interposition. On le traite comme un message sans contenu : la relève
       * ira chercher son enveloppe, s'il en a une, et c'est elle qui fait foi.
       * Même règle que le web (`chat.tsx`, `e2ee-etat-memorise.mjs` ④).
       *
       * ⚠️ LE TEXTE SEULEMENT : les avis système portent un contenu légitime.
       */
      final data = _filChiffre &&
              recu["type"] == "TEXT" &&
              ((recu["content"] as String?) ?? '').isNotEmpty
          ? {...recu, "content": null}
          : recu;
      final msg = Message.fromJson(data);
      _cacheMsg(msg);
      final tempId = e["tempId"] as String?;
      setState(() {
        final idx =
            tempId != null ? _messages.indexWhere((m) => m.id == tempId) : -1;
        if (idx >= 0) {
          // Un « lu » a pu se poser sur la bulle avant l'écho : il reste.
          _messages[idx] =
              msg.avecStatut(_statutAuRemplacement(_messages[idx], msg));
        } else if (!_messages.any((m) => m.id == msg.id)) {
          _messages = [..._messages, msg];
        }
        // L'écho est la seule preuve que le message existe côté serveur : c'est
        // ici, et nulle part avant, que l'envoi cesse d'être « en cours ».
        if (tempId != null) EnvoiMediaStore.instance.terminer(tempId);
        _rebuildCombined();
      });
      if (msg.senderId != _myId) {
        _markReadRemote();
        // Conversation ouverte : aucune notification système n'est affichée,
        // le son est donc le seul signal d'arrivée. Respecte le réglage
        // « Notifications de messages ».
        if (NotificationSettings.instance.messagesOn) {
          _sonnerMessageRecu(msg.senderId);
        }
      }
      _suivreSiEnBas(arrives: msg.senderId != _myId ? 1 : 0);
      /*
       * 🔴 UN MESSAGE CHIFFRÉ ARRIVE VIDE, ET IL FAUT ALLER CHERCHER SON TEXTE.
       *
       * 🐛 `_releverChiffres()` n'était appelé qu'à l'ouverture de l'écran. Une
       * enveloppe déposée APRÈS n'était donc jamais relevée : la ligne du fil
       * arrivait par le temps réel, sans texte — le serveur n'en a pas — et la
       * bulle restait vide jusqu'à ce qu'on sorte et revienne.
       *
       * ⚠️ LE TEMPS RÉEL PORTE LA LIGNE, PAS LE CONTENU. C'est exactement ce
       * que le chiffrement de bout en bout implique : le serveur relaie une
       * enveloppe qu'il ne peut pas ouvrir. Tout écran qui affiche un message
       * chiffré doit donc faire DEUX pas, et non un.
       *
       * ⚠️ SEULEMENT SI LE FIL EST CHIFFRÉ : une conversation ordinaire n'a
       * aucune enveloppe à relever, et l'appel coûterait une requête par
       * message reçu.
       */
      if (_filChiffre && (msg.content ?? '').isEmpty) {
        /*
         * ⚠️ UN REPLI, ET IL DOIT ATTENDRE. `e2ee_arrivee` ci-dessous fait le
         * travail dans le cas normal ; celui-ci ne sert que si le pont temps
         * réel n'a pas pu prévenir — `previensDesPersonnes` rend `false` sans
         * lever quand il est absent.
         *
         * ⚠️ RELEVER TOUT DE SUITE NE SERVIRAIT À RIEN : les enveloppes sont
         * déposées après la ligne du fil. C'était le défaut de ma première
         * correction — le bon appel, au mauvais moment.
         */
        Future<void>.delayed(const Duration(seconds: 2), () {
          if (!mounted) return;
          final toujoursVide = _messages
              .any((x) => x.id == msg.id && (x.content ?? '').isEmpty);
          if (toujoursVide) unawaited(_releverChiffres());
        });
      }
      // Le message vient d'arriver : on le traduit sans attendre la prochaine
      // ouverture du fil. La passe ne reprend que ce qui n'est pas déjà traduit.
      _traduitAutomatiquement();
    } else if (type == "e2ee_arrivee") {
      /*
       * 🔴 LE SIGNAL QUI DIT QUE LES ENVELOPPES SONT LÀ — ET LE MOBILE NE
       * L'ÉCOUTAIT PAS.
       *
       * 🐛 Un message chiffré part en DEUX temps : la ligne du fil d'abord,
       * les enveloppes ensuite. L'événement `message` arrive donc AVANT que le
       * texte n'existe côté serveur : relever à ce moment-là ne trouve rien,
       * et la bulle reste vide jusqu'à ce qu'on rouvre la conversation.
       *
       * Le serveur émet `e2ee_arrivee` APRÈS le dépôt, exactement pour ça. Le
       * web l'écoute depuis toujours — `websocket-service.ts:490` — et c'est
       * pourquoi l'affichage y était immédiat.
       *
       * ⚠️ DEUX ÉVÉNEMENTS POUR UN MESSAGE, C'EST LE PRIX DU BOUT EN BOUT : le
       * serveur ne peut pas annoncer un contenu qu'il ne sait pas lire.
       */
      if (e["convId"] != widget.convId) return;
      /*
       * 🔴 GROUPE (lot 3) : pas d'enveloppe à relever, le chiffré est AVEC la
       * ligne. On relit la page récente et on l'ouvre.
       */
      if (e["groupe"] == true) {
        unawaited(_rafraichirGroupe());
        return;
      }
      unawaited(_releverChiffres());
    } else if (type == "groupe_retire") {
      // Retiré de CE groupe à l'instant : on recharge le fil, le serveur
      // répond `PLUS_MEMBRE` et dit qui m'a retiré.
      if (e["convId"] != widget.convId) return;
      unawaited(_load());
    } else if (type == "e2ee_trousseau") {
      /*
       * La clé de CE groupe vient d'arriver (lot 7) : on la relève, et les
       * bulles « en attente de la clé » se rouvrent sans quitter le fil.
       */
      if (e["convId"] != widget.convId) return;
      final pile = context.e2ee;
      unawaited(() async {
        try {
          await pile?.releverEtRanger();
        } catch (_) {}
        if (mounted) await _rafraichirGroupe();
      }());
    } else if (type == "e2ee_emballage") {
      /*
       * 🐛 13/11/2026 — la même chose pour la v2 : la clé de CE groupe vient
       * de m'être emballée. Sans cette branche, un fil ouvert au moment où
       * elle arrivait gardait ses bulles illisibles jusqu'à ce qu'on le
       * quitte et le rouvre.
       */
      if (e["convId"] != widget.convId) return;
      final pile = context.e2ee;
      unawaited(() async {
        try {
          await pile?.fil.groupe.releverEmballages(widget.convId);
        } catch (_) {}
        if (mounted) await _rafraichirGroupe();
      }());
    } else if (type == "read") {
      if (e["convId"] != widget.convId) return;
      setState(() {
        /*
         * Jusqu'où CE membre a lu — c'est ce qui alimente le compteur en
         * groupe.
         *
         * ⚠️ LE CHAMP S'APPELLE `userId`, PAS `readBy`. La trame du serveur est
         * `{type:"read", convId, userId, at}` (`ws-server.mjs`) ; le web le
         * renomme dans sa couche WebSocket, ce qui rend son code trompeur si
         * on le recopie. `readBy` est accepté en second, au cas où le serveur
         * s'aligne un jour sur ce nom.
         *
         * `at` est une chaîne ISO (`new Date()` sérialisé). Un serveur plus
         * ancien ne l'envoie pas : le compteur s'en tient alors à sa semence,
         * sans jamais afficher de chiffre faux.
         */
        final lecteur = e["userId"] ?? e["readBy"];
        final quand = e["at"];
        if (lecteur is String) {
          final ms = quand is num
              ? quand.toInt()
              : (quand is String
                  ? DateTime.tryParse(quand)?.millisecondsSinceEpoch
                  : null);
          if (ms != null) _avanceLecture(lecteur, ms);
        }
        // ⚠️ « EN ATTENTE » EST MARQUÉ LU, ET C'EST VOULU : le destinataire
        // peut lire avant que le serveur nous ait répondu (voir
        // `statutFusionne`). Un message en ÉCHEC, lui, n'est jamais parti.
        /*
         * 🐛 UN GROS FICHIER DISPARAISSAIT À 100 % (user, 30/10/2026).
         *
         * 1. La bulle d'attente d'un média chiffré ne s'affiche que tant qu'elle
         *    est « en attente » ; ce passage la marquait LUE comme un texte :
         *    elle cessait de s'afficher, et la copie du message restait
         *    masquée derrière elle. Elle garde donc son état jusqu'à la fin de
         *    l'envoi, qui la remplace.
         * 2. La copie était faite à la main et perdait `chiffreGroupe`,
         *    `mentions` et `boutons` : `avecStatut` garde tout.
         */
        _messages = _messages
            .map((m) => m.senderId == _myId &&
                    m.status != "READ" &&
                    m.status != "FAILED" &&
                    !_envoisChiffres.containsKey(m.id)
                ? m.avecStatut("READ")
                : m)
            .toList();
        // 🐛 SANS CETTE LIGNE, L ÉCRAN NE CHANGEAIT PAS : `_messages` était à
        // jour, mais la liste AFFICHÉE (`_combined`) gardait les anciennes
        // bulles jusqu au prochain redessin complet — envoyer un autre message,
        // rouvrir le fil (user, 28/09/2026 : « le premier prend 2 coches quand
        // j envoie le second »).
        _rebuildCombined();
      });
    } else if (type == "message_status" || type == "e2ee_distribue") {
      // `e2ee_distribue` : un message CHIFFRÉ vient d'être relevé par un
      // appareil du destinataire (acquittement, serveur d443124). Même forme
      // que `message_status` — le pont serveur n'accepte que les verbes `e2ee_*`.
      final messageId = e["messageId"] as String?;
      final newStatus = e["status"] as String?;
      if (messageId == null || newStatus == null) return;
      /*
       * ⚠️ UN ÉTAT PEUT PRÉCÉDER SON MESSAGE. Le destinataire relève avant que
       * le serveur nous ait répondu (il attend Google pour la notification) :
       * notre bulle porte encore son identifiant PROVISOIRE, et cet état ne
       * trouverait personne. On le garde, et le remplacement l'appliquera.
       */
      if (!_messages.any((m) => m.id == messageId)) {
        _statutsEnAvance[messageId] = statutFusionne(
            affiche: _statutsEnAvance[messageId] ?? 'SENT', recu: newStatus);
        return;
      }
      setState(() {
        _messages = _messages
            .map((m) => m.id == messageId &&
                    _statusRank(newStatus) > _statusRank(m.status)
                // Tous les champs suivent (30/10/2026) : la copie à la main
                // perdait `chiffreGroupe`, `mentions` et `boutons`.
                ? m.avecStatut(newStatus)
                : m)
            .toList();
        // 🐛 SANS CETTE LIGNE, L ÉCRAN NE CHANGEAIT PAS : `_messages` était à
        // jour, mais la liste AFFICHÉE (`_combined`) gardait les anciennes
        // bulles jusqu au prochain redessin complet — envoyer un autre message,
        // rouvrir le fil (user, 28/09/2026 : « le premier prend 2 coches quand
        // j envoie le second »).
        _rebuildCombined();
      });
    } else if (type == "vue_unique_ouverte" || type == "vue_unique_effacee") {
      /*
       * VUE UNIQUE : quelqu'un a ouvert, ou le fichier est effacé.
       *
       * « Ouverte » ne vaut que pour l'expéditeur (quelqu'un a vu) et pour MOI
       * si c'est moi qui ai ouvert, depuis un autre appareil : la bulle de ce
       * téléphone ne doit plus proposer d'ouvrir. L'ouverture d'un AUTRE
       * membre du groupe ne change rien à la mienne.
       */
      final messageId = e["messageId"] as String?;
      if (messageId == null || e["convId"] != widget.convId) return;
      final efface = type == "vue_unique_effacee";
      final parQui = e["userId"] as String?;
      setState(() {
        _messages = [
          for (final m in _messages)
            if (m.id != messageId)
              m
            else if (efface)
              m.avecVueUnique(effacee: true)
            else if (m.senderId == _myId || parQui == _myId)
              m.avecVueUnique(ouverte: true)
            else
              m,
        ];
        _rebuildCombined();
      });
      for (final m in _messages) {
        if (m.id == messageId) unawaited(MessageCache.upsert(m, widget.convId));
      }
    } else if (type == "message_deleted") {
      final messageId = e["messageId"] as String?;
      final scope = e["scope"] as String? ?? "me";
      if (messageId == null || e["convId"] != widget.convId) return;
      _suppressionsEnAttente.remove(messageId);
      // L'accueil le fait aussi : c'est sans effet de le faire deux fois.
      unawaited(MessageCache.appliquerSuppression(messageId, scope)
          .catchError((_) {}));
      setState(() {
        if (scope == "me") {
          _messages = _messages.where((m) => m.id != messageId).toList();
        } else {
          _messages = _messages
              .map((m) => m.id == messageId
                  ? Message(
                      id: m.id,
                      chiffre: m.chiffre,
                      vueUnique: m.vueUnique,
                      vueUniqueOuverte: m.vueUniqueOuverte,
                      vueUniqueEffacee: m.vueUniqueEffacee,
                      mediaChiffre: m.mediaChiffre,
                      convId: m.convId,
                      senderId: m.senderId,
                      content: null,
                      type: m.type,
                      status: m.status,
                      replyToId: m.replyToId,
                      replyTo: m.replyTo,
                      statutCite: m.statutCite,
                      deletedAt: DateTime.now(),
                      media: const [],
                      createdAt: m.createdAt)
                  : m)
              .toList();
        }
        _rebuildCombined(); // même oubli que pour « lu » et les états
      });
    } else if (type == "typing") {
      if (e["convId"] != widget.convId) return;
      _onPeerActivity(
          typing: e["isTyping"] == true, uid: e["userId"] as String?);
    } else if (type == "recording") {
      if (e["convId"] != widget.convId) return;
      _onPeerActivity(
          recording: e["isRecording"] == true, uid: e["userId"] as String?);
    } else if (type == "reaction") {
      if (e["convId"] != widget.convId) return;
      final messageId = e["messageId"] as String?;
      final uid = e["userId"] as String?;
      final emoji = e["emoji"] as String?; // null = retrait
      if (messageId == null || uid == null) return;
      final idx = _messages.indexWhere((m) => m.id == messageId);
      if (idx < 0) return;
      setState(() {
        final m = _messages[idx];
        final updated = m.reactions.where((r) => r.userId != uid).toList();
        if (emoji != null && emoji.isNotEmpty) {
          updated.add(MessageReaction(userId: uid, emoji: emoji));
        }
        m.reactions = updated;
      });
    } else if (type == "message_edited") {
      if (e["convId"] != widget.convId) return;
      final messageId = e["messageId"] as String?;
      final content = e["content"] as String?;
      if (messageId == null || content == null) return;
      _modifsEnAttente.remove(messageId);
      final editedAtStr = e["editedAt"] as String?;
      final editedAt =
          (editedAtStr != null ? DateTime.tryParse(editedAtStr) : null) ??
              DateTime.now();
      final idx = _messages.indexWhere((m) => m.id == messageId);
      if (idx < 0) return;
      setState(() {
        _messages[idx] = _withEdited(_messages[idx], content, editedAt);
        // ⚠️ La liste RENDUE est `_combined`, pas `_messages` : sans cette
        // reconstruction, elle continue de pointer l'ANCIEN objet et le texte
        // ne bouge pas d'un pixel. Le gestionnaire de réactions, juste
        // au-dessus, s'en passe pour une raison qui ne vaut que pour lui : il
        // MUTE l'objet en place (`m.reactions = ...`), donc la même référence
        // est déjà dans `_combined`. Ici on REMPLACE l'objet — il faut le
        // reporter.
        _rebuildCombined();
      });
    } else if (type == "message_pinned") {
      if (e["convId"] != widget.convId) return;
      setState(() => _pinnedMessageId = e["messageId"] as String?);
    } else if (type == "disappearing_updated") {
      if (e["convId"] != widget.convId) return;
      setState(
          () => _disappearingSeconds = (e["seconds"] as num?)?.toInt() ?? 0);
    } else if (type == "call_ended") {
      // Le serveur pousse l'appel COMPLET : on l'insère, sans rien recharger.
      final brut = e["call"];
      if (brut is Map) {
        _integreAppel(CallRecord.fromJson(Map<String, dynamic>.from(brut)));
      }
    } else if (type == "call_state") {
      // Repli : un serveur qui n'envoie pas encore `call_ended` ne signale que
      // le changement d'état, il faut alors aller chercher l'appel. Le garde de
      // `_rafraichitAppels` évite de doubler l'insertion directe quand les deux
      // arrivent — `_integreAppel` le réarme.
      final callId = e["callId"] as String?;
      if (callId != null) {
        Future.delayed(const Duration(milliseconds: 800), () {
          if (mounted) _rafraichitAppels();
        });
      }
    } else if (type == "incoming_call") {
      // Nouvel appel entrant pendant que le chat est ouvert
      Future.delayed(const Duration(milliseconds: 500), () {
        if (mounted) _loadCalls();
      });
    } else if (type == "ws_connected") {
      // Reconnexion : ce qui s'est produit pendant la coupure n'a jamais été
      // reçu, et un événement WebSocket ne se rejoue pas. On rattrape.
      _rafraichitAppels();
      /*
       * 🐛 LES MESSAGES CHIFFRÉS N'ÉTAIENT PAS RATTRAPÉS. Leur sonnette
       * (`e2ee_arrivee`) partie pendant la coupure ne sera jamais rejouée :
       * sans cette relève, ils restaient « indisponibles » jusqu'à la
       * réouverture du fil. Elle AJOUTE aussi les bulles absentes
       * (`fusionnerReleve`, cas ②). Le web le faisait déjà
       * (`subscribeToWsConnected` → `refreshMessages`).
       */
      unawaited(_releverChiffres());
    }
  }

  // ── Réception : indicateur d'activité du correspondant ──
  void _onPeerActivity({bool? typing, bool? recording, String? uid}) {
    if (uid != null && uid == _myId) return; // ignore un éventuel écho de soi
    final cle = uid ?? '';
    void suivre(Map<String, Timer> actifs, bool actif, Duration filet) {
      actifs.remove(cle)?.cancel();
      if (actif) {
        // Filet de sécurité : efface l'indicateur si aucun "stop" n'arrive.
        actifs[cle] = Timer(filet, () {
          if (mounted) setState(() => actifs.remove(cle));
        });
        _dernierActif = cle;
      }
      setState(() {});
    }

    if (typing != null) suivre(_ecrivent, typing, const Duration(seconds: 6));
    if (recording != null) {
      suivre(_enregistrent, recording, const Duration(seconds: 12));
    }
    // Aucun son ici : l'indicateur d'activité est une information visuelle.
    // Faire sonner le destinataire pendant que l'autre tape le prévenait d'un
    // message qui n'existait pas encore. Le son est déclenché à la réception
    // du message, dans _onRealtimeEvent.
  }

  /// Joue le son d'arrivée d'un message — celui de la LISTE DE CONTACTS de
  /// l'expéditeur s'il en porte un, l'embarqué sinon.
  ///
  /// ⚠️ LE SERVICE EST LU AVANT LE MOINDRE `await` : on ne consulte pas
  /// `context` après une coupure asynchrone, l'écran pouvant avoir été démonté
  /// entre-temps.
  ///
  /// ⚠️ LE DÉLAI EST BORNÉ et l'échec vaut « pas de son personnalisé », comme à
  /// l'arrivée d'un appel : un message ne doit pas attendre le réseau pour
  /// s'annoncer. Le cache des listes est en mémoire, donc la réponse est
  /// immédiate dans le cas normal ; la borne ne couvre que la lecture du jeton.
  ///
  /// L'anti-rafale vit dans `playMessageReceived`, pas ici.
  Future<void> _sonnerMessageRecu(String expediteurId) async {
    final sonneries = context.read<SonneriesDeListes>();
    final son = await sonneries
        .sonneriePourExpediteur(expediteurId: expediteurId)
        .timeout(const Duration(milliseconds: 400), onTimeout: () => null)
        .catchError((_) => null);
    // Livré : se joue depuis le paquet, sans réseau ni jeton.
    RingtoneService.instance.playMessageReceived(
      asset: son != null && son.estLivree ? son.valeur : null,
      url: son != null && !son.estLivree ? son.valeur : null,
    );
  }

  void _markReadRemote() {
    final rt = context.read<RealtimeClient>();
    if (rt.connected) {
      rt.markRead(widget.convId);
    } else {
      context.read<ChatRepository>().markRead(widget.convId);
    }
  }

  /// Recolle le texte que NOUS connaissons sur les lignes que le serveur rend
  /// vides.
  ///
  /// 🔴 SANS ÇA, NOS PROPRES MESSAGES CHIFFRÉS S'EFFAÇAIENT À CHAQUE
  /// RECHARGEMENT.
  ///
  /// 🐛 Le chemin était : on envoie, on range le clair dans le cache local, et
  /// au rechargement suivant `putConv` ÉCRASE tout le cache avec ce que rend le
  /// serveur — c'est-à-dire des lignes SANS TEXTE, puisqu'il n'en a pas.
  ///
  /// ⚠️ ET `_releverChiffres()` NE PEUT PAS LE RATTRAPER : il remplit à partir
  /// des enveloppes qui nous sont ADRESSÉES, et on ne s'en envoie pas à
  /// soi-même. Le texte de nos propres messages n'existe donc nulle part
  /// ailleurs que dans ce cache et dans l'archive.
  ///
  /// 🔴 ON NE REMPLACE JAMAIS UN TEXTE QUE LE SERVEUR DONNE. On ne comble que
  /// le vide : une conversation ordinaire passe ici sans rien changer, et une
  /// modification faite ailleurs n'est pas écrasée par notre copie périmée.
  List<Message> _garderLeClairConnu(List<Message> duServeur, List<Message> connus) {
    final textes = <String, String>{
      for (final m in [...connus, ..._messages])
        if ((m.content ?? '').isNotEmpty) m.id: m.content!,
    };
    // Le DESCRIPTEUR d'un média chiffré, clé comprise (chapitre 23) : le
    // serveur rend ce message sans lui — il ne l'a jamais eu.
    final descripteurs = <String, DescripteurMedia>{
      for (final m in [...connus, ..._messages])
        if (m.mediaChiffre != null) m.id: m.mediaChiffre!,
    };
    if (textes.isEmpty && descripteurs.isEmpty) return duServeur;

    bool aCompleter(Message m) =>
        m.deletedAt == null &&
        (((m.content ?? '').isEmpty && textes[m.id] != null) ||
            (m.mediaChiffre == null && descripteurs[m.id] != null));

    return [
      for (final m in duServeur)
        if (!aCompleter(m))
          m
        else
          Message(
            id: m.id,
            chiffre: m.chiffre,
            vueUnique: m.vueUnique,
            vueUniqueOuverte: m.vueUniqueOuverte,
            vueUniqueEffacee: m.vueUniqueEffacee,
            mediaChiffre: m.mediaChiffre ?? descripteurs[m.id],
            convId: m.convId,
            senderId: m.senderId,
            content: (m.content ?? '').isEmpty ? (textes[m.id] ?? m.content) : m.content,
            type: m.type,
            status: m.status,
            replyToId: m.replyToId,
            media: m.media,
            createdAt: m.createdAt,
            deletedAt: m.deletedAt,
            editedAt: m.editedAt,
            expiresAt: m.expiresAt,
            replyTo: m.replyTo,
            reactions: m.reactions,
            starred: m.starred,
            mentions: m.mentions,
            statutCite: m.statutCite,
          ),
    ];
  }

  /// Ouvre les messages de GROUPE chiffrés d'une page (lot 3, chapitre 34).
  ///
  /// 🔴 RIEN NE SE CONSOMME : le chiffré reste sur le serveur et se relit à
  /// chaque chargement, avec le trousseau du coffre. Le cache sert l'affichage
  /// immédiat et hors ligne, comme pour un message en clair.
  ///
  /// ⚠️ UN ÉCHEC LAISSE LA BULLE VIDE (clé pas encore reçue, signature
  /// refusée) : « indisponible sur cet appareil ». Jamais de texte deviné.
  /// Les messages de groupe dont la clé n'est pas encore sur ce téléphone
  /// (lot 7) : leur bulle dit « en attente de la clé du groupe ».
  final Set<String> _attenteCle = {};

  Future<List<Message>> _ouvrirGroupe(List<Message> page) async {
    final pile = context.e2ee;
    if (pile == null) return page;
    /*
     * ⚠️ LA RÈGLE VIT DANS `e2ee_groupe_eclairage.dart`, PAS ICI. La liste des
     * conversations en a besoin elle aussi, pour afficher l'aperçu d'un groupe
     * jamais ouvert sur cet appareil ; deux copies finiraient par diverger.
     */
    final r = await ouvrirMessagesGroupe(
      pile: pile,
      convId: widget.convId,
      page: page,
    );
    _attenteCle
      ..removeAll([for (final m in r.messages) m.id])
      ..addAll(r.attenteCle);
    return r.messages;
  }

  /// Un message de GROUPE chiffré vient d'arriver (`e2ee_arrivee`, `groupe`) :
  /// on relit la page récente, on l'ouvre, et on la fusionne.
  ///
  /// ⚠️ L'HISTORIQUE DÉJÀ REMONTÉ ET LES ENVOIS EN COURS RESTENT : la page du
  /// serveur ne porte que les plus récents, et pas nos bulles d'attente.
  Future<void> _rafraichirGroupe() async {
    if (!mounted) return;
    try {
      final repo = context.read<ChatRepository>();
      final page = await repo.getMessages(widget.convId);
      if (!mounted) return;
      final ouverts = _garderLeClairConnu(
          (await _ouvrirGroupe(page)).reversed.toList(), _messages);
      if (!mounted || ouverts.isEmpty) return;
      final ids = {for (final m in ouverts) m.id};
      final plusAncien = ouverts.first.createdAt;
      final avant = [
        for (final m in _messages)
          if (!ids.contains(m.id) && m.createdAt.isBefore(plusAncien)) m,
      ];
      final attente = [
        for (final m in _messages)
          if (!ids.contains(m.id) && m.id.startsWith('tmp-') && !_envoisChiffres.containsKey(m.id)) m,
      ];
      final nouveaux = ouverts
          .where((m) => !_messages.any((x) => x.id == m.id) && m.senderId != _myId)
          .toList();
      setState(() {
        _messages = [
          ...avant,
          ...garderEnvoisEnCours(ouverts, _messages, _envoisChiffres.keys.toSet()),
          ...attente,
        ];
        _rebuildCombined();
      });
      for (final m in ouverts) {
        _cacheMsg(m);
      }
      if (nouveaux.isNotEmpty) {
        _markReadRemote();
        if (NotificationSettings.instance.messagesOn) {
          _sonnerMessageRecu(nouveaux.last.senderId);
        }
        _suivreSiEnBas(arrives: nouveaux.length);
      }
    } catch (_) {
      // Le réseau a bronché : la prochaine ouverture relira tout.
    }
  }

  /// Vrai pendant que la version du serveur arrive : la fine barre en haut.
  bool _miseAJour = false;

  /// L'inscription de cette conversation auprès de [DetecteurCapture].
  Object? _jetonCapture;

  Future<void> _load() async {
    // _myId est désormais un getter (toujours à jour) — plus besoin de le figer ici.
    _baseUrl = context.read<ApiClient>().baseUrl;
    initMediaIntegration(_baseUrl);
    /*
     * 🔴 LE CACHE D'ABORD, LE JETON ENSUITE — et l'ordre n'est pas cosmétique.
     *
     * 🐛 `accessToken` LIT LE COFFRE SÉCURISÉ, qui passe par le canal de
     * plateforme. Quand ce canal est occupé — et il l'était, par les cinquante
     * écritures de pré-clés au démarrage — cette lecture ne revient pas, et
     * l'écran reste en chargement INFINI alors que les messages sont là, dans le
     * cache local, disponibles immédiatement.
     *
     * ⚠️ AUCUN AFFICHAGE NE DOIT DÉPENDRE D'UNE LECTURE DE COFFRE SÉCURISÉ. Le
     * jeton ne sert qu'aux appels réseau qui suivent ; les messages déjà connus
     * n'en ont pas besoin. Les faire attendre derrière lui, c'était accepter que
     * n'importe quelle lenteur du coffre vide l'écran.
     */
    /*
     * ⚠️ LE CACHE AUSSI PASSE PAR LE CANAL DE PLATEFORME. `sqflite` ouvre sa
     * base a travers lui : la lecture qui doit NOUS SAUVER de l attente peut
     * elle-meme attendre. Trois secondes, puis on continue sans elle — un
     * ecran vide qui se remplit ensuite vaut mieux qu un ecran qui tourne.
     */
    /*
     * 🐛 « LES JOURNAUX D'APPELS DISPARAISSENT AVANT D'APPARAÎTRE » (user,
     * 01/11/2026). Les appels en cache n'étaient lus qu'APRÈS la réponse du
     * serveur pour les messages : le fil s'affichait sans eux, puis ils
     * venaient s'y insérer. Ils sont lus EN MÊME TEMPS que les messages, et
     * affichés avec eux.
     */
    final appelsEnCache = _appelsEnCache(context.read<CallsRepository>())
        .timeout(const Duration(seconds: 3), onTimeout: () => null);
    final cached = await MessageCache.getConv(widget.convId)
        .timeout(const Duration(seconds: 3), onTimeout: () => const [])
        .catchError((_) => const <Message>[]);
    final appels = await appelsEnCache;
    if (appels != null && mounted) {
      _callsForConv = appels.where((c) => c.convId == widget.convId).toList();
    }
    if ((cached.isNotEmpty || appels != null) && mounted) {
      setState(() {
        if (cached.isNotEmpty) _messages = cached;
        _rebuildCombined();
        if (cached.isNotEmpty) _loading = false;
      });
      for (final m in _messages) {
        _cacheMsg(m);
      }
      _scrollToBottom(immediat: true);
    }

    // Le jeton n'est nécessaire qu'à partir d'ici, pour le réseau.
    if (!mounted) return;
    /*
     * ⚠️ LE COFFRE SÉCURISÉ A DROIT À CINQ SECONDES, PAS DAVANTAGE. Il passe
     * par le canal de plateforme, qui est une file d'attente partagée : si
     * quelque chose l'occupe, cette lecture ne revient pas, et rien ici ne la
     * réveillerait. Cinq secondes sans réponse, c'est déjà une panne ; mieux
     * vaut continuer sans jeton — les appels réseau échoueront proprement —
     * que laisser l'écran tourner à vide.
     */
    _token = await context
        .read<TokenStorage>()
        .accessToken
        .timeout(const Duration(seconds: 5), onTimeout: () => null);

    // La copie est affichée, la version du serveur arrive : la fine barre.
    if (mounted && !_loading) setState(() => _miseAJour = true);
    try {
      final repo = context.read<ChatRepository>();
      final page = await repo.getMessages(widget.convId);
      if (!mounted) return;
      // Groupe chiffré : chaque message porte son chiffré, relu ici (lot 3).
      final msgs = await _ouvrirGroupe(page);
      if (!mounted) return;
      final reversed = _garderLeClairConnu(msgs.reversed.toList(), cached);
      await MessageCache.putConv(widget.convId, reversed);
      setState(() {
        _messages = reversed;
        _rebuildCombined();
        _loading = false;
      });
      for (final m in _messages) {
        _cacheMsg(m);
      }
      _markReadRemote();
      // Pas de retour en bas si l'on a commencé à remonter pendant que la
      // version du serveur arrivait : on ne perd pas sa lecture.
      if (_estEnBasReel) _scrollToBottom(immediat: true);
      _traduitAutomatiquement();
    } on ApiException catch (e) {
      // Plus membre : les messages du cache restent affichés (comme sur
      // WhatsApp), la zone de saisie laisse la place à une phrase.
      if (mounted) {
        setState(() {
          if (e.code == 'PLUS_MEMBRE') {
            final par = e.detail?['par'];
            _depart = (exclu: e.detail?['exclu'] == true, par: par is String && par.isNotEmpty ? par : null);
          }
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    } finally {
      /*
       * 🔴 LE FILET QUI REND LE CHARGEMENT INFINI IMPOSSIBLE.
       *
       * 🐛 Les deux corrections précédentes — le cache avant le jeton, les
       * pré-clés groupées — traitaient DES CAUSES. Celle-ci traite le
       * SYMPTÔME, et c'est volontaire : tant qu'un seul chemin peut sortir
       * d'ici sans éteindre l'indicateur, l'écran peut encore rester bloqué,
       * et la prochaine cause sera une nouvelle découverte en production.
       *
       * ⚠️ UN INDICATEUR DE CHARGEMENT S'ÉTEINT DANS UN `finally`, JAMAIS
       * AILLEURS. Le mettre à faux à la fin du `try` laisse le cas d'erreur
       * découvert ; le mettre dans le `catch` laisse le cas du `return`
       * anticipé. Seul le `finally` couvre les trois sorties.
       */
      if (mounted && (_loading || _miseAJour)) {
        setState(() {
          _loading = false;
          _miseAJour = false;
        });
      }
    }
    // Les enveloppes chiffrées : leur texte n est pas dans `getMessages`.
    // L'état du chiffrement : il commande la bannière.
    unawaited(_lireEtatChiffrement());
    unawaited(_verifierChangementDeCle());
    unawaited(_releverChiffres());
    unawaited(_completerParArchive());

    // Charge aussi les appels de cette conversation pour les afficher façon
    // WhatsApp. Leur copie est déjà affichée : le réseau seulement.
    _loadCalls(cacheDejaLu: appels != null);
  }

  /// Les appels de ce fil connus sans réseau : sa copie à lui, sinon le cache
  /// global des appels. `null` si rien.
  Future<List<CallRecord>?> _appelsEnCache(CallsRepository repo) async {
    try {
      final duFil = await repo.forConversationEnCache(widget.convId);
      if (duFil != null) return duFil;
      final caches = await CallCache.getAll();
      return caches.isEmpty ? null : caches;
    } catch (_) {
      return null;
    }
  }

  // Scroll infini : proche du haut → charge les messages plus anciens.
  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    _syncEnBas();
    // ⚠️ La liste est INVERSÉE : le plus ancien n'est plus au décalage 0, il est
    // à `maxScrollExtent`. Garder l'ancien test (`pixels <= 240`) déclencherait
    // le chargement de l'historique quand on est en bas, c'est-à-dire sur les
    // messages les PLUS RÉCENTS — et jamais quand on remonte le fil.
    final p = _scrollCtrl.position;
    if (p.pixels >= p.maxScrollExtent - 240 &&
        !_loadingOlder &&
        _hasMoreOlder) {
      _loadOlder();
    }
  }

  Future<void> _loadOlder() async {
    if (_loadingOlder || !_hasMoreOlder || _messages.isEmpty) return;
    setState(() => _loadingOlder = true);
    final cursor = _messages.first.id;
    try {
      final repoAncien = context.read<ChatRepository>();
      final older = await _ouvrirGroupe(
          await repoAncien.getMessages(widget.convId, cursor: cursor));
      if (!mounted) return;
      if (older.isEmpty) {
        _hasMoreOlder = false;
      } else {
        /*
         * ⚠️ UNE PAGE ANCIENNE D'UN FIL CHIFFRÉ ARRIVE SANS TEXTE : le serveur
         * ne l'a pas. Le texte déchiffré est dans le cache local — on le
         * recolle, comme au premier chargement. Sans cela, remonter
         * l'historique montrait des bulles vides.
         */
        final connus = await MessageCache.getConv(widget.convId)
            .timeout(const Duration(seconds: 3), onTimeout: () => const [])
            .catchError((_) => const <Message>[]);
        if (!mounted) return;
        final newMsgs = _garderLeClairConnu(older.reversed.toList(), connus);
        final before =
            _scrollCtrl.hasClients ? _scrollCtrl.position.maxScrollExtent : 0.0;
        _loadedOlder = true;
        setState(() {
          _messages = [...newMsgs, ..._messages];
          _rebuildCombined();
        });
        for (final m in newMsgs) {
          _cacheMsg(m);
          MessageCache.upsert(m, widget.convId);
        }
        // Préserve la position visuelle après l'ajout en tête (pas de saut).
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_scrollCtrl.hasClients) return;
          final after = _scrollCtrl.position.maxScrollExtent;
          _scrollCtrl.jumpTo(_scrollCtrl.position.pixels + (after - before));
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  Future<void> _poll() async {
    if (!mounted || _loading) return;
    // Ne pas écraser l'historique chargé via le scroll infini.
    if (_loadingOlder || _loadedOlder) return;
    if (context.read<RealtimeClient>().connected) return;
    try {
      final repo = context.read<ChatRepository>();
      /*
       * 🔴 LES TEXTES CONNUS SONT RECOLLÉS, comme à l'ouverture du fil.
       *
       * 🐛 CE RELAIS REMPLAÇAIT LES BULLES PAR LA PAGE DU SERVEUR, qui n'a
       * jamais le texte d'un message chiffré. Il tourne quand la connexion
       * temps réel est coupée — donc précisément au retour du réseau, avant
       * qu'elle revienne : toute la conversation passait à « indisponible sur
       * cet appareil », et la relève ne remplissait ensuite que les nouveaux
       * messages (test T5 du user, 29/09/2026).
       */
      final page = await repo.getMessages(widget.convId);
      if (!mounted) return;
      final duServeur = _garderLeClairConnu(
          (await _ouvrirGroupe(page)).reversed.toList(), _messages);
      if (!mounted) return;
      // 🐛 La page du serveur n'a pas les bulles d'attente des médias
      // chiffrés : sans cette garde, un PDF envoyé au retour du sélecteur de
      // fichiers disparaissait (voir `envois_chiffres_fil.dart`).
      final latest = garderEnvoisEnCours(
          duServeur, _messages, _envoisChiffres.keys.toSet());
      if (_signature(latest) == _signature(_messages)) return;
      final hadMore = latest.length > _messages.length;
      // 🐛 CE TEST VISAIT LE MAUVAIS BORD : depuis l'inversion de la liste,
      // `maxScrollExtent` est le HAUT du fil (le plus ancien). Le bas est 0.
      final atBottom = _estEnBasReel;
      setState(() {
        _messages = latest;
        _rebuildCombined();
      });
      for (final m in latest) {
        _cacheMsg(m);
      }
      if (hadMore) repo.markRead(widget.convId);
      if (hadMore && atBottom && !_sautEnCours) _scrollToBottom();
    } catch (_) {}
  }

  String _signature(List<Message> msgs) =>
      msgs.map((m) => "${m.id}:${m.status}").join("|");

  // ══════════════════════════════════════════════
  // APPELS DANS LE FIL (WhatsApp-like)
  // ══════════════════════════════════════════════
  DateTime _dateOfCombined(dynamic item) {
    if (item is Message) return item.createdAt;
    if (item is CallRecord) return item.startedAt;
    if (item is GroupeMedias) return item.date;
    return DateTime.now();
  }

  /// Le magasin a avancé (progression, échec, fin) : on redessine.
  void _surEnvois() {
    if (mounted) setState(_rebuildCombined);
  }

  void _rebuildCombined() {
    // 🐛 **LES ENVOIS EN COURS SONT REBÂTIS DEPUIS LE MAGASIN** (correction du
    // 17/08/2026 : « j'envoie un média, je sors, je reviens, ça a disparu »).
    //
    // Le message provisoire n'existe que dans l'état de cet écran. En quittant
    // la conversation, il meurt avec lui, et au retour `_messages` est
    // reconstruit depuis le cache et le serveur — où l'envoi en cours n'existe
    // évidemment pas encore. Sans ces lignes, le média redevenait invisible
    // alors qu'il partait toujours.
    final enCours = EnvoiMediaStore.instance.pour(widget.convId);
    final provisoires = <Message>[
      for (final e in enCours)
        if (!_messages.any((m) => m.id == e.tempId))
          Message(
            id: e.tempId,
            convId: e.convId,
            senderId: _myId ?? "",
            content: e.legende,
            type: e.msgType,
            status: "SENT",
            replyToId: e.replyToId,
            replyTo: null,
            media: const [],
            // L'heure de CRÉATION de l'envoi, pas celle du retour dans la
            // conversation : la bulle doit reprendre sa place dans le fil.
            createdAt: e.creeA,
          ),
    ];
    // Les envois qui attendent la fin d'une compression (21/11/2026) : leur
    // bulle « Compression… » vit dans `PreparationsEnvoi`, pas ici.
    for (final p in PreparationsEnvoi.instance.pour(widget.convId)) {
      if (!_messages.any((m) => m.id == p.id)) {
        provisoires.add(Message(
          id: p.id,
          convId: p.convId,
          senderId: _myId ?? "",
          content: p.legende,
          type: p.msgType,
          status: "PENDING",
          replyToId: p.replyToId,
          replyTo: null,
          media: [
            MessageMedia(
                id: p.id, url: '', mimeType: 'application/octet-stream', chiffre: true)
          ],
          createdAt: p.creeA,
        ));
      }
    }
    // 🐛 Même chose pour un envoi CHIFFRÉ en morceaux (27/10/2026, « je vois
    // les APK puis ils disparaissent ») : sa copie venait du cache, puis la
    // synchronisation l'effaçait — le serveur ne publie qu'au dernier morceau.
    for (final s in SuiviEnvoisMorceaux.instance.enCoursPour(widget.convId)) {
      final m = s.message;
      if (m != null && !_messages.any((x) => x.id == m.id)) provisoires.add(m);
    }
    /*
     * 🐛 DEUX BULLES POUR LE MÊME FICHIER (user, 27/10/2026) : la bulle
     * « Envoi… 22 % » et, à côté, la copie du message — rangée en cache dès
     * le départ — qui avait l'air déjà envoyée. Tant que la bulle d'attente
     * existe, la copie ne s'affiche pas.
     */
    /*
     * 🐛 DES FICHIERS DISPARAISSAIENT PENDANT L'ENVOI, PUIS REVENAIENT À LA FIN
     * (user, 29/10/2026). La copie était masquée dès qu'une bulle d'attente
     * était INSCRITE — même quand un rechargement du fil l'avait fait sortir de
     * la liste : plus rien ne s'affichait. Elle n'est masquée que si sa bulle
     * est réellement là ; sinon elle s'affiche, avec l'avancement.
     */
    final bullesPresentes = <String>{
      for (final e in _bulleDeMessage.entries)
        if (_messages.any((m) => m.id == e.value)) e.key,
    };
    final all = <dynamic>[
      ..._messages.where((m) => !bullesPresentes.contains(m.id)),
      ...provisoires.where((m) => !bullesPresentes.contains(m.id)),
      ..._callsForConv,
    ];
    all.sort((a, b) => _dateOfCombined(a).compareTo(_dateOfCombined(b)));
    final avant = _combined.length;
    _combined = _regroupeMedias(all);
    _frontiere = indiceFrontiere(_combined);
    // 🔬 Trace temporaire : un changement du NOMBRE d'éléments déplace tout ce
    // qui suit dans une liste ancrée en haut. C'est l'un des deux suspects.
    if (avant != _combined.length) {
      debugPrint(
          "[DEFIL] liste recomposée — $avant → ${_combined.length} éléments");
    }
  }

  /// Regroupe en UNE grille les messages de médias consécutifs d'un même
  /// expéditeur.
  ///
  /// 🔴 **POURQUOI C'EST INDISPENSABLE, et pas un embellissement** : le client
  /// web n'envoie QU'UN média par message (`websocket-service.ts` n'a pas de
  /// `mediaIds`), et l'application de l'équipe non plus. Cinq photos envoyées
  /// depuis le web arrivent donc en CINQ messages : la grille existante, qui ne
  /// regroupe que les médias d'un même message, ne pouvait rien y faire, et le
  /// fil affichait cinq bulles empilées. C'est le défaut « réception de
  /// plusieurs photos en groupe » signalé par le user.
  ///
  /// Sert aussi à nos propres envois : au-delà de 10 médias, l'envoi est
  /// découpé en plusieurs messages (plafond serveur) — le regroupement les
  /// réunit visuellement.
  ///
  /// ⚠️ **Ce qui est volontairement EXCLU du regroupement**, parce que le
  /// message porte alors quelque chose que la grille ne saurait pas montrer :
  /// une légende (elle appartient à SON message), une réaction, une étoile, une
  /// citation, un message supprimé, et un envoi encore en cours. Mieux vaut une
  /// bulle seule qu'une information effacée par un regroupement.
  List<dynamic> _regroupeMedias(List<dynamic> items) {
    bool groupable(dynamic x) {
      if (x is! Message) return false;
      if (x.media.isEmpty) return false;
      if (x.isDeleted) return false;
      if (x.replyToId != null) return false;
      if (x.reactions.isNotEmpty) return false;
      if (x.starred) return false;
      // Un envoi en cours ne se regroupe pas : sa bulle porte une progression,
      // qui n'aurait aucun sens fondue dans une grille.
      if (EnvoiMediaStore.instance.parTempId(x.id) != null) return false;
      final t = _typeEffectif(x);
      return t == 'IMAGE' || t == 'VIDEO';
    }

    final sortie = <dynamic>[];
    var i = 0;
    while (i < items.length) {
      final courant = items[i];
      if (!groupable(courant)) {
        sortie.add(courant);
        i++;
        continue;
      }
      final lot = <Message>[courant as Message];
      var j = i + 1;
      while (j < items.length && lot.length < 10) {
        final suivant = items[j];
        if (!groupable(suivant)) break;
        final msg = suivant as Message;
        if (msg.senderId != lot.last.senderId) break;
        // 60 s : c'est le temps qu'un envoi multiple met à s'égrener, pas celui
        // d'une conversation. Au-delà, deux photos sont deux propos distincts et
        // les fondre effacerait cette distinction.
        if (msg.createdAt.difference(lot.last.createdAt).inSeconds > 60) break;
        lot.add(msg);
        j++;
      }
      // Au plus UNE légende par lot, comme le web (`groupMediaRuns`) : deux
      // légendes ne tiennent pas sous une seule grille, et on préfère alors ne
      // pas regrouper plutôt que d'en perdre une.
      final legendes =
          lot.where((m) => (m.content ?? '').trim().isNotEmpty).length;
      if (lot.length > 1 && legendes <= 1) {
        sortie.add(GroupeMedias(lot));
      } else {
        sortie.addAll(lot);
      }
      i = j;
    }
    return sortie;
  }

  /// Recharge les appels de cette conversation : le cache pour l'affichage
  /// immédiat, puis le serveur qui fait autorité.
  ///
  /// ⚠️ La version précédente n'interrogeait le serveur QUE si le cache était
  /// vide, donc ne pouvait jamais découvrir un appel nouveau : un seul appel en
  /// cache suffisait à ce que tous les rechargements suivants relisent ce même
  /// cache. L'événement WebSocket arrivait bien, mais ne changeait rien.

  /// Relève les enveloppes chiffrées et remplit le texte des messages vides.
  ///
  /// 🔴 SANS CET APPEL, LE MOBILE NE LIT RIEN. Un message chiffré arrive avec un
  /// `content` VIDE — le serveur ne l'a jamais eu. Le texte est dans une
  /// enveloppe qu'il faut relever et déchiffrer soi-même. Tant que personne ne
  /// le faisait, le fil restait désespérément vide côté mobile.
  ///
  /// ⚠️ ON ACQUITTE APRÈS AVOIR DÉCHIFFRÉ, jamais avant — c'est `relever` qui
  /// s'en charge. Une enveloppe acquittée est définitivement perdue : le ratchet
  /// a avancé et la clé du message est détruite.
  ///
  /// ⚠️ NE LÈVE JAMAIS. Un échec de déchiffrement ne doit pas empêcher
  /// l'affichage des messages en clair de la même conversation.
  /// Le fil est-il chiffré ?
  ///
  /// ⚠️ ON DEMANDE AU SERVEUR plutôt que de le deviner du contenu des messages :
  /// un seul message ancien, arrivé en clair avant l'activation, ferait conclure
  /// que le fil ne l'est pas — et la bannière clignoterait au défilement.
  bool _filChiffre = false;

  /// Fil avec le compte officiel « Alanya Work » : on n'y répond pas.
  ///
  /// La saisie cède la place à un bandeau, et l'appel disparaît de la barre
  /// (décision du user, 16/10/2026, « comme sur WhatsApp »). Lu dans le cache
  /// des conversations ; à défaut, le premier refus `COMPTE_OFFICIEL` du
  /// serveur le pose. Ne repasse jamais à `false` : le serveur ne change pas
  /// d'avis sur un compte officiel.
  bool _officiel = false;

  // ── Réservation de la conversation, la « prise de main » (14/12/2026) ──
  //
  // Un compte d'entreprise ouvert sur plusieurs appareils : celui qui réserve
  // la conversation est le seul à pouvoir y écrire et à recevoir ses appels.
  // Les autres la lisent toujours. Règle tenue par le serveur, qui refuse
  // aussi l'envoi (423) ; ici on ne fait que la montrer.
  bool _reservable = false;
  int? _monAppareil;
  int? _verrouAppareil;
  String? _verrouDetenteur;
  bool _verrouEnCours = false;

  bool get _parMoi =>
      _verrouAppareil != null && _monAppareil != null && _verrouAppareil == _monAppareil;
  bool get _reserveeAilleurs => _verrouAppareil != null && !_parMoi;

  Future<void> _chargerVerrou() async {
    try {
      final d = await context.read<ChatRepository>().verrou(widget.convId);
      if (!mounted) return;
      final lock = (d['lock'] as Map?)?.cast<String, dynamic>();
      setState(() {
        _reservable = d['reservable'] == true;
        _monAppareil = (d['appareilId'] as num?)?.toInt() ?? _monAppareil;
        _verrouAppareil = (lock?['appareilId'] as num?)?.toInt();
        _verrouDetenteur = lock?['detenteur'] as String?;
      });
    } catch (_) {
      // Serveur plus ancien ou réseau coupé : rien à montrer, le serveur reste
      // le garde de l'écriture.
    }
  }

  void _surVerrou(Map<String, dynamic> e) {
    if (e["convId"] != widget.convId) return;
    setState(() {
      _verrouEnCours = false;
      if (e["locked"] == true) {
        _verrouAppareil = (e["appareilId"] as num?)?.toInt();
        _verrouDetenteur = e["detenteur"] as String? ?? _verrouDetenteur;
      } else {
        _verrouAppareil = null;
        _verrouDetenteur = null;
      }
    });
  }

  Future<void> _basculerVerrou() async {
    if (_reserveeAilleurs || _verrouEnCours) return;
    final id = _monAppareil ?? await DeviceRegistry.instance.appareilId();
    if (id == null || !mounted) return;
    _monAppareil = id;
    final moi = context.read<AuthController>().user;
    setState(() => _verrouEnCours = true);
    _rt.conversationLock(widget.convId, !_parMoi,
        appareilId: id,
        detenteur: moi == null ? null : "${moi.nomAffiche} · ${DeviceRegistry.instance.libelle}");
    // Sans réponse du serveur (réseau coupé), le bouton redevient utilisable.
    Future.delayed(const Duration(seconds: 6), () {
      if (mounted && _verrouEnCours) setState(() => _verrouEnCours = false);
    });
  }

  Widget _bandeauReservee() {
    final nom = _verrouDetenteur?.trim();
    return SafeArea(
      top: false,
      child: Container(
        width: double.infinity,
        color: _composerBg,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(children: [
          Icon(Icons.lock_outline, size: 18, color: _muted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              nom == null || nom.isEmpty
                  ? tr(context, 'conv_reservee_appareil')
                  : tr(context, 'conv_reservee_par', {'nom': nom}),
              style: TextStyle(fontSize: 13, color: _muted),
            ),
          ),
        ]),
      ),
    );
  }

  /// Le badge de l'interlocuteur, décidé par le serveur (lu dans le cache).
  BadgeCompte? _badge;

  /// Le badge à dessiner : celui du serveur, ou celui du compte officiel —
  /// même règle que `Conversation.badgeAffiche`.
  BadgeCompte? get _badgeAffiche =>
      _badge ?? (_officiel && !widget.isGroup ? BadgeCompte.officielParDefaut : null);

  Future<void> _lireOfficiel() async {
    final officiel = await ConversationCache.estOfficielle(widget.convId);
    if (officiel && mounted && !_officiel) setState(() => _officiel = true);
    final badge = await ConversationCache.badgeDe(widget.convId);
    if (badge != null && mounted) setState(() => _badge = badge);
  }

  /// Le serveur vient de refuser un envoi au compte officiel.
  void _surRefusOfficiel({String? tempId}) {
    if (!mounted) return;
    if (tempId != null) _marquerStatut(tempId, "FAILED");
    setState(() => _officiel = true);
  }

  /// Peut-on modifier ce message ?
  ///
  /// 🐛 « MODIFIER » ÉTAIT PROPOSÉ SUR UNE BULLE CHIFFRÉE, et le nouveau texte
  /// partait EN CLAIR : écrit dans `message.content`, remonté dans l'aperçu de
  /// la liste, diffusé aux participants. Le serveur le refuse désormais
  /// (`CONVERSATION_CHIFFREE`) ; l'écran ne doit pas le proposer, d'autant qu'il
  /// affiche la modification AVANT la réponse du serveur.
  ///
  /// ⚠️ RÉTABLI DANS UN FIL CHIFFRÉ (07/10/2026, « modifier le message ne
  /// donne plus ») pour un message CHIFFRÉ déjà envoyé : le nouveau texte part
  /// chiffré (`_modifierChiffre`). Un ancien message écrit en clair avant
  /// l'activation reste non modifiable — le serveur le refuse.
  bool _peutModifier(Message m) =>
      m.senderId == _myId &&
      m.type == 'TEXT' &&
      // Deux heures pour modifier (décision du user, 07/10/2026).
      peutEncoreModifier(m.createdAt) &&
      (!_filChiffre ||
          (m.chiffre && !m.id.startsWith('tmp-') && m.status != 'FAILED'));

  /// Peut-on transférer ce message ?
  ///
  /// ⚠️ LE SERVEUR RECOPIE `content`, ET UN TEXTE CHIFFRÉ N'EN A PAS : il
  /// produirait une bulle vide chez le destinataire. Les médias, eux, ne sont
  /// pas chiffrés et restent transférables — même règle que
  /// `backend-alanya/src/lib/e2ee-clair.mjs`.
  ///
  /// ⚠️ RÉTABLI POUR LES FILS CHIFFRÉS (07/10/2026) : le téléphone renvoie
  /// lui-même le contenu en clair qu'il a (`transfert_appareil.dart`).
  bool _peutTransferer(Message m) =>
      // Une vue unique ne se transfère pas : le serveur le refuse aussi.
      !m.vueUnique &&
      // Un document sensible ne se transfère ni ne se partage (24/10/2026).
      !_estSensible(m) &&
      !m.isDeleted &&
      !m.id.startsWith('tmp-') &&
      // Un message chiffré dont l'appareil n'a ni le texte ni le média.
      ((m.content ?? '').trim().isNotEmpty ||
          m.mediaChiffre != null ||
          (m.media.isNotEmpty && !m.media.first.chiffre));

  Future<void> _lireEtatChiffrement() async {
    final pile = context.e2ee;
    if (pile == null) return;
    /*
     * ⚠️ LA MÉMOIRE D'ABORD, LE SERVEUR ENSUITE. Un fil déjà vu chiffré
     * s'affiche chiffré tout de suite, et le reste même si le serveur
     * répond le contraire (voir `E2eeFil.noteEtat`).
     */
    await pile.fil.chargerMemoire();
    if (mounted && pile.fil.estChiffree(widget.convId) && !_filChiffre) {
      setState(() => _filChiffre = true);
    }
    try {
      final e = await pile.fil.etatComplet(widget.convId);
      if (mounted && e.actif != _filChiffre) setState(() => _filChiffre = e.actif);

      /*
       * ══════ L'ACTIVATION SILENCIEUSE ══════
       *
       * 🔴 PLUS PERSONNE N'ACTIVE À LA MAIN (décision du user, 12/10/2026 :
       * « par défaut, dans l'application, le chiffrement doit être activé »).
       * Le chiffrement s'allume ici, tout seul, à l'ouverture de la
       * conversation.
       *
       * ⚠️ TOUTES LES CONDITIONS DU SERVEUR SONT RESPECTÉES, et c'est lui qui
       * les donne : réglage du compte, périmètre, clés présentes, et droit
       * d'administrateur pour un groupe. On ne force rien — une conversation
       * qui ne PEUT pas être chiffrée reste en clair.
       *
       * ⚠️ ET SANS UN MOT, ni en cas de succès ni en cas d'échec : l'utilisateur
       * n'a rien demandé, il n'a donc rien à comprendre. C'est toute la
       * différence avec un bouton, qui devait expliquer pourquoi il était grisé.
       */
      if (!e.aActiverSilencieusement) return;
      try {
        if (e.groupe) {
          await pile.fil.groupe.activer(widget.convId);
        } else {
          await pile.fil.activer(widget.convId);
        }
        if (mounted) setState(() => _filChiffre = true);
      } catch (_) {
        // Pas chiffrée aujourd'hui : on réessaiera à la prochaine ouverture.
      }
    } catch (_) {
      // Sans réponse, on n'affirme rien : pas de bannière plutôt qu'une fausse.
    }
  }

  /// Avertit si la clé du correspondant a changé.
  ///
  /// 🔴 ON AVERTIT, ON NE BLOQUE JAMAIS. Un changement de clé est soit une
  /// réinstallation, soit une interposition — et les deux sont INDISTINGUABLES.
  /// Bloquer punirait la réinstallation, de loin le cas le plus fréquent.
  ///
  /// ⚠️ LA SEULE ACTION UTILE EST DE COMPARER LE CODE hors de ce canal : c'est
  /// donc la seule que l'avertissement propose.
  Future<void> _verifierChangementDeCle() async {
    final pile = context.e2ee;
    final pair = widget.otherUserId;
    if (pile == null || pair == null) return;
    /*
     * 🔴 ON LIT, ON NE CONSOMME PLUS. L'ancien `Set.remove()` faisait les deux
     * d'un coup : lire l'alerte SUFFISAIT à la faire disparaître, même si
     * l'écran se refermait avant d'avoir rien affiché.
     *
     * ⚠️ L'ALERTE NE S'ÉTEINT QUE SUR UN GESTE : c'est ce que veut dire un
     * accusé de LECTURE. Tant que personne n'a touché « Vérifier » ou
     * « Ignorer », elle revient à la prochaine ouverture.
     */
    if (!await pile.coffre.cleAChange(pair)) return;
    if (!mounted) return;

    // ⚠️ Par `montrerAvertissementCle` : le messager y est pris une fois, et
    // les bandeaux en file effacés — voir pourquoi dans `e2ee_widgets.dart`.
    _messagerBandeau = montrerAvertissementCle(
      context,
        nomPair: widget.title,
        onVerifier: () {
          unawaited(pile.coffre.oublierAvertissement(pair));
          // Ouvre l'écran de vérification lui-même : le bouton ne donnait
          // qu'un conseil (« ouvrez les infos du contact… »), 02/10/2026.
          if (!mounted) return;
          unawaited(ouvrirVerificationCle(context,
              pairId: pair, nomPair: widget.title));
        },
        /*
         * ⚠️ « IGNORER » ÉTEINT L'ALERTE AUSSI, ET DÉFINITIVEMENT. C'est un
         * accusé de lecture, pas un accord : rien ici ne dit que la nouvelle
         * clé est la bonne. Mais la personne l'a VUE, et la lui resservir
         * chaque jour lui apprendrait à la balayer sans la lire.
         */
        onIgnorer: () {
          unawaited(pile.coffre.oublierAvertissement(pair));
        },
    );
  }

  /// Le messager qui porte le bandeau « clé changée » de CE fil, pour le
  /// retirer en quittant l'écran — voir `dispose`.
  ScaffoldMessengerState? _messagerBandeau;

  /// Va chercher dans l'archive ce qui manque à CETTE conversation.
  ///
  /// 🔴 L'ARCHIVE ÉTAIT LÀ, ET IL FALLAIT ALLER LA CHERCHER À LA MAIN — dans
  /// Paramètres, puis Sauvegarde chiffrée. Ça marchait, et c'est bien le
  /// problème : la donnée existait, le chemin existait, et seul un geste manuel
  /// les reliait.
  ///
  /// ⚠️ ON NE LE FAIT QUE S'IL MANQUE QUELQUE CHOSE. Une conversation dont
  /// toutes les bulles ont leur texte n'a rien à restaurer, et déchiffrer
  /// l'archive entière à chaque ouverture coûterait cher pour rien.
  ///
  /// ⚠️ `force: true` — le raccourci du démarrage compare le NOMBRE de blocs
  /// de l'archive, ce qui ne dit rien de notre cache local. Ici on SAIT qu'il
  /// manque quelque chose : c'est plus sûr que le raccourci.
  ///
  /// ⚠️ ET ON RELIT LE CACHE APRÈS. Restaurer sans relire ne changerait rien à
  /// l'écran déjà affiché — c'est exactement ce qui obligeait à ressortir de la
  /// conversation et à y revenir.
  Future<void> _completerParArchive() async {
    final pile = context.e2ee;
    if (pile == null) return;

    /*
     * 🐛 CE RATTRAPAGE NE S'EXÉCUTAIT JAMAIS. Il testait `_filChiffre`, que
     * `_lireEtatChiffrement` — lancé juste avant, SANS être attendu — n'avait
     * pas encore reçu du serveur : il valait toujours `false`, et la fonction
     * sortait à la première ligne. D'où « les messages chiffrés ne sortent
     * en clair qu'à la deuxième ouverture » (user, 28/09/2026).
     *
     * ⚠️ LES MESSAGES LE DISENT EUX-MÊMES : le serveur marque `chiffre` chaque
     * ligne qui a une enveloppe. Aucune attente, et seules les bulles
     * réellement chiffrées déclenchent la reprise.
     */
    if (!_manqueUnTexteChiffre()) return;

    try {
      await pile.sauvegarde.reprendreAuDemarrage(pile.coffre, force: true);
      // La relecture du cache se fait sur `restaurations` : voir `_surRestauration`.
    } catch (_) {
      // Archive fermée ou réseau coupé : l'écran dit déjà « indisponible ».
    }
  }

  /// Un message en tête-à-tête chiffré auquel il manque son contenu : un texte
  /// vide, ou un MÉDIA sans sa clé.
  ///
  /// 🐛 LES MÉDIAS N'Y ÉTAIENT PAS (cas Toti → steve, 10/10/2026). Une vidéo
  /// reçue sans enveloppe pour cet appareil restait « Média chiffré —
  /// indisponible » : seul un TEXTE manquant déclenchait la reprise de
  /// l'archive, qui porte pourtant aussi le descripteur du fichier.
  ///
  /// ⚠️ PAS LES MESSAGES DE GROUPE : leur chiffré se relit sur le serveur.
  bool _manqueUnTexteChiffre() => _messages.any((m) =>
      m.chiffre &&
      m.chiffreGroupe == null &&
      !m.isDeleted &&
      (m.type == 'TEXT'
          ? (m.content ?? '').isEmpty
          : const {'IMAGE', 'VIDEO', 'AUDIO', 'FILE'}.contains(m.type) && m.mediaChiffre == null));

  /// L'archive vient de ranger des textes : si ce fil en fait partie, on relit
  /// le cache pour remplir les bulles vides — sans attendre une réouverture.
  Future<void> _surRestauration(Set<String> fils) async {
    if (!fils.contains(widget.convId) || !mounted) return;
    if (!_manqueUnTexteChiffre()) return;
    try {
      final cache = await MessageCache.getConv(widget.convId)
          .timeout(const Duration(seconds: 3), onTimeout: () => const []);
      if (cache.isEmpty || !mounted) return;
      setState(() {
        _messages = _garderLeClairConnu(_messages, cache);
        _rebuildCombined();
      });
    } catch (_) {}
  }

  Future<void> _releverChiffres() async {
    final pile = context.e2ee;
    if (pile == null) return;

    try {
      /*
       * 🔴 `releverEtRanger`, JAMAIS `fil.relever()` NU. La relève ramène les
       * enveloppes de TOUS les fils ; ce passage ne rangeait que celles du fil
       * ouvert, et le texte des autres était acquitté puis perdu.
       */
      /*
       * 🔴 AVEC REPRISES. Juste après une coupure réseau, le premier essai part
       * souvent avant que le réseau soit vraiment revenu ; son échec était
       * avalé, et tout ce qui était arrivé pendant la coupure restait
       * « indisponible sur cet appareil » jusqu'à ce qu'on rouvre le fil
       * (signalé le 29/09/2026). Voir `avecReprises`.
       */
      final r = await avecReprises(pile.releverEtRanger, continuer: () => mounted);
      if (r == null) return;

      /*
       * 🔴 UN ÉCHEC DE DÉCHIFFREMENT SE DIT. IL ÉTAIT COMPTÉ ET JAMAIS MONTRÉ.
       *
       * `relever()` rend `illisibles` depuis le premier jour, et personne ne
       * le regardait. Une enveloppe qu'on n'arrive pas à ouvrir produisait
       * donc exactement le même écran qu'une enveloppe absente : une bulle
       * vide. Deux situations opposées — « je ne l'ai pas reçue » et « je
       * l'ai reçue et je n'ai pas pu la lire » — rendues indistinguables.
       *
       * ⚠️ C'EST CE SILENCE QUI A COÛTÉ LE PLUS DE TOURS cette semaine. On
       * nomme, et on dit le geste qui répare : la session vient d'être jetée,
       * le prochain message envoyé d'ici remettra les deux côtés d'accord.
       */
      if (r.illisibles > 0 && mounted) {
        showAppSnackBar(
          '${r.illisibles} message(s) chiffré(s) illisible(s) — la session a '
          'été réinitialisée. Envoyez un message pour la rétablir.',
        );
      }

      _appliquerReleve(r.messages);
    } catch (_) {
      // Silencieux : les messages en clair de la conversation restent affichés.
    }
  }

  /// Ce qu’une relève apporte à CE fil : bulles remplies, bulles ajoutées.
  ///
  /// ⚠️ APPELÉE DEUX FOIS POUR UNE MÊME RELÈVE quand c’est cet écran qui l’a
  /// lancée — par son retour ET par le flux `PileE2ee.releves`. C’est voulu et
  /// sans effet : `fusionnerReleve` ignore un message déjà affiché, donc ni
  /// double bulle ni double son.
  void _appliquerReleve(List<MessageClair> messages) {
    if (messages.isEmpty || !mounted) return;

    /*
     * 🔴 REMPLIR LES BULLES VIDES, ET AJOUTER CELLES QUI MANQUENT.
     *
     * 🐛 « LE MESSAGE N’APPARAÎT PAS TANT QU’ON NE ROUVRE PAS LA
     * CONVERSATION » (user, 28/09/2026, mobile seulement). Un message chiffré
     * est créé par la route REST, qui ne diffuse rien : on ne reçoit pas
     * l’événement `message` qui ajoute la bulle, seulement `e2ee_arrivee`. Ce
     * passage ne faisait que REMPLIR les bulles déjà affichées ; le nouveau
     * message n’était ajouté nulle part. Voir `fusionnerReleve`, et
     * `test/fusion_releve_test.dart`.
     *
     * ⚠️ LE WEB N’A PAS CE DÉFAUT : il recharge tout le fil sur
     * `e2ee_arrivee`. Ici, pas de `_load()` — qui relance lui-même une relève.
     *
     * ⚠️ NI CACHE NI ARCHIVE ICI : `releverEtRanger` les a DÉJÀ écrits, fil
     * par fil, avant l’acquittement. (Le `putConv` qui était ici vidait le
     * fil entier avant d’écrire la liste affichée : il aurait effacé ce
     * rangement.)
     */
    final fusion = fusionnerReleve(_messages, messages, widget.convId);
    final nouveaux = fusion.ajoutes;

    if (!mounted) return;
    setState(() {
      _messages = fusion.liste;
      _rebuildCombined();
    });

    if (nouveaux.isNotEmpty) {
      // Mêmes gestes qu'un message arrivé par le temps réel : on le lit, on
      // sonne si le réglage le veut, on descend — si l'on était en bas.
      final dAutrui = nouveaux.where((m) => m.senderId != _myId).toList();
      if (dAutrui.isNotEmpty) {
        _markReadRemote();
        if (NotificationSettings.instance.messagesOn) {
          _sonnerMessageRecu(dAutrui.last.senderId);
        }
      }
      _suivreSiEnBas(arrives: dAutrui.length);
    }
  }

  Future<void> _loadCalls({bool cacheDejaLu = false}) async {
    // Dépôt capturé AVANT tout await : le lire après reviendrait à toucher un
    // BuildContext qui peut avoir été démonté entre-temps.
    final repo = context.read<CallsRepository>();
    /*
     * 🐛 « BEAUCOUP DE CHOSES NE SONT PAS EN CACHE, COMME LES APPELS » (user,
     * 18/10/2026). Le fil ne lisait que le cache GLOBAL des appels, qui ne
     * garde que les derniers toutes conversations confondues : les appels plus
     * anciens de CE fil n'apparaissaient qu'après le réseau. Il a maintenant sa
     * copie à lui ; le cache global ne sert plus que de repli.
     */
    if (!cacheDejaLu) {
      final caches = await _appelsEnCache(repo);
      if (caches != null && mounted) _appliqueCalls(caches);
    }
    try {
      // Endpoint dédié à CETTE conversation, au lieu des 50 derniers appels
      // toutes conversations confondues qu'il fallait ensuite filtrer. Au-delà
      // de ces 50, les appels de la conversation ouverte tombaient hors de la
      // fenêtre et disparaissaient du fil sans rien indiquer.
      final calls = await repo.forConversation(widget.convId);
      if (!mounted) return;
      _appliqueCalls(calls);
      // ⚠️ PAS de CallCache.putAll ici : ce cache porte l'historique GLOBAL,
      // que l'écran Appels relit tel quel. Y écrire les appels d'une seule
      // conversation effacerait tous les autres — `putAll` commence par vider
      // la table.
    } catch (_) {
      // Repli : un serveur sans l'endpoint dédié répond 404. On repasse par
      // l'historique global, filtré comme avant.
      try {
        final calls = await repo.history();
        if (!mounted) return;
        _appliqueCalls(calls);
      } catch (_) {}
    }
  }

  void _appliqueCalls(List<CallRecord> calls) {
    final filtered = calls.where((c) => c.convId == widget.convId).toList();
    if (!mounted) return;
    setState(() {
      _callsForConv = filtered;
      _rebuildCombined();
    });
  }

  /// Insère (ou remplace) un appel poussé par le serveur, sans requête.
  ///
  /// Remplace par le même identifiant plutôt que d'ajouter : un appel passe par
  /// plusieurs états, et le même arriverait deux fois dans le fil.
  ///
  /// Réarme le garde anti-rafale : l'appel étant déjà à jour, le
  /// `call_state` qui l'accompagne n'a plus rien à aller chercher.
  void _integreAppel(CallRecord c) {
    if (c.convId != widget.convId) return;
    _dernierRafraichissementAppels = DateTime.now();
    final liste = List<CallRecord>.from(_callsForConv);
    final i = liste.indexWhere((x) => x.id == c.id);
    if (i >= 0) {
      liste[i] = c;
    } else {
      liste.add(c);
    }
    if (!mounted) return;
    setState(() {
      _callsForConv = liste;
      _rebuildCombined();
    });
  }

  /// Voir l'homologue dans la liste des conversations : garde anti-rafale pour
  /// les rafraîchissements automatiques, qui se déclenchent souvent ensemble.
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

  // ── Formalisme centralisé (lib/core/call_status.dart) ──
  // Respecte : MISSED=entrant sans réponse, REJECTED=entrant refusé par moi,
  // NO_ANSWER/Refusé=sortant non décroché/rejeté par autre, BUSY=occupé
  // Nuance A->B : B ne décroche pas => A "Appel sans réponse", B "Appel manqué"
  //               B rejette => A "Appel refusé", B "Appel rejeté"
  String _preciseCallStatus(CallRecord c) =>
      CallStatusFormalisme.preciseLabel(c);

  String _callTitleInChat(CallRecord c) => CallStatusFormalisme.titleInChat(c);

  String _callDetailInChat(CallRecord c) =>
      CallStatusFormalisme.detailInChat(c);

  IconData _callIconFor(CallRecord c) => CallStatusFormalisme.iconFor(c);

  Color _callColorFor(CallRecord c) =>
      CallStatusFormalisme.colorFor(c, danger: _danger, positive: _positive);

  String _formatCallDateTime(DateTime dt) =>
      CallStatusFormalisme.formatDateTime(dt);

  String _formatCallDuration(int? sec) =>
      CallStatusFormalisme.formatDuration(sec);

  Widget _callBubbleInChat(CallRecord c) {
    final title = _callTitleInChat(c); // ex: Appel vocal entrant / sortant
    final detail =
        _callDetailInChat(c); // Rejeté / Sans réponse / Répondu / Occupé
    final icon = _callIconFor(c);
    final color = _callColorFor(c); // rouge / vert / bleu selon demande
    final time = _time(c.startedAt); // HH:mm comme dans l'image
    final dur = _formatCallDuration(c.durationSec);
    // De quel côté sortir la bulle : décidé sur `callerId`, le fait brut, et
    // non sur le booléen `isOutgoing`. Les deux disent la même chose tant que
    // le serveur est juste, mais `callerId` se vérifie ici même — une bulle du
    // mauvais côté est une erreur qu'on ne peut pas rattraper à la lecture.
    // `emisPar` retombe sur `isOutgoing` si le serveur n'envoie pas encore
    // `callerId`.
    final mine = c.emisPar(_myId);

    // Bulle fine type WhatsApp (demande : épaisseur trop grosse, on réduit)
    // Fond conservé d'origine (_cardBg), alignée gauche/droite
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: InkWell(
        // Pas d'appel dans un groupe pour l'instant (06/11/2026) : un groupe
        // se retrouve en réunion. La bulle reste, elle ne rappelle plus.
        onTap: widget.isGroup ? null : () => _showCallChoice(c),
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(mine ? 10 : 0),
          topRight: Radius.circular(mine ? 0 : 10),
          bottomLeft: const Radius.circular(10),
          bottomRight: const Radius.circular(10),
        ),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          constraints: const BoxConstraints(maxWidth: 260),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(mine ? 10 : 0),
              topRight: Radius.circular(mine ? 0 : 10),
              bottomLeft: const Radius.circular(10),
              bottomRight: const Radius.circular(10),
            ),
            border: Border.all(color: _hairline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.call, size: 14, color: color),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _dark ? AlanyaColors.craie : AlanyaColors.ink,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 10, color: color),
                        const SizedBox(width: 3),
                        Flexible(
                          child: Text(
                            dur.isNotEmpty
                                ? "$detail · $time · $dur"
                                : "$detail · $time",
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: color,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showCallChoice(CallRecord c) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                c.isGroup
                    ? "Rappeler le groupe ?"
                    : "Rappeler ${widget.title} ?",
                style:
                    const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: Icon(Icons.call, color: _positive),
              title: Text(tr(context, 'audio_call')),
              onTap: () => Navigator.pop(ctx, "AUDIO"),
            ),
            ListTile(
              leading: Icon(Icons.videocam, color: _positive),
              title: Text(tr(context, 'video_call')),
              onTap: () => Navigator.pop(ctx, "VIDEO"),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (choice != null) {
      _startCall(choice);
    }
  }

  bool _needsDateSeparatorCombined(int index) {
    if (index == 0) return true;
    final prev = _dateOfCombined(_combined[index - 1]).toLocal();
    final curr = _dateOfCombined(_combined[index]).toLocal();
    return prev.year != curr.year ||
        prev.month != curr.month ||
        prev.day != curr.day;
  }

  // ══════════════════════════════════════════════
  // SEND
  // ══════════════════════════════════════════════
  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty) return;
    _proposerEnHaut();
    // Les mentions encore présentes dans le texte — voir `_mentionsAEnvoyer`,
    // qui écarte celles que l'utilisateur a effacées après les avoir choisies.
    final mentions = _mentionsAEnvoyer(text);
    // Mode édition : on modifie le message au lieu d'en envoyer un nouveau.
    if (_editing != null) {
      _submitEdit(text);
      return;
    }
    _typingDebounce?.cancel();
    _emitTyping(false); // on arrête l'indicateur dès l'envoi
    final rt = context.read<RealtimeClient>();
    final replyId = _replyTo?.id;

    /*
     * 🔴 LE CHEMIN CHIFFRÉ PASSE AVANT TOUT LE RESTE, ET IL MANQUAIT.
     *
     * 🐛 `E2eeFil.envoyer` était ÉCRIT MAIS APPELÉ PAR PERSONNE : `grep
     * '.envoyer('` ne rendait rien. Dans une conversation chiffrée, le mobile
     * empruntait donc le chemin ordinaire — celui d'en dessous.
     *
     * ⚠️ LE SERVEUR REFUSE, ET C'EST TANT MIEUX : `envoi.ts` rend
     * `CONVERSATION_CHIFFREE` dès qu'un texte en clair vise une conversation
     * marquée `e2eeActif`. Mais la branche WebSocket juste en dessous n'attend
     * AUCUNE réponse : la bulle optimiste s'affichait avec sa coche, le serveur
     * jetait le message, et il disparaissait au rechargement suivant.
     *
     * 🔴 ET LE TEXTE EN CLAIR PARTAIT QUAND MÊME SUR LE FIL. Le serveur ne
     * l'écrit pas en base, mais il le reçoit — dans une conversation dont
     * l'écran affiche « chiffré de bout en bout ». C'est la raison la plus
     * forte de brancher ceci ici, avant la branche temps réel.
     *
     * ⚠️ ON NE RETOMBE JAMAIS EN CLAIR SI LE CHIFFREMENT ÉCHOUE : on le dit.
     * Un repli silencieux est exactement ce qu'un attaquant cherche à
     * provoquer.
     */
    /*
     * 🔴 ÉTAT INCONNU → ON DEMANDE AVANT D'ENVOYER. Un fil dont ni le serveur
     * ni la mémoire n'ont encore rien dit partait en clair par défaut ; le
     * serveur le refusait s'il était chiffré… après l'avoir reçu.
     */
    final pileAvant = context.e2ee;
    if (pileAvant != null && !_filChiffre && !pileAvant.fil.etatConnu(widget.convId)) {
      await _lireEtatChiffrement();
      if (!mounted) return;
    }
    final pile = context.e2ee;
    final pair = widget.otherUserId;
    if (_filChiffre && pile != null && _cheminChiffre) {
      /*
       * 🔴 LE CHAMP SE LIBÈRE TOUT DE SUITE, L’ENVOI SE FAIT EN FOND.
       *
       * 🐛 « QUAND ON CLIQUE SUR ENVOYER, ÇA PREND DU TEMPS ET ÇA BLOQUE LE
       * CHAMP » (user, 28/09/2026). Le texte ne s’effaçait qu’APRÈS l’envoi
       * chiffré complet — liste des appareils, ligne du fil, enveloppes : quatre
       * à cinq allers-retours, soit deux secondes à 300 ms de latence — et
       * `_sending` refusait tout autre envoi pendant ce temps.
       *
       * ⚠️ LA BULLE APPARAÎT « EN ATTENTE » (horloge) sous un identifiant
       * provisoire, puis prend l’identifiant du serveur à la réussite, ou
       * passe « échec » avec « Réessayer ». Le texte n’est jamais perdu.
       */
      final tempId = "tmp-${DateTime.now().microsecondsSinceEpoch}";
      final quand = DateTime.now();
      _inputCtrl.clear();
      _mentionsEnCours.clear();
      setState(() {
        _messages = [
          ..._messages,
          Message(
            id: tempId,
            chiffre: true,
            convId: widget.convId,
            senderId: _myId ?? "",
            content: text,
            type: "TEXT",
            status: "PENDING",
            /*
             * 🐛 C'ÉTAIT `null`, « la citation voyagerait en clair » (user,
             * 06/10/2026 : « le reply ne marche pas »). Faux : seul
             * l'IDENTIFIANT du message cité part — au serveur, et dans la
             * charge chiffrée. Le texte cité est relu sur chaque appareil.
             */
            replyToId: replyId,
            replyTo: _apercuReponse(_replyTo),
            media: const [],
            createdAt: quand,
          ),
        ];
        _rebuildCombined();
        _replyTo = null;
      });
      _scrollToBottom();
      _envoyerChiffreEnFond(pile, pair, text, tempId, quand, replyToId: replyId);
      return;
    }

    if (rt.connected) {
      final tempId = "tmp-${DateTime.now().microsecondsSinceEpoch}";
      final replyMsg = _replyTo;
      final replySnapshot = replyMsg != null
          ? ReplyPreview(
              id: replyMsg.id,
              senderId: replyMsg.senderId,
              type: replyMsg.type,
              content: replyMsg.isDeleted ? null : replyMsg.content,
              isDeleted: replyMsg.isDeleted)
          : null;
      final optimistic = Message(
          id: tempId,
          convId: widget.convId,
          senderId: _myId ?? "",
          content: text,
          type: "TEXT",
          status: "SENT",
          replyToId: replyId,
          replyTo: replySnapshot,
          media: const [],
          createdAt: DateTime.now());
      setState(() {
        _messages = [..._messages, optimistic];
        _rebuildCombined();
        _replyTo = null;
      });
      _inputCtrl.clear();
      rt.sendMessage(widget.convId, text, tempId,
          replyToId: replyId, mentions: mentions);
      _mentionsEnCours.clear();
      _scrollToBottom();
      return;
    }
    /*
     * ⚠️ TEMPS RÉEL COUPÉ : REPLI REST — ET LUI AUSSI LIBÈRE LE CHAMP TOUT DE
     * SUITE. Il attendait la réponse du serveur avant d’effacer le texte, avec
     * `_sending` qui refusait tout autre envoi : le même blocage que le chemin
     * chiffré. La bulle part « en attente » ; la réponse la remplace.
     *
     * ⚠️ PANNE RÉSEAU → BOÎTE D’ENVOI, comme avant : la bulle garde son
     * horloge et l’`Outbox` la renverra. Refus du serveur → bulle en échec.
     */
    final tempId = "out-${DateTime.now().microsecondsSinceEpoch}";
    final optimistic = Message(
        id: tempId,
        convId: widget.convId,
        senderId: _myId ?? "",
        content: text,
        type: "TEXT",
        status: "PENDING",
        replyToId: replyId,
        replyTo: null,
        media: const [],
        createdAt: DateTime.now());
    _inputCtrl.clear();
    _mentionsEnCours.clear();
    setState(() {
      _messages = [..._messages, optimistic];
      _rebuildCombined();
      _replyTo = null;
    });
    _scrollToBottom();
    final repo = context.read<ChatRepository>();
    final outbox = context.read<Outbox>();
    try {
      final msg = await repo.sendText(widget.convId, text,
          replyToId: replyId, mentions: mentions);
      _cacheMsg(msg);
      if (!mounted) return;
      setState(() {
        final i = _messages.indexWhere((m) => m.id == tempId);
        if (i >= 0) {
          _messages[i] = msg.avecStatut(_statutAuRemplacement(_messages[i], msg));
        } else if (!_messages.any((m) => m.id == msg.id)) {
          _messages = [..._messages, msg];
        }
        _rebuildCombined();
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == "COMPTE_OFFICIEL") {
        _surRefusOfficiel(tempId: tempId);
        return;
      }
      _marquerStatut(tempId, "FAILED");
      _showError(e.message);
    } catch (_) {
      _cacheMsg(optimistic);
      await outbox.enqueue(
          tempId: tempId,
          convId: widget.convId,
          content: text,
          replyToId: replyId);
    }
  }

  /* ══════════════ L'ENVOI CHIFFRÉ, EN FOND ══════════════ */

  /// Ce fil a-t-il un chemin chiffré ? Un tête-à-tête a un correspondant ; un
  /// GROUPE n'en a pas — `pair` y vaut `null`, et `E2eeFil` prend alors le
  /// chemin du groupe (lot 3, chapitre 34).
  bool get _cheminChiffre => widget.isGroup || widget.otherUserId != null;

  /// La file des envois chiffrés de cet écran : un à la fois, dans l'ordre.
  ///
  /// ⚠️ SANS ELLE, deux messages tapés vite partiraient en parallèle, et le
  /// second pourrait créer sa ligne sur le serveur AVANT le premier — le fil
  /// les afficherait dans le désordre chez le correspondant.
  Future<void> _fileEnvoisChiffres = Future<void>.value();

  /// [type] : `TEXT`, ou `CONTACT` / `LOCATION` quand [texte] est une fiche
  /// JSON (06/10/2026).
  void _envoyerChiffreEnFond(
    PileE2ee pile,
    String? pair,
    String texte,
    String tempId,
    DateTime quand, {
    String type = "TEXT",
    String? replyToId,
    int tentativeCle = 0,
  }) {
    _fileEnvoisChiffres = _fileEnvoisChiffres
        .then((_) => _envoyerChiffreMaintenant(pile, pair, texte, tempId, quand,
            type: type, replyToId: replyToId, tentativeCle: tentativeCle))
        .catchError((_) {});
  }

  /*
   * 🔁 UN MESSAGE DE GROUPE N'ÉCHOUE PLUS FAUTE DE CLÉ (11/11/2026, lot 1 du
   * chiffrement des groupes v2). Clé du groupe pas encore là, ou qui vient de
   * changer (`VERSION_PERIMEE`) : la bulle reste « en attente » et l'envoi est
   * retenté seul, de plus en plus espacé — la clé arrive le plus souvent en
   * quelques secondes (boîte, copie personnelle, autre appareil). Au bout de
   * ces délais (12 minutes et demie en tout), « Réessayer » prend le relais.
   *
   * Les relances continuent si l'on quitte l'écran : le message part quand
   * même, et se retrouve dans le fil à la prochaine ouverture.
   */
  static const _delaisCleGroupe = [
    Duration(seconds: 3),
    Duration(seconds: 5),
    Duration(seconds: 10),
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 30),
    Duration(seconds: 60),
    Duration(seconds: 60),
    Duration(seconds: 120),
    Duration(seconds: 120),
    Duration(seconds: 300),
  ];

  Future<void> _envoyerChiffreMaintenant(
    PileE2ee pile,
    String? pair,
    String texte,
    String tempId,
    DateTime quand, {
    String type = "TEXT",
    String? replyToId,
    int tentativeCle = 0,
  }) async {
    try {
      final id = await pile.fil.envoyer(
          convId: widget.convId,
          pairId: pair,
          texte: texte,
          type: type,
          replyToId: replyToId);
      final envoye = Message(
        id: id,
        chiffre: true,
        convId: widget.convId,
        senderId: _myId ?? "",
        content: texte,
        type: type,
        status: "SENT",
        replyToId: replyToId,
        media: const [],
        createdAt: quand,
      );
      /*
       * ⚠️ LE CLAIR VA DANS LE CACHE LOCAL, comme sur le web — décision du
       * 21/09. Sans lui, NOTRE PROPRE message redeviendrait vide au
       * rechargement : aucune enveloppe ne nous est adressée, et le serveur ne
       * garde que la ligne sans texte.
       *
       * 🐛 `_cacheMsg` N'ÉCRIT RIEN SUR LE DISQUE : son nom trompe, il ne
       * remplit que la table des aperçus de réponse. D'où `MessageCache.upsert`
       * en plus.
       *
       * ⚠️ AVANT le test `mounted` : si l'utilisateur a quitté l'écran pendant
       * l'envoi, le message est parti — il doit être rangé quand même.
       */
      _cacheMsg(envoye);
      unawaited(MessageCache.upsert(envoye, widget.convId));
      /*
       * 🔴 ET DANS L'ARCHIVE, SANS QUOI IL NE SURVIT PAS À CET APPAREIL. Le
       * mobile archivait ce qu'il REÇOIT et jamais ce qu'il ENVOIE. Sans
       * attendre : échouer l'archive ne doit pas faire paraître le message
       * échoué.
       *
       * ⚠️ `quand` EN MILLISECONDES, comme le web et la relève : deux formats
       * pour le même champ empileraient la moitié des messages à la date du
       * jour à la restauration.
       */
      unawaited(pile.sauvegarde.deposer([
        {
          'id': id,
          'convId': widget.convId,
          'expediteurId': _myId ?? '',
          'texte': texte,
          'quand': quand.millisecondsSinceEpoch,
          if (replyToId != null) 'reponseA': replyToId,
          if (type != "TEXT") 'genre': type,
        },
      ]));
      if (!mounted) return;
      setState(() {
        final i = _messages.indexWhere((m) => m.id == tempId);
        if (i >= 0) {
          /*
           * 🔴 LA RÉPONSE NE DOIT PAS EFFACER UN « LU » DÉJÀ REÇU.
           *
           * 🐛 Le serveur prévient le destinataire AVANT d'attendre Google
           * pour la notification push, et ne nous répond qu'APRÈS. Un
           * destinataire qui a la conversation ouverte a le temps de lire :
           * la bulle passait « lu », puis cette ligne la remettait « envoyé »
           * — pour toujours. Voir `statutFusionne`.
           */
          _messages[i] =
              envoye.avecStatut(_statutAuRemplacement(_messages[i], envoye));
        } else if (!_messages.any((m) => m.id == id)) {
          _messages = [..._messages, envoye];
        }
        _rebuildCombined();
      });
    } catch (e) {
      // Clé du groupe absente ou changée : on attend, sans échec (voir
      // `_delaisCleGroupe`). Toujours chiffré : on ne retombe jamais en clair.
      if (e is CleGroupeAbsente && tentativeCle < _delaisCleGroupe.length) {
        if (tentativeCle == 0 && mounted) {
          showAppSnackBar(tr(context, 'e2ee_groupe_envoi_attente'));
        }
        Future<void>.delayed(_delaisCleGroupe[tentativeCle], () {
          _envoyerChiffreEnFond(pile, pair, texte, tempId, quand,
              type: type, replyToId: replyToId, tentativeCle: tentativeCle + 1);
        });
        return;
      }
      /*
       * ⚠️ ON NE RETOMBE JAMAIS EN CLAIR SI LE CHIFFREMENT ÉCHOUE : on le dit,
       * et la bulle reste là, marquée en échec, avec son texte — « Réessayer »
       * dans son menu. Un repli silencieux est exactement ce qu'un attaquant
       * chercherait à provoquer.
       */
      if (!mounted) return;
      _marquerStatut(tempId, "FAILED");
      _showError(messageDErreur(context, e));
    }
  }

  /// Les états reçus pour un message que l'écran ne connaît pas encore sous
  /// son vrai identifiant. Voir le traitement de `message_status`.
  final Map<String, String> _statutsEnAvance = {};

  /// L'état d'une bulle provisoire remplacée par [recu], la version du
  /// serveur : le plus avancé entre l'affiché, le reçu, et ce qui est arrivé
  /// en avance pour ce message. Voir `statutFusionne`.
  String _statutAuRemplacement(Message provisoire, Message recu) {
    final enAvance = _statutsEnAvance.remove(recu.id);
    final s = statutFusionne(affiche: provisoire.status, recu: recu.status);
    return enAvance == null ? s : statutFusionne(affiche: s, recu: enAvance);
  }

  /// Change le statut d'une bulle, sans rien d'autre.
  void _marquerStatut(String id, String statut) {
    setState(() {
      _messages = [
        for (final m in _messages)
          if (m.id != id)
            m
          else
            Message(
              id: m.id,
              chiffre: m.chiffre,
              vueUnique: m.vueUnique,
              vueUniqueOuverte: m.vueUniqueOuverte,
              vueUniqueEffacee: m.vueUniqueEffacee,
              mediaChiffre: m.mediaChiffre,
              convId: m.convId,
              senderId: m.senderId,
              content: m.content,
              type: m.type,
              status: statut,
              replyToId: m.replyToId,
              replyTo: m.replyTo,
              media: m.media,
              createdAt: m.createdAt,
            ),
      ];
      _rebuildCombined();
    });
  }

  /// « Réessayer » sur une bulle chiffrée en échec : même texte, même bulle.
  ///
  /// ⚠️ FIL CHIFFRÉ SEULEMENT. En fil ordinaire, une panne réseau passe par
  /// la boîte d’envoi, qui réessaie seule ; il ne reste en échec que ce que le
  /// serveur a REFUSÉ, et le renvoyer échouerait pareil. Remettre le texte dans
  /// le champ écraserait, en plus, ce que l’utilisateur est en train de taper.
  bool _peutReessayer(Message m) =>
      m.status == "FAILED" && _filChiffre && (m.content ?? '').isNotEmpty;

  void _reessayerTexteChiffre(Message m) {
    final pile = context.e2ee;
    final pair = widget.otherUserId;
    final texte = m.content;
    if (!_peutReessayer(m) || pile == null || !_cheminChiffre || texte == null) return;
    _marquerStatut(m.id, "PENDING");
    _envoyerChiffreEnFond(pile, pair, texte, m.id, m.createdAt,
        type: m.type, replyToId: m.replyToId);
  }

  void _setReplyTo(Message m) {
    setState(() => _replyTo = m);
    _inputFocus.requestFocus();
  }

  // ── Édition d'un message ──
  Message _withEdited(Message m, String content, DateTime editedAt) => Message(
      id: m.id,
      chiffre: m.chiffre,
      vueUnique: m.vueUnique,
      vueUniqueOuverte: m.vueUniqueOuverte,
      vueUniqueEffacee: m.vueUniqueEffacee,
      mediaChiffre: m.mediaChiffre,
      convId: m.convId,
      senderId: m.senderId,
      content: content,
      type: m.type,
      status: m.status,
      replyToId: m.replyToId,
      replyTo: m.replyTo,
      statutCite: m.statutCite,
      deletedAt: m.deletedAt,
      editedAt: editedAt,
      media: m.media,
      createdAt: m.createdAt,
      reactions: m.reactions,
      starred: m.starred,
      expiresAt: m.expiresAt);

  void _startEdit(Message m) {
    setState(() {
      _editing = m;
      _replyTo = null;
    });
    _inputCtrl.text = m.content ?? '';
    _inputCtrl.selection = TextSelection.fromPosition(
        TextPosition(offset: _inputCtrl.text.length));
    // Ouvre le clavier sur le champ (sinon « rien ne se passe » à l'écran).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _inputFocus.requestFocus();
    });
  }

  void _cancelEdit() {
    setState(() => _editing = null);
    _inputCtrl.clear();
  }

  void _submitEdit(String text) {
    final m = _editing;
    if (m == null) return;
    // Le délai a pu passer pendant la saisie : on ne l'apprend pas du serveur.
    if (!peutEncoreModifier(m.createdAt)) {
      _cancelEdit();
      _showError(tr(context, 'msg_modif_trop_tard'));
      return;
    }
    final pile = context.e2ee;
    final pair = widget.otherUserId;
    if (_filChiffre && m.chiffre && pile != null && _cheminChiffre) {
      setState(() {
        final idx = _messages.indexWhere((x) => x.id == m.id);
        if (idx >= 0) {
          _messages[idx] = _withEdited(_messages[idx], text, DateTime.now());
          _rebuildCombined();
        }
        _editing = null;
      });
      _inputCtrl.clear();
      unawaited(_modifierChiffre(pile, pair, m, text));
      return;
    }
    final rt = context.read<RealtimeClient>();
    if (rt.connected) {
      _modifsEnAttente[m.id] = m;
      rt.editMessage(m.id, text);
    } else {
      context
          .read<ChatRepository>()
          .editMessage(widget.convId, m.id, text)
          .catchError((_) {});
    }
    setState(() {
      final idx = _messages.indexWhere((x) => x.id == m.id);
      if (idx >= 0) {
        _messages[idx] = _withEdited(_messages[idx], text, DateTime.now());
        // Même raison qu'à la réception de `message_edited` : la liste rendue
        // est `_combined`. Sans ce report, l'auteur de la modification était le
        // SEUL à ne jamais la voir — son écran gardait l'ancien texte jusqu'à
        // ce qu'il rouvre la conversation.
        _rebuildCombined();
      }
      _editing = null;
    });
    _inputCtrl.clear();
  }

  /// Fait partir la modification d'un message CHIFFRÉ (voir
  /// `E2eeFil.modifier`), puis la range : cache local et archive, sans quoi
  /// l'ancien texte reviendrait au rechargement. En cas d'échec, l'ancien
  /// texte revient à l'écran et on le dit.
  Future<void> _modifierChiffre(
      PileE2ee pile, String? pair, Message avant, String texte) async {
    try {
      final le = await pile.fil.modifier(
        convId: widget.convId,
        pairId: pair,
        messageId: avant.id,
        texte: texte,
      );
      final apres = _withEdited(avant, texte, le ?? DateTime.now());
      _cacheMsg(apres);
      unawaited(MessageCache.upsert(apres, widget.convId));
      unawaited(pile.sauvegarde.deposer([
        {
          'id': avant.id,
          'convId': widget.convId,
          'expediteurId': avant.senderId,
          'texte': texte,
          'quand': avant.createdAt.millisecondsSinceEpoch,
          if (avant.replyToId != null) 'reponseA': avant.replyToId,
        },
      ]));
      if (!mounted) return;
      setState(() {
        final idx = _messages.indexWhere((x) => x.id == avant.id);
        if (idx >= 0) _messages[idx] = _withEdited(_messages[idx], texte, apres.editedAt!);
        _rebuildCombined();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        final idx = _messages.indexWhere((x) => x.id == avant.id);
        if (idx >= 0) _messages[idx] = avant;
        _rebuildCombined();
      });
      _showError(e is ApiException ? e.message : tr(context, 'send_failed'));
    }
  }

  // ══════════════════════════════════════════════
  // HELPERS
  // ══════════════════════════════════════════════
  Widget _statusTicks(String status, Color baseColor) {
    if (status == "PENDING")
      return Icon(Icons.access_time, size: 13, color: baseColor);
    // Envoi refusé ou chiffrement impossible : « Réessayer » dans le menu.
    if (status == "FAILED")
      return const Icon(Icons.error_outline, size: 15, color: Colors.redAccent);
    if (status == "READ")
      return const Icon(Icons.done_all, size: 15, color: AlanyaColors.tickRead);
    if (status == "DELIVERED")
      return Icon(Icons.done_all, size: 15, color: baseColor);
    return Icon(Icons.done, size: 15, color: baseColor);
  }

  int _statusRank(String s) {
    switch (s) {
      case "READ":
        return 2;
      case "DELIVERED":
        return 1;
      default:
        return 0;
    }
  }

  Widget _timestampRow(Message m, bool mine, Color color) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (m.expiresAt != null) ...[
        Icon(Icons.timer_outlined, size: 12, color: color),
        const SizedBox(width: 4),
      ],
      if (m.starred) ...[
        Icon(Icons.star, size: 12, color: color),
        const SizedBox(width: 4),
      ],
      if (m.editedAt != null) ...[
        Text(tr(context, 'edited'),
            style: TextStyle(
                fontSize: 10, fontStyle: FontStyle.italic, color: color)),
        const SizedBox(width: 4),
      ],
      Text(_time(m.createdAt), style: TextStyle(fontSize: 10, color: color)),
      /*
       * LE COMPTEUR DE LECTURES, EN GROUPE SEULEMENT.
       *
       * Deux coches ne disent rien d'utile à douze : « lu » par qui ? Le nombre
       * répond, et il ne se laisse pas bloquer par un membre qui a coupé ses
       * accusés — celui-là n'est simplement pas compté.
       *
       * ⚠️ MASQUÉ À ZÉRO : « 0 lu » sous chaque message fraîchement envoyé
       * serait un reproche permanent.
       */
      if (mine && widget.isGroup) ...[
        Builder(builder: (_) {
          final n = _nbLectures(m);
          if (n <= 0) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(tr(context, 'n_read', {'n': '$n'}),
                style: TextStyle(fontSize: 10, color: color)),
          );
        }),
      ],
      if (mine) ...[const SizedBox(width: 4), _statusTicks(m.status, color)],
    ]);
  }

  Message? _findMessage(String? id) {
    if (id == null) return null;
    try {
      return _messages.firstWhere((m) => m.id == id);
    } catch (_) {
      return null;
    }
  }

  void _cacheMsg(Message m) {
    _replySnapshots[m.id] = ReplyPreview(
        id: m.id,
        senderId: m.senderId,
        type: m.type,
        content: m.isDeleted ? null : m.content,
        isDeleted: m.isDeleted);
  }

  ReplyPreview? _resolveReply(Message m) {
    /*
     * 🔴 L'APERÇU DU SERVEUR D'UN MESSAGE CHIFFRÉ EST VIDE (06/10/2026) : il
     * n'a pas son texte. On ne le garde que s'il dit quelque chose ; sinon,
     * le texte cité est relu ici, parmi les messages déjà déchiffrés.
     */
    final serveur = m.replyTo;
    if (serveur != null && ((serveur.content ?? '').isNotEmpty || serveur.isDeleted)) {
      return serveur;
    }
    final id = m.replyToId ?? serveur?.id;
    if (id == null) return serveur;
    final cached = _replySnapshots[id];
    if (cached != null && (cached.content ?? '').isNotEmpty) return cached;
    final live = _findMessage(id);
    if (live != null) {
      _cacheMsg(live);
      return _replySnapshots[live.id];
    }
    return cached ?? serveur;
  }

  /// Fait défiler jusqu'au message [id], en chargeant l'historique s'il le
  /// faut, puis le surligne.
  ///
  /// 🐛 « LE SCROLL, LA RECHERCHE D'UN MESSAGE DÉRANGENT » (user, 18/10/2026).
  /// La position était estimée AU PRORATA (rang ÷ nombre d'éléments) : avec des
  /// bulles de hauteurs très différentes — photos, appels, longs textes — on
  /// tombait souvent loin de la cible, sa bulle n'était jamais construite, et
  /// le repli ANIMAIT vers la même estimation fausse. Rien n'était surligné.
  ///
  /// Désormais, sur le modèle de Talky (branche `coffrefort`, 18/10/2026) :
  /// 1. l'estimation ADDITIONNE la hauteur probable de chaque élément entre le
  ///    bas et la cible (`_hauteurEstimee`) ;
  /// 2. puis, image après image, on regarde quelles bulles sont construites et
  ///    l'on avance VERS la cible — le pas se réduit de moitié à chaque
  ///    dépassement, ce qui converge quelle que soit l'erreur de départ ;
  /// 3. dès que la bulle existe, `ensureVisible` la centre et on la surligne.
  ///
  /// ⚠️ UN SEUL SAUT À LA FOIS (`_sautEnCours`) : deux appuis rapides sur les
  /// flèches de la recherche lançaient deux défilements qui se contrariaient.
  /// Pendant le saut, l'arrivée d'un message ne ramène pas en bas.
  Future<void> _scrollToMessage(String id) async {
    if (_sautEnCours) return;
    _sautEnCours = true;
    try {
      await _sauterVers(id);
    } finally {
      _sautEnCours = false;
      _syncEnBas();
    }
  }

  Future<void> _sauterVers(String id) async {
    int foundIdx = _messages.indexWhere((m) => m.id == id);
    if (foundIdx < 0) {
      int attempts = 0;
      while (attempts < 10) {
        attempts++;
        try {
          final cursor = _messages.isNotEmpty ? _messages.first.id : null;
          if (cursor == null) break;
          final repoSaut = context.read<ChatRepository>();
          final older = await _ouvrirGroupe(
              await repoSaut.getMessages(widget.convId, cursor: cursor));
          if (older.isEmpty) break;
          final newMsgs = older.reversed.toList();
          if (!mounted) return;
          setState(() {
            _messages = [...newMsgs, ..._messages];
            _rebuildCombined();
          });
          for (final m in newMsgs) {
            _cacheMsg(m);
          }
          foundIdx = _messages.indexWhere((m) => m.id == id);
          if (foundIdx >= 0) break;
        } catch (_) {
          break;
        }
      }
    }
    if (!mounted) return;
    if (foundIdx < 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr(context, 'message_not_found')),
          duration: const Duration(seconds: 2)));
      return;
    }

    // L'indice CHRONOLOGIQUE de l'élément affiché qui porte la cible — le
    // message lui-même, ou la grille de médias qui l'a absorbé.
    final cible = _indiceAffiche(id);
    if (cible < 0) return;

    await WidgetsBinding.instance.endOfFrame;
    if (await _reveler(id)) return;
    if (!mounted || !_scrollCtrl.hasClients) return;

    var position = _decalageEstime(cible)
        .clamp(0.0, _scrollCtrl.position.maxScrollExtent)
        .toDouble();
    _scrollCtrl.jumpTo(position);

    var pas = _scrollCtrl.position.viewportDimension * 0.9;
    int? sensPrecedent;
    for (var essai = 0; essai < 40; essai++) {
      await WidgetsBinding.instance.endOfFrame;
      if (await _reveler(id)) return;
      if (!mounted || !_scrollCtrl.hasClients) return;
      final construits = _indicesConstruits();
      if (construits == null) break;
      // La cible est-elle plus ANCIENNE que ce qui est à l'écran ? Alors elle
      // est vers le haut, c'est-à-dire vers `maxScrollExtent` (liste inversée).
      final int sens;
      if (cible < construits.$1) {
        sens = 1;
      } else if (cible > construits.$2) {
        sens = -1;
      } else {
        break; // Dans la plage construite, sans clé : rien de mieux à faire.
      }
      if (sensPrecedent != null && sens != sensPrecedent) pas /= 2;
      sensPrecedent = sens;
      final max = _scrollCtrl.position.maxScrollExtent;
      final suivante = (position + sens * pas).clamp(0.0, max).toDouble();
      if (suivante == position) break; // Au bord : plus rien à gagner.
      position = suivante;
      _scrollCtrl.jumpTo(position);
    }
    if (mounted) _highlightMessage(id);
  }

  /// Centre la bulle de [id] si elle est construite, et la surligne.
  Future<bool> _reveler(String id) async {
    if (!mounted) return false;
    final ctx = _messageKeys[id]?.currentContext ?? _cleDeGrille(id)?.currentContext;
    if (ctx == null) return false;
    _highlightMessage(id);
    // ⚠️ `alignment` se compte depuis le bord de TÊTE du défilement, qui est
    // le BAS : 0.5 centre, indifféremment au sens de lecture.
    await Scrollable.ensureVisible(ctx,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
        alignment: 0.5);
    return true;
  }

  /// La clé de la grille de médias qui contient [id], s'il y en a une : toutes
  /// les bulles d'une grille partagent celle de son premier message.
  GlobalKey? _cleDeGrille(String id) {
    for (final item in _combined) {
      if (item is GroupeMedias && item.messages.any((m) => m.id == id)) {
        return _messageKeys[item.messages.first.id];
      }
    }
    return null;
  }

  int _indiceAffiche(String id) {
    for (var i = 0; i < _combined.length; i++) {
      final item = _combined[i];
      if (item is Message && item.id == id) return i;
      if (item is GroupeMedias && item.messages.any((m) => m.id == id)) return i;
    }
    return -1;
  }

  /// Les indices chronologiques, le plus ancien et le plus récent, des bulles
  /// actuellement construites — `null` si aucune.
  (int, int)? _indicesConstruits() {
    int? bas;
    int? haut;
    for (var i = 0; i < _combined.length; i++) {
      final item = _combined[i];
      final cle = item is Message
          ? _messageKeys[item.id]
          : item is GroupeMedias
              ? _messageKeys[item.messages.first.id]
              : null;
      if (cle?.currentContext == null) continue;
      bas ??= i;
      haut = i;
    }
    return bas == null ? null : (bas, haut!);
  }

  /// Décalage estimé de l'élément chronologique [cible] depuis le bas du fil :
  /// la somme des hauteurs probables de tout ce qui est plus récent que lui.
  double _decalageEstime(int cible) {
    var total = 12.0; // la marge du fil
    for (var i = _combined.length - 1; i > cible; i--) {
      total += _hauteurEstimee(_combined[i]);
      if (_needsDateSeparatorCombined(i)) total += 40;
    }
    return total;
  }

  double _hauteurEstimee(Object item) {
    if (item is CallRecord) return 64;
    if (item is GroupeMedias) return 250;
    if (item is! Message) return 56;
    var h = 46.0;
    if (item.replyToId != null) h += 44;
    if (widget.isGroup && item.senderId != _myId) h += 18;
    switch (item.type) {
      case 'IMAGE':
      case 'VIDEO':
        return h + 210;
      case 'LOCATION':
        return h + 150;
      case 'AUDIO':
        return h + 12;
      case 'FILE':
      case 'CONTACT':
        return h + 30;
      default:
        final lignes = ((item.content?.length ?? 0) / 34).ceil().clamp(1, 14);
        return h + lignes * 19;
    }
  }

  void _highlightMessage(String id) {
    setState(() => _highlightedMessageId = id);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted && _highlightedMessageId == id)
        setState(() => _highlightedMessageId = null);
    });
  }

  /// Texte de la citation d'une réponse.
  ///
  /// Les marqueurs de mise en forme sont retirés : la citation tient sur une
  /// ligne et n'applique pas les styles, or y laisser `*coucou*` afficherait la
  /// mécanique au lieu du message. WhatsApp procède de même.
  String _replyPreviewText(Message? original, ReplyPreview? snapshot) {
    if (snapshot?.isDeleted == true) return tr(context, 'message_deleted');
    /*
     * 🐛 « LE REPLY DES FICHIERS AFFICHE chiffre.bin » (user, 07/10/2026). Un
     * média chiffré n'a, pour le serveur, qu'un nom neutre ; son VRAI nom est
     * dans le descripteur, sur l'appareil. Quand on a le message cité, on le
     * lit donc lui, avant l'aperçu du serveur — comme WhatsApp : « 📄 nom.pdf »,
     * « 📷 Photo ».
     */
    if (original != null && !original.isDeleted && original.mediaChiffre != null) {
      return apercuMessage(
        original.type,
        original.content,
        nomFichier: _nomFichierCite(original),
        nettoyerTexte: sansMarqueursWhatsApp,
      );
    }
    if (snapshot != null) {
      if (snapshot.isDeleted) return tr(context, 'message_deleted');
      // ⚠️ Le libellé AVANT le contenu : un CONTACT ou une LOCATION porte du
      // JSON dans `content`, et cette citation tient sur une ligne. C'est
      // `apercuMessage` qui en décide, pour les QUATRE endroits qui affichent
      // un aperçu — ils en avaient chacun leur version, et elles divergeaient.
      return apercuMessage(snapshot.type, snapshot.content,
          nettoyerTexte: sansMarqueursWhatsApp);
    }
    if (original == null) return '...';
    if (original.isDeleted) return tr(context, 'message_deleted');
    return apercuMessage(
      original.type,
      original.content,
      // Le nom du fichier vient du média, que la charge utile ne porte pas.
      nomFichier: _nomFichierCite(original),
      nettoyerTexte: sansMarqueursWhatsApp,
    );
  }

  /// Le nom du fichier d'un message cité : le VRAI nom d'un média chiffré
  /// (descripteur), jamais le « chiffre.bin » que le serveur connaît.
  String? _nomFichierCite(Message m) {
    final d = m.mediaChiffre;
    if (d != null) return d.nom;
    if (m.media.isEmpty || m.media.first.chiffre) return null;
    return m.media.first.filename;
  }

  /// La vignette d'un média CHIFFRÉ cité, tirée de son aperçu (descripteur) :
  /// photo, première image d'une vidéo, première page d'un PDF. `null` s'il
  /// n'en a pas, ou pour une vue unique — la citer n'en montre rien.
  Widget? _vignetteChiffreeCitee(Message? m) {
    final a = m?.mediaChiffre?.apercu;
    if (m == null || a == null || m.isDeleted || m.vueUnique) return null;
    try {
      return ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.memory(base64Decode(a),
            width: 38, height: 38, fit: BoxFit.cover, gaplessPlayback: true),
      );
    } catch (_) {
      return null;
    }
  }

  /// Une citation texte, avec la vignette du média chiffré cité à droite.
  Widget _avecVignette(Widget citation, Widget? vignette) => vignette == null
      ? citation
      : Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(child: citation),
          const SizedBox(width: 6),
          vignette,
        ]);

  String _replySenderName(Message? original, ReplyPreview? snapshot) {
    final senderId = snapshot?.senderId ?? original?.senderId;
    if (senderId == null) return tr(context, 'reply_to');
    if (senderId == _myId) return tr(context, 'you');
    return widget.memberNames[senderId] ?? tr(context, 'reply_to');
  }

  // ══════════════════════════════════════════════
  // REPLY PREVIEW HEADER (WhatsApp style)
  // ══════════════════════════════════════════════
  /// La citation au-dessus d'un sticker, dans une petite bulle de la couleur
  /// de l'expéditeur : la même allure qu'au-dessus d'un texte.
  Widget _bulleCitationSticker(bool mine, Widget citation) => Container(
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
        constraints: const BoxConstraints(maxWidth: 260),
        decoration: BoxDecoration(
          color: mine ? _sentBubbleColor : _recvBubbleColor,
          borderRadius: BorderRadius.circular(12),
          border: mine ? null : Border.all(color: _hairline),
        ),
        child: citation,
      );

  Widget _replyPreviewHeader(Message m, bool mine) {
    final snapshot = _resolveReply(m);
    final original = _findMessage(m.replyToId);
    if (snapshot == null && original == null) return const SizedBox.shrink();
    final senderName = _replySenderName(original, snapshot);
    final hasMedia =
        original != null &&
        original.media.isNotEmpty &&
        !original.isDeleted &&
        // Citer une vue unique n'en montre pas la vignette.
        !original.vueUnique &&
        // Ni un fichier chiffré, illisible sans déchiffrement.
        !original.media.first.chiffre;
    return GestureDetector(
      onTap: original != null ? () => _scrollToMessage(m.replyToId!) : null,
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        child: hasMedia
            ? ReplyMediaPreview(
                replyToContent: original.content,
                replyToMediaUrl:
                    '$_baseUrl${original.media.first.url}?token=$_token',
                replyToMimeType: original.media.first.mimeType,
                replyToFileName: original.media.first.filename,
                replyToSenderName: senderName,
                isMe: mine,
              )
            : _replyPreviewTextOnly(m, mine, snapshot, original, senderName),
      ),
    );
  }

  /// La barre de réponse au-dessus du champ de saisie.
  ///
  /// 🔴 **MÊME VISUEL QUE LA RÉPONSE UNE FOIS ENVOYÉE** (demande du user,
  /// 18/08/2026). Elle avait sa propre mise en page et surtout sa propre règle
  /// d'aperçu, qui lisait `content` EN PREMIER : un contact ou une position y
  /// apparaissait donc en JSON brut, et un fichier sans légende en ligne vide.
  ///
  /// Elle réemprunte désormais les deux rendus de la citation d'une bulle :
  /// [ReplyMediaPreview] quand le message cité porte un média — c'est lui qui
  /// donne la vignette du document ou de la photo — et le rendu texte sinon.
  /// Le choix entre les deux se fait sur le MÊME critère qu'en bulle
  /// (`media.isNotEmpty && !isDeleted`), sans quoi les deux se répondraient
  /// différemment pour un même message.
  ///
  /// ⚠️ `isMe: false` en dur, et ce n'est pas un oubli : le paramètre sert à
  /// accorder la citation à la couleur de SA BULLE. Ici il n'y a pas de bulle,
  /// la barre est posée sur le fond du composer — la variante « reçu » est
  /// celle qui s'y lit, quel que soit l'auteur du message cité.
  Widget _barreReponse() {
    final original = _replyTo!;
    final auteur = original.senderId == _myId
        ? tr(context, 'you')
        : (widget.memberNames[original.senderId] ?? tr(context, 'reply_to'));
    final avecMedia =
        original.media.isNotEmpty &&
        !original.isDeleted &&
        !original.vueUnique &&
        !original.media.first.chiffre;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: _composerBg,
      child: Row(children: [
        Expanded(
          child: avecMedia
              ? ReplyMediaPreview(
                  replyToContent: original.content,
                  replyToMediaUrl:
                      '$_baseUrl${original.media.first.url}?token=$_token',
                  replyToMimeType: original.media.first.mimeType,
                  replyToFileName: original.media.first.filename,
                  replyToSenderName: auteur,
                  isMe: false,
                )
              : _avecVignette(
                  _citationTexte(
                    auteur,
                    _replyPreviewText(original, null),
                    false,
                    largeurMax: double.infinity,
                  ),
                  _vignetteChiffreeCitee(original),
                ),
        ),
        const SizedBox(width: 8),
        GestureDetector(
            onTap: () => setState(() => _replyTo = null),
            child: Icon(Icons.close, size: 20, color: _muted)),
      ]),
    );
  }

  /// L'aperçu du STATUT auquel ce message répond.
  ///
  /// 🔴 IL RÉEMPRUNTE `_citationTexte`, le rendu de la citation d'un message.
  /// Répondre à un statut et répondre à un message sont le même geste pour qui
  /// lit la conversation : deux visuels différents auraient fait croire à deux
  /// choses différentes.
  ///
  /// Ce qui le distingue tient en deux détails : l'auteur est remplacé par
  /// « Statut », et une vignette du média accompagne l'aperçu quand il y en a
  /// un — c'est elle qui dit DE QUEL statut on parle quand la personne en a
  /// publié plusieurs dans la journée.
  ///
  /// ⚠️ AUCUN LIEN VERS LE STATUT : il a pu expirer depuis, et le texte affiché
  /// est l'instantané recopié à l'envoi, pas le statut vivant.
  ///
  /// 🔴 CLIQUABLE DEPUIS LE 01/11/2026 (repris d'Alanya) : un toucher rouvre le
  /// statut s'il est encore en ligne, et le dit sinon.
  Widget _citationStatut(StatutCite s, bool mine) {
    final citation = _citationTexte("Statut", s.apercu, mine);
    Widget cliquable(Widget enfant) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () async {
            final expire = tr(context, 'status_expired');
            final ouvert = await ouvrirStatutCite(context,
                statusId: s.statusId, authorId: s.authorId);
            if (!ouvert) showAppSnackBar(expire);
          },
          child: enfant,
        );
    if (s.mediaUrl == null) {
      return cliquable(Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: citation,
      ));
    }
    return cliquable(Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(child: citation),
        const SizedBox(width: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            width: 38,
            height: 38,
            child: s.type == "VIDEO" || s.type == "AUDIO"
                // Ni une vidéo ni un audio n'ont de vignette prête côté
                // serveur : l'icône dit au moins de quelle nature était le
                // statut.
                ? Container(
                    color: Colors.black26,
                    child: Icon(
                        s.type == "AUDIO" ? Icons.audiotrack : Icons.videocam,
                        size: 18,
                        color: Colors.white70),
                  )
                : AuthNetworkImage(
                    url: '$_baseUrl${s.mediaUrl}?token=$_token',
                    token: _token,
                    width: 38,
                    height: 38,
                  ),
          ),
        ),
      ]),
    ));
  }

  Widget _replyPreviewTextOnly(Message m, bool mine, dynamic snapshot,
          Message? original, String senderName) =>
      _avecVignette(
          _citationTexte(senderName, _replyPreviewText(original, snapshot), mine),
          _vignetteChiffreeCitee(original));

  /// Le rendu TEXTE d'une citation, partagé par la bulle et par la barre du
  /// composer — c'est ce partage qui tient la promesse « même visuel ».
  ///
  /// [largeurMax] est le seul paramètre qui les sépare : en bulle la citation
  /// ne doit pas pousser la largeur du message, au-dessus du composer elle
  /// occupe toute la ligne disponible.
  Widget _citationTexte(String auteur, String apercu, bool mine,
      {double largeurMax = 220}) {
    // En Noir, la citation reçue est un bloc sombre ([_quoteBgRecv]) : texte
    // blanc, et non la couleur foncée de la bulle blanche.
    final onColor = (!mine && estNoir(context)) ? Colors.white : _bubbleTextColor(mine);
    final barColor = mine ? Colors.white70 : _accentSoft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: mine ? Colors.white.withOpacity(0.15) : _quoteBgRecv(0.5),
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: barColor, width: 3)),
      ),
      constraints: BoxConstraints(maxWidth: largeurMax),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(auteur,
            style: TextStyle(
                fontSize: 11, fontWeight: FontWeight.bold, color: barColor)),
        const SizedBox(height: 2),
        Text(apercu,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: onColor.withOpacity(0.8))),
      ]),
    );
  }

  // ══════════════════════════════════════════════
  // FILE PICKER + UPLOAD
  // ══════════════════════════════════════════════
  Future<void> _pickAndSendFile() async {
    var result = await MediaPickerSheet.show(context);
    if (result == null || !mounted) return;

    // 🐛 LES SÉLECTEURS S'OUVRENT DEPUIS ICI, ET NON DEPUIS LA FEUILLE.
    //
    // La feuille se contente d'annoncer ce qu'il faut ouvrir : elle ne peut pas
    // se fermer PUIS rendre un résultat, le second `Navigator.pop` s'appliquant
    // alors à l'écran de discussion — c'est ce qui renvoyait à la liste des
    // conversations sans rien envoyer (constaté sur device le 17/08/2026). Cet
    // écran-ci, lui, reste vivant pendant toute la sélection.
    if (result is OuvrirSelecteurContact) {
      result = await ContactShareSheet.show(context);
    } else if (result is OuvrirEcranPosition) {
      result = await LocationShareScreen.open(context);
    } else if (result is OuvrirGalerie) {
      result = await MediaGalleryPickerScreen.open(context);
    } else if (result is OuvrirCamera) {
      result = await _prendrePhoto();
    }
    if (result == null || !mounted) return;

    // Contact sélectionné → vraie fiche de contact (message de type CONTACT).
    if (result is ContactShareResult) {
      await _sendContacts(result);
      return;
    }

    // Position sélectionnée → vraie position (message de type LOCATION).
    if (result is SharedLocation) {
      await _sendLocation(result);
      return;
    }

    /*
     * Médias sélectionnés.
     *
     * ⚠️ TOUTES LES SOURCES PASSENT PAR L'ÉCRAN DE LÉGENDE, y compris le « OK »
     * du sélecteur plein écran : c'est LUI l'écran que le user a demandé —
     * les médias en grand, la barre de légende en bas, le bouton d'envoi. Le
     * « Prévisualiser » du sélecteur, lui, ne sort jamais du sélecteur et
     * n'arrive donc pas ici.
     */
    var files = result as List<MediaPickResult>;
    if (files.isEmpty) return;
    /*
     * 🔴 UNE COPIE SIGNÉE NE REPART PAS EN « SENSIBLE » (24/10/2026, user).
     * Re-signée, elle prendrait l'empreinte du compte qui la renvoie (un faux
     * compte, par exemple), et la trace du vrai fuiteur serait perdue. Elle
     * ne part donc qu'en document ordinaire, qui garde ses métadonnées.
     */
    final signees = <MediaPickResult>[];
    for (final f in files) {
      if (f.sensible &&
          await (f.surDisque
              ? DetecteurCopieSignee.estCopieSigneeFichier(f.fichierContenu!)
              : DetecteurCopieSignee.estCopieSignee(f.bytes))) {
        signees.add(f);
      }
    }
    if (signees.isNotEmpty) {
      if (!mounted) return;
      final ordinaire = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr(context, 'sens_copie_titre')),
          content: Text(tr(context, 'sens_copie_texte', {
            'nom': signees.map((f) => f.fileName).join(', '),
          })),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr(context, 'cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr(context, 'sens_copie_ordinaire')),
            ),
          ],
        ),
      );
      if (ordinaire != true || !mounted) return;
      files = [
        for (final f in files)
          signees.contains(f) ? f.copieAvec(sensible: false) : f,
      ];
    }
    /*
     * 🔴 UN DOCUMENT SENSIBLE NE PART QUE DANS UN FIL CHIFFRÉ (18/10/2026) : son
     * caractère « sensible » voyage dans l'enveloppe chiffrée, et en clair le
     * serveur pourrait le lire.
     */
    if (files.any((f) => f.sensible) && !_filChiffre) {
      showAppSnackBar(tr(context, 'sens_chiffre_requis'));
      return;
    }
    /*
     * 🔴 LES PERMISSIONS D'UN PDF SENSIBLE (24/10/2026, user) : l'expéditeur
     * les règle UNE FOIS, pour tous les PDF sensibles de l'envoi —
     * impression, mot de passe d'ouverture et propriétaire. Elles voyagent
     * dans l'enveloppe chiffrée (`ProtectionPdf`).
     */
    bool pdfSensible(MediaPickResult f) =>
        f.sensible &&
        natureSignature(f.mimeType, f.fileName) == NatureSignature.pdf;
    final nbPdfSensibles = files.where(pdfSensible).length;
    if (nbPdfSensibles > 0) {
      final choix =
          await demanderProtectionPdf(context, nombre: nbPdfSensibles);
      if (choix == null || !mounted) return;
      files = [
        for (final f in files)
          pdfSensible(f)
              ? f.copieAvec(protectionPdf: choix.protection)
              : f,
      ];
    }

    // Aperçu : balayage entre les médias, retrait de l'un d'eux, légende.
    // ⚠️ On envoie la liste RENDUE par l'aperçu, pas celle de la sélection : un
    // média retiré doit disparaître de l'envoi.
    // Les membres ne partent QUE pour un groupe : hors groupe, le `@` de la
    // legende ne propose rien, comme dans le champ de discussion.
    final apercu = await MediaCaptionScreen.open(
      context,
      files,
      membres: widget.isGroup
          ? {...widget.memberNames, ..._membresCharges}
          : const {},
      monId: _myId,
    );
    if (apercu == null || apercu.fichiers.isEmpty) return; // annulé

    await _lanceEnvoiApresApercu(apercu, apercu.legende);
  }

  /// Envoie ce que rend l'écran d'aperçu — tout de suite, ou à la fin des
  /// compressions s'il a été fermé avant ([MediaCaptionResult.preparation]).
  Future<void> _lanceEnvoiApresApercu(
      MediaCaptionResult apercu, String? legende) async {
    final preparation = apercu.preparation;
    if (preparation == null) {
      await _lanceEnvoiMedias(
          apercu.fichiers, legende, apercu.mentions, apercu.vueUnique);
      return;
    }

    /*
     * ⚡ CONFIÉ AU SERVICE, PAS À CET ÉCRAN (21/11/2026, demande du user : « la
     * compression doit continuer même si on quitte la conversation, même si
     * l'application est fermée »). `PreparationsEnvoi` attend la fin de la
     * compression puis lance l'envoi ordinaire ; cet écran n'en montre que la
     * bulle « Compression… ». Même décision de chiffrement que
     * [_lanceEnvoiMedias], prise ICI tant que l'écran est là.
     */
    _proposerEnHaut();
    final replyId = _replyTo?.id;
    if (_replyTo != null) setState(() => _replyTo = null);
    final pileAvant = context.e2ee;
    if (pileAvant != null && !_filChiffre && !pileAvant.fil.etatConnu(widget.convId)) {
      await _lireEtatChiffrement();
      if (!mounted) return;
    }
    final pile = context.e2ee;
    final moi = _myId;
    final chiffre = _filChiffre && pile != null && _cheminChiffre && moi != null;
    unawaited(PreparationsEnvoi.instance.lancer(
      convId: widget.convId,
      fichiers: apercu.fichiers,
      compresses: preparation.fichiers,
      avancement: preparation.avancement,
      annulerCompression: preparation.annuler,
      legende: legende,
      mentions: apercu.mentions,
      replyToId: replyId,
      vueUnique: apercu.vueUnique,
      chiffre: chiffre,
      pairId: widget.otherUserId,
      moi: moi,
    ));
    _scrollToBottom();
  }

  // ══════════════════════════════════════════════
  // ENVOI DE MÉDIAS — progression, échec, réessai
  // ══════════════════════════════════════════════

  /// Prépare et lance l'envoi de [fichiers], en découpant par paquets de 10.
  ///
  /// ⚠️ **LE PLAFOND DE 10 VIENT DU SERVEUR** (`mediaIds: z.array().max(10)`).
  /// Avant, rien ne le connaissait côté client : sélectionner quinze photos les
  /// téléversait toutes — quinze requêtes réussies — puis se faisait refuser le
  /// message par un 422, et les quinze médias restaient orphelins en base. On
  /// découpe donc en plusieurs messages ; le regroupement à la lecture les
  /// réunira visuellement.
  Future<void> _lanceEnvoiMedias(List<MediaPickResult> fichiers, String? legende,
      [List<Map<String, String>> mentions = const [],
      bool vueUnique = false]) async {
    _proposerEnHaut();
    final replyId = _replyTo?.id;
    if (_replyTo != null) setState(() => _replyTo = null);

    /*
     * 🔴 FIL CHIFFRÉ : CHAQUE MÉDIA PART CHIFFRÉ DE BOUT EN BOUT (chapitre 25).
     *
     * Un message par fichier (décision du user) : la charge ne porte qu'un
     * descripteur. Rien ne passe par le magasin d'envois — sa file hors ligne
     * renverrait le fichier EN CLAIR au retour du réseau.
     *
     * 🔴 ÉTAT INCONNU → ON DEMANDE AVANT DE TÉLÉVERSER (lot D, chapitre 26).
     * Le serveur refuse désormais un fichier en clair dans un fil chiffré,
     * mais au moment du MESSAGE, après le téléversement : le fichier en clair
     * serait déjà sur le stockage. Seul l'expéditeur peut l'éviter. Même
     * garde que pour le texte.
     */
    final pileAvant = context.e2ee;
    if (pileAvant != null && !_filChiffre && !pileAvant.fil.etatConnu(widget.convId)) {
      await _lireEtatChiffrement();
      if (!mounted) return;
    }
    final pile = context.e2ee;
    final pair = widget.otherUserId;
    final moi = _myId;
    if (_filChiffre && pile != null && _cheminChiffre && moi != null) {
      final medias = context.read<MediaRepository>();
      for (var i = 0; i < fichiers.length; i++) {
        await _envoyerMediaChiffre(
          pile: pile,
          medias: medias,
          pair: pair,
          moi: moi,
          fichier: fichiers[i],
          // La légende accompagne le PREMIER fichier seulement.
          legende: i == 0 ? (legende ?? '') : '',
          replyToId: i == 0 ? replyId : null,
          vueUnique: vueUnique && fichiers.length == 1,
        );
      }
      return;
    }

    for (var debut = 0; debut < fichiers.length; debut += 10) {
      final lot = fichiers.sublist(
          debut, debut + 10 > fichiers.length ? fichiers.length : debut + 10);
      final premierMime = lot.first.mimeType;
      final msgType = premierMime.startsWith('image/')
          ? 'IMAGE'
          : premierMime.startsWith('video/')
              ? 'VIDEO'
              : premierMime.startsWith('audio/')
                  ? 'AUDIO'
                  : 'FILE';
      final tempId = "tmp-${DateTime.now().microsecondsSinceEpoch}-$debut";
      final envoi = EnvoiMedia(
        tempId: tempId,
        convId: widget.convId,
        fichiers: lot,
        msgType: msgType,
        // La légende accompagne le PREMIER paquet seulement : répétée sur
        // chacun, elle apparaîtrait plusieurs fois dans le fil.
        legende: debut == 0 ? legende : null,
        // Comme la legende : sur le PREMIER paquet seulement, puisque ce sont
        // ses mentions. Repetees, elles notifieraient a chaque paquet.
        mentions: debut == 0 ? mentions : null,
        replyToId: debut == 0 ? replyId : null,
        // Une vue unique n'a qu'un fichier : le paquet est forcément le seul.
        vueUnique: vueUnique && lot.length == 1,
      );

      // Bulle immédiate, avec la vignette locale : plus d'attente devant un
      // écran qui ne montre rien.
      final optimiste = Message(
        id: tempId,
        convId: widget.convId,
        senderId: _myId ?? "",
        content: envoi.legende,
        type: msgType,
        status: "SENT",
        replyToId: envoi.replyToId,
        replyTo: null,
        media: const [],
        createdAt: DateTime.now(),
        vueUnique: envoi.vueUnique,
      );
      setState(() {
        _messages = [..._messages, optimiste];
        _rebuildCombined();
      });
      _scrollToBottom();

      // Séquentiel, et volontairement : téléverser dix fichiers en parallèle sur
      // une connexion mobile les ralentit tous et rend la progression illisible.
      await _lanceDansLeMagasin(envoi);
    }
  }

  /// Confie l'envoi au magasin global, qui lui survivra.
  ///
  /// Les trois services sont lus ICI, dans le `context` de l'écran, et passés
  /// au magasin : lui n'en garde aucune référence, ce qui est précisément ce
  /// qui permet à l'envoi de continuer quand cet écran n'existe plus.
  Future<void> _lanceDansLeMagasin(EnvoiMedia envoi) {
    final media = context.read<MediaRepository>();
    final chat = context.read<ChatRepository>();
    final rt = context.read<RealtimeClient>();
    // Lu ICI comme les trois autres, et pour la même raison : le magasin ne
    // touche jamais un `BuildContext`. C'est lui qui, ensuite, écoute le retour
    // du réseau et relance ce qui attendait — même si cet écran a disparu.
    final conn = context.read<ConnectivityService>();
    final erreur = tr(context, 'send_failed');
    return EnvoiMediaStore.instance.lancer(
      envoi,
      media: media,
      chat: chat,
      rt: rt,
      messageErreurGenerique: () => erreur,
      conn: conn,
    );
  }

  void _reessayerEnvoi(EnvoiMedia envoi) => _lanceDansLeMagasin(envoi);

  /// La bulle d'un MÉDIA CHIFFRÉ de bout en bout (cours, chapitre 23) : son
  /// aperçu et sa clé viennent de l'enveloppe. Sans eux — enveloppe jamais
  /// reçue sur ce téléphone — on le DIT, comme pour un texte.
  Widget _bulleMediaChiffre(Message m, bool mine) {
    final d = m.mediaChiffre;
    final legende = (m.content ?? '').trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (d != null && _envoiEnCoursDe(m.id) != null)
          // Envoi encore en cours, retrouvé en revenant : son avancement, et
          // non l'allure d'un fichier déjà parti (27/10/2026).
          _envoiChiffreEnCours(
            suivi: _envoiEnCoursDe(m.id)!,
            octets: null,
            mime: d.mime,
            progression: _envoiEnCoursDe(m.id)!.progression,
          )
        // Tant que son envoi existe, quel que soit l'état affiché (30/10/2026).
        else if (d == null &&
            (m.status == "PENDING" || _envoisChiffres.containsKey(m.id)))
          _bulleEnvoiEnCours(m)
        else if (d != null)
          BulleMediaChiffre(
            descripteur: d,
            isMe: mine,
            baseUrl: _baseUrl,
            token: _token,
            couleurDiscrete: _muted,
            onLongPress: () => _openMessageActions(m),
            onOuvrir: () => _openGallery(d.id),
            convId: widget.convId,
            expediteurId: d.sensible ? _alanyaIdExpediteur(m) : null,
          )
        else
          MediaChiffreIndisponible(couleur: _muted),
        if (legende.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: TexteEnLignes(legende,
                style: TextStyle(color: _bubbleTextColor(mine))),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(top: 3, right: 2),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(_time(m.createdAt),
                  style: TextStyle(fontSize: 11, color: _muted)),
              if (mine) ...[
                const SizedBox(width: 4),
                _statusTicks(m.status, _muted),
              ],
            ]),
          ),
        ),
      ],
    );
  }

  /// Envoie UN média chiffré, avec sa bulle d'attente. Voir
  /// `EnvoiMediaChiffre`.
  Future<void> _envoyerMediaChiffre({
    required PileE2ee pile,
    required MediaRepository medias,
    /// `null` pour un GROUPE chiffré (lot 3).
    required String? pair,
    required String moi,
    required MediaPickResult fichier,
    required String legende,
    String? replyToId,
    bool vueUnique = false,
  }) async {
    final tempId = "tmp-${DateTime.now().microsecondsSinceEpoch}";
    final erreur = tr(context, 'send_failed');
    final suivi = (
      fichier: fichier,
      preparation: ValueNotifier<double>(0),
      progression: ValueNotifier<double>(0),
    );
    _envoisChiffres[tempId] = suivi;
    setState(() {
      _messages = [
        ..._messages,
        Message(
          id: tempId,
          chiffre: true,
          convId: widget.convId,
          senderId: moi,
          content: legende,
          type: typeMessagePour(DescripteurMedia(
              id: tempId, cle: '', empreinte: '', taille: 0, mime: fichier.mimeType)),
          status: "PENDING",
          replyToId: replyToId,
          // Une ligne de média chiffré SANS descripteur : la bulle d'attente.
          media: [
            MessageMedia(
                id: tempId, url: '', mimeType: 'application/octet-stream', chiffre: true)
          ],
          createdAt: DateTime.now(),
          vueUnique: vueUnique,
        ),
      ];
      _rebuildCombined();
    });
    _scrollToBottom();
    /*
     * 🔴 EN MORCEAUX D'ABORD (cours, chapitre 44) : le fichier part par
     * tranches confiées à Android, qui continue application fermée, et le
     * serveur publie le message au dernier morceau.
     *
     * ⚠️ ON N'ATTEND QUE LA PRÉPARATION. Elle fait avancer le chiffrement et
     * doit garder l'ordre des fichiers ; l'envoi des octets, lui, se suit à
     * côté (`_suivreEnvoiMorceaux`) — sans quoi le deuxième fichier
     * attendrait que le premier soit entièrement arrivé.
     */
    var confie = false;
    try {
      EnvoiMorceauxSuivi? enMorceaux;
      if (SuiviEnvoisMorceaux.instance.pret) {
        try {
          enMorceaux = await SuiviEnvoisMorceaux.instance.lancer(
            fil: pile.fil,
            convId: widget.convId,
            pairId: pair,
            fichier: fichier,
            legende: legende,
            replyToId: replyToId,
            vueUnique: vueUnique,
            rangerMaCopie: (id, d) => EnvoiMediaChiffre.rangerMaCopie(
              pile: pile,
              convId: widget.convId,
              moi: moi,
              id: id,
              d: d,
              legende: legende,
              replyToId: replyToId,
              vueUnique: vueUnique,
              octets: fichier.surDisque ? null : fichier.bytes,
              cheminClair: fichier.fichierContenu,
            ),
            onPreparation: (f) => suivi.preparation.value = f,
            annule: () => _annuleesEnPreparation.contains(tempId),
          );
        } on ApiException catch (e) {
          // Un serveur qui ne connaît pas encore l'envoi en morceaux : on
          // retombe sur l'envoi d'un seul bloc, qui marchait avant.
          if (e.statusCode != 404) rethrow;
        }
      }
      // ✕ pressé juste après la dernière vérification : l'envoi vient d'être
      // confié à Android, on l'abandonne comme le ✕ ordinaire.
      if (enMorceaux != null && _annuleesEnPreparation.contains(tempId)) {
        await abandonnerEnvoiMorceaux(enMorceaux);
        throw const EnvoiAnnule();
      }
      if (enMorceaux != null) {
        confie = true;
        final idMessage = enMorceaux.messageId;
        if (idMessage != null) _bulleDeMessage[idMessage] = tempId;
        unawaited(_suivreEnvoiMorceaux(
          enMorceaux,
          tempId,
          suivi.progression,
          pile: pile,
          pair: pair,
          moi: moi,
          legende: legende,
          replyToId: replyToId,
          vueUnique: vueUnique,
          erreur: erreur,
        ));
        return;
      }
      final envoye = await EnvoiMediaChiffre.envoyer(
        pile: pile,
        medias: medias,
        convId: widget.convId,
        pairId: pair,
        moi: moi,
        fichier: fichier,
        legende: legende,
        replyToId: replyToId,
        vueUnique: vueUnique,
        onProgression: (r) => suivi.progression.value = r,
        annule: () => _annuleesEnPreparation.contains(tempId),
      );
      if (!mounted) return;
      setState(() {
        // Ajouté même si la bulle d'attente a disparu, et à la place de la
        // version du serveur arrivée d'abord : voir `envois_chiffres_fil.dart`.
        _messages = remplacerEnvoiChiffre(_messages, tempId, envoye);
        _rebuildCombined();
      });
    } catch (e) {
      final annule = e is EnvoiAnnule || _annuleesEnPreparation.contains(tempId);
      /*
       * 🔁 UN ÉCHEC NE FAIT PLUS DISPARAÎTRE LE FICHIER (21/11/2026). La bulle
       * partait avec une alerte, et il fallait tout rechoisir. L'envoi passe
       * au service hors écran : sans réseau, il attend et repart seul ; sur
       * un refus, sa bulle propose « Réessayer » et « Supprimer ». Le fichier
       * repartira chiffré de nouveau, avec une clé neuve — jamais en clair.
       */
      if (!annule) {
        unawaited(PreparationsEnvoi.instance.confierApresEchec(
          convId: widget.convId,
          fichier: fichier,
          legende: legende,
          replyToId: replyToId,
          vueUnique: vueUnique,
          pairId: pair,
          moi: moi,
          reseau: PreparationsEnvoi.estPanneReseau(e),
          erreur: e is ApiException ? e.message : null,
        ));
      }
      if (!mounted) return;
      setState(() {
        _messages = _messages.where((m) => m.id != tempId).toList();
        _rebuildCombined();
      });
    } finally {
      _annuleesEnPreparation.remove(tempId);
      // Confié en morceaux : c'est le suivi qui libérera la bulle.
      if (!confie) _libererSuiviChiffre(tempId);
    }
  }

  /// La bulle d'un envoi pas encore publié : celui de cet écran, ou celui du
  /// service des envois hors écran (compression, attente du réseau, échec).
  Widget _bulleEnvoiEnCours(Message m) {
    final p = PreparationsEnvoi.instance.parId(m.id);
    if (p != null) {
      final etat = p.etat;
      return _envoiChiffreEnCours(
        suivi: null,
        octets: p.premier.bytes,
        mime: p.premier.mimeType,
        progression: ValueNotifier<double>(0),
        preparation: p.avancement,
        libellePreparation: etat == EtatPreparation.compression
            ? tr(context, 'envoi_compression')
            : (p.chiffre ? null : tr(context, 'sending')),
        attenteReseau: etat == EtatPreparation.attenteReseau,
        erreur: etat == EtatPreparation.echec ? p.erreur : null,
        onReessayer: etat == EtatPreparation.echec
            ? () => PreparationsEnvoi.instance.reessayer(p.id)
            : null,
        onSupprimer: etat == EtatPreparation.echec
            ? () => unawaited(PreparationsEnvoi.instance.annuler(p.id))
            : null,
        onAnnulerPreparation: () =>
            unawaited(PreparationsEnvoi.instance.annuler(p.id)),
      );
    }
    return _envoiChiffreEnCours(
      suivi: _envoiDeBulle(m.id),
      octets: _envoisChiffres[m.id]?.fichier.bytes,
      mime: _envoisChiffres[m.id]?.fichier.mimeType ?? '',
      progression:
          _envoisChiffres[m.id]?.progression ?? ValueNotifier<double>(0),
      preparation: _envoisChiffres[m.id]?.preparation,
      onAnnulerPreparation: _envoisChiffres.containsKey(m.id)
          ? () => _annulerPreparationChiffree(m.id)
          : null,
    );
  }

  /// ✕ sur un envoi chiffré qui se prépare encore (21/11/2026) : la bulle part
  /// tout de suite ; l'envoi s'arrête à l'étape suivante — voir l'argument
  /// `annule` de `SuiviEnvoisMorceaux.lancer` et de `EnvoiMediaChiffre.envoyer`.
  void _annulerPreparationChiffree(String tempId) {
    _annuleesEnPreparation.add(tempId);
    setState(() {
      _messages = _messages.where((m) => m.id != tempId).toList();
      _rebuildCombined();
    });
  }

  /// La bulle d'un envoi chiffré, avec pause, reprise et annulation dès qu'il
  /// est confié à Android (29/10/2026).
  Widget _envoiChiffreEnCours({
    required EnvoiMorceauxSuivi? suivi,
    required Uint8List? octets,
    required String mime,
    required ValueListenable<double> progression,
    ValueListenable<double>? preparation,
    String? libellePreparation,
    bool attenteReseau = false,
    String? erreur,
    VoidCallback? onReessayer,
    VoidCallback? onSupprimer,
    /// ✕ avant que l'envoi soit confié à Android (préparation, compression,
    /// attente du réseau). Ensuite, c'est l'annulation de l'envoi en morceaux.
    VoidCallback? onAnnulerPreparation,
  }) {
    final moteur = SuiviEnvoisMorceaux.instance;
    return EnvoiChiffreEnCours(
      octets: octets,
      mime: mime,
      progression: progression,
      preparation: preparation,
      libellePreparation: libellePreparation,
      attenteReseau: attenteReseau,
      erreur: erreur,
      onReessayer: onReessayer,
      onSupprimer: onSupprimer,
      enPause: suivi?.enPause,
      onPause: suivi == null ? null : () => unawaited(moteur.mettreEnPause(suivi)),
      onReprendre: suivi == null ? null : () => unawaited(moteur.relancer(suivi)),
      onAnnuler: suivi != null
          ? () => unawaited(_annulerEnvoiChiffre(suivi))
          : (onReessayer != null ? null : onAnnulerPreparation),
    );
  }

  void _libererSuiviChiffre(String tempId) {
    final s = _envoisChiffres.remove(tempId);
    s?.preparation.dispose();
    s?.progression.dispose();
  }

  /// Suit un envoi en morceaux jusqu'à sa publication, et remplace la bulle
  /// d'attente par le message.
  ///
  /// ⚠️ L'ÉCRAN PEUT ÊTRE FERMÉ ENTRE-TEMPS : rien ne s'arrête pour autant
  /// (Android envoie, le serveur publie) ; on cesse seulement d'afficher.
  Future<void> _suivreEnvoiMorceaux(
    EnvoiMorceauxSuivi envoi,
    String tempId,
    ValueNotifier<double> progression, {
    required PileE2ee pile,
    required String? pair,
    required String moi,
    required String legende,
    String? replyToId,
    required bool vueUnique,
    required String erreur,
  }) async {
    void relayer() => progression.value = envoi.progression.value;
    envoi.progression.addListener(relayer);
    try {
      final etat = await envoi.fin;
      // Avant le remplacement : la copie devient LE message, plus un doublon.
      _bulleDeMessage.remove(envoi.messageId);
      var envoye = envoi.message!;
      if (!etat.publie) {
        /*
         * La publication différée a été REFUSÉE (clé de groupe changée pendant
         * l'envoi, par exemple) : le fichier, lui, est arrivé. On renvoie le
         * message par le chemin ordinaire, avec le MÊME média — rien à
         * retéléverser. Un blocage, lui, sera refusé là aussi, et dit.
         */
        final d = envoye.mediaChiffre!;
        final id = await pile.fil.envoyerMedia(
          convId: widget.convId,
          pairId: pair,
          media: d,
          legende: legende,
          replyToId: replyToId,
          vueUnique: vueUnique,
        );
        envoye = await EnvoiMediaChiffre.rangerMaCopie(
          pile: pile,
          convId: widget.convId,
          moi: moi,
          id: id,
          d: d,
          legende: legende,
          replyToId: replyToId,
          vueUnique: vueUnique,
        );
      }
      if (!mounted) return;
      setState(() {
        _messages = remplacerEnvoiChiffre(_messages, tempId, envoye);
        _rebuildCombined();
      });
    } catch (e) {
      // Annulé par moi : la bulle part, sans alerte.
      final annule =
          _annulesParMoi.remove(envoi.reservation.id) || e is EnvoiAnnule;
      // Raté : abandonné proprement, puis confié au service, qui propose
      // « Réessayer » (ou attend le réseau). Fait même écran fermé.
      final fichier = _envoisChiffres[tempId]?.fichier;
      if (!annule && fichier != null) {
        await abandonnerEnvoiMorceaux(envoi);
        unawaited(PreparationsEnvoi.instance.confierApresEchec(
          convId: widget.convId,
          fichier: fichier,
          legende: legende,
          replyToId: replyToId,
          vueUnique: vueUnique,
          pairId: pair,
          moi: moi,
          reseau: PreparationsEnvoi.estPanneReseau(e),
          erreur: e is ApiException ? e.message : null,
        ));
      } else if (!annule) {
        showAppSnackBar("$erreur : $e");
      }
      if (!mounted) return;
      setState(() {
        _messages = _messages.where((m) => m.id != tempId).toList();
        _rebuildCombined();
      });
    } finally {
      _bulleDeMessage.remove(envoi.messageId);
      envoi.progression.removeListener(relayer);
      _libererSuiviChiffre(tempId);
    }
  }

  /// Ouvre un message à vue unique dans le visionneur protégé.
  ///
  /// La bulle passe à « Ouverte » DÈS que le serveur a accepté — et non à la
  /// fermeture : si l'application est tuée pendant l'affichage, la vue est
  /// consommée quand même, et la bulle ne doit pas proposer de rouvrir.
  Future<void> _ouvrirVueUnique(Message m) => VisionneurVueUnique.ouvrir(
        context,
        message: m,
        chat: context.read<ChatRepository>(),
        baseUrl: _baseUrl,
        token: _token,
        onOuvert: () {
          if (!mounted) return;
          final ouverte = m.avecVueUnique(ouverte: true);
          setState(() {
            _messages = [
              for (final x in _messages) x.id == m.id ? ouverte : x,
            ];
            _rebuildCombined();
          });
          unawaited(MessageCache.upsert(ouverte, widget.convId));
        },
      );

  /// Abandonne un envoi échoué : la bulle disparaît du fil. Les médias déjà
  /// téléversés deviennent orphelins côté serveur — mais c'est un choix
  /// explicite de l'utilisateur, pas une perte silencieuse.
  void _abandonneEnvoi(EnvoiMedia envoi) {
    EnvoiMediaStore.instance.abandonner(envoi.tempId);
    setState(() {
      _messages = _messages.where((m) => m.id != envoi.tempId).toList();
      _rebuildCombined();
    });
  }

  /// Prise de vue, depuis l'écran de discussion et non depuis la feuille : la
  /// caméra est une application externe, et la feuille aurait été détruite
  /// pendant son affichage.
  Future<List<MediaPickResult>?> _prendrePhoto() async {
    try {
      /*
       * ⚠️ MÊMES BORNES QUE LA GALERIE (`core/compression_image.dart`) : bord
       * long à 1600 px, qualité 82. La prise de vue ne bornait que la qualité,
       * et sortait donc des images en pleine définition du capteur — 12 Mpx sur
       * un téléphone courant, soit plusieurs mégaoctets pour une bulle de
       * 280 px de large.
       *
       * `image_picker` sait le faire lui-même à la capture : c'est plus sobre
       * que de recompresser après coup, et le fichier n'existe jamais en grand.
       */
      final photo = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: imageBordMax.toDouble(),
        maxHeight: imageBordMax.toDouble(),
        imageQuality: imageQualite,
      );
      if (photo == null) return null;
      final octets = await photo.readAsBytes();
      return [
        MediaPickResult(
          bytes: octets,
          fileName: photo.name,
          mimeType: 'image/jpeg',
          path: photo.path,
        ),
      ];
    } catch (_) {
      return null;
    }
  }

  // ══════════════════════════════════════════════
  // CONTACT PARTAGÉ
  // ══════════════════════════════════════════════

  /// Envoie une ou plusieurs fiches de contact Alanya (message `CONTACT`).
  ///
  /// La charge utile est du JSON dans `content` — format tenu par le serveur,
  /// voir `models/message_payload.dart`. Aucun média : la photo est celle du
  /// COMPTE Alanya, déjà servie par le serveur, et la charge n'en transporte
  /// que l'adresse.
  Future<void> _sendContacts(ContactShareResult resultat) async {
    if (resultat.contacts.isEmpty) return;
    final replyId = _replyTo?.id;
    final replyMsg = _replyTo;
    final replySnapshot = replyMsg != null
        ? ReplyPreview(
            id: replyMsg.id,
            senderId: replyMsg.senderId,
            type: replyMsg.type,
            content: replyMsg.isDeleted ? null : replyMsg.content,
            isDeleted: replyMsg.isDeleted)
        : null;
    setState(() {
      _uploading = true;
      _replyTo = null;
    });

    final charge = encodeContacts(resultat.contacts);
    if (await _envoyerStructureChiffree("CONTACT", charge, replyId, replySnapshot)) {
      if (mounted) setState(() => _uploading = false);
      return;
    }
    if (!mounted) return;
    final rt = context.read<RealtimeClient>();
    try {
      if (rt.connected) {
        final tempId = "tmp-${DateTime.now().microsecondsSinceEpoch}";
        // Bulle immédiate, remplacée par l'écho du serveur (qui renvoie le
        // `tempId`) : même mécanique que pour un message texte.
        final optimistic = Message(
          id: tempId,
          convId: widget.convId,
          senderId: _myId ?? "",
          content: charge,
          type: "CONTACT",
          status: "SENT",
          replyToId: replyId,
          replyTo: replySnapshot,
          media: const [],
          createdAt: DateTime.now(),
        );
        setState(() {
          _messages = [..._messages, optimistic];
          _rebuildCombined();
        });
        rt.sendStructured(widget.convId, "CONTACT", charge, tempId,
            replyToId: replyId);
      } else {
        final msg = await context.read<ChatRepository>().sendStructured(
            widget.convId, "CONTACT", charge,
            replyToId: replyId);
        _cacheMsg(msg);
        if (mounted) {
          setState(() {
            _messages = [..._messages, msg];
            _rebuildCombined();
          });
        }
      }
      _scrollToBottom();
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError(tr(context, 'send_failed'));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  /// 🔴 UN CONTACT OU UNE POSITION DANS UN FIL CHIFFRÉ (06/10/2026).
  ///
  /// 🐛 Ils partaient par le temps réel, EN CLAIR : le serveur les refuse
  /// dans un fil chiffré (`CONVERSATION_CHIFFREE`), et l'envoi échouait. La
  /// fiche part maintenant comme un texte chiffré, son type dans la charge.
  ///
  /// Rend `true` si le message a pris le chemin chiffré — l'appelant s'arrête
  /// alors. Même garde que le texte : un fil dont l'état est inconnu est lu
  /// d'abord.
  Future<bool> _envoyerStructureChiffree(
    String type,
    String charge,
    String? replyId,
    ReplyPreview? replySnapshot,
  ) async {
    final pileAvant = context.e2ee;
    if (pileAvant != null && !_filChiffre && !pileAvant.fil.etatConnu(widget.convId)) {
      await _lireEtatChiffrement();
      if (!mounted) return true;
    }
    final pile = context.e2ee;
    final pair = widget.otherUserId;
    if (!_filChiffre || pile == null || !_cheminChiffre) return false;
    final tempId = "tmp-${DateTime.now().microsecondsSinceEpoch}";
    final quand = DateTime.now();
    setState(() {
      _messages = [
        ..._messages,
        Message(
          id: tempId,
          chiffre: true,
          convId: widget.convId,
          senderId: _myId ?? "",
          content: charge,
          type: type,
          status: "PENDING",
          replyToId: replyId,
          replyTo: replySnapshot,
          media: const [],
          createdAt: quand,
        ),
      ];
      _rebuildCombined();
    });
    _scrollToBottom();
    _envoyerChiffreEnFond(pile, pair, charge, tempId, quand,
        type: type, replyToId: replyId);
    return true;
  }

  /// L'aperçu d'un message cité, tel que la bulle d'attente l'affiche.
  ReplyPreview? _apercuReponse(Message? m) => m == null
      ? null
      : ReplyPreview(
          id: m.id,
          senderId: m.senderId,
          type: m.type,
          content: m.isDeleted ? null : m.content,
          isDeleted: m.isDeleted);

  bool _enHautPropose = false;

  /// Cette conversation remonte EN HAUT de la feuille de partage d'Android
  /// (07/10/2026) : on vient d'y écrire. Une fois par ouverture suffit.
  void _proposerEnHaut() {
    if (_enHautPropose) return;
    _enHautPropose = true;
    unawaited(PartageEntrant.instance.proposerEnHaut(widget.convId, widget.title));
  }

  /// Envoie ce qu'une autre application a partagé vers cette conversation.
  ///
  /// Un fichier suit le chemin d'un fichier choisi ici : plafond, compression,
  /// écran d'aperçu et de légende, puis `_lanceEnvoiMedias` — chiffré si le
  /// fil l'est. Un texte seul est posé dans le champ : on le relit avant de
  /// l'envoyer, comme sur WhatsApp.
  Future<void> _traiterPartage() async {
    final partage = widget.partage;
    if (partage == null || !mounted) return;
    final texte = (partage.texte ?? '').trim();
    if (partage.fichiers.isEmpty) {
      if (texte.isNotEmpty) {
        _inputCtrl.text = texte;
        _inputFocus.requestFocus();
      }
      return;
    }
    final fichiers = <MediaPickResult>[];
    final tropGros = <String>[];
    for (final chemin in partage.fichiers) {
      final nom = chemin.split(RegExp(r'[\\/]')).last;
      try {
        final f = File(chemin);
        if (depassePlafondMedia(await f.length())) {
          tropGros.add(nom);
          continue;
        }
        // Lourd et pas une photo : il reste sur le disque (29/10/2026).
        final taille = await f.length();
        if (taille > seuilSurDisque &&
            !mimeFichierRecu(nom).startsWith('image/')) {
          fichiers.add(MediaPickResult(
            bytes: Uint8List(0),
            tailleSurDisque: taille,
            fileName: nom,
            mimeType: mimeFichierRecu(nom),
            path: chemin,
          ));
          continue;
        }
        final octets = await f.readAsBytes();
        final pret = await compresserPourEnvoi(
          octets: octets,
          nomFichier: nom,
          mimeType: mimeFichierRecu(nom),
          chemin: chemin,
        );
        fichiers.add(MediaPickResult(
          bytes: pret.octets,
          fileName: pret.nomFichier,
          mimeType: pret.mimeType,
          path: chemin,
          // Comme les trois autres sélecteurs : l'écran de légende annonce le
          // gain et laisse revenir à l'original. Un fichier partagé depuis une
          // autre application n'avait droit ni à l'un ni à l'autre.
          compresse: pret.compresse,
          niveauSuperieurPossible: pret.niveauSuperieurPossible,
          tailleOriginale: pret.compresse ? pret.tailleAvant : null,
        ));
      } catch (_) {}
    }
    if (!mounted) return;
    final avis = messageMediasEcartes(tropGros, context: context);
    if (avis != null) showAppSnackBar(avis);
    if (fichiers.isEmpty) return;
    final apercu = await MediaCaptionScreen.open(
      context,
      fichiers,
      membres: widget.isGroup
          ? {...widget.memberNames, ..._membresCharges}
          : const {},
      monId: _myId,
    );
    if (apercu == null || apercu.fichiers.isEmpty || !mounted) return;
    await _lanceEnvoiApresApercu(
        apercu, apercu.legende ?? (texte.isEmpty ? null : texte));
  }

  /// Contacts portés par un message, ou liste vide si la charge est illisible.
  List<SharedContact> _contactsDe(Message m) =>
      contactsDepuisContenu(m.content) ?? const [];

  // ══════════════════════════════════════════════
  // POSITION PARTAGÉE
  // ══════════════════════════════════════════════

  /// Envoie une position (message de type `LOCATION`).
  ///
  /// Aucun média : la charge JSON de `content` suffit, et la carte est dessinée
  /// chez le destinataire à partir des coordonnées. Envoyer une image de carte
  /// serait plus lourd, moins net, et non zoomable.
  /// ENVOIE UN STICKER (24/10/2026), dès le toucher, comme WhatsApp : pas
  /// d'aperçu ni de légende. Même chemin qu'une position — chiffré si le fil
  /// l'est, la charge dans l'enveloppe ; sinon par le temps réel, ou la route
  /// si la socket est coupée. Le panneau reste ouvert pour en envoyer d'autres.
  Future<void> _envoyerSticker(Sticker sticker) async {
    final replyId = _replyTo?.id;
    final replySnapshot = _apercuReponse(_replyTo);
    setState(() => _replyTo = null);
    unawaited(context.read<StickersService>().noterRecent(sticker.id));

    final charge = sticker.charge();
    if (await _envoyerStructureChiffree("STICKER", charge, replyId, replySnapshot)) {
      return;
    }
    if (!mounted) return;
    final rt = context.read<RealtimeClient>();
    try {
      if (rt.connected) {
        final tempId = "tmp-${DateTime.now().microsecondsSinceEpoch}";
        setState(() {
          _messages = [
            ..._messages,
            Message(
              id: tempId,
              convId: widget.convId,
              senderId: _myId ?? "",
              content: charge,
              type: "STICKER",
              status: "SENT",
              replyToId: replyId,
              replyTo: replySnapshot,
              media: const [],
              createdAt: DateTime.now(),
            ),
          ];
          _rebuildCombined();
        });
        rt.sendStructured(widget.convId, "STICKER", charge, tempId,
            replyToId: replyId);
      } else {
        final msg = await context.read<ChatRepository>().sendStructured(
            widget.convId, "STICKER", charge,
            replyToId: replyId);
        _cacheMsg(msg);
        if (mounted) {
          setState(() {
            _messages = [..._messages, msg];
            _rebuildCombined();
          });
        }
      }
      _scrollToBottom();
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (_) {
      if (mounted) _showError(tr(context, 'send_failed'));
    }
  }

  Future<void> _sendLocation(SharedLocation position) async {
    final replyId = _replyTo?.id;
    final replyMsg = _replyTo;
    final replySnapshot = replyMsg != null
        ? ReplyPreview(
            id: replyMsg.id,
            senderId: replyMsg.senderId,
            type: replyMsg.type,
            content: replyMsg.isDeleted ? null : replyMsg.content,
            isDeleted: replyMsg.isDeleted)
        : null;
    setState(() {
      _uploading = true;
      _replyTo = null;
    });

    final charge = encodeLocation(position);
    if (await _envoyerStructureChiffree("LOCATION", charge, replyId, replySnapshot)) {
      if (mounted) setState(() => _uploading = false);
      return;
    }
    if (!mounted) return;
    final rt = context.read<RealtimeClient>();
    try {
      if (rt.connected) {
        final tempId = "tmp-${DateTime.now().microsecondsSinceEpoch}";
        final optimistic = Message(
          id: tempId,
          convId: widget.convId,
          senderId: _myId ?? "",
          content: charge,
          type: "LOCATION",
          status: "SENT",
          replyToId: replyId,
          replyTo: replySnapshot,
          media: const [],
          createdAt: DateTime.now(),
        );
        setState(() {
          _messages = [..._messages, optimistic];
          _rebuildCombined();
        });
        rt.sendStructured(widget.convId, "LOCATION", charge, tempId,
            replyToId: replyId);
      } else {
        final msg = await context.read<ChatRepository>().sendStructured(
            widget.convId, "LOCATION", charge,
            replyToId: replyId);
        _cacheMsg(msg);
        if (mounted) {
          setState(() {
            _messages = [..._messages, msg];
            _rebuildCombined();
          });
        }
      }
      _scrollToBottom();
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError(tr(context, 'send_failed'));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  /// Ouvre la discussion avec un contact reçu (compte Alanya seulement).
  ///
  /// La conversation est créée à la volée si elle n'existe pas — `createDirect`
  /// récupère l'existante ou la crée, exactement comme depuis la fiche contact.
  Future<void> _ouvrirDiscussionContact(SharedContact contact) async {
    final id = contact.alanyaId;
    if (id == null) return;
    try {
      final convId = await context.read<ChatRepository>().createDirect(id);
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ChatScreen(
          convId: convId,
          title: contact.displayName,
          avatarUrl: contact.avatarUrl,
          otherPublicNumber: id,
        ),
      ));
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError("Impossible d'ouvrir la discussion");
    }
  }

  /// Appelle un contact reçu (compte Alanya seulement).
  Future<void> _appelerContact(SharedContact contact) async {
    final id = contact.alanyaId;
    if (id == null) return;
    final cc = context.read<CallController>();
    final chats = context.read<ChatRepository>();
    try {
      // L'écran s'ouvre tout de suite, la conversation se cherche derrière.
      await lancerAppelSortant(
        cc,
        type: "AUDIO",
        titre: contact.displayName,
        conversation: () => chats.createDirect(id),
      );
    } catch (e) {
      if (!mounted) return;
      // `messageErreurAppel` traite déjà l'ApiException : le message du serveur
      // passe tel quel (« Le correspondant est déjà en appel »), et c'est le
      // point unique des trois écrans qui lancent un appel.
      _showError(messageErreurAppel(e, context: context));
    }
  }

  /// Ajoute un contact reçu au répertoire **Alanya**.
  ///
  /// C'est bien celui-ci et non le carnet d'adresses du téléphone : c'est le
  /// répertoire dont l'application se sert pour retrouver quelqu'un, l'appeler
  /// et lui écrire — et il n'exige aucune permission système.
  ///
  /// Le doublon n'est pas une erreur : `ALREADY_CONTACT` est annoncé comme un
  /// fait (« déjà dans tes contacts »), pas comme un échec.
  Future<void> _ajouterContactAlanya(SharedContact contact) async {
    final id = contact.alanyaId;
    if (id == null) return;
    try {
      await context.read<ContactsRepository>().add(id, alias: contact.name);
      if (!mounted) return;
      showAppSnackBar(tr(context, 'contact_added_toast', {'nom': contact.displayName}));
    } on ApiException catch (e) {
      if (e.code == "ALREADY_CONTACT") {
        showAppSnackBar(tr(context, 'add_already_contact', {'nom': contact.displayName}));
        return;
      }
      _showError(e.message);
    } catch (_) {
      _showError("Impossible d'ajouter ce contact");
    }
  }

  // ══════════════════════════════════════════════
  // VOICE RECORDING
  // ══════════════════════════════════════════════
  void _startRecordTimer() {
    _recordTimer?.cancel();
    _recordDuration = Duration.zero;
    _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _recordDuration =
            DateTime.now().difference(_recordStarted ?? DateTime.now());
      });
    });
  }

  void _stopRecordTimer() {
    _recordTimer?.cancel();
    _recordTimer = null;
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Future<void> _startVoiceRecord() async {
    if (_uploading || _recording || _voiceActive) return;
    _voiceActive = true;
    if (!_voiceRecorder.isSupported) {
      _voiceActive = false;
      _showError(tr(context, 'micro_unavailable_platform'));
      return;
    }
    final ok = await _voiceRecorder.start();
    if (!ok || !_voiceActive) {
      if (ok) _voiceRecorder.cancel();
      _voiceActive = false;
      if (ok) _showError(tr(context, 'micro_unavailable'));
      return;
    }
    if (!mounted) return;
    setState(() {
      _recording = true;
      _recordLocked = false;
      _vocalVueUnique = false;
      _recordStarted = DateTime.now();
    });
    _startRecordTimer();
    _typingDebounce?.cancel();
    _emitTyping(false); // pas de "écrit" pendant un vocal
    _emitRecording(true);
  }

  Future<void> _stopVoiceRecord({bool cancel = false}) async {
    _voiceActive = false;
    if (!_recording) return;
    _stopRecordTimer();
    // `_micHeld` remis à faux par précaution : la gestuelle a pu être
    // interrompue sans que onLongPressEnd ne se déclenche (verrouillage,
    // rebuild du composeur). Le laisser à vrai maintiendrait le micro agrandi.
    setState(() {
      _recording = false;
      _recordLocked = false;
      _micHeld = false;
      _recordDuration = Duration.zero;
    });
    _emitRecording(false);
    if (cancel) {
      _voiceRecorder.cancel();
      return;
    }
    final result = await _voiceRecorder.stop();
    if (result == null || result.bytes.isEmpty) return;
    final ext = kIsWeb ? "webm" : "m4a";
    final mime = kIsWeb ? "audio/webm" : "audio/mp4";
    /*
     * 🔴 LE VOCAL PASSE PAR LE MEME CHEMIN QUE LES AUTRES MEDIAS.
     *
     * Il court-circuitait le magasin d'envois : ni bulle provisoire, ni
     * progression, ni reessai — et, sans reseau, une simple alerte rouge et un
     * enregistrement PERDU. Or c'est le media qu'on ne peut justement pas
     * refaire : une photo se reprend, un message vocal se re-dit.
     *
     * Par cette voie il gagne tout d'un coup : la bulle qui attend, le depart
     * automatique au retour du reseau, et le reessai en cas de vrai refus.
     */
    await _lanceEnvoiMedias([
      MediaPickResult(
        bytes: Uint8List.fromList(result.bytes),
        fileName: "vocal-${DateTime.now().millisecondsSinceEpoch}.$ext",
        mimeType: mime,
        durationMs: result.durationMs,
      ),
    ], null, const [], _vocalVueUnique);
  }

  String _ext(String name) {
    final i = name.lastIndexOf(".");
    return i >= 0 ? name.substring(i + 1).toLowerCase() : "";
  }

  String _mimeFromName(String name) {
    switch (_ext(name)) {
      case "png":
        return "image/png";
      case "gif":
        return "image/gif";
      case "webp":
        return "image/webp";
      case "jpg":
      case "jpeg":
        return "image/jpeg";
      case "pdf":
        return "application/pdf";
      case "doc":
        return "application/msword";
      case "docx":
        return "application/vnd.openxmlformats-officedocument.wordprocessingml.document";
      case "xls":
        return "application/vnd.ms-excel";
      case "xlsx":
        return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
      case "ppt":
      case "pptx":
        return "application/vnd.ms-powerpoint";
      case "txt":
        return "text/plain";
      case "csv":
        return "text/csv";
      case "zip":
        return "application/zip";
      case "rar":
        return "application/vnd.rar";
      case "7z":
        return "application/x-7z-compressed";
      case "mp3":
        return "audio/mpeg";
      case "wav":
        return "audio/wav";
      case "mp4":
        return "video/mp4";
      case "mov":
        return "video/quicktime";
      default:
        return "application/octet-stream";
    }
  }

  Future<String> _freshToken() async {
    _token = await context.read<TokenStorage>().accessToken;
    return _token ?? '';
  }

  String _mediaUrl(MessageMedia m) => "$_baseUrl${m.url}?token=${_token ?? ''}";
  String _downloadUrl(MessageMedia m) =>
      "$_baseUrl${m.url}?download=1&token=${_token ?? ''}";

  Future<void> _download(MessageMedia m) async {
    final token = await _freshToken();
    final url = "$_baseUrl${m.url}?download=1&token=$token";
    final name = m.filename ?? "fichier-${m.id}";
    final path = await telechargerEnSuivant(url, name,
        idTransfert: "dl-${m.id}", ouvrirEnsuite: true);
    if (!mounted) return;
    if (path != null) {
      showAppSnackBar(tr(context, 'saved_to_alanya', {'nom': name}));
    } else {
      showAppSnackBar(tr(context, 'download_failed'));
    }
  }

  /// Ouvre un document / type sans lecteur intégré : télécharge dans le cache
  /// app (chemin réel, une seule fois) puis passe la main à l'OS (OpenFilex).
  Future<void> _openDocument(MessageMedia m) async {
    final token = await _freshToken();
    final url = "$_baseUrl${m.url}?download=1&token=$token";
    final name = m.filename ?? "fichier-${m.id}";
    showAppSnackBar(tr(context, 'opening'));
    final path = await downloadToCache(url, name);
    if (!mounted) return;
    if (path != null) {
      await openLocalFile(path);
    } else {
      showAppSnackBar(tr(context, 'open_file_failed'));
    }
  }

  // Collecte tous les médias image/vidéo de la conversation (ordre du fil) pour
  // la galerie navigable (swipe entre médias).
  /// Les médias du fil pour la galerie — en clair ET chiffrés, pour qu'on
  /// puisse glisser de l'un à l'autre (voir `mediasGalerie`).
  Future<List<ConvMediaItem>> _galleryItems() async {
    final token = await _freshToken();
    return mediasGalerie(_messages, baseUrl: _baseUrl, token: token);
  }

  // Ouvre la visionneuse navigable positionnée sur le média [mediaId].
  Future<void> _openGallery(String mediaId) async {
    final items = await _galleryItems();
    if (!mounted || items.isEmpty) return;
    var idx = items.indexWhere((it) => it.id == mediaId);
    if (idx < 0) idx = 0;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MediaGalleryViewer(items: items, initialIndex: idx),
    ));
  }

  Future<void> _openImageViewer(Message m) async =>
      _openGallery(m.media.first.id);

  Future<void> _openVideoViewer(Message m) async =>
      _openGallery(m.media.first.id);

  Future<void> _openPdfViewer(Message m) async {
    final token = await _freshToken();
    final media = m.media.first;
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PdfViewerScreen(
            pdfUrl: "$_baseUrl${media.url}?token=$token",
            downloadUrl: "$_baseUrl${media.url}?download=1&token=$token",
            filename: media.filename ?? "document-${media.id}.pdf")));
  }

  /// Amène le fil sur le dernier message.
  ///
  /// [immediat] sert à l'OUVERTURE de la conversation : on se pose en bas sans
  /// animation, et on recommence tant que le fond bouge encore.
  ///
  /// ⚠️ Une seule tentative ne suffit pas — c'est ce qui faisait ouvrir la
  /// conversation AU MILIEU du fil. `ListView.builder` construit ses éléments
  /// paresseusement : au premier frame, `maxScrollExtent` ne décrit que les
  /// quelques messages déjà bâtis, et on visait donc un fond provisoire. Le
  /// chargement des médias déplace ensuite le vrai fond une seconde fois.
  ///
  /// Sans animation à l'ouverture, volontairement : dérouler tout l'historique
  /// sous les yeux de l'utilisateur à chaque entrée n'apporte rien et donne
  /// l'impression que l'écran part tout seul.

  /// Amène le fil sur le dernier message.
  ///
  /// ✅ **Devenu trivial depuis que la liste est inversée** : le fond est le
  /// décalage **0**, une valeur connue d'avance et qui ne bouge jamais.
  ///
  /// Ce que cela remplace mérite d'être noté, car c'était la source d'une
  /// partie des sauts : l'ancienne version visait `maxScrollExtent`, qui
  /// GRANDIT à mesure que `ListView.builder` construit paresseusement ses
  /// éléments. Elle devait donc reposer le défilement image après image, en
  /// s'arrêtant « quand le fond cesse de bouger » — jusqu'à dix fois. Les
  /// traces du device montrent cette course en direct : `max` passe de 7592 à
  /// 7733 puis retombe à 7343 en moins d'une seconde, pendant que le
  /// défilement essaie de le rattraper. Plus rien de tout cela n'est
  /// nécessaire.
  void _scrollToBottom({bool immediat = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollCtrl.hasClients) return;
      // Loin dans l'historique : un saut, pas une animation de milliers de
      // points (même règle que Talky).
      if (immediat || _scrollCtrl.position.pixels > 2000) {
        _scrollCtrl.jumpTo(0);
        _syncEnBas();
      } else {
        _scrollCtrl
            .animateTo(0,
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOut)
            .whenComplete(_syncEnBas);
      }
    });
  }

  /*
   * 🔴 « LE SCROLL DÉRANGE ENCORE » (user, 18/10/2026).
   *
   * 🐛 TOUT MESSAGE D'AUTRUI RAMENAIT EN BAS — reçu en temps réel, par la
   * relève périodique ou déchiffré après coup — même quand on lisait plus haut,
   * ou qu'on parcourait les résultats d'une recherche. Comme WhatsApp (et
   * Talky, branche `coffrefort`) : on ne suit le fil que si l'on est DÉJÀ en
   * bas ; sinon, le bouton « ↓ » compte ce qui est arrivé.
   */
  /// Sous cette distance du bas, on est « au dernier message ».
  static const double _seuilBas = 150;

  /// Le lecteur est-il en bas ? Lu sur la position RÉELLE au moment de
  /// décider, jamais sur un état gardé : le clavier qui s'ouvre change la
  /// géométrie sans événement de défilement.
  bool get _estEnBasReel =>
      !_scrollCtrl.hasClients || _scrollCtrl.position.pixels <= _seuilBas;

  /// Ce que montre le bouton « ↓ » (faux = bouton visible).
  bool _enBas = true;

  /// Messages d'autrui arrivés pendant qu'on lisait plus haut.
  int _nouveauxEnBas = 0;

  /// Un saut vers un message est en cours : rien ne doit le contrarier.
  bool _sautEnCours = false;

  void _syncEnBas() {
    if (!mounted) return;
    final enBas = _estEnBasReel;
    if (enBas == _enBas && !(enBas && _nouveauxEnBas > 0)) return;
    setState(() {
      _enBas = enBas;
      if (enBas) _nouveauxEnBas = 0;
    });
  }

  /// Des messages viennent d'arriver : on descend si l'on était en bas,
  /// sinon on les compte sur le bouton « ↓ ».
  void _suivreSiEnBas({int arrives = 0}) {
    if (!_sautEnCours && _estEnBasReel) {
      _scrollToBottom();
    } else if (arrives > 0 && mounted) {
      setState(() => _nouveauxEnBas += arrives);
    }
  }

  /// Le bouton rond « ↓ », en bas à droite du fil, avec le nombre de
  /// nouveaux messages.
  Widget _boutonVersLeBas() {
    final n = _nouveauxEnBas;
    return Semantics(
      button: true,
      label: tr(context, 'newer'),
      child: Material(
        color: surfacesOf(context).surface,
        shape: const CircleBorder(),
        elevation: 3,
        shadowColor: Colors.black26,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => _scrollToBottom(),
          child: SizedBox(
            width: 42,
            height: 42,
            child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
              Icon(Icons.keyboard_arrow_down_rounded, color: _accent, size: 26),
              if (n > 0)
                Positioned(
                  top: -4,
                  right: -4,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 18),
                    height: 18,
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    decoration: BoxDecoration(
                      color: _accent,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    alignment: Alignment.center,
                    child: Text(n > 99 ? '99+' : '$n',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700)),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  void _showError(String m) => showAppSnackBar(m);

  // ══════════════════════════════════════════════
  // DELETE / FORWARD / OPTIONS
  // ══════════════════════════════════════════════
  Future<void> _deleteMessage(Message m) async {
    // Vingt-quatre heures pour supprimer pour tous (décision du user,
    // 07/10/2026) ; « pour moi » reste possible sans délai.
    final canDeleteForAll = m.senderId == _myId &&
        !m.isDeleted &&
        peutEncoreSupprimerPourTous(m.createdAt);
    final scope = await _showDeleteDialog(canDeleteForAll);
    if (scope == null || !mounted) return;
    // Toujours confirmer une suppression (demande du user, 27/11/2026) : le
    // choix « pour moi / pour tous » ne suffisait pas, un appui la lançait.
    final pourMoi = scope == "me";
    final oui = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(ctx, pourMoi ? 'suppr_msg_moi_q' : 'suppr_msg_tous_q')),
        content: Text(tr(ctx, pourMoi ? 'suppr_msg_moi_d' : 'suppr_msg_tous_d')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr(ctx, 'cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr(ctx, 'delete'),
                  style: TextStyle(color: dangerOf(ctx)))),
        ],
      ),
    );
    if (oui != true || !mounted) return;
    final rt = context.read<RealtimeClient>();
    try {
      if (rt.connected) {
        if (scope == "everyone") _suppressionsEnAttente[m.id] = m;
        rt.deleteMessage(m.id, scope: scope);
      } else {
        await context
            .read<ChatRepository>()
            .deleteMessage(widget.convId, m.id, scope: scope);
      }
      if (!mounted) return;
      setState(() {
        if (scope == "me") {
          _messages = _messages.where((msg) => msg.id != m.id).toList();
        } else {
          _messages = _messages
              .map((msg) => msg.id == m.id
                  ? Message(
                      id: m.id,
                      chiffre: m.chiffre,
                      vueUnique: m.vueUnique,
                      vueUniqueOuverte: m.vueUniqueOuverte,
                      vueUniqueEffacee: m.vueUniqueEffacee,
                      mediaChiffre: m.mediaChiffre,
                      convId: m.convId,
                      senderId: m.senderId,
                      content: null,
                      type: m.type,
                      status: m.status,
                      replyToId: m.replyToId,
                      replyTo: m.replyTo,
                      statutCite: m.statutCite,
                      deletedAt: DateTime.now(),
                      media: const [],
                      createdAt: m.createdAt)
                  : msg)
              .toList();
        }
      });
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError(tr(context, 'send_failed'));
    }
  }

  Future<String?> _showDeleteDialog(bool canDeleteForAll) {
    return showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                  leading: Icon(Icons.delete_outline, color: _iconNeutral),
                  title: Text(tr(context, 'delete_for_me')),
                  onTap: () => Navigator.pop(ctx, "me")),
              if (canDeleteForAll)
                ListTile(
                    leading: Icon(Icons.delete_forever, color: _danger),
                    title: Text(tr(context, 'delete_for_everyone')),
                    onTap: () => Navigator.pop(ctx, "everyone")),
            ])));
  }

  /// Un document SENSIBLE.
  ///
  /// * 18/10/2026 : ni transfert, ni partage, ni enregistrement.
  /// * 22/10/2026 : tout est permis, en copie SIGNÉE à mon nom.
  /// * 24/10/2026 (user) : le partage et le transfert sont de nouveau
  ///   BLOQUÉS ; seul l'enregistrement reste, en copie signée
  ///   (`SortieDocumentSensible`), noté par le serveur.
  bool _estSensible(Message m) => m.mediaChiffre?.sensible == true;

  /// L'Alanya ID de qui a envoyé [m], écrit dans une copie signée — SEULEMENT
  /// quand c'est moi. 🔴 26/10/2026 (user) : la copie du destinataire ne porte
  /// plus l'Alanya ID de l'expéditeur, ni à l'écran ni dans les métadonnées
  /// (comme le web).
  String? _alanyaIdExpediteur(Message m) {
    final moi = context.read<AuthController>().user;
    return m.senderId == moi?.id ? moi?.publicNumber : null;
  }

  /// Le fichier EN CLAIR d'un média chiffré (cache, ou déchiffré à la volée).
  Future<File> _clairChiffre(Message m) => OuvertureMediaChiffre.ouvrir(
        m.mediaChiffre!,
        baseUrl: _baseUrl,
        token: _token,
        jeton: fournisseurJeton(context),
      );

  /// Enregistre la copie SIGNÉE d'un document sensible (22/10/2026).
  Future<void> _enregistrerSensible(Message m) async {
    final sortie = SortieDocumentSensible.de(context);
    final expediteur = _alanyaIdExpediteur(m);
    final echec = tr(context, 'download_failed');
    final nonSignee = tr(context, 'sens_copie_non_signee');
    try {
      final clair = await _clairChiffre(m);
      final r = await sortie.enregistrer(
        clair: clair,
        d: m.mediaChiffre!,
        convId: widget.convId,
        expediteurId: expediteur,
      );
      if (!mounted) return;
      if (r.chemin == null) {
        showAppSnackBar(echec);
      } else if (!r.copie.signee) {
        showAppSnackBar(nonSignee);
      } else {
        showAppSnackBar(tr(context, 'saved_to_alanya', {'nom': r.copie.nom}));
      }
    } catch (_) {
      showAppSnackBar(echec);
    }
  }

  Future<void> _forwardMessage(Message m) async {
    if (_estSensible(m)) {
      showAppSnackBar(tr(context, 'sens_pas_partage'));
      return;
    }
    final conversations =
        await context.read<ChatRepository>().listConversations();
    if (!mounted) return;
    final picked = <String>{};
    await showModalBottomSheet<Set<String>>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => _ForwardPicker(
            /*
             * ⚠️ UN TEXTE N'ENTRE PAS EN CLAIR DANS UN FIL CHIFFRÉ : le serveur
             * le refuse (`CONVERSATION_CHIFFREE`), et cet écran annoncerait
             * pourtant « transféré ». On écarte donc ces fils d'avance. Un
             * média sans légende, lui, peut y aller — il n'est pas chiffré.
             */
            // Tous les fils, chiffrés compris : ce qui ne peut pas passer par
            // le serveur passe par l'appareil (`transfert_appareil.dart`).
            conversations:
                conversations.where((c) => c.id != widget.convId).toList(),
            title: tr(context, 'forward_to'))).then((result) {
      if (result != null) picked.addAll(result);
    });
    if (picked.isEmpty || !mounted) return;
    final cibles = [for (final c in conversations) if (picked.contains(c.id)) c];
    final parLeServeur = [
      for (final c in cibles)
        if (!transfertParLAppareil(m,
            sourceChiffree: _filChiffre, cibleChiffree: c.e2eeActif))
          c.id,
    ];
    final parLAppareil = [
      for (final c in cibles)
        if (!parLeServeur.contains(c.id)) c,
    ];
    final rt = context.read<RealtimeClient>();
    final chat = context.read<ChatRepository>();
    final medias = context.read<MediaRepository>();
    final pile = context.e2ee;
    final moi = _myId ?? '';
    final erreurGenerique = tr(context, 'send_failed');
    final reussi = tr(context, 'forwarded_success');
    var echecs = 0;
    try {
      if (parLeServeur.isNotEmpty) {
        if (rt.connected) {
          rt.forwardMessage(m.id, parLeServeur);
        } else {
          await chat.forwardMessage(widget.convId, m.id, parLeServeur);
        }
      }
    } on ApiException catch (e) {
      _showError(e.message);
      return;
    } catch (_) {
      _showError(erreurGenerique);
      return;
    }
    // Le fichier n'est lu (déchiffré ou téléchargé) qu'une fois, quel que
    // soit le nombre de fils chiffrés visés.
    FichierEnClair? fichier;
    for (final c in parLAppareil) {
      try {
        await transfererDepuisLAppareil(
          m: m,
          cible: c,
          moi: moi,
          pile: pile,
          chat: chat,
          medias: medias,
          fichierDuMedia: () async => fichier ??= await _fichierEnClair(m),
        );
      } catch (_) {
        echecs++;
      }
    }
    if (!mounted) return;
    if (echecs == 0) {
      showAppSnackBar(reussi);
    } else {
      _showError('$erreurGenerique ($echecs/${cibles.length})');
    }
  }

  /// PARTAGER UN MESSAGE VERS UNE AUTRE APPLICATION (07/10/2026, demande du
  /// user) : la feuille de partage d'Android — WhatsApp, Gmail… et, en haut,
  /// les conversations Alanya récentes.
  ///
  /// ⚠️ C'EST LE CLAIR QUI SORT : le texte déchiffré, le fichier déchiffré.
  /// C'est le geste demandé — l'utilisateur choisit de faire sortir ce message
  /// du chiffrement de bout en bout, comme une capture d'écran.
  Future<void> _partagerMessage(Message m) async {
    if (_estSensible(m)) {
      showAppSnackBar(tr(context, 'sens_pas_partage'));
      return;
    }
    final erreur = tr(context, 'send_failed');
    try {
      final aUnMedia = m.mediaChiffre != null || m.media.isNotEmpty;
      if (!aUnMedia) {
        await SharePlus.instance.share(ShareParams(text: _texteAPartager(m)));
        return;
      }
      final f = await _fichierEnClair(m);
      final dossier = await getTemporaryDirectory();
      final chemin =
          '${dossier.path}/partage_${DateTime.now().millisecondsSinceEpoch}_${f.nom}';
      // Copié de fichier à fichier : relire une grosse vidéo en mémoire pour
      // la réécrire fermait l'application (21/11/2026).
      await File(f.chemin).copy(chemin);
      final legende = (m.content ?? '').trim();
      await SharePlus.instance.share(ShareParams(
        files: [XFile(chemin, mimeType: f.mime)],
        text: legende.isEmpty ? null : legende,
      ));
    } catch (_) {
      if (mounted) _showError(erreur);
    }
  }

  /// Ce qu'un message dit, en texte lisible hors d'Alanya : un contact devient
  /// son nom et ses numéros, une position un lien de carte.
  String _texteAPartager(Message m) {
    final contenu = m.content ?? '';
    if (m.type == 'CONTACT') {
      final contacts = contactsDepuisContenu(contenu) ?? const <SharedContact>[];
      return contacts
          .map((c) => [c.name ?? '', ...c.phones].where((x) => x.isNotEmpty).join('\n'))
          .join('\n\n');
    }
    if (m.type == 'LOCATION') {
      final p = positionDepuisContenu(contenu);
      if (p != null) {
        final nom = (p.label ?? '').trim();
        return '${nom.isEmpty ? '' : '$nom\n'}https://maps.google.com/?q=${p.lat},${p.lng}';
      }
    }
    // Un sticker hors d'Alanya : son libellé, jamais sa charge JSON.
    if (m.type == 'STICKER') return apercuMessage('STICKER', contenu);
    return sansMarqueursWhatsApp(contenu);
  }

  /// Le fichier EN CLAIR d'un message, pour le renvoyer d'ici : déchiffré
  /// (média chiffré, clair en cache ou téléchargé), ou téléchargé. Rendu par
  /// son CHEMIN, jamais lu en entier ici (voir [FichierEnClair]).
  Future<FichierEnClair> _fichierEnClair(Message m) async {
    final d = m.mediaChiffre;
    if (d != null) {
      final f = await OuvertureMediaChiffre.ouvrir(
        d,
        baseUrl: _baseUrl,
        token: _token,
        jeton: fournisseurJeton(context),
      );
      return (
        chemin: f.path,
        nom: nomPourEnregistrer(d),
        mime: d.mime,
        dureeMs: d.dureeMs,
      );
    }
    final media = m.media.first;
    final nom = (media.filename ?? '').isNotEmpty
        ? media.filename!
        : 'Alanya_${DateTime.now().millisecondsSinceEpoch}';
    final chemin = await downloadToCache(
        '$_baseUrl${media.url}?token=$_token', 'fwd_${media.id}_$nom');
    if (chemin == null) throw StateError('Téléchargement impossible');
    return (
      chemin: chemin,
      nom: nom,
      mime: media.mimeType,
      dureeMs: media.durationMs,
    );
  }

  static const List<String> _reactionEmojis = [
    "👍",
    "❤️",
    "😂",
    "😮",
    "😢",
    "🙏"
  ];

  /// Envoie une réaction et l'applique en optimiste (le serveur rediffuse aussi).
  void _react(Message m, String emoji) {
    final myId = _myId;
    if (myId == null || myId.isEmpty) return;
    context.read<RealtimeClient>().sendReaction(widget.convId, m.id, emoji);
    setState(() {
      final mine = m.reactions.where((r) => r.userId == myId).toList();
      final had = mine.isNotEmpty && mine.first.emoji == emoji;
      final updated = m.reactions.where((r) => r.userId != myId).toList();
      if (!had) updated.add(MessageReaction(userId: myId, emoji: emoji));
      m.reactions = updated;
    });
  }

  String? _myReactionOn(Message m) {
    for (final r in m.reactions) {
      if (r.userId == _myId) return r.emoji;
    }
    return null;
  }

  // Appui long façon WhatsApp : sélectionne le message (header contextuel) et
  // affiche une bulle de réactions flottante et animée au-dessus du message.
  void _openMessageActions(Message m) {
    if (m.isDeleted) {
      _showMessageOptions(m); // message supprimé → menu minimal (repli)
      return;
    }
    final ctx = _messageKeys[m.id]?.currentContext;
    final box = ctx?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) {
      _showMessageOptions(m); // repli si on ne peut pas positionner la bulle
      return;
    }
    final rect = box.localToGlobal(Offset.zero) & box.size;
    _clearSelection();
    setState(() => _selectedMessageId = m.id);
    final overlay = OverlayEntry(
      builder: (_) => _ReactionBarrier(
        anchor: rect,
        mine: m.senderId == _myId,
        emojis: _reactionEmojis,
        myEmoji: _myReactionOn(m),
        onSelect: (e) {
          _clearSelection();
          _react(m, e);
        },
        onDismiss: _clearSelection,
      ),
    );
    _actionsOverlay = overlay;
    Overlay.of(context).insert(overlay);
  }

  void _clearSelection() {
    _actionsOverlay?.remove();
    _actionsOverlay = null;
    if (mounted && _selectedMessageId != null) {
      setState(() => _selectedMessageId = null);
    }
  }

  // Infos du message : qui a lu (accusés dérivés de lastReadAt), + en attente.
  void _showMessageInfo(Message m) {
    final repo = context.read<ChatRepository>();
    showModalBottomSheet(
      context: context,
      builder: (ctx) => FutureBuilder<Map<String, dynamic>>(
        future: repo.getMessageInfo(widget.convId, m.id),
        builder: (fctx, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const SizedBox(
                height: 160, child: Center(child: CircularProgressIndicator()));
          }
          if (snap.hasError || snap.data == null) {
            return SizedBox(
                height: 120, child: Center(child: Text(tr(fctx, 'infos_unavailable'))));
          }
          final members = ((snap.data!["members"] as List?) ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          /*
           * 🔁 TROIS ÉTATS ET UNE BARRE (14/11/2026, comme l'application de
           * référence) : lu, reçu sans être lu, pas encore reçu.
           *
           * « Reçu » vient du serveur (`received`) : le membre s'est connecté
           * depuis l'envoi. Un serveur plus ancien ne l'envoie pas — on garde
           * alors les deux états d'avant (lu / en attente).
           */
          final readList = members.where((x) => x["read"] == true).toList();
          final nonLus = members.where((x) => x["read"] != true).toList();
          final saitRecu = members.any((x) => x.containsKey("received"));
          final recus = saitRecu ? nonLus.where((x) => x["received"] == true).toList() : const <Map<String, dynamic>>[];
          final pasRecus = saitRecu ? nonLus.where((x) => x["received"] != true).toList() : nonLus;
          final total = members.length;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(fctx).size.height * 0.75),
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(tr(fctx, 'message_infos'),
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 16)),
                  ),
                  if (total > 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: SizedBox(
                            height: 8,
                            child: Row(children: [
                              if (readList.isNotEmpty)
                                Expanded(flex: readList.length, child: Container(color: AlanyaColors.tickRead)),
                              if (recus.isNotEmpty)
                                Expanded(flex: recus.length, child: Container(color: _mutedIcon)),
                              if (pasRecus.isNotEmpty)
                                Expanded(
                                    flex: pasRecus.length,
                                    child: Container(color: _mutedIcon.withValues(alpha: 0.25))),
                            ]),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                            tr(fctx, 'info_lus_sur',
                                {'n': '${readList.length}', 'total': '$total'}),
                            style: TextStyle(fontSize: 12, color: _muted)),
                      ]),
                    ),
                  const Divider(height: 1),
                  _infoSection(Icons.done_all, AlanyaColors.tickRead,
                      tr(fctx, 'read_label'), readList),
                  _infoSection(Icons.done_all, _mutedIcon, tr(fctx, 'info_recu'), recus),
                  _infoSection(Icons.done, _mutedIcon,
                      tr(fctx, saitRecu ? 'info_pas_recu' : 'pending_label'), pasRecus),
                  if (total == 0)
                    Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(tr(fctx, 'no_recipient'))),
                  const SizedBox(height: 8),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _infoSection(IconData icon, Color color, String title,
      List<Map<String, dynamic>> list) {
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
        child: Row(children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Text(tr(context, 'selection_title', {'titre': title, 'n': '${list.length}'}),
              style: TextStyle(fontWeight: FontWeight.w600, color: color)),
        ]),
      ),
      ...list.map((x) {
        final readAtStr = x["readAt"] as String?;
        final when = readAtStr != null ? _readAtLabel(readAtStr) : null;
        final nom = (x["name"] as String?) ?? "";
        return ListTile(
          dense: true,
          // La photo du membre quand le serveur la donne (14/11/2026).
          leading: AvatarCircle(name: nom, avatarUrl: x["avatarUrl"] as String?, radius: 16),
          title: Text(nom),
          trailing: when != null
              ? Text(when, style: TextStyle(fontSize: 12, color: _muted))
              : null,
        );
      }),
    ]);
  }

  String _readAtLabel(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return "";
    return _time(dt.toLocal());
  }

  Future<void> _loadDisappearing() async {
    final repo = context.read<ChatRepository>();
    final copie = await repo.getDisappearingEnCache(widget.convId);
    if (copie != null && mounted) setState(() => _disappearingSeconds = copie);
    try {
      final s = await repo.getDisappearing(widget.convId);
      if (mounted) setState(() => _disappearingSeconds = s);
    } catch (_) {}
  }

  Map<int, String> get _disappearingOptions => {
    0: tr(context, 'disappearing_off'),
    86400: tr(context, 'duration_24h'),
    604800: tr(context, 'duration_7d'),
    7776000: tr(context, 'duration_90d'),
  };

  String _disappearingLabel(int s) =>
      _disappearingOptions[s] ?? tr(context, 'custom_word');

  void _setDisappearing(int seconds) {
    setState(() => _disappearingSeconds = seconds);
    final rt = context.read<RealtimeClient>();
    if (rt.connected) {
      rt.setDisappearing(widget.convId, seconds);
    } else {
      context
          .read<ChatRepository>()
          .setDisappearing(widget.convId, seconds)
          .catchError((_) {});
    }
  }

  void _showDisappearingDialog() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              const Icon(Icons.timer_outlined, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(tr(context, 'ephemeral_title'),
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 16)),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              tr(context, 'ephemeral_body'),
              style: TextStyle(fontSize: 13, color: _muted),
            ),
          ),
          const Divider(height: 1),
          ..._disappearingOptions.entries.map((e) {
            final selected = e.key == _disappearingSeconds;
            return ListTile(
              title: Text(e.value),
              trailing: selected ? Icon(Icons.check, color: _accent) : null,
              onTap: () {
                Navigator.pop(ctx);
                _setDisappearing(e.key);
              },
            );
          }),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  Future<void> _loadPinned() async {
    final repo = context.read<ChatRepository>();
    final copie = await repo.getPinnedEnCache(widget.convId);
    if (copie != null && mounted) {
      setState(() => _pinnedMessageId = copie["pinnedMessageId"] as String?);
    }
    try {
      final data = await repo.getPinned(widget.convId);
      if (!mounted) return;
      setState(() => _pinnedMessageId = data["pinnedMessageId"] as String?);
    } catch (_) {}
  }

  // Épingle / détache un message pour toute la conversation.
  void _togglePin(Message m) {
    final newPinned = _pinnedMessageId == m.id ? null : m.id;
    setState(() => _pinnedMessageId = newPinned);
    final rt = context.read<RealtimeClient>();
    if (rt.connected) {
      rt.pinMessage(widget.convId, newPinned);
    } else {
      context
          .read<ChatRepository>()
          .pinMessage(widget.convId, newPinned)
          .catchError((_) {});
    }
  }

  String _pinnedPreviewText(Message m) {
    if (m.isDeleted) return tr(context, 'ai_message_deleted');
    // Même raison que pour la citation d'une réponse : le bandeau ne montre
    // qu'une ligne, et la charge d'un message structuré est du JSON.
    return apercuMessage(
      m.type,
      m.content,
      nomFichier: m.media.isNotEmpty ? m.media.first.filename : null,
      nettoyerTexte: sansMarqueursWhatsApp,
    );
  }

  Widget _pinnedBanner() {
    final id = _pinnedMessageId;
    if (id == null) return const SizedBox.shrink();
    Message? pm;
    for (final m in _messages) {
      if (m.id == id) {
        pm = m;
        break;
      }
    }
    final preview = pm == null ? "Appuyez pour voir" : _pinnedPreviewText(pm);
    return Material(
      color: _composerBg,
      child: InkWell(
        onTap: () => _scrollToMessage(id),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: _hairline)),
          ),
          child: Row(children: [
            Icon(Icons.push_pin, size: 18, color: _accent),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr(context, 'pinned_message'),
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _accent)),
                  Text(preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: _muted)),
                ],
              ),
            ),
            IconButton(
              tooltip: tr(context, 'unpin_action'),
              icon: Icon(Icons.close, size: 20, color: _muted45),
              onPressed: () {
                setState(() => _pinnedMessageId = null);
                final rt = context.read<RealtimeClient>();
                if (rt.connected) {
                  rt.pinMessage(widget.convId, null);
                } else {
                  context
                      .read<ChatRepository>()
                      .pinMessage(widget.convId, null)
                      .catchError((_) {});
                }
              },
            ),
          ]),
        ),
      ),
    );
  }

  // Bascule le favori (étoile) — optimiste, rollback si l'API échoue.
  void _toggleStar(Message m) {
    final newVal = !m.starred;
    setState(() => m.starred = newVal);
    context
        .read<ChatRepository>()
        .toggleStar(widget.convId, m.id, newVal)
        .catchError((_) {
      if (mounted) setState(() => m.starred = !newVal);
    });
  }

  Widget _reactionPickerRow(Message m, BuildContext ctx) {
    final mine = m.reactions.where((r) => r.userId == _myId).toList();
    final myEmoji = mine.isNotEmpty ? mine.first.emoji : null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: _reactionEmojis.map((e) {
          final selected = e == myEmoji;
          return InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: () {
              Navigator.pop(ctx);
              _react(m, e);
            },
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected
                    ? themed(context,
                            light: AlanyaColors.terracotta,
                            dark: AlanyaColors.terracottaNuit)
                        .withValues(alpha: 0.18)
                    : Colors.transparent,
              ),
              child: Text(e, style: const TextStyle(fontSize: 26)),
            ),
          );
        }).toList(),
      ),
    );
  }

  void _showMessageOptions(Message m) {
    showModalBottomSheet(
        context: context,
        builder: (ctx) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (!m.isDeleted) _reactionPickerRow(m, ctx),
              if (!m.isDeleted) const Divider(height: 1),
              if (!m.isDeleted) ...[
                if (_peutReessayer(m))
                  ListTile(
                      leading: const Icon(Icons.refresh, color: Colors.redAccent),
                      title: Text(tr(context, 'retry')),
                      onTap: () {
                        Navigator.pop(ctx);
                        _reessayerTexteChiffre(m);
                      }),
                ListTile(
                    leading: Icon(Icons.reply, color: _accent),
                    title: Text(tr(context, 'reply')),
                    onTap: () {
                      Navigator.pop(ctx);
                      _setReplyTo(m);
                    }),
                if (_peutModifier(m))
                  ListTile(
                      leading: Icon(Icons.edit_outlined, color: _positive),
                      title: Text(tr(context, 'edit')),
                      onTap: () {
                        Navigator.pop(ctx);
                        _startEdit(m);
                      }),
                if (_peutTransferer(m))
                  ListTile(
                      leading: Icon(Icons.forward, color: _positive),
                      title: Text(tr(context, 'forward')),
                      onTap: () {
                        Navigator.pop(ctx);
                        _forwardMessage(m);
                      }),
                if (_peutTransferer(m))
                  ListTile(
                      leading: Icon(Icons.share_outlined, color: _positive),
                      title: Text(tr(context, 'share')),
                      onTap: () {
                        Navigator.pop(ctx);
                        _partagerMessage(m);
                      }),
                // SIGNALER (18/11/2026, exigence du Play Store) : le message
                // d'un autre, déjà enregistré par le serveur.
                if (m.senderId != _myId && !m.id.startsWith('tmp-'))
                  ListTile(
                      leading: Icon(Icons.flag_outlined, color: Theme.of(context).colorScheme.error),
                      title: Text(tr(context, 'sig_signaler')),
                      onTap: () {
                        Navigator.pop(ctx);
                        SignalementSheet.ouvrir(
                          context,
                          SignalerMessage(
                            messageId: m.id,
                            chiffre: m.chiffre,
                            extrait: m.type == 'STICKER' ? null : m.content,
                            auteurNumero: widget.isGroup
                                ? _numerosMembres[m.senderId]
                                : widget.otherPublicNumber,
                          ),
                        );
                      }),
                // Un sticker n'a pas de texte à copier : sa charge est du JSON.
                if (m.type != 'STICKER')
                ListTile(
                    leading: Icon(Icons.copy, color: _iconNeutral),
                    title: Text(tr(context, 'copy')),
                    onTap: () {
                      Navigator.pop(ctx);
                      if (m.content != null) {
                        Clipboard.setData(ClipboardData(text: m.content!));
                        showAppSnackBar(tr(context, 'copied'));
                      }
                    }),
              ],
              if (!m.isDeleted &&
                  m.media.isNotEmpty &&
                  !m.vueUnique &&
                  // Enregistrer un fichier chiffré donnerait des octets illisibles.
                  !m.media.first.chiffre)
                ListTile(
                    leading: Icon(Icons.download_outlined, color: _iconNeutral),
                    title: Text(tr(context, 'save')),
                    onTap: () {
                      Navigator.pop(ctx);
                      _download(m.media.first);
                    }),
              // Un document sensible s'enregistre en copie signée (22/10/2026).
              // Impression interdite : il ne sort pas (29/12/2026).
              if (!m.isDeleted &&
                  _estSensible(m) &&
                  !SortieDocumentSensible.interdite(m.mediaChiffre!))
                ListTile(
                    leading: Icon(Icons.download_outlined, color: _iconNeutral),
                    title: Text(tr(context, 'save')),
                    onTap: () {
                      Navigator.pop(ctx);
                      _enregistrerSensible(m);
                    }),
              ListTile(
                  leading: Icon(
                      m.isDeleted ? Icons.delete_outline : Icons.delete,
                      color: _danger),
                  title: Text(tr(context, 'delete')),
                  onTap: () {
                    Navigator.pop(ctx);
                    _deleteMessage(m);
                  }),
            ])));
  }

  Future<void> _startCall(String type) async {
    final cc = context.read<CallController>();
    try {
      // L'écran s'ouvre AVANT la réponse du serveur (06/11/2026).
      await lancerAppelSortant(
        cc,
        type: type,
        titre: widget.title,
        avatarUrl: widget.isGroup ? null : widget.avatarUrl,
        conversation: () async => widget.convId,
      );
    } catch (e) {
      if (!mounted) return;
      // Le message vient de `messageErreurAppel`, partagé avec le clavier et la
      // fiche de contact. Ici manquait la clause `on ApiException` : appeler
      // quelqu'un déjà en ligne affichait « vérifie ta connexion » au lieu du
      // « Le correspondant est déjà en appel » que le serveur renvoyait.
      _showError(messageErreurAppel(e, context: context));
    }
  }

  /// Réglages ▸ Traduction, ouvert depuis la conversation.
  ///
  /// Au retour, la passe automatique reprend : une langue qu'on vient
  /// d'installer, ou la traduction automatique qu'on vient d'activer, doit se
  /// voir tout de suite sur les messages déjà affichés — sans attendre le
  /// prochain message reçu. La passe ne télécharge rien et saute ce qui est
  /// déjà traduit.
  Future<void> _openTranslation() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const TranslationScreen()));
    if (!mounted) return;
    _traduitAutomatiquement();
  }

  // ══════════════════════════════════════════════
  // APPBAR
  // ══════════════════════════════════════════════


  /// Sous-titre de l'en-tête d'un groupe (14/11/2026, comme l'application de
  /// référence) : « Ana écrit… » pendant qu'un membre écrit, sinon les noms
  /// des membres, moi exclu. Repli sur « N membres » tant qu'ils sont inconnus.
  Widget _sousTitreGroupe() {
    final ecrit = _nomActif(_ecrivent);
    if (ecrit != null) {
      return Text('${tr(context, 'typing_name_hint', {'nom': ecrit})}…',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: 11, fontWeight: FontWeight.w600, color: _positive));
    }
    final source = _membresCharges.isNotEmpty ? _membresCharges : widget.memberNames;
    final noms = [
      for (final e in source.entries)
        if (e.key != _myId && e.value.trim().isNotEmpty) e.value.trim(),
    ];
    return Text(
        noms.isEmpty
            ? trN(context, 'grp_members', widget.memberNames.length)
            : noms.join(', '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11, color: _onAppBarSub));
  }

  PreferredSizeWidget _whatsappAppBar() {
    return AppBar(
      backgroundColor: _appBarBg,
      foregroundColor: _onAppBar,
      leadingWidth: 40,
      titleSpacing: 0,
      title: InkWell(
        onTap: widget.isGroup ? _openGroupInfo : _openContactInfo,
        child: Row(children: [
          GestureDetector(
              onTap: _openAvatarViewer,
              child: AvatarCircle(
                  name: widget.title,
                  avatarUrl: widget.avatarUrl,
                  radius: 18,
                  backgroundColor: Colors.white24)),
          const SizedBox(width: 10),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                Row(children: [
                  Flexible(
                    child: Text(widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                  if (_badgeAffiche != null)
                    BadgeCompteWidget(_badgeAffiche!, taille: 17),
                ]),
                if (widget.isGroup)
                  _sousTitreGroupe()
                else
                  // Présence LIVE : lit le PresenceStore (mis à jour par les events WS
                  // `presence`), avec repli sur les données REST passées au widget.
                  Consumer<PresenceStore>(builder: (ctx, presence, _) {
                    final uid = widget.otherUserId;
                    final online =
                        (uid != null ? presence.isOnline(uid) : null) ??
                            (widget.otherIsOnline == 1);
                    final ls = (uid != null ? presence.lastSeen(uid) : null) ??
                        widget.otherLastSeen;
                    String? sub;
                    if (online) {
                      // Traduit (21/11/2026) : « en ligne » restait en français
                      // sur un téléphone réglé dans une autre langue.
                      sub = tr(context, 'presence_online');
                    } else if (ls != null) {
                      sub = _lastSeenLabel(ls);
                    } else if (widget.otherStatusMsg?.isNotEmpty == true) {
                      sub = widget.otherStatusMsg;
                    }
                    if (sub == null) return const SizedBox.shrink();
                    // Modèle Nuit : la présence est le seul accent chaud de l'en-tête.
                    return Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11,
                            color: _dark
                                ? AlanyaColors.terracottaNuitLight
                                : Colors.white70));
                  }),
              ])),
        ]),
      ),
      actions: [
        /*
         * ⚠️ PAS DE BOUCLIER DANS LA BARRE — décision du user, 26/09/2026.
         *
         * La barre est déjà pleine, et le chiffrement n est pas un GESTE qu on
         * refait : c est un état qu on CONSULTE. Sa place est dans les infos du
         * contact, avec le code de sécurité — là où l on va déjà chercher ce
         * qui concerne la personne.
         */
        // Avec une personne, la place de la loupe revient à la traduction :
        // la recherche descend dans le menu ⋮ plus bas, elle n'est pas perdue.
        // Un groupe garde sa loupe — il n'a pas les deux boutons d'appel, la
        // barre y a de la place.
        if (widget.isGroup)
          IconButton(
              tooltip: tr(context, 'search'),
              icon: const Icon(Icons.search),
              onPressed: _openSearch)
        else ...[
          // Chez le compte officiel, pas de traduction (21/11/2026, demande du
          // user) : la loupe prend sa place, comme dans un groupe.
          if (_officiel)
            IconButton(
                tooltip: tr(context, 'search'),
                icon: const Icon(Icons.search),
                onPressed: _openSearch)
          else
            IconButton(
                tooltip: tr(context, 'translated'),
                icon: const Icon(Icons.translate),
                onPressed: _openTranslation),
          // Le compte officiel ne décroche jamais : pas de bouton d'appel.
          // Réservée par un autre appareil du compte : lui seul appelle et
          // reçoit les appels de ce correspondant (le serveur refuserait).
          if (!_officiel && !_reserveeAilleurs) ...[
            IconButton(
                tooltip: tr(context, 'video_call'),
                icon: const Icon(Icons.videocam),
                onPressed: () => _startCall("VIDEO")),
            IconButton(
                tooltip: tr(context, 'audio_call'),
                icon: const Icon(Icons.call),
                onPressed: () => _startCall("AUDIO")),
          ],
        ],
        PopupMenuButton<String>(
          tooltip: tr(context, 'more'),
          icon: const Icon(Icons.more_vert),
          onSelected: (v) {
            if (v == 'search') _openSearch();
            if (v == 'disappearing') _showDisappearingDialog();
            if (v == 'reserver') _basculerVerrou();
          },
          itemBuilder: (_) => [
            // Réserver ou rendre la main : comptes d'entreprise seulement.
            // Celui qui a la main garde l'entrée, pour pouvoir la rendre.
            if ((_reservable || _parMoi) && !_reserveeAilleurs)
              PopupMenuItem(
                value: 'reserver',
                enabled: !_verrouEnCours,
                child: Row(children: [
                  Icon(_parMoi ? Icons.lock_open : Icons.lock_outline,
                      size: 20, color: _accent),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Text(tr(context,
                          _parMoi ? 'conv_rendre_main' : 'conv_reserver'))),
                ]),
              ),
            if (!widget.isGroup)
              PopupMenuItem(
                value: 'search',
                child: Row(
                  children: [
                    Icon(Icons.search, size: 20, color: _accent),
                    const SizedBox(width: 12),
                    Expanded(child: Text(tr(context, 'search'))),
                  ],
                ),
              ),
            PopupMenuItem(
              value: 'disappearing',
              child: Row(children: [
                Icon(
                    _disappearingSeconds > 0
                        ? Icons.timer
                        : Icons.timer_outlined,
                    size: 20,
                    color: _accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(_disappearingSeconds > 0
                      ? tr(context, 'ephemeral_active', {'duree': _disappearingLabel(_disappearingSeconds)})
                      : tr(context, 'ephemeral_title')),
                ),
              ]),
            ),
          ],
        ),
      ],
    );
  }

  // AppBar de recherche dans la conversation (loupe → ce mode).
  PreferredSizeWidget _searchAppBar() {
    final total = _searchResultIds.length;
    final pos = total == 0 ? 0 : _searchIndex + 1;
    final hasQuery = _searchCtrl.text.trim().isNotEmpty;
    return AppBar(
      backgroundColor: _appBarBg,
      foregroundColor: _onAppBar,
      titleSpacing: 0,
      leading: IconButton(
          icon: const Icon(Icons.arrow_back), onPressed: _closeSearch),
      title: TextField(
        controller: _searchCtrl,
        autofocus: true,
        style: TextStyle(color: _onAppBar, fontSize: 16),
        cursorColor: _onAppBar,
        textInputAction: TextInputAction.search,
        onChanged: _onSearchChanged,
        // Le thème remplit tous les champs en blanc : ici, sur la barre, le
        // texte est clair — sans fond ni bordure, sinon blanc sur blanc.
        decoration: InputDecoration(
          hintText: tr(context, 'search_hint_dots'),
          hintStyle: TextStyle(color: _onAppBarSub),
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: EdgeInsets.zero,
        ),
      ),
      actions: [
        if (_searchLoading)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(_onAppBar)),
              ),
            ),
          )
        else if (hasQuery) ...[
          Center(
            child: Text(total == 0 ? "0" : "$pos/$total",
                style: TextStyle(color: _onAppBar, fontSize: 13)),
          ),
          IconButton(
              tooltip: tr(context, 'older'),
              icon: const Icon(Icons.keyboard_arrow_up),
              onPressed: total == 0 ? null : () => _searchNav(1)),
          IconButton(
              tooltip: tr(context, 'newer'),
              icon: const Icon(Icons.keyboard_arrow_down),
              onPressed: total == 0 ? null : () => _searchNav(-1)),
        ],
      ],
    );
  }

  // Header CONTEXTUEL affiché quand un message est sélectionné (appui long).
  // Icônes Material propres (jamais d'emoji) : Répondre, Transférer, Supprimer,
  // + menu 3 points (Copier, Modifier). (Étoile/Épingler/Infos = lot suivant.)
  PreferredSizeWidget _selectionAppBar(Message m) {
    final mine = m.senderId == _myId;
    final hasText = m.type != 'STICKER' && (m.content ?? '').isNotEmpty;
    return AppBar(
      backgroundColor: _appBarBg,
      foregroundColor: _onAppBar,
      leading: IconButton(
          tooltip: tr(context, 'cancel'),
          icon: const Icon(Icons.close),
          onPressed: _clearSelection),
      title: const SizedBox.shrink(),
      actions: [
        IconButton(
            tooltip: tr(context, 'reply'),
            icon: const Icon(Icons.reply),
            onPressed: () {
              _clearSelection();
              _setReplyTo(m);
            }),
        IconButton(
            tooltip: m.starred ? tr(context, 'star_remove') : tr(context, 'star_add'),
            icon: Icon(m.starred ? Icons.star : Icons.star_border),
            onPressed: () {
              _clearSelection();
              _toggleStar(m);
            }),
        if (_peutTransferer(m))
          IconButton(
              tooltip: tr(context, 'forward'),
              icon: const Icon(Icons.forward),
              onPressed: () {
                _clearSelection();
                _forwardMessage(m);
              }),
        IconButton(
            tooltip: tr(context, 'delete'),
            icon: const Icon(Icons.delete_outline),
            onPressed: () {
              _clearSelection();
              _deleteMessage(m);
            }),
        PopupMenuButton<String>(
          tooltip: tr(context, 'more'),
          icon: const Icon(Icons.more_vert),
          // Retire la bulle de réactions (et sa barrière) dès l'ouverture du menu,
          // sinon la barrière intercepte le tap sur les items → « rien ne se passe ».
          onOpened: () {
            _actionsOverlay?.remove();
            _actionsOverlay = null;
          },
          onSelected: (v) {
            _clearSelection();
            if (v == 'copy' && m.content != null) {
              Clipboard.setData(ClipboardData(text: m.content!));
              showAppSnackBar(tr(context, 'copied'));
            } else if (v == 'share') {
              _partagerMessage(m);
            } else if (v == 'edit') {
              _startEdit(m);
            } else if (v == 'pin') {
              _togglePin(m);
            } else if (v == 'info') {
              _showMessageInfo(m);
            } else if (v == 'download' && _estSensible(m)) {
              // Copie signée à mon nom, et enregistrement noté (22/10/2026).
              _enregistrerSensible(m);
            } else if (v == 'download' && m.media.isNotEmpty) {
              _download(m.media.first);
            }
          },
          itemBuilder: (_) => [
            if (mine && !m.isDeleted)
              PopupMenuItem(
                  value: 'info',
                  child: Row(children: [
                    Icon(Icons.info_outline, size: 20, color: _iconNeutral),
                    const SizedBox(width: 12),
                    Text(tr(context, 'infos')),
                  ])),
            // Enregistrer dans le stockage public du téléphone.
            //
            // ⚠️ `_download` existait déjà, ÉCRIT ET FONCTIONNEL, mais n'était
            // appelé de nulle part : le destinataire pouvait ouvrir un fichier,
            // jamais le garder. C'est le « téléchargement côté destinataire »
            // demandé pour les fichiers.
            // Impression interdite : un document sensible ne sort pas (29/12/2026).
            if (!m.isDeleted &&
                (_estSensible(m)
                    ? !SortieDocumentSensible.interdite(m.mediaChiffre!)
                    : m.media.isNotEmpty))
              PopupMenuItem(
                  value: 'download',
                  child: Row(children: [
                    Icon(Icons.download_outlined,
                        size: 20, color: _iconNeutral),
                    const SizedBox(width: 12),
                    Text(tr(context, 'save')),
                  ])),
            if (hasText)
              PopupMenuItem(
                  value: 'copy',
                  child: Row(children: [
                    Icon(Icons.copy, size: 20, color: _iconNeutral),
                    const SizedBox(width: 12),
                    Text(tr(context, 'copy')),
                  ])),
            if (_peutTransferer(m))
              PopupMenuItem(
                  value: 'share',
                  child: Row(children: [
                    Icon(Icons.share_outlined, size: 20, color: _iconNeutral),
                    const SizedBox(width: 12),
                    Text(tr(context, 'share')),
                  ])),
            PopupMenuItem(
                value: 'pin',
                child: Row(children: [
                  Icon(
                      _pinnedMessageId == m.id
                          ? Icons.push_pin
                          : Icons.push_pin_outlined,
                      size: 20,
                      color: _accent),
                  const SizedBox(width: 12),
                  Text(_pinnedMessageId == m.id ? tr(context, 'unpin_action') : tr(context, 'pin')),
                ])),
            if (_peutModifier(m))
              PopupMenuItem(
                  value: 'edit',
                  child: Row(children: [
                    Icon(Icons.edit_outlined, size: 20, color: _positive),
                    const SizedBox(width: 12),
                    Text(tr(context, 'edit')),
                  ])),
          ],
        ),
      ],
    );
  }

  void _openAvatarViewer() {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => AvatarViewerScreen(
            name: widget.title, avatarUrl: widget.avatarUrl)));
  }

  void _openGroupInfo() {
    if (!widget.isGroup) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => GroupInfoScreen(
            convId: widget.convId,
            title: widget.title,
            avatarUrl: widget.avatarUrl,
            members: widget.memberNames.entries
                .map((e) => {
                      'id': e.key,
                      'pseudo': e.value,
                      'publicNumber': '',
                      'avatarUrl': null,
                      'isOnline': 0,
                      'role': 'MEMBER'
                    })
                .toList())));
  }

  void _openContactInfo() {
    if (widget.isGroup) return;
    final otherId = widget.otherUserId;
    if (otherId == null) {
      _openAvatarViewer();
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ContactInfoScreen(
            userId: otherId,
            name: widget.title,
            badge: _badgeAffiche,
            publicNumber: widget.otherPublicNumber ?? "",
            avatarUrl: widget.avatarUrl,
            statusMsg: widget.otherStatusMsg,
            convId: widget.convId,
            contactId: widget.contactId,
            isBlocked: widget.isBlocked,
            isOnline: widget.otherIsOnline == 1,
            lastSeen: widget.otherLastSeen)));
  }

  // ══════════════════════════════════════════════
  // BUILD
  // ══════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    // watch (et non read) : reconstruit la vue dès que l'utilisateur est chargé,
    // garantissant le bon alignement des bulles même si l'auth arrive après
    // l'ouverture de la conversation. Fallback sur _myId par sécurité.
    final myId = context.watch<AuthController>().user?.id ?? _myId;
    return Scaffold(
      appBar: _searchMode
          ? _searchAppBar()
          : (_selectedMessageId != null &&
                  _findMessage(_selectedMessageId) != null
              ? _selectionAppBar(_findMessage(_selectedMessageId)!)
              : _whatsappAppBar()),
      body: MotifBackground(
        overlayOpacity: 0.85,
        child: Column(children: [
          // Ajouté par quelqu'un : « Rester / Quitter » (01/11/2026).
          if (widget.isGroup && (_reglagesGroupe?.arriveeAConfirmer ?? false))
            _banniereArrivee(),
          _pinnedBanner(),
          _bandeauLangueManquante(),
          BarreMiseAJour(visible: _miseAJour),
          Expanded(
              child: Stack(children: [
                Positioned.fill(
              child: _loading
                  ? const SqueletteDiscussion()
                  : _combined.isEmpty
                      ? Center(child: Text(tr(context, 'no_messages')))
                      // 🔴 **LISTE ANCRÉE EN BAS** (`reverse: true`), corrigé le
                      // 17/08/2026 sur preuve de `logcat`.
                      //
                      // Ancrée en haut, la liste gardait son offset pendant que ce
                      // qui la précède changeait — donc le contenu affiché sautait.
                      // Deux mesures relevées sur le téléphone du user :
                      //   • « liste recomposée — 67 → 33 éléments » pendant qu'il
                      //     ne touchait à rien : 34 éléments disparus AU-DESSUS de
                      //     sa position, et tout ce qui suit remonte d'autant ;
                      //   • à l'ouverture du clavier, `offset` reste à 7205.3
                      //     pendant que la fenêtre passe de 374 à 253 points.
                      //
                      // Inversée, l'origine du défilement est le DERNIER message :
                      // le point fixe devient celui que l'utilisateur regarde, et
                      // tout changement plus ancien se produit hors de sa vue —
                      // exactement ce que fait WhatsApp. Le fond n'est plus une
                      // valeur à recalculer (`maxScrollExtent`, qui bougeait à
                      // chaque image), c'est **zéro**.
                      : ListView.builder(
                          controller: _scrollCtrl,
                          reverse: true,
                          padding: const EdgeInsets.all(12),
                          /*
                           * 🔴 LA BANDE « À PARTIR D’ICI, CHIFFRÉ » SE PLACE JUSTE
                           * AVANT LE PREMIER MESSAGE CHIFFRÉ — plus en tête du fil.
                           *
                           * 🐛 ELLE ÉTAIT UN ÉLÉMENT DE PLUS (`+1`) au dernier indice
                           * de la liste inversée, donc TOUT EN HAUT, au-dessus de
                           * messages en clair (signalé par le user le 28/09/2026). Or
                           * elle dit « à partir d’ici » : son « ici » est le premier
                           * message chiffré. Même règle que le web ; pas de bande
                           * s’il n’y en a encore aucun. Voir `indiceFrontiere`.
                           *
                           * ⚠️ Elle dit toujours la même vérité : les messages
                           * ANTÉRIEURS restent lisibles par le serveur.
                           */
                          itemCount: _combined.length,
                          itemBuilder: (_, iAffichage) {
                            // L'ordre des données reste chronologique : seule la
                            // lecture s'inverse. Tout le reste de l'écran (dates,
                            // pagination, saut vers un message) continue de
                            // raisonner en indices chronologiques.
                            final i = _combined.length - 1 - iAffichage;
                            final item = _combined[i];
                            final widgets = <Widget>[];
                            if (_needsDateSeparatorCombined(i)) {
                              widgets.add(
                                  _dateChip(_dateLabel(_dateOfCombined(item))));
                            }
                            // Après la date du jour, avant la bulle : la bande
                            // introduit le premier message chiffré.
                            if (_filChiffre && i == _frontiere) {
                              widgets.add(const BanniereChiffrement());
                            }
                            if (item is Message) {
                              widgets.add(_bubble(item, item.senderId == myId,
                                  enTete: _debutDeSerie(i)));
                            } else if (item is GroupeMedias) {
                              widgets.add(_groupBubble(item, item.senderId == myId,
                                  enTete: _debutDeSerie(i)));
                            } else if (item is CallRecord) {
                              widgets.add(_callBubbleInChat(item));
                            }
                            return Column(children: widgets);
                          })),
                if (!_enBas && !_loading)
                  Positioned(right: 12, bottom: 12, child: _boutonVersLeBas()),
              ])),
          // Groupes compris depuis le 14/11/2026, avec le nom de qui écrit.
          ActivityIndicatorBar(
              typing: _peerTyping,
              recording: _peerRecording,
              name: _nomActif(_peerRecording ? _enregistrent : _ecrivent)),
          // Juste au-dessus du champ : la liste sort du `@` qu'on vient de
          // taper, et doit rester sous les yeux, au-dessus du clavier.
          if (_depart != null)
            _bandeauDepart(_depart!)
          else if (_officiel)
            _bandeauOfficiel()
          else if (_annonceSansMoi)
            _bandeauAnnonce()
          else if (_reserveeAilleurs)
            _bandeauReservee()
          else ...[
            _panneauMentions(),
            _composer(),
          ],
        ]),
      ),
    );
  }

  // ══════════════════════════════════════════════
  // BUBBLE — WhatsApp previews + grille multi-médias
  // ══════════════════════════════════════════════
  Widget _bubble(Message m, bool mine, {bool enTete = true}) {
    // Message système (ex. « Messages éphémères activés ») : pastille centrée.
    if (m.type == "SYSTEM") {
      /*
       * 🔴 LA CHARGE EST DU JSON, ET ELLE S'AFFICHAIT TELLE QUELLE (signalé sur
       * device le 30/08/2026). Le serveur enregistre `{"code":…}` parce que la
       * phrase dépend de la LANGUE du lecteur, et parfois de son identité — un
       * avis de blocage ne dit pas la même chose des deux côtés. C'est donc au
       * client de composer, ce que le web faisait déjà et le mobile non.
       */
      final texteSysteme =
          composerMessageSysteme(context, m.content, _myId, auteurId: m.senderId);
      // Code inconnu (client plus ancien que le serveur) : la pastille dispa-
      // raît plutôt que d'afficher une accolade. Voir `core/messages_systeme.dart`.
      if (texteSysteme.isEmpty) return const SizedBox.shrink();
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 36),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: _dark
                ? AlanyaColors.gold.withValues(alpha: 0.14)
                : AlanyaColors.gold.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.timer_outlined, size: 15, color: _iconNeutral),
            const SizedBox(width: 6),
            Flexible(
              child: Text(texteSysteme,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: _iconNeutral)),
            ),
          ]),
        ),
      );
    }
    final hasMedia = m.media.isNotEmpty;
    final isMultiMedia = hasMedia && m.media.length > 1;
    // Type EFFECTIF, et non celui annoncé par le message.
    //
    // Le client web omettait « video » dans sa table de conversion : les
    // vidéos ont été enregistrées avec le type TEXT. Corriger le web ne répare
    // pas les messages déjà en base — sans ce repli, ils continueraient
    // d'afficher « [TEXT] » pour toujours.
    //
    // Dès qu'un média est présent, son type MIME fait autorité : il vient du
    // fichier lui-même, là où le type du message vient d'un client.
    final effectif = _typeEffectif(m);
    final isImage = !isMultiMedia && effectif == "IMAGE" && hasMedia;
    final isVideo = !isMultiMedia && effectif == "VIDEO" && hasMedia;
    final isFile = !isMultiMedia && effectif == "FILE" && hasMedia;
    final isAudio = !isMultiMedia && effectif == "AUDIO" && hasMedia;
    // Fiche de contact : la charge est dans `content`, le média éventuel n'est
    // que la photo. Une charge illisible retombe sur la bulle texte, qui
    // affichera au moins quelque chose plutôt qu'une carte vide.
    final contactsPartages =
        effectif == "CONTACT" ? _contactsDe(m) : const <SharedContact>[];
    final isContact = contactsPartages.isNotEmpty;
    // ⚠️ Lu UNE fois par bulle, par identifiant. Le getter `_envois` reconstruit
    // une table à chaque appel : l'interroger quatre fois par message revenait à
    // parcourir et trier la file 268 fois par image sur un fil de 67 éléments.
    // Invisible tant que la file est vide, gratuit à éviter.
    final envoiEnCours = EnvoiMediaStore.instance.parTempId(m.id);
    // Même principe pour la position : charge illisible → bulle texte, jamais
    // une carte vide au milieu de l'océan.
    final positionPartagee =
        effectif == "LOCATION" ? positionDepuisContenu(m.content) : null;
    // Sticker (24/10/2026) : l'image seule, sans bulle autour. Charge illisible
    // (version future) → bulle texte, qui dira « Sticker ».
    final stickerRecu = effectif == "STICKER" && !m.isDeleted && envoiEnCours == null
        ? ChargeSticker.lire(m.content)
        : null;
    // Photo + nom, en tête de série seulement (14/11/2026).
    final avecEnTete = widget.isGroup && !mine && enTete;
    final isHighlighted =
        _highlightedMessageId == m.id || _selectedMessageId == m.id;
    final isGrid = isMultiMedia; // 2+ médias → grille

    return Align(
      key: _messageKeys.putIfAbsent(m.id, () => GlobalKey()),
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
          crossAxisAlignment:
              mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (avecEnTete) _enTeteExpediteur(m.senderId),
            _SwipeToReply(
              onReply: () => _setReplyTo(m),
              child: GestureDetector(
                onLongPress: () => _openMessageActions(m),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 400),
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  padding: stickerRecu != null
                      ? EdgeInsets.zero
                      : (isImage || isVideo || isGrid)
                      ? const EdgeInsets.all(3)
                      : const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                  constraints: const BoxConstraints(maxWidth: 280),
                  decoration: BoxDecoration(
                    color: isHighlighted
                        ? AlanyaColors.gold
                            .withValues(alpha: _dark ? 0.22 : 0.3)
                        : stickerRecu != null
                        ? Colors.transparent
                        : (mine ? _sentBubbleColor : _recvBubbleColor),
                    // Forme WhatsApp : petite queue en haut du côté de l'expéditeur
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(mine ? 12 : 0),
                      topRight: Radius.circular(mine ? 0 : 12),
                      bottomLeft: const Radius.circular(12),
                      bottomRight: const Radius.circular(12),
                    ),
                    border: mine || stickerRecu != null
                        ? null
                        : Border.all(
                            color:
                                isHighlighted ? AlanyaColors.gold : _hairline),
                  ),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        /*
                         * 🐛 UN STICKER QUI RÉPOND (14/11/2026, user : « le
                         * rendu du message au-dessus est très différent »). La
                         * bulle d'un sticker est transparente et sans marge :
                         * la citation flottait sur le fond, sans le cadre ni
                         * les couleurs d'une réponse ordinaire. On lui rend sa
                         * petite bulle, de la couleur de l'expéditeur.
                         */
                        if (m.replyToId != null && !m.isDeleted)
                          stickerRecu != null
                              ? _bulleCitationSticker(
                                  mine, _replyPreviewHeader(m, mine))
                              : _replyPreviewHeader(m, mine),
                        if (m.statutCite != null && !m.isDeleted)
                          stickerRecu != null
                              ? _bulleCitationSticker(
                                  mine, _citationStatut(m.statutCite!, mine))
                              : _citationStatut(m.statutCite!, mine),
                        m.isDeleted
                            ? _deletedBubble(m, mine)
                            // Envoi en cours ou échoué : la bulle montre la vignette
                            // LOCALE et la progression, le média n'existant pas encore
                            // côté serveur. Passe avant tout le reste, sinon le message
                            // optimiste (sans média) retomberait sur la bulle texte.
                            : envoiEnCours != null
                                ? SendingMediaBubble(
                                    envoi: envoiEnCours,
                                    legende: m.content,
                                    isMe: mine,
                                    onReessayer: () =>
                                        _reessayerEnvoi(envoiEnCours),
                                    onAbandonner: () =>
                                        _abandonneEnvoi(envoiEnCours),
                                    // En morceaux seulement : un envoi d'un
                                    // seul bloc ne se suspend pas.
                                    onPause: envoiEnCours.reservations.isEmpty
                                        ? null
                                        : () => unawaited(EnvoiMediaStore
                                            .instance
                                            .mettreEnPause(envoiEnCours.tempId)),
                                    onReprendre: envoiEnCours.reservations.isEmpty
                                        ? null
                                        : () => unawaited(EnvoiMediaStore
                                            .instance
                                            .reprendreEnvoi(envoiEnCours.tempId)),
                                  )
                                : m.vueUnique
                                    ? BulleVueUnique(
                                        message: m,
                                        isMe: mine,
                                        couleurAccent: _accent,
                                        couleurDiscrete: _muted,
                                        timestamp: _time(m.createdAt),
                                        statusWidget: mine
                                            ? _statusTicks(m.status, _muted)
                                            : null,
                                        onOuvrir: BulleVueUnique.ouvrable(m,
                                                isMe: mine)
                                            ? () => _ouvrirVueUnique(m)
                                            : null,
                                        onLongPress: () =>
                                            _openMessageActions(m),
                                      )
                                : m.mediaChiffre != null ||
                                        (m.media.isNotEmpty &&
                                            m.media.first.chiffre)
                                    ? _bulleMediaChiffre(m, mine)
                                : stickerRecu != null
                                    ? BulleSticker(
                                        charge: stickerRecu,
                                        timestamp: _time(m.createdAt),
                                        statusWidget: mine
                                            ? _statusTicks(
                                                m.status, Colors.white)
                                            : null,
                                        onLongPress: () =>
                                            _openMessageActions(m),
                                      )
                                : isContact
                                    ? ContactBubble(
                                        contacts: contactsPartages,
                                        actions: ContactBubbleActions(
                                          onOuvrirDiscussion:
                                              _ouvrirDiscussionContact,
                                          onAppeler: _appelerContact,
                                          onAjouter: _ajouterContactAlanya,
                                        ),
                                        onLongPress: () =>
                                            _openMessageActions(m),
                                        timestamp: _time(m.createdAt),
                                        statusWidget: mine
                                            ? _statusTicks(
                                                m.status, Colors.white70)
                                            : null,
                                        isMe: mine,
                                      )
                                    : positionPartagee != null
                                        ? LocationBubble(
                                            position: positionPartagee,
                                            onLongPress: () =>
                                                _openMessageActions(m),
                                            timestamp: _time(m.createdAt),
                                            statusWidget: mine
                                                ? _statusTicks(
                                                    m.status, Colors.white70)
                                                : null,
                                            isMe: mine,
                                          )
                                        : m.boutons.isNotEmpty
                                            // Boutons d'un message officiel :
                                            // ils remplacent le texte de repli.
                                            ? BulleBoutons(
                                                boutons: m.boutons,
                                                timestamp: _time(m.createdAt),
                                                onLongPress: () =>
                                                    _openMessageActions(m),
                                              )
                                        : isGrid
                                            ? _grilleAvecLegende(
                                                medias: m.media,
                                                legende: m.content,
                                                horodatage: _time(m.createdAt),
                                                statut: mine
                                                    ? _statusTicks(
                                                        m.status, Colors.white)
                                                    : null,
                                                mine: mine,
                                                onTapMedia: (i) =>
                                                    _openGallery(m.media[i].id),
                                                onLongPressMedia: (_) =>
                                                    _openMessageActions(m),
                                              )
                                            : isImage
                                                ? ImageBubble(
                                                    imageUrl:
                                                        '$_baseUrl${m.media.first.url}',
                                                    token: _token,
                                                    caption: m.content,
                                                    onTap: () =>
                                                        _openImageViewer(m),
                                                    onLongPress: () =>
                                                        _openMessageActions(m),
                                                    timestamp:
                                                        _time(m.createdAt),
                                                    statusWidget: mine
                                                        ? _statusTicks(m.status,
                                                            Colors.white)
                                                        : null,
                                                    isMe: mine,
                                                  )
                                                : isVideo
                                                    ? VideoBubble(
                                                        videoUrl:
                                                            '$_baseUrl${m.media.first.url}',
                                                        token: _token,
                                                        duration: m.media.first
                                                            .durationMs,
                                                        caption: m.content,
                                                        onTap: () =>
                                                            _openVideoViewer(m),
                                                        onLongPress: () =>
                                                            _openMessageActions(
                                                                m),
                                                        timestamp:
                                                            _time(m.createdAt),
                                                        statusWidget: mine
                                                            ? _statusTicks(
                                                                m.status,
                                                                Colors.white)
                                                            : null,
                                                        isMe: mine,
                                                      )
                                                    : isFile
                                                        ? DocumentBubble(
                                                            fileName: m
                                                                    .media
                                                                    .first
                                                                    .filename ??
                                                                tr(context,
                                                                    'file'),
                                                            fileSize: m
                                                                .media
                                                                .first
                                                                .sizeBytes,
                                                            mimeType: m.media
                                                                .first.mimeType,
                                                            pdfUrl:
                                                                '$_baseUrl${m.media.first.url}',
                                                            token: _token,
                                                            onTap: () {
                                                              final media =
                                                                  m.media.first;
                                                              final isPdf = media
                                                                          .mimeType ==
                                                                      "application/pdf" ||
                                                                  _ext(media.filename ??
                                                                              "")
                                                                          .toLowerCase() ==
                                                                      "pdf";
                                                              isPdf
                                                                  ? _openPdfViewer(
                                                                      m)
                                                                  : _openDocument(
                                                                      media);
                                                            },
                                                            onLongPress: () =>
                                                                _openMessageActions(
                                                                    m),
                                                            timestamp: _time(
                                                                m.createdAt),
                                                            statusWidget: mine
                                                                ? _statusTicks(
                                                                    m.status,
                                                                    mine
                                                                        ? Colors
                                                                            .white70
                                                                        : _muted45)
                                                                : null,
                                                            isMe: mine,
                                                          )
                                                        : isAudio
                                                            ? AudioBubble(
                                                                url: _mediaUrl(m
                                                                    .media
                                                                    .first),
                                                                duration: m
                                                                    .media
                                                                    .first
                                                                    .durationMs,
                                                                onTap: () => InlineAudioPlayer.toggle(
                                                                    _mediaUrl(m
                                                                        .media
                                                                        .first),
                                                                    totalDuration: m.media.first.durationMs !=
                                                                            null
                                                                        ? Duration(
                                                                            milliseconds:
                                                                                m.media.first.durationMs!)
                                                                        : null),
                                                                timestamp: _time(
                                                                    m.createdAt),
                                                                statusWidget: mine
                                                                    ? _statusTicks(
                                                                        m
                                                                            .status,
                                                                        mine
                                                                            ? Colors.white70
                                                                            : _muted45)
                                                                    : null,
                                                                isMe: mine,
                                                              )
                                                            : _textBubble(
                                                                m, mine),
                      ]),
                ),
              ),
            ),
            if (m.reactions.isNotEmpty)
              Transform.translate(
                offset: const Offset(0, -14),
                child: _reactionsChips(m, mine),
              ),
          ]),
    );
  }

  /// Grille de médias, avec sa légende SOUS la grille quand il y en a une.
  ///
  /// 🐛 **La légende d'un envoi multiple n'était JAMAIS affichée** : la branche
  /// « grille » rendait `MediaGrid` seul et ignorait `m.content`. On pouvait donc
  /// envoyer trois photos avec un commentaire, et il disparaissait des deux
  /// côtés. C'est ce que ce point unique répare.
  ///
  /// Quand il y a une légende, l'horodatage passe SOUS le texte au lieu de la
  /// pastille posée sur l'image : sur une photo, il doit rester lisible ; sous du
  /// texte, il se lit comme dans une bulle ordinaire — c'est ce que fait
  /// WhatsApp.
  Widget _grilleAvecLegende({
    required List<MessageMedia> medias,
    required String? legende,
    required String horodatage,
    required Widget? statut,
    required bool mine,
    required void Function(int index) onTapMedia,
    required void Function(int index) onLongPressMedia,
  }) {
    final aLegende = (legende ?? '').isNotEmpty;
    final items = medias
        .map((media) => MediaGridItem(
              url: media.url,
              mimeType: media.mimeType,
              fileName: media.filename,
              sizeBytes: media.sizeBytes,
              durationMs: media.durationMs,
            ))
        .toList();

    final grille = MediaGrid(
      items: items,
      baseUrl: _baseUrl,
      token: _token,
      onItemTap: (i) {
        if (i >= 0 && i < medias.length) onTapMedia(i);
      },
      onItemLongPress: (i) {
        if (i >= 0 && i < medias.length) onLongPressMedia(i);
      },
      // « +N » ouvre la visionneuse SUR le média touché, et non au début.
      onMoreTap: (i) {
        if (i >= 0 && i < medias.length) onTapMedia(i);
      },
      timestamp: aLegende ? null : horodatage,
      statusWidget: aLegende ? null : statut,
      isMe: mine,
    );

    if (!aLegende) return grille;

    final onText = _bubbleTextColor(mine);
    final onSub = mine ? Colors.white70 : _muted45;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      grille,
      const SizedBox(height: 5),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: TexteEnLignes(
          legende!,
          style: TextStyle(color: onText, fontSize: 14.5),
        ),
      ),
      const SizedBox(height: 2),
      Padding(
        padding: const EdgeInsets.only(right: 3),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Spacer(),
          Text(horodatage, style: TextStyle(fontSize: 11, color: onSub)),
          if (statut != null) ...[const SizedBox(width: 3), statut],
        ]),
      ),
    ]);
  }

  /// Bulle d'un GROUPE de messages de médias — voir `groupe_medias.dart`.
  ///
  /// L'appui long agit sur le message du média touché, jamais sur le groupe :
  /// « répondre » ou « supprimer » n'a de sens que pour un message.
  Widget _groupBubble(GroupeMedias groupe, bool mine, {bool enTete = true}) {
    final medias = groupe.medias;
    final avecEnTete = widget.isGroup && !mine && enTete;
    // Une grille regroupe PLUSIEURS messages : elle s'illumine dès que l'un
    // d'eux est la cible. Sans cela, sauter vers une photo citée amenait au bon
    // endroit sans que rien ne s'allume — la grille ignorait la surbrillance,
    // qui n'était traitée que pour les bulles individuelles.
    final enSurbrillance = groupe.messages.any(
        (m) => _highlightedMessageId == m.id || _selectedMessageId == m.id);

    // ⚠️ **TOUS les messages du groupe désignent LA MÊME clé.** Une `GlobalKey`
    // ne peut être portée que par un widget, et la grille n'en est qu'un —
    // mais le saut vers un message cité cherche la clé DU MESSAGE VISÉ.
    // N'enregistrer que le premier laissait sans clé les 2ᵉ, 3ᵉ… photos d'une
    // grille : on retombait alors sur le positionnement approché, sans
    // l'ajustement fin d'`ensureVisible`. Les faire toutes pointer vers la
    // grille règle le cas, puisque c'est elle qui est réellement à l'écran.
    final clefGroupe =
        _messageKeys.putIfAbsent(groupe.messages.first.id, () => GlobalKey());
    for (final m in groupe.messages) {
      _messageKeys[m.id] = clefGroupe;
    }

    return Align(
      key: clefGroupe,
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (avecEnTete) _enTeteExpediteur(groupe.senderId),
          AnimatedContainer(
            duration: const Duration(milliseconds: 400),
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.all(3),
            constraints: const BoxConstraints(maxWidth: 280),
            decoration: BoxDecoration(
              color: enSurbrillance
                  ? AlanyaColors.gold.withValues(alpha: _dark ? 0.22 : 0.3)
                  : (mine ? _sentBubbleColor : _recvBubbleColor),
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(mine ? 12 : 0),
                topRight: Radius.circular(mine ? 0 : 12),
                bottomLeft: const Radius.circular(12),
                bottomRight: const Radius.circular(12),
              ),
              border: mine
                  ? null
                  : Border.all(
                      color: enSurbrillance ? AlanyaColors.gold : _hairline),
            ),
            // Une grille de médias CHIFFRÉS se dessine avec des tuiles qui
            // déchiffrent : la grille ordinaire lirait le fichier du serveur,
            // illisible (chapitre 25).
            child: groupe.messages.any((m) =>
                    m.mediaChiffre != null ||
                    (m.media.isNotEmpty && m.media.first.chiffre))
                ? _grilleChiffree(groupe, mine)
                : _grilleAvecLegende(
              medias: medias,
              // La légende du lot, sous la grille, comme sur le web.
              legende: groupe.legende,
              horodatage: _time(groupe.date),
              statut: mine ? _statusTicks(groupe.statut, Colors.white) : null,
              mine: mine,
              onTapMedia: (i) => _openGallery(medias[i].id),
              onLongPressMedia: (i) {
                final msg = groupe.messageDuMedia(i);
                if (msg != null) _openMessageActions(msg);
              },
            ),
          ),
        ],
      ),
    );
  }

  /// La grille d'un lot de médias CHIFFRÉS : une tuile par message, qui
  /// déchiffre la sienne (chapitre 25).
  ///
  /// Même disposition que `MediaGrid`, pour qu'un lot chiffré ne se distingue
  /// pas d'un lot en clair : deux côte à côte, trois en « une grande + deux »,
  /// quatre et plus en carré, « +N » sur la quatrième tuile — la règle du web
  /// (`ALBUM_VISIBLE_TILES = 4`). « +N » ouvre la galerie sur la 4ᵉ tuile.
  ///
  /// La légende du lot, s'il en a une, se place SOUS la grille, comme sur le
  /// web ; l'heure passe alors sous la légende.
  Widget _grilleChiffree(GroupeMedias groupe, bool mine) {
    final msgs = groupe.messages;
    final legende = groupe.legende;
    final aLegende = legende != null;
    const ecart = 2.0;

    Widget tuile(Message m) => m.mediaChiffre != null
        ? TuileMediaChiffre(
            descripteur: m.mediaChiffre!,
            baseUrl: _baseUrl,
            token: _token,
            onLongPress: () => _openMessageActions(m),
            onOuvrir: () => _openGallery(m.mediaChiffre!.id),
            isMe: mine,
          )
        : GestureDetector(
            onLongPress: () => _openMessageActions(m),
            child: Container(
              color: Colors.black12,
              alignment: Alignment.center,
              child: Icon(Icons.lock_outline, color: _muted),
            ),
          );

    Widget plus(int reste) => GestureDetector(
          // La galerie, sur le 4ᵉ média : on y feuillette tout le lot, et
          // le reste de la conversation.
          onTap: () {
            final d = msgs[3].mediaChiffre;
            if (d != null) _openGallery(d.id);
          },
          onLongPress: () => _openMessageActions(msgs[3]),
          child: Stack(fit: StackFit.expand, children: [
            tuile(msgs[3]),
            Container(
              color: Colors.black.withValues(alpha: 0.5),
              alignment: Alignment.center,
              child: Text('+$reste',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w700)),
            ),
          ]),
        );

    final heure = Row(mainAxisSize: MainAxisSize.min, children: [
      Text(_time(groupe.date),
          style: TextStyle(
              fontSize: 11,
              color: aLegende
                  ? (mine ? Colors.white70 : _muted45)
                  : Colors.white)),
      if (mine) ...[
        const SizedBox(width: 3),
        _statusTicks(groupe.statut,
            aLegende ? Colors.white70 : Colors.white),
      ],
    ]);

    final grille = LayoutBuilder(builder: (context, contraintes) {
      final w = contraintes.maxWidth.isFinite ? contraintes.maxWidth : 260.0;
      final n = msgs.length;
      Widget g;
      if (n == 2) {
        g = SizedBox(
          width: w,
          height: (w - ecart) / 2,
          child: Row(children: [
            Expanded(child: tuile(msgs[0])),
            const SizedBox(width: ecart),
            Expanded(child: tuile(msgs[1])),
          ]),
        );
      } else if (n == 3) {
        g = SizedBox(
          width: w,
          height: w,
          child: Row(children: [
            Expanded(child: tuile(msgs[0])),
            const SizedBox(width: ecart),
            Expanded(
              child: Column(children: [
                Expanded(child: tuile(msgs[1])),
                const SizedBox(height: ecart),
                Expanded(child: tuile(msgs[2])),
              ]),
            ),
          ]),
        );
      } else {
        g = SizedBox(
          width: w,
          height: w,
          child: Column(children: [
            Expanded(
              child: Row(children: [
                Expanded(child: tuile(msgs[0])),
                const SizedBox(width: ecart),
                Expanded(child: tuile(msgs[1])),
              ]),
            ),
            const SizedBox(height: ecart),
            Expanded(
              child: Row(children: [
                Expanded(child: tuile(msgs[2])),
                const SizedBox(width: ecart),
                Expanded(child: n > 4 ? plus(n - 4) : tuile(msgs[3])),
              ]),
            ),
          ]),
        );
      }
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(children: [
          g,
          if (!aLegende)
            Positioned(
              right: 6,
              bottom: 6,
              child: IgnorePointer(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: heure,
                ),
              ),
            ),
        ]),
      );
    });

    if (!aLegende) return grille;

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      grille,
      const SizedBox(height: 5),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: TexteEnLignes(
          legende,
          style: TextStyle(color: _bubbleTextColor(mine), fontSize: 14.5),
        ),
      ),
      const SizedBox(height: 2),
      Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(right: 3),
          child: heure,
        ),
      ),
    ]);
  }

  /// Pastilles de réactions sous la bulle : agrège par emoji (emoji + compteur),
  /// met en évidence la mienne. Toucher une pastille bascule ma réaction.
  Widget _reactionsChips(Message m, bool mine) {
    final Map<String, int> counts = {};
    String? myEmoji;
    for (final r in m.reactions) {
      counts[r.emoji] = (counts[r.emoji] ?? 0) + 1;
      if (r.userId == _myId) myEmoji = r.emoji;
    }
    return Padding(
      padding: EdgeInsets.only(
          top: 1, bottom: 3, left: mine ? 0 : 6, right: mine ? 6 : 0),
      child: Wrap(
        spacing: 4,
        children: counts.entries.map((e) {
          final isMine = e.key == myEmoji;
          return GestureDetector(
            onTap: () => _react(m, e.key),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: isMine ? _accent.withValues(alpha: 0.15) : _cardBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: isMine ? _accent.withValues(alpha: 0.5) : _hairline),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.12),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(e.key, style: const TextStyle(fontSize: 13)),
                if (e.value > 1) ...[
                  const SizedBox(width: 3),
                  Text("${e.value}",
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: _dark
                              ? AlanyaColors.craie
                              : AlanyaColors.grey700)),
                ],
              ]),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _deletedBubble(Message m, bool mine) {
    final onSub = mine ? Colors.white70 : _muted45;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.block, size: 14, color: onSub),
        const SizedBox(width: 6),
        Text(tr(context, 'message_deleted'),
            style: TextStyle(
                fontSize: 13, fontStyle: FontStyle.italic, color: onSub)),
      ]),
      const SizedBox(height: 2),
      Text(_time(m.createdAt), style: TextStyle(fontSize: 10, color: onSub)),
    ]);
  }

  // ══ TEXT BUBBLE AVEC LINK PREVIEW ══
  /// Type réel d'un message, déduit du MIME de son premier média.
  ///
  /// Sans média, le type annoncé est conservé tel quel. Avec média, le MIME
  /// prime : il décrit le fichier, alors que le type du message n'est qu'une
  /// affirmation du client qui l'a envoyé — et cette affirmation a été fausse
  /// pour toutes les vidéos venues du web.
  String _typeEffectif(Message m) {
    // ⚠️ EXCEPTION AVANT TOUT LE RESTE : un CONTACT peut porter la photo du
    // contact comme média. Laisser le MIME primer afficherait cette photo en
    // grand à la place de la fiche — la règle du MIME existe pour rattraper des
    // messages MAL ÉTIQUETÉS, pas pour contredire un type structuré, dont la
    // charge utile est dans `content`.
    if (m.type == "CONTACT" || m.type == "LOCATION" || m.type == "STICKER") {
      return m.type;
    }
    if (m.media.isEmpty) return m.type;
    final mime = m.media.first.mimeType;
    if (mime.startsWith('image/')) return 'IMAGE';
    if (mime.startsWith('video/')) return 'VIDEO';
    if (mime.startsWith('audio/')) return 'AUDIO';
    // MIME inconnu : un message porteur d'un fichier n'est en tout cas pas du
    // texte, sinon il retomberait sur la bulle texte et afficherait « [TEXT] ».
    return m.type == 'TEXT' ? 'FILE' : m.type;
  }

  /// Ouvre la fiche d'une personne mentionnée.
  ///
  /// ⚠️ ON N'A QUE SON IDENTIFIANT ET SON LIBELLÉ. Le numéro public et l'avatar
  /// viennent des membres relus (`_membresCharges` ne porte que les noms) : la
  /// fiche s'ouvre donc avec ce qu'on sait, et se complète elle-même — c'est
  /// déjà ce qu'elle fait quand on l'ouvre depuis la liste des contacts.
  ///
  /// Se mentionner soi-même n'arrive pas (le serveur l'écarte), mais un ancien
  /// message pourrait en porter : on n'ouvre alors rien plutôt que d'afficher
  /// sa propre fiche comme celle d'un correspondant.
  Future<void> _ouvreFicheMentionne(MentionMessage mention) =>
      _ouvreFicheMembre(mention.userId, repli: mention.libelle);

  /// Un membre du groupe — depuis une @mention ou le nom de l'expéditeur :
  /// la conversation à deux avec lui (05/12/2026). Moi : mon profil.
  ///
  /// ⚠️ JAMAIS `convId` : « Message » sur la fiche doit ouvrir la discussion à
  /// deux avec ce membre, pas revenir au groupe.
  Future<void> _ouvreFicheMembre(String? userId, {String? repli}) async {
    if (userId == null || userId.isEmpty) return;
    if (userId == _myId) {
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const ProfileScreen()));
      return;
    }
    final nom = _membresCharges[userId] ?? widget.memberNames[userId] ?? repli ?? "";
    /*
     * 🔁 LA CONVERSATION À DEUX, ET NON PLUS LA FICHE (05/12/2026, demande du
     * user) : ouvrir un membre depuis un groupe mène au MÊME écran que depuis
     * la liste des discussions — les messages avec cette personne. Toucher son
     * nom en haut ouvre ensuite sa fiche, comme partout. `push` et non
     * `pushReplacement` : le retour ramène au groupe.
     */
    final nav = Navigator.of(context);
    try {
      final convId = await context.read<ChatRepository>().directAvec(userId);
      if (!mounted) return;
      final numero = _numerosMembres[userId];
      await nav.push(MaterialPageRoute(
        builder: (_) => ChatScreen(
          convId: convId,
          title: nom,
          avatarUrl: _photosMembres[userId],
          otherUserId: userId,
          otherPublicNumber: (numero == null || numero.isEmpty) ? null : numero,
        ),
      ));
    } catch (_) {
      // La conversation n'a pas pu être ouverte (hors ligne…) : la fiche,
      // comme avant, plutôt que rien.
      if (!mounted) return;
      await ContactInfoScreen.ouvrirPourMembre(
        context,
        userId: userId,
        nom: nom,
        avatarUrl: _photosMembres[userId],
        publicNumber: _numerosMembres[userId] ?? "",
      );
    }
  }

  /// Photo et nom de l'expéditeur, au-dessus de la PREMIÈRE bulle d'une série
  /// dans un groupe (14/11/2026). Un appui ouvre sa fiche.
  Widget _enTeteExpediteur(String? senderId) {
    final nom = _nomExpediteur(senderId);
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 3, top: 4),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _ouvreFicheMembre(senderId),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AvatarCircle(
              name: nom,
              avatarUrl: senderId == null ? null : _photosMembres[senderId],
              radius: 10),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints:
                BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.6),
            child: Text(nom,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600, color: _positive)),
          ),
        ]),
      ),
    );
  }

  /// Ce message ouvre-t-il une SÉRIE ? Oui si le précédent vient d'un autre
  /// membre, n'est pas un message, change de jour ou date de plus de dix
  /// minutes. Répéter le nom sur chaque bulle d'une rafale ne dit rien de
  /// neuf et double la hauteur du fil.
  bool _debutDeSerie(int i) {
    if (i <= 0 || i >= _combined.length) return true;
    final item = _combined[i];
    final prec = _combined[i - 1];
    String? auteur(dynamic x) => x is Message
        ? (x.type == "SYSTEM" ? null : x.senderId)
        : (x is GroupeMedias ? x.senderId : null);
    final a = auteur(item);
    if (a == null || auteur(prec) != a) return true;
    if (_needsDateSeparatorCombined(i)) return true;
    return _dateOfCombined(item).difference(_dateOfCombined(prec)).inMinutes.abs() > 10;
  }

  /// Le texte d'un message, avec ses `@mentions` mises en évidence.
  ///
  /// 🔴 ON DÉCOUPE SUR LES LIBELLÉS PORTÉS PAR LE MESSAGE, jamais sur une
  /// expression régulière du genre `@\w+`. Deux raisons :
  ///   - un `@` écrit à la main, qui ne désigne personne, ne doit pas se
  ///     colorer comme une vraie mention ;
  ///   - un libellé peut contenir une espace (« @Jean Dupont ») : aucune
  ///     expression sur les mots ne le retrouverait en entier.
  ///
  /// ⚠️ LA MISE EN FORME WHATSAPP EST CONSERVÉE HORS MENTIONS : les segments
  /// entre deux mentions repassent par `spansWhatsApp`, sans quoi le gras et
  /// l'italique disparaîtraient de tout message contenant un `@`.
  ///
  /// ⚠️ Les mentions les plus LONGUES sont cherchées d'abord : avec « @Jean »
  /// et « @Jean Dupont » dans le même groupe, commencer par la courte couperait
  /// la longue en deux.
  List<InlineSpan> _spansAvecMentions(String texte, Message m, Color couleur) {
    final libelles = m.mentions.map((x) => x.libelle).toSet().toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final spans = <InlineSpan>[];
    var reste = texte;

    while (reste.isNotEmpty) {
      var meilleurIndex = -1;
      var meilleurLibelle = "";
      for (final l in libelles) {
        if (l.isEmpty) continue;
        final i = reste.indexOf("@$l");
        if (i < 0) continue;
        // Le plus TÔT dans le texte ; à égalité, le plus long — la liste étant
        // déjà triée par longueur, le premier trouvé à cet index l'emporte.
        if (meilleurIndex < 0 || i < meilleurIndex) {
          meilleurIndex = i;
          meilleurLibelle = l;
        }
      }
      if (meilleurIndex < 0) {
        spans.addAll(spansWhatsApp(reste));
        break;
      }
      if (meilleurIndex > 0) {
        spans.addAll(spansWhatsApp(reste.substring(0, meilleurIndex)));
      }
      /*
       * APPUYER SUR UNE MENTION OUVRE LA FICHE DE LA PERSONNE (comme WhatsApp).
       *
       * ⚠️ ON RETROUVE LE COMPTE PAR SON LIBELLÉ, dans les mentions du message.
       * Deux membres peuvent partager un libellé : on prend le premier, faute
       * de mieux — c'est le prix de ne pas stocker les positions, et cela reste
       * incomparablement plus juste que de chercher un pseudo dans une phrase.
       *
       * ⚠️ Le `recognizer` est créé À CHAQUE CONSTRUCTION et jamais libéré.
       * C'est acceptable ici — quelques mentions par écran — mais ce serait
       * une fuite dans une liste qui en porterait des centaines.
       */
      final vise = m.mentions.firstWhere(
        (x) => x.libelle == meilleurLibelle,
        orElse: () => const MentionMessage(userId: "", libelle: ""),
      );
      spans.add(TextSpan(
        text: "@$meilleurLibelle",
        style: TextStyle(color: couleur, fontWeight: FontWeight.w700),
        recognizer: vise.userId.isEmpty
            ? null
            : (TapGestureRecognizer()
              ..onTap = () => _ouvreFicheMentionne(vise)),
      ));
      reste = reste.substring(meilleurIndex + meilleurLibelle.length + 1);
    }
    return spans;
  }

  /// Pas de traduction du tout dans un GROUPE ni chez le compte OFFICIEL
  /// (21/11/2026, demande du user) : ni mention, ni appui, ni traduction
  /// automatique, ni traduction déjà rangée en cache. Retirer l'appui seul
  /// avait laissé la traduction automatique sans moyen de la fermer.
  bool get _sansTraduction => widget.isGroup || _officiel;

  Widget _textBubble(Message m, bool mine) {
    final translated = _sansTraduction ? null : _translations[m.id];
    final isTranslating = !_sansTraduction && _translating.contains(m.id);
    final onTextColor = _bubbleTextColor(mine);
    final onSubColor = mine ? Colors.white70 : _muted45;
    return GestureDetector(
      // Ni dans un GROUPE ni chez le compte OFFICIEL (21/11/2026, demande du
      // user) : un appui sur la bulle ne traduit plus — la mention
      // « Traduire » y a été retirée aussi.
      onTap: !widget.isGroup &&
              !_officiel &&
              m.type == 'TEXT' &&
              (m.content ?? '').isNotEmpty
          ? () => _translateMessage(m)
          : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Mise en forme façon WhatsApp : *gras*, _italique_, ~barré~ et
        // ```chasse fixe```. Les marqueurs disparaissent à l'affichage ; le
        // contenu stocké et envoyé reste le texte brut avec ses marqueurs, ce
        // qui garde le message lisible pour tout client qui ne les interprète
        // pas.
        (() {
          var displayText = m.content ?? "[${m.type}]";
          if (!m.isDeleted && extractGpsCoords(displayText) != null) {
            // On retire du texte AFFICHÉ ce que la carte montre déjà. Les
            // motifs retirés sont EXACTEMENT ceux que `extractGpsCoords`
            // reconnaît — le couple de décimaux nu n'en fait plus partie,
            // sinon un montant cité dans le message disparaissait de
            // l'affichage sans que rien ne l'explique.
            displayText = displayText
                .replaceAll(
                    RegExp(r'\(\s*(-?\d+\.\d{2,})\s*,\s*(-?\d+\.\d{2,})\s*\)'),
                    '')
                .replaceAll(
                    RegExp(
                        r'(?:google\.\w+/maps|maps\.google\.\w+|goo\.gl/maps)\S*'),
                    '')
                .replaceAll(
                    RegExp(r'geo:\s*(-?\d+\.\d+)\s*,\s*(-?\d+\.\d+)'), '')
                .replaceAll(RegExp(r'\(\s*\)'), '')
                .replaceAll(RegExp(r'\s{2,}'), ' ')
                .trim();
          }
          if (!m.isDeleted && displayText.contains('[')) {
            displayText =
                displayText.replaceAll(RegExp(r'\[([^\]]+)\]'), '').trim();
          }
          if (displayText.isEmpty) return const SizedBox.shrink();
          /*
           * 🔴 QUAND IL Y A UNE TRADUCTION, C'EST ELLE LE TEXTE PRINCIPAL
           * (demande du user, 31/08/2026, capture de référence à l'appui).
           *
           * L'ordre était inverse : l'original en grand, la traduction dans un
           * encadré en dessous. Or on traduit précisément parce qu'on ne lit
           * PAS la langue d'origine — mettre en avant ce qu'on ne comprend pas
           * et reléguer ce qu'on comprend prenait le lecteur à contre-emploi.
           *
           * L'original reste juste en dessous, en plus petit : il n'est pas
           * caché, il passe au second plan. C'est ce que fait la maquette.
           */
          final aTraduction = translated != null;
          final texteAffiche = aTraduction ? translated : displayText;
          return TexteEnLignes(
            texteAffiche,
            style: TextStyle(color: onTextColor),
            spans: m.mentions.isEmpty
                ? null
                : (morceau) => _spansAvecMentions(morceau, m, onTextColor),
          );
        })(),
        // L'ORIGINAL, sous la traduction — et la langue dont il vient.
        if (translated != null && (m.content ?? '').trim().isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            (m.content ?? '').trim(),
            style: TextStyle(fontSize: 12.5, color: onSubColor),
          ),
          const SizedBox(height: 2),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.translate, size: 11, color: onSubColor),
            const SizedBox(width: 4),
            Text(
              // « traduit de l'anglais » quand la langue est connue ; le
              // libellé nu sinon — une traduction dont on ignore la source
              // reste une traduction, et le taire vaut mieux que d'inventer.
              _sourceTraduction[m.id] != null
                  ? tr(context, 'translated_from').replaceFirst(
                      '{langue}', nomAutonyme(_sourceTraduction[m.id]!))
                  : tr(context, 'translated'),
              style: TextStyle(
                  fontSize: 10, fontStyle: FontStyle.italic, color: onSubColor),
            ),
          ]),
        ],
        if ((m.content ?? '').isNotEmpty) ...[
          buildLinkPreview(m.content!, mine),
          (() {
            final gps = extractGpsCoords(m.content!);
            return gps != null
                ? GpsPreview(lat: gps.lat, lng: gps.lng, isMe: mine)
                : const SizedBox.shrink();
          })(),
        ],
        if (!m.isDeleted && (m.content ?? '').isNotEmpty) ...[
          (() {
            final buttonMatches =
                RegExp(r'\[([^\]]+)\]').allMatches(m.content!);
            if (buttonMatches.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: buttonMatches.map((bm) {
                  final btnTitle = bm.group(1) ?? '';
                  return GestureDetector(
                    onTap: () {
                      setState(() => _replyTo = m);
                      _inputCtrl.text = btnTitle;
                      _send();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: mine
                            ? Colors.white.withOpacity(0.2)
                            : _accent.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(16),
                        border:
                            Border.all(color: mine ? Colors.white54 : _accent),
                      ),
                      child: Text(
                        btnTitle,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: mine ? Colors.white : _accent,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            );
          })(),
        ],
        // L'ancien encadré « Traduction » sous le message a disparu : la
        // traduction est passée EN HAUT, à la place du texte principal, et
        // l'original juste sous elle. Voir le bloc de texte ci-dessus.
        if (isTranslating) ...[
          const SizedBox(height: 4),
          Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: onSubColor)),
            const SizedBox(width: 6),
            Text(tr(context, 'translating'),
                style: TextStyle(fontSize: 10, color: onSubColor))
          ]),
        ],
        /*
         * 🔴 UNE BULLE SANS TEXTE DOIT DIRE POURQUOI.
         *
         * 🐛 Elle n'affichait RIEN — et comme le pense-bête « Traduire » se
         * pose sous tout message TEXT, c'est LUI qu'on lisait à la place du
         * message. Sur un second appareil, une conversation entière se lisait
         * « Traduire, Traduire, Traduire ».
         *
         * ⚠️ C'EST UN ÉTAT LÉGITIME, PAS UNE PANNE : le texte d'un message
         * chiffré ne vit que chez les appareils à qui une enveloppe était
         * adressée, plus l'archive. Un téléphone ajouté après coup n'a ni
         * l'une ni l'autre pour les messages d'avant.
         *
         * ⚠️ ET ON RETIRE « TRADUIRE » : proposer de traduire le vide est une
         * promesse qu'on ne peut pas tenir.
         */
        if ((m.type == 'TEXT' || m.type == 'STICKER') && (m.content ?? '').isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              // Groupe : la clé arrive (lot 7) — ce n'est pas une perte.
              tr(context, _attenteCle.contains(m.id) ? 'e2ee_attente_cle_groupe' : 'e2ee_texte_indisponible'),
              style: TextStyle(
                fontSize: 11,
                color: onSubColor.withOpacity(0.85),
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        // Pas dans un GROUPE ni chez le compte OFFICIEL (21/11/2026, demande
        // du user) : sous chaque message d'un fil à plusieurs voix, le
        // pense-bête se répétait de bulle en bulle. L'appui sur la bulle
        // traduit toujours.
        if (!widget.isGroup &&
            !_officiel &&
            !isTranslating &&
            translated == null &&
            m.type == 'TEXT' &&
            (m.content ?? '').isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(tr(context, 'translate'),
                  style: TextStyle(
                      fontSize: 10,
                      color: onSubColor.withOpacity(0.8),
                      fontStyle: FontStyle.italic))),
        const SizedBox(height: 2),
        _timestampRow(m, mine, onSubColor),
      ]),
    );
  }

  /// Vrai pendant une passe de traduction automatique — une seule à la fois.
  bool _autoEnCours = false;

  /// La langue qu'il faudrait installer pour que l'automatique fasse son
  /// travail dans cette conversation.
  ///
  /// 🔴 SANS CE BANDEAU, LA FONCTION EST SILENCIEUSEMENT INERTE — c'est le
  /// défaut signalé par le user le 31/08/2026 : « j'ai activé la traduction
  /// automatique, il faut encore appuyer sur Traduire ». La passe automatique
  /// s'arrête sur chaque message dont le modèle de langue n'est pas installé,
  /// et elle ne télécharge jamais rien d'elle-même — à raison, mais rien ne le
  /// disait. L'utilisateur voyait donc un interrupteur allumé qui ne faisait
  /// rien.
  String? _langueManquante;

  /// La langue de l'interlocuteur était-elle DÉJÀ fixée quand la passe a buté ?
  ///
  /// Ce qui manque n'est alors plus la langue, mais le paquet : proposer de
  /// « fixer la langue » à quelqu'un qui vient de le faire serait une boucle.
  /// Le bandeau repasse dans ce cas à sa proposition d'installation.
  bool _langueManquanteFixee = false;

  /// Le bandeau affiché quand la traduction automatique ne peut pas travailler.
  ///
  /// 🔴 IL INVITE À FIXER LA LANGUE, PAS À TÉLÉCHARGER — demande du user du
  /// 11/09/2026. La langue devinée sur quelques mots est souvent fausse, et
  /// installer le mauvais paquet coûte des dizaines de mégaoctets pour rien.
  /// Dire de qui l'on parle règle les deux : le paquet juste s'installe dans la
  /// foulée, par le même chemin que la fiche du contact.
  ///
  /// Un geste, pas une notification : le téléchargement reste déclenché par
  /// l'utilisateur, avec la confirmation habituelle qui annonce le poids.
  Widget _bandeauLangueManquante() {
    final langue = _langueManquante;
    if (langue == null || !TraductionAuto.instance.activee || _sansTraduction) {
      return const SizedBox.shrink();
    }
    // Un groupe n'a pas UN interlocuteur : plusieurs personnes y écrivent, et
    // `_langueManquante` est une langue, pas quelqu'un. L'ancienne proposition
    // d'installation y reste donc la bonne.
    final uid = widget.otherUserId;
    if (!widget.isGroup && uid != null && !_langueManquanteFixee) {
      return Material(
        color: AlanyaColors.gold.withValues(alpha: 0.18),
        child: InkWell(
          onTap: _fixeLangueInterlocuteur,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            child: Row(children: [
              Icon(Icons.translate, size: 16, color: _iconNeutral),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr(context, 'chat_fix_language', {'nom': widget.title}),
                  style: TextStyle(fontSize: 12.5, color: _iconNeutral),
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: _iconNeutral),
            ]),
          ),
        ),
      );
    }
    return Material(
      color: AlanyaColors.gold.withValues(alpha: 0.18),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        child: Row(children: [
          Icon(Icons.translate, size: 16, color: _iconNeutral),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              tr(context, 'auto_translation_install', {'langue': nomAutonyme(langue)}),
              style: TextStyle(fontSize: 12.5, color: _iconNeutral),
            ),
          ),
          TextButton(
            onPressed: () => _installeLangueManquante(langue),
            child: Text(tr(context, 'install_action')),
          ),
        ]),
      ),
    );
  }

  /// Ouvre la liste des langues pour l'interlocuteur, depuis le bandeau.
  ///
  /// Même chemin que « Langue de {nom} » dans la fiche du contact, y compris
  /// l'installation du paquet dans la foulée.
  Future<void> _fixeLangueInterlocuteur() async {
    final uid = widget.otherUserId;
    if (uid == null) return;
    final choix = await choisirLangueInterlocuteur(
      context,
      userId: uid,
      nom: widget.title,
    );
    if (choix == null || !mounted) return;
    if (choix.langue != null) {
      await installerCoupleSiNecessaire(context, choix.langue!);
      if (!mounted) return;
    }
    // Le bandeau repart de zéro : la passe le repose aussitôt s'il manque
    // encore quelque chose, avec cette fois la langue que l'on vient de fixer.
    setState(() {
      _langueManquante = null;
      _langueManquanteFixee = false;
    });
    _traduitAutomatiquement();
  }

  Future<void> _installeLangueManquante(String source) async {
    final cible = context.read<LocaleController>().languageCode;
    final manquantes = await nomsLanguesManquantes(source, cible);
    if (!mounted) return;
    final libelle =
        manquantes.isEmpty ? nomAutonyme(source) : manquantes.join(" + ");
    if (!await confirmerInstallationLangues(context, libelle)) return;
    if (!mounted) return;
    var installe = await telechargerCouple(source, cible);
    if (!installe &&
        wifiExige &&
        mounted &&
        await proposerDonneesMobiles(context)) {
      installe = await telechargerCouple(source, cible, wifiSeulement: false);
    }
    if (!mounted) return;
    if (!installe) {
      _messageTraduction('translation_download_failed');
      return;
    }
    setState(() {
      _langueManquante = null;
      _langueManquanteFixee = false;
    });
    // La passe reprend aussitôt : les messages qui l'attendaient sont
    // maintenant traduisibles, et l'utilisateur vient de le demander.
    _traduitAutomatiquement();
  }

  /// Combien de messages récents la passe automatique examine.
  ///
  /// ⚠️ PAS TOUT L'HISTORIQUE. Ouvrir une conversation de deux mille messages
  /// ne doit pas lancer deux mille détections de langue : on traduit ce qui est
  /// sous les yeux, et la remontée du fil s'occupera du reste au fur et à
  /// mesure. Les traductions étant conservées, le travail ne se refait pas.
  static const int _fenetreAuto = 30;

  /// Sous cette longueur, il n'y a rien à traduire du tout.
  ///
  /// 🔴 ABAISSÉ DE 15 À 1 LE 31/08/2026, et c'était LA cause du défaut signalé
  /// par le user : « j'envoie plein de hello, ils ne sont pas traduits
  /// automatiquement, et pourtant quand je clique sur traduire ça passe ».
  /// « hello » fait cinq caractères — la passe automatique le sautait, message
  /// après message, pendant que le bouton, lui, n'a jamais eu de plancher.
  ///
  /// Le plancher de 15 venait de la crainte des mauvaises détections sur un
  /// texte court. Cette crainte est fondée, mais elle ne justifiait pas de
  /// rendre la fonction inerte sur les messages les plus fréquents d'une
  /// conversation : **l'automatique doit faire ce que fait le bouton**, sans
  /// quoi il ne mérite pas son nom.
  ///
  /// ⚠️ CE QUE ÇA COÛTE, ASSUMÉ : sur un « hello » d'un correspondant inconnu,
  /// la langue devinée peut être fausse, et la traduction affichée sera fausse
  /// aussi — exactement ce que le bouton produisait déjà dans ce cas. Trois
  /// garde-fous limitent la casse : une langue FIXÉE court-circuite la
  /// devinette, la langue APPRISE du correspondant passe avant elle, et
  /// l'original reste affiché sous la traduction — une bêtise se voit.
  ///
  /// ⚠️ MIS À 1 SUR DEMANDE EXPLICITE DU USER (« arrête cette limite de
  /// caractère, mets-le à 1 »). Le plancher ne sert donc plus qu'à écarter la
  /// chaîne VIDE : tout message qui porte au moins un caractère est candidat.
  static const int _minCaracteresAuto = 1;

  /// Types dont le `content` est de la PROSE.
  ///
  /// 🔴 LISTE BLANCHE, ET C'EST LE GARDE-FOU DU LOT. `CONTACT` et `LOCATION`
  /// stockent du JSON dans `content` : le passer à un traducteur détruirait le
  /// rendu de la bulle. Une liste noire laisserait un futur type filer au
  /// traducteur par défaut ; ici, il reste exclu tant que personne ne l'a
  /// explicitement autorisé.
  static const Set<String> _typesTraduisibles = {
    "TEXT",
    // Médias : seule leur légende est concernée, et elle vit dans `content`.
    "IMAGE",
    "VIDEO",
    "FILE",
  };

  /// TRADUIT AUTOMATIQUEMENT les messages reçus.
  ///
  /// 🔴 NE TÉLÉCHARGE JAMAIS RIEN. Si le couple de langues n'est pas installé,
  /// le message reste dans sa langue et le bouton « Traduire » fera la demande.
  /// Quelques dizaines de mégaoctets ne partent que d'un geste — la règle vaut
  /// d'autant plus ici que personne n'a rien demandé pour ce message-là.
  ///
  /// Les échecs sont silencieux : une passe automatique qui afficherait des
  /// erreurs harcèlerait l'utilisateur pour un service qu'il n'a pas sollicité
  /// message par message.
  Future<void> _traduitAutomatiquement() async {
    if (!TraductionAuto.instance.activee || !moteurAppareilPresent) return;
    if (_sansTraduction) return;
    if (_autoEnCours || !mounted) return;
    _autoEnCours = true;
    try {
      final cible = context.read<LocaleController>().languageCode;
      // Les plus récents d'abord : ce sont ceux qu'on regarde.
      final candidats = _messages.reversed.take(_fenetreAuto).toList();
      for (final m in candidats) {
        if (!mounted) return;
        if (!TraductionAuto.instance.activee) return;
        final texte = (m.content ?? '').trim();
        if (m.senderId == _myId) continue; // les messages REÇUS
        if (m.deletedAt != null) continue;
        if (!_typesTraduisibles.contains(m.type)) continue;
        if (_translations.containsKey(m.id)) continue;

        // La langue FIXÉE prime sur tout : passée à part, elle court-circuite
        // la détection au lieu de lui servir de repli.
        final fixee = await MemoireLangues.langueFixee(m.senderId);
        if (!mounted) return;
        // Un caractère : le plancher n'écarte plus que le message vide. Voir
        // `_minCaracteresAuto`, qui porte l'histoire de cette limite.
        if (texte.length < _minCaracteresAuto) continue;

        final connue = await MemoireLangues.langueDe(m.senderId);
        if (!mounted) return;
        final detection = await detecterSource(texte, cible,
            langueConnue: connue, langueImposee: fixee);
        if (!mounted) return;
        final source = detection.source;
        if (source != null && detection.fiable) {
          await MemoireLangues.retiens(m.senderId, source);
        }
        if (source == null) {
          // Rien à traduire : on le RETIENT quand même, sinon le détecteur
          // repasserait sur ce message à chaque ouverture du fil.
          await MessageCache.putTraduction(
            messageId: m.id,
            convId: widget.convId,
            texte: texte,
            langueSource: null,
            langueCible: cible,
          );
          continue;
        }
        // Le modèle manque : on s'arrête là pour ce message, sans rien
        // télécharger et sans rien retenir — il redeviendra candidat le jour où
        // la langue sera installée. Le bandeau le DIT, sans quoi l'interrupteur
        // resterait allumé sans effet visible.
        if (await etatCouple(source, cible) != EtatCouple.pret) {
          if (!mounted) return;
          // `fixee` dit lequel des deux bandeaux est juste : fixer la langue,
          // ou installer le paquet de celle qui est déjà fixée.
          if (_langueManquante != source ||
              _langueManquanteFixee != (fixee != null)) {
            setState(() {
              _langueManquante = source;
              _langueManquanteFixee = fixee != null;
            });
          }
          continue;
        }
        if (!mounted) return;

        try {
          final traduit = await traduireUnTexte(source, cible, texte);
          if (!mounted) return;
          setState(() {
            _translations[m.id] = traduit;
            _sourceTraduction[m.id] = source;
          });
          await MessageCache.putTraduction(
            messageId: m.id,
            convId: widget.convId,
            texte: traduit,
            langueSource: source,
            langueCible: cible,
          );
        } catch (_) {
          // Un échec ponctuel n'arrête pas la passe : les autres messages
          // n'ont pas à en souffrir.
        }
      }
    } finally {
      _autoEnCours = false;
    }
  }

  /// Traduit un message SUR L'APPAREIL, ou retire la traduction affichée.
  ///
  /// Le service en ligne a disparu : le texte du message ne quitte plus le
  /// téléphone. Contrepartie assumée — la première traduction vers une langue
  /// demande d'installer ses modèles, ce qui ne peut pas se faire en douce.
  Future<void> _translateMessage(Message m) async {
    final text = (m.content ?? '').trim();
    if (text.isEmpty) return;
    final cible = context.read<LocaleController>().languageCode;
    if (_translations.containsKey(m.id)) {
      setState(() {
        _translations.remove(m.id);
        _sourceTraduction.remove(m.id);
      });
      // Oubliée aussi en base : sans cela, elle reviendrait à la réouverture et
      // le geste de retrait passerait pour ignoré.
      await MessageCache.supprimeTraduction(m.id);
      return;
    }
    if (_translating.contains(m.id)) return;
    if (!moteurAppareilPresent) {
      _messageTraduction('translation_unsupported');
      return;
    }
    setState(() => _translating.add(m.id));
    try {
      // ⚠️ AUCUN REFUS ICI NON PLUS (règle du user) : `detecterSource` finit
      // toujours par proposer une source, et son `null` ne veut pas dire « je
      // ne sais pas » mais « rien à traduire » — traité juste en dessous en
      // affichant le texte tel quel.
      /*
       * 🔴 LA LANGUE DU CORRESPONDANT SERT D'INDICE (31/08/2026).
       *
       * Le user constatait que la détection « pointe très souvent sur la
       * mauvaise langue ». Un message de trois mots est indécidable — « merci »
       * est français, portugais et proche de l'italien — mais son AUTEUR écrit
       * presque toujours dans la même langue. On lui passe donc ce qu'on a
       * observé chez lui, et `detecterSource` ne s'en sert que si sa propre
       * détection n'ose pas se prononcer.
       */
      // Meme regle que la passe automatique : une langue fixee ne se discute pas.
      final fixee = await MemoireLangues.langueFixee(m.senderId);
      final connue = await MemoireLangues.langueDe(m.senderId);
      if (!mounted) return;
      final detection = await detecterSource(text, cible,
          langueConnue: connue, langueImposee: fixee);
      if (!mounted) return;
      final source = detection.source;
      // On n'apprend QUE des détections sûres : retenir une erreur la ferait
      // resservir à tous les messages suivants de cette personne.
      if (source != null && detection.fiable) {
        await MemoireLangues.retiens(m.senderId, source);
        if (!mounted) return;
      }
      if (source == null) {
        // Rien à traduire : le message est DÉJÀ dans la langue des réglages, ou
        // ne porte aucune langue (chiffres, émojis). Traduire un texte vers sa
        // propre langue, c'est ce texte — on le montre, plutôt que d'opposer un
        // message d'erreur à quelqu'un qui a simplement appuyé sur « Traduire ».
        setState(() => _translations[m.id] = text);
        // Retenue comme les autres : « rien à traduire » est une réponse, et la
        // recalculer à chaque ouverture ferait retourner le détecteur sur un
        // message dont on sait déjà qu'il n'y a rien à en tirer.
        await MessageCache.putTraduction(
          messageId: m.id,
          convId: widget.convId,
          texte: text,
          langueSource: null,
          langueCible: cible,
        );
        return;
      }
      final etat = await etatCouple(source, cible);
      if (!mounted) return;
      if (etat == EtatCouple.indisponible) {
        _messageTraduction('translation_unsupported');
        return;
      }
      if (etat == EtatCouple.aTelecharger) {
        // Le téléchargement DOIT partir d'un geste : quelques dizaines de Mo
        // ne s'imposent pas à quelqu'un qui a seulement appuyé sur « Traduire ».
        // Ne citer QUE ce qui manque : nommer une langue déjà installée faisait
        // croire que le téléchargement recommençait à chaque fois.
        final manquantes = await nomsLanguesManquantes(source, cible);
        if (!mounted) return;
        final libelle =
            manquantes.isEmpty ? nomAutonyme(source) : manquantes.join(" + ");
        final accepte = await confirmerInstallationLangues(context, libelle);
        if (!mounted || !accepte) return;
        var installe = await telechargerCouple(source, cible);
        // Le téléchargement n'accepte que le Wi-Fi par défaut. Sans cette
        // seconde question, un utilisateur en données mobiles restait devant un
        // « impossible » sans savoir pourquoi ni quoi faire.
        // Le repli n'est proposé que si le Wi-Fi était bien la contrainte.
        if (!installe &&
            wifiExige &&
            mounted &&
            await proposerDonneesMobiles(context)) {
          installe =
              await telechargerCouple(source, cible, wifiSeulement: false);
        }
        if (!mounted) return;
        if (!installe) {
          _messageTraduction('translation_download_failed');
          return;
        }
      }
      final traduit = await traduireUnTexte(source, cible, text);
      if (!mounted) return;
      setState(() {
        _translations[m.id] = traduit;
        _sourceTraduction[m.id] = source;
      });
      await MessageCache.putTraduction(
        messageId: m.id,
        convId: widget.convId,
        texte: traduit,
        langueSource: source,
        langueCible: cible,
      );
    } catch (_) {
      _messageTraduction('translation_failed');
    } finally {
      if (mounted) setState(() => _translating.remove(m.id));
    }
  }

  void _messageTraduction(String cle) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr(context, cle))));
  }


  // ══ TIME / DATE ══
  String _time(DateTime d) {
    final l = d.toLocal();
    return "${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}";
  }

  String _lastSeenLabel(DateTime d) {
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 1) return tr(context, 'presence_just_now');
    if (diff.inMinutes < 60) return tr(context, 'presence_min', {'n': '${diff.inMinutes}'});
    if (diff.inHours < 24) return tr(context, 'presence_hour', {'n': '${diff.inHours}'});
    return tr(context, 'presence_day', {'n': '${diff.inDays}'});
  }

  Widget _dateChip(String label) {
    return Center(
        child: Container(
            margin: const EdgeInsets.symmetric(vertical: 10),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
                color: _pillBg, borderRadius: BorderRadius.circular(10)),
            child: Text(label,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color:
                        _dark ? AlanyaColors.craie2 : AlanyaColors.grey600))));
  }

  String _dateLabel(DateTime d) {
    final l = d.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final msgDay = DateTime(l.year, l.month, l.day);
    final diff = today.difference(msgDay).inDays;
    if (diff == 0) return "Aujourd'hui";
    if (diff == 1) return "Hier";
    if (diff < 7) {
      const days = [
        'Lundi',
        'Mardi',
        'Mercredi',
        'Jeudi',
        'Vendredi',
        'Samedi',
        'Dimanche'
      ];
      return days[l.weekday - 1];
    }
    const months = [
      'janvier',
      'février',
      'mars',
      'avril',
      'mai',
      'juin',
      'juillet',
      'août',
      'septembre',
      'octobre',
      'novembre',
      'décembre'
    ];
    return "${l.day} ${months[l.month - 1]} ${l.year}";
  }

  bool _needsDateSeparator(int index) {
    if (index == 0) return true;
    final prev = _messages[index - 1].createdAt.toLocal();
    final curr = _messages[index].createdAt.toLocal();
    return prev.year != curr.year ||
        prev.month != curr.month ||
        prev.day != curr.day;
  }

  // ══════════════════════════════════════════════
  // COMPOSER (inchangé)
  // ══════════════════════════════════════════════
  /// À la place de la saisie, dans un fil avec le compte officiel : on dit
  /// pourquoi on ne peut pas écrire, comme les comptes d'entreprise de WhatsApp.
  /// PLUS MEMBRE (10/12/2026) : à la place du champ, ce qui l'explique.
  Widget _bandeauDepart(({bool exclu, String? par}) depart) {
    final texte = !depart.exclu
        ? tr(context, 'grp_quitte')
        : depart.par != null
            ? tr(context, 'grp_retire_par').replaceAll('{name}', depart.par!)
            : tr(context, 'grp_retire');
    return SafeArea(
      top: false,
      child: Container(
        width: double.infinity,
        color: _composerBg,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.group_off_outlined, size: 18, color: _muted),
          const SizedBox(width: 8),
          Flexible(
            child: Text(texte, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: _muted)),
          ),
        ]),
      ),
    );
  }

  /// MODE ANNONCE (01/11/2026) : à la place du champ, ce qui l'explique.
  Widget _bandeauAnnonce() {
    return SafeArea(
      top: false,
      child: Container(
        width: double.infinity,
        color: _composerBg,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.campaign_outlined, size: 18, color: _muted),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              tr(context, 'grp_only_admins_send'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: _muted),
            ),
          ),
        ]),
      ),
    );
  }

  /*
   * « RESTER / QUITTER » (01/11/2026, repris d'Alanya2026). Ajouté à un groupe
   * par quelqu'un, on peut refuser tout de suite. Le choix est retenu par le
   * serveur : la bannière quitte aussi les autres appareils du compte.
   */
  Widget _banniereArrivee() {
    return Material(
      color: _composerBg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(children: [
          Expanded(
            child: Text(tr(context, 'grp_join_banner'),
                style: TextStyle(fontSize: 13.5, color: _muted)),
          ),
          TextButton(
            onPressed: _quitterDepuisBanniere,
            child: Text(tr(context, 'grp_leave_short'),
                style: TextStyle(color: dangerOf(context))),
          ),
          const SizedBox(width: 4),
          FilledButton(
            onPressed: _resterDansGroupe,
            child: Text(tr(context, 'grp_stay')),
          ),
        ]),
      ),
    );
  }

  Future<void> _resterDansGroupe() async {
    final repo = context.read<ChatRepository>();
    // La bannière part tout de suite ; un échec la ramènera au prochain
    // chargement des membres.
    setState(() => _reglagesGroupe = _reglagesGroupe?.copyWith(arriveeAConfirmer: false));
    try {
      await repo.resterDansGroupe(widget.convId);
    } catch (_) {}
  }

  Future<void> _quitterDepuisBanniere() async {
    final repo = context.read<ChatRepository>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(ctx, 'grp_leave_q')),
        content: Text(tr(ctx, 'grp_leave_body')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr(ctx, 'cancel'))),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr(ctx, 'leave_action'), style: TextStyle(color: dangerOf(ctx))),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await repo.leaveGroup(widget.convId);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) showAppSnackBar(tr(context, 'grp_leave_failed'));
    }
  }

  Widget _bandeauOfficiel() {
    return SafeArea(
      top: false,
      child: Container(
        width: double.infinity,
        color: _composerBg,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Text(
          tr(
              context,
              _badge?.type == 'organisation'
                  ? 'organisation_pas_de_reponse'
                  : 'officiel_pas_de_reponse'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: _muted),
        ),
      ),
    );
  }

  Widget _composer() {
    if (_recordLocked) {
      return SafeArea(
          top: false,
          child: Container(
              padding: const EdgeInsets.all(8),
              color: _composerBg,
              child: Row(children: [
                GestureDetector(
                    onTap: () => _stopVoiceRecord(cancel: true),
                    child: CircleAvatar(
                        backgroundColor: _dark
                            ? AlanyaColors.erreurNuit
                            : Colors.red.shade400,
                        child: const Icon(Icons.delete_outline,
                            color: Colors.white))),
                const SizedBox(width: 8),
                Expanded(
                    child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                            color: _recordBg,
                            borderRadius: BorderRadius.circular(24)),
                        child: Row(children: [
                          Icon(Icons.fiber_manual_record,
                              color: _danger, size: 14),
                          const SizedBox(width: 8),
                          Text(_formatDuration(_recordDuration),
                              style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: _dark
                                      ? AlanyaColors.erreurNuit
                                      : Colors.red.shade700,
                                  fontSize: 15)),
                          const Spacer(),
                          Icon(Icons.lock,
                              color: _dark
                                  ? AlanyaColors.erreurNuit
                                  : Colors.red.shade400,
                              size: 18),
                          const SizedBox(width: 4),
                          Text(tr(context, 'recording_locked'),
                              style: TextStyle(fontSize: 13, color: _muted)),
                        ]))),
                // Le « 1 » de WhatsApp : ce vocal partira à vue unique.
                IconButton(
                  tooltip: tr(context, 'vu_activer'),
                  onPressed: () {
                    setState(() => _vocalVueUnique = !_vocalVueUnique);
                    if (_vocalVueUnique) {
                      showAppSnackBar(tr(context, 'vu_active_info'));
                    }
                  },
                  icon: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _vocalVueUnique ? _accent : Colors.transparent,
                    ),
                    child: PastilleVueUnique(
                        taille: 24,
                        couleur: _vocalVueUnique ? Colors.white : _muted),
                  ),
                ),
                GestureDetector(
                    onTap: _uploading ? null : () => _stopVoiceRecord(),
                    child: CircleAvatar(
                        backgroundColor: _accent,
                        child: const Icon(Icons.send, color: Colors.white))),
              ])));
    }
    return SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_editing != null)
            Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                color: _composerBg,
                child: Row(children: [
                  Icon(Icons.edit_outlined, size: 18, color: _positive),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(tr(context, 'edit_message'),
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: _positive)),
                        Text(_editing!.content ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: _muted)),
                      ])),
                  GestureDetector(
                      onTap: _cancelEdit,
                      child: Icon(Icons.close, size: 20, color: _muted)),
                ])),
          if (_replyTo != null && _editing == null) _barreReponse(),
          Container(
              padding: const EdgeInsets.all(8),
              color: _composerBg,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                _formatBar(),
                _compteurLongueur(),
                Row(children: [
                  // Ordre repris de la maquette : TOUT est dans le champ — smiley contre
                  // le bord gauche, « A » et trombone contre le bord droit. Seul le
                  // bouton rond reste à l'extérieur. Le smiley et le trombone étaient
                  // auparavant posés hors du champ, où ils lui volaient de la largeur.
                  Expanded(
                      child: _recording
                          ? _recordingBar()
                          : TextField(
                              controller: _inputCtrl,
                              focusNode: _inputFocus,
                              minLines: 1,
                              maxLines: 6,
                              // Entrée va à la ligne, et c'est le bouton qui
                              // envoie — comme WhatsApp (14/12/2026). Elle
                              // envoyait : un message de plusieurs lignes ne
                              // pouvait pas s'écrire normalement.
                              keyboardType: TextInputType.multiline,
                              textInputAction: TextInputAction.newline,
                              onChanged: _onInputChanged,
                              // La colonne `message.content` est un VARCHAR(500) :
                              // au-delà, le serveur COUPE. Borner la saisie évite
                              // d'écrire un texte qui arriverait amputé sans
                              // avertissement.
                              //
                              // `inputFormatters` et NON `maxLength` : ce dernier
                              // impose son propre compteur sous le champ, qui
                              // pousserait le composeur vers le haut EN
                              // PERMANENCE. Le compteur ci-dessous ne se montre
                              // qu'à l'approche de la limite.
                              //
                              // Le formateur borne aussi le COLLER, pas seulement
                              // la frappe — c'est le cas qui compte, personne ne
                              // tape 500 caractères à la main.
                              inputFormatters: [
                                // Les listes d'abord : la limite de longueur a
                                // le dernier mot.
                                const FormateurListe(),
                                LengthLimitingTextInputFormatter(
                                    longueurMaxContenu),
                              ],
                              // Second chemin, celui de WhatsApp : sélectionner du texte, puis
                              // choisir la mise en forme dans le menu contextuel, à la suite de
                              // Couper / Copier / Coller. On repart des entrées natives plutôt que
                              // de les remplacer, sinon on perdrait le presse-papiers.
                              //
                              // Les libellés sont résolus avec le `context` de l'écran, pas celui
                              // du constructeur de menu : la traduction passe par un Provider, et
                              // l'observer depuis un contexte plus profond n'apporterait rien.
                              contextMenuBuilder:
                                  (menuContext, editableState) =>
                                      AdaptiveTextSelectionToolbar.buttonItems(
                                anchors: editableState.contextMenuAnchors,
                                buttonItems: [
                                  ...editableState.contextMenuButtonItems,
                                  for (final m in MarqueurWhatsApp.tous)
                                    ContextMenuButtonItem(
                                      label: tr(context, m.cleTraduction),
                                      onPressed: () {
                                        editableState.hideToolbar();
                                        appliqueMarqueur(_inputCtrl, m.code);
                                      },
                                    ),
                                ],
                              ),
                              decoration: InputDecoration(
                                hintText: tr(context, 'write_message'),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 10),
                                // Smiley À L'INTÉRIEUR du champ, contre le bord gauche.
                                prefixIcon: IconButton(
                                  tooltip: tr(context, 'emojis'),
                                  icon: Icon(
                                      _emojiPanelOpen
                                          ? Icons.keyboard
                                          : Icons.emoji_emotions_outlined,
                                      color: _emojiPanelOpen
                                          ? _accent
                                          : _iconNeutral),
                                  onPressed: () {
                                    setState(() =>
                                        _emojiPanelOpen = !_emojiPanelOpen);
                                    // Le panneau et le clavier système se disputent le bas de
                                    // l'écran : ouvrir l'un doit refermer l'autre, sinon le
                                    // composeur remonte deux fois et masque la conversation.
                                    if (_emojiPanelOpen) {
                                      FocusScope.of(context).unfocus();
                                    } else {
                                      _inputFocus.requestFocus();
                                    }
                                  },
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                      minWidth: 40, minHeight: 40),
                                ),
                                prefixIconConstraints: const BoxConstraints(
                                    minWidth: 44, minHeight: 40),
                                // Bouton « A » À L'INTÉRIEUR du champ, contre le bord droit. Il
                                // était auparavant posé à côté du trombone, hors du champ : il
                                // volait de la largeur à la saisie et se lisait comme une action
                                // d'envoi de plus, au lieu d'un réglage du texte en cours.
                                // « A » puis le trombone, tous deux À L'INTÉRIEUR du champ contre
                                // le bord droit. Le trombone les rejoint : posé à gauche, hors du
                                // champ, il volait de la largeur à la saisie.
                                suffixIcon: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: tr(context, 'formatting'),
                                        icon: _iconeFormatA(_formatBarOpen
                                            ? _accent
                                            : _iconNeutral),
                                        onPressed: () => setState(() =>
                                            _formatBarOpen = !_formatBarOpen),
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(
                                            minWidth: 36, minHeight: 36),
                                      ),
                                      IconButton(
                                        tooltip: tr(context, 'attach_file'),
                                        icon: _uploading
                                            ? const SizedBox(
                                                width: 20,
                                                height: 20,
                                                child:
                                                    CircularProgressIndicator(
                                                        strokeWidth: 2))
                                            : Icon(Icons.attach_file,
                                                color: _iconNeutral),
                                        onPressed: _uploading
                                            ? null
                                            : _pickAndSendFile,
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(
                                            minWidth: 36, minHeight: 36),
                                      ),
                                      const SizedBox(width: 4),
                                    ]),
                                // Sans ces contraintes, l'icône suffixe impose sa hauteur minimale
                                // de 48 px au champ, qui grossit alors visiblement.
                                suffixIconConstraints: const BoxConstraints(
                                    minWidth: 40, minHeight: 40),
                              ),
                            )),
                  const SizedBox(width: 8),
                  // UN SEUL bouton rond, qui bascule. Le micro et l'envoi s'affichaient
                  // tous les deux en permanence : deux boutons dont un seul avait du sens
                  // à un instant donné.
                  _hasText && !_recording
                      ? CircleAvatar(
                          backgroundColor: _accent,
                          child: IconButton(
                              tooltip: tr(context, 'send'),
                              icon: const Icon(Icons.send, color: Colors.white),
                              onPressed: _send))
                      : _micButton(),
                ]),
                if (_emojiPanelOpen && !_recording) _emojiPanel(),
              ])),
        ]));
  }

  /// « A » souligné d'une barre épaisse, symbole de la mise en forme.
  ///
  /// Dessiné plutôt que pris dans `Icons.text_format` : le glyphe Material
  /// porte un trait d'un pixel qui se perd à cette taille. Ici la barre fait
  /// 3 px et toute la largeur de la lettre, comme sur la maquette. Elle prend
  /// la couleur de la lettre, donc elle vire à l'accent quand la barre de mise
  /// en forme est dépliée.
  Widget _iconeFormatA(Color couleur) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          "A",
          style: TextStyle(
            color: couleur,
            fontSize: 17,
            fontWeight: FontWeight.w600,
            height: 1.05,
          ),
        ),
        const SizedBox(height: 2),
        Container(width: 17, height: 3, color: couleur),
      ],
    );
  }

  /// Le sélecteur complet — même catalogue que le web, avec les récents et
  /// une recherche. Il remplace une grille figée de 24 emojis (02/10/2026).
  ///
  /// Les emojis restent du TEXTE : ils partent dans un message normal, sans
  /// rien changer au protocole.
  Widget _emojiPanel() {
    return Container(
      height: 300,
      margin: const EdgeInsets.only(top: 6),
      // L'onglet Stickers s'ajoute quand la console les a ouverts (24/10/2026).
      child: SelecteurEmojis(onChoisir: _insereEmoji, onSticker: _envoyerSticker),
    );
  }

  Widget _recordingBar() {
    return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
            color: _recordBg, borderRadius: BorderRadius.circular(24)),
        child: Row(children: [
          Icon(Icons.fiber_manual_record, color: _danger, size: 14),
          const SizedBox(width: 8),
          Text(_formatDuration(_recordDuration),
              style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: _dark ? AlanyaColors.erreurNuit : Colors.red.shade700,
                  fontSize: 15)),
          const SizedBox(width: 12),
          Expanded(
              child: Text(tr(context, 'slide_up_to_lock'),
                  style: TextStyle(fontSize: 13, color: _muted),
                  textAlign: TextAlign.center)),
          Icon(Icons.keyboard_arrow_up,
              color: _dark ? AlanyaColors.craie2 : Colors.black38, size: 20),
        ]));
  }

  Widget _micButton() {
    // Le micro grandit dès l'appui et garde SA couleur. Il virait au rouge
    // instantanément, ce qui donnait l'impression d'une alerte plutôt que d'un
    // enregistrement en cours — WhatsApp ne change pas la couleur du bouton,
    // c'est la barre du composeur qui signale l'enregistrement.
    final actif = _micHeld || _recording;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPressStart: (_) {
        setState(() => _micHeld = true);
        _startVoiceRecord();
      },
      onLongPressMoveUpdate: (details) {
        if (details.offsetFromOrigin.dy < -60 && _recording && !_recordLocked) {
          // `_micHeld` remis à faux ICI, et c'est indispensable. Le verrouillage
          // fait basculer _composer() sur une autre branche, qui retire ce
          // GestureDetector de l'arbre : supprimé en pleine gestuelle, il ne
          // déclenchera jamais son onLongPressEnd. Sans cette ligne, _micHeld
          // restait vrai pour toujours et le micro demeurait agrandi après
          // l'envoi ou la suppression du vocal.
          setState(() {
            _recordLocked = true;
            _micHeld = false;
          });
        }
      },
      onLongPressEnd: (_) {
        setState(() => _micHeld = false);
        if (_recording && !_recordLocked) _stopVoiceRecord();
      },
      onLongPressCancel: () {
        setState(() => _micHeld = false);
        if (_recording && !_recordLocked) _stopVoiceRecord(cancel: true);
      },
      // AnimatedScale : la mise à l'échelle est une transformation de PEINTURE,
      // elle ne change pas la place occupée dans la rangée. Le micro déborde
      // par-dessus le composeur sans rien décaler, comme sur WhatsApp.
      child: AnimatedScale(
        scale: actif ? 2.0 : 1.0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutBack,
        child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              CircleAvatar(
                backgroundColor: _dark
                    ? AlanyaColors.terracottaNuit
                    : AlanyaColors.chocolate,
                child: Icon(actif ? Icons.mic : Icons.mic_none,
                    color: Colors.white, size: 22),
              ),
              if (_recording && !_recordLocked) _indicateurCadenas(),
            ]),
      ),
    );
  }

  /// Cadenas au-dessus du micro, avec un chevron qui bat vers le haut.
  ///
  /// C'est l'affordance de WhatsApp : elle dit « glisse vers le haut » sans
  /// texte. Le battement est ce qui la rend lisible — un cadenas immobile
  /// ressemble à un état, pas à une invitation.
  ///
  /// Positionné en coordonnées NÉGATIVES dans un Stack en `Clip.none`, donc
  /// dessiné au-dessus du bouton sans agrandir sa zone tactile.
  Widget _indicateurCadenas() {
    return Positioned(
      top: -34,
      child: AnimatedBuilder(
        animation: _lockPulse,
        builder: (context, child) {
          // Le chevron monte de 4 px et s'estompe en haut de course ; le
          // cadenas, lui, reste fixe : c'est le point d'arrivée.
          final t = Curves.easeInOut.transform(_lockPulse.value);
          return Column(mainAxisSize: MainAxisSize.min, children: [
            Opacity(
              opacity: 0.35 + 0.65 * (1 - t),
              child: Transform.translate(
                offset: Offset(0, -4 * t),
                child: const Icon(Icons.keyboard_arrow_up,
                    color: Colors.white, size: 18),
              ),
            ),
            child!,
          ]);
        },
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.6),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.lock_open, color: Colors.white, size: 14),
        ),
      ),
    );
  }

  /// Barre de mise en forme, dépliée par le bouton « A » du composeur.
  ///
  /// C'est le chemin « pour les pressés » : pas besoin de connaître les
  /// marqueurs. Un appui insère `**` et pose le curseur entre les deux ; si du
  /// texte est sélectionné, il est enveloppé à la place.
  ///
  /// `AnimatedSize` plutôt qu'un `if` sec : la barre pousse le champ de saisie
  /// vers le bas, et un saut brutal juste au-dessus du clavier se voit.
  /// Compteur « reste N caractères », visible seulement à l'approche du plafond.
  ///
  /// Il ne s'affiche qu'à partir de 50 caractères de la fin : un compteur
  /// toujours présent occuperait une ligne du composeur pour une limite que la
  /// quasi-totalité des messages n'atteint jamais — le message médian fait
  /// quelques dizaines de caractères.
  ///
  /// ⚠️ `ValueListenableBuilder` et NON un `setState` dans `_onInputChanged` :
  /// cet écran fait plus de 5 000 lignes, et le reconstruire à CHAQUE frappe
  /// pour rafraîchir un compteur coûterait bien plus que ce qu'il affiche. Ici
  /// seul le compteur se reconstruit.
  Widget _compteurLongueur() {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _inputCtrl,
      builder: (context, valeur, _) {
        final restant = longueurMaxContenu - valeur.text.length;
        if (restant > 50) return const SizedBox.shrink();
        // À zéro, la saisie est bloquée par le formateur : le compteur devient
        // rouge pour expliquer pourquoi le clavier « ne répond plus ».
        final limiteAtteinte = restant <= 0;
        return Padding(
          padding: const EdgeInsets.only(right: 12, bottom: 2),
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              "$restant",
              style: TextStyle(
                fontSize: 11,
                fontWeight: limiteAtteinte ? FontWeight.w600 : FontWeight.w400,
                color: limiteAtteinte
                    ? Theme.of(context).colorScheme.error
                    : _iconNeutral,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _formatBar() {
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      alignment: Alignment.bottomCenter,
      child: (!_formatBarOpen || _recording)
          ? const SizedBox(width: double.infinity, height: 0)
          : Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final m in MarqueurWhatsApp.tous)
                    IconButton(
                      tooltip: tr(context, m.cleTraduction),
                      icon: Icon(m.icone, color: _iconNeutral),
                      onPressed: () {
                        appliqueMarqueur(_inputCtrl, m.code);
                        // Rendre le focus : l'appui sur l'icône le retire du
                        // champ, et le curseur qu'on vient de placer serait
                        // invisible sans clavier.
                        _inputFocus.requestFocus();
                      },
                    ),
                ],
              ),
            ),
    );
  }
}

// ══════════════════════════════════════════════
// SWIPE TO REPLY
// ══════════════════════════════════════════════
class _SwipeToReply extends StatefulWidget {
  final Widget child;
  final VoidCallback onReply;
  const _SwipeToReply({required this.child, required this.onReply});
  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  double _dragExtent = 0;
  static const _threshold = 50.0;
  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 200));
    _ctrl.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _dragExtent = 0;
        _ctrl.value = 0;
      }
    });
    _ctrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final offset =
        _ctrl.isAnimating ? _dragExtent * (1 - _ctrl.value) : _dragExtent;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (d) {
        setState(() {
          _dragExtent = (_dragExtent + d.delta.dx).clamp(0.0, _threshold * 1.4);
        });
      },
      onHorizontalDragEnd: (_) {
        if (_dragExtent >= _threshold) widget.onReply();
        _ctrl.forward(from: 0);
      },
      child: Stack(clipBehavior: Clip.none, children: [
        Transform.translate(offset: Offset(offset, 0), child: widget.child),
        if (offset > 5)
          Positioned(
              left: offset - 28,
              top: 0,
              bottom: 0,
              child: Center(
                  child: Icon(Icons.reply_rounded,
                      color: themed(context,
                          light: Colors.grey.shade400,
                          dark: AlanyaColors.craie2),
                      size: 22))),
      ]),
    );
  }
}

// ══════════════════════════════════════════════
// FORWARD PICKER
// ══════════════════════════════════════════════
class _ForwardPicker extends StatefulWidget {
  const _ForwardPicker({required this.conversations, required this.title});
  final List<Conversation> conversations;
  final String title;
  @override
  State<_ForwardPicker> createState() => _ForwardPickerState();
}

class _ForwardPickerState extends State<_ForwardPicker> {
  final Set<String> _selected = {};
  @override
  Widget build(BuildContext context) {
    return SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            Text(widget.title,
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const Spacer(),
            TextButton(
                onPressed: _selected.isEmpty
                    ? null
                    : () => Navigator.pop(context, _selected),
                child: Text(_selected.isEmpty ? '' : '${_selected.length}',
                    style: TextStyle(
                        color: _selected.isEmpty
                            ? themed(context,
                                light: Colors.grey, dark: AlanyaColors.craie2)
                            : themed(context,
                                light: AlanyaColors.terracotta,
                                dark: AlanyaColors.terracottaNuit),
                        fontWeight: FontWeight.bold))),
          ])),
      const Divider(height: 1),
      SizedBox(
          height: MediaQuery.of(context).size.height * 0.5,
          child: ListView.builder(
              shrinkWrap: true,
              itemCount: widget.conversations.length,
              itemBuilder: (_, i) {
                final conv = widget.conversations[i];
                final isSelected = _selected.contains(conv.id);
                return ListTile(
                  leading: CircleAvatar(
                      backgroundColor: isSelected
                          ? themed(context,
                              light: AlanyaColors.terracotta,
                              dark: AlanyaColors.terracottaNuit)
                          : themed(context,
                              light: AlanyaColors.sand,
                              dark: surfacesOf(context).surfaceHaute),
                      child: Icon(
                          isSelected
                              ? Icons.check
                              : (conv.isGroup ? Icons.group : Icons.person),
                          color: isSelected
                              ? Colors.white
                              : themed(context,
                                  light: AlanyaColors.chocolate,
                                  dark: AlanyaColors.craie2))),
                  title: Text(conv.title ?? tr(context, 'conversation')),
                  subtitle: conv.isGroup ? Text(tr(context, 'group_label')) : null,
                  onTap: () {
                    setState(() {
                      if (isSelected) {
                        _selected.remove(conv.id);
                      } else {
                        _selected.add(conv.id);
                      }
                    });
                  },
                );
              })),
      if (_selected.isNotEmpty)
        Padding(
            padding: const EdgeInsets.all(12),
            child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                        backgroundColor: AlanyaColors.terracotta,
                        foregroundColor: Colors.white),
                    onPressed: () => Navigator.pop(context, _selected),
                    icon: const Icon(Icons.send),
                    label: Text(tr(context, 'send'))))),
    ]));
  }
}

/// Overlay affiché lors de l'appui long sur un message : barrière transparente
/// (tap = fermer) + bulle de réactions flottante et animée, positionnée
/// au-dessus (ou au-dessous si le message est trop haut) du message ancré.
class _ReactionBarrier extends StatefulWidget {
  const _ReactionBarrier({
    required this.anchor,
    required this.mine,
    required this.emojis,
    required this.myEmoji,
    required this.onSelect,
    required this.onDismiss,
  });

  final Rect anchor;
  final bool mine;
  final List<String> emojis;
  final String? myEmoji;
  final void Function(String) onSelect;
  final VoidCallback onDismiss;

  @override
  State<_ReactionBarrier> createState() => _ReactionBarrierState();
}

class _ReactionBarrierState extends State<_ReactionBarrier>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    const pillHeight = 56.0;
    // Place la bulle au-dessus du message ; si pas de place (message trop haut),
    // on la place au-dessous.
    final minTop = media.padding.top + kToolbarHeight + 8;
    final wantTop = widget.anchor.top - pillHeight - 8;
    final showAbove = wantTop >= minTop;
    final top = showAbove ? wantTop : widget.anchor.bottom + 8;

    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      children: [
        // Barrière de fermeture (tap en dehors) — commence SOUS l'AppBar
        // contextuelle pour ne pas bloquer ses boutons (Répondre, etc.).
        Positioned(
          top: media.padding.top + kToolbarHeight,
          left: 0,
          right: 0,
          bottom: 0,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onDismiss,
            child: const SizedBox.expand(),
          ),
        ),
        Positioned(
          top: top,
          left: 12,
          right: 12,
          child: Align(
            alignment:
                widget.mine ? Alignment.centerRight : Alignment.centerLeft,
            child: ScaleTransition(
              scale: CurvedAnimation(parent: _c, curve: Curves.easeOutBack),
              alignment:
                  widget.mine ? Alignment.centerRight : Alignment.centerLeft,
              child: FadeTransition(
                opacity: _c,
                child: Material(
                  color: Colors.transparent,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    decoration: BoxDecoration(
                      color: dark ? surfacesOf(context).surface : Colors.white,
                      borderRadius: BorderRadius.circular(30),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.22),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: widget.emojis.map((e) {
                        final selected = e == widget.myEmoji;
                        return InkWell(
                          borderRadius: BorderRadius.circular(24),
                          onTap: () => widget.onSelect(e),
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 1),
                            padding: const EdgeInsets.all(7),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: selected
                                  ? themed(context,
                                          light: AlanyaColors.terracotta,
                                          dark: AlanyaColors.terracottaNuit)
                                      .withValues(alpha: 0.18)
                                  : Colors.transparent,
                            ),
                            child:
                                Text(e, style: const TextStyle(fontSize: 24)),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
