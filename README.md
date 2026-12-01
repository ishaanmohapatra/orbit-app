# Orbit: your whole Schoology account in one app (iPhone + Mac)

Sign in to **pway.schoology.com** once. From then on Orbit reads the whole account and sorts it into lists: assignments, tests and quizzes, discussions, events, materials, course updates, messages, notifications and grades. It works out what's **missing** and keeps reminding you until it's done. It can also pull missing work from the **Genesis** parent portal.

## What it reads

Every sync, Orbit opens these Schoology pages in a hidden browser, signed in as you:

| Page | What Orbit gets |
|---|---|
| Home | Upcoming work, the **Overdue** panel, recent posts |
| Upcoming | Every dated assignment, test and event |
| Recent activity | Course updates and announcements |
| Notifications, Messages | Notifications and messages |
| Grades | Scores, and anything marked **Missing** |
| Courses › each course › Updates and Materials | Each class's posts, assignments, tests, discussions, links and files |

Orbit decides what each item is from its Schoology link (`/assignment/…`, `/assessment/…`, `/discussion/…`, `/event/…`, etc.). It reads the due date from the item's row ("Due Thursday, December 4 at 11:59 pm", "Tomorrow at 3:00 pm"). An item counts as missing when Schoology puts it under Overdue or labels it Missing, or when Genesis marks it missing. Once Schoology stops listing it as missing, Orbit clears it.

## The lists

- **Missing**: a red banner at the top whenever anything is missing, plus its own tab.
- **Due**: open work grouped by day, with overdue items first.
- **Updates**: posts, messages and notifications, newest first, with unread dots.
- **Classes**: every course with counts for open, missing, graded and updates; tap to expand.
- **Everything**: all items grouped by type.
- **Search** across titles, classes, teachers and post text. Filter chips for each class.
- Above the lists: the **radar** (classes as sectors; each item moves inward as its deadline gets closer), a live second-by-second countdown to the next deadline, and counts.

## How it reminds you

1. **Missing-work nag**: while anything is missing, an alert every 2 hours from 7 am to 10 pm (you can choose 1–4 hours, or off). There's also an 8 pm check every night that repeats even if you don't open the app.
2. **Every deadline**: alerts 1 day, 3 hours, 1 hour and 15 minutes before.
3. **Anything new**: a new assignment or test, a teacher's post or message, or something newly marked missing alerts you as soon as Orbit sees it.
4. **7 am digest** of the day's work.
5. **Live Activity**: a countdown on the Lock Screen and in the Dynamic Island when a deadline is under 12 hours away.
6. **App badge** = missing + due in 24 h. **Widgets** for the Home Screen, Lock Screen and Mac desktop. A **Mac menu-bar** countdown.
7. **Siri**: "What's due next in Orbit?", "Orbit briefing" (read aloud), "Mark my next Orbit assignment done".

Every alert has **Mark done** and **Snooze 1 hour** buttons.

**When it re-reads Schoology:** every time you open the app, when you pull to refresh, every 20 minutes on the Mac while it's running, and in the background on iPhone. iOS decides when background refresh actually happens, usually a few times a day.

## Install

### iPhone (sideload)
On a Mac with Xcode 15.3 or later:
```bash
cd OrbitApp
./build-ipa.sh            # builds build/Orbit.ipa (unsigned)
```
Drag `build/Orbit.ipa` into **Sideloadly** (or AltStore / SideStore) and sign in with your Apple ID. On the iPhone: Settings › General › VPN & Device Management › trust your Apple ID. Then open Orbit and sign in to Schoology.

Or plug in the iPhone and run `./setup.sh`, pick your free **Personal Team** under Signing & Capabilities, and press Run.

> With a **free** Apple ID, sideloaded apps expire after **7 days**. Re-sign in Sideloadly (AltStore can refresh them automatically). With a paid developer account they last a year.

### Mac
Run `./setup.sh`, choose **My Mac** and press Run. Orbit lives in the menu bar and keeps reading Schoology while the Mac is on.

Each device reads Schoology on its own, so there's no iCloud requirement. Check-marks are kept on each device.

## Notes
- Orbit never sees or stores your password. You type it into Schoology's or Genesis's own sign-in page, and Orbit keeps only the session cookie, the way Safari does. **Connections › Sign out** clears it.
- If something on your account doesn't show up, use **Connections › Copy last read report** to copy what Orbit saw on each page. The reader can then be adjusted to fit.
- Layout: `App/Sync` (crawler, classifier, Genesis, calendar feed), `App/Reminders`, `App/Views`, `App/Intents`, `Shared` (model, radar, widget data), `Widgets`.
