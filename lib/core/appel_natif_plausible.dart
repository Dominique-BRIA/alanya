/// CET APPEL GARDÉ PAR LE TÉLÉPHONE SONNE-T-IL ENCORE VRAIMENT ?
///
/// Le paquet d'appel garde ses entrées dans un fichier du téléphone, qui
/// survit à la fin de l'application — et à sa réinstallation, quand Android
/// remet les fichiers qu'il avait copiés. Une entrée jamais retirée y reste
/// donc indéfiniment.
///
/// 🐛 UN COMPTE TOUT NEUF « RECEVAIT » DES APPELS DE L'AUTOMNE (27/12/2026).
/// Une entrée SANS heure passait pour un appel en cours. Or les versions
/// d'avant le 06/11/2026 n'écrivaient pas cette heure : leurs restes
/// sonnaient l'un après l'autre, sous les yeux d'un autre compte.
///
/// Toutes les entrées écrites aujourd'hui portent leur heure (`shownAt`), sur
/// Android comme sur iPhone : sans heure, ce ne peut être qu'un reste.
///
/// Fonctions PURES : `test/appel_natif_plausible_test.dart`.
library;

/// Au-delà de la sonnerie (60 s) et d'une marge, c'est un débris.
const ageMaxAppelNonAccepte = Duration(seconds: 90);

/// Passé ce délai, le processus est mort en plein appel, et reprendre
/// l'acceptation produirait un appel fantôme.
const ageMaxAppelAccepte = Duration(minutes: 3);

/// L'heure d'affichage d'une entrée, en millisecondes, ou `null` si elle n'en
/// porte pas de lisible.
int? heureAffichageAppel(Object? brut) {
  final v = brut is num ? brut : num.tryParse('${brut ?? ''}'.trim());
  if (v == null || !v.isFinite || v <= 0) return null;
  return v.toInt();
}

/// Vrai si l'entrée affichée à [affichee] peut encore concerner un vrai appel.
///
/// Une heure en avance sur l'horloge est admise dans la même limite : le
/// téléphone peut remettre son horloge à l'heure pendant que l'appel sonne.
bool appelNatifPlausible({
  required int? affichee,
  required bool accepte,
  required int maintenant,
}) {
  if (affichee == null) return false;
  final limite = accepte ? ageMaxAppelAccepte : ageMaxAppelNonAccepte;
  return (maintenant - affichee).abs() <= limite.inMilliseconds;
}
