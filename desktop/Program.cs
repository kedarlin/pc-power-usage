using System.Diagnostics;
using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Velopack;
using Velopack.Sources;

internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        // Must run first: the installer and updater start the exe with special arguments, handled
        // here before any window opens. Before an update or uninstall, the logger stops the clean
        // way (saving today's totals): it runs from the app folder, which Windows won't let the
        // updater replace or remove while it's in use. Uninstalling also removes the sign-in
        // shortcut. Settings and history are elsewhere, so they're kept.
        VelopackApp.Build()
            .OnBeforeUpdateFastCallback(_ => DesktopApp.StopLoggerAsync().GetAwaiter().GetResult())
            .OnBeforeUninstallFastCallback(_ =>
            {
                DesktopApp.StopLoggerAsync().GetAwaiter().GetResult();
                DesktopApp.RemoveStartupShortcutFor(Application.ExecutablePath);
            })
            .Run();

        ApplicationConfiguration.Initialize();
        using var showWindow = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\PowerUsageDesktopShow");
        using var instance = new Mutex(true, @"Local\PowerUsageDesktop", out bool firstInstance);
        bool fromStartup = args.Contains("--startup");
        if (!firstInstance)
        {
            if (!fromStartup)
                showWindow.Set();
            return;
        }

        int rootOption = Array.IndexOf(args, "--root");
        string root = rootOption >= 0 && rootOption + 1 < args.Length
            ? Path.GetFullPath(args[rootOption + 1])
            : AppContext.BaseDirectory;

        try
        {
            using var app = new DesktopApp(root, fromStartup, showWindow);
            Application.Run(app);
        }
        catch (Exception error)
        {
            MessageBox.Show(error.Message, "PC Power Usage", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }
}

internal sealed class DesktopApp : ApplicationContext
{
    private const string AppName = "PC Power Usage";
    private const string LoggerMutex = @"Local\PowerUsageLogger";
    private const string LoggerStop = @"Local\PowerUsageLoggerStop";
    private const string RepoUrl = "https://github.com/kedarlin/pc-power-usage";
    private static readonly string shortcutPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.Startup), "Power Usage Logger.lnk");
    private readonly string root;
    private readonly string arguments;
    private readonly Uri dashboard;
    private readonly Form window = new();
    private readonly WebView2 browser = new() { Dock = DockStyle.Fill, Visible = false };
    private readonly Label status = new() { Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleCenter };
    private readonly ContextMenuStrip trayMenu = new();
    private readonly Icon? windowIcon;
    private readonly Icon? trayIcon;
    private readonly NotifyIcon tray;
    // The live reading at the bottom of the tray menu, refreshed while the menu is open.
    private readonly ToolStripLabel nowItem = new("Now: …");
    private readonly System.Windows.Forms.Timer nowTimer = new() { Interval = 2000 };
    private readonly HttpClient localClient = new() { Timeout = TimeSpan.FromSeconds(1) };
    private readonly System.Windows.Forms.Timer activationTimer = new() { Interval = 250 };
    private bool allowClose;
    private bool exiting;
    private bool dashboardStarted;
    private bool trayHintShown;
    private bool checkingForUpdates;
    private bool readingNow;
    private Process? loggerLaunch;
    // What closing the window does; see CloseActions. Kept in app.json in the data folder.
    private string closeAction;
    private readonly ToolStripMenuItem exitItem = new();
    // Only with "keep tracking after Exit": a way to stop tracking without changing the choice.
    private readonly ToolStripMenuItem stopItem = new("Stop tracking and exit");
    private readonly ToolStripMenuItem closeMenu = new("When I close the window");

    // The three choices for closing the window, with their tray menu wording:
    //  background: the window goes to the tray; Exit closes the app and the logger keeps running.
    //  tray:       the window goes to the tray; Exit stops tracking too. The default.
    //  quit:       closing the window stops tracking and closes the app.
    internal static readonly (string Id, string Name)[] CloseActions =
    {
        ("background", "Go to the tray, and keep tracking after Exit"),
        ("tray", "Go to the tray, and stop tracking on Exit"),
        ("quit", "Quit and stop tracking"),
    };
    private const string DefaultCloseAction = "tray";
    private static string AppSettingsPath => Path.Combine(DataHome, "app.json");

    public DesktopApp(string root, bool fromStartup, EventWaitHandle showWindow)
    {
        this.root = root;
        arguments = $"--startup --root \"{Path.TrimEndingDirectorySeparator(root)}\"";
        // The logger creates config.json in the data folder on its first run, copying the one that
        // older versions kept beside the scripts. The app only reads it: creating one here would
        // stop the logger bringing over the user's own settings.
        dashboard = new Uri($"http://localhost:{ReadPort(Path.Combine(DataHome, "config.json"), Path.Combine(root, "config.json"))}/");

        // Carry over the sign-in shortcut that install.ps1 made for this same folder, so it starts
        // the app instead of the bare logger. A shortcut for any other copy is left alone: taking
        // it over would quietly move future logging into this copy's data folder.
        if (ReadStartupShortcut() is { } existing && IsLoggerShortcutForThisRoot(existing))
            SetStartup(true);

        window.Text = AppName;
        windowIcon = Icon.ExtractIcon(Application.ExecutablePath, 0, smallIcon: false);
        trayIcon = Icon.ExtractIcon(Application.ExecutablePath, 0, smallIcon: true);
        window.Icon = windowIcon ?? SystemIcons.Application;
        window.StartPosition = FormStartPosition.CenterScreen;
        window.ClientSize = new Size(1180, 760);
        window.MinimumSize = new Size(640, 440);
        // Closing the window hides it to the tray, unless the user chose "Quit and stop tracking"
        // (Settings > App, or the tray menu). Windows shutting down or signing out isn't held up.
        closeAction = ReadCloseAction();
        window.FormClosing += async (_, e) =>
        {
            if (allowClose || e.CloseReason != CloseReason.UserClosing)
                return;
            e.Cancel = true;
            if (closeAction == "quit")
                await ExitAsync(stopTracking: true);
            else
                HideToTray();
        };

        // The window is just the dashboard. Launch at sign-in and Check for updates are on its
        // Settings page (the App tab), which asks this app through WebView2 messages.
        window.Controls.Add(browser);
        window.Controls.Add(status);

        // Clicking the tray icon opens the window, so the menu only needs what a click can't do.
        foreach (var (id, name) in CloseActions)
        {
            var item = new ToolStripMenuItem(name) { Tag = id };
            item.Click += (_, _) => SetCloseAction(id);
            closeMenu.DropDownItems.Add(item);
        }
        trayMenu.Items.Add(closeMenu);
        exitItem.Click += async (_, _) => await ExitAsync(stopTracking: closeAction != "background");
        trayMenu.Items.Add(exitItem);
        stopItem.Click += async (_, _) => await ExitAsync(stopTracking: true);
        trayMenu.Items.Add(stopItem);
        trayMenu.Items.Add(new ToolStripSeparator());
        ShowCloseAction();
        nowItem.Font = new Font(trayMenu.Font, FontStyle.Bold);
        trayMenu.Items.Add(nowItem);
        trayMenu.Opening += async (_, _) =>
        {
            nowTimer.Start();
            await ReadNowAsync();
        };
        trayMenu.Closed += (_, _) => nowTimer.Stop();
        nowTimer.Tick += async (_, _) => await ReadNowAsync();

        StartLogger();
        tray = new NotifyIcon
        {
            Icon = trayIcon ?? window.Icon,
            Text = $"{AppName} {Version}",
            ContextMenuStrip = trayMenu,
            Visible = true
        };
        tray.MouseClick += (_, e) =>
        {
            if (e.Button == MouseButtons.Left)
                OpenWindow();
        };
        activationTimer.Tick += (_, _) =>
        {
            if (showWindow.WaitOne(0))
                OpenWindow();
        };
        activationTimer.Start();
        if (!fromStartup)
            OpenWindow();
    }

    // From Directory.Build.props, e.g. "1.0.0", or "1.0.0-pr.9.41" for a test build. .NET adds the
    // commit after a '+', which people don't need to see.
    internal static string Version => Application.ProductVersion.Split('+')[0];

    // Where settings (config.json), history (data\) and the window's browser profile live: outside
    // the app folder, so updating or reinstalling the app never touches them. Matches Get-DataHome
    // in core.ps1. The installer puts the app in %LocalAppData%\PCPowerUsage, a different folder.
    internal static string DataHome =>
        Environment.GetEnvironmentVariable("PC_POWER_USAGE_DATA_DIR") is { Length: > 0 } custom
            ? Path.GetFullPath(custom)
            : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PC Power Usage");

    private static int ReadPort(params string[] paths)
    {
        foreach (string path in paths)
        {
            try
            {
                if (!File.Exists(path))
                    continue;
                using var config = JsonDocument.Parse(File.ReadAllText(path));
                if (config.RootElement.ValueKind != JsonValueKind.Object)
                    continue;
                foreach (var property in config.RootElement.EnumerateObject())
                {
                    if (property.Name.Equals("Port", StringComparison.OrdinalIgnoreCase)
                        && int.TryParse(property.Value.ToString(), out int port)
                        && port is > 0 and <= 65535)
                        return port;
                }
            }
            catch (Exception error) when (error is JsonException or IOException or UnauthorizedAccessException) { }
        }
        return 47800;
    }

    private void StartLogger()
    {
        if (LoggerIsRunning())
            return;
        var info = new ProcessStartInfo
        {
            FileName = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe"),
            WorkingDirectory = root,
            UseShellExecute = false,
            CreateNoWindow = true
        };
        foreach (string argument in new[] { "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", Path.Combine(root, "logger.ps1") })
            info.ArgumentList.Add(argument);
        loggerLaunch = Process.Start(info);
    }

    private async void OpenWindow()
    {
        if (exiting)
            return;
        window.Show();
        if (window.WindowState == FormWindowState.Minimized)
            window.WindowState = FormWindowState.Normal;
        window.Activate();
        if (dashboardStarted)
            return;

        dashboardStarted = true;
        status.Text = "Opening the power dashboard…";
        try
        {
            using var client = new HttpClient { Timeout = TimeSpan.FromSeconds(1) };
            var ready = false;
            for (int attempt = 0; attempt < 45 && !exiting; attempt++)
            {
                try
                {
                    using var response = await client.GetAsync(new Uri(dashboard, "api/live"));
                    if (response.IsSuccessStatusCode)
                    {
                        ready = true;
                        break;
                    }
                }
                catch (HttpRequestException) { }
                catch (TaskCanceledException) { }
                await Task.Delay(500);
            }
            if (exiting || window.IsDisposed)
            {
                dashboardStarted = false;
                return;
            }
            if (!ready)
                throw new InvalidOperationException(
                    $"The local dashboard did not respond. Check {Path.Combine(DataHome, "data", "logger.log")} for details.");

            string profile = Path.Combine(DataHome, "WebView2");
            var environment = await CoreWebView2Environment.CreateAsync(userDataFolder: profile);
            if (exiting || window.IsDisposed)
            {
                dashboardStarted = false;
                return;
            }
            await browser.EnsureCoreWebView2Async(environment);
            if (exiting || window.IsDisposed)
            {
                dashboardStarted = false;
                return;
            }
            browser.CoreWebView2.Settings.AreDevToolsEnabled = false;
            // SmartScreen would send page addresses to Microsoft. The window only ever shows the
            // dashboard on this PC, so there's nothing to check and the app stays offline.
            browser.CoreWebView2.Settings.IsReputationCheckingRequired = false;
            browser.CoreWebView2.NavigationStarting += (_, e) =>
            {
                e.Cancel = !Uri.TryCreate(e.Uri, UriKind.Absolute, out var target)
                    || target.Scheme != dashboard.Scheme || target.Authority != dashboard.Authority;
            };
            browser.CoreWebView2.WebMessageReceived += async (_, e) => await OnPageMessageAsync(e);
            browser.Source = dashboard;
            status.Visible = false;
            browser.Visible = true;
        }
        catch (Exception error)
        {
            dashboardStarted = false;
            if (!window.IsDisposed && !exiting)
                status.Text = error is WebView2RuntimeNotFoundException
                    ? "Install Microsoft Edge WebView2 Runtime to open the dashboard."
                    : error.Message;
        }
    }

    private void HideToTray()
    {
        window.Hide();
        if (trayHintShown)
            return;
        trayHintShown = true;
        tray.ShowBalloonTip(5000, AppName,
            "Still tracking in the background. Click this icon to open the dashboard, or right-click it for more.",
            ToolTipIcon.Info);
    }

    // app.json: { "CloseAction": "background" | "tray" | "quit" }. Anything else, or no file, is the default.
    private static string ReadCloseAction()
    {
        try
        {
            if (File.Exists(AppSettingsPath))
            {
                using var json = JsonDocument.Parse(File.ReadAllText(AppSettingsPath));
                if (json.RootElement.ValueKind == JsonValueKind.Object
                    && json.RootElement.TryGetProperty("CloseAction", out var value)
                    && value.ValueKind == JsonValueKind.String
                    && Array.Exists(CloseActions, a => a.Id == value.GetString()))
                    return value.GetString()!;
            }
        }
        catch (Exception error) when (error is JsonException or IOException or UnauthorizedAccessException) { }
        return DefaultCloseAction;
    }

    // Saves the choice (a .tmp file swapped in, so a crash can't leave half a file) and updates the
    // tray menu. Returns an error message for the Settings page, or null.
    private string? SetCloseAction(string id)
    {
        if (!Array.Exists(CloseActions, a => a.Id == id))
            return "Unknown choice for closing the window.";
        try
        {
            Directory.CreateDirectory(DataHome);
            string tmp = AppSettingsPath + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(new { CloseAction = id }, new JsonSerializerOptions { WriteIndented = true }));
            File.Move(tmp, AppSettingsPath, overwrite: true);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            return $"Couldn't save the choice: {error.Message}";
        }
        closeAction = id;
        ShowCloseAction();
        PostAppState();
        return null;
    }

    // Ticks the chosen item in the tray's "When I close the window" menu, and names what Exit does.
    private void ShowCloseAction()
    {
        foreach (ToolStripMenuItem item in closeMenu.DropDownItems)
            item.Checked = (string)item.Tag! == closeAction;
        exitItem.Text = closeAction == "background" ? "Exit (tracking keeps running)" : "Exit and stop tracking";
        stopItem.Visible = closeAction == "background";
    }

    // Reads the logger's latest reading for the tray menu. /api/now is a few dozen bytes, unlike
    // /api/live, and it's only asked for while the menu is open.
    private async Task ReadNowAsync()
    {
        if (readingNow || exiting)
            return;
        readingNow = true;
        try
        {
            using var response = await localClient.GetAsync(new Uri(dashboard, "api/now"));
            response.EnsureSuccessStatusCode();
            using var now = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
            if (now.RootElement.ValueKind != JsonValueKind.Object)
            {
                nowItem.Text = "Now: waiting for the first reading";
                return;
            }
            double Watts(string name) =>
                now.RootElement.TryGetProperty(name, out var value) && value.TryGetDouble(out double w) ? w : 0;
            nowItem.Text = $"Now: {Watts("wallW"):0} W   (CPU {Watts("cpuW"):0} W · GPU {Watts("gpuW"):0} W)";
        }
        catch (Exception error) when (error is HttpRequestException or TaskCanceledException or JsonException)
        {
            nowItem.Text = "Now: the logger isn't answering";
        }
        finally
        {
            readingNow = false;
        }
    }

    // Messages from the dashboard's Settings page (App tab). Only the dashboard can be open in the
    // window, but the sender is checked anyway: these change the sign-in shortcut.
    private async Task OnPageMessageAsync(CoreWebView2WebMessageReceivedEventArgs e)
    {
        if (!Uri.TryCreate(e.Source, UriKind.Absolute, out var source)
            || source.Scheme != dashboard.Scheme || source.Authority != dashboard.Authority)
            return;
        string? type = null;
        string? value = null;
        bool on = false;
        try
        {
            using var message = JsonDocument.Parse(e.WebMessageAsJson);
            if (message.RootElement.ValueKind == JsonValueKind.Object)
            {
                if (message.RootElement.TryGetProperty("type", out var t) && t.ValueKind == JsonValueKind.String)
                    type = t.GetString();
                on = message.RootElement.TryGetProperty("on", out var o) && o.ValueKind == JsonValueKind.True;
                if (message.RootElement.TryGetProperty("value", out var v) && v.ValueKind == JsonValueKind.String)
                    value = v.GetString();
            }
        }
        catch (JsonException)
        {
            return;
        }

        string? error = null;
        switch (type)
        {
            case "getApp":
                break;
            case "setStartAtSignIn":
                try
                {
                    // On only for this copy: turning it off never removes another copy's shortcut.
                    if (on != StartsThisCopyAtSignIn())
                        SetStartup(on);
                }
                catch (Exception failure)
                {
                    error = $"Couldn't change Launch at sign-in: {failure.Message}";
                }
                break;
            case "setCloseAction":
                error = SetCloseAction(value ?? "");
                break;
            case "checkForUpdates":
                PostAppState(checking: true);
                await CheckForUpdatesAsync();
                break;
            default:
                return;
        }
        PostAppState(error: error);
    }

    // Tells the Settings page the app's state:
    // { type: "app", version, startAtSignIn, closeAction, checking, error }.
    private void PostAppState(bool checking = false, string? error = null)
    {
        if (exiting || window.IsDisposed || browser.CoreWebView2 is null)
            return;
        browser.CoreWebView2.PostWebMessageAsJson(JsonSerializer.Serialize(new
        {
            type = "app",
            version = Version,
            startAtSignIn = StartsThisCopyAtSignIn(),
            closeAction,
            checking = checking || checkingForUpdates,
            error
        }));
    }

    private sealed record StartupShortcut(string TargetPath, string Arguments);

    private static StartupShortcut? ReadStartupShortcut()
    {
        if (!File.Exists(shortcutPath))
            return null;
        try
        {
            dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell", throwOnError: true)!)!;
            dynamic shortcut = shell.CreateShortcut(shortcutPath);
            return new StartupShortcut((string)shortcut.TargetPath ?? "", (string)shortcut.Arguments ?? "");
        }
        catch (Exception)
        {
            return null;
        }
    }

    // The shortcut install.ps1 makes: Windows PowerShell running logger.ps1 from this folder.
    private bool IsLoggerShortcutForThisRoot(StartupShortcut shortcut) =>
        Path.GetFileName(shortcut.TargetPath).Equals("powershell.exe", StringComparison.OrdinalIgnoreCase)
        && shortcut.Arguments.Contains(Path.Combine(Path.TrimEndingDirectorySeparator(root), "logger.ps1"),
            StringComparison.OrdinalIgnoreCase);

    private bool IsAppShortcutForThisRoot(StartupShortcut shortcut) =>
        shortcut.TargetPath.Length > 0
        && string.Equals(Path.GetFullPath(shortcut.TargetPath), Application.ExecutablePath, StringComparison.OrdinalIgnoreCase)
        && string.Equals(shortcut.Arguments.Trim(), arguments, StringComparison.OrdinalIgnoreCase);

    // On only when the shortcut starts this copy, so the toggle never claims or removes a
    // shortcut that belongs to another copy or to the browser-only setup elsewhere.
    private bool StartsThisCopyAtSignIn() =>
        ReadStartupShortcut() is { } shortcut
        && (IsAppShortcutForThisRoot(shortcut) || IsLoggerShortcutForThisRoot(shortcut));

    private void SetStartup(bool enabled)
    {
        if (!enabled)
        {
            File.Delete(shortcutPath);
            return;
        }

        Directory.CreateDirectory(Path.GetDirectoryName(shortcutPath)!);
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell", throwOnError: true)!)!;
        dynamic shortcut = shell.CreateShortcut(shortcutPath);
        shortcut.TargetPath = Application.ExecutablePath;
        shortcut.Arguments = arguments;
        shortcut.WorkingDirectory = root;
        shortcut.Description = "PC Power Usage monitoring";
        shortcut.Save();
    }

    private static bool LoggerIsRunning()
    {
        if (!Mutex.TryOpenExisting(LoggerMutex, out var logger))
            return false;
        using (logger)
        {
            try
            {
                if (!logger.WaitOne(0))
                    return true;
            }
            catch (AbandonedMutexException) { }
            logger.ReleaseMutex();
            return false;
        }
    }

    // Closes the app. With stopTracking the logger is stopped first (it saves today's totals);
    // without it the logger keeps running on its own, and opening the app again picks it up.
    private async Task ExitAsync(bool stopTracking)
    {
        if (exiting)
            return;
        exiting = true;
        if (!stopTracking || await StopLoggerAsync(loggerLaunch))
        {
            allowClose = true;
            activationTimer.Stop();
            tray.Visible = false;
            window.Close();
            ExitThread();
            return;
        }
        exiting = false;
        MessageBox.Show("The logger is still stopping. Try Exit again in a moment.", AppName, MessageBoxButtons.OK, MessageBoxIcon.Error);
    }

    // Asks the logger to stop the clean way (it saves today's totals first) and waits up to 10 s.
    internal static async Task<bool> StopLoggerAsync(Process? launched = null)
    {
        for (int attempt = 0; attempt < 100; attempt++)
        {
            if (EventWaitHandle.TryOpenExisting(LoggerStop, out var stop))
            {
                using (stop)
                    stop.Set();
            }
            if (!LoggerIsRunning() && (launched is null || launched.HasExited))
                return true;
            await Task.Delay(100);
        }
        return false;
    }

    internal static void RemoveStartupShortcutFor(string executable)
    {
        try
        {
            if (ReadStartupShortcut() is { } shortcut && shortcut.TargetPath.Length > 0
                && string.Equals(Path.GetFullPath(shortcut.TargetPath), executable, StringComparison.OrdinalIgnoreCase))
                File.Delete(shortcutPath);
        }
        catch (Exception) { }   // never block an uninstall over a shortcut
    }

    // Contacts GitHub only here, when the user asks: the app makes no other internet requests.
    private async Task CheckForUpdatesAsync()
    {
        if (checkingForUpdates || exiting)
            return;
        checkingForUpdates = true;
        bool loggerStopped = false;
        try
        {
            var manager = new UpdateManager(new GithubSource(RepoUrl, null, false));
            if (!manager.IsInstalled || manager.IsPortable)
            {
                if (MessageBox.Show("Updates work in the installed app. Open the Releases page to download the latest version?",
                        AppName, MessageBoxButtons.YesNo, MessageBoxIcon.Information) == DialogResult.Yes)
                    Process.Start(new ProcessStartInfo($"{RepoUrl}/releases/latest") { UseShellExecute = true });
                return;
            }

            var update = await manager.CheckForUpdatesAsync();
            if (update is null)
            {
                MessageBox.Show($"You have the latest version ({Version}).", AppName, MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }
            string next = update.TargetFullRelease.Version.ToString();
            if (MessageBox.Show($"Version {next} is available (you have {Version}). Install it now?\n\n" +
                    "Tracking pauses for a moment while it updates, then the app starts again. Your settings and history are kept.",
                    AppName, MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes)
                return;

            tray.Text = $"{AppName}: downloading {next}";
            await manager.DownloadUpdatesAsync(update);
            loggerStopped = await StopLoggerAsync(loggerLaunch);
            if (!loggerStopped)
                throw new TimeoutException("The logger is still stopping. Try again in a moment.");
            exiting = true;
            tray.Visible = false;
            manager.ApplyUpdatesAndRestart(update.TargetFullRelease);
        }
        catch (Exception error)
        {
            exiting = false;
            tray.Visible = true;
            if (loggerStopped)
                StartLogger();   // the update didn't go ahead, so keep tracking
            MessageBox.Show(error is HttpRequestException
                    ? "Couldn't check for updates. Check your internet connection."
                    : $"Couldn't update: {error.Message}",
                AppName, MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        finally
        {
            checkingForUpdates = false;
            if (!exiting)
                tray.Text = $"{AppName} {Version}";
        }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            activationTimer.Dispose();
            nowTimer.Dispose();
            localClient.Dispose();
            tray.Dispose();
            trayMenu.Dispose();
            window.Dispose();
            trayIcon?.Dispose();
            windowIcon?.Dispose();
            loggerLaunch?.Dispose();
        }
        base.Dispose(disposing);
    }
}
