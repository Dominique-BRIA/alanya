import 'dart:async';

import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';

/// Les commandes de la salle, rangées selon l'usage (29/12/2026, disposition
/// choisie par le user) : micro, caméra et quitter en GRAND, tout en bas, sous
/// le pouce ; le reste en petit, juste au-dessus.
///
/// Un rappel nul retire son bouton : pas de caméra en réunion audio, pas de
/// partage d'écran sur iPhone.
class CommandesSalle extends StatelessWidget {
  const CommandesSalle({
    super.key,
    required this.microCoupe,
    required this.onMicro,
    required this.cameraEteinte,
    this.demandeCamera = false,
    this.onCamera,
    this.onRetourner,
    this.partageEnCours = false,
    this.onPartage,
    required this.hautParleur,
    required this.onHautParleur,
    required this.reactionsOuvertes,
    required this.onReagir,
    required this.onQuitter,
  });

  final bool microCoupe;
  final VoidCallback onMicro;
  final bool cameraEteinte;

  /// Quatre caméras au plus : on attend l'accord du serveur.
  final bool demandeCamera;
  final VoidCallback? onCamera;
  final VoidCallback? onRetourner;
  final bool partageEnCours;
  final VoidCallback? onPartage;
  final bool hautParleur;
  final VoidCallback onHautParleur;
  final bool reactionsOuvertes;
  final VoidCallback onReagir;
  final VoidCallback onQuitter;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (onPartage != null)
                _petit(
                  partageEnCours ? Icons.stop_screen_share : Icons.screen_share,
                  tr(context,
                      partageEnCours ? 'meet_share_stop' : 'meet_share_short'),
                  onPartage!,
                  allume: partageEnCours,
                ),
              _petit(
                reactionsOuvertes
                    ? Icons.add_reaction
                    : Icons.add_reaction_outlined,
                tr(context, 'meet_react'),
                onReagir,
                allume: reactionsOuvertes,
              ),
              _petit(hautParleur ? Icons.volume_up : Icons.volume_off,
                  tr(context, 'meet_speaker'), onHautParleur),
              if (onRetourner != null)
                _petit(Icons.cameraswitch, tr(context, 'meet_flip_camera'),
                    onRetourner!),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _grand(
                microCoupe ? Icons.mic_off : Icons.mic,
                tr(context, microCoupe ? 'meet_mic_cut' : 'meet_mic'),
                onMicro,
                coupe: microCoupe,
              ),
              if (onCamera != null)
                _grand(
                  cameraEteinte ? Icons.videocam_off : Icons.videocam,
                  tr(
                      context,
                      demandeCamera
                          ? 'meet_cam_asking'
                          : cameraEteinte
                              ? 'meet_cam_cut'
                              : 'meet_camera'),
                  onCamera!,
                  coupe: cameraEteinte,
                ),
              _grand(Icons.call_end, tr(context, 'meet_leave'), onQuitter,
                  fond: Colors.red),
            ],
          ),
        ],
      ),
    );
  }

  /// Coupé = rond BLANC : c'est l'état qu'il ne faut pas manquer.
  Widget _grand(IconData icone, String libelle, VoidCallback onTap,
          {bool coupe = false, Color? fond}) =>
      _bouton(
        icone: icone,
        libelle: libelle,
        onTap: onTap,
        taille: 68,
        fond: fond ??
            (coupe ? Colors.white : Colors.white.withValues(alpha: 0.18)),
        couleur: coupe ? const Color(0xFF1A1A1A) : Colors.white,
        texte: const TextStyle(
            color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
      );

  Widget _petit(IconData icone, String libelle, VoidCallback onTap,
          {bool allume = false}) =>
      _bouton(
        icone: icone,
        libelle: libelle,
        onTap: onTap,
        taille: 44,
        fond: allume ? Colors.white : Colors.white.withValues(alpha: 0.10),
        couleur: allume ? const Color(0xFF1A1A1A) : Colors.white,
        texte: const TextStyle(color: Colors.white70, fontSize: 11),
      );

  /// Part égale de la rangée : aucun débordement sur un petit téléphone, et
  /// toute la colonne se touche, libellé compris.
  Widget _bouton({
    required IconData icone,
    required String libelle,
    required VoidCallback onTap,
    required double taille,
    required Color fond,
    required Color couleur,
    required TextStyle texte,
  }) {
    return Expanded(
      child: Semantics(
        button: true,
        label: libelle,
        excludeSemantics: true,
        onTap: onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: taille,
                height: taille,
                decoration: BoxDecoration(color: fond, shape: BoxShape.circle),
                child: Icon(icone, color: couleur, size: taille * 0.46),
              ),
              const SizedBox(height: 5),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Text(libelle,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: texte),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// « Couper tous les micros » et « Couper toutes les caméras », en tête de la
/// liste des membres (29/12/2026) : ils encombraient la salle. L'organisateur
/// seul les voit ; [onCameras] est nul en réunion audio.
class CouperTout extends StatelessWidget {
  const CouperTout({super.key, required this.onMicros, this.onCameras});

  final VoidCallback onMicros;
  final VoidCallback? onCameras;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        children: [
          _bouton(Icons.voice_over_off, tr(context, 'meet_mute_all'), onMicros),
          if (onCameras != null) ...[
            const SizedBox(width: 10),
            _bouton(Icons.videocam_off_outlined,
                tr(context, 'meet_cams_off_all'), onCameras!),
          ],
        ],
      ),
    );
  }

  Widget _bouton(IconData icone, String libelle, VoidCallback onTap) {
    return Expanded(
      child: Material(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icone, color: Colors.white, size: 20),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(libelle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white, fontSize: 13)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// LES COMMANDES SE CACHENT SEULES (29/12/2026, demande du user) : elles
/// restent [delai] après le dernier appui, puis laissent leur place aux vidéos.
/// Toucher l'écran les ramène.
class CommandesMasquables extends ChangeNotifier {
  CommandesMasquables({required this.peutCacher}) {
    _relancer();
  }

  /// Combien de temps elles restent affichées. Le seul endroit à changer.
  static const delai = Duration(seconds: 5);

  /// Faux tant qu'il faut les garder : émojis ouverts, personne à regarder…
  final bool Function() peutCacher;

  bool visibles = true;
  Timer? _minuterie;

  /// Un appui quelque part : elles se montrent, et le délai repart.
  void montrer() {
    _relancer();
    if (visibles) return;
    visibles = true;
    notifyListeners();
  }

  /// Un appui sur l'image, là où rien d'autre ne répond.
  void basculer() {
    if (!visibles) return montrer();
    if (peutCacher()) _cacher();
  }

  /// Cachées, un appui ne fait QUE les ramener : on ne met pas quelqu'un en
  /// grand sans l'avoir voulu. Visibles, l'action se fait.
  void toucher(VoidCallback action) {
    final agir = visibles;
    montrer();
    if (agir) action();
  }

  void _relancer() {
    _minuterie?.cancel();
    _minuterie = Timer(delai, () => peutCacher() ? _cacher() : _relancer());
  }

  void _cacher() {
    _minuterie?.cancel();
    visibles = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _minuterie?.cancel();
    super.dispose();
  }
}
