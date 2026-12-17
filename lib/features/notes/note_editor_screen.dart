import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/notes/note.dart';
import '../../data/notes/notes_providers.dart';
import '../../data/notes/notes_repository.dart';
import '../../ui/app_scaffold.dart';
import '../../ui/spacing.dart';
import '../../app/errors.dart';
import '../../ui/components/error_state.dart';
import '../../ui/components/undo_snack_bar.dart';

class NoteEditorScreen extends ConsumerStatefulWidget {
  const NoteEditorScreen({
    super.key,
    required this.noteId,
    this.initialType = NoteType.note,
  });

  /// The note to edit. An empty id opens a draft. The draft goes to the
  /// repository only at the first edit.
  final String noteId;

  /// The type of a draft. The editor ignores it for a saved note.
  final NoteType initialType;

  @override
  ConsumerState<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends ConsumerState<NoteEditorScreen> {
  final _titleController = TextEditingController();
  final _contentController = TextEditingController();
  Timer? _saveDebounce;

  var _editMode = true;
  var _dirty = false;
  var _saving = false;
  Note? _currentNote;

  /// True while build copies the loaded note into the text fields.
  var _seeding = false;

  /// True if this editor created the note (from a draft).
  var _createdHere = false;

  /// The last save. Saves run one after the other, so a draft gets only
  /// one create.
  Future<void> _lastSave = Future.value();

  // Kept for the exit work in dispose, where ref is not available.
  NotesRepository? _repo;
  ProviderContainer? _container;

  bool get _isDraft => widget.noteId.trim().isEmpty;

  /// The id of the saved note, or null for a draft that is not saved.
  String? get _savedId {
    final id = _currentNote?.id ?? '';
    return id.isEmpty ? null : id;
  }

  @override
  void initState() {
    super.initState();
    if (_isDraft) {
      final now = DateTime.now();
      _currentNote = Note(
        id: '',
        userId: '',
        title: '',
        content: '',
        type: widget.initialType,
        createdAt: now,
        updatedAt: now,
      );
    }
    _contentController.addListener(_onTextChanged);
    _titleController.addListener(_onTextChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _container = ProviderScope.containerOf(context, listen: false);
  }

  @override
  void dispose() {
    _saveDebounce?.cancel();
    _runExitWork();
    _titleController.dispose();
    _contentController.dispose();
    super.dispose();
  }

  /// Saves the last edits, or deletes a note that this editor created and
  /// that is still empty. Then the note lists load again.
  void _runExitWork() {
    final repo = _repo;
    final container = _container;
    final note = _currentNote;
    if (repo == null || note == null) return;

    final empty = _isEmptyText(
      title: _titleController.text,
      content: _contentController.text,
    );
    final pendingEdits = _dirty;
    final title = _titleController.text;
    final content = _contentController.text;

    Future<void> work() async {
      // Wait for a save that is in progress. It can create the note.
      await _lastSave;
      final id = _savedId;
      if (empty) {
        if (id != null && _createdHere) await repo.delete(id);
      } else if (pendingEdits) {
        await _persist(repo, title: title, content: content);
      }
    }

    work().catchError((_) {}).whenComplete(() {
      container?.invalidate(notesListProvider);
      container?.invalidate(notesSearchProvider);
    });
  }

  static bool _isEmptyText({required String title, required String content}) {
    final t = title.trim();
    return (t.isEmpty || t == 'Untitled') && content.trim().isEmpty;
  }

  void _onTextChanged() {
    final note = _currentNote;
    if (note == null || _seeding) return;
    if (_titleController.text == note.title &&
        _contentController.text == note.content &&
        !_dirty) {
      return;
    }
    setState(() => _dirty = true);
    _scheduleSave();
  }

  void _scheduleSave() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 550), _saveNow);
  }

  void _onTypeChanged(NoteType type) {
    final note = _currentNote;
    if (note == null || note.type == type) return;
    setState(() {
      _currentNote = note.copyWith(type: type);
      _dirty = true;
    });
    _scheduleSave();
  }

  /// Writes the note to [repo]. A draft gets a create, a saved note gets
  /// an update. An empty draft stays local.
  Future<void> _persist(
    NotesRepository repo, {
    required String title,
    required String content,
  }) async {
    final note = _currentNote;
    if (note == null) return;
    if (_savedId == null && _isEmptyText(title: title, content: content)) {
      return;
    }
    final trimmed = title.trim();
    final next = note.copyWith(
      // The repository does not accept an empty title.
      title: trimmed.isEmpty ? 'Untitled' : trimmed,
      content: content,
      updatedAt: DateTime.now(),
    );
    if (_savedId == null) {
      _currentNote = await repo.create(next);
      _createdHere = true;
    } else {
      _currentNote = await repo.update(next);
    }
  }

  Future<void> _saveNow() async {
    if (_currentNote == null) return;
    if (!_dirty) return;

    final repo = ref.read(notesRepositoryProvider);
    if (repo == null) return;

    setState(() => _saving = true);

    final title = _titleController.text;
    final content = _contentController.text;
    final save = _lastSave.then(
      (_) => _persist(repo, title: title, content: content),
    );
    _lastSave = save.catchError((_) {});

    try {
      await save;
      if (!mounted) return;
      setState(() {
        // New text can come during the save. Keep it marked as not saved.
        _dirty = _titleController.text != title ||
            _contentController.text != content;
        _saving = false;
      });
      final id = _savedId;
      if (id != null) ref.invalidate(noteProvider(id));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e))),
      );
    }
  }

  void _toggleMode() {
    setState(() => _editMode = !_editMode);
  }

  void _wrapSelection(String left, String right) {
    _contentController.value =
        wrapNoteSelection(_contentController.value, left, right);
  }

  void _insertAtLineStart(String prefix) {
    _contentController.value =
        insertNoteLinePrefix(_contentController.value, prefix);
  }

  /// Deletes the note with Undo instead of an "Are you sure?" dialog.
  ///
  /// The editor closes and the note lists hide the note at once. The delete
  /// is sent only when the Undo snack bar closes, so Undo needs no restore
  /// on the server (a deleted note cannot come back there).
  Future<void> _handleDelete() async {
    final repo = ref.read(notesRepositoryProvider);
    final container = _container;
    final id = _savedId;
    if (repo == null || container == null || id == null) return;

    _saveDebounce?.cancel();
    try {
      // Let a save in progress finish, so it cannot bring the note back.
      await _lastSave;
    } catch (_) {}
    if (!mounted) return;

    final title = _titleController.text.trim();
    final messenger = ScaffoldMessenger.of(context);
    final pending = container.read(pendingNoteDeletesProvider.notifier);
    pending.add(id);
    // The note is going. Do not save it again on exit.
    _currentNote = null;
    _dirty = false;

    showUndoSnackBar(
      messenger,
      message: title.isEmpty ? 'Note deleted' : 'Deleted "$title"',
      onUndo: () {
        pending.remove(id);
        container.invalidate(notesListProvider);
      },
      commit: () async {
        await repo.delete(id);
        pending.remove(id);
        container.invalidate(notesListProvider);
        container.invalidate(noteProvider(id));
      },
      onCommitError: (e) {
        pending.remove(id);
        messenger.showSnackBar(
          SnackBar(content: Text(friendlyError(e))),
        );
      },
    );

    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/settings/notes');
    }
  }

  Future<void> _handlePin() async {
    final repo = ref.read(notesRepositoryProvider);
    final id = _savedId;
    if (repo == null || id == null) return;

    try {
      await repo.togglePinned(id);
      if (!mounted) return;
      // Keep the local copy in sync, so a later save keeps the pin.
      final wasPinned = _currentNote?.pinned == true;
      setState(() => _currentNote = _currentNote?.copyWith(pinned: !wasPinned));
      ref.invalidate(noteProvider(id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(wasPinned ? 'Unpinned' : 'Pinned'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e))),
      );
    }
  }

  Future<void> _handleArchive() async {
    final repo = ref.read(notesRepositoryProvider);
    final id = _savedId;
    if (repo == null || id == null) return;

    try {
      await repo.archive(id);
      if (!mounted) return;
      setState(() => _currentNote = _currentNote?.copyWith(archived: true));
      ref.invalidate(noteProvider(id));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Archived')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    _repo = ref.watch(notesRepositoryProvider);

    if (_isDraft) {
      return _buildEditor(context, _currentNote!);
    }

    final asyncNote = ref.watch(noteProvider(widget.noteId));

    return asyncNote.when(
      data: (note) {
        if (note == null) {
          return const AppScaffold(
            title: 'Note not found',
            children: [
              Center(child: Text('This note does not exist.')),
            ],
          );
        }

        // Initialize controllers if note changed
        if (_currentNote?.id != note.id) {
          _currentNote = note;
          _seeding = true;
          _titleController.text = note.title;
          _contentController.text = note.content;
          _seeding = false;
          _dirty = false;
        }

        return _buildEditor(context, _currentNote!);
      },
      loading: () => const AppScaffold(
        title: 'Loading...',
        children: [
          Center(child: CircularProgressIndicator()),
        ],
      ),
      error: (error, stack) => AppScaffold(
        title: 'Note',
        children: [
          ErrorState(
            title: "Couldn't load this note",
            message: friendlyError(error),
            onRetry: () => ref.invalidate(noteProvider(widget.noteId)),
          ),
        ],
      ),
    );
  }

  Widget _buildEditor(BuildContext context, Note note) {
    final saved = _savedId != null;
    final title = _titleController.text.trim();
    return AppScaffold(
      title: title.isEmpty ? (saved ? 'Untitled' : 'New note') : title,
      actions: [
        if (_saving)
          const Padding(
            padding: EdgeInsets.all(16),
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else if (_dirty)
          Text(
            'Unsaved…',
            style: Theme.of(context).textTheme.bodySmall,
          )
        else if (saved)
          Text(
            'Saved',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                ),
          ),
        IconButton(
          tooltip: _editMode ? 'Preview' : 'Edit',
          onPressed: _toggleMode,
          icon: Icon(_editMode ? Icons.visibility : Icons.edit),
        ),
        // A draft has nothing to pin, archive or delete.
        if (saved) ...[
          IconButton(
            tooltip: note.pinned ? 'Unpin' : 'Pin',
            onPressed: _handlePin,
            icon: Icon(note.pinned ? Icons.push_pin : Icons.push_pin_outlined),
          ),
          IconButton(
            tooltip: 'Archive',
            onPressed: _handleArchive,
            icon: const Icon(Icons.archive_outlined),
          ),
          IconButton(
            tooltip: 'Delete',
            onPressed: _handleDelete,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ],
      body: Padding(
        padding: const EdgeInsets.all(AppSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // A daily note keeps its type. It needs a date.
            if (note.type != NoteType.daily) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: SegmentedButton<NoteType>(
                  key: const Key('note_type_selector'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: NoteType.note,
                      icon: Icon(Icons.note_outlined),
                      label: Text('Note'),
                    ),
                    ButtonSegment(
                      value: NoteType.inbox,
                      icon: Icon(Icons.inbox_outlined),
                      label: Text('Inbox'),
                    ),
                    ButtonSegment(
                      value: NoteType.project,
                      icon: Icon(Icons.workspaces_outlined),
                      label: Text('Project'),
                    ),
                  ],
                  selected: {note.type},
                  onSelectionChanged: (s) => _onTypeChanged(s.first),
                ),
              ),
              Gap.h12,
            ],
            // Title field
            TextField(
              controller: _titleController,
              autofocus: _isDraft,
              decoration: const InputDecoration(
                labelText: 'Title',
                hintText: 'Untitled',
              ),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Gap.h16,
            if (_editMode) ...[
              _EditorToolbar(
                onBold: () => _wrapSelection('**', '**'),
                onItalic: () => _wrapSelection('_', '_'),
                onCode: () => _wrapSelection('`', '`'),
                onCodeBlock: () => _wrapSelection('\n```\n', '\n```\n'),
                onH1: () => _insertAtLineStart('# '),
                onH2: () => _insertAtLineStart('## '),
                onCheckbox: () => _insertAtLineStart('- [ ] '),
                onWikiLink: () => _wrapSelection('[[', ']]'),
                onLink: () => _wrapSelection('[', '](https://)'),
              ),
              Gap.h12,
            ],
            Expanded(
              child: _editMode
                  ? Card(
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpace.s16),
                        child: TextField(
                          controller: _contentController,
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            hintText: 'Start writing...',
                          ),
                          maxLines: null,
                          expands: true,
                          textAlignVertical: TextAlignVertical.top,
                        ),
                      ),
                    )
                  : Card(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(AppSpace.s16),
                        child: MarkdownBody(
                          data: _contentController.text,
                          selectable: true,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
      children: const [],
    );
  }
}

// Reuse the editor toolbar from secret_notes_screen
class _EditorToolbar extends StatelessWidget {
  const _EditorToolbar({
    required this.onBold,
    required this.onItalic,
    required this.onCode,
    required this.onCodeBlock,
    required this.onH1,
    required this.onH2,
    required this.onCheckbox,
    required this.onWikiLink,
    required this.onLink,
  });

  final VoidCallback onBold;
  final VoidCallback onItalic;
  final VoidCallback onCode;
  final VoidCallback onCodeBlock;
  final VoidCallback onH1;
  final VoidCallback onH2;
  final VoidCallback onCheckbox;
  final VoidCallback onWikiLink;
  final VoidCallback onLink;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s12),
        child: Wrap(
          spacing: AppSpace.s8,
          runSpacing: AppSpace.s8,
          children: [
            _ToolButton(
              tooltip: 'Bold',
              icon: Icons.format_bold,
              onPressed: onBold,
            ),
            _ToolButton(
              tooltip: 'Italic',
              icon: Icons.format_italic,
              onPressed: onItalic,
            ),
            _ToolButton(
              tooltip: 'Inline code',
              icon: Icons.code,
              onPressed: onCode,
            ),
            _ToolButton(
              tooltip: 'Code block',
              icon: Icons.data_object,
              onPressed: onCodeBlock,
            ),
            _ToolButton(
              tooltip: 'Heading 1',
              icon: Icons.title,
              onPressed: onH1,
            ),
            _ToolButton(
              tooltip: 'Heading 2',
              icon: Icons.text_fields,
              onPressed: onH2,
            ),
            _ToolButton(
              tooltip: 'Checkbox',
              icon: Icons.check_box_outlined,
              onPressed: onCheckbox,
            ),
            _ToolButton(
              tooltip: 'Wiki link [[Note]]',
              icon: Icons.link,
              onPressed: onWikiLink,
            ),
            _ToolButton(
              tooltip: 'Markdown link',
              icon: Icons.add_link,
              onPressed: onLink,
            ),
          ],
        ),
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        icon: Icon(icon),
        onPressed: onPressed,
        tooltip: tooltip,
      ),
    );
  }
}

/// Clamps a selection offset into the text. A missing selection (-1) means
/// the end of the text.
int _clampOffset(int offset, int length) =>
    offset < 0 ? length : (offset > length ? length : offset);

/// Wraps the selection in [left] and [right], or inserts both at the caret.
@visibleForTesting
TextEditingValue wrapNoteSelection(
  TextEditingValue value,
  String left,
  String right,
) {
  final text = value.text;
  final start = _clampOffset(value.selection.start, text.length);
  final end = _clampOffset(value.selection.end, text.length);
  final a = start < end ? start : end;
  final b = start < end ? end : start;
  final selected = text.substring(a, b);
  return TextEditingValue(
    text: text.replaceRange(a, b, '$left$selected$right'),
    selection: TextSelection.collapsed(
      offset: selected.isEmpty
          ? (a + left.length)
          : (b + left.length + right.length),
    ),
  );
}

/// Puts [prefix] ("- [ ] ", "# ") at the start of the caret's line.
///
/// With the caret at 0, `lastIndexOf('\n', -1)` threw a RangeError, and the
/// half-applied edit broke every later toolbar tap.
@visibleForTesting
TextEditingValue insertNoteLinePrefix(TextEditingValue value, String prefix) {
  final text = value.text;
  final caret = _clampOffset(value.selection.start, text.length);
  final lineStart = caret == 0 ? 0 : text.lastIndexOf('\n', caret - 1) + 1;
  return TextEditingValue(
    text: text.replaceRange(lineStart, lineStart, prefix),
    selection: TextSelection.collapsed(offset: caret + prefix.length),
  );
}
