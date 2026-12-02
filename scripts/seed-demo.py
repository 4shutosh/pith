#!/usr/bin/env python3
import os
import random
from datetime import date, timedelta
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PITH = ROOT / "target" / "release" / "pith"
DB = Path(sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/pith-demo/demo.db"))


def pith(*args):
    subprocess.run([str(PITH), "--db", str(DB), *args], check=True, stdout=subprocess.DEVNULL)


def journal(date, md):
    pith("journal", "--date", date, md.strip("\n"))


def page(title, md):
    pith("insert", title, md.strip("\n"))


HISTORY_POOL = [
    "- Standup\n  - [[Sam Okafor]] {verb} the {area}\n  - I'm on {area2} today #fieldnotes",
    "- DONE {task} #fieldnotes",
    "- DONE {task} #fieldnotes",
    "- Ran {km}k, {feel} #health",
    "- Gym: {lift} 3x5 at {kg}kg #health",
    "- Read a chapter of [[Designing Data-Intensive Applications]] #reading\n  - {ddia}",
    "- Idea: {idea} #idea",
    "- 1:1 with [[Maya Chen]]\n  - {oneone}\n  - Agreed to revisit next week",
    "- Notes on [[Sync engine]]\n  - {sync}",
    "- DONE {chore}",
    "- Coffee with [[Priya Nair]], talked about {topic}",
    "- {mood}",
]

FILL = {
    "verb": ["finished", "is halfway through", "picked up", "reviewed", "unblocked"],
    "area": ["auth refactor", "export pipeline", "API rate limits", "push notifications", "map tile cache"],
    "area2": ["the offline queue", "map pins", "onboarding", "the settings screen", "crash triage"],
    "task": [
        "fix the keyboard covering the save button",
        "add retry with backoff to uploads",
        "write the release notes for 0.{n}",
        "profile cold start on the old test phone",
        "remove the unused analytics SDK",
        "migrate settings to the new schema",
        "triage the crash reports from the weekend",
        "review the map pin clustering PR",
    ],
    "km": ["5", "6", "8", "10", "12"],
    "feel": ["easy pace", "legs heavy", "felt great", "windy, slow", "negative splits"],
    "lift": ["Squat", "Deadlift", "Bench"],
    "kg": ["80", "90", "100", "110", "115"],
    "ddia": [
        "Logs are the simplest useful data structure",
        "Read repair vs anti-entropy, both matter offline",
        "Exactly-once is really effectively-once",
        "Most bugs are in the boundaries between systems",
    ],
    "idea": [
        "let users pin a note to the lock screen",
        "a weekly digest of notes with no location",
        "batch uploads when the phone is charging",
        "show the last sync time on long press",
        "keyboard shortcuts for the tablet build",
    ],
    "oneone": [
        "She wants fewer features and more polish before the field test",
        "Talked about hiring a designer in Q1",
        "Feedback: write decisions down earlier",
        "Roadmap for the next six weeks",
    ],
    "sync": [
        "Vector clocks are too heavy for this, look at HLCs",
        "What happens to a note deleted while being edited?",
        "Batch remote changes in one transaction",
        "Log every conflict in debug builds",
    ],
    "chore": ["renew passport", "pay rent", "call home", "clean up the photo library", "back up the laptop"],
    "topic": ["remote teams", "on-call", "Android vs iOS hiring", "her move to Lisbon", "side projects"],
    "mood": [
        "Slow morning. Got going after lunch",
        "Good focus day, no meetings",
        "Too many context switches today",
        "Wrote for an hour before opening Slack. Do this more",
    ],
}


def history_journals(start, end, rng):
    day = start
    while day < end:
        if rng.random() > 0.15:
            picks = rng.sample(HISTORY_POOL, rng.randint(3, 6))
            lines = []
            for template in picks:
                values = {key: rng.choice(options) for key, options in FILL.items()}
                values["n"] = str(rng.randint(3, 9))
                lines.append(template.format(**values))
            journal(day.isoformat(), "\n".join(lines))
        day += timedelta(days=1)


JOURNALS = {
    "2026-11-17": """
- Kicked off planning for the [[Field Notes]] app with [[Maya Chen]] #fieldnotes
  - Scope for v1: capture, offline map pins, export to CSV
  - She wants photo attachments in v1. I think it pushes us past January
- Read [[Local-first software]] again. The "seven ideals" still hold up #reading
- TODO book flights for [[Lisbon offsite]] #travel
""",
    "2026-11-18": """
- Standup
  - [[Sam Okafor]] is blocked on the auth refactor until the API keys rotate
  - I own the [[Sync engine]] spike this week #fieldnotes
- Idea: offline queue should store intents, not HTTP requests #idea
  - Replaying intents survives schema changes. Replaying requests does not
- Ran 6k easy, legs felt heavy #health
""",
    "2026-11-19": """
- [[Sync engine]] spike day 1 #fieldnotes
  - Tried last-write-wins per field. Simple, but deletes lose to edits
  - Next: tombstones with a hybrid logical clock
- DONE review [[Sam Okafor]]'s PR for token refresh #fieldnotes
- Lunch with [[Priya Nair]], she's hiring a mobile lead at [[Northwind]]
  - Asked her what their on-call looks like for the iOS app
""",
    "2026-11-20": """
- Rough day, mostly meetings
- [[Weekly review]] moved to Friday mornings from now on
- DONE send [[Maya Chen]] the v1 scope doc #fieldnotes
- TODO read [[Designing Data-Intensive Applications]] chapter 5 #reading
""",
    "2026-11-21": """
- [[Weekly review]]
  - Shipped: sync spike notes, PR reviews
  - Slipped: map pins, waiting on the tiles licence
  - Next week: decide on the conflict model with [[Maya Chen]]
- Long run, 14k at easy pace #health
""",
    "2026-11-23": """
- Sunday reset
  - Cleaned up [[Reading list]]
  - Wrote down why I keep putting off the blog. It's the editing, not the writing
- DONE draft the post on [[Offline-first queues]] #writing
""",
    "2026-11-24": """
- Decided with [[Maya Chen]]: CRDT for notes, last-write-wins for settings #fieldnotes #decision
  - Text merges matter, toggles don't
  - Revisit if settings ever sync across teams
- DOING [[Sync engine]]: implement the hybrid logical clock #fieldnotes
- Call with [[Priya Nair]] about the [[Northwind]] role
  - Fully remote, team in Lisbon and Toronto
  - Next step: system design round on the 3rd
""",
    "2026-11-25": """
- Pairing with [[Sam Okafor]] on the auth refactor #fieldnotes
  - Found the bug. The refresh token was cached per process, not per account
- TODO write tests for clock skew > 5 minutes #fieldnotes
- Quote from [[Local-first software]]:
  - > The cloud should be a backup, not the source of truth
""",
    "2026-11-26": """
- Map tiles licence finally approved #fieldnotes
- DONE book flights for [[Lisbon offsite]] #travel
- Idea: show a sync status dot per note instead of a global banner #idea #fieldnotes
- Deadlift 3x5 at 120kg, felt solid #health
""",
    "2026-11-27": """
- [[Weekly review]]
  - Shipped: HLC, auth fix with Sam
  - Slipped: CSV export
  - Next week: field test with three users
- TODO prep for [[Northwind]] system design round #career
  - Practise designing an offline-first sync service
  - Re-read my notes in [[Sync engine]]
""",
    "2026-11-28": """
- Field test plan for [[Field Notes]] #fieldnotes
  - Three users, one week each
  - Watch for: lost edits, battery, time to first pin
- TODO recruit the third field tester #fieldnotes
- Finished [[Designing Data-Intensive Applications]] chapter 5 #reading
""",
    "2026-11-30": """
- Quiet Sunday. Long walk, no laptop
- Thinking about whether [[Field Notes]] needs accounts at all for v1 #idea
  - Local-only with export might be enough for the first testers
""",
    "2026-12-01": """
- Standup
  - [[Sam Okafor]] shipped CSV export
  - [[Maya Chen]] wants a demo for the investor update on Friday
- DOING mock interview for [[Northwind]] with a friend #career
- TODO fix the sync dot flicker on slow networks #fieldnotes
- Ran 8k with strides #health
""",
    "2026-12-02": """
- Plan for today
  - Finish the [[Field Notes]] demo build for [[Maya Chen]] #fieldnotes
  - #career Northwind design round is tomorrow, review notes tonight
""",
}

PAGES = {
    "Field Notes": """
- Offline-first field notes app for survey teams #project
  owner:: [[Maya Chen]]
  status:: building
- v1 scope
  - Capture notes with location
  - Offline map pins
  - Export to CSV
- Open questions
  - Photo attachments in v1 or v1.1?
  - Do we need accounts before the field test?
- TODO write onboarding copy #fieldnotes
- TODO set up crash reporting #fieldnotes
- DONE pick a map tile provider #fieldnotes
""",
    "Sync engine": """
- Design notes for the [[Field Notes]] sync layer
- Conflict model
  - Notes: CRDT text, merges concurrent edits
  - Settings: last-write-wins per field
  - Deletes: tombstones, kept for 30 days
- Clocks
  - Hybrid logical clock, so ordering survives skewed device clocks
  - Wall time + counter + device id
- Failure cases to test
  - Two devices edit the same note offline for a week
  - A device comes back with a clock set to 2019
  - Delete on one device, edit on the other
""",
    "Maya Chen": """
- Product lead on [[Field Notes]]
- Prefers written proposals over calls
- Ask her about the field test budget
""",
    "Sam Okafor": """
- Backend engineer on [[Field Notes]]
- Owns auth and the export pipeline
- Great at reviews, very thorough on edge cases
""",
    "Priya Nair": """
- Engineering manager at [[Northwind]]
- Met at a mobile meetup in 2024
- Hiring a mobile lead, remote
""",
    "Northwind": """
- Logistics software, fully remote #company
  stage:: interviewing
- Teams in Lisbon and Toronto
- Interview loop
  - DONE intro call with [[Priya Nair]] #career
  - TODO system design round on Dec 3rd #career
  - TODO meet the team
- Questions to ask
  - How do they handle offline drivers?
  - What does on-call look like for mobile?
""",
    "Reading list": """
- [[Local-first software]] #reading
- [[Designing Data-Intensive Applications]] #reading
- TODO The Pragmatic Programmer, 20th anniversary edition #reading
- TODO Shape Up by Ryan Singer #reading
- DONE A Philosophy of Software Design #reading
""",
    "Local-first software": """
- Essay by Ink & Switch, 2019
- Seven ideals
  - Fast, multi-device, offline
  - Collaboration, longevity
  - Privacy, user control
- Applies directly to [[Sync engine]]
""",
    "Designing Data-Intensive Applications": """
- Martin Kleppmann
- Chapter 5: replication
  - Leader-based, multi-leader, leaderless
  - Multi-leader is basically what offline mobile clients are
- Chapter 9 next, consistency and consensus
""",
    "Offline-first queues": """
- Draft blog post #writing
- Hook: your offline queue should store what the user meant, not the request you would have sent
- Outline
  - Why request replay breaks after a schema change
  - Storing intents
  - Idempotency keys
  - Testing with a fake flaky network
- TODO add a diagram #writing
- TODO send to [[Sam Okafor]] for review #writing
""",
    "Weekly review": """
- Template
  - What shipped?
  - What slipped and why?
  - One thing to change next week
- Fridays, 9am, 30 minutes
""",
    "Lisbon offsite": """
- Team offsite, Jan 12 to 16 #travel
- Hotel near Cais do Sodré
- TODO plan a day for the field test retro #fieldnotes
""",
}

TRACKED_TAGS = ["fieldnotes", "career", "reading", "writing"]


def main():
    if not PITH.exists():
        sys.exit(f"build the CLI first: cargo build --release -p pith-cli ({PITH} missing)")
    DB.parent.mkdir(parents=True, exist_ok=True)
    for suffix in ("", "-wal", "-shm"):
        Path(f"{DB}{suffix}").unlink(missing_ok=True)
    history_journals(date(2026, 7, 1), date(2026, 11, 17), random.Random(7))
    for day, md in JOURNALS.items():
        journal(day, md)
    for title, md in PAGES.items():
        page(title, md)
    for tag in TRACKED_TAGS:
        pith("tags", "track", tag)
    print(DB)


main()
