<p align="center">
  <img src="assets/icon/vibepulse.png" width="160" height="160" alt="VibePulse app icon">
</p>

<h1 align="center">VibePulse</h1>

<p align="center">
  <a href="Package.swift"><img src="https://img.shields.io/badge/Swift-5.9+-F05138?logo=swift&amp;logoColor=white" alt="Swift 5.9+"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow.svg" alt="License: MIT"></a>
  <a href="docs/"><img src="https://img.shields.io/badge/Docs-GitHub-blue" alt="Docs"></a>
  <a href="https://discord.gg/fDnmxB8Wkq"><img src="https://img.shields.io/badge/Discord-Join-5865F2?logo=discord&amp;logoColor=white" alt="Discord"></a>
</p>

<p align="center">
  <a href="docs/">Documentation</a> ·
  <a href="#install">Setup Guide</a> ·
  <a href="https://github.com/kenn-io/vibepulse/releases/latest">Download</a>
</p>

**See what your AI coding agents cost, from the macOS menu bar.**

VibePulse is a macOS menu bar app that tracks token spend for locally used AI
coding agents parsed by [agentsview](https://github.com/kenn-io/agentsview). The
menu bar shows your combined total for the day: what you would pay per token
without a subscription. Open it to chart that spend over time.

<p align="center">
  <img src="docs/screenshots/vibepulse_today.png" width="367" alt="VibePulse open from the menu bar, charting today's cumulative spend for Claude Code and Codex">
</p>

On Linux, the [Omarchy bar plugin](omarchy/README.md) shows the same spend and
what is left of your subscriptions.

## What you can do

- **Watch today's spend.** The Today view shows cumulative spend over the day.
- **Look back up to a year.** The 7-day view shows running totals across the
  week, the 30-day view shows daily totals, and the 1-year view shows monthly
  totals for the last 12 calendar months, including the current month.
- **See where the money goes.** Group charts by agent, model, or machine.
- **See what's left of your subscriptions.** Optional: how much of each Claude
  Code, Codex, and Antigravity limit is left, when it resets, and whether it
  will run out first at your current speed.
- **Pick up new agents automatically.** Any agent parsed by your installed
  agentsview version appears once it has positive-cost usage in the selected
  history window.
- **Choose how often it refreshes.** Set a background schedule from every
  5 minutes to once a day. See [Settings](#settings).
- **Keep older history consistent.** Built-in data maintenance normalizes the
  dates in stored usage, automatically or on demand.

## Requirements

- macOS 13+ (Ventura)
- [agentsview](https://github.com/kenn-io/agentsview) current release installed with `usage daily --timezone` support (`agentsview` on PATH or path set in Settings)
- Local usage from at least one agentsview-parsed agent with priced activity in the past year

## Install

1. Download the latest `.dmg` from [GitHub Releases](https://github.com/kenn-io/vibepulse/releases/latest).
2. Drag `VibePulse.app` to your Applications folder.
3. Launch it. If macOS blocks the app, open System Settings -> Privacy & Security and allow it.
4. [Set up agentsview](#agentsview-setup) if it is not already installed.

## First run

<p align="center">
  <img src="docs/screenshots/vibepulse_welcome.png" alt="Welcome" width="50%" />
</p>

- A welcome window explains the agentsview requirement, notes the default 15-minute refresh cadence, and lets you toggle start at login.
- You can revisit Settings from the menu bar at any time.

## agentsview setup

Install agentsview:

```bash
curl -fsSL https://agentsview.io/install.sh | bash
```

This installs `agentsview` to `~/.local/bin/agentsview` or `/usr/local/bin/agentsview`.

VibePulse runs outside your shell, so if `agentsview` is installed to a non-standard location, set the path in **Settings -> Dependencies**. To read from an AgentsView server instead, set its URL there; for example, `https://archive.example.com`. If the server requires authentication, enter its bearer token in **Server token**. Tokens are stored in your login keychain for the configured server. Clearing the token removes it from the keychain.

Servers that require a token must use HTTPS, except for loopback connections to this computer. Anonymous HTTP connections are also supported.

For mise installations, VibePulse automatically checks `~/.local/share/mise/shims/agentsview` before standalone installations. The shim follows your mise-selected version as it changes. If you set the path manually, enter the absolute path to the shim, expanding `~` to your home directory. The field accepts an executable file path; shell commands such as `mise exec -- agentsview` belong in a terminal.

## Settings

<p align="center">
  <img src="docs/screenshots/vibepulse_settings.png" alt="Settings" width="50%" />
</p>

- **Data Sources**: VibePulse discovers agents with positive-cost usage in the past 30 days, or the past 12 calendar months after selecting **1 Year**. Turning one off hides it from totals and charts without stopping imports or deleting history.
- **Include automated sessions**: Enabled by default under Data Sources. Turn it off to exclude automated reviews from server reports. Both reports are fetched on every server refresh and cached separately, so changing this setting switches histories without fetching again. This setting is unavailable with the local CLI, which always includes automated sessions.
- **Subscription Limits**: Off by default. Turn on Claude Code, Codex, or Antigravity to see its limits in the menu. You must be signed in to that tool with a subscription. The estimate assumes you keep using a limit at its average speed since it last reset.
- **Startup**: Start VibePulse at login (macOS may require approval).
- **Dependencies**: Set an AgentsView server URL and optional token, or a custom local `agentsview` path.
- **Refresh**: Choose how often the app refreshes in the background (5m, 15m, 1h, 4h, 1d). Opening the menu fetches recent usage immediately, including changes from an AgentsView sync. The Refresh button also fetches immediately.
- **Data Maintenance**: Normalize the dates in stored historical usage, automatically or on demand.

Select **1 Year** to import older history and show monthly totals. The first load can take longer than a normal refresh. The app keeps that history locally and reuses the year import for the rest of the day while it is running. Between year imports, opening the menu and scheduled refreshes fetch only 30 days. While viewing the year, a new day or source/timezone change renews the year import, and **Refresh** reloads it immediately.

<p align="center">
  <img src="docs/screenshots/vibepulse_30day.png" width="364" alt="30-day view with daily totals for each agent">
</p>

## Export for other tools

`vibepulse-export` is a separate command-line helper that prints the last results VibePulse published, as JSON:

```bash
vibepulse-export spend --json
vibepulse-export limits --json
```

- **Spend** is today's estimated cost for each enabled agent, using the app's current source and automated-session setting. A cost is `null`, meaning unknown, when today's usage could not be read, any of it is unpriced or the report does not show how it was priced, or the report has no row for today, even if the agent was idle. Pricing is checked for each model across the whole report, so earlier unpriced use of a model used today also makes today's cost `null`. An enabled agent is listed only once VibePulse has found positive-cost usage for it, so treat a missing agent's spend as unknown. Only a `0` means zero, so never treat `null` or a missing agent as zero. If the first refresh after VibePulse reopens fails, there may be no spend to export until a refresh succeeds.
- **Limits** are the readings for the providers turned on under Subscription Limits, with the percentage used (at most 100), window length, and reset time. After a failed refresh, the last reading is marked `stale`. Ignore a window's percentage once its `resetsAt` has passed, whatever `stale` says.

The helper only reads files the app saved. It never opens the app, contacts a provider, runs agentsview, or reads the usage databases. Refresh once in a VibePulse build that includes the export before using it.

Exit code 0 means one JSON document was printed. Exit code 3 means there is no result to print: nothing has been published, or the Mac's time zone has changed since the spend was saved. Any other code is an error, with nothing on standard output. Times are Unix seconds. Check `observedAt` and `refreshSeconds` for age, and drop spend once `dayEnd` passes. The helper checks the time zone itself, so it refuses old spend even while VibePulse is closed.

To build the helper from a checkout:

```bash
swift build -c release --product vibepulse-export
echo "$(swift build -c release --show-bin-path)/vibepulse-export"
```

Give the printed absolute path to the tool that reads the export. Never substitute the `VibePulse` app executable, which opens the app.

App bundles are packaged outside this repository. To include the helper, the packager should build this product, copy it to `VibePulse.app/Contents/Helpers/vibepulse-export`, and sign it before signing and notarizing the app. If your copy of the app has no file there, build the helper as above.

## Security & privacy

- All usage data stays local on your machine.
- Usage databases live in `~/Library/Application Support/VibePulse/`: `vibepulse.sqlite` holds combined usage and `vibepulse-non-automated.sqlite` holds usage without automation.
- The same folder holds `spend-export.json` and `limits-export.json`, the last results for `vibepulse-export`. Only your user account can read them. VibePulse writes no login, account details, machine labels, server URL, or error text to them; an account appears only as a random ID. Agent names and limit window names are included, and can contain text supplied by agentsview or the provider's tool.
- VibePulse has no analytics or telemetry.
- With Subscription Limits on, it runs `claude`, `codex`, or `agy` in the background, and that tool contacts its provider with its own login. VibePulse reads the usage section of Claude Code's `~/.claude.json`; it never reads a login or token. The latest readings are saved for export, kept when VibePulse quits, and removed when you turn the provider off or VibePulse finds it signed out.
- It runs an aggregate agentsview usage report to discover agents, then filtered per-agent reports to store their usage. Server connections fetch both combined and non-automated reports; the local CLI supplies only combined usage. Normal refreshes cover 30 days; year imports cover the last 12 calendar months. Reports come from the configured server when present, otherwise from the local CLI. The Machine view uses labels from the CLI report or the configured server to show names instead of installation IDs.

## Troubleshooting

- **Agent not shown**: Run `agentsview usage daily --format json --breakdown --since 30d --timezone America/Los_Angeles` in Terminal, replacing the timezone with your system's IANA identifier. The agent must appear in `agentBreakdowns` with positive total cost during that window.
- **No data**: Run `agentsview usage daily` in Terminal to verify usage data exists.
- **agentsview not found**: Install agentsview or set the path in Settings -> Dependencies.
- **Limits not shown**: Run `claude -p /usage`, `codex`, or `agy usage` in Terminal to check that the tool is installed and signed in. VibePulse looks for the tools in mise, `~/.local/bin`, `/usr/local/bin`, and `/opt/homebrew/bin`.
- **Start at login**: macOS may require approval in System Settings -> Login Items.

## Local development

```bash
swift run VibePulse
```

## License

[MIT](LICENSE)
