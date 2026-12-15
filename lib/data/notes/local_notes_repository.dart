import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'note.dart';
import 'notes_repository.dart';

/// Keeps notes on the device, in shared preferences.
///
/// Demo mode uses this repository. It has no server and no account.
class LocalNotesRepository implements NotesRepository {
  LocalNotesRepository(this._prefs, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final SharedPreferences _prefs;
  final DateTime Function() _now;

  static const storageKey = 'local_notes_v1';
  static const _localUserId = 'local';

  List<Note> _readAll() {
    final raw = _prefs.getString(storageKey);
    if (raw == null || raw.trim().isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return [
        for (final item in decoded)
          if (item is Map<String, Object?>) Note.fromJson(item),
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> _writeAll(List<Note> notes) async {
    await _prefs.setString(
      storageKey,
      jsonEncode([for (final n in notes) n.toJson()]),
    );
  }

  static List<Note> _newestFirst(Iterable<Note> notes) {
    final list = notes.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  String _newId() {
    final r = Random();
    final micros = _now().microsecondsSinceEpoch;
    // Two 30-bit parts: on web, `1 << 32` is 0 and nextInt(0) throws, so
    // no note could ever save there.
    return 'local-$micros-${r.nextInt(1 << 30)}-${r.nextInt(1 << 30)}';
  }

  Note _require(List<Note> notes, String id) {
    for (final n in notes) {
      if (n.id == id) return n;
    }
    throw StateError('Note not found.');
  }

  Future<void> _replace(Note note) async {
    final notes = _readAll();
    await _writeAll([
      for (final n in notes)
        if (n.id == note.id) note else n,
    ]);
  }

  @override
  Future<List<Note>> listAll({
    NoteType? type,
    bool? pinned,
    bool? archived,
    String? date,
  }) async {
    return _newestFirst(
      _readAll().where((n) {
        if (type != null && n.type != type) return false;
        if (pinned != null && n.pinned != pinned) return false;
        if (archived != null && n.archived != archived) return false;
        if (date != null && n.date != date) return false;
        return true;
      }),
    );
  }

  @override
  Future<Note?> getById(String id) async {
    for (final n in _readAll()) {
      if (n.id == id) return n;
    }
    return null;
  }

  @override
  Future<Note> create(Note note) async {
    final now = _now();
    final created = Note(
      id: _newId(),
      userId: _localUserId,
      title: note.title,
      content: note.content,
      type: note.type,
      projectData: note.projectData,
      pinned: note.pinned,
      archived: note.archived,
      date: note.date,
      templateId: note.templateId,
      createdAt: now,
      updatedAt: now,
    );
    await _writeAll([..._readAll(), created]);
    return created;
  }

  @override
  Future<Note> update(Note note) async {
    _require(_readAll(), note.id);
    final updated = note.copyWith(updatedAt: _now());
    await _replace(updated);
    return updated;
  }

  @override
  Future<void> delete(String id) async {
    await _writeAll([
      for (final n in _readAll())
        if (n.id != id) n,
    ]);
  }

  @override
  Future<Note> getOrCreateDailyNote(String ymd) async {
    for (final n in _readAll()) {
      if (n.type == NoteType.daily && n.date == ymd) return n;
    }
    final now = _now();
    return create(
      Note(
        id: '',
        userId: _localUserId,
        title: ymd,
        content: '',
        type: NoteType.daily,
        date: ymd,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  @override
  Future<List<Note>> search(String query) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return _newestFirst(
      _readAll().where(
        (n) =>
            n.title.toLowerCase().contains(q) ||
            n.content.toLowerCase().contains(q),
      ),
    );
  }

  @override
  Future<void> togglePinned(String id) async {
    final note = _require(_readAll(), id);
    await _replace(note.copyWith(pinned: !note.pinned, updatedAt: _now()));
  }

  @override
  Future<void> archive(String id) async {
    final note = _require(_readAll(), id);
    await _replace(note.copyWith(archived: true, updatedAt: _now()));
  }

  @override
  Future<void> updateLastAccessed(String id) async {
    final note = _require(_readAll(), id);
    await _replace(note.copyWith(lastAccessedAt: _now()));
  }
}
