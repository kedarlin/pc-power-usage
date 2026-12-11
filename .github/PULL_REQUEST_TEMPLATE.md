<!--
Thanks for contributing! Pull requests go into `develop` (see CONTRIBUTING.md).
Fill in each section; delete hints that don't apply.
-->

## What this changes

<!-- What does this PR do, and why? Link the issue it fixes: "Closes #123". -->

## Type of change

<!-- Tick one or more. A maintainer adds the matching labels when reviewing (or add them yourself if you have write access). -->

- [ ] `feature`: new functionality
- [ ] `fix`: bug fix
- [ ] `ui`: look or layout only
- [ ] `performance`: lighter on CPU, memory or disk
- [ ] `hardware-support`: new or better CPU, GPU or power sensor support
- [ ] `docs`: documentation only
- [ ] `chore`: build, CI, dependencies, clean-up
- [ ] `breaking`: changes existing behavior, settings or data files

## How I tested it

<!--
What did you try, and on what PC? Example:
"Windows 11, Ryzen 7 5800X, RTX 3070. Ran the logger for an hour with a game open, checked the
Overview and Games pages, and compared the watts with a plug-in power meter."
Model names are fine. No serial numbers, user names or personal details, please.
-->

## Screenshots

<!-- For changes people can see on the dashboard. -->

## Checklist

- [ ] The PR targets `develop`
- [ ] The tests pass (`tests\core.tests.ps1`, `tests\games.tests.ps1` and `node tests\web.test.mjs`), and I added tests for new logic
- [ ] I ran the logger and tried the change on the dashboard
- [ ] `.ps1` files stay plain ASCII and work in Windows PowerShell 5.1
- [ ] Nothing new goes online: no internet requests, web fonts, CDNs, analytics or telemetry
- [ ] Existing `data\` files and `config.json` still load, and nothing is deleted or overwritten
- [ ] No personal details (user names, folder paths, serial numbers) in code, logs, screenshots or this description
- [ ] The README is updated if behavior changed
- [ ] I didn't change the version number (the maintainer does that when releasing)
