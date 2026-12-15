# PC power usage logger

[![Latest release](https://img.shields.io/github/v/release/kedarlin/pc-power-usage)](https://github.com/kedarlin/pc-power-usage/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/kedarlin/pc-power-usage/total)](https://github.com/kedarlin/pc-power-usage/releases)

A small Windows app that estimates how much electricity your PC uses and what it costs, with
a live dashboard in its own window, or in your browser at **http://localhost:47800/**.
[Download it](#windows-desktop-app), or run the scripts straight from this repository
([Quick start](#quick-start)).

![The desktop app on the Overview page: live power draw, today and this bill period's cost, the last 30 minutes and recent games](docs/app.png)

![The Games page: time played this month and in total, electricity per game and the latest sessions](docs/games.png)

*Screenshots use made-up demo data.*

- Runs quietly in the background from sign-in, in the Windows tray, with no admin rights.
  The scripts on their own need nothing beyond what ships with Windows.
- A sidebar dashboard with six pages: **Overview**, **Bill & budget**, **Games**, **Apps**,
  **History** and **Settings**, in four colour themes (or automatic light/dark).
- Shows live watts, a 30-minute chart, per-day and hour-of-day totals.
- A **History** view with a calendar of every day, month and year totals, and a button that
  turns a month or year into an Instagram-story image.
- A **Games** page: games are found automatically from Steam, Epic, GOG, Xbox, Ubisoft and EA,
  plus any folders you add. It shows the hours each game has been running, its sessions, the
  electricity it used, and whether the graphics card or the processor held it back. Records stay
  after you delete a game.
- An **Apps** page: which programs the power goes to, right now and per day, split into
  processor and graphics card, so you can see whether a game or benchmark leans on one or the other.
- Set your electricity price and the dashboard shows your **bill building up live** for your
  real billing period (monthly or every 2 months), with a projection for the whole period.
- Helps you **save money**: shows what the PC costs while nobody's using it, and sends a
  Windows notification when the bill is heading over your budget.
- Keeps everything in plain CSV files you can open in Excel. **Fully offline.**

> It's an **estimate**. GPU power is measured by the NVIDIA or AMD driver; CPU and the rest of the
> system are modelled. For exact figures use a plug-in wall power meter, which is also
> the best way to tune the settings below.

## Privacy: fully offline

- **Nothing leaves your PC.** The logger makes no internet connections: no accounts,
  no telemetry or analytics, no automatic update checks. It works the same with the network
  unplugged.
- **The one exception is yours to trigger:** **Check for updates** in the desktop app
  (**Settings > App**) asks GitHub for the latest release, only when you click it.
- **The dashboard loads nothing from outside.** No web fonts, CDNs or tracking scripts. The
  page only talks to the logger on your own machine.
- **Your data stays on this PC** in `%LocalAppData%\PC Power Usage\`: `data\` (totals and log)
  and `config.json` (your settings and prices). It's outside the app and the git checkout, so
  updates can't touch it and it can't be committed or pushed by accident.
- **No admin rights or drivers.** It reads Windows' own performance counters, the time since
  your last keyboard/mouse input, and the graphics driver's own tools (NVIDIA's `nvidia-smi`,
  or the AMD driver's `atiadlxx.dll` library). Nothing is installed at system level.
- **Game tracking only looks at your games.** The logger reads the game lists the launchers keep
  on this PC (files and registry entries) and your games folders, then checks the names of
  running programs against the programs of those games.
- **Per-app power stays on this PC too.** For the Apps page the logger reads how busy each
  running program keeps the processor and graphics card (Windows' own counters, the same ones
  Task Manager shows) and keeps the program names with their daily energy in `data\apps.csv`.
  Turn it off in **Settings > Your PC** and nothing more is recorded.
- **Only this PC can open the dashboard.** The logger refuses every request that doesn't come
  from this PC, and Windows Firewall blocks incoming connections to its port as well.
- **Notifications are local too.** Budget alerts are ordinary Windows notifications, shown by
  the logger itself.

It's a handful of plain-text scripts and one small JavaScript library (Preact, included in
`web\vendor\`), so you can check all of this yourself. The only network calls are the dashboard
asking the logger on your own PC for data (`/api/live`, `/api/games`, `/api/settings`). The only
web addresses in the files are XML labels like `http://www.w3.org/2000/svg`, which name a file
format and are never contacted.

## Requirements

- Windows 10 or 11 with **Windows PowerShell 5.1** (built in)
- An **NVIDIA or AMD graphics card** for measured GPU power (optional: without one the GPU reads
  0 W and everything else still works). AMD support is new: see [AMD graphics cards](#amd-graphics-cards)

## Windows desktop app

The easiest way to use PC Power Usage: the same dashboard and logger in a window of its own,
with a tray icon, no PowerShell needed.

1. Go to the [latest release](https://github.com/kedarlin/pc-power-usage/releases/latest) and
   download **`PCPowerUsage-win-Setup.exe`**. Prefer not to install? Download
   **`PCPowerUsage-win-Portable.zip`**, unzip it anywhere and run **`PowerUsage.exe`**.
2. Windows may say "Windows protected your PC", because the installer isn't signed yet. Click
   **More info**, then **Run anyway**.
3. The dashboard opens. Turn on **Launch at sign-in** in **Settings > App** to keep tracking
   from every sign-in.

It's for Windows 10 and 11, 64-bit. The window uses the Microsoft Edge WebView2 Runtime, which
Windows already has.

- **Updates:** open **Settings > App** and click **Check for updates**. If there's a newer
  version it asks before installing, pauses tracking for a moment and starts again. The
  portable zip doesn't update itself: download the new one instead.
- **Your settings and history are kept** in `%LocalAppData%\PC Power Usage\` (see
  [Your data](#your-data)), so updating, reinstalling or uninstalling never touches them.
  Already using the browser setup below? The app picks up the same settings and history.
- **Uninstall** from Windows Settings > Apps. It stops tracking and removes the sign-in
  shortcut. Your settings and history stay until you delete that folder yourself.

- **Launch at sign-in** (in **Settings > App**) is off on a fresh install. Turn it on to start
  monitoring in the Windows tray when you sign in. If `install.ps1` already starts the logger
  from the same folder at sign-in, that shortcut is carried over to the desktop app. A shortcut
  for another copy is left alone.
- **When I close the window** (in **Settings > App**, and in the tray icon's menu) decides what
  closing the window does:

  | Choice | Closing the window | **Exit** in the tray menu |
  |---|---|---|
  | **Go to the tray, and keep tracking after Exit** | goes to the tray | closes the app; tracking carries on in the background until you sign out or shut down. The tray menu also has **Stop tracking and exit** |
  | **Go to the tray, and stop tracking on Exit** (default) | goes to the tray | stops tracking and closes the app |
  | **Quit and stop tracking** | stops tracking and closes the app | stops tracking and closes the app |

  Click the tray icon to reopen the dashboard. Opening the app while tracking still runs in
  the background picks it up again. Stopping always saves your totals first. The choice is kept
  in `app.json` in the same folder as your settings.
- **Right-click the tray icon** to see what the PC is drawing right now (wall, CPU and GPU
  watts, updated while the menu is open), to change the choice above, or to exit. Turn off
  **Launch at sign-in** to keep it stopped the next time you sign in.
- **It stays offline.** The window only opens the dashboard on this PC, and the WebView2
  SmartScreen check, which would send page addresses to Microsoft, is turned off.

### Building it yourself

To build a portable ZIP from source, run the command below with the .NET 10 SDK installed.
It creates `dist\PC-Power-Usage-win-x64.zip`. After building, double-click `start.cmd`
to use the desktop app. Every copy of the app, and the browser setup, uses the same settings
and history in `%LocalAppData%\PC Power Usage\` (see [Your data](#your-data)).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\build-desktop.ps1
```

`build\publish.ps1` builds the installer, portable zip and update packages into
`artifacts\releases\`. That's for trying a release build locally: real releases are built and
uploaded by the Release workflow when a release PR merges into `main` (see
[CONTRIBUTING.md](CONTRIBUTING.md#releases)).

## Quick start

```powershell
git clone https://github.com/kedarlin/pc-power-usage.git
cd pc-power-usage
.\start.cmd
```

(or double-click `start.cmd` in File Explorer). If you've built the
[desktop app](#windows-desktop-app), it opens that. Otherwise it runs `install.ps1`, which:

1. creates your settings in `%LocalAppData%\PC Power Usage\config.json` from `config.example.json`
   on the first run (see [Your data](#your-data)),
2. adds a shortcut to your Startup folder (`shell:startup`) so the logger starts at every logon,
3. starts the logger now and opens the dashboard.

Then:

- open **Settings** on the dashboard. Its tabs cover the colour theme (**Look**), your
  electricity price, bill period and budget (**Electricity bill**, see
  [Your electricity bill](#your-electricity-bill)), which game launchers and folders to track
  (**Games**, see [Games](#games-play-time-per-game)), and your hardware: CPU, parts and
  accessories, power supply and monitor (**Your PC**, see
  [Tuning it for your PC](#tuning-it-for-your-pc)). Everything there is saved to `config.json`
  and shows up in every open dashboard tab, no restart needed.

Running `start.cmd` again is harmless: a second copy of the logger exits straight away.

To stop it and remove it from logon (your recorded data is kept):

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
```

The logger only runs while you're logged in.

## Your electricity bill

Open **Settings** in the sidebar. Everything here is optional. The **Bill & budget** page shows the
result.

![The Bill & budget page: the bill so far, the projection for the period and the budget](docs/bill.png)

- **Price per kWh** (one "unit" on an electricity bill). If your tariff has slabs, use the
  rate of the **highest slab** your home reaches. The PC's units come on top of everything
  else in the house, so that's the rate they're actually charged at. Leave out fixed charges,
  which you'd pay anyway.
- **Prices by time of day** (optional), for time-of-use tariffs that charge more at peak hours
  or less at night: add the hours and their price, e.g. 18:00 to 22:00 at 12. Hours you don't
  list cost the normal price. A band can run past midnight (22:00 to 06:00).
- **Bill period:** the start date of any bill (e.g. the last meter-reading date) and whether
  you're billed every month or every 2 months. Leave the date empty for calendar months.
- **Budget** per bill period (see [Budget alerts](#budget-alerts)).
- **Idle after** and **monitor power** (see [Idle cost](#idle-cost) and [The monitor](#the-monitor)).
- **kg CO₂ per kWh** for your grid, to see the PC's carbon footprint. India's grid is about
  0.7; leave it at 0 to hide CO₂.

The dashboard then shows the bill building up live: cost so far this period, a projected
bill for the whole period, what the PC costs per hour right now, your budget and what was
spent while idle. The history table gives one row per bill period.

**Price changes don't rewrite history.** When your tariff changes, add the new price from the
date it starts: each day is costed at the price that applied on that day. The first price
also covers any days logged before it.

**With prices by time of day,** each hour is costed at its own price, using the hourly totals
the dashboard gets for the last 70 days (enough for the current bill period); older periods
in the history table use the normal price. A game session is costed at the price of the hour
it started in. "Right now" on the Bill page shows the price for the current
hour and when it changes next. The projection prices the rest of the period at the average
you've paid so far, since that reflects when you use the PC.

A start day that a month doesn't have (e.g. the 31st) falls on the last day of that month.
Days are counted from midnight, so a period can be off from your meter reading by a few
hours, which makes little difference to the total.

### Budget alerts

Set a budget per bill period and the logger sends a Windows notification:

- when the **projected** bill goes over the budget (from 3 days into the period, once there's
  enough data to project from), and
- when the bill **reaches** the budget.

Each alert is sent once per bill period (remembered in `data\alerts.txt`, so restarts don't
repeat it). Raising the budget re-arms them. Clicking a notification opens the dashboard. The
notifications show up as coming from "Windows PowerShell", because the logger is a
PowerShell script; Windows' Focus / Do Not Disturb settings apply as usual.

### Idle cost

The PC counts as **idle** after `IdleMinutes` (default 10) with no keyboard or mouse input.
The dashboard shows how long it was idle and what that cost, per day and per bill period.
Often that's where the easy savings are: sleep settings, or shutting down instead of
leaving it on overnight.

Watching a video or a download without touching anything also counts as idle, so read it as
"time nobody was at the keyboard", not "time wasted".

**Time away from the PC** on the Bill page puts it in plain sentences: how long the PC sat
idle this period and what that cost, and Windows' own "sleep after" setting (read from the
active power plan, plugged in). If Windows is set to never sleep, or to sleep after more than
an hour, it shows roughly how much a shorter sleep time would have saved. That's an upper
bound: the first minutes of each idle stretch before sleep would still be spent.

**Graphics card busy while you're away.** When nobody's at the PC, a graphics card should drop
to its own idle draw. If it keeps drawing at least 40 W, and at least 3 times the lowest
reading it has given, something is still running on it: a game left open in a menu, a render,
a miner. The dashboard shows it live and adds it up per period. After 15 minutes of it, a
Windows notification says so, once per time away (turn it off in **Settings > Your PC >
Tracking**). This needs a GPU the logger can read (NVIDIA or AMD).

### The monitor

The monitor has its own power plug, so it isn't part of the PC's estimate. To include it, set
`MonitorWatts` to its typical power use (on the label on its back or its spec sheet; often
15-40 W for a 24-27" screen). It's counted only while you're at the PC (not idle), because
Windows normally switches the screen off when you're away.

### When the PC costs most

The **By hour of day** chart adds up this bill period's energy for each hour of the day, so you
can see whether it's evening gaming, overnight downloads or the PC left on at work hours.

## History: calendar, month and year

Click **History** in the sidebar (or open **http://localhost:47800/#history**). The live page is
**Overview**.

![The History page: a calendar of every day, with month and year totals](docs/history.png)

- **Month:** a calendar where each day shows its kWh and gets darker on heavier days, with
  totals for the month: energy used, hours on, hours idle and the busiest day. Click a day
  to see its own totals; today also shows an hour-by-hour chart. Use the arrows to go back
  through earlier months.
- **Year:** energy per month, and every day of the year as a small heat-map. Click a month
  to open it.
- **Share as story:** saves the month or year on screen as a 1080 &times; 1920 image, the
  size of an Instagram story. It's drawn in your browser and nothing is uploaded; send the
  image to your phone (WhatsApp Web, Phone Link, a cable) to post it. Where the browser
  offers it, **Share&hellip;** opens the Windows share sheet instead.

History shows energy and time only, not money, since prices and bill periods change over
time; the **Bill & budget** page has the costs. A month or year still in
progress says "so far", and comparisons with the previous month or year are shown only once
it's finished.

Nothing extra is stored for this: it's all worked out from `data\daily.csv`, which keeps
one row per day forever (about 25 KB a year), so every past day stays available.

## Games: play time per game

The logger records how long each game runs and how much electricity the PC used meanwhile. Open
**Games** in the sidebar (or **http://localhost:47800/#games**). Games are found in two ways, and
both are set up in **Settings > Game tracking** (changes apply at once):

- **Launchers**, found automatically from what each launcher keeps on this PC: **Steam**
  (all its library folders), **Epic Games**, **GOG Galaxy**, **Xbox app**, **Ubisoft Connect**
  and **EA app**. Each has a switch; all are on by default, and one that isn't installed simply
  finds nothing.
- **Folders** you add, for games that aren't from a launcher (repacks, emulators, anything
  copied by hand). Each subfolder is one game, named after the folder: `D:\Games\Elden Ring`
  is "Elden Ring". Environment variables like `%USERPROFILE%` work.

If something that isn't a game shows up (a launcher's tools, say), press **Don't track** on it
in Settings; **Track again** brings it back. Its record is kept either way.

On the page:

- **Games table:** total time, sessions, last played, the electricity used while each game ran,
  its cost and average power draw. Click a game to list its sessions.
- **Electricity by game:** bars comparing what each game used, so you can see which one costs most.
- **Sessions:** each time you played: day, start and end time, length and cost.
- **Tiles:** what's running now, time played this month compared with the same days last month,
  and the total.

You can also set these in `config.json` (reloaded within 30 s):

```json
"GameLaunchers": ["steam", "epic", "gog", "xbox", "ubisoft", "ea"],
"GamesFolders": ["%USERPROFILE%\\Saved Games", "D:\\Games"],
"GamesIgnored": ["Some Tool"]
```

How it decides what counts:

- A game is **running** while any program (`.exe`) inside its install folder is running, minimized
  too. Installers, uninstallers and crash reporters that ship with games (`unins000.exe`,
  `dxwebsetup.exe`, `crs-handler.exe`, anything in `_Redist`) don't count. Folders without
  programs, like save backups, aren't games.
- A program counts only if it runs **from that game's folder**, so another program elsewhere
  with the same name doesn't. If Windows won't say where a program runs from (some games run
  as administrator), its name decides, as long as only one game has a program by that name.
- If a game closes and starts again within 2 minutes (a launcher handing over to the game,
  say), that's still **one session**. Sessions shorter than a minute (a game that crashed
  on start) are left out.
- When **two games run at once**, each gets the time and they share the electricity, so games
  never add up to more than the PC used. A session counts on the day it started.
- **New games** are picked up within 30 s of installing (a full rescan also runs every 30 minutes). **Deleted games** keep
  their record and show as *Uninstalled*. Install one again under the same folder name and it
  carries on from its old total.

Sessions are kept in `data\game-sessions.csv`, saved every 30 s like everything else. Play time
before you set this up can't be recovered: Windows doesn't record how long programs ran.

### What held a game back

Each session, and each game overall, shows what set the pace while it ran (**Held back by** on
the Games page; hover it for the figures). At every reading while a game runs, the logger looks
at how busy the graphics card is (from the NVIDIA or AMD driver, in the same call as its power) and
how busy the **busiest processor core** is:

| Reading | Counts as |
|---|---|
| graphics card at 95% or more | **Graphics card**: it's flat out, so a faster card would give more frames |
| else one core at 75% or more | **Processor**: games lean on one main thread, so one busy core holds them back even when the total CPU figure looks low. (Windows moves a busy thread between cores, so even a flat-out thread reads 77-100% per reading, hence 75%) |
| neither | **Frame cap or light load**: a frame-rate cap, V-Sync, or a game that doesn't push the PC |

The one that held for at least half the time is shown, or **Mixed**. It's a rough hint for
people who tune or benchmark their games, not a measurement of frame times, and it needs an
NVIDIA or AMD card. Sessions recorded before this was added show no verdict.

## Apps: power per program

The **Apps** page shows which programs the power goes to: the busiest ones right now, and each
app's energy and cost for today, the last 7 days or the bill period.

- **How it's shared out.** Every reading, the power above idle is split between the programs
  that caused it: the processor's share by each program's CPU time, the graphics card's share by
  each program's use of the graphics card (its busiest engine, as in Task Manager). Processes
  are grouped by the description in their program file ("Google Chrome"), or by name.
- **The base draw isn't anyone's.** The processor and graphics card at idle, the other parts,
  the monitor and the power supply's loss on those are what the PC uses just being on. The
  page shows it as its own slice, so apps add up to less than the PC's total.
- **Processor or graphics card.** Each app is marked *Mostly processor*, *Mostly graphics card*
  or *Both* (70 % or more of its energy on one side). For a game, *Mostly processor* can mean
  the processor is what holds it back.
- **Cost** is each app's energy at that day's average price, so it follows your time-of-day
  prices too.
- It's an estimate on top of an estimate: the split is as good as the CPU and GPU figures it
  shares out. On past days, apps that used under half a watt-hour are added up as *Other apps*,
  so the file stays small; a year of it is kept.

## Settings

Your settings live in `%LocalAppData%\PC Power Usage\config.json` (paste that into File Explorer's
address bar to open the folder), outside the git checkout so your local values never get
committed. `config.example.json` is the template, with the defaults below. Any missing key
falls back to its default.

| Key | Default | Meaning |
|---|---|---|
| `CpuIdleWatts` / `CpuMaxWatts` | `25` / `88` | CPU estimate range. Set the max to your CPU's power limit (88 W = Ryzen 5 7500F) |
| `OtherWatts` | `40` | "everything else": the motherboard and anything not listed in `Parts`. Without `Parts`, it covers RAM, drives and fans too |
| `Parts` | `[]` | parts and accessories with their own watts, e.g. `[{ "Name": "RAM", "Watts": 6 }, { "Name": "Keyboard", "Watts": 2 }]`. Counted on top of `OtherWatts` |
| `PsuEfficiency` | `0.88` | depends on your PSU's 80 PLUS rating |
| `MonitorWatts` | `0` | monitor power while you're at the PC; `0` leaves the monitor out |
| `IdleMinutes` | `10` | minutes without keyboard/mouse input before the PC counts as idle |
| `SampleSeconds` | `5` | how often to take a reading (1-60) |
| `Port` | `47800` | dashboard port (needs a restart: run `uninstall.ps1` then `install.ps1`) |
| `Currency` | `""` | shown before amounts, e.g. `"Rs "` |
| `Prices` | `[]` | price history, e.g. `[{ "From": "", "Rate": 8 }, { "From": "2027-04-01", "Rate": 9 }]`. A price can have `"Bands": [{ "From": 18, "To": 22, "Rate": 12 }]`: hours `From` (0-23) up to `To` (1-24, at or before `From` wraps past midnight) at their own price, at most 12, not overlapping |
| `BillCycleStart` | `""` | start date (`yyyy-MM-dd`) of any bill period; empty = calendar months |
| `BillCycleMonths` | `1` | `1` for monthly bills, `2` for bills every two months |
| `Budget` | `0` | budget per bill period for notifications; `0` = off |
| `Co2KgPerKWh` | `0` | grid emission factor; `0` hides CO₂ |
| `Theme` | `"auto"` | `auto` (light by day, dark when Windows is dark), `sand`, `sage` or `midnight` |
| `GpuAwakeAlert` | `true` | a notification when the graphics card stays busy for 15 minutes while you're away |
| `TrackApps` | `true` | share the power out between programs for the **Apps** page (`data\apps.csv`) |
| `GameLaunchers` | all six | launchers to read games from: `steam`, `epic`, `gog`, `xbox`, `ubisoft`, `ea`; `[]` = none |
| `GamesFolders` | `[]` | extra folders your games are installed in, one subfolder per game. See [Games](#games-play-time-per-game) |
| `GamesIgnored` | `[]` | game names that are not tracked |

See [Tuning it for your PC](#tuning-it-for-your-pc) for how to find the right hardware values.
Everything except `Port` can also be set from the dashboard's **Settings** page; the hardware
values are on its **Your PC** tab.

## Tuning it for your PC

The defaults fit one particular build (Ryzen 5 7500F, NVIDIA GPU, a few fans and drives).
For good numbers on your PC, work out these four values. All of them are on
**Settings > Your PC**, with typical figures next to each part.

### 1. CPU: `CpuMaxWatts` and `CpuIdleWatts`

**Max:** your CPU's full-load power limit, not its advertised TDP.

- **AMD Ryzen (desktop):** the limit is called **PPT** and is usually **1.35 x the TDP**.
  65 W TDP -> 88 W, 105 W -> 142 W, 120 W -> 162 W, 170 W -> 230 W.
  The TDP is on the CPU's page at amd.com.
- **Intel (12th gen and newer):** use **Maximum Turbo Power** from the CPU's page on
  intel.com (search the model number). Older Intel: use roughly 1.25 x TDP.
- If you've changed power limits in the BIOS (PBO, unlocked limits, undervolting), use what
  you set.

**Idle:** what the CPU draws on the desktop doing nothing. The easiest way to find it:

1. Install the free **HWiNFO** (hwinfo.com) and run it in **Sensors-only** mode.
2. Close everything heavy and wait a minute.
3. Read **CPU Package Power** (Intel: **CPU Package Power** / **IA Cores Power**). Use the
   *Average* column.

Typical idle values: Ryzen 7000/9000 desktop 20-35 W (the IO die keeps it fairly high),
Ryzen 5000 15-30 W, recent Intel desktop 5-20 W.

While HWiNFO is open you can also check your max: run something that loads every core
(e.g. Cinebench's multi-core test) and read the peak **CPU Package Power**.

### 2. GPU

- **NVIDIA:** nothing to do, it's measured. Check by running `nvidia-smi` in a terminal:
  it should show a power reading.
- **AMD:** measured through the Radeon driver, nothing to do. See below: this is new.
- **Intel Arc GPU:** not measured yet, so it reads 0 W. As a rough workaround, add your
  GPU as a part on **Settings > Your PC** with its typical draw: idle is around 10-30 W for most
  desktop cards. HWiNFO
  shows the real value as **GPU Power** / **Total Board Power**. This is a fixed guess and
  won't follow gaming load.
- **Integrated graphics only:** already included in the CPU's power, nothing to add.

#### AMD graphics cards

The logger reads AMD cards through the AMD driver's own library (`atiadlxx.dll`, installed with
every Radeon driver), the same figures AMD Software's performance overlay shows: the card's power
and how busy it is. Integrated Radeon graphics (in many Ryzen processors) is skipped, because its
power is part of the processor's, which is already estimated. With both an NVIDIA and an AMD
card, both are added up.

**This is new and hasn't been tried on many AMD cards yet.** `data\logger.log` says what was
found when the logger starts, for example:

```
AMD graphics: AMD Radeon RX 7800 XT: reading power, now 18 W, 2% busy
```

If your card isn't found, reads 0 W, or the figure is far from what AMD Software or HWiNFO
shows, please [open an issue](https://github.com/kedarlin/pc-power-usage/issues/new/choose) with
those log lines, your card and your driver version. Older cards and drivers (before the
Radeon RX 5000 series, roughly) may not report power this way.

### 3. Rest of the system: `Parts` and `OtherWatts`

On **Settings > Your PC**, fill in the parts you have (RAM, drives, fans, RGB, keyboard, mouse,
USB devices) and add your own with **Add your own**. A part left empty isn't counted.
**Everything else** (`OtherWatts`) is the motherboard plus anything you haven't listed: it's 40 W
by default, a rough figure for a whole typical PC besides the CPU and GPU, so lower it as you
fill in parts. Or skip the parts and put the whole total in **Everything else**.

These are rough, typical figures:

| Part | Typical draw |
|---|---|
| Motherboard (chipset, VRM losses, onboard audio/LAN) | 15-30 W (high-end X670/Z790 boards toward the top) |
| RAM | 2-5 W per stick (DDR5 toward the top) |
| NVMe SSD | 2-8 W (Gen4/Gen5 under load toward the top) |
| SATA SSD | 1-3 W |
| Hard drive (3.5") | 5-9 W while spinning |
| Case fan | 1-3 W each |
| AIO / water-cooling pump | 3-8 W |
| RGB lighting (strips, fans, RAM) | 2-15 W in total |
| Wi-Fi card, USB devices (keyboard, mouse, webcam) | 1-5 W each |

Example: board 25 + 2 sticks DDR5 8 + 1 NVMe 5 + 4 fans 8 + some RGB 5 = **about 50 W**.

The manufacturer's spec sheet for a part usually lists its power use. Search
"<model> power consumption" or check the datasheet. Not included here: the monitor (it has
its own setting, `MonitorWatts`), speakers, or anything else with its own power plug.

### 4. Power supply: `PsuEfficiency`

Look for the **80 PLUS** label on the PSU or its box:

| Rating | Use |
|---|---|
| none / unknown | `0.82` |
| White | `0.85` |
| Bronze | `0.87` |
| Silver | `0.89` |
| Gold | `0.90` |
| Platinum | `0.92` |
| Titanium | `0.94` |

PSUs are less efficient at very low load, so a big PSU in a PC that mostly idles may be a
couple of points worse than its rating.

### Checking it against reality

The most reliable way to tune is a **plug-in wall power meter** (cheap, available almost
anywhere). **Settings > Your PC > Check against a wall meter** does the maths for you: plug only
the PC into the meter (not the monitor), type the meter's watts once while idle and once while a
test loads every CPU core, and it works out **CPU power at full load** and **Everything else**.
Each step pairs the meter's number with the app's next three readings, so keep it running for
about 15 seconds. **Use these figures** fills them in; **Save** keeps them.

To tune by hand instead, compare the meter with the dashboard's **Wall** figure, once while idle
and once under load:

- Both readings off by about the same number of watts: adjust **Everything else** (`OtherWatts`).
- Idle matches but load is off: adjust `CpuMaxWatts`.
- Idle is off but load matches: adjust `CpuIdleWatts`.

Settings saved from the dashboard apply from the next reading (edits to `config.json` within
about 30 seconds), so you can tweak and watch the dashboard update.

## How the numbers are worked out

Every `SampleSeconds`:

| Part | Where it comes from |
|---|---|
| GPU | measured: board power from the NVIDIA driver (`nvidia-smi`) and the AMD driver (`atiadlxx.dll`), summed over every card read; integrated graphics is left to the CPU figure |
| CPU | **estimated**: `idle + (max - idle) x CPU usage %`. Reading real CPU package power needs a kernel driver, which this tool deliberately avoids |
| Rest of system | fixed: `OtherWatts` plus every part in `Parts` |
| Monitor | `MonitorWatts` while you're at the PC, 0 while idle |
| Wall | `(CPU + GPU + rest) / PsuEfficiency + monitor`. The PSU loses some power converting it; the monitor has its own plug |

Energy = watts x seconds, added up per day (local date) and per hour. Time the PC spends
asleep isn't counted.

## Your data

Everything stays on your PC in `%LocalAppData%\PC Power Usage\`: your settings in `config.json`,
and your history in `data\`. The desktop app adds `app.json` (what closing its window does) and
`WebView2\` (its window's browser profile). It's kept apart from the app, so updating, reinstalling or deleting
the app or this checkout never touches it.

**Moving from an older version:** older versions kept `config.json` and `data\` next to the
scripts. The first time the new logger starts, it copies them into the new folder and writes
"copied config.json and data" to `data\logger.log`. It never overwrites anything already there,
and it leaves the originals where they were, so you can delete them yourself once you've checked
the dashboard.

The folder holds:

| File | What it is |
|---|---|
| `data\daily.csv` | one row per day: `Date,OnHours,CpuKWh,GpuKWh,WallKWh,IdleHours,IdleKWh,MonitorKWh,AwakeHours,AwakeKWh` (awake: idle with the graphics card busy, part of idle) |
| `data\hourly.csv` | one row per hour the PC was on: `Date,Hour,WallKWh` (for the hour-of-day chart) |
| `data\game-sessions.csv` | one row per game session: `Game,Start,End,Hours,WallKWh,MeasuredHours,GpuLimitedHours,CpuLimitedHours,AvgGpuUse,AvgTopCoreUse` (only once a game has been played; see [What held a game back](#what-held-a-game-back). Older rows with only the first five columns still load) |
| `data\apps.csv` | energy per app per day: `Date,App,CpuWh,GpuWh` (watt-hours at the wall, above idle; kept for 400 days) |
| `data\alerts.txt` | budget alerts already sent, so they aren't repeated |
| `data\logger.log` | start/stop and error messages; at 1 MB it's moved to `logger.old.log` |

The CSV files are saved every 30 s, so if the PC loses power or is shut down at most the
last 30 seconds are lost. Older `daily.csv` files with fewer columns still load; the missing ones count as 0.

- **Safe saving:** each save writes a `.tmp` file first and then swaps it in, so a crash
  can't leave a half-written CSV. If a save is interrupted between the two steps, the next
  start notices the newer `.tmp` file and recovers the totals from it.
- **Excel:** if a CSV is open in Excel the save is retried every 30 s until it's closed. The
  totals stay in memory meanwhile, and the log notes the problem once (and again when it's
  fixed) rather than every 30 s.

## Project layout

| File | What it is |
|---|---|
| `logger.ps1` | the background logger **and** the dashboard web server, in one process |
| `core.ps1` | the calculations shared by the logger and the tests: prices, bill periods, CSV files, budget alerts |
| `games.ps1` | game tracking, shared by the logger and the tests: finding games, spotting running ones, sessions |
| `web\` | the dashboard (see below) |
| `start.cmd` | the one command that starts everything (the desktop app if it's built, otherwise `install.ps1`) |
| `install.ps1` / `uninstall.ps1` | add/remove the Startup shortcut and start/stop the logger |
| `desktop\` | the Windows desktop app (C#, WebView2): window, tray icon, sign-in shortcut, updates. The Settings page's App tab talks to it through WebView2 messages |
| `Directory.Build.props` | the app's version number |
| `build-desktop.ps1` / `build\publish.ps1` | build the portable ZIP / the installer and release packages |
| `config.example.json` | settings template (copied to `config.json` on install) |
| `tests\` | tests for `core.ps1` and `games.ps1` (PowerShell) and the dashboard's logic (Node) |
| `.github\workflows\tests.yml` | runs the tests and makes a test build of the desktop app for every pull request and every push to `develop` and `main` |
| `.github\workflows\pr-rules.yml` | checks every pull request has a label, an assignee and the right target branch, and that release PRs raise the version |
| `.github\workflows\release.yml` | builds a draft release when a release PR merges into `main` |
| `.github\` (other files) | the pull request template, issue forms, code owners, Dependabot and release-note settings |
| `CONTRIBUTING.md` / `SECURITY.md` / `CODE_OF_CONDUCT.md` | how to contribute, report security problems privately, and behave in the project |

### The dashboard (`web\`)

A small [Preact](https://preactjs.com) app with no build step: the browser loads the files as they
are. Preact and its `htm` template helper are a single vendored file (`web\vendor\preact-htm.js`),
so nothing is fetched from the internet.

| File | What it is |
|---|---|
| `index.html`, `style.css` | the page shell and all styling, including the four themes |
| `app.js` | the sidebar, page routing (`#overview`, `#bill`, `#games`, `#apps`, `#history`, `#settings`) and the refresh loop |
| `overview.js`, `bill.js`, `games.js`, `apps.js`, `history.js`, `settings.js` | one file per page (the Apps page fetches `/api/apps` itself, while it's open) |
| `ui.js` | shared pieces: cards, rows, charts, tooltips and saving settings |
| `lib.js` | all the logic with no screen code (prices, bill periods, totals, history, per-game totals); this is what the Node tests run |

**Changes show up everywhere at once.** Settings are saved to the logger, which applies them
immediately (a changed folder or launcher triggers a rescan). Other open tabs are told through a
`BroadcastChannel`, and every tab also refreshes every 5 seconds and when it regains focus, so the
page, `config.json` and the logger never disagree.

### How `logger.ps1` works

- **Single instance:** a named mutex (`Local\PowerUsageLogger`) makes a second copy exit
  straight away, so running `install.ps1` twice is harmless.
- **One thread, one loop:** waits up to 250 ms for a dashboard request, then takes a sample
  or saves if one is due. No background jobs or runspaces.
- **Sampling:** CPU usage comes from the `% Processor Utility` performance counter (the same
  figure Task Manager shows), and GPU power from `nvidia-smi` and the AMD driver. A gap of more than
  4 x `SampleSeconds` between samples is treated as sleep and not billed.
- **Idle detection:** Windows' `GetLastInputInfo` gives the time since the last keyboard or
  mouse input in your session. It's a small piece of C# compiled once at startup with
  `Add-Type`; if that fails, idle detection is switched off and logged.
- **Budget alerts:** every save, the logger works out the bill so far and the projection
  (`Get-PeriodStatus` in `core.ps1`, the same rules as the dashboard) and shows a Windows
  toast notification through the WinRT notification API.
- **Games:** at startup and whenever the game settings change, `Get-GameCatalog` lists each
  game's programs, taking games from the launchers' own lists (Steam's library files, Epic's
  manifests, registry entries for GOG, Ubisoft and EA, the Xbox app's game folders) and from your
  folders. A cheap fingerprint of the folders (each game folder's name and last change)
  is checked every 30 s, with a full rescan every 30 minutes. Every sample, the running
  processes are listed (a few ms), and only those named like a game's program are looked at
  further. Their path comes from `QueryFullProcessImageName` with limited query access,
  which usually works even for programs running as administrator, where PowerShell's own
  `Process.Path` fails.
- **Dashboard server:** `System.Net.HttpListener` on `http://localhost:<Port>/`. Windows
  listens on every network adapter, so the logger checks each request and refuses any that
  doesn't come from this PC (`Request.IsLocal`). It serves the files in `web\` (only a fixed list of file types, never anything outside that
  folder) and these routes: `/api/live` (JSON:
  current reading, config, last 30 min of samples, daily totals, the last 70 days of hourly
  totals), `/api/now` (just the current reading, for the desktop app's tray menu), `/api/games` (launchers, folders, installed games, what's running, all sessions) and
  `POST /api/settings` (saves the dashboard's settings to `config.json`; only the fields sent change).
- **Why the settings endpoint is picky:** "this PC only" doesn't stop *other websites* open
  in your browser from sending requests to `localhost`. So `/api/settings` only accepts a JSON
  body (another site can't send that without the server's permission, which it never gives)
  and rejects requests whose `Origin` header isn't the dashboard itself.
- **Clean stop:** `uninstall.ps1` sets a named event (`Local\PowerUsageLoggerStop`); the
  logger saves and exits. If it doesn't respond within 5 s it is killed.

## Developing

Run the logger in a visible window to watch it work (stop any background copy first,
or the new one exits because of the single-instance check):

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
powershell -ExecutionPolicy Bypass -File .\logger.ps1
```

Open http://localhost:47800/ and keep an eye on `%LocalAppData%\PC Power Usage\data\logger.log`
for errors. Press Ctrl+C to stop, then run `install.ps1` again to go back to background mode.

To try changes without touching your own settings and history, point the logger at another
folder for that terminal first:

```powershell
$env:PC_POWER_USAGE_DATA_DIR = "$env:TEMP\pc-power-usage-dev"
powershell -ExecutionPolicy Bypass -File .\logger.ps1
```

### Tests

```powershell
powershell -ExecutionPolicy Bypass -File .\tests\core.tests.ps1    # prices, bill periods, CSV, budget
powershell -ExecutionPolicy Bypass -File .\tests\games.tests.ps1   # finding games, running games, sessions
node tests\web.test.mjs                                             # the dashboard's logic, web\lib.js (Node 20+)
```

None of them needs anything installed beyond Windows PowerShell and Node. The dashboard tests import
`web\lib.js` directly, which has no screen code, so no browser or running logger is needed. GitHub runs all three on every pull request and every push to `develop` and `main`, plus a check that every
`.ps1` file parses and is plain ASCII.

Things to keep in mind:

- **Target Windows PowerShell 5.1**, not just PowerShell 7. It's what every Windows PC has.
- **Keep `.ps1` files plain ASCII.** PowerShell 5.1 reads files without a byte-order mark
  using the old ANSI code page, so characters like `–` or `₂` can break a script. (The
  dashboard is served as UTF-8, so it's fine there.)
- **Numbers use the invariant culture** (`.` as the decimal point) whatever the Windows
  region setting is. Use the `Num` / `JsonNum` helpers and `$Inv` when formatting or parsing.
- **Passing `$null` to a .NET method's string parameter sends `""`, not null.** Use
  `[NullString]::Value` when you need a real null. This once broke saving entirely; see
  `Write-FileSafely`.
- **Bill-period and price rules exist twice**, in `core.ps1` (for budget alerts) and in
  `web\lib.js` (for display). Change both together; the tests cover the same cases on
  each side.
- The dashboard has no build step and loads nothing from the internet: edit a file in `web\`
  and reload the page (the logger sends files with `no-cache`).

### Ideas for contributions

- Measured CPU power where it's available without a kernel driver
- Intel GPU support, and reports from AMD card owners (see [AMD graphics cards](#amd-graphics-cards))
- CSV / PDF export of a bill period from the dashboard

## Contributing

Bug reports, ideas and pull requests are all welcome.

- [Report a bug](https://github.com/kedarlin/pc-power-usage/issues/new?template=bug_report.yml)
- [Suggest a feature](https://github.com/kedarlin/pc-power-usage/issues/new?template=feature_request.yml)
- Read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request. Pull requests go into `develop`.
- Please follow the [Code of Conduct](CODE_OF_CONDUCT.md)
- Found a security problem? See [SECURITY.md](SECURITY.md) and report it privately

## Support the project

PC Power Usage is free and always will be. If it helps you keep your electricity bill in check and you'd like to help keep it going, you can [sponsor it on GitHub](https://github.com/sponsors/kedarlin). A star on the repo helps too: it makes the project easier for other people to find.

## License

[MIT](LICENSE)
