import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/errors.dart';
import '../../ui/design_system.dart';
import '../../ui/spacing.dart';
import 'account_deletion_service.dart';

/// A bottom sheet that deletes the account of the signed-in user.
///
/// The user must type [confirmWord] to enable the delete button. The sheet
/// gets the service from [accountDeletionServiceProvider].
class DeleteAccountSheet extends ConsumerStatefulWidget {
  const DeleteAccountSheet({super.key, this.onDeleted});

  /// The word that the user must type.
  static const String confirmWord = 'DELETE';

  /// Called after the server deleted the account.
  final VoidCallback? onDeleted;

  /// Shows the sheet. Returns true if the account was deleted.
  ///
  /// After a deletion the user is signed out. The auth listener of the app
  /// can close the sheet before this future completes. The result is still
  /// true in that case.
  static Future<bool> show(BuildContext context) async {
    var deleted = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      // A drag would close the sheet while the deletion runs.
      enableDrag: false,
      builder: (_) => DeleteAccountSheet(onDeleted: () => deleted = true),
    );
    return deleted;
  }

  @override
  ConsumerState<DeleteAccountSheet> createState() => _DeleteAccountSheetState();
}

class _DeleteAccountSheetState extends ConsumerState<DeleteAccountSheet> {
  final _controller = TextEditingController();
  bool _busy = false;
  String? _error;

  bool get _confirmed =>
      _controller.text.trim() == DeleteAccountSheet.confirmWord;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    final service = ref.read(accountDeletionServiceProvider);
    if (service == null) {
      setState(() => _error = 'Account deletion is not available right now.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await service.deleteAccount();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyError(e);
      });
      return;
    }

    widget.onDeleted?.call();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return PopScope(
      canPop: !_busy,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            AppSpace.s16,
            AppSpace.s24,
            AppSpace.s16,
            AppSpace.s16 + bottomInset,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Delete your account', style: theme.textTheme.titleLarge),
              Gap.h12,
              Text(
                'This deletes your account and all your data: tasks, notes, '
                'focus history, friends, crews and alerts.',
                style: theme.textTheme.bodyMedium,
              ),
              Gap.h8,
              Text(
                'You cannot undo this.',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              Gap.h16,
              TextField(
                controller: _controller,
                enabled: !_busy,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: 'Type ${DeleteAccountSheet.confirmWord} to confirm',
                  border: OutlineInputBorder(
                    borderRadius: DesignRadius.mediumBorder,
                  ),
                ),
              ),
              if (_error != null) ...[
                Gap.h12,
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: colors.error),
                  ),
                ),
              ],
              Gap.h24,
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed:
                          _busy ? null : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        minimumSize: DesignAccessibility.minTapTargetSize,
                        shape: RoundedRectangleBorder(
                          borderRadius: DesignRadius.smallBorder,
                        ),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  Gap.w12,
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy || !_confirmed ? null : _delete,
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.error,
                        foregroundColor: colors.onError,
                        minimumSize: DesignAccessibility.minTapTargetSize,
                        shape: RoundedRectangleBorder(
                          borderRadius: DesignRadius.smallBorder,
                        ),
                      ),
                      child: _busy
                          ? SizedBox.square(
                              dimension: AppSpace.s16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colors.onError,
                                semanticsLabel: 'Deleting account',
                              ),
                            )
                          : const Text('Delete account'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
