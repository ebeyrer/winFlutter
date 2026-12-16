# Win the Year: store listing

Draft for App Store Connect and Google Play. Nothing here is entered in either console.
Character counts are measured; the limit is in brackets. This file replaces the copy parts of
`docs/launch/APP_STORE_LISTING.md` (that file still holds the privacy, review and open items).

The images are in `store/screenshots/`. To make them again after a UI change, run `store/build.sh`.

## Name and subtitle

| Field | Text | Count |
|---|---|---|
| App Store name [30] | Win the Year | 12 |
| App Store subtitle [30] | Pick 3 Must-Wins. Win the day. | 30 |
| Google Play title [30] | Win the Year: Daily Must-Wins | 29 |

Other subtitle, if you prefer the social angle: `Win today. Friends keep score.` (30).

## Promotional text [170] (App Store, can change without a new build)

> Pick 1 to 3 Must-Wins each day. Finish them all and the day is a W. Block the apps that pull you away while you focus, and let your crew keep score.

148 characters.

## Google Play short description [80]

> Pick up to 3 Must-Wins a day, block distracting apps and let friends keep score.

80 characters.

## Keywords [100] (App Store only)

```
todo,to do,adhd,focus,habit,planner,accountability,app blocker,goals,streak,timer,routine,friends
```

97 characters. No word repeats the name or the subtitle (Apple indexes those already).

## Description [4000]

Same text for both stores. 1,814 characters.

```
Win the Year is a daily planner with a scoreboard.

Each day, pick one to three Must-Wins: the tasks that make the day count. Finish all of them and the day is a W. Leave one open and it is an L. Stack the Ws, and watch your year fill up.

A short list you can finish. A next step when you are stuck. Friends who see the score.

HOW A DAY WORKS
• Pick your Must-Wins. Add Nice-to-Dos if you like; they never count against you.
• Stuck? Turn on Next step. Choose one Must-Win and write a tiny first step, two minutes or less.
• Start a focus session on it: 15, 25, 45 or 60 minutes.
• Check off the last Must-Win and the day is a W.
• Ws in a row make your streak. An L starts a new one.

FOCUS SESSIONS THAT HOLD
• Block the apps you choose for the length of a session (Screen Time on iPhone and iPad).
• Make an early exit harder: finish a set number of tasks first, or ask your crew.
• Focus with a crew, and quitting early takes a clown-filter photo that only that crew sees. You can turn the photo check off.

A CREW THAT KEEPS SCORE
• Add friends by username, invite link or your contacts.
• See who is focusing right now, and keep a streak with each friend.
• Quit a crew session early and that crew gets a heads-up. Day alerts are off until you turn them on.

MADE FOR BRAINS THAT DRIFT
• One clear next step at the top of Today.
• Add tasks by voice, or type a plain sentence like "call mom tomorrow".
• Trackers, notes and a daily reflection in the same place.
• See your streak, your month and your year at a glance.

YOUR DATA
No ads and no third-party tracking. You need an account, and an internet connection to save tasks. You can delete your account and all of its data in Settings.

Win the Year is a planning and focus tool. It is not a medical device and does not diagnose or treat any condition.
```

## What's New

Version 1.0:

```
The first release. Pick your Must-Wins, win the day, and start your streak.
```

Template for later releases (short, plain, one line each):

```
• New: ...
• Better: ...
• Fixed: ...
```

## Screenshot captions (the same in every set)

| # | Screen | Header | Subhead |
|---|---|---|---|
| 1 | Today, 1 of 3 Must-Wins done, 10-day streak | Pick 3. Win the day. | Finish every Must-Win and the day is a W. |
| 2 | Next step with a starter step and session lengths | Stuck? Start smaller. | One Must-Win. One tiny first step. |
| 3 | Focus: start a session with a crew and an exit rule | Lock out distractions. | Block the apps you pick while you focus. |
| 4 | The day-won card | Finish them. Get the W. | Every won day grows your streak. |
| 5 | Crew: focusing now, alerts, streaks | Your crew keeps score. | See who is focusing right now. |
| 6 | Progress: streaks, month, year grid | Watch your year fill up. | Every day is a W or an L. Stack the Ws. |

All names and tasks in the images are made up (Alex, Sam, Maya, Jordan). The date in the app
("Day 350 of 365") is the day of the capture.

## Check before you submit (borderline items)

1. **"ADHD" in the keywords, and "Made for brains that drift".** Neither claims to treat or diagnose anything, and the description ends with a plain "not a medical device" line. Still, `docs/production-readiness.md` (section 4) asks for a lawyer before health-adjacent marketing (FTC Health Breach Notification Rule, Washington's My Health My Data Act). Drop `adhd` from the keywords if the lawyer says so; `deep work` or `checklist` fit in its place.
2. **The clown photo.** A real feature that App Review will see. The copy matches the app: on by default for crew sessions, crew-only, and it can be turned off. It is a face photo, so keep the wording playful but exact, and keep it out of the images (it is).
3. **Stakes (charity pledges).** Left out of the copy and the images on purpose. No money moves in the app, but "stake" and "owe" wording invites gambling and payment questions in review.
4. **Google Play.** The blocking on Android uses an Accessibility service, which needs the Play permissions declaration (`docs/production-readiness.md` 2.2). The Play images use the Android look, but Android is not release-ready yet. The phrase "Screen Time" appears only for iPhone and iPad.
5. **iPad.** The iPad images show the real iPad layout: the phone layout in a centred column. If you limit the app to iPhone, skip `store/screenshots/ipad-13/`.
6. **"Day 350 of 365" and the date** come from the capture day. Run `store/build.sh` again near launch if you want a different date in the images.
