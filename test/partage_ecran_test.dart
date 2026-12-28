import 'dart:ui';

import 'package:alanya/core/partage_ecran.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

void main() {
  test("l'écran est réduit à 1600 points sur le grand côté, jamais agrandi", () {
    expect(PartageEcran.echelle(const Size(1080, 2400)), 1.5);
    expect(PartageEcran.echelle(const Size(2400, 1080)), 1.5);
    expect(PartageEcran.echelle(const Size(720, 1600)), 1);
    expect(PartageEcran.echelle(const Size(480, 800)), 1);
  });

  test("un écran s'envoie pour être lu : net, peu d'images par seconde", () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final p = RTCRtpParameters(encodings: [RTCRtpEncoding()]);
    PartageEcran.reglerEncodage(p);
    expect(p.encodings!.single.maxBitrate, PartageEcran.debitMax);
    expect(p.encodings!.single.maxFramerate, PartageEcran.cadence);
    expect(p.encodings!.single.scaleResolutionDownBy, greaterThanOrEqualTo(1));
    expect(p.degradationPreference,
        RTCDegradationPreference.MAINTAIN_RESOLUTION);
  });
}
