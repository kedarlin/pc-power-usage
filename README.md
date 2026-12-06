# PC power usage logger

A small Windows tool that estimates how much electricity your PC uses and what it costs,
with a live dashboard in your browser at **http://localhost:47800/**.

![The dashboard: live power draw, the electricity bill building up with a budget and idle cost, and daily totals](docs/dashboard.png)

- Runs quietly in the background from logon, with no admin rights and nothing to install
  beyond what ships with Windows.
- Shows live watts, a 30-minute chart, per-day and hour-of-day totals.
- A **History** view with a calendar of every day, month and year totals, and a button that
  turns a month or year into an Instagram-story image.
- A **Games** view: how many hours each game in your games folder has been running, its
  sessions, and the electricity it cost. Records stay after you delete a game.
- Set your electricity price and the dashboard shows your **bill building up live** for your
  real billing period (monthly or every 2 months), with a projection for the whole period.
- Helps you **save money**: shows what the PC costs while nobody's using it, and sends a
  Windows notification when the bill is heading over your budget.
- Keeps everything in plain CSV files you can open in Excel. **Fully offline.**

> It's an **estimate**. GPU power is measured by the NVIDIA driver; CPU and the rest of the
> system are modelled. For exact figures use a plug-in wall power meter, which is also
> the best way to tune the settings below.

## Privacy: fully offline

- **Nothing leaves your PC.** The logger makes no internet connections: no accounts,
  no telemetry or analytics, no update checks. It works the same with the network unplugged.
- **The dashboard loads nothing from outside.** No web fonts, CDNs or tracking scripts. The
  page only talks to the logger on your own machine.
- **Your data stays in this folder**: `data\` (totals and log) and `config.json` (your
  settings and prices). Both are git-ignored, so they can't be committed or pushed by accident.
- **No admin rights or drivers.** It reads Windows' own performance counters, the time since
  your last keyboard/mouse input, and the NVIDIA driver's `nvidia-smi` tool. Nothing is
  installed at system level.
- **Game tracking only looks at your games.** If you set a games folder, the logger checks the
  names of running programs against the programs in that folder. It records nothing about any
  other program.
- **Only this PC can open the dashboard.** The logger refuses every request that doesn't come
  from this PC, and Windows Firewall blocks incoming connections to its port as well.
- **Notifications are local too.** Budget alerts are ordinary Windows notifications, shown by
  the logger itself.

It's a handful of plain-text scripts, so you can check all of this yourself: there are no
internet addresses anywhere in the code.

## Requirements

- Windows 10 or 11 with **Windows PowerShell 5.1** (built in)
- An **NVIDIA GPU** for measured GPU power (optional: without `nvidia-smi` the GPU reads 0 W
  and everything else still works)

## Quick start

```powershell
git clone https://github.com/kedarlin/pc-power-usage.git
cd pc-power-usage
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

`install.ps1`:

1. creates `config.json` from `config.example.json` if you don't have one yet,
2. adds a shortcut to your Startup folder (`shell:startup`) so the logger starts at every logon,
3. starts the logger now and opens the dashboard.

Then:

- click **Settings** on the dashboard to enter your electricity price, bill period, budget
  and monitor (see [Your electricity bill](#your-electricity-bill)),
- edit `config.json` for your hardware (see [Settings](#settings) and
  [Tuning it for your PC](#tuning-it-for-your-pc)). Changes are picked up within about 30 seconds.

To stop it and remove it from logon (your recorded data is kept):

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
```

The logger only runs while you're logged in.

## Your electricity bill

Click **Settings** on the dashboard. Everything here is optional.

- **Price per kWh** (one "unit" on an electricity bill). If your tariff has slabs, use the
  rate of the **highest slab** your home reaches. The PC's units come on top of everything
  else in the house, so that's the rate they're actually charged at. Leave out fixed charges,
  which you'd pay anyway.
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

### The monitor

The monitor has its own power plug, so it isn't part of the PC's estimate. To include it, set
`MonitorWatts` to its typical power use (on the label on its back or its spec sheet; often
15-40 W for a 24-27" screen). It's counted only while you're at the PC (not idle), because
Windows normally switches the screen off when you're away.

### When the PC costs most

The **By hour of day** chart adds up this bill period's energy for each hour of the day, so you
can see whether it's evening gaming, overnight downloads or the PC left on at work hours.

## History: calendar, month and year

Click **History** at the top of the dashboard (or open **http://localhost:47800/#history**).
The live page is still there under **Live**.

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
time; the **Electricity bill** card on the Live page has the costs. A month or year still in
progress says "so far", and comparisons with the previous month or year are shown only once
it's finished.

Nothing extra is stored for this: it's all worked out from `data\daily.csv`, which keeps
one row per day forever (about 25 KB a year), so every past day stays available.

## Games: play time per game

Tell the logger where your games are installed, and it records how long each one runs. Add
the folder to `config.json` (it's reloaded within 30 s); environment variables work:

```json
"GamesFolders": ["%USERPROFILE%\\Saved Games", "D:\\Games"]
```

Each subfolder is one game, named after the folder: `D:\Games\Elden Ring` is "Elden Ring".
Then click **Games** at the top of the dashboard (or open **http://localhost:47800/#games**):

- **Your games:** total time, sessions, last played, and the electricity the PC used while
  each game ran, with its cost. Click a game to list its sessions.
- **Sessions:** each time you played: day, start and end time, length and cost.
- **Tiles:** what's running now, time played this month and in total, and how much of the
  PC's electricity went to games.

How it decides what counts:

- A game is **running** while any program (`.exe`) inside its folder is running, minimized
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
- **New games** are picked up within 30 s of their folder appearing. **Deleted games** keep
  their record and show as *Uninstalled*. Install one again under the same folder name and it
  carries on from its old total.

Sessions are kept in `data\game-sessions.csv`, saved every 30 s like everything else. Play time
before you set this up can't be recovered: Windows doesn't record how long programs ran.

## Settings

Your settings live in `config.json`, which is git-ignored so your local values never get
committed. `config.example.json` is the template, with the defaults below. Any missing key
falls back to its default.

| Key | Default | Meaning |
|---|---|---|
| `CpuIdleWatts` / `CpuMaxWatts` | `25` / `88` | CPU estimate range. Set the max to your CPU's power limit (88 W = Ryzen 5 7500F) |
| `OtherWatts` | `40` | allowance for motherboard, RAM, drives, fans and anything else inside the case |
| `PsuEfficiency` | `0.88` | depends on your PSU's 80 PLUS rating |
| `MonitorWatts` | `0` | monitor power while you're at the PC; `0` leaves the monitor out |
| `IdleMinutes` | `10` | minutes without keyboard/mouse input before the PC counts as idle |
| `SampleSeconds` | `5` | how often to take a reading |
| `Port` | `47800` | dashboard port (needs a restart: run `uninstall.ps1` then `install.ps1`) |
| `Currency` | `""` | shown before amounts, e.g. `"Rs "` |
| `Prices` | `[]` | price history, e.g. `[{ "From": "", "Rate": 8 }, { "From": "2027-04-01", "Rate": 9 }]` |
| `BillCycleStart` | `""` | start date (`yyyy-MM-dd`) of any bill period; empty = calendar months |
| `BillCycleMonths` | `1` | `1` for monthly bills, `2` for bills every two months |
| `Budget` | `0` | budget per bill period for notifications; `0` = off |
| `Co2KgPerKWh` | `0` | grid emission factor; `0` hides CO₂ |
| `GamesFolders` | `[]` | folders your games are installed in, one subfolder per game; `[]` = no game tracking. See [Games](#games-play-time-per-game) |

See [Tuning it for your PC](#tuning-it-for-your-pc) for how to find the right hardware values.
Everything from `MonitorWatts` down (except `SampleSeconds` and `Port`) can also be set from
the dashboard's **Settings** button.

## Tuning it for your PC

The defaults fit one particular build (Ryzen 5 7500F, NVIDIA GPU, a few fans and drives).
For good numbers on your PC, work out these four values.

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
- **AMD / Intel GPU:** not measured yet, so it reads 0 W. As a rough workaround, add your
  GPU's typical draw to `OtherWatts`: idle is around 10-30 W for most desktop cards. HWiNFO
  shows the real value as **GPU Power** / **Total Board Power**. This is a fixed guess and
  won't follow gaming load.
- **Integrated graphics only:** already included in the CPU's power, nothing to add.

### 3. Rest of the system: `OtherWatts`

Add up what's in your PC. These are rough, typical figures:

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
anywhere). Plug the PC into it, then compare its reading with the dashboard's **Wall**
figure, once while idle and once under load:

- Both readings off by about the same number of watts: adjust `OtherWatts`.
- Idle matches but load is off: adjust `CpuMaxWatts`.
- Idle is off but load matches: adjust `CpuIdleWatts`.

Settings reload within about 30 seconds, so you can tweak and watch the dashboard update.

## How the numbers are worked out

Every `SampleSeconds`:

| Part | Where it comes from |
|---|---|
| GPU | measured: board power from the NVIDIA driver (`nvidia-smi`), summed over all NVIDIA GPUs |
| CPU | **estimated**: `idle + (max - idle) x CPU usage %`. Reading real CPU package power needs a kernel driver, which this tool deliberately avoids |
| Rest of system | the fixed `OtherWatts` allowance |
| Monitor | `MonitorWatts` while you're at the PC, 0 while idle |
| Wall | `(CPU + GPU + rest) / PsuEfficiency + monitor`. The PSU loses some power converting it; the monitor has its own plug |

Energy = watts x seconds, added up per day (local date) and per hour. Time the PC spends
asleep isn't counted.

## Your data

Everything stays on your PC in `data\` (git-ignored):

| File | What it is |
|---|---|
| `data\daily.csv` | one row per day: `Date,OnHours,CpuKWh,GpuKWh,WallKWh,IdleHours,IdleKWh,MonitorKWh` |
| `data\hourly.csv` | one row per hour the PC was on: `Date,Hour,WallKWh` (for the hour-of-day chart) |
| `data\game-sessions.csv` | one row per game session: `Game,Start,End,Hours,WallKWh` (only once a game has been played) |
| `data\alerts.txt` | budget alerts already sent, so they aren't repeated |
| `data\logger.log` | start/stop and error messages; at 1 MB it's moved to `logger.old.log` |

The CSV files are saved every 30 s, so if the PC loses power or is shut down at most the
last 30 seconds are lost. Older `daily.csv` files with only the first five columns still load.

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
| `dashboard.html` | the dashboard page; polls `/api/live` for data (and `/api/games` on the Games view) |
| `install.ps1` / `uninstall.ps1` | add/remove the Startup shortcut and start/stop the logger |
| `config.example.json` | settings template (copied to `config.json` on install) |
| `tests\` | tests for `core.ps1` and `games.ps1` (PowerShell) and the dashboard (Node) |
| `.github\workflows\tests.yml` | runs the tests on GitHub for every push and pull request |

### How `logger.ps1` works

- **Single instance:** a named mutex (`Local\PowerUsageLogger`) makes a second copy exit
  straight away, so running `install.ps1` twice is harmless.
- **One thread, one loop:** waits up to 250 ms for a dashboard request, then takes a sample
  or saves if one is due. No background jobs or runspaces.
- **Sampling:** CPU usage comes from the `% Processor Utility` performance counter (the same
  figure Task Manager shows), and GPU power from `nvidia-smi`. A gap of more than
  4 x `SampleSeconds` between samples is treated as sleep and not billed.
- **Idle detection:** Windows' `GetLastInputInfo` gives the time since the last keyboard or
  mouse input in your session. It's a small piece of C# compiled once at startup with
  `Add-Type`; if that fails, idle detection is switched off and logged.
- **Budget alerts:** every save, the logger works out the bill so far and the projection
  (`Get-PeriodStatus` in `core.ps1`, the same rules as the dashboard) and shows a Windows
  toast notification through the WinRT notification API.
- **Games:** at startup and whenever the games folders change, `Get-GameCatalog` lists each
  game's programs. A cheap fingerprint of the folders (each game folder's name and last change)
  is checked every 30 s, with a full rescan every 30 minutes. Every sample, the running
  processes are listed (a few ms), and only those named like a game's program are looked at
  further. Their path comes from `QueryFullProcessImageName` with limited query access,
  which usually works even for programs running as administrator, where PowerShell's own
  `Process.Path` fails.
- **Dashboard server:** `System.Net.HttpListener` on `http://localhost:<Port>/`. Windows
  listens on every network adapter, so the logger checks each request and refuses any that
  doesn't come from this PC (`Request.IsLocal`). Routes: `/` (the page), `/api/live` (JSON:
  current reading, config, last 30 min of samples, daily totals, the last 70 days of hourly
  totals), `/api/games` (folders, installed games, what's running, all sessions) and
  `POST /api/settings` (saves the dashboard's settings to `config.json`).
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

Open http://localhost:47800/ and keep an eye on `data\logger.log` for errors. Press
Ctrl+C to stop, then run `install.ps1` again to go back to background mode.

### Tests

```powershell
powershell -ExecutionPolicy Bypass -File .\tests\core.tests.ps1    # prices, bill periods, CSV, budget
powershell -ExecutionPolicy Bypass -File .\tests\games.tests.ps1   # finding games, running games, sessions
node tests\dashboard.test.mjs                                       # the dashboard's JavaScript (Node 20+)
```

None of them needs anything installed beyond Windows PowerShell and Node. The dashboard tests run
the page's own script against a tiny fake DOM and sample data, so no browser or running
logger is needed. GitHub runs all three on every push and pull request, plus a check that every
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
  `dashboard.html` (for display). Change both together; the tests cover the same cases on
  each side.
- The dashboard has no build step and no external libraries: edit `dashboard.html` and
  reload the page.

### Ideas for contributions

- Measured CPU power where it's available without a kernel driver
- AMD / Intel GPU support
- CSV / PDF export of a bill period from the dashboard

Issues and pull requests are welcome.

## License

[MIT](LICENSE)
