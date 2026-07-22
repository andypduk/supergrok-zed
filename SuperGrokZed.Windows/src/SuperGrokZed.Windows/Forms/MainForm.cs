using System.Diagnostics;
using System.Runtime.Versioning;
using SuperGrokZed.Windows.Models;
using SuperGrokZed.Windows.Services;
using SuperGrokZed.Windows.UI;

namespace SuperGrokZed.Windows.Forms;

/// <summary>Modern home window: brand, connector status, and clear SuperGrok account CTA.</summary>
[SupportedOSPlatform("windows")]
public sealed class MainForm : Form
{
    private readonly ServiceStore _store;
    private readonly Label _statusPill = new() { AutoSize = true, Padding = new Padding(10, 4, 10, 4) };
    private readonly Label _statusDetail = UiTheme.Muted("");
    private readonly Label _accountLine = UiTheme.Muted("");
    private readonly Button _primary;
    private readonly Button _settingsBtn;
    private Action? _changedHandler;

    public MainForm(ServiceStore store)
    {
        _store = store;
        Text = "SuperGrok for Zed";
        StartPosition = FormStartPosition.CenterScreen;
        Size = new Size(520, 420);
        MinimumSize = new Size(480, 380);
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        ShowInTaskbar = true;
        UiTheme.StyleForm(this);

        var root = new Panel { Dock = DockStyle.Fill, Padding = new Padding(28), BackColor = UiTheme.Canvas };
        Controls.Add(root);

        var brand = UiTheme.Heading("SuperGrok for Zed", 22f);
        brand.Location = new Point(28, 28);
        var tagline = UiTheme.Muted("Local connector for Zed · powered by your SuperGrok plan or an API key");
        tagline.Location = new Point(28, 62);
        tagline.MaximumSize = new Size(440, 0);

        var card = UiTheme.Card();
        card.SetBounds(28, 100, 448, 200);

        var statusTitle = new Label
        {
            Text = "Connector",
            AutoSize = true,
            Font = UiTheme.FontUi(9f, FontStyle.Bold),
            ForeColor = UiTheme.TextSecondary,
            Location = new Point(20, 18),
        };
        _statusPill.Location = new Point(20, 44);
        _statusDetail.Location = new Point(20, 78);
        _statusDetail.MaximumSize = new Size(400, 0);
        _accountLine.Location = new Point(20, 110);
        _accountLine.MaximumSize = new Size(400, 0);

        _primary = UiTheme.PrimaryButton("Start connector", 180);
        _primary.Location = new Point(20, 146);
        _primary.Click += async (_, _) => await ToggleAsync();

        _settingsBtn = UiTheme.SecondaryButton("Settings", 110);
        _settingsBtn.Location = new Point(212, 146);
        _settingsBtn.Click += (_, _) => OpenSettingsRequested?.Invoke(this, EventArgs.Empty);

        card.Controls.Add(statusTitle);
        card.Controls.Add(_statusPill);
        card.Controls.Add(_statusDetail);
        card.Controls.Add(_accountLine);
        card.Controls.Add(_primary);
        card.Controls.Add(_settingsBtn);

        var footer = UiTheme.Muted("Quitting this window leaves the tray icon running. Stop the connector from the tray or here.");
        footer.Location = new Point(28, 320);
        footer.MaximumSize = new Size(440, 0);

        root.Controls.Add(brand);
        root.Controls.Add(tagline);
        root.Controls.Add(card);
        root.Controls.Add(footer);

        // Move brand/tagline into root with docking-friendly absolute layout via Resize
        Resize += (_, _) => LayoutChildren(root, brand, tagline, card, footer);
        LayoutChildren(root, brand, tagline, card, footer);

        _changedHandler = RefreshUi;
        _store.Changed += _changedHandler;
        FormClosed += (_, _) =>
        {
            if (_changedHandler is not null)
                _store.Changed -= _changedHandler;
        };
        RefreshUi();
    }

    public event EventHandler? OpenSettingsRequested;

    public void RefreshUi()
    {
        if (IsDisposed)
            return;
        if (InvokeRequired)
        {
            BeginInvoke(RefreshUi);
            return;
        }

        var connected = _store.Status.IsConnected();
        var starting = _store.Status == ServiceStatus.Starting;
        var err = _store.Status == ServiceStatus.Error;

        _statusPill.Text = _store.Status.Title();
        _statusPill.BackColor = err ? Color.FromArgb(254, 226, 226)
            : connected ? Color.FromArgb(220, 252, 231)
            : starting ? Color.FromArgb(254, 243, 199)
            : Color.FromArgb(243, 244, 246);
        _statusPill.ForeColor = err ? UiTheme.Danger
            : connected ? UiTheme.Success
            : starting ? UiTheme.Warning
            : UiTheme.TextSecondary;

        _statusDetail.Text = err && !string.IsNullOrEmpty(_store.LastError)
            ? _store.LastError
            : connected
                ? $"Serving Zed at {_store.BaseUrl}"
                : "Start the connector so Zed can reach SuperGrok / xAI locally.";

        if (_store.Config.AuthMode == AuthMode.OAuth)
        {
            _accountLine.Text = _store.HasOAuthSession
                ? "Account: signed in with SuperGrok"
                : "Account: sign in with SuperGrok in Settings to use your plan";
        }
        else
        {
            _accountLine.Text = _store.HasApiKey
                ? "Account: developer API key saved"
                : "Account: add an API key in Settings, or switch to SuperGrok sign-in";
        }

        var stopping = connected || starting;
        _primary.Text = stopping ? "Stop connector" : "Start connector";
        _primary.Enabled = _store.HasActiveCredentials || stopping;
        _primary.BackColor = stopping ? UiTheme.TextPrimary : UiTheme.Accent;
    }

    private async Task ToggleAsync()
    {
        _primary.Enabled = false;
        try
        {
            if (_store.Status.IsConnected() || _store.Status == ServiceStatus.Starting)
                await _store.StopAsync();
            else
                await _store.StartAsync();
        }
        finally
        {
            RefreshUi();
        }
    }

    private static void LayoutChildren(Panel root, Control brand, Control tagline, Control card, Control footer)
    {
        var pad = 28;
        var w = Math.Max(360, root.ClientSize.Width - pad * 2);
        brand.Location = new Point(pad, pad);
        tagline.Location = new Point(pad, pad + 36);
        tagline.MaximumSize = new Size(w, 0);
        card.SetBounds(pad, pad + 80, w, 210);
        footer.Location = new Point(pad, pad + 310);
        footer.MaximumSize = new Size(w, 0);
    }
}
