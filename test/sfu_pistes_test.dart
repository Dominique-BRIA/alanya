import 'package:alanya/features/calls/webrtc_sfu.dart';
import 'package:flutter_test/flutter_test.dart';

/// Ce que l'application redemande au relais (23/12/2026).
void main() {
  PisteDeSalle p(String u, String nom, {int? depuis}) =>
      (userId: u, nom: nom, genre: nom, depuis: depuis);

  List<PisteDemandee> manque(List<PisteDeSalle> salle,
          {Map<String, Map<String, String>> recues = const {},
          Map<String, int> depuis = const {},
          Set<String> presents = const {"a", "b"}}) =>
      pistesADemander(salle: salle, recues: recues, depuisRecu: depuis, presents: presents);

  test("tout est reçu : rien à demander", () {
    expect(manque([p("a", "audio", depuis: 1)], recues: {"a": {"audio": "3"}}, depuis: {"a/audio": 1}), isEmpty);
  });
  test("seule la piste manquante est demandée", () {
    expect(manque([p("a", "audio"), p("a", "video"), p("b", "audio")], recues: {"a": {"audio": "3"}, "b": {"audio": "4"}}),
        [(userId: "a", nom: "video")]);
  });
  test("session remplacée : la piste est redemandée", () {
    expect(manque([p("a", "video", depuis: 2)], recues: {"a": {"video": "3"}}, depuis: {"a/video": 1}),
        [(userId: "a", nom: "video")]);
  });
  test("serveur plus ancien, sans date : rien n'est redemandé pour rien", () {
    expect(manque([p("a", "video")], recues: {"a": {"video": "3"}}), isEmpty);
  });
  test("quelqu'un qui n'est plus là n'est pas redemandé", () {
    expect(manque([p("z", "audio")]), isEmpty);
  });
}
