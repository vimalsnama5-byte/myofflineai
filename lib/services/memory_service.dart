import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class ChatMessageRecord {
  final int id;
  final String role; // 'user' | 'assistant'
  final String text;
  final int ts;
  const ChatMessageRecord(this.id, this.role, this.text, this.ts);
}

class Conversation {
  final int id;
  final String title;
  final int updated;
  const Conversation(this.id, this.title, this.updated);
}

class NoteRecord {
  final int id;
  final String title;
  final String body;
  final String kind; // note | memory | voice | summary
  final int created;
  const NoteRecord(this.id, this.title, this.body, this.kind, this.created);
}

class DocumentRecord {
  final int id;
  final String name;
  final int chars;
  final int created;
  const DocumentRecord(this.id, this.name, this.chars, this.created);
}

class ChunkRecord {
  final int docId;
  final String docName;
  final String text;
  const ChunkRecord(this.docId, this.docName, this.text);
}

class TaskRecord {
  final int id;
  final String text;
  final bool done;
  final int created;
  const TaskRecord(this.id, this.text, this.done, this.created);
}

/// SQLite-backed memory: conversations, notes, documents, tasks, prefs.
class MemoryService {
  MemoryService._();
  static final MemoryService instance = MemoryService._();

  Database? _db;
  Database get db => _db!;

  static int get _now => DateTime.now().millisecondsSinceEpoch;

  Future<void> init() async {
    if (_db != null) return;
    final path = p.join(await getDatabasesPath(), 'packet_ai.db');
    _db = await openDatabase(
      path,
      version: 2,
      onCreate: (db, version) async {
        await db.execute(
          'CREATE TABLE messages(id INTEGER PRIMARY KEY AUTOINCREMENT,'
          ' role TEXT NOT NULL, text TEXT NOT NULL, ts INTEGER NOT NULL,'
          ' conversation_id INTEGER)',
        );
        await db.execute(
          'CREATE TABLE prefs(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
        );
        await _createV2Tables(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
              'ALTER TABLE messages ADD COLUMN conversation_id INTEGER');
          await _createV2Tables(db);
          // Move pre-v2 history into a single conversation.
          final count = Sqflite.firstIntValue(
                  await db.rawQuery('SELECT COUNT(*) FROM messages')) ??
              0;
          if (count > 0) {
            final id = await db.insert('conversations', {
              'title': 'Previous chat',
              'created': _now,
              'updated': _now,
            });
            await db.update('messages', {'conversation_id': id});
          }
        }
      },
    );
  }

  static Future<void> _createV2Tables(Database db) async {
    await db.execute(
      'CREATE TABLE conversations(id INTEGER PRIMARY KEY AUTOINCREMENT,'
      ' title TEXT NOT NULL, created INTEGER NOT NULL, updated INTEGER NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE notes(id INTEGER PRIMARY KEY AUTOINCREMENT,'
      ' title TEXT NOT NULL, body TEXT NOT NULL, kind TEXT NOT NULL,'
      ' created INTEGER NOT NULL, updated INTEGER NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE documents(id INTEGER PRIMARY KEY AUTOINCREMENT,'
      ' name TEXT NOT NULL, content TEXT NOT NULL, chars INTEGER NOT NULL,'
      ' created INTEGER NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE doc_chunks(id INTEGER PRIMARY KEY AUTOINCREMENT,'
      ' doc_id INTEGER NOT NULL, idx INTEGER NOT NULL, text TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE tasks(id INTEGER PRIMARY KEY AUTOINCREMENT,'
      ' text TEXT NOT NULL, done INTEGER NOT NULL DEFAULT 0,'
      ' note_id INTEGER, created INTEGER NOT NULL)',
    );
  }

  // ---- conversations -------------------------------------------------------

  Future<List<Conversation>> listConversations({String query = ''}) async {
    final q = query.trim();
    final rows = q.isEmpty
        ? await db.query('conversations', orderBy: 'updated DESC')
        : await db.rawQuery(
            'SELECT * FROM conversations WHERE title LIKE ? OR id IN '
            '(SELECT conversation_id FROM messages WHERE text LIKE ?) '
            'ORDER BY updated DESC',
            ['%$q%', '%$q%']);
    return rows
        .map((r) => Conversation(
            r['id'] as int, r['title'] as String, r['updated'] as int))
        .toList();
  }

  Future<int> createConversation(String title) => db.insert('conversations',
      {'title': title, 'created': _now, 'updated': _now});

  Future<void> renameConversation(int id, String title) => db.update(
      'conversations', {'title': title},
      where: 'id = ?', whereArgs: [id]);

  Future<void> deleteConversation(int id) async {
    await db.delete('messages', where: 'conversation_id = ?', whereArgs: [id]);
    await db.delete('conversations', where: 'id = ?', whereArgs: [id]);
  }

  // ---- messages ------------------------------------------------------------

  Future<void> addMessage(int conversationId, String role, String text) async {
    await db.insert('messages', {
      'role': role,
      'text': text,
      'ts': _now,
      'conversation_id': conversationId,
    });
    await db.update('conversations', {'updated': _now},
        where: 'id = ?', whereArgs: [conversationId]);
  }

  Future<List<ChatMessageRecord>> messagesFor(int conversationId) async {
    final rows = await db.query('messages',
        where: 'conversation_id = ?',
        whereArgs: [conversationId],
        orderBy: 'id ASC');
    return rows.map(_msg).toList();
  }

  Future<List<ChatMessageRecord>> messagesSince(int ts) async {
    final rows = await db.query('messages',
        where: 'ts >= ?', whereArgs: [ts], orderBy: 'id ASC');
    return rows.map(_msg).toList();
  }

  static ChatMessageRecord _msg(Map<String, Object?> r) => ChatMessageRecord(
      r['id'] as int, r['role'] as String, r['text'] as String, r['ts'] as int);

  Future<void> clearHistory() async {
    await db.delete('messages');
    await db.delete('conversations');
  }

  // ---- notes ---------------------------------------------------------------

  Future<int> addNote(String title, String body, String kind) => db.insert(
      'notes', {
    'title': title,
    'body': body,
    'kind': kind,
    'created': _now,
    'updated': _now,
  });

  Future<void> updateNote(int id, String title, String body) => db.update(
      'notes', {'title': title, 'body': body, 'updated': _now},
      where: 'id = ?', whereArgs: [id]);

  Future<void> deleteNote(int id) =>
      db.delete('notes', where: 'id = ?', whereArgs: [id]);

  Future<List<NoteRecord>> listNotes(
      {List<String>? kinds, String query = '', int? since}) async {
    final where = <String>[];
    final args = <Object>[];
    if (kinds != null && kinds.isNotEmpty) {
      where.add('kind IN (${List.filled(kinds.length, '?').join(',')})');
      args.addAll(kinds);
    }
    if (query.trim().isNotEmpty) {
      where.add('(title LIKE ? OR body LIKE ?)');
      args..add('%${query.trim()}%')..add('%${query.trim()}%');
    }
    if (since != null) {
      where.add('created >= ?');
      args.add(since);
    }
    final rows = await db.query('notes',
        where: where.isEmpty ? null : where.join(' AND '),
        whereArgs: args,
        orderBy: 'created DESC');
    return rows
        .map((r) => NoteRecord(r['id'] as int, r['title'] as String,
            r['body'] as String, r['kind'] as String, r['created'] as int))
        .toList();
  }

  // ---- documents -----------------------------------------------------------

  Future<int> addDocument(
      String name, String content, List<String> chunks) async {
    return db.transaction((txn) async {
      final id = await txn.insert('documents', {
        'name': name,
        'content': content,
        'chars': content.length,
        'created': _now,
      });
      final batch = txn.batch();
      for (var i = 0; i < chunks.length; i++) {
        batch.insert('doc_chunks', {'doc_id': id, 'idx': i, 'text': chunks[i]});
      }
      await batch.commit(noResult: true);
      return id;
    });
  }

  Future<List<DocumentRecord>> listDocuments() async {
    final rows = await db.query('documents',
        columns: ['id', 'name', 'chars', 'created'], orderBy: 'created DESC');
    return rows
        .map((r) => DocumentRecord(r['id'] as int, r['name'] as String,
            r['chars'] as int, r['created'] as int))
        .toList();
  }

  Future<String> documentContent(int id) async {
    final rows = await db.query('documents',
        columns: ['content'], where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? '' : rows.first['content'] as String;
  }

  Future<void> deleteDocument(int id) async {
    await db.delete('doc_chunks', where: 'doc_id = ?', whereArgs: [id]);
    await db.delete('documents', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<ChunkRecord>> allChunks() async {
    final rows = await db.rawQuery(
        'SELECT c.doc_id, d.name, c.text FROM doc_chunks c '
        'JOIN documents d ON d.id = c.doc_id ORDER BY c.doc_id, c.idx');
    return rows
        .map((r) => ChunkRecord(
            r['doc_id'] as int, r['name'] as String, r['text'] as String))
        .toList();
  }

  // ---- tasks ---------------------------------------------------------------

  Future<int> addTask(String text, {int? noteId}) => db.insert('tasks',
      {'text': text, 'done': 0, 'note_id': noteId, 'created': _now});

  Future<void> setTaskDone(int id, bool done) => db.update(
      'tasks', {'done': done ? 1 : 0},
      where: 'id = ?', whereArgs: [id]);

  Future<void> deleteTask(int id) =>
      db.delete('tasks', where: 'id = ?', whereArgs: [id]);

  Future<List<TaskRecord>> listTasks() async {
    final rows = await db.query('tasks', orderBy: 'done ASC, created DESC');
    return rows
        .map((r) => TaskRecord(r['id'] as int, r['text'] as String,
            (r['done'] as int) == 1, r['created'] as int))
        .toList();
  }

  // ---- prefs ---------------------------------------------------------------

  Future<String?> getPref(String key) async {
    final rows = await db.query('prefs', where: 'key = ?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  Future<void> setPref(String key, String value) async {
    await db.insert('prefs', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
