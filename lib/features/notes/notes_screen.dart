import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';

import '../../data/notes/note.dart';
import '../../data/notes/notes_providers.dart';
import '../../data/notes/notes_repository.dart';
import '../../ui/app_scaffold.dart';
import '../../ui/components/empty_state_card.dart';
import '../../ui/components/note_card.dart';
import '../../ui/components/note_filters.dart';
import '../../ui/components/note_search_bar.dart';
import '../../ui/spacing.dart';
import '../../app/errors.dart';
import '../../ui/components/error_state.dart';
import 'notes_first_run_empty_state.dart';

/// Refresh provider to trigger list updates
final _notesRefreshProvider = StateProvider<int>((_) => 0);

/// Provider that watches the refresh counter
final _notesListWithRefreshProvider =
    FutureProvider.family<List<Note>, NotesFilter>((ref, filter) {
  ref.watch(_notesRefreshProvider);
  return ref.watch(notesListProvider(filter).future);
});

class NotesScreen extends ConsumerStatefulWidget {
  const NotesScreen({super.key});

  @override
  ConsumerState<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends ConsumerState<NotesScreen> {
  final _searchController = TextEditingController();
  String _searchQuery = '';
  NoteType? _selectedType;
  bool _showPinned = false;
  bool _showArchived = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _refresh() {
    // The list providers keep their data. Invalidate them to load again.
    ref.invalidate(notesListProvider);
    ref.invalidate(notesSearchProvider);
    ref.read(_notesRefreshProvider.notifier).state++;
  }

  /// Pull-to-refresh. It waits for the list to load again.
  Future<void> _pullToRefresh() async {
    _refresh();
    final query = _searchQuery.trim();
    try {
      if (query.isNotEmpty) {
        await ref.read(notesSearchProvider(_searchQuery).future);
      } else {
        await ref.read(_notesListWithRefreshProvider(_buildFilter()).future);
      }
    } catch (_) {
      // The list shows the error.
    }
  }

  void _onSearchChanged(String query) {
    setState(() {
      _searchQuery = query;
    });
  }

  NotesFilter _buildFilter() {
    return NotesFilter(
      type: _selectedType,
      pinned: _showPinned ? true : null,
      archived: _showArchived ? true : null,
    );
  }

  Future<void> _handlePin(Note note) async {
    final repo = ref.read(notesRepositoryProvider);
    if (repo == null) return;

    try {
      await repo.togglePinned(note.id);
      if (!mounted) return;
      _refresh();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(note.pinned ? 'Unpinned' : 'Pinned'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e))),
      );
    }
  }

  Future<void> _handleArchive(Note note) async {
    final repo = ref.read(notesRepositoryProvider);
    if (repo == null) return;

    try {
      await repo.archive(note.id);
      if (!mounted) return;
      _refresh();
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

  /// Opens a draft note with the type of the active filter. The editor
  /// saves the note only after the user types.
  Future<void> _createNote() async {
    final type = switch (_selectedType) {
      NoteType.inbox => NoteType.inbox,
      NoteType.project => NoteType.project,
      _ => NoteType.note,
    };
    await _openEditor('/settings/notes/new?type=${type.dbValue}');
  }

  Future<void> _openEditor(String location) async {
    await context.push(location);
    if (!mounted) return;
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.read(notesRepositoryProvider);
    final filter = _buildFilter();

    // Use search provider if there's a query, otherwise use filtered list
    final asyncNotes = _searchQuery.trim().isNotEmpty
        ? ref.watch(notesSearchProvider(_searchQuery))
        : ref.watch(_notesListWithRefreshProvider(filter));

    return AppScaffold(
      title: 'Notes',
      actions: [
        IconButton(
          tooltip: 'New note',
          onPressed: _createNote,
          icon: const Icon(Icons.note_add_outlined),
        ),
      ],
      body: RefreshIndicator(
        onRefresh: _pullToRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(AppSpace.s16),
          children: _buildContent(repo, asyncNotes),
        ),
      ),
      children: const [],
    );
  }

  List<Widget> _buildContent(
    NotesRepository? repo,
    AsyncValue<List<Note>> asyncNotes,
  ) {
    // A new user with no notes at all sees what Notes is for, not an empty
    // search and filter bar.
    final firstRun = repo != null &&
        _searchQuery.trim().isEmpty &&
        _selectedType == null &&
        !_showPinned &&
        !_showArchived &&
        asyncNotes.value?.isEmpty == true;
    if (firstRun) return [NotesFirstRunEmptyState(onAdd: _createNote)];
    return [
      NoteSearchBar(
        onSearchChanged: _onSearchChanged,
      ),
      Gap.h16,
      NoteFilters(
        selectedType: _selectedType,
        showPinned: _showPinned,
        showArchived: _showArchived,
        onTypeChanged: (type) => setState(() => _selectedType = type),
        onPinnedToggled: (value) => setState(() => _showPinned = value),
        onArchivedToggled: (value) => setState(() => _showArchived = value),
      ),
      Gap.h16,
      if (repo == null)
        EmptyStateCard(
          icon: Icons.cloud_off,
          title: 'Notes are unavailable',
          description: "Can't connect right now. Try again.",
          ctaLabel: 'Try again',
          onCtaPressed: _refresh,
        )
      else
        asyncNotes.when(
          data: (notes) {
            // Apply filters to search results if needed
            var filtered = _searchQuery.trim().isNotEmpty
                ? notes.where((note) {
                    if (_selectedType != null && note.type != _selectedType) {
                      return false;
                    }
                    if (_showPinned && !note.pinned) {
                      return false;
                    }
                    if (_showArchived && !note.archived) {
                      return false;
                    }
                    return true;
                  }).toList()
                : notes;
            // Hide notes whose delete can still be undone.
            final pending = ref.watch(pendingNoteDeletesProvider);
            if (pending.isNotEmpty) {
              filtered = [
                for (final n in filtered)
                  if (!pending.contains(n.id)) n,
              ];
            }

            if (filtered.isEmpty) {
              return EmptyStateCard(
                icon: _searchQuery.trim().isNotEmpty
                    ? Icons.search_off
                    : _selectedType != null
                        ? Icons.note_outlined
                        : Icons.inbox_outlined,
                title: _searchQuery.trim().isNotEmpty
                    ? 'No results'
                    : _selectedType != null
                        ? 'No ${_selectedType!.name} notes'
                        : 'No notes yet',
                description: _searchQuery.trim().isNotEmpty
                    ? 'Try a different search.'
                    : 'Write your first note.',
                ctaLabel: _searchQuery.trim().isNotEmpty ? null : 'New note',
                onCtaPressed:
                    _searchQuery.trim().isNotEmpty ? null : _createNote,
              );
            }

            return Column(
              children: [
                for (final note in filtered) ...[
                  NoteCard(
                    note: note,
                    onTap: () => _openEditor('/settings/notes/${note.id}'),
                    onPin: () => _handlePin(note),
                    onArchive: () => _handleArchive(note),
                  ),
                  Gap.h12,
                ],
              ],
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, stack) => ErrorState(
            title: "Couldn't load notes",
            message: friendlyError(error),
            onRetry: _refresh,
          ),
        ),
    ];
  }
}
