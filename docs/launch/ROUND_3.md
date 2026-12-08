# Launch readiness: round 3

Date: 2026-12-08. Branch: `feature/launch-ready`.

## Discovery summary

Four read-only audits covered data integrity, the prototype features, the iOS release configuration, and the design system and copy.

### Data integrity

- Sign-out only calls `auth.signOut()`. Habits, reflections, focus history, the Linear key, the clown photo files and many providers stay on the device. A second user on the same phone sees the data of the first user.
- A past day can change before the server settles it at 03:00. The rollover, a delete or a type change of an open Must-Win from yesterday can turn an L into a W.
- The rollover sends one update for each task. If one update fails, some tasks move and some stay.

### Prototype features

- The Tasks tab shows a spinner forever when the user has no tasks. This also occurs for real users.
- Trackers can be created in Settings, but the Today section that logs them is hidden.
- The reflection on Today is kept only on the device. The `daily_reflections` table exists but is not used.
- Progress (rollups) uses an old weighted percent with a 30% habits weight. This does not agree with the W or L of a day.
- The morning wizard is dead code. The Notes subtitle promises a scratchpad that does not exist.

### iOS release configuration

- The ShieldConfig extension is not embedded, so the custom shield does not ship.
- The two shield extensions have no app group, but the code reads the shared group.
- The extensions target iOS 26.2 and have version 1.0 (1). They must match the app.
- `aps-environment` is `development` for all configurations.
- The local network keys show in Release builds.
- `ITSAppUsesNonExemptEncryption` is missing. The privacy manifest does not declare photos or contacts.
- The app also builds for iPad, so App Review needs iPad screenshots.

### Design and copy

- 3 gradients, 1 glow, 46 radius values off the scale, 35 hard-coded colors, 1 emoji, and many exclamation marks.
- "Zombie tasks", raw status text on Focus, and Supabase names in error text.
- The Voice button covers part of quick add. The Focus card shows "Add a Must-Win" when a Must-Win exists.

## Decisions

### Data integrity

- Sign-out removes all user data from the device. Device settings (theme, reminder time) stay. All user-data providers reset.
- The server keeps a ledger of past Must-Wins. If a Must-Win of an unsettled past day moves, changes type, or is deleted, the ledger keeps its old state. `settle_day_results` counts the ledger. The rollover stays possible at any time, and the L stays an L.
- The rollover moves all tasks in one request.

### Features

- **Progress** uses the day results: current streak, best streak, wins and losses this month and this year, and a year grid of W and L days. The weighted percent is removed.
- **Reflections** sync to `daily_reflections`. The device copy is a cache.
- **Trackers** come back on Today, so a user can log them. Habits stay hidden: Trackers do the same job and sync.
- The morning wizard and the scratchpad are deleted.
- The Tasks tab shows an empty state.
- "Zombie tasks" becomes "Old tasks to review".

### iOS

- Embed ShieldConfig. Give both extensions the app group. The extensions target iOS 16.0 and take the version and build of the app.
- Release and Profile use `aps-environment` `production`.
- A build step removes the local network keys from Release builds.
- Add `ITSAppUsesNonExemptEncryption` = false. Declare photos and contacts in the privacy manifest.
- iPhone only, portrait only, for launch.
- Add a Notification Service Extension. A quit alert with a clown photo shows the photo in the push.

## Work done

### Data integrity

- `SignOutService` signs out and ends an active focus session, so the shields come off. It removes all user data from the device and resets all user-data providers. The theme, the reminder and the layout settings stay.
- `UserChangeGuard` does the same clean-up when a different user signs in without a sign-out.
- Old reflection keys without a user id are deleted. They are not moved into the next account.
- The server ledger (`20261208000003_day_task_ledger.sql`) keeps the Must-Wins of an unsettled past day when they move, change type or are deleted. `settle_day_results` counts them. `delete_my_account` skips the ledger, so a large account does not time out.
- The score card and Progress count yesterday like the server, so a rollover does not show a false W.
- The rollover moves all tasks in one request.
- Reflections sync to `daily_reflections`. The field does not overwrite a newer note from another device.

### Features

- Progress shows the current streak, the best streak, the W–L record for this month and this year, and a year grid.
- Trackers show on Today. A tap adds one, and a minus removes one.
- Tasks shows an empty state and an error state with Retry.
- "Zombie tasks" is now "Old tasks to review". Delete works in demo mode.
- Notes works in demo mode. The scratchpad and the morning wizard are deleted.

### Design and copy

- No gradients or glows. All radii are 8, 12 or a full pill, except the small cells of the year grid. Theme colors replace hard-coded colors. All spacing is on the 4/8/12/16/24 scale.
- Today uses three text sizes. The Voice button no longer covers the content at the end of the list.
- The Focus card shows "Add a Must-Win" only when there is no Must-Win.
- No exclamation marks. No raw status or error text on Focus. The Must-Win and Nice-to-Do terms are the same everywhere.

### iOS and push

- ShieldConfig is embedded. Its extension point was wrong (`com.apple.ManagedSettings.ShieldConfigurationExtension`), so the install failed. It is now `com.apple.ManagedSettingsUI.shield-configuration-service`.
- The extensions have the app group, target iOS 16.0, and take the app version.
- Release and Profile use `aps-environment` `production`. Release builds do not have the local network keys.
- `ITSAppUsesNonExemptEncryption` is false. The privacy manifest declares photos and contacts. The app is iPhone only and portrait only.
- The new `WinTheYearNotificationService` extension shows the clown photo in the push. `social_push` sends `mutable-content`, a title, a thread id and a signed `image_url`.

## Validation

- `flutter analyze`: no errors and no warnings.
- `flutter test`: 316 tests pass (257 after round 2).
- pgTAP on the local database, in transactions that roll back: `day_task_ledger` 33/33, `day_results` 53/53, `crew_sessions` 83/83, `delete_my_account` 15/15, `social_fixes` 12/12, `social_graph` 78/78.
- Deno: `social_push` 36 tests pass.
- `flutter build ios --release --no-codesign` succeeds. The release app has three extensions and no local network keys.
- Simulator (iPhone 16, demo mode): Today with Trackers, the Tasks empty state, and Progress (`screens/r3-*.png`).
- A review of the full change found five bugs. All five are fixed and have tests.

## Needs a real iPhone

1. The custom shield shows when a blocked app opens.
2. A quit alert with a clown photo shows the photo in the push.
3. A sign-out during a focus session removes the shields.
4. The checks of round 2 for the clown mask.

## Owner decisions

1. Register the App ID `com.wintheyear.winFlutter.dev.NotificationService` and make its profile.
2. Turn on the App Group `group.com-wintheyear-winFlutter-dev` for the two shield App IDs, and make their profiles again.
3. Get the Family Controls distribution entitlement for the app and the shield extensions.
4. Deploy migrations `20261208000001` to `20261208000003` and the `social_push` function to the hosted project. Set `APNS_USE_SANDBOX` to false for TestFlight and App Store builds.
5. The final bundle id, the privacy and terms URLs, the invite domain, a demo account for App Review, and the Site URL (from round 1).
