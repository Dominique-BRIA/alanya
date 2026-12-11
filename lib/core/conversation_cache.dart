import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/conversation.dart';
import '../models/badge_compte.dart';

/// Cache local des conversations (offline-first).
///
/// Stocke la liste des conversations dans une base SQLite locale. Au démarrage
/// de HomeScreen on affiche instantanément le cache, puis on synchronise en
/// arrière-plan avec le serveur. Si le réseau est indisponible, l'utilisateur
/// voit ses conversations quand même (comportement WhatsApp).
class ConversationCache {
  ConversationCache._();
  static Database? _db;

  static Future<Database> _database() async {
    if (_db != null) return _db!;
    final dbPath = await getDatabasesPath();
    _db = await openDatabase(
      p.join(dbPath, 'alanya_conversations.db'),
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE conversations (
            id TEXT PRIMARY KEY,
            payload TEXT NOT NULL,
            updated_at INTEGER NOT NULL
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_conv_updated ON conversations(updated_at DESC)',
        );
      },
    );
    return _db!;
  }

  /// Remplace le cache par la liste actuelle (mise à jour après sync réseau).
  static Future<void> putAll(List<Conversation> convs) async {
    final db = await _database();
    final batch = db.batch();
    // On garde une approche "replace all" : simple et cohérente.
    // Les conversations supprimées côté serveur disparaissent bien du cache.
    batch.delete('conversations');
    for (final c in convs) {
      batch.insert('conversations', {
        'id': c.id,
        'payload': jsonEncode(_toJson(c)),
        'updated_at': c.updatedAt.millisecondsSinceEpoch,
      });
    }
    await batch.commit(noResult: true);
  }

  /// Récupère toutes les conversations en cache (ordonnées récentes d'abord).
  static Future<List<Conversation>> getAll() async {
    try {
      final db = await _database();
      final rows = await db.query(
        'conversations',
        orderBy: 'updated_at DESC',
      );
      return rows
          .map((r) {
            try {
              return Conversation.fromJson(
                jsonDecode(r['payload'] as String) as Map<String, dynamic>,
              );
            } catch (_) {
              return null;
            }
          })
          .whereType<Conversation>()
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Ferme la base : un changement de compte déplace son fichier
  /// (`ComptesTelephone`). La prochaine lecture rouvre celle qui est en place.
  static Future<void> fermer() async {
    final db = _db;
    _db = null;
    await db?.close();
  }

  /// Vide tout le cache (à appeler au logout).
  static Future<void> clear() async {
    try {
      final db = await _database();
      await db.delete('conversations');
    } catch (_) {}
  }

  /// Sérialise une Conversation en JSON compatible avec Conversation.fromJson.
  static Map<String, dynamic> _toJson(Conversation c) => {
        'id': c.id,
        'isGroup': c.isGroup,
        'title': c.title,
        'avatarUrl': c.avatarUrl,
        'members': c.members
            .map((m) => {
                  'id': m.id,
                  'pseudo': m.pseudo,
                  'publicNumber': m.publicNumber,
                })
            .toList(),
        'lastMessage': c.lastMessage == null
            ? null
            : {
                'id': c.lastMessage!.id,
                'content': c.lastMessage!.content,
                'type': c.lastMessage!.type,
                'senderId': c.lastMessage!.senderId,
                'createdAt': c.lastMessage!.createdAt.toIso8601String(),
              },
        // Conservé au même titre que `lastMessage` : sans lui, l'aperçu d'appel
        // disparaîtrait de la liste au premier affichage depuis le cache, pour
        // ne revenir qu'après la réponse du serveur.
        'lastCall': c.lastCall?.toJson(),
        'unread': c.unread,
        'updatedAt': c.updatedAt.toIso8601String(),
        /*
         * ⚠️ CES TROIS DRAPEAUX MANQUAIENT, et ils portent tous un choix de
         * l'utilisateur. Sans eux, l'affichage depuis le cache — le premier,
         * celui qu'on voit au lancement — montrait une conversation épinglée
         * en bas de liste et une sourdine éteinte, jusqu'à la réponse du
         * serveur. Un réglage qui clignote se lit comme un réglage perdu.
         */
        'isPinned': c.isPinned,
        'isArchived': c.isArchived,
        'sourdine': c.sourdine,
        // L’état chiffré : sans lui, l’affichage depuis le cache ne saurait pas
        // qu’il faut chercher le dernier texte en local (fil chiffré).
        'e2eeActif': c.e2eeActif,
        // Fil avec le compte officiel : sans lui, l'écran ouvert depuis le
        // cache proposerait une saisie que le serveur refuse.
        'officiel': c.officiel,
        // Le badge du serveur : sans lui, l'en-tête ouvert depuis le cache
        // n'aurait pas de badge.
        'badge': c.badge?.toJson(),
      };

  /// Ce fil est-il avec le compte officiel « Alanya Work » ?
  ///
  /// Lu à l'ouverture de la discussion, qui s'ouvre par une vingtaine de
  /// chemins (liste, appels, contacts, notification…) sans recevoir l'objet
  /// `Conversation`. Un fil absent du cache rend `false` : le premier refus du
  /// serveur (`COMPTE_OFFICIEL`) corrige alors l'écran.
  static Future<bool> estOfficielle(String convId) async {
    try {
      final db = await _database();
      final rows = await db.query('conversations',
          columns: ['payload'], where: 'id = ?', whereArgs: [convId], limit: 1);
      if (rows.isEmpty) return false;
      final j = jsonDecode(rows.first['payload'] as String) as Map<String, dynamic>;
      return (j['officiel'] as bool?) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Le badge (décidé par le serveur) de l'interlocuteur de ce fil, s'il en a.
  /// Lu à l'ouverture de la discussion, comme `estOfficielle`.
  static Future<BadgeCompte?> badgeDe(String convId) async {
    try {
      final db = await _database();
      final rows = await db.query('conversations',
          columns: ['payload'], where: 'id = ?', whereArgs: [convId], limit: 1);
      if (rows.isEmpty) return null;
      final j = jsonDecode(rows.first['payload'] as String) as Map<String, dynamic>;
      return BadgeCompte.fromJson(j['badge']);
    } catch (_) {
      return null;
    }
  }
}
