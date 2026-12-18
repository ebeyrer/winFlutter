# Win the Year: store listing

Draft for App Store Connect and Google Play. Nothing here is entered in either console.
Limits appear in brackets. See [App Privacy and age rating](../docs/app-review/PRIVACY_LABEL.md) for the questionnaire.

The images are in `store/screenshots/`. To make them again after a UI change, run `APP_STORE_ONLY=1 store/build.sh` for Apple or `store/build.sh` for both stores.

## Name and subtitle

| Field | Text | Count |
|---|---|---|
| App Store name [30] | Win the Year | 12 |
| App Store subtitle [30] | Pick 3 Must-Wins. Win the day. | 30 |
| Google Play title [30] | Win the Year: Daily Must-Wins | 29 |

Other subtitle, if you prefer the social angle: `Win today. Friends keep score.` (30).

## Promotional text [170] (App Store, can change without a new build)

> Pick up to 3 Must-Wins. Get them done, close the day and share your W. See who’s ahead in your Crew and use Screen Time to block distractions during Focus.

155 characters.

## Google Play short description [80]

> Pick up to 3 Must-Wins a day, block distracting apps and let friends keep score.

80 characters.

## Keywords [100] (App Store only)

```
planner,todo,focus,screen time,app blocker,accountability,streak,calendar,goals,timer,habits,friends
```

100 characters.

## Description [4000]

1,214 characters.

```
Win the Year is a daily planner with a scoreboard.

Pick one to three Must-Wins. Finish them all and the day is a W. Leave one open and it’s an L. Nice-to-Dos are a bonus. They never cost you the day.

TODAY
What would make today a win? Put those few things at the top of your list. Check them off as you go.

FOCUS
Give one Must-Win your full attention. Start a session and block the apps you pick with Screen Time on iPhone and iPad. Bring your Crew along for accountability. Quit early and your Crew gets a heads-up. The optional clown-filter photo goes only to that Crew.

CLOSE THE DAY
See your W or L. Decide what to carry over, pick tomorrow’s Must-Wins and jot down a reflection while the day is fresh.

PROGRESS
Stack Ws to build a streak. Check the calendar for the days you won and the ones you missed. See how your year is going at a glance.

CREW
Add friends by username or invite link. See who’s focusing and who’s ahead on weekly wins.

SHARE YOUR W
Send your streak and your last seven days as a card. Task titles stay private unless you choose to include them.

No ads. No third-party tracking. You need an account and an internet connection to save tasks. You can delete your account in Settings.
```

## What's New

```
Today puts your Must-Wins first. Close the day with a W or L and pick tomorrow’s list. See your year and calendar in Progress, compare weekly wins with your Crew and share your W. Focus uses Screen Time to keep distractions out of the way.
```

## App Store screenshots

1. Today with two of three Must-Wins done
2. Close the day with a W
3. Focus session
4. Share your W
5. Crew weekly wins
6. Progress and the year verdict

The captions live in `store/template/slides.html`. All demo names and tasks are made up.
