# PC power usage logger

A small Windows tool that estimates how much electricity your PC uses and how much it costs,
with a live dashboard in your browser at **http://localhost:47800/**.

- Runs quietly in the background from logon, with no admin rights and nothing to install
  beyond what ships with Windows.
- Keeps daily totals (hours on, CPU / GPU / wall kWh) in a plain CSV you can open in Excel.
- Shows live watts, a 30-minute chart and per-day history, plus cost if you set a price.

> It's an **estimate**. GPU power is measured by the NVIDIA driver; CPU and the rest of the
> system are modelled. For exact figures use a plug-in wall power meter, which is also
> the best way to tune the settings below.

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

Then edit `config.json` for your hardware and electricity price (see [Settings](#settings)
and [Tuning it for your PC](#tuning-it-for-your-pc)).
Changes are picked up within about 30 seconds.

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
| `PricePerKWh` / `Currency` | `0` / `""` | set these to see costs, e.g. `8` and `"Rs "` |
| `CpuIdleWatts` / `CpuMaxWatts` | `25` / `88` | CPU estimate range. Set the max to your CPU's power limit (88 W = Ryzen 5 7500F) |
| `OtherWatts` | `40` | allowance for motherboard, RAM, drives, fans and anything else inside the case |
| `PsuEfficiency` | `0.88` | depends on your PSU's 80 PLUS rating |

See [Tuning it for your PC](#tuning-it-for-your-pc) for how to find the right values.
| `SampleSeconds` | `5` | how often to take a reading |
| `Port` | `47800` | dashboard port (needs a restart: run `uninstall.ps1` then `install.ps1`) |

Cost is calculated from the current price for all past days, so changing the price
updates the whole history.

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
- **Dashboard server:** `System.Net.HttpListener` on `http://localhost:<Port>/`, reachable
  from this PC only. Routes: `/` (the page) and `/api/live` (JSON: current reading,
  config, last 30 min of samples, all daily totals).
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
