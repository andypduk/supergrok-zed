using System.Diagnostics;
using System.Drawing.Drawing2D;
using System.Runtime.Versioning;
using SuperGrokZed.Windows.Forms;
using SuperGrokZed.Windows.Models;
using SuperGrokZed.Windows.Services;

namespace SuperGrokZed.Windows;

[SupportedOSPlatform("windows")]
public sealed class TrayApplicationContext : ApplicationContext
{
    private readonly ServiceStore _store = new();
    private readonly NotifyIcon _tray;
    private readonly ContextMenuStrip _menu;
    private readonly ToolStripMenuItem _statusItem;
    private readonly ToolStripMenuItem _startStopItem;
    private SettingsForm? _settings;

    public TrayApplicationContext()
    {
        _statusItem = new ToolStripMenuItem("Status: Stopped") { Enabled = false };
        _startStopItem = new ToolStripMenuItem("Start", null, async (_, _) => await ToggleStartStopAsync())
        {
            Font = new Font(SystemFonts.MenuFont!, FontStyle.Bold),
        };

        _menu = new ContextMenuStrip();
        _menu.Items.Add(_statusItem);
        _menu.Items.Add(_startStopItem);
        _menu.Items.Add("Settings…", null, (_, _) => OpenSettings());
        _menu.Items.Add(new ToolStripSeparator());
        _menu.Items.Add("Open xAI Console", null, (_, _) => OpenUrl("https://console.x.ai"));
        _menu.Items.Add("Open GitHub", null, (_, _) => OpenUrl("https://github.com/andypduk/supergrok-zed"));
        _menu.Items.Add("Copy base URL", null, (_, _) => Clipboard.SetText(_store.BaseUrl));
        _menu.Items.Add("Copy Zed settings snippet", null, (_, _) => Clipboard.SetText(_store.ZedSnippet));
        _menu.Items.Add(new ToolStripSeparator());
        _menu.Items.Add("Quit SuperGrok for Zed", null, (_, _) => ExitApp());

        _tray = new NotifyIcon
        {
            Text = "SuperGrok for Zed",
            Icon = CreateTrayIcon(connected: false, error: false),
            Visible = true,
            ContextMenuStrip = _menu,
        };
        _tray.DoubleClick += (_, _) => OpenSettings();

        _store.Changed += () =>
        {
            if (_menu.InvokeRequired)
                _menu.BeginInvoke(RefreshUi);
            else
                RefreshUi();
        };

        _store.BeginLifecycle();
        RefreshUi();
    }

    private async Task ToggleStartStopAsync()
    {
        _startStopItem.Enabled = false;
        try
        {
            if (_store.Status.IsConnected() || _store.Status == ServiceStatus.Starting)
                await _store.StopAsync();
            else
                await _store.StartAsync();
        }
        finally
        {
            _startStopItem.Enabled = true;
            RefreshUi();
        }
    }

    private void OpenSettings()
    {
        if (_settings is null || _settings.IsDisposed)
        {
            _settings = new SettingsForm(_store);
            _settings.FormClosed += (_, _) => _settings = null;
        }

        if (_settings.Visible)
        {
            _settings.Reload();
            _settings.Activate();
            return;
        }

        _settings.Show();
        _settings.BringToFront();
        _settings.Activate();
    }

    private void RefreshUi()
    {
        _statusItem.Text = $"Status: {_store.Status.Title()}";
        if (!string.IsNullOrEmpty(_store.LastError) && _store.Status == ServiceStatus.Error)
            _statusItem.Text += $" — {_store.LastError}";

        var stopping = _store.Status.IsConnected() || _store.Status == ServiceStatus.Starting;
        _startStopItem.Text = stopping ? "Stop" : "Start";
        _startStopItem.Enabled = _store.HasActiveCredentials || stopping;

        _tray.Text = $"SuperGrok for Zed — {_store.Status.Title()}";
        var old = _tray.Icon;
        _tray.Icon = CreateTrayIcon(
            connected: _store.Status.IsConnected(),
            error: _store.Status == ServiceStatus.Error);
        old?.Dispose();
    }

    private void ExitApp()
    {
        // Quitting does not stop the connector (Task Scheduler parity with macOS).
        _store.ShutdownLifecycle();
        _tray.Visible = false;
        _tray.Dispose();
        ExitThread();
    }

    private static void OpenUrl(string url) =>
        Process.Start(new ProcessStartInfo { FileName = url, UseShellExecute = true });

    private static Icon CreateTrayIcon(bool connected, bool error)
    {
        const int size = 32;
        using var bmp = new Bitmap(size, size);
        using var g = Graphics.FromImage(bmp);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.Clear(Color.Transparent);
        var color = error ? Color.FromArgb(180, 50, 50) :
            connected ? Color.FromArgb(30, 30, 30) :
            Color.FromArgb(110, 110, 110);
        using var pen = new Pen(color, 2.5f);
        g.DrawEllipse(pen, 2, 2, size - 5, size - 5);
        if (connected)
        {
            using var brush = new SolidBrush(color);
            g.FillEllipse(brush, 8, 8, size - 17, size - 17);
        }

        Point[] bolt =
        [
            new(15, 6),
            new(11, 17),
            new(15, 17),
            new(13, 26),
            new(22, 14),
            new(17, 14),
            new(20, 6),
        ];
        using var boltBrush = new SolidBrush(connected ? Color.White : color);
        g.FillPolygon(boltBrush, bolt);

        var hIcon = bmp.GetHicon();
        using var temp = Icon.FromHandle(hIcon);
        var clone = (Icon)temp.Clone();
        DestroyIcon(hIcon);
        return clone;
    }

    [System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Auto)]
    private static extern bool DestroyIcon(IntPtr handle);

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            _store.ShutdownLifecycle();
            _tray.Dispose();
            _menu.Dispose();
            _settings?.Dispose();
        }

        base.Dispose(disposing);
    }
}
