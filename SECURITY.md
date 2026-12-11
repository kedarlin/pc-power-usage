# Security policy

## Supported versions

Security fixes go into the latest release. Please update to it before reporting.

| Version | Supported |
| --- | --- |
| Latest release (or the latest `main`, if you run from a git checkout) | Yes |
| Older releases | No |

## Reporting a vulnerability

**Please don't open a public issue for security problems.** Report them privately instead:

1. Open the repository's [Security tab](https://github.com/kedarlin/pc-power-usage/security).
2. Choose **Report a vulnerability** and describe the problem, how to reproduce it, and what an attacker could do with it.

You'll get a reply within 7 days. Once a fix is released, we'll credit you in the release notes, unless you'd rather stay anonymous.

## What's in scope

PC Power Usage runs on your own PC, and some of its parts are sensitive:

- **It runs a local web server** for the dashboard on `http://localhost:47800/` (the port is set in `config.json`). It refuses requests that don't come from this PC, and settings changes must come from the dashboard page itself.
- **The dashboard can change settings**, which the logger writes to `config.json`.
- **It starts at every sign-in** from a shortcut in your Startup folder, with no admin rights.
- **It reads information about your PC**: Windows performance counters, the time since your last keyboard or mouse input, the NVIDIA driver's `nvidia-smi` tool, and the game lists that launchers keep on this PC (files and registry entries).
- **It records your usage** in `%LocalAppData%\PC Power Usage\` and keeps it on this PC only.
- **The desktop app updates itself** from this repository's GitHub releases, only when you choose **Check for updates**.

Problems such as another program or a web page being able to read your data or change your settings through the dashboard, data leaving the PC, an update being tampered with, or the logger running something it shouldn't are all in scope.
