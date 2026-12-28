import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Capture de l'écran du téléphone (28/12/2026), pour la montrer en réunion.
///
/// Android seulement : sur iPhone, il faut une extension à part. Le pont natif
/// est `PartageEcranBridge.kt`, qui explique ce qu'il ajoute au module WebRTC.
class PartageEcran {
  PartageEcran._();

  static const _canal = MethodChannel('alanya/partage_ecran');

  static bool get disponible => !kIsWeb && Platform.isAndroid;

  /// Demande l'accord, puis ouvre la capture. Nul si l'utilisateur refuse : ce
  /// n'est pas une panne. Une vraie panne lève une exception.
  ///
  /// [surArret] : la capture s'est arrêtée toute seule (barre d'état
  /// d'Android, téléphone verrouillé).
  static Future<MediaStream?> ouvrir({required VoidCallback surArret}) async {
    // L'accord est à usage unique : on le redemande à chaque partage.
    if (!await Helper.requestCapturePermission()) return null;
    try {
      if (await _canal.invokeMethod<bool>('demarrerService') != true) {
        throw StateError('service de partage refusé');
      }
      final flux = await navigator.mediaDevices
          .getDisplayMedia({'video': true, 'audio': false});
      _canal.setMethodCallHandler((appel) async {
        if (appel.method == 'arrete') surArret();
      });
      await _canal.invokeMethod(
          'suivre', {'piste': flux.getVideoTracks().first.id});
      return flux;
    } catch (_) {
      await _arreterService();
      rethrow;
    }
  }

  /// Un écran immobile n'envoie rien : redemande une image au système.
  static Future<void> rafraichir() async {
    try {
      await _canal.invokeMethod('rafraichir');
    } catch (_) {}
  }

  static Future<void> fermer(MediaStream flux) async {
    _canal.setMethodCallHandler(null);
    // Le pont d'abord : il ne doit pas prendre notre arrêt pour un arrêt subi.
    await _arreterService();
    for (final piste in flux.getTracks()) {
      await piste.stop();
    }
    await flux.dispose();
  }

  static Future<void> _arreterService() async {
    try {
      await _canal.invokeMethod('arreter');
    } catch (_) {}
  }

  /// De combien réduire l'image avant de l'envoyer : 1600 points au plus sur
  /// le grand côté. Le texte reste lisible, et le débit tient en réseau mobile.
  static double echelle(Size ecran) {
    final grand = ecran.longestSide;
    return grand > 1600 ? grand / 1600 : 1;
  }

  /// Le débit d'un écran, en bits par seconde, et sa cadence.
  static const debitMax = 1500000;
  static const cadence = 15;

  /// Règle l'envoi pour du texte : c'est la netteté qui compte, pas la cadence.
  static void reglerEncodage(RTCRtpParameters parametres) {
    final facteur = echelle(PlatformDispatcher.instance.views.first.physicalSize);
    for (final e in parametres.encodings ?? const <RTCRtpEncoding>[]) {
      e.maxBitrate = debitMax;
      e.maxFramerate = cadence;
      e.scaleResolutionDownBy = facteur;
    }
    parametres.degradationPreference =
        RTCDegradationPreference.MAINTAIN_RESOLUTION;
  }
}
