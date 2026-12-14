import 'package:flutter/services.dart';

/// LES LIGNES D'UN MESSAGE, comme sur WhatsApp (14/12/2026, demande du user).
///
/// Miroir de `src/lib/lignes-message.ts` côté web : les deux clients doivent
/// découper et compléter un même texte de la même façon. Rien de tout cela ne
/// change ce qui est envoyé — le message reste du texte brut.

enum GenreBloc { texte, puce, numero, citation }

class BlocMessage {
  const BlocMessage(this.genre, this.texte, {this.numero = ''});
  final GenreBloc genre;
  final String texte;

  /// « 1. » ou « 1) », tel qu'écrit. Vide hors d'une liste numérotée.
  final String numero;
}

final _puce = RegExp(r'^\s{0,3}[-•] +(\S.*)$');

/// « * lait » est une puce ; « * lait * » reste du gras, comme avant.
final _puceEtoile = RegExp(r'^\s{0,3}\* +([^*\s][^*]*)$');
final _numero = RegExp(r'^\s{0,3}(\d{1,3}[.)]) +(\S.*)$');
final _citation = RegExp(r'^> ?(\S.*)$');

BlocMessage? _lireLigne(String ligne) {
  final p = _puce.firstMatch(ligne) ?? _puceEtoile.firstMatch(ligne);
  if (p != null) return BlocMessage(GenreBloc.puce, p.group(1)!);
  final n = _numero.firstMatch(ligne);
  if (n != null) {
    return BlocMessage(GenreBloc.numero, n.group(2)!, numero: n.group(1)!);
  }
  final c = _citation.firstMatch(ligne);
  if (c != null) return BlocMessage(GenreBloc.citation, c.group(1)!);
  return null;
}

/// Découpe un message en blocs. Les lignes ordinaires qui se suivent restent
/// ENSEMBLE : un gras qui court sur deux lignes garde ses deux marqueurs.
List<BlocMessage> decouperLignes(String texte) {
  final blocs = <BlocMessage>[];
  var ordinaires = <String>[];
  void vider() {
    if (ordinaires.isNotEmpty) {
      blocs.add(BlocMessage(GenreBloc.texte, ordinaires.join('\n')));
    }
    ordinaires = [];
  }

  for (final ligne in texte.split(RegExp(r'\r\n|\r|\n'))) {
    final bloc = _lireLigne(ligne);
    if (bloc == null) {
      ordinaires.add(ligne);
      continue;
    }
    vider();
    blocs.add(bloc);
  }
  vider();
  return blocs;
}

/// LES LISTES AUTOMATIQUES, à la frappe :
///  - « - » ou « * » en tête de ligne puis espace : une puce « • » ;
///  - Entrée dans une liste ou une citation : la marque suivante arrive seule ;
///  - Entrée sur un élément vide : la liste s'arrête ;
///  - retour arrière juste après une puce : elle part d'un coup.
///
/// ⚠️ LA PUCE EST ÉCRITE « • » DANS LE TEXTE : une application d'avant, qui
/// affiche le texte tel quel, montre ainsi une vraie puce.
///
/// ⚠️ À PLACER AVANT le formateur de longueur : c'est lui qui a le dernier mot.
class FormateurListe extends TextInputFormatter {
  const FormateurListe();

  static final _marque = RegExp(r'^(\s{0,3})([-•*>]|\d{1,3}[.)])( +)(.*)$');
  static final _nombre = RegExp(r'^(\d+)([.)])$');

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue ancien, TextEditingValue nouveau) {
    if (!nouveau.selection.isValid || !nouveau.selection.isCollapsed) {
      return nouveau;
    }
    final texte = nouveau.text;
    final curseur = nouveau.selection.baseOffset;
    final ecart = texte.length - ancien.text.length;

    // ── Effacement ──
    if (ecart == -1) {
      final debut = _debutLigne(texte, curseur);
      if (texte.substring(debut, curseur) == '•' &&
          ancien.selection.isCollapsed &&
          ancien.selection.baseOffset == curseur + 1 &&
          ancien.text[curseur] == ' ') {
        return _valeur(texte, debut, curseur, '');
      }
      return nouveau;
    }

    // Une FRAPPE, pas un collage : un caractère (le clavier peut corriger le
    // mot précédent en même temps, d'où la petite marge).
    if (ecart < 1 || ecart > 2 || curseur < 1) return nouveau;

    if (texte[curseur - 1] == ' ' && ecart == 1) {
      final debut = _debutLigne(texte, curseur);
      final avant = texte.substring(debut, curseur);
      if (avant == '- ' || avant == '* ') {
        return _valeur(texte, debut, curseur, '• ');
      }
      return nouveau;
    }

    if (texte[curseur - 1] == '\n') {
      // La ligne que l'on vient de quitter.
      final finLigne = curseur - 1;
      final debut = _debutLigne(texte, finLigne);
      final m = _marque.firstMatch(texte.substring(debut, finLigne));
      if (m == null) return nouveau;
      final suite = texte.substring(curseur).split('\n').first;
      if (m.group(4)!.trim().isEmpty && suite.trim().isEmpty) {
        return _valeur(texte, debut, curseur, '');
      }
      final n = _nombre.firstMatch(m.group(2)!);
      final marque = n == null
          ? m.group(2)!
          : '${int.parse(n.group(1)!) + 1}${n.group(2)}';
      return _valeur(texte, curseur, curseur, '${m.group(1)}$marque ');
    }
    return nouveau;
  }

  static int _debutLigne(String texte, int position) =>
      position <= 0 ? 0 : texte.lastIndexOf('\n', position - 1) + 1;

  static TextEditingValue _valeur(
      String texte, int debut, int fin, String par) {
    return TextEditingValue(
      text: texte.replaceRange(debut, fin, par),
      selection: TextSelection.collapsed(offset: debut + par.length),
    );
  }
}
