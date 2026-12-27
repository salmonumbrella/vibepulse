---
type: Explanation
title: Subscription limits
description: How VibePulse reads what is left of each subscription and estimates when it runs out.
generated: { by: claude-code/claude-opus-5-6, at: "2026-12-23T20:52:13Z" }
---

# Subscription limits

VibePulse can show how much of a Claude Code, Codex, or Antigravity subscription
is left, when it resets, and whether it will run out first. Each provider is off
until it is turned on in Settings. agentsview remains the only source for spend.

## Reading the limits

`LimitReader` asks each vendor's own command-line tool, which uses its own
login. VibePulse never reads, copies, or refreshes a login, which rules out
providers that offer no such command.

| Provider | Command | Where the numbers come from |
|---|---|---|
| Claude Code | `claude -p /usage --output-format json --safe-mode --no-session-persistence` | `cachedUsageUtilization` in `~/.claude.json` |
| Codex | `codex app-server`, method `account/rateLimits/read` | The answer |
| Antigravity | `agy usage --json` | The answer |

None of these start a model turn or save a session, so checking uses none of the
limit and agentsview counts nothing.

**Claude Code** answers `/usage` in prose, and when it cannot reach the server it
repeats old numbers without saying so. It also saves the server's structured
answer, the time it was fetched, and the account it belongs to. VibePulse runs
the command to bring that copy up to date and then reads only the copy, so an old
reading shows its real age. Numbers saved for another account are ignored. If a
version of Claude Code sends `/usage` to the model instead of answering it, VibePulse
stops asking until the provider is turned off and on again or the app restarts.

**Codex** exits without answering if its input closes, so `CommandRunner` keeps
the input open until the answer arrives and then closes it.

**Antigravity** leaves a remaining fraction of zero out of its JSON. The same
output has a text row with the percentage, which is used instead. A limit with
neither is left out rather than shown as empty or full.

## Estimating when a limit runs out

`LimitWindow.forecast` divides the share used by the time since the window
started, and assumes the rest goes at that speed. It compares the result with the
reset time:

- **Runs out in 2d · resets in 5d** when the limit would end first.
- **Lasts until reset in 5d** otherwise.
- No estimate during the first 3% of a window, when a few minutes of work would
  project to running out almost at once, or when the provider gives no window
  length or reset time.

Speed is measured at the time of the reading, not the time of display. Once the
estimated time passes without a new reading, the estimate is dropped. Once a reset
time passes, the old numbers are no longer shown.

## Showing the limits

The limits sit below the legend, because the dollar total, the selectors, and
the chart belong together. They get the screen height the rest of the menu
leaves and scroll beyond that, so the buttons at the bottom stay on the screen.

Each bar shows what is left, with a mark where an even pace would be. A bar that
ends short of the mark is being used too fast. Orange means the limit is
projected to run out before it resets, and red means it is used up. The text says
the same, so nothing depends on color alone. An untouched limit is one line
without a bar.

## Refreshing and failures

`LimitsModel` is separate from the spend refresh and reads each provider on its
own, so a slow or failing one affects nothing else. Limits refresh whenever spend
does, including when the menu opens, but each provider is asked at most once a minute, whether or not it answered.

A failed read keeps the last numbers and shows the reason under them. The
exception is an account that is signed out or reports no limits, because the
numbers may belong to the account used before it. Numbers older than 10 minutes
show the time they were read. Turning a provider off stops its command and
forgets its numbers. The menu keeps readings in memory and asks again after
launch, which takes a second or two. The [exported file](#exporting-the-limits)
outlives the app, so it can hold readings the menu does not show.

## Exporting the limits

`LimitsModel` also saves the latest readings to `limits-export.json` in
`~/Library/Application Support/VibePulse/`, so other tools can read them without
asking the providers again. `vibepulse-export limits --json` validates and
prints that file. The helper is a separate executable because older app builds
open the menu bar app whatever arguments they are given.

- The file is readable only by its owner and replaced atomically. Spend has its
  own file, so neither can block or remove the other.
- Each reading has its provider, windows, and the time its numbers date from.
  After a failed refresh, the kept reading is marked `stale`.
- After a restart, a saved reading is kept only if it is valid, its provider is
  still on, and its `accountKey` matches the one VibePulse has stored. If the
  first refresh fails, that reading stays in the file as `stale`.
- A window's percentage no longer applies once `resetsAt` passes, whatever
  `stale` says. The helper still prints it, so the consumer must ignore it.
- Usage above 100% is exported as 100.
- Turning a provider off, signing out, or a reading with no limits removes that
  provider from the file.
- `accountKey` is a random ID, replaced when VibePulse sees the account change,
  sign out, or be removed. A provider that does not identify its account can
  switch accounts unnoticed.
- VibePulse writes no login, account details, or error text to the file. Window
  names can include model or limit names supplied by the provider's tool, which
  VibePulse does not check for personal text.

The README covers [building and packaging the helper](../../README.md#export-for-other-tools).
