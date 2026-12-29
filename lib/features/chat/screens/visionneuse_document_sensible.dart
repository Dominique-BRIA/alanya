import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../../core/alanya_id_formatter.dart';
import '../../../core/app_snackbar.dart';
import '../../../core/authed_api.dart';
import '../../../core/ecran_protege.dart';
import '../../../core/infos_appareil.dart';
import '../../../core/signature_document.dart';
import '../../../l10n/app_localizations.dart';
import '../../../services/e2ee/e2ee_media.dart';
import '../../../widgets/media/bouton_telecharger.dart';
import '../../auth/auth_controller.dart';
import '../sortie_document_sensible.dart';

/// La visionneuse d'un DOCUMENT SENSIBLE (18/10/2026, revue le 22/10/2026).
///
/// 🔴 DEMANDE DU PATRON (18/10) : « s'il le télécharge, ça doit en quelque
/// sorte signer avec le numéro Alanya, la marque de l'appareil, la date et
/// l'heure du téléchargement ».
///
/// * le document s'ouvre ICI (PDF, image, vidéo) ;
/// * la signature « Consulté par Alanya 67 64 15 99 · samsung SM-A515F ·
///   18/10/2026 14:32 » court aux QUATRE BORDS (22/10 : elle couvrait toute la
///   page en mosaïque et gênait la lecture) — qui photographie l'écran
///   photographie aussi sa signature ;
/// * sur un PDF, l'empreinte de cette lecture barre l'écran en DIAGONALE
///   (29/12/2026, user) : les bords se rognent, pas elle. Dans l'aperçu
///   seulement — la copie enregistrée garde ses quatre bords ;
/// * l'écran est protégé (`EcranProtege`) : ni capture, ni enregistrement ;
/// * la consultation est tracée côté serveur.
///
/// ENREGISTRER est permis depuis le 22/10 (demande du user) : la copie qui
/// sort est signée à son tour, aux quatre bords et dans ses métadonnées, avec
/// une empreinte numérique notée par le serveur (`SortieDocumentSensible`).
/// PARTAGER, permis le 22/10, est de nouveau bloqué depuis le 24/10.
class VisionneuseDocumentSensible extends StatefulWidget {
  const VisionneuseDocumentSensible({
    super.key,
    required this.fichier,
    required this.descripteur,
    this.convId,
    this.expediteurId,
  });

  final File fichier;
  final DescripteurMedia descripteur;
  final String? convId;

  /// L'Alanya ID de l'expéditeur, s'il est connu : écrit dans la copie.
  final String? expediteurId;

  @override
  State<VisionneuseDocumentSensible> createState() =>
      _VisionneuseDocumentSensibleState();
}

class _VisionneuseDocumentSensibleState
    extends State<VisionneuseDocumentSensible> {
  String _signature = '';

  /// L'empreinte de CETTE lecture, écrite sur le PDF affiché et notée au serveur.
  final String _code = SignatureSortie.nouveauCode();
  bool _occupe = false;
  VideoPlayerController? _video;

  DescripteurMedia get d => widget.descripteur;
  bool get _pdf =>
      d.mime == 'application/pdf' || (d.nom ?? '').toLowerCase().endsWith('.pdf');
  bool get _image => d.mime.startsWith('image/');
  bool get _estVideo => d.mime.startsWith('video/');

  @override
  void initState() {
    super.initState();
    unawaited(EcranProtege.activer());
    unawaited(_signer());
    if (_estVideo) {
      final c = VideoPlayerController.file(widget.fichier);
      _video = c;
      c.initialize().then((_) {
        if (mounted) setState(() {});
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    unawaited(EcranProtege.desactiver());
    _video?.dispose();
    super.dispose();
  }

  /// Compose la signature, et trace la consultation côté serveur.
  Future<void> _signer() async {
    final api = context.read<AuthedApi>();
    final numero = context.read<AuthController>().user?.publicNumber ?? '';
    final appareil = await InfosAppareil.marqueModele();
    final t = DateTime.now();
    String deux(int n) => n.toString().padLeft(2, '0');
    final quand =
        '${deux(t.day)}/${deux(t.month)}/${t.year} ${deux(t.hour)}:${deux(t.minute)}';
    if (!mounted) return;
    setState(() {
      _signature = tr(context, 'sens_filigrane', {
        'num': formatAlanyaId(numero),
        'appareil': appareil,
        'date': quand,
      });
    });
    try {
      await api.post('/api/documents-sensibles/consultations', {
        'mediaId': d.id,
        if (widget.convId != null) 'convId': widget.convId,
        'appareil': appareil,
        if (_pdf) 'codeTrace': _code,
      });
    } catch (_) {
      // La trace ne doit jamais empêcher la lecture.
    }
  }

  Future<void> _enregistrer() async {
    final sortie = SortieDocumentSensible.de(context);
    final echec = tr(context, 'download_failed');
    final nonSignee = tr(context, 'sens_copie_non_signee');
    String enregistre(String nom) =>
        tr(context, 'saved_to_alanya', {'nom': nom});
    setState(() => _occupe = true);
    try {
      final r = await sortie.enregistrer(
        clair: widget.fichier,
        d: d,
        convId: widget.convId,
        expediteurId: widget.expediteurId,
      );
      if (!mounted) return;
      if (r.chemin == null) {
        showAppSnackBar(echec);
      } else {
        showAppSnackBar(r.copie.signee ? enregistre(r.copie.nom) : nonSignee);
      }
    } catch (_) {
      showAppSnackBar(echec);
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  Widget _lecteurVideo() {
    final c = _video;
    if (c == null || !c.value.isInitialized) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white70),
      );
    }
    return GestureDetector(
      onTap: () => c.value.isPlaying ? c.pause() : c.play(),
      child: Stack(alignment: Alignment.center, children: [
        Center(
          child: AspectRatio(
            aspectRatio: c.value.aspectRatio,
            child: VideoPlayer(c),
          ),
        ),
        ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: c,
          builder: (_, v, __) => v.isPlaying
              ? const SizedBox.shrink()
              : const Icon(Icons.play_circle_outline,
                  size: 72, color: Colors.white70),
        ),
        Positioned(
          left: 24,
          right: 24,
          bottom: 28,
          child: VideoProgressIndicator(c, allowScrubbing: true),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget contenu;
    if (_pdf) {
      contenu = PDFView(
        filePath: widget.fichier.path,
        enableSwipe: true,
        autoSpacing: true,
        pageFling: true,
      );
    } else if (_image) {
      contenu = InteractiveViewer(
        maxScale: 5,
        child: Center(child: Image.file(widget.fichier)),
      );
    } else if (_estVideo) {
      contenu = _lecteurVideo();
    } else {
      contenu = Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(tr(context, 'sens_format'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70)),
        ),
      );
    }
    return Scaffold(
      backgroundColor: const Color(0xFF1B1B1B),
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Row(children: [
          const Icon(Icons.verified_user_outlined, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(d.nom ?? tr(context, 'sens_titre'),
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16)),
          ),
        ]),
        // 🐛 « NOIR SUR NOIR » (user, 24/10/2026) : l'icône nue prenait la
        // couleur du thème, invisible sur la barre noire. Le bouton commun des
        // lecteurs de médias (pastille terre cuite, icône blanche, anneau
        // pendant l'enregistrement) se voit partout. Pas de « Partager » : un
        // document sensible ne se partage pas (24/10/2026).
        actions: [
          if (!SortieDocumentSensible.interdite(d))
            BoutonTelecharger(enCours: _occupe, onPressed: _enregistrer),
        ],
        // Impression interdite : on dit pourquoi le bouton manque.
        bottom: !SortieDocumentSensible.interdite(d)
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(44),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Row(children: [
                    const Icon(Icons.print_disabled_outlined,
                        size: 16, color: Colors.white70),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(tr(context, 'sens_sans_sortie'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 12)),
                    ),
                  ]),
                ),
              ),
      ),
      body: Stack(children: [
        Positioned.fill(child: contenu),
        // Sur l'ÉCRAN, pas sur la page : les pages défilent et s'agrandissent
        // dessous, les 32 caractères restent entiers.
        if (_pdf)
          Positioned.fill(
            child: IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: CustomPaint(
                  painter: Diagonale(SignatureSortie.codeEnBlocs(_code)),
                ),
              ),
            ),
          ),
        // La signature court aux quatre bords, sans jamais capter un toucher.
        if (_signature.isNotEmpty)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(painter: Bords(_signature)),
            ),
          ),
      ]),
    );
  }
}

/// L'empreinte en diagonale sur un PDF, de bas en haut : assez pâle pour lire le
/// texte dessous, assez nette pour relire le code. Le même dessin que le web.
class Diagonale extends CustomPainter {
  Diagonale(this.texte);

  final String texte;

  static const tailleMax = 34.0;

  /// La part de la diagonale qu'occupe le texte.
  static const part = 0.8;

  /// La taille de police pour un cadre de [size], le texte mesurant
  /// [largeurUnitaire] à la taille 1.
  static double taillePour(Size size, double largeurUnitaire) => min(
        tailleMax,
        part *
            sqrt(size.width * size.width + size.height * size.height) /
            largeurUnitaire,
      );

  TextPainter _peintre(double taille, {bool contour = false}) => TextPainter(
        text: TextSpan(
          text: texte,
          style: TextStyle(
            fontSize: taille,
            fontWeight: FontWeight.w700,
            foreground: contour
                ? (Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = taille * 0.08
                  ..strokeJoin = StrokeJoin.round
                  ..color = const Color(0x66FFFFFF))
                : (Paint()..color = const Color(0x57E53935)),
          ),
        ),
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final t = taillePour(size, _peintre(100).width / 100);
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(-atan2(size.height, size.width));
    for (final contour in [true, false]) {
      final p = _peintre(t, contour: contour);
      p.paint(canvas, Offset(-p.width / 2, -p.height / 2));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant Diagonale ancien) => ancien.texte != texte;
}

/// La signature écrite le long des quatre bords : en haut et en bas de gauche
/// à droite, à gauche de bas en haut, à droite de haut en bas. Trop longue
/// pour un bord, la ligne entière est écrite plus petit.
class Bords extends CustomPainter {
  Bords(this.texte);

  final String texte;

  static const taille = 11.0;
  static const tailleMin = 7.0;
  static const marge = 4.0;
  static const _rouge = Color(0xD9E53935);

  /// La taille de police retenue pour un bord de [longueur].
  static double tailleBord(double largeurNaturelle, double longueur) {
    final place = longueur - 2 * marge;
    if (largeurNaturelle <= place) return taille;
    return max(tailleMin, taille * place / largeurNaturelle);
  }

  TextPainter _peintre(double t) => TextPainter(
        text: TextSpan(
          text: texte,
          style: TextStyle(
            color: _rouge,
            fontSize: t,
            fontWeight: FontWeight.w600,
            shadows: const [Shadow(color: Color(0xCC000000), blurRadius: 2)],
          ),
        ),
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final naturel = _peintre(taille).width;
    final h = _peintre(tailleBord(naturel, size.width));
    final v = _peintre(tailleBord(naturel, size.height));

    void ecrire(TextPainter p, Offset centre, double angle) {
      canvas.save();
      canvas.translate(centre.dx, centre.dy);
      canvas.rotate(angle);
      p.paint(canvas, Offset(-p.width / 2, -p.height / 2));
      canvas.restore();
    }

    ecrire(h, Offset(size.width / 2, marge + h.height / 2), 0);
    ecrire(h, Offset(size.width / 2, size.height - marge - h.height / 2), 0);
    ecrire(v, Offset(marge + v.height / 2, size.height / 2), -pi / 2);
    ecrire(v, Offset(size.width - marge - v.height / 2, size.height / 2), pi / 2);
  }

  @override
  bool shouldRepaint(covariant Bords ancien) => ancien.texte != texte;
}
