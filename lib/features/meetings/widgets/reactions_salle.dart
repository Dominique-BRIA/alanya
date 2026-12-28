import 'dart:async';

import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';

/// Les émojis qu'on peut envoyer à la salle.
///
/// ⚠️ LA LISTE EST CELLE DU SERVEUR (`src/lib/reactions-reunion.mjs`), qui
/// refuse tout le reste : un émoji ajouté ici seul partirait dans le vide.
const reactionsReunion = ["👍", "❤️", "👏", "🎉", "😂", "😮", "😢", "🤔"];

/// Une réaction reçue du serveur. [auteurId] est nul quand elle est de moi.
class ReactionSalle {
  const ReactionSalle(this.emoji, this.auteurId);
  final String emoji;
  final String? auteurId;
}

/// Les huit émojis, au-dessus des commandes. Choisir ne referme rien : on
/// réagit souvent deux fois.
class ChoixReaction extends StatelessWidget {
  const ChoixReaction({super.key, required this.onChoix});
  final ValueChanged<String> onChoix;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: tr(context, 'meet_react'),
      container: true,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 12),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(28),
        ),
        child: Row(
          children: [
            for (final emoji in reactionsReunion)
              Expanded(
                child: InkResponse(
                  onTap: () => onChoix(emoji),
                  radius: 24,
                  child: SizedBox(
                    height: 48,
                    child: Center(
                      child: FittedBox(
                        child: Text(emoji, style: const TextStyle(fontSize: 26)),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Les émojis qui montent par-dessus la salle, avec le nom de leur auteur.
///
/// Le calque laisse passer les touches : il ne gêne ni les vignettes ni le
/// plein écran.
class ReactionsFlottantes extends StatefulWidget {
  const ReactionsFlottantes({super.key, required this.flux, required this.nomDe});

  final Stream<ReactionSalle> flux;

  /// Le nom à afficher pour cet identifiant ; nul = moi.
  final String Function(String? auteurId) nomDe;

  @override
  State<ReactionsFlottantes> createState() => _ReactionsFlottantesState();
}

class _ReactionsFlottantesState extends State<ReactionsFlottantes> {
  /// Au-delà, les plus anciennes s'effacent : la salle doit rester visible.
  static const _maxALecran = 24;

  final List<({int cle, ReactionSalle reaction})> _envols = [];
  int _suivante = 0;
  late final StreamSubscription<ReactionSalle> _abonnement;

  @override
  void initState() {
    super.initState();
    _abonnement = widget.flux.listen((reaction) {
      setState(() {
        _envols.add((cle: _suivante++, reaction: reaction));
        if (_envols.length > _maxALecran) _envols.removeAt(0);
      });
    });
  }

  @override
  void dispose() {
    _abonnement.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (final e in _envols)
              _Envol(
                key: ValueKey(e.cle),
                emoji: e.reaction.emoji,
                nom: widget.nomDe(e.reaction.auteurId),
                // Des couloirs, et non le hasard : deux réactions qui se
                // suivent ne se couvrent jamais.
                couloir: (e.cle * 3) % 8 / 7,
                onFini: () {
                  if (!mounted) return;
                  setState(() => _envols.removeWhere((x) => x.cle == e.cle));
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _Envol extends StatefulWidget {
  const _Envol({
    super.key,
    required this.emoji,
    required this.nom,
    required this.couloir,
    required this.onFini,
  });

  final String emoji;
  final String nom;

  /// Position horizontale : 0 à gauche, 1 à droite.
  final double couloir;
  final VoidCallback onFini;

  @override
  State<_Envol> createState() => _EnvolState();
}

class _EnvolState extends State<_Envol> with SingleTickerProviderStateMixin {
  // `preserve` : le réglage « réduire les animations » raccourcirait la durée,
  // et la réaction passerait trop vite pour être lue. Il retire la montée.
  late final AnimationController _temps = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
    animationBehavior: AnimationBehavior.preserve,
  )..forward().whenComplete(widget.onFini);

  @override
  void dispose() {
    _temps.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sansMontee = MediaQuery.of(context).disableAnimations;
    return AnimatedBuilder(
      animation: _temps,
      builder: (_, enfant) {
        final t = _temps.value;
        final opacite = t < 0.1
            ? t / 0.1
            : t > 0.7
                ? (1 - t) / 0.3
                : 1.0;
        final hauteur = sansMontee ? 0.0 : Curves.easeOut.transform(t) * 0.7;
        return Align(
          alignment: Alignment(widget.couloir * 1.8 - 0.9, 0.95 - hauteur * 2),
          child: Opacity(opacity: opacite.clamp(0.0, 1.0), child: enfant),
        );
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.emoji, style: const TextStyle(fontSize: 36)),
          const SizedBox(height: 4),
          if (widget.nom.isNotEmpty)
            Container(
              constraints: const BoxConstraints(maxWidth: 110),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                widget.nom,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }
}
