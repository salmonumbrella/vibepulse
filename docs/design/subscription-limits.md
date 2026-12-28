---
type: Explanation
title: Subscription limits
description: How VibePulse reads what is left of each subscription and estimates when it runs out.
generated: { by: codex/gpt-6.3-astra, at: "2026-12-28T19:43:10Z" }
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

## Menu bar label

Spend is the default. Settings can show the smallest percentage left instead,
or show both. Pick a provider to consider only its windows. The label checks
again every minute and falls back to spend when no eligible window remains.
It skips disabled providers, failed reads, future timestamps, readings over
10 minutes old and windows past their reset. The popover still shows the last
reading with its age and any error.

## Plan details

The popover shows the plan when Codex or Claude Code reports one. For Claude
it uses `subscriptionType` only if present on the account matched to the usage
copy. It runs no extra account command. Codex can also report a credit balance
and a count of banked resets in the same limits answer. Zero is a known
balance. Missing and unlimited balances
are omitted. These details stay with the reading in memory and never change
spend, remaining percentages or the forecast.

## Session alerts

Notifications are off by default. Settings lets you opt into a low limit
(20% left or less), a forecast that runs out early, or availability after
exhaustion. VibePulse requests permission only when enabling an alert. Only
the choices persist. Window state is in memory, so a relaunch may repeat an alert.

A fresh reading establishes a quiet baseline for each account and window.
Claude supplies the matched account ID. Codex must supply an account ID in the
limits answer. Tools without one, including Antigravity, stay quiet. Repeated,
old, ambiguous and expired observations cannot trigger notifications. Each
kind can fire once per window, with availability and low warnings taking
precedence over a simultaneous forecast.

## Multiple accounts

Settings accepts extra Codex and Claude Code configuration folders. Each
command receives its own CODEX_HOME or CLAUDE_CONFIG_DIR. Claude's usage copy
comes from that same folder. VibePulse saves the folder choices and optional
nicknames in preferences. It never saves the account IDs or readings. Account
numbers follow folder order and nicknames belong to folders, even if the login
changes. A folder with no nickname gets an anonymous label.

Each folder has its own last reading, error, retry delay and alert state.
Matching account IDs within one provider share alerts and show once, preferring
a successful read and then the newest timestamp. The menu label considers
all visible accounts for the selected provider. Each tool reads its folders
in order so a model turn pauses that tool before it can try another account.
Removing a folder cancels its read and drops late results.

## Public status checks

Enabling Codex or Claude Code also enables a public GET request to
`https://status.openai.com/api/v2/status.json` or
`https://status.claude.com/api/v2/status.json`, respectively. Antigravity
makes no status request. VibePulse checks on enable, then at refresh time
at most once every five minutes while enabled. One request covers all folders,
even during tool backoff.

An ephemeral session sends no account details, usage, cookies or credentials.
It follows no redirects and times out after 10 seconds. An incident or
maintenance badge links to the provider’s public page. It describes the
service overall and does not change the limit or the forecast. A healthy,
unknown or failed response clears the badge. Disabling the provider cancels
the request and clears the badge immediately.

## Refreshing and failures

`LimitsModel` is separate from the spend refresh and reads each provider on its
own, so a slow or failing one affects nothing else. Each spend refresh, including
opening the menu, checks whether an account is due. VibePulse asks each account
at most once a minute.

After a failure, automatic refreshes skip that account for 5 minutes from the
start of the attempt. Each consecutive failure doubles the wait up to an hour.
A successful read or turning the provider off clears the wait. The Refresh and
Refresh Now buttons let you retry after a minute, for example after signing in.
They cannot resume a tool that used a model turn.

A failed read keeps the last numbers and shows the reason under them. The
exception is an account that is signed out or reports no limits, because the
numbers may belong to the account used before it. Numbers older than 10 minutes
show the time they were read. Turning a provider off stops its command and
forgets its numbers. Readings are kept in memory only, because a new one takes a
second or two after launch.
