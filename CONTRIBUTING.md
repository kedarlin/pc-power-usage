# Contributing to PC Power Usage

Thanks for helping. PC Power Usage is a small project, and every bug report, idea, test on another PC and pull request makes it more accurate for more people.

By taking part, you agree to follow our [Code of Conduct](CODE_OF_CONDUCT.md).

## Ways to help

- **Report a bug** with the [bug report form](https://github.com/kedarlin/pc-power-usage/issues/new?template=bug_report.yml). Paste the end of `%LocalAppData%\PC Power Usage\data\logger.log`, after checking it for anything personal.
- **Suggest a feature** with the [feature request form](https://github.com/kedarlin/pc-power-usage/issues/new?template=feature_request.yml).
- **Test pull requests on your PC.** Every pull request has a test build attached (see [Test builds](#test-builds)). Trying a change on different hardware and commenting with what you saw is very useful, especially for power readings and game detection.
- **Write code or docs.** Look for issues labelled [`good first issue`](https://github.com/kedarlin/pc-power-usage/labels/good%20first%20issue) or [`help wanted`](https://github.com/kedarlin/pc-power-usage/labels/help%20wanted), or pick one of the [ideas for contributions](README.md#ideas-for-contributions). For anything bigger than a small fix, open an issue first so we can agree on the approach before you spend time on it.

Found a security problem? Don't open a public issue: follow [SECURITY.md](SECURITY.md).

## How the branches work

```
your branch ──PR──► develop ──release PR (maintainer)──► main ──► GitHub release
```

- **`develop`** is where work comes together. Open your pull request against `develop` (it's the default branch, so GitHub picks it for you).
- **`main`** always matches the latest release. Only the maintainer merges into `main`, from `develop`, when a release is ready.

## Getting started

### Prerequisites

- Windows 10 or 11
- Windows PowerShell 5.1 (built into Windows)
- [Node.js 20 or later](https://nodejs.org), for the dashboard tests only
- An NVIDIA graphics card is optional: without `nvidia-smi` the GPU reads 0 W and everything else still works

### Run the logger and the tests

**Keep your own history out of the way.** Your settings and history live in `%LocalAppData%\PC Power Usage\`. Set `PC_POWER_USAGE_DATA_DIR` in your terminal to use another folder while developing, so a test run can't touch them. Only one logger runs at a time, so stop your everyday one first (see [Developing](README.md#developing)).

```powershell
git clone https://github.com/kedarlin/pc-power-usage.git
cd pc-power-usage

# Use a separate folder for settings and history, then run the logger in a visible window
# and open http://localhost:47800/
$env:PC_POWER_USAGE_DATA_DIR = "$env:TEMP\pc-power-usage-dev"
powershell -ExecutionPolicy Bypass -File .\logger.ps1

# The tests
powershell -ExecutionPolicy Bypass -File .\tests\core.tests.ps1
powershell -ExecutionPolicy Bypass -File .\tests\games.tests.ps1
node tests\web.test.mjs
```

The [README](README.md#project-layout) explains how the parts fit together.

## Making a change

1. **Create a branch from `develop`** with a short descriptive name:
   - `feature/monthly-game-costs`
   - `fix/idle-time-after-sleep`
   - `docs/tuning-guide`
2. **Keep it focused.** One feature or fix per pull request is much easier to review and test. Unrelated clean-ups go in their own PR.
3. **Write commit messages that say what changed and why**, in plain words: `Count idle time correctly after sleep`, not `fix stuff`.
4. **Add or update tests.** Logic belongs in `core.ps1`, `games.ps1` or `web\lib.js`, where the tests can reach it, rather than in `logger.ps1` or the dashboard pages.
5. **Run the tests** and try the change with the logger running before opening the PR.
6. **Open the pull request against `develop`** and fill in the template.

### Code style

- **Target Windows PowerShell 5.1**, not just PowerShell 7. It's what every Windows PC has.
- **Keep `.ps1` files plain ASCII.** PowerShell 5.1 reads files without a byte-order mark using the old ANSI code page, so characters like `–` can break a script. The tests check this.
- **Numbers use the invariant culture** (`.` as the decimal point), whatever the Windows region setting is.
- Follow the existing code, and read the notes under [Developing](README.md#developing) before changing the logger.
- Comments explain **why**, not what the next line does.
- Text people see is plain, friendly English for people who aren't technical: "Your bill so far" rather than "Accumulated cost".
- Keep the logger light. It runs all day in the background, so measure anything that adds work to each sample.

### Offline and private

The app collects nothing and sends nothing. Please keep it that way:

- **No internet connections.** No telemetry, analytics, web fonts or CDNs, and the dashboard only talks to the logger on this PC. A feature that needs the internet must be agreed in an issue first, must only run when the user asks for it, and must be listed in the README's privacy section.
- **No personal details** (user names, folder paths, serial numbers) in code, tests, logs, screenshots or PR descriptions. Use made-up values in tests.
- **Game tracking only looks at games.** It must never record anything about other programs.

### Your data comes first

People keep months of history in `%LocalAppData%\PC Power Usage\data\`. Changes must never lose or damage it:

- Save files through the existing safe-save helpers, so a crash can't leave a half-written file.
- Files written by older versions must keep loading. Add a test with the old format when you change one.
- Never delete or overwrite a user's `data\` files or `config.json`. If a change has to move or convert them, keep the originals.
- A change to a data file format or a setting is `breaking` unless older versions keep working with it.

## Pull requests

- **Target `develop`.** PRs into `main` are for releases only, and only the maintainer opens them.
- **Labels and an assignee.** Every PR needs at least one label (`feature`, `fix`, `docs`, `ui`, `performance`, `hardware-support`, `chore` or `breaking`) and an assignee before it can merge. GitHub only lets people with write access set these, so a maintainer adds them when reviewing. Until then the "Labels, assignee and target branch" check shows as failed: that's expected, and you don't need to do anything. If you have write access, add them yourself.
- **A code owner must approve** before merging. Reviews are requested automatically.
- **The Build and test check must pass.**
- **Resolve every review conversation** before merging.
- **Don't change the version number.** The maintainer sets it in the release PR, so parallel PRs don't conflict.

### Test builds

Every pull request gets a test build: the **Build and test** check publishes the desktop app as a portable folder.

- **Where to find it:** a comment on the PR links to it (for PRs from branches in this repository). You can also open **Checks → Build and test → Summary → Artifacts**.
- **To try it:** download the zip, unzip it and run `PowerUsage.exe`. You need to be signed in to GitHub to download it, and builds are kept for 14 days.
- **Your data:** a test build uses your real settings and history. To try it without touching them, set `PC_POWER_USAGE_DATA_DIR` to another folder in a terminal and start `PowerUsage.exe` from there.

A test build is for trying a change, not for everyday use: it doesn't update itself.

## Releases

PC Power Usage uses [semantic versioning](https://semver.org): `MAJOR.MINOR.PATCH`.

| Change | Bump | Example |
| --- | --- | --- |
| Bug fixes only | Patch | 1.0.0 → 1.0.1 |
| New features, nothing breaks | Minor | 1.0.1 → 1.1.0 |
| Breaks existing setups, settings or data files | Major | 1.1.0 → 2.0.0 |

Releases are made by the maintainer:

1. Open a PR from `develop` into `main`.
2. In that PR, raise `<Version>` in `Directory.Build.props`. The **Version bump** check fails until it's higher than main's.
3. Merge it. The **Release** workflow runs the tests, builds the installer, portable zip and update packages, and attaches them to a draft release `v<version>` with notes grouped by PR label.
4. On the [Releases page](https://github.com/kedarlin/pc-power-usage/releases), check the draft's notes, then click **Publish release**. Installed copies only see a release once it's published, through **Check for updates**.

If the Release workflow fails, fix the cause and run it again from the Actions tab (Release → Run workflow, on `main`).

## License

PC Power Usage is licensed under the [MIT License](LICENSE). By contributing, you agree that your contributions are licensed under the same terms.
