import 'package:dlibphonenumber/as_you_type_formatter.dart';
import 'package:dlibphonenumber/phone_number_util.dart';
import 'package:flutter/services.dart';

/// LA MISE EN FORME D'UN NUMÉRO PENDANT QU'ON LE TAPE, comme WhatsApp
/// (23/12/2026, demande du user).
///
/// Le découpage vient de `dlibphonenumber`, la transcription en Dart de
/// libphonenumber de Google — la bibliothèque qu'utilise Android, et donc
/// WhatsApp sur Android. Ses règles couvrent tous les pays : « 6 91 23 45 67 »
/// au Cameroun, « 06 12 34 56 78 » en France, « 201-555-0123 » aux États-Unis.
///
/// 🔴 RIEN N'EST JAMAIS BLOQUÉ. Quand ce qui est tapé ne correspond à aucun
/// format du pays — trop long, trop court pour être reconnu, préfixe inconnu —
/// le formateur de Google rend les chiffres BRUTS, sans espaces : la mise en
/// forme s'annule, la saisie continue. C'est exactement le comportement de
/// WhatsApp, et la demande du user : un numéro qui n'obéit pas à la longueur
/// habituelle de son pays reste saisissable.
///
/// ⚠️ CE N'EST QUE DE LA PRÉSENTATION. Le numéro qui part au serveur passe
/// toujours par `normaliserTelephone` (`telephone.dart`), qui ne garde que les
/// chiffres : les espaces affichés ici n'y changent rien.
///
/// Seules les règles de NUMÉROTATION sont importées (`phone_number_util`,
/// `as_you_type_formatter`) : le paquet porte aussi 15 Mo de données de
/// géolocalisation et d'opérateurs, que rien ici ne référence.

/// Plafond de SÉCURITÉ, le même pour tous les pays : la norme internationale
/// (E.164) s'arrête à 15 chiffres, on en laisse passer deux de plus. Ce n'est
/// PAS une règle par pays : celles-là ne bloquent jamais, elles cessent
/// seulement de mettre en forme.
const int chiffresTelephoneMax = 17;

final RegExp _nonChiffre = RegExp(r'\D');
final RegExp _codePays = RegExp(r'^[A-Z]{2}$');

String _chiffres(String s) => s.replaceAll(_nonChiffre, '');
bool _estChiffre(String c) => c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57;

/// [saisie] mise en forme pour le pays [iso2] (« CM », « FR »).
///
/// Sans pays connu, ou si la bibliothèque échoue, les chiffres tels quels.
String formaterPendantSaisie(String saisie, String? iso2) {
  final chiffres = _chiffres(saisie);
  if (chiffres.isEmpty) return '';
  final region = (iso2 ?? '').trim().toUpperCase();
  if (!_codePays.hasMatch(region)) return chiffres;
  try {
    final AsYouTypeFormatter formateur =
        PhoneNumberUtil.instance.getAsYouTypeFormatter(region);
    var sortie = chiffres;
    for (var i = 0; i < chiffres.length; i++) {
      sortie = formateur.inputDigit(chiffres[i]);
    }
    // Garde-fou : la mise en forme ne doit ni perdre ni ajouter de chiffre.
    return _chiffres(sortie) == chiffres ? sortie : chiffres;
  } catch (_) {
    return chiffres;
  }
}

/// Le [TextInputFormatter] du champ « numéro ».
///
/// [region] est relu à CHAQUE frappe : le pays peut changer pendant que le
/// champ vit, et le découpage doit suivre le pays affiché.
class FormateurTelephone extends TextInputFormatter {
  FormateurTelephone(this.region);

  final String? Function() region;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue ancien,
    TextEditingValue nouveau,
  ) {
    final texte = nouveau.text;
    final curseurBrut = nouveau.selection.baseOffset;
    final curseur =
        curseurBrut < 0 || curseurBrut > texte.length ? texte.length : curseurBrut;

    var chiffres = _chiffres(texte);
    var chiffresAvantCurseur = _chiffres(texte.substring(0, curseur)).length;

    /*
     * 🐛 L'ESPACE INEFFAÇABLE. Effacer un espace de mise en forme ne retire
     * aucun chiffre : la remise en forme le recréait aussitôt, et le curseur
     * restait bloqué devant. On efface donc le CHIFFRE qui le précède, comme le
     * fait le champ de WhatsApp.
     */
    final ancienChiffres = _chiffres(ancien.text);
    if (chiffres == ancienChiffres &&
        texte.length < ancien.text.length &&
        chiffresAvantCurseur > 0) {
      chiffres = chiffres.substring(0, chiffresAvantCurseur - 1) +
          chiffres.substring(chiffresAvantCurseur);
      chiffresAvantCurseur -= 1;
    }

    if (chiffres.length > chiffresTelephoneMax) return ancien;

    final sortie = formaterPendantSaisie(chiffres, region());

    // Le curseur reste après le même nombre de CHIFFRES qu'avant la remise en
    // forme : on peut corriger au milieu du numéro sans être renvoyé au bout.
    var position = 0;
    var vus = 0;
    while (position < sortie.length && vus < chiffresAvantCurseur) {
      if (_estChiffre(sortie[position])) vus++;
      position++;
    }
    return TextEditingValue(
      text: sortie,
      selection: TextSelection.collapsed(offset: position),
    );
  }
}
