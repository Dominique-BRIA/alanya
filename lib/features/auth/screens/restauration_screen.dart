/// L'ÉCRAN ENTRE LA CONNEXION ET LA SESSION : l'historique chiffré revient.
///
/// 🐛 « QUAND JE ME CONNECTE SUR UN NOUVEAU TÉLÉPHONE, L'ARCHIVE NE SE CHARGE
/// PAS » (user, 28/09/2026). La restauration tournait en fond, invisible, et
/// chaque échec était avalé : un mot de passe changé, une archive protégée par
/// la seule clé de récupération, une coupure réseau — même résultat, rien.
///
/// Demande du user : un écran entre la connexion et la session, qui récupère
/// l'archive, la déchiffre, la range en local, et MONTRE où il en est.
///
/// ⚠️ « CONTINUER EN ARRIÈRE-PLAN » (choix du user) : un long historique ne
/// doit pas bloquer l'entrée. La restauration continue alors en fond — elle
/// ne dépend pas de cet écran — et les conversations se remplissent à mesure
/// (`E2eeSauvegarde.restaurations`).
///
/// ⚠️ LE MOT DE PASSE N'EST ÉCRIT NULLE PART : il traverse cet écran, le temps
/// d'ouvrir la serrure.
library;

import '../../../l10n/app_localizations.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../services/e2ee/e2ee_contacts_recuperation.dart';
import '../../../services/e2ee/e2ee_fournisseur.dart';
import '../../../core/device_registry.dart';
import '../../../core/realtime_client.dart';
import '../auth_controller.dart';
import '../../../services/e2ee/e2ee_sauvegarde.dart';
import '../restauration_progression.dart';

class RestaurationScreen extends StatefulWidget {
  const RestaurationScreen({super.key, required this.motDePasse});

  final String motDePasse;

  @override
  State<RestaurationScreen> createState() => _RestaurationScreenState();
}

class _RestaurationScreenState extends State<RestaurationScreen> {
  /*
   * 🔐 LE TROUSSEAU PROPOSÉ D'OFFICE (06/12/2026, accord du user).
   *
   * Très peu de comptes posaient la serrure « trousseau de l'appareil », qui
   * rouvre la sauvegarde d'un geste (empreinte, visage, code de l'appareil),
   * même après un mot de passe oublié. La sauvegarde vient d'être ouverte (ou
   * créée) ici : c'est le moment de la proposer, un seul bouton.
   *
   * Proposée seulement si le téléphone sait la fabriquer, si une sauvegarde
   * existe et si CET appareil n'a pas déjà la sienne. « Plus tard » la remet
   * à une connexion suivante, au plus tôt sept jours après. Même règle que le
   * web (`restauration.tsx`).
   */
  static const _reportTrousseau = Duration(days: 7);
  PileE2ee? _pileTrousseau;
  bool _poseEnCours = false;
  bool _echecTrousseau = false;
  ProgressionRestauration _progression = const ProgressionRestauration(
    EtapeRestauration.ouverture,
    0,
  );

  /// L'archive ne s'est pas ouverte avec le mot de passe, mais elle a une clé
  /// de récupération : on la propose, sans bloquer (27/11/2026).
  bool _proposerCle = false;
  final TextEditingController _mots = TextEditingController();
  bool _ouvertureEnCours = false;
  String? _erreur;

  /*
   * 🔴 COUCHE C (27/11/2026) : la sauvegarde reste fermée ici, mais un autre
   * appareil du compte a la clé. On la lui demande dès l'arrivée ; elle arrive
   * toute seule s'il est ouvert, ou plus tard (la veille la reprendra).
   */
  bool _attente = false;
  bool _refusParAppareil = false;
  bool _motsVisibles = false;
  /// La sauvegarde a encore une serrure « 12 mots » : la saisie les accepte.
  bool _avecMots = false;
  String? _idDemande;

  /*
   * 🔴 CHANTIER 2 (27/11/2026) : les contacts de récupération, troisième
   * sortie. Proposés quand la sauvegarde reste fermée et que deux contacts au
   * moins ont accepté.
   */
  bool _contactsActifs = false;
  bool _aideEnCours = false;
  String? _aideMessage;
  Timer? _minuterieAide;

  Future<void> _demanderAuxContacts(PileE2ee pile) async {
    setState(() => _aideMessage = null);
    final c = ContactsRecuperation(pile);
    final r = await c.demander(await DeviceRegistry.instance.deviceId());
    if (!mounted) return;
    if (!r.envoyee) {
      final date = r.jusquA == null
          ? '…'
          : MaterialLocalizations.of(context).formatMediumDate(r.jusquA!.toLocal());
      setState(() => _aideMessage =
          r.jusquA == null ? tr(context, 'recup_erreur') : tr(context, 'recup_trop').replaceAll('{date}', date));
      return;
    }
    setState(() => _aideEnCours = true);
    _minuterieAide?.cancel();
    _minuterieAide = Timer.periodic(const Duration(seconds: 4), (_) async {
      final issue = await c.relire(motDePasse: widget.motDePasse);
      if (!mounted || issue == IssueAide.attente) {
        if (mounted) setState(() {});
        return;
      }
      _minuterieAide?.cancel();
      if (issue == IssueAide.recue) {
        _minuterie?.cancel();
        setState(() {
          _aideEnCours = false;
          _attente = false;
          _proposerCle = false;
        });
        await _lancer();
        return;
      }
      setState(() {
        _aideEnCours = false;
        _aideMessage = tr(context, issue == IssueAide.refusee ? 'recup_refusee' : 'recup_echec');
      });
    });
  }
  Timer? _minuterie;
  StreamSubscription<Map<String, dynamic>>? _signaux;

  @override
  void dispose() {
    _minuterie?.cancel();
    _minuterieAide?.cancel();
    _signaux?.cancel();
    _mots.dispose();
    super.dispose();
  }

  void _attendreLaCle(PileE2ee pile) {
    _minuterie?.cancel();
    final rt = context.read<RealtimeClient>();
    var tours = 0;
    _minuterie = Timer.periodic(const Duration(seconds: 4), (_) {
      // Le signal se renvoie toutes les vingt secondes : le premier a pu partir
      // pendant que la socket se rouvrait, juste après la connexion.
      final id = _idDemande;
      if (++tours % 5 == 0 && id != null) rt.sendSignalSauvegarde('demande_cle', id: id);
      _relire(pile);
    });
    _signaux?.cancel();
    _signaux = context.read<RealtimeClient>().events.listen((e) {
      if (e['type'] == 'e2ee_sauvegarde' && e['quoi'] == 'demande_cle_traitee') _relire(pile);
    });
  }

  bool _lecture = false;

  Future<void> _relire(PileE2ee pile) async {
    if (_lecture || !mounted) return;
    _lecture = true;
    final r = await pile.sauvegarde
        .relireDemandeCle(pile.coffre, pile.compteId, motDePasse: widget.motDePasse);
    _lecture = false;
    if (!mounted || r == IssueDemande.attente) return;
    _minuterie?.cancel();
    _signaux?.cancel();
    if (r == IssueDemande.recue) {
      setState(() {
        _attente = false;
        _proposerCle = false;
      });
      // La clé est dans le coffre : la restauration reprend, et réussit.
      await _lancer();
      return;
    }
    setState(() {
      _attente = false;
      _refusParAppareil = r == IssueDemande.refusee;
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _lancer());
  }

  /// La pile de chiffrement du compte qui vient de se connecter.
  ///
  /// ⚠️ ELLE PEUT MANQUER UN INSTANT : `main.dart` la bâtit quand
  /// `AuthController` change, à la reconstruction suivante. On l'attend un
  /// peu, sans jamais bloquer : sans elle, on entre sans restaurer.
  Future<PileE2ee?> _pile() async {
    for (var i = 0; i < 50; i++) {
      if (!mounted) return null;
      final pile = context.e2ee;
      if (pile != null) return pile;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return null;
  }

  Future<void> _lancer() async {
    setState(() {
      _progression = const ProgressionRestauration(
        EtapeRestauration.ouverture,
        0,
      );
    });
    final pile = await _pile();
    if (!mounted) return;
    if (pile == null) {
      _entrer();
      return;
    }
    final r = await pile.sauvegarde.ouvrirEtRestaurer(
      widget.motDePasse,
      pile.coffre,
      compte: pile.compteId,
      suivi: (p) {
        if (mounted) setState(() => _progression = p);
      },
    );
    /*
     * 🔴 LA CLÉ DU COMPTE TOUT DE SUITE (chiffrement des groupes v2, 13/11/2026).
     *
     * 🐛 Un compte neuf, mis hors ligne juste après l'inscription puis ajouté à
     * un groupe chiffré, ne pouvait jamais lire ce groupe sans qu'un membre
     * revienne en ligne. Sa clé de compte n'était tirée qu'au démarrage, AVANT
     * que cet écran crée l'archive : sans clé maîtresse, rien. Sans clé de
     * compte sur le serveur, personne ne peut lui emballer la clé du groupe.
     *
     * La clé maîtresse vient d'être posée : on crée (ou reprend) la clé du
     * compte et on relit les groupes. En fond, sans retarder l'entrée.
     */
    unawaited(pile.fil.groupe.restaurerTous());
    // L'utilisateur a pu choisir « Continuer en arrière-plan » : l'écran n'est
    // plus là, la restauration, elle, est allée au bout.
    if (!mounted) return;
    if (r.issue == IssueConnexion.restauree ||
        r.issue == IssueConnexion.rienARestaurer) {
      // La sauvegarde est ouverte : le moment de proposer le trousseau.
      if (await _trousseauAProposer(pile)) {
        if (mounted) setState(() => _pileTrousseau = pile);
        return;
      }
      _entrer();
      return;
    }

    /*
     * 🔴 UNE SAUVEGARDE QUI NE S'OUVRE PAS N'ARRÊTE PLUS PERSONNE (décision du
     * user, 12/10/2026 : « l'utilisateur lambda ne doit même pas savoir que
     * l'application est chiffrée ; l'obliger à saisir des mots de passe pour
     * voir ses fichiers, c'est trop »).
     *
     * On entrait ici dans un écran qui demandait les douze mots de la clé de
     * récupération, juste après la connexion. Pour quelqu'un qui veut lire ses
     * messages, c'est une porte fermée à l'endroit exact où il croyait entrer —
     * et il ne comprend même pas de quoi on lui parle.
     *
     * ⚠️ RIEN N'EST PERDU, ET C'EST CE QUI REND CE SILENCE ACCEPTABLE :
     *   · les messages à venir arrivent normalement, par leurs enveloppes —
     *     la sauvegarde ne sert QU'À L'HISTORIQUE ANTÉRIEUR à cet appareil ;
     *   · le rattrapage (`_completerParArchive`) retente à chaque ouverture de
     *     conversation, et réussira dès que la clé sera là ;
     *   · la clé de récupération reste offerte dans Réglages › Sauvegarde
     *     chiffrée, pour qui la cherche.
     *
     * ⚠️ `fermee` N'EST PAS `echec` : la première est définitive (mot de passe
     * changé, archive protégée par la seule clé de récupération), la seconde
     * est passagère (réseau). Les deux entrent — mais seule la seconde mérite
     * qu'on retente, et le rattrapage s'en charge.
     *
     * 🔴 SAUF UNE PROPOSITION, DISCRÈTE (demande du user, 27/11/2026) : si
     * l'archive est fermée ET qu'elle a une clé de récupération, on la
     * propose — « Plus tard » entre aussitôt. Sans clé, rien à proposer.
     */
    if (r.issue == IssueConnexion.fermee) {
      final rt = context.read<RealtimeClient>();
      final reportee = await _propositionReportee();
      // Le code du compte (28/11/2026), ou les 12 mots pour qui les a.
      final secrets = await pile.sauvegarde.secretsDeRecuperation();
      final avecCle = secrets.code || secrets.mots;
      _avecMots = secrets.mots;
      // La demande aux autres appareils part dans tous les cas (couche C).
      final id = await pile.sauvegarde.demanderCleAuxAppareils(
        appareil: await DeviceRegistry.instance.deviceId(),
        libelle: DeviceRegistry.instance.libelle,
        motDePasse: widget.motDePasse,
        coffre: pile.coffre,
      );
      if (id != null) rt.sendSignalSauvegarde('demande_cle', id: id);
      _idDemande = id;
      if (!mounted) return;
      // Déjà proposée et remise à plus tard : on entre — la veille reprendra
      // la clé si elle arrive.
      bool actifs = false;
      try {
        actifs = (await ContactsRecuperation(pile).mesContacts()).actif;
      } catch (_) {}
      if (!mounted) return;
      if (!reportee && (id != null || avecCle || actifs)) {
        setState(() {
          _proposerCle = avecCle;
          _attente = id != null;
          _contactsActifs = actifs;
        });
        if (id != null) _attendreLaCle(pile);
        return;
      }
    }
    _entrer();
  }

  /*
   * « Plus tard » sur la proposition des 12 mots : on ne la refait pas avant
   * sept jours sur cet appareil (27/11/2026).
   */
  static const _report = Duration(days: 7);

  String? _cleReport() {
    final moi = context.read<AuthController>().user?.id;
    return moi == null ? null : 'proposition_cle_reportee_$moi';
  }

  Future<bool> _propositionReportee() async {
    final cle = _cleReport();
    if (cle == null) return false;
    final quand = (await SharedPreferences.getInstance()).getInt(cle);
    return quand != null &&
        DateTime.now().millisecondsSinceEpoch - quand < _report.inMilliseconds;
  }

  Future<void> _reporterEtEntrer() async {
    final cle = _cleReport();
    if (cle != null) {
      await (await SharedPreferences.getInstance())
          .setInt(cle, DateTime.now().millisecondsSinceEpoch);
    }
    _entrer();
  }

  /// Les 12 mots saisis : on ouvre, on RELIE l'archive au mot de passe qu'on
  /// vient de taper (les appareils suivants s'ouvriront avec lui), on restaure.
  Future<void> _ouvrirParCle() async {
    final saisie = _mots.text.trim();
    if (saisie.isEmpty || _ouvertureEnCours) return;
    setState(() {
      _ouvertureEnCours = true;
      _erreur = null;
    });
    final pile = context.e2ee;
    if (pile == null) {
      _entrer();
      return;
    }
    final ok = await pile.sauvegarde.ouvrirParRecuperation(
      saisie,
      pile.coffre,
      motDePasse: widget.motDePasse,
    );
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _ouvertureEnCours = false;
        _erreur = tr(context, 'arch_cle_refusee');
      });
      return;
    }
    setState(() => _proposerCle = false);
    try {
      await pile.sauvegarde.restaurer(suivi: (p) {
        if (mounted) setState(() => _progression = p);
      });
    } catch (_) {}
    unawaited(pile.fil.groupe.restaurerTous());
    _entrer();
  }

  void _entrer() {
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  String _cleReportTrousseau(PileE2ee pile) =>
      'trousseau_propose_${pile.compteId}';

  Future<bool> _trousseauAProposer(PileE2ee pile) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final report = prefs.getInt(_cleReportTrousseau(pile)) ?? 0;
      final ecoule = DateTime.now().millisecondsSinceEpoch - report;
      if (report > 0 && ecoule < _reportTrousseau.inMilliseconds) return false;
      if (!await pile.trousseau.disponible()) return false;
      final coffre = await pile.sauvegarde.lireCoffre();
      if (coffre.serrures.isEmpty) return false;
      final appareil = '${await pile.coffre.deviceId()}';
      return !coffre.serrures
          .any((s) => s.type == 'trousseau' && s.appareil == appareil);
    } catch (_) {
      return false;
    }
  }

  Future<void> _activerTrousseau() async {
    final pile = _pileTrousseau;
    if (pile == null || _poseEnCours) return;
    setState(() {
      _poseEnCours = true;
      _echecTrousseau = false;
    });
    try {
      final secret =
          await pile.trousseau.secret(raison: tr(context, 'trs_titre'));
      if (!mounted) return;
      // ⚠️ ANNULER N'EST PAS UNE PANNE : on reste sur la proposition.
      if (secret == null) {
        setState(() => _poseEnCours = false);
        return;
      }
      final appareil = '${await pile.coffre.deviceId()}';
      final ok = await pile.sauvegarde.poserTrousseau(secret, appareil);
      if (!mounted) return;
      if (ok) {
        _entrer();
        return;
      }
      setState(() {
        _poseEnCours = false;
        _echecTrousseau = true;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _poseEnCours = false;
          _echecTrousseau = true;
        });
      }
    }
  }

  Future<void> _trousseauPlusTard() async {
    final pile = _pileTrousseau;
    if (pile != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(
            _cleReportTrousseau(pile), DateTime.now().millisecondsSinceEpoch);
      } catch (_) {}
    }
    _entrer();
  }

  Widget _propositionTrousseau(ThemeData theme) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.fingerprint, size: 56, color: theme.colorScheme.primary),
        const SizedBox(height: 20),
        Text(
          tr(context, 'trs_titre'),
          textAlign: TextAlign.center,
          style: theme.textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        Text(
          tr(context, 'trs_texte'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium,
        ),
        if (_echecTrousseau) ...[
          const SizedBox(height: 12),
          Text(
            tr(context, 'trs_echec'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.error),
          ),
        ],
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _poseEnCours ? null : _activerTrousseau,
          child: _poseEnCours
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Text(tr(context, 'trs_activer')),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: _poseEnCours ? null : _trousseauPlusTard,
          child: Text(tr(context, 'arch_plus_tard')),
        ),
      ],
    );
  }


  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      // Le retour système équivaut à « Continuer en arrière-plan » : on ne
      // revient pas à l'écran de connexion, la session est déjà ouverte.
      canPop: false,
      onPopInvokedWithResult: (aPoppe, _) {
        if (!aPoppe) _entrer();
      },
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: _pileTrousseau != null
                ? _propositionTrousseau(theme)
                : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ⚠️ PAS DE CADENAS : l'icône parlerait de ce dont on a
                // justement décidé de ne plus parler. Un nuage qui descend dit
                // la seule chose vraie pour celui qui attend — ça arrive.
                Icon(
                  Icons.cloud_download_outlined,
                  size: 56,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(height: 20),
                Text(
                  tr(context, 'rest_titre'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                if (_attente || _proposerCle || _refusParAppareil || _contactsActifs)
                  ..._fermee(theme)
                else
                  ..._enCours(theme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// La sauvegarde reste fermée : on attend la clé, et l'on propose les 12 mots.
  List<Widget> _fermee(ThemeData theme) => [
        if (_attente) ...[
          Text(
            tr(context, 'arch_attente_titre'),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            tr(context, 'arch_attente_texte'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 20),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: const LinearProgressIndicator(minHeight: 8),
          ),
          const SizedBox(height: 20),
        ],
        if (_contactsActifs && !_aideEnCours)
          OutlinedButton(
            onPressed: () {
              final pile = context.e2ee;
              if (pile != null) _demanderAuxContacts(pile);
            },
            child: Text(tr(context, 'recup_demander')),
          ),
        if (_aideEnCours)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              tr(context, 'recup_attente').replaceAll('{n}', '${ContactsRecuperation.accordsLus}'),
              textAlign: TextAlign.center,
            ),
          ),
        if (_aideMessage != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              _aideMessage!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
            ),
          ),
        if (_refusParAppareil) ...[
          Text(
            tr(context, 'arch_demande_refusee'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
          ),
          const SizedBox(height: 16),
        ],
        if (_proposerCle && _attente && !_motsVisibles)
          OutlinedButton(
            onPressed: () => setState(() => _motsVisibles = true),
            child: Text(tr(context, 'arch_jai_ma_cle')),
          ),
        if (_proposerCle && (!_attente || _motsVisibles))
          ..._propositionCle(theme)
        else ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: _proposerCle ? _reporterEtEntrer : _entrer,
            child: Text(tr(context, _attente ? 'arch_attente_continuer' : 'rest_continuer_sans')),
          ),
        ],
      ];

  List<Widget> _propositionCle(ThemeData theme) => [
        Text(
          tr(context, 'arch_cle_proposee_titre'),
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(
          tr(context, 'arch_cle_proposee_texte'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _mots,
          minLines: _avecMots ? 2 : 1,
          maxLines: _avecMots ? 3 : 1,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: tr(context, _avecMots ? 'arch_cle_saisie_ou_mots' : 'arch_cle_saisie'),
            border: const OutlineInputBorder(),
            errorText: _erreur,
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _ouvertureEnCours ? null : _ouvrirParCle,
          child: _ouvertureEnCours
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(tr(context, 'arch_cle_restaurer')),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _ouvertureEnCours ? null : _reporterEtEntrer,
          child: Text(tr(context, 'arch_plus_tard')),
        ),
      ];

  List<Widget> _enCours(ThemeData theme) {
    final texteCompteur = compteur(
      _progression,
      blocs: tr(context, 'rest_blocs'),
      messages: tr(context, 'rest_messages'),
    );
    return [
      /*
       * ⚠️ PAS UN MOT DE « CHIFFRÉ » ICI (décision du user, 12/10/2026).
       * Celui qui vient de se connecter veut ses messages ; lui expliquer la
       * cryptographie à cet instant ne l'aide pas, et l'inquiète. Ce qu'il a
       * besoin de savoir, c'est que ça arrive et que ça ne dépend pas de lui.
       */
      Text(
        tr(context, 'rest_sous'),
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyMedium,
      ),
      const SizedBox(height: 32),
      Text(
        tr(context, 'rest_etape_${_progression.etape.name}'),
        style: theme.textTheme.bodyLarge,
      ),
      const SizedBox(height: 10),
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: LinearProgressIndicator(
          value: fractionGlobale(_progression),
          minHeight: 8,
        ),
      ),
      const SizedBox(height: 8),
      SizedBox(
        height: 20,
        child: texteCompteur == null
            ? null
            : Text(
                texteCompteur,
                textAlign: TextAlign.end,
                style: theme.textTheme.bodySmall,
              ),
      ),
      const SizedBox(height: 28),
      OutlinedButton(
        onPressed: _entrer,
        child: Text(tr(context, 'rest_arriere_plan')),
      ),
      const SizedBox(height: 8),
      Text(
        tr(context, 'rest_note'),
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall,
      ),
    ];
  }

}
