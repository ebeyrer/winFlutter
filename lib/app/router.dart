import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../coach/debug/coach_debug_page.dart';
import '../features/auth/auth_screen.dart';
import '../features/auth/password_recovery_screen.dart';
import '../features/focus/ui/focus_entry_screen.dart';
import '../features/focus/ui/focus_history_screen.dart';
import '../features/focus/ui/focus_policies_screen.dart';
import '../features/focus/ui/focus_policy_editor_screen.dart';
import '../data/notes/note.dart';
import '../data/social/social_providers.dart';
import '../features/rollups/rollups_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/settings/trackers/tracker_editor_screen.dart';
import '../features/settings/trackers/trackers_screen.dart';
import '../features/setup/setup_screen.dart';
import '../features/social/ui/alert_detail_screen.dart';
import '../features/social/ui/crew_screen.dart';
import '../features/social/ui/alerts_screen.dart';
import '../features/social/ui/exit_request_screen.dart';
import '../features/social/ui/friends_screen.dart';
import '../features/social/ui/username_screen.dart';
import '../ui/app_tabs.dart';
import '../features/admin/admin_dashboard_screen.dart';
import '../features/feedback/feedback_screen.dart';
import '../features/notes/note_editor_screen.dart';
import '../features/notes/notes_screen.dart';
import '../features/onboarding/onboarding_flow.dart';
import '../features/onboarding/onboarding_store.dart';
import '../features/onboarding/welcome_screen.dart';
import '../features/tasks/all_tasks_screen.dart';
import '../features/today/today_screen.dart';
import '../features/today/zombie_task_review_screen.dart';
import '../features/tasks/task_details_screen.dart';
import '../ui/desktop_nav_shell.dart';
import '../ui/nav_shell.dart';
import '../ui/responsive.dart';
import 'admin.dart';
import 'auth.dart';
import 'auth_link_notice.dart';
import 'env.dart';

String? _safeRelativeLocationFromNextParam(String? nextParam) {
  if (nextParam == null || nextParam.trim().isEmpty) return null;
  final decoded = Uri.decodeComponent(nextParam.trim());

  // Only allow safe, app-internal relative paths.
  if (!decoded.startsWith('/')) return null;
  final uri = Uri.tryParse(decoded);
  if (uri == null) return null;
  if (uri.hasScheme || uri.hasAuthority) return null;

  return uri.toString();
}

/// Loads my social profile for the router.
///
/// The router waits for the load to finish. If the load fails, it returns
/// [_profileUnknown] so that the router does not bounce the user.
const _profileUnknown = Object();

Future<Object?> _loadMyProfileForRouter(Ref ref) async {
  try {
    return await ref.read(myProfileProvider.future);
  } catch (_) {
    return _profileUnknown;
  }
}

final _routerRefreshNotifierProvider = Provider<_RouterRefreshNotifier>((ref) {
  final notifier = _RouterRefreshNotifier();
  // Any auth state change should refresh the router so redirects apply.
  ref.listen(authStateProvider, (_, __) => notifier.refresh());
  // Finishing the onboarding must release the onboarding redirect.
  ref.listen(onboardingVersionProvider, (_, __) => notifier.refresh());
  // A notice from an email link opens sign-in.
  ref.listen(authLinkNoticeProvider, (_, __) => notifier.refresh());
  ref.onDispose(notifier.dispose);
  return notifier;
});

final routerProvider = Provider<GoRouter>((ref) {
  final auth = ref.watch(authStateProvider).value;
  final refreshNotifier = ref.watch(_routerRefreshNotifierProvider);

  return GoRouter(
    initialLocation: '/today',
    refreshListenable: refreshNotifier,
    redirect: (context, state) {
      final isSignedIn = auth?.isSignedIn == true;
      final needsSetup = auth?.needsSetup == true;
      final needsPasswordReset = auth?.needsPasswordReset == true;

      final goingToAuth = state.matchedLocation == '/auth' ||
          state.matchedLocation == '/welcome';
      final goingToOnboarding = state.matchedLocation == '/onboarding';
      final goingToSetup = state.matchedLocation == '/setup';
      final goingToPasswordRecovery = state.matchedLocation == '/auth/recovery';

      if (needsSetup) {
        return goingToSetup ? null : '/setup';
      }

      if (needsPasswordReset) {
        return goingToPasswordRecovery ? null : '/auth/recovery';
      }

      if (!isSignedIn) {
        // Allow the recovery route to show a helpful "invalid/expired link"
        // state even if a session couldn't be established.
        if (goingToPasswordRecovery) return null;
        // After an email link that did not sign the user in (for example a
        // confirmation link opened in another browser), open sign-in with
        // the message.
        if (ref.read(authLinkNoticeProvider) != null &&
            state.matchedLocation != '/auth') {
          return '/auth?mode=signin';
        }
        if (goingToAuth) return null;
        final location = state.uri.toString();
        if (location == '/today' || location == '/') return '/welcome';
        return Uri(path: '/welcome', queryParameters: {'next': location})
            .toString();
      }

      // A new account sees the onboarding once, before anything else.
      final userId = auth?.userId;
      final needsOnboarding = userId != null &&
          ref.read(onboardingStoreProvider).needsOnboarding(
                userId: userId,
                accountCreatedAt: auth?.accountCreatedAt,
              );
      if (needsOnboarding) {
        return goingToOnboarding ? null : '/onboarding';
      }
      if (goingToOnboarding) return '/today';

      if (goingToAuth || goingToSetup) {
        final safeNext = _safeRelativeLocationFromNextParam(
          state.uri.queryParameters['next'],
        );
        return safeNext ?? '/today';
      }

      // Social routes need a profile. Only the username screen is open.
      // The redirect waits for the profile load, so a slow load does not
      // send a user with a profile to the username screen.
      final path = state.matchedLocation;
      final isSocial = path == '/social' || path.startsWith('/social/');
      // With no server (the demo), every Crew link goes to the Crew tab,
      // which explains why Crew is off and offers a way out. The username
      // form would fail only after Save.
      final isCrewLink =
          isSocial || path.startsWith('/add/') || path.startsWith('/crew/');
      if (isCrewLink && ref.read(socialRepositoryProvider) == null) {
        return '/crew';
      }
      // The username screen goes to the first target after the save.
      if (isSocial && path != '/social/username') {
        final next = state.uri.toString();
        return _loadMyProfileForRouter(ref).then(
          (profile) => profile == null
              ? Uri(
                  path: '/social/username',
                  queryParameters: {'next': next},
                ).toString()
              : null,
        );
      }

      return null;
    },
    errorBuilder: (context, state) => const _NotFoundScreen(),
    routes: [
      // Daily Coach M1: dev-only page that runs the heuristic planner over
      // seeded personas. Registered in debug builds, or in DEMO_MODE in a
      // profile build. Never registered in a release build.
      if (coachDebugAvailable(demoMode: ref.read(envProvider).demoMode))
        GoRoute(
          path: coachDebugRoutePath,
          builder: (context, state) => CoachDebugPage(
            initialPersonaKey: state.uri.queryParameters['persona'],
          ),
        ),
      GoRoute(
        path: '/welcome',
        builder: (context, state) => WelcomeScreen(
          next: _safeRelativeLocationFromNextParam(
            state.uri.queryParameters['next'],
          ),
        ),
      ),
      GoRoute(
        path: '/onboarding',
        builder: (context, state) => const OnboardingFlow(),
      ),
      GoRoute(
        path: '/social/username',
        builder: (context, state) => UsernameScreen(
          invitedBy: state.uri.queryParameters['invitedBy'],
          next: _safeRelativeLocationFromNextParam(
            state.uri.queryParameters['next'],
          ),
        ),
      ),
      GoRoute(
        path: '/social/friends',
        builder: (context, state) => FriendsScreen(
          addUsername: state.uri.queryParameters['add'],
        ),
      ),
      GoRoute(
        path: '/social/alerts',
        builder: (context, state) => const AlertsScreen(),
        routes: [
          GoRoute(
            path: ':id',
            builder: (context, state) => AlertDetailScreen(
              alertId: state.pathParameters['id'] ?? '',
            ),
          ),
        ],
      ),
      GoRoute(
        // Crew v2 R8/R17: a crew member answers an exit request (push tap).
        path: '/crew/exit/:id',
        builder: (context, state) => ExitRequestScreen(
          requestId: state.pathParameters['id'] ?? '',
        ),
      ),
      GoRoute(
        // Invite link. A user without a profile claims a username first.
        path: '/add/:username',
        redirect: (context, state) async {
          final username = state.pathParameters['username'] ?? '';
          final profile = await _loadMyProfileForRouter(ref);
          final target = profile == null
              ? Uri(
                  path: '/social/username',
                  queryParameters: {'invitedBy': username},
                )
              : Uri(
                  path: '/social/friends',
                  queryParameters: {'add': username},
                );
          return target.toString();
        },
      ),
      GoRoute(
        // Old links to the top-level admin page.
        path: '/admin',
        redirect: (context, state) => '/settings/admin',
      ),
      GoRoute(
        // Old links to the progress page.
        path: '/rollups',
        redirect: (context, state) => '/settings/rollups',
      ),
      GoRoute(
        path: '/setup',
        builder: (context, state) => const SetupScreen(),
      ),
      GoRoute(
        path: '/auth',
        builder: (context, state) => AuthScreen(
          next: state.uri.queryParameters['next'],
          mode: state.uri.queryParameters['mode'],
        ),
      ),
      GoRoute(
        path: '/auth/recovery',
        builder: (context, state) => const PasswordRecoveryScreen(),
      ),
      GoRoute(
        // Legacy URLs (keep for safety): redirect /home/* -> /* while preserving query params.
        path: '/home',
        redirect: (context, state) => '/today',
        routes: [
          GoRoute(
            path: ':rest(.*)',
            redirect: (context, state) {
              final rest = state.pathParameters['rest'] ?? '';
              final query = state.uri.hasQuery ? '?${state.uri.query}' : '';
              return '/$rest$query';
            },
          ),
        ],
      ),
      StatefulShellRoute.indexedStack(
        // Desktop apps always use the sidebar shell. On web, the width
        // decides, with the same breakpoint as the layouts.
        builder: (context, state, navigationShell) =>
            useDesktopShell(context)
                ? DesktopNavShell(navigationShell: navigationShell)
                : NavShell(navigationShell: navigationShell),
        branches: [
          // The order comes from appTabOrder (lib/ui/app_tabs.dart).
          for (final tab in appTabOrder)
            switch (tab) {
              AppTab.today => StatefulShellBranch(
                  routes: [
                    GoRoute(
                      path: '/today',
                      builder: (context, state) => TodayScreen(
                        initialYmd: state.uri.queryParameters['ymd'],
                      ),
                      routes: [
                        // New tracker from the Today card. After the save, the
                        // editor returns to Today, not to Settings.
                        GoRoute(
                          path: 'trackers/new',
                          builder: (context, state) =>
                              const TrackerEditorScreen(
                            trackerId: null,
                            returnTo: '/today',
                          ),
                        ),
                        GoRoute(
                          path: 'task/:id',
                          builder: (context, state) => TaskDetailsScreen(
                            taskId: state.pathParameters['id'] ?? '',
                            ymd: state.uri.queryParameters['ymd'] ?? '',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              AppTab.tasks => StatefulShellBranch(
                  routes: [
                    GoRoute(
                      path: '/tasks',
                      builder: (context, state) => const AllTasksScreen(),
                      routes: [
                        GoRoute(
                          path: 'cleanup',
                          builder: (context, state) =>
                              const ZombieTaskReviewScreen(),
                        ),
                      ],
                    ),
                  ],
                ),
              AppTab.focus => StatefulShellBranch(
                  routes: [
                    GoRoute(
                      path: '/focus',
                      builder: (context, state) => const FocusEntryScreen(),
                      routes: [
                        GoRoute(
                          path: 'policies',
                          builder: (context, state) =>
                              const FocusPoliciesScreen(),
                          routes: [
                            GoRoute(
                              path: 'edit/:id',
                              builder: (context, state) =>
                                  FocusPolicyEditorScreen(
                                policyId: state.pathParameters['id'] ?? '',
                                closeOnSave:
                                    (state.uri.queryParameters['closeOnSave'] ??
                                            '') ==
                                        '1',
                              ),
                            ),
                          ],
                        ),
                        // Direct path from the dashboard to a new policy. Back
                        // returns to the dashboard, not to the policy list.
                        GoRoute(
                          path: 'policy/:id',
                          builder: (context, state) => FocusPolicyEditorScreen(
                            policyId: state.pathParameters['id'] ?? '',
                            closeOnSave: true,
                            returnTo: '/focus',
                          ),
                        ),
                        GoRoute(
                          path: 'history',
                          builder: (context, state) =>
                              const FocusHistoryScreen(),
                        ),
                      ],
                    ),
                  ],
                ),
              AppTab.crew => StatefulShellBranch(
                  routes: [
                    GoRoute(
                      path: '/crew',
                      builder: (context, state) => const CrewScreen(),
                    ),
                  ],
                ),
              AppTab.settings => StatefulShellBranch(
                  routes: [
                    GoRoute(
                      path: '/settings',
                      builder: (context, state) => const SettingsScreen(),
                      routes: [
                        GoRoute(
                          path: 'rollups',
                          builder: (context, state) => const RollupsScreen(),
                        ),
                        GoRoute(
                          path: 'trackers',
                          builder: (context, state) => const TrackersScreen(),
                          routes: [
                            GoRoute(
                              path: 'new',
                              builder: (context, state) =>
                                  const TrackerEditorScreen(trackerId: null),
                            ),
                            GoRoute(
                              path: 'edit/:id',
                              builder: (context, state) => TrackerEditorScreen(
                                trackerId: state.pathParameters['id'],
                              ),
                            ),
                          ],
                        ),
                        GoRoute(
                          path: 'feedback',
                          builder: (context, state) => FeedbackScreen(
                            entryPoint: state.uri.queryParameters['entryPoint'],
                          ),
                        ),
                        GoRoute(
                          path: 'admin',
                          // Only admins open this screen. The server check is the
                          // real control; this keeps other users off the screen.
                          redirect: (context, state) async {
                            try {
                              final isAdmin =
                                  await ref.read(isAdminProvider.future);
                              return isAdmin == true ? null : '/settings';
                            } catch (_) {
                              return '/settings';
                            }
                          },
                          builder: (context, state) =>
                              const AdminDashboardScreen(),
                        ),
                        GoRoute(
                          path: 'notes',
                          builder: (context, state) => const NotesScreen(),
                          routes: [
                            // A draft note. The editor saves it at the first edit.
                            GoRoute(
                              path: 'new',
                              builder: (context, state) => NoteEditorScreen(
                                noteId: '',
                                initialType: NoteType.fromDb(
                                  state.uri.queryParameters['type'] ?? 'note',
                                ),
                              ),
                            ),
                            GoRoute(
                              path: ':id',
                              builder: (context, state) => NoteEditorScreen(
                                noteId: state.pathParameters['id'] ?? '',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
            },
        ],
      ),
    ],
  );
});

class _RouterRefreshNotifier extends ChangeNotifier {
  void refresh() => notifyListeners();
}

/// Shown for a link to a page that does not exist.
class _NotFoundScreen extends StatelessWidget {
  const _NotFoundScreen();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'This page doesn’t exist',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'The link may be old. Your tasks are safe.',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              FilledButton(
                onPressed: () => GoRouter.of(context).go('/today'),
                child: const Text('Go to today'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
