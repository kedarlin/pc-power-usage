using System.Diagnostics;
using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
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
    private readonly string root;
    private readonly string shortcutPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.Startup), "Power Usage Logger.lnk");
    private readonly string arguments;
    private readonly Uri dashboard;
    private readonly Form window = new();
    private readonly WebView2 browser = new() { Dock = DockStyle.Fill, Visible = false };
    private readonly Label status = new() { Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleCenter };
    private readonly ContextMenuStrip trayMenu = new();
    private readonly Icon? windowIcon;
    private readonly Icon? trayIcon;
    private readonly NotifyIcon tray;
    private readonly ToolStripMenuItem startupItem;
    private readonly ToolStripButton startupButton;
    private readonly System.Windows.Forms.Timer activationTimer = new() { Interval = 250 };
    private bool allowClose;
    private bool exiting;
    private bool dashboardStarted;
    private Process? loggerLaunch;

    public DesktopApp(string root, bool fromStartup, EventWaitHandle showWindow)
    {
        this.root = root;
        arguments = $"--startup --root \"{Path.TrimEndingDirectorySeparator(root)}\"";
        string config = Path.Combine(root, "config.json");
        if (!File.Exists(config))
            File.Copy(Path.Combine(root, "config.example.json"), config);
        dashboard = new Uri($"http://localhost:{ReadPort(config)}/");

        // Preserve an existing sign-in preference and upgrade the old logger-only shortcut.
        if (File.Exists(shortcutPath))
            SetStartup(true);

        window.Text = AppName;
        windowIcon = Icon.ExtractIcon(Application.ExecutablePath, 0, smallIcon: false);
        trayIcon = Icon.ExtractIcon(Application.ExecutablePath, 0, smallIcon: true);
        window.Icon = windowIcon ?? SystemIcons.Application;
        window.StartPosition = FormStartPosition.CenterScreen;
        window.ClientSize = new Size(1180, 760);
        window.MinimumSize = new Size(640, 440);
        window.FormClosing += async (_, e) =>
        {
            if (allowClose)
                return;
            e.Cancel = true;
            await Task.Yield();
            await StopAndExitAsync();
        };

        var toolbar = new ToolStrip { GripStyle = ToolStripGripStyle.Hidden };
        startupButton = new ToolStripButton();
        startupButton.Click += (_, _) => ToggleStartup();
        toolbar.Items.Add(startupButton);
        toolbar.Items.Add("Hide to tray", null, (_, _) => window.Hide());
        window.Controls.Add(browser);
        window.Controls.Add(status);
        window.Controls.Add(toolbar);

        trayMenu.Items.Add("Open dashboard", null, (_, _) => OpenWindow());
        startupItem = new ToolStripMenuItem("Launch at sign-in", null, (_, _) => ToggleStartup());
        trayMenu.Items.Add(startupItem);
        trayMenu.Opening += (_, _) => RefreshStartupControls();
        trayMenu.Items.Add(new ToolStripSeparator());
        trayMenu.Items.Add("Exit and stop tracking", null, async (_, _) => await StopAndExitAsync());
        RefreshStartupControls();

        StartLogger();
        tray = new NotifyIcon
        {
            Icon = trayIcon ?? window.Icon,
            Text = AppName,
            ContextMenuStrip = trayMenu,
            Visible = true
        };
        tray.DoubleClick += (_, _) => OpenWindow();
        activationTimer.Tick += (_, _) =>
        {
            if (showWindow.WaitOne(0))
                OpenWindow();
        };
        activationTimer.Start();
        if (!fromStartup)
            OpenWindow();
    }

    private static int ReadPort(string path)
    {
        try
        {
            using var config = JsonDocument.Parse(File.ReadAllText(path));
            if (config.RootElement.ValueKind == JsonValueKind.Object)
            {
                foreach (var property in config.RootElement.EnumerateObject())
                {
                    if (property.Name.Equals("Port", StringComparison.OrdinalIgnoreCase)
                        && int.TryParse(property.Value.ToString(), out int port)
                        && port is > 0 and <= 65535)
                        return port;
                }
            }
        }
        catch (JsonException) { }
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
        RefreshStartupControls();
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
                throw new InvalidOperationException("The local dashboard did not respond. Check data\\logger.log for details.");

            string profile = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "PC Power Usage", "WebView2");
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
            browser.CoreWebView2.NavigationStarting += (_, e) =>
            {
                e.Cancel = !Uri.TryCreate(e.Uri, UriKind.Absolute, out var target)
                    || target.Scheme != dashboard.Scheme || target.Authority != dashboard.Authority;
            };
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

    private void RefreshStartupControls()
    {
        bool enabled = File.Exists(shortcutPath);
        startupItem.Checked = startupButton.Checked = enabled;
        startupButton.Text = enabled ? "Launch at sign-in (On)" : "Launch at sign-in (Off)";
    }

    private void ToggleStartup()
    {
        try
        {
            SetStartup(!File.Exists(shortcutPath));
        }
        catch (Exception error)
        {
            MessageBox.Show(error.Message, AppName, MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
        RefreshStartupControls();
    }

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

    private async Task StopAndExitAsync()
    {
        if (exiting)
            return;
        exiting = true;
        try
        {
            for (int attempt = 0; attempt < 100; attempt++)
            {
                if (EventWaitHandle.TryOpenExisting(LoggerStop, out var stop))
                {
                    using (stop)
                        stop.Set();
                }
                if (!LoggerIsRunning() && (loggerLaunch is null || loggerLaunch.HasExited))
                {
                    allowClose = true;
                    activationTimer.Stop();
                    tray.Visible = false;
                    window.Close();
                    ExitThread();
                    return;
                }
                await Task.Delay(100);
            }
            throw new TimeoutException("The logger is still stopping. Try Exit again in a moment.");
        }
        catch (Exception error)
        {
            exiting = false;
            MessageBox.Show(error.Message, AppName, MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            activationTimer.Dispose();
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
