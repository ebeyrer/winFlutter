# Launch readiness: round 2

Date: 2026-12-08. Branch: `feature/launch-ready`.

## Discovery summary

- The clown cam (`lib/ui/components/clown_cam_gate_sheet.dart`) paints a static overlay in the center of the frame. It does not find the face. It saves the photo only to the camera roll, and it needs Photo Library access. The crew never sees the photo.
- An early exit makes a `quit_alerts` row (`end_crew_session`). A trigger calls the `social_push` edge function, which sends a text push to the crew. Crew members react on the alert screen.
- The app has no day result. `computeScorePercent` gives a percent, but nothing records a W or an L. Nothing happens when a user loses a day. No streak exists.
- `tasks` has `user_id`, `date` (the local date), `type` ('must-win' or 'nice-to-do'), `completed` and `deleted_at`. The server can compute a day result from this table.
- `profiles` has no time zone. The server cannot know when the local day of a user ends.

## Decisions

### Day result

- A day is a **W** if the user had one or more Must-Wins on that date and finished all of them. A day is an **L** if the user had one or more Must-Wins and did not finish all of them.
- A day with no Must-Wins has no result. It sends no alert. It ends the streak, so that a user cannot skip planning to keep a streak.
- The streak is the number of W days in a row. Today counts only after it is a W. An open today does not break the streak.
- The server settles yesterday for each user when the local time is 03:00 or later. The 3 hours give late syncs time to arrive. The job runs each hour. It does not settle older days.

### Lost-day alert (the punishment)

- When the server settles an L, it makes an alert of kind `lost_day`. All accepted friends get a push: "Sam lost the day: 1 of 3 Must-Wins done." Friends react with the same reaction set as for a quit.
- The setting "Tell friends when I lose a day" is on by default. A user can turn it off in Settings > Friends. When it is off, friends also cannot see the day results of that user.

### Clown photo to the crew

- The photo goes to the crew. The app does not save it to the camera roll, so the app no longer asks for Photo Library access.
- The app uploads the photo to the private bucket `clown-photos` at `<owner_id>/<session_id>.png` before it ends the session. `end_crew_session` attaches the photo to the alert if the file exists. If the upload is late, `attach_alert_photo` attaches it after.
- The alert screen shows the photo. The push says "See the clown photo." An image inside the push needs a Notification Service Extension. That is in round 3.

### Face-tracked clown filter

- Apple Vision (`VNDetectFaceLandmarksRequest`) finds the face through a method channel. ML Kit is not used: it breaks arm64 simulator builds and adds large pods.
- The live preview tracks the face at about 8 frames each second. The final photo uses the landmarks of the still photo, so the mask is exact.
- The mask follows the face: a red nose on the nose tip, diamonds on the eyes, a wide red mouth on the lips, cheek dots, and hair tufts at the sides of the head. It turns with the head. Its size follows the distance between the eyes.
- A solid band at the bottom of the photo says "QUIT 12 MIN EARLY" and the date.
- If no face is found, the mask uses the old position in the center of the frame.

### Score card, streak and celebration

- Today shows a score card: the W or L state of today, the streak, and the last 7 days.
- When the user finishes the last Must-Win, the app shows a short celebration with a haptic.
- The friends list shows the streak of each friend who shares results.

## Work done

### Server (`supabase/migrations/20261208000002_day_results.sql`)

- `day_settings` keeps the time zone and the share setting of each user. It does not use `profiles`, because a user can skip the username step.
- `day_results` keeps one W or L for each user and date. Friends read the rows only if the user shares them and no block exists.
- `settle_day_results` runs at 5 minutes past each hour (pg_cron). It settles yesterday for each user whose local time is 03:00 or later.
- A settled L makes a `lost_day` alert. The push goes to all accepted friends with no block: "Sam lost the day: 1 of 3 Must-Wins done."
- Friends can react to a lost-day alert.
- The private bucket `clown-photos` keeps the clown photos. Only the owner and the readers of the alert can see a photo.
- `end_crew_session` attaches the photo if it exists. `attach_alert_photo` attaches a late photo.
- `delete_my_account` also deletes the day settings, the day results and the photo rows. The app deletes the photo files through the Storage API first.

### Clown filter

- `FaceLandmarksPlugin.swift` runs Apple Vision on the live frames (about 8 each second) and on the still photo.
- `ClownMaskPainter` draws the nose, eye diamonds, mouth, cheeks and hair on the face. The mask turns with the head. If no face is found, the mask stays in the center.
- The photo has a band: "QUIT 12 MIN EARLY · Dec 8".
- The photo goes to the crew, not to the camera roll. The `gal` package and the Photo Library permission are removed.

### App

- The Today screen title is "Day 342 of 365".
- The score card on Today shows the W state, the streak and the last 7 days.
- A celebration shows once each day when the last Must-Win is done. It has a haptic and a Share button.
- The friends list shows the streak of each friend and puts the longest streak first.
- Settings > Friends has the switch "Tell friends when I lose a day". It is on by default.
- The alert screen shows the lost-day text and the clown photo.
- The app sends the time zone at sign-in and on each resume.
- The crew session service uploads the photo before the end. A failed upload goes into a queue, and the next resume sends it.
- Onboarding step 4 explains the lost-day alert.

## Validation

- `flutter analyze`: no errors and no warnings. The 140 infos were there before.
- `flutter test`: 257 tests pass (204 after round 1).
- pgTAP on the local database, in transactions that roll back: `day_results_test.sql` 53/53, `crew_sessions_test.sql` 83/83, `delete_my_account_test.sql` 15/15, `social_fixes_test.sql` 12/12, `social_graph_test.sql` 78/78.
- Deno: `social_push` 28 tests pass.
- Swift math check (`swiftc`): 23 checks pass.
- Simulator (iPhone 16, demo mode): the score card, the live update after a new Must-Win, the celebration, and no second celebration after a restart (`screens/r2-*.png`).

## Needs a real iPhone

The simulator has no camera. Check these on a device:

1. The mask follows the face in the live preview, and it does not move in the opposite direction.
2. The mask turns the correct way when you tilt your head.
3. The mask is in the correct position on the final photo.
4. The preview stays smooth.

## Moved to round 3

- An image in the push (a Notification Service Extension).
- Most screens still have no server data in demo mode (for example, Tasks shows a spinner).
- The Voice button covers part of the quick add card.
