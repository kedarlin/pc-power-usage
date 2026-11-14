# PC power usage logger

A small Windows tool that estimates how much electricity your PC uses and how much it costs,
with a live dashboard in your browser at **http://localhost:47800/**.

- Runs quietly in the background from logon, with no admin rights and nothing to install
  beyond what ships with Windows.
- Keeps daily totals (hours on, CPU / GPU / wall kWh) in a plain CSV you can open in Excel.
- Shows live watts, a 30-minute chart and per-day history.
- Set your electricity price and the dashboard shows your **bill building up live** for your
  real billing period (monthly or every 2 months), with a projection for the whole period.

> It's an **estimate**. GPU power is measured by the NVIDIA driver; CPU and the rest of the
> system are modelled. For exact figures use a plug-in wall power meter, which is also
> the best way to tune the settings below.

## Privacy: fully offline

- **Nothing leaves your PC.** The logger makes no internet connections: no accounts,
  no telemetry or analytics, no update checks. It works the same with the network unplugged.
- **The dashboard loads nothing from outside.** No web fonts, CDNs or tracking scripts. The
  page only talks to the logger on your own machine.
- **Your data stays in this folder**: `data\` (daily totals and log) and `config.json` (your
  settings and prices). Both are git-ignored, so they can't be committed or pushed by accident.
- **No admin rights or drivers.** It reads Windows' own performance counters and the NVIDIA
  driver's `nvidia-smi` tool. Nothing is installed at system level.
- **Other devices can't reach the dashboard by default.** The server only answers requests
  addressed to `localhost`, and Windows Firewall blocks incoming connections to its port
  unless you add a rule to allow it. Don't add one: the dashboard has no login.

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

- click **Settings** on the dashboard to enter your electricity price and bill period
  (see [Your electricity bill](#your-electricity-bill)),
- edit `config.json` for your hardware (see [Settings](#settings) and
  [Tuning it for your PC](#tuning-it-for-your-pc)). Changes are picked up within about 30 seconds.

To stop it and remove it from logon (your recorded data is kept):

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
```

The logger only runs while you're logged in.

## Settings

Your settings live in `config.json`, which is git-ignored so your local values never get
committed. `config.example.json` is the template, with the defaults below. Any missing key
falls back to its default.

| Key | Default | Meaning |
|---|---|---|
| `CpuIdleWatts` / `CpuMaxWatts` | `25` / `88` | CPU estimate range. Set the max to your CPU's power limit (88 W = Ryzen 5 7500F) |
| `OtherWatts` | `40` | allowance for motherboard, RAM, drives, fans and anything else inside the case |
| `PsuEfficiency` | `0.88` | depends on your PSU's 80 PLUS rating |
| `SampleSeconds` | `5` | how often to take a reading |
| `Port` | `47800` | dashboard port (needs a restart: run `uninstall.ps1` then `install.ps1`) |
| `Currency` | `""` | shown before amounts, e.g. `"Rs "` |
| `Prices` | `[]` | price history, e.g. `[{ "From": "", "Rate": 8 }, { "From": "2027-04-01", "Rate": 9 }]` |
| `BillCycleStart` | `""` | start date (`yyyy-MM-dd`) of any bill period; empty = calendar months |
| `BillCycleMonths` | `1` | `1` for monthly bills, `2` for bills every two months |

See [Tuning it for your PC](#tuning-it-for-your-pc) for how to find the right hardware values.
The last four are easiest to set from the dashboard's **Settings** button.

## Your electricity bill

Click **Settings** on the dashboard and enter:

- **Price per kWh** (one "unit" on an electricity bill). If your tariff has slabs, use the
  rate of the **highest slab** your home reaches. The PC's units come on top of everything
  else in the house, so that's the rate they're actually charged at. Leave out fixed charges,
  which you'd pay anyway.
- **Bill period:** the start date of any bill (e.g. the last meter-reading date) and whether
  you're billed every month or every 2 months. Leave the date empty for calendar months.

The dashboard then shows the bill building up live: cost so far this period, a projected
bill for the whole period, and what the PC costs per hour right now. The history table
gives one row per bill period.

**Price changes don't rewrite history.** When your tariff changes, add the new price from the
date it starts: each day is costed at the price that applied on that day. The first price
also covers any days logged before it.

A start day that a month doesn't have (e.g. the 31st) falls on the last day of that month.
Days are counted from midnight, so a period can be off from your meter reading by a few
hours, which makes little difference to the total.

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
"<model> power consumption" or check the datasheet. Not included: the monitor,
speakers, or anything with its own power plug.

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
| Wall | `(CPU + GPU + rest) / PsuEfficiency`, since the PSU loses some power converting it |

Energy = watts x seconds, added up per day (local date). Time the PC spends asleep isn't
counted. The monitor isn't included.

## Your data

Everything stays on your PC in `data\` (git-ignored):

| File | What it is |
|---|---|
| `data\daily.csv` | one row per day: `Date,OnHours,CpuKWh,GpuKWh,WallKWh`. Saved every 30 s |
| `data\logger.log` | start/stop and error messages (cleared when it passes 1 MB) |

If the PC loses power or is shut down, at most the last 30 seconds are lost. Saving writes
`daily.csv.tmp` first and then swaps it in, so a crash can't leave a half-written CSV.
If `daily.csv` is open in Excel the save is retried until it's closed.

## Project layout

| File | What it is |
|---|---|
| `logger.ps1` | the background logger **and** the dashboard web server, in one process |
| `dashboard.html` | the dashboard page; polls `/api/live` for data |
| `install.ps1` / `uninstall.ps1` | add/remove the Startup shortcut and start/stop the logger |
| `config.example.json` | settings template (copied to `config.json` on install) |

### How `logger.ps1` works

- **Single instance:** a named mutex (`Local\PowerUsageLogger`) makes a second copy exit
  straight away, so running `install.ps1` twice is harmless.
- **One thread, one loop:** waits up to 250 ms for a dashboard request, then takes a sample
  or saves if one is due. No background jobs or runspaces.
- **Sampling:** CPU usage comes from the `% Processor Utility` performance counter (the same
  figure Task Manager shows), and GPU power from `nvidia-smi`. A gap of more than
  4 x `SampleSeconds` between samples is treated as sleep and not billed.
- **Dashboard server:** `System.Net.HttpListener` on `http://localhost:<Port>/`. Windows
  listens on all network adapters but only passes on requests addressed to `localhost`, and
  the firewall blocks other devices by default (see [Privacy](#privacy-fully-offline)). Routes: `/` (the page), `/api/live` (JSON: current reading,
  config, last 30 min of samples, all daily totals) and `POST /api/settings` (saves price,
  currency and bill period to `config.json`).
- **Why the settings endpoint is picky:** "localhost only" doesn't stop *other websites* open
  in your browser from sending requests to `localhost`. So `/api/settings` only accepts a JSON
  body (another site can't send that without the server's permission, which it never gives)
  and rejects requests whose `Origin` header isn't the dashboard itself.
- **Costs are worked out in the dashboard**, not the logger: `daily.csv` only stores energy,
  and the page applies each day's price and groups days into bill periods.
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

Things to keep in mind:

- **Target Windows PowerShell 5.1**, not just PowerShell 7. It's what every Windows PC has.
- **Numbers use the invariant culture** (`.` as the decimal point) whatever the Windows
  region setting is. Use the `Num` helper / `$Inv` when formatting or parsing.
- **Passing `$null` to a .NET method's string parameter sends `""`, not null.** Use
  `[NullString]::Value` when you need a real null (this once broke saving entirely; see
  `Save-Days`).
- The dashboard has no build step and no external libraries: edit `dashboard.html` and
  reload the page.

### Ideas for contributions

- Measured CPU power where it's available without a kernel driver
- AMD / Intel GPU support
- Export or monthly summaries on the dashboard

Issues and pull requests are welcome.
