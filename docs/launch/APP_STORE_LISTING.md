# App Store listing: draft 1

Date: 2026-12-09. Status: draft. Nothing is entered in App Store Connect yet.

The character counts are measured. The App Store Connect limit is in brackets.

## 1. App information

| Field | Value |
|---|---|
| Name [30] | Win the Year |
| Subtitle [30] | Win today. Friends keep score. |
| Bundle id | `com.wintheyear.app` (see open item 1) |
| Primary category | Productivity |
| Secondary category | Health & Fitness |
| Price | Free. No in-app purchases. |
| Devices | iPhone only, portrait only |
| Age rating | Fill in the questionnaire. Expect 13+, because friends share photos and reactions (user-generated content). |
| Copyright | 2026 Win the Year |

Alternative subtitles, if you want a different voice:

- `Pick 3. Do them. No excuses.`
- `A to-do list with consequences`
- `Daily Must-Wins and streaks`

## 2. Promotional text [170]

> Pick one to three Must-Wins. Finish them all and the day is a W. Leave one open and your friends find out. Block distracting apps while you focus.

You can change this text at any time without a new build.

## 3. Keywords [100]

```
to do,todo,adhd,focus,habit,planner,accountability,screen time,app blocker,goals,streak,productivity
```

Do not repeat words from the name or the subtitle. Apple indexes those words already.

## 4. Description [4000]

```
Win the Year is a to-do app with consequences.

Each morning, pick one to three Must-Wins. These are the tasks that make the day count. Finish all of them and the day is a W. Leave one open and the day is an L, and your friends get a push that says so.

That is the whole idea: a short list that you can finish, and people who see it when you don't.

HOW A DAY WORKS
• Pick your Must-Wins in the morning. Add Nice-to-Dos if you want. They never count against you.
• Start a focus session on the next step. The timer keeps the time in front of you.
• Check off each Must-Win. When the last one is done, the day is a W.
• The day closes in the night. Ws in a row make your streak. An L ends it.

FOCUS SESSIONS THAT HOLD
• Block the apps that you choose with Screen Time for the length of a session.
• Quit early, and the app takes a clown photo of you. Your crew gets it.

FRIENDS WHO KEEP SCORE
• Find friends from your contacts, or send an invite link.
• See the Ws and Ls of your friends. React when a friend loses a day or quits a session.
• Turn off loss alerts at any time in Settings.

BUILT FOR BRAINS THAT DRIFT
• One clear next step at the top of Today.
• Add tasks by voice, or type a plain sentence like "call mom tomorrow."
• Habits, trackers and a daily reflection in one place.
• See your progress by week, month and year.

YOUR DATA
Win the Year has no ads and no third-party tracking. You can delete your account and all of its data in Settings.
```

## 5. URLs

| Field | Value |
|---|---|
| Support URL (required) | Open item 2 |
| Marketing URL (optional) | Open item 2 |
| Privacy policy URL (required) | Open item 2. Use the same URL as `PRIVACY_POLICY_URL` in the app. |

## 6. Screenshots

Apple requires only the 6.9" iPhone set, because the app is iPhone only. Use 1320 × 2868 px (iPhone 16 Pro Max or 17 Pro Max simulator). Apple scales this set down for the smaller iPhones.

Use 6 screenshots. Put a short caption above each device frame. The first 3 show in the search results, so they must tell the full story.

| # | Screen | Caption | Data to show |
|---|---|---|---|
| 1 | Today, 3 Must-Wins, 1 done | Pick 3 Must-Wins. Win the day. | Real tasks: "Send the Q1 proposal", "Gym", "Call the landlord" |
| 2 | Day won, score card | Finish them all. That's a W. | A W with a 12-day streak |
| 3 | Lost-day alert from a friend | Lose a day? Your friends know. | "Sam lost the day: 1 of 3 Must-Wins done", with reactions |
| 4 | Focus session with blocked apps | Block the apps that pull you away. | 25 min left, 4 apps blocked |
| 5 | Clown photo alert | Quit early. Meet the clown. | A model or a team member, never a stock face |
| 6 | Progress (week view) | Stack Ws into a year. | A month with mostly Ws |

Optional: an app preview video of 15 to 30 seconds. It shows the loop: pick, focus, W.

The images in `docs/launch/screens/` are references only. Capture new ones with clean demo data, the status bar at 9:41, a full battery, and no debug banner.

## 7. App Privacy (nutrition labels)

This list matches `ios/Runner/PrivacyInfo.xcprivacy`. The app does no tracking. All the data below is linked to the user and is used for App Functionality only.

| Apple category | Data type | Why |
|---|---|---|
| Contact Info | Email address | The account |
| Contact Info | Name | The display name that friends see |
| Identifiers | User ID | The account |
| User Content | Photos or Videos | The clown photo that goes to the crew |
| User Content | Other User Content | Tasks, habits, reflections and notes. Also the text of assistant commands, which goes to OpenAI only after the user allows it. |
| Contacts | Contacts | Friend search. The server does not keep the emails, but the manifest declares them, so declare them here too. |
| Identifiers | Device ID | The push notification token in `user_devices`. |
| User Content | Customer Support | Bug reports, feedback and content reports (`user_feedback`), with the app version, platform and locale. |

"Other User Content" also covers the stake amount, charity and exit request reasons. The IP address is used only for the assistant's rate limit, is not used to find a location, and is deleted after 2 days. Linear gets data straight from the device, only with the user's own API key.

Not collected: location, health, financial data, browsing history, diagnostics, usage data. Speech recognition runs through Apple (it may use Apple's servers), not through our server. Face landmarks for the clown filter are found on the device with Apple Vision and never leave it.

## 8. App Review information

**Sign-in information:** a demo account (open item 3). Give it these things before you submit:

- 3 Must-Wins today, 1 done
- one accepted friend with recent Ws and one L
- a lost-day alert and a quit alert with a clown photo

**Notes for the reviewer** (paste this text):

```
Win the Year is a daily to-do app. A user picks 1 to 3 "Must-Wins" each day. If all are done, the day is a win. If not, the app tells the user's accepted friends.

Demo account: the account has tasks, one accepted friend, and example alerts. Sign in with the email and password above. Sign in with Apple is also available.

Screen Time (Family Controls): Focus > Start a session > Block apps. The app uses FamilyActivityPicker and ManagedSettings to block only the apps the user picks, only for the length of a session that the user starts. The app does not monitor or report device usage.

Clown photo: if a user ends a focus session early, the app asks for the front camera and takes a photo with a clown face filter. The photo goes only to the user's accepted friends (their "crew"). It is not saved to the camera roll and is not public. To see one, open the alert in the Friends tab.

Contacts: optional. The app sends email addresses from contacts to find friends who already use the app. The server does not store them.

Assistant: before the first command, the app asks for consent to send the command text to OpenAI. If the user taps "Not now", the app parses simple commands on the device only. Settings > Advanced > "Use AI for commands" changes the choice. The app shows each action before it runs.

Moderation: the flag button on an alert, and the profile of each friend, open Report and Block. A report can name an inappropriate photo. Only accepted friends can see the alerts and photos of a user.

Account deletion: Settings > Account > Delete account.
```

Contact information: the name, phone and email of the person who answers App Review. Enter these values in App Store Connect only.

## 9. Open items

These items block the submission. Only the owner can do them.

1. **Bundle id.** `project.pbxproj` uses `com.wintheyear.app`. The round 3 notes still name `com.wintheyear.winFlutter.dev` for the extensions and the app group. Make all of them agree before the first upload. You cannot change the bundle id after the upload.
2. **URLs.** The privacy policy is `web_invite/privacy/index.html` and the terms of use are `web_invite/terms/index.html`. Fill in their placeholders and host `web_invite/` (see `docs/REMOTE_FOCUS_PUSH_SETUP.md` section 6.11). Publish a support page too. Then set `PRIVACY_POLICY_URL` and `TERMS_URL` for the release build. In App Store Connect, set the license agreement to the custom terms URL instead of Apple's standard EULA, because the app has user content (guideline 1.2).
3. **Demo account.** Make it on the hosted Supabase project and seed it with the data in section 8.
4. **Family Controls distribution entitlement.** Apple must approve it for the app and the two shield extensions before review.

## 10. Review risks found in the code

Both risks are fixed on 2026-12-09. They are not committed yet.

1. **AI data consent (guideline 5.1.2(i)).** The assistant sends the text of a command to OpenAI (`gpt-4o-mini`) through `supabase/functions/assistant`. Draft 1 said Gemini. That was wrong: only the unused `generate-prd` function uses Gemini. Now a one-time notice names OpenAI and has Allow and Not now (`lib/assistant/assistant_ai_consent.dart`). With Not now, the app uses only the parser on the device. A switch in Settings > Advanced changes the choice. Sign-out clears the choice.
2. **Photo reports (guideline 1.2).** The report reasons now include "Inappropriate photo". The alert screen of a friend has a flag button that opens Report and Block.

If the hosted project has no `OPENAI_API_KEY`, the server uses only its parser. Then the app sends nothing to OpenAI, but the notice still shows. Set the key for the release, or remove the notice.
