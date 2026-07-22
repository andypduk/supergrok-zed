using System.Diagnostics;
using System.Runtime.Versioning;
using SuperGrokZed.Windows.Models;
using SuperGrokZed.Windows.Services;

namespace SuperGrokZed.Windows.Forms;

[SupportedOSPlatform("windows")]
public sealed class SettingsForm : Form
{
    private readonly ServiceStore _store;
    private bool _loading;
    private readonly TabControl _tabs = new() { Dock = DockStyle.Fill };
    private readonly RadioButton _apiKeyMode = new() { Text = "API key (pay-per-token)", AutoSize = true };
    private readonly RadioButton _oauthMode = new() { Text = "Subscription (OAuth)", AutoSize = true };
    private readonly TextBox _apiKey = new() { UseSystemPasswordChar = true, Width = 360 };
    private readonly Label _oauthStatus = new() { AutoSize = true };
    private readonly NumericUpDown _port = new() { Minimum = 1, Maximum = 65535, Width = 100 };
    private readonly TextBox _defaultModel = new() { Width = 280 };
    private readonly TextBox _aliases = new()
    {
        Multiline = true,
        ScrollBars = ScrollBars.Vertical,
        Height = 160,
        Width = 420,
        Font = new Font(FontFamily.GenericMonospace, 9f),
    };
    private readonly TextBox _upstream = new() { Width = 360 };
    private readonly TextBox _reqTimeout = new() { Width = 100 };
    private readonly TextBox _connTimeout = new() { Width = 100 };
    private readonly TextBox _retries = new() { Width = 100 };
    private readonly TextBox _logLevel = new() { Width = 100 };
    private readonly CheckBox _logPrompts = new() { Text = "Log prompts", AutoSize = true };

    public SettingsForm(ServiceStore store)
    {
        _store = store;
        Text = "SuperGrok for Zed — Settings";
        StartPosition = FormStartPosition.CenterScreen;
        MinimumSize = new Size(540, 480);
        Size = new Size(560, 500);
        FormBorderStyle = FormBorderStyle.Sizable;
        MaximizeBox = false;
        ShowInTaskbar = true;

        Controls.Add(_tabs);
        BuildAccountTab();
        BuildGeneralTab();
        BuildModelsTab();
        BuildAdvancedTab();
        BuildAboutTab();
        LoadFromStore();
    }

    public void Reload() => LoadFromStore();

    private void BuildAccountTab()
    {
        var page = new TabPage("Account");
        var panel = new FlowLayoutPanel
        {
            Dock = DockStyle.Fill,
            FlowDirection = FlowDirection.TopDown,
            WrapContents = false,
            AutoScroll = true,
            Padding = new Padding(12),
        };

        panel.Controls.Add(new Label { Text = "Authentication mode", AutoSize = true });
        _apiKeyMode.CheckedChanged += async (_, _) =>
        {
            if (_loading || !_apiKeyMode.Checked)
                return;
            await _store.SetAuthModeAsync(AuthMode.ApiKey);
        };
        _oauthMode.CheckedChanged += async (_, _) =>
        {
            if (_loading || !_oauthMode.Checked)
                return;
            await _store.SetAuthModeAsync(AuthMode.OAuth);
        };
        panel.Controls.Add(_apiKeyMode);
        panel.Controls.Add(_oauthMode);
        panel.Controls.Add(new Label { Text = "xAI API key", AutoSize = true, Margin = new Padding(0, 12, 0, 0) });
        panel.Controls.Add(_apiKey);

        var keyButtons = new FlowLayoutPanel { AutoSize = true, WrapContents = false };
        var saveKey = new Button { Text = "Save API key", AutoSize = true };
        saveKey.Click += async (_, _) => await SaveApiKeyAsync();
        var clearKey = new Button { Text = "Clear API key", AutoSize = true };
        clearKey.Click += (_, _) =>
        {
            _store.Credentials.DeleteApiKey();
            _store.RewriteEnvFromCredentials();
            _apiKey.Text = "";
            LoadFromStore();
        };
        keyButtons.Controls.Add(saveKey);
        keyButtons.Controls.Add(clearKey);
        panel.Controls.Add(keyButtons);

        panel.Controls.Add(new Label
        {
            Text = "Subscription",
            AutoSize = true,
            Margin = new Padding(0, 16, 0, 0),
            Font = new Font(Font, FontStyle.Bold),
        });
        panel.Controls.Add(_oauthStatus);
        var oauthButtons = new FlowLayoutPanel { AutoSize = true, WrapContents = false };
        var signIn = new Button { Text = "Sign in with xAI…", AutoSize = true };
        signIn.Click += async (_, _) => await SignInAsync();
        var signOut = new Button { Text = "Sign out", AutoSize = true };
        signOut.Click += async (_, _) =>
        {
            _store.Credentials.DeleteOAuthTokens();
            _store.RewriteEnvFromCredentials();
            LoadFromStore();
            await Task.CompletedTask;
        };
        oauthButtons.Controls.Add(signIn);
        oauthButtons.Controls.Add(signOut);
        panel.Controls.Add(oauthButtons);

        page.Controls.Add(panel);
        _tabs.TabPages.Add(page);
    }

    private void BuildGeneralTab()
    {
        var page = new TabPage("General");
        var panel = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 2,
            Padding = new Padding(12),
            AutoSize = true,
        };
        panel.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        panel.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        panel.Controls.Add(new Label { Text = "Host (locked)", AutoSize = true }, 0, 0);
        panel.Controls.Add(new TextBox { Text = "127.0.0.1", ReadOnly = true, Width = 160 }, 1, 0);
        panel.Controls.Add(new Label { Text = "Port", AutoSize = true }, 0, 1);
        panel.Controls.Add(_port, 1, 1);
        var save = new Button { Text = "Save", AutoSize = true };
        save.Click += async (_, _) =>
        {
            _store.Config.Port = (int)_port.Value;
            _store.SaveConfig(_store.Config);
            if (_store.WantsRunning)
            {
                await _store.StopAsync();
                await _store.StartAsync();
            }

            MessageBox.Show(this, "Saved.", "General", MessageBoxButtons.OK, MessageBoxIcon.Information);
        };
        panel.Controls.Add(save, 0, 2);
        page.Controls.Add(panel);
        _tabs.TabPages.Add(page);
    }

    private void BuildModelsTab()
    {
        var page = new TabPage("Models");
        var panel = new FlowLayoutPanel
        {
            Dock = DockStyle.Fill,
            FlowDirection = FlowDirection.TopDown,
            WrapContents = false,
            AutoScroll = true,
            Padding = new Padding(12),
        };
        panel.Controls.Add(new Label { Text = "Default model", AutoSize = true });
        panel.Controls.Add(_defaultModel);
        panel.Controls.Add(new Label
        {
            Text = "Aliases (name = upstream)",
            AutoSize = true,
            Margin = new Padding(0, 12, 0, 0),
        });
        panel.Controls.Add(_aliases);
        var save = new Button { Text = "Save", AutoSize = true };
        save.Click += (_, _) =>
        {
            _store.Config.DefaultModel = string.IsNullOrWhiteSpace(_defaultModel.Text)
                ? _store.Config.DefaultModel
                : _defaultModel.Text.Trim();
            var aliases = new Dictionary<string, string>(StringComparer.Ordinal);
            foreach (var line in _aliases.Lines)
            {
                var trimmed = line.Trim();
                if (trimmed.Length == 0 || trimmed.StartsWith('#') || !trimmed.Contains('='))
                    continue;
                var parts = trimmed.Split('=', 2);
                aliases[parts[0].Trim()] = parts[1].Trim().Trim('"');
            }

            if (aliases.Count > 0)
                _store.Config.Aliases = aliases;
            _store.SaveConfig(_store.Config);
            MessageBox.Show(this, "Saved.", "Models", MessageBoxButtons.OK, MessageBoxIcon.Information);
        };
        panel.Controls.Add(save);
        page.Controls.Add(panel);
        _tabs.TabPages.Add(page);
    }

    private void BuildAdvancedTab()
    {
        var page = new TabPage("Advanced");
        var panel = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 2,
            Padding = new Padding(12),
            AutoScroll = true,
        };
        panel.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        panel.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));

        void Row(int r, string label, Control control)
        {
            panel.Controls.Add(new Label { Text = label, AutoSize = true }, 0, r);
            panel.Controls.Add(control, 1, r);
        }

        Row(0, "Upstream URL", _upstream);
        Row(1, "Request timeout (s)", _reqTimeout);
        Row(2, "Connect timeout (s)", _connTimeout);
        Row(3, "Max retries", _retries);
        Row(4, "Log level", _logLevel);
        panel.Controls.Add(_logPrompts, 0, 5);
        panel.SetColumnSpan(_logPrompts, 2);

        var save = new Button { Text = "Save", AutoSize = true };
        save.Click += async (_, _) =>
        {
            if (!double.TryParse(_reqTimeout.Text, out var rt) ||
                !double.TryParse(_connTimeout.Text, out var ct) ||
                !int.TryParse(_retries.Text, out var mr))
            {
                MessageBox.Show(this, "Invalid timeout/retry values.", "Advanced",
                    MessageBoxButtons.OK, MessageBoxIcon.Error);
                return;
            }

            _store.Config.Upstream = string.IsNullOrWhiteSpace(_upstream.Text)
                ? _store.Config.Upstream
                : _upstream.Text.Trim();
            _store.Config.RequestTimeoutS = rt;
            _store.Config.ConnectTimeoutS = ct;
            _store.Config.MaxRetries = mr;
            _store.Config.LogLevel = string.IsNullOrWhiteSpace(_logLevel.Text) ? "info" : _logLevel.Text.Trim();
            _store.Config.LogPrompts = _logPrompts.Checked;
            _store.SaveConfig(_store.Config);
            if (_store.WantsRunning)
            {
                await _store.StopAsync();
                await _store.StartAsync();
            }

            MessageBox.Show(this, "Saved.", "Advanced", MessageBoxButtons.OK, MessageBoxIcon.Information);
        };
        panel.Controls.Add(save, 0, 6);

        var revealConfig = new Button { Text = "Reveal config folder", AutoSize = true };
        revealConfig.Click += (_, _) =>
        {
            Directory.CreateDirectory(AppPaths.ConfigDirectory);
            Process.Start(new ProcessStartInfo
            {
                FileName = "explorer.exe",
                Arguments = AppPaths.ConfigDirectory,
                UseShellExecute = true,
            });
        };
        panel.Controls.Add(revealConfig, 0, 7);

        var revealLogs = new Button { Text = "Reveal logs folder", AutoSize = true };
        revealLogs.Click += (_, _) =>
        {
            Directory.CreateDirectory(AppPaths.LogsDirectory);
            Process.Start(new ProcessStartInfo
            {
                FileName = "explorer.exe",
                Arguments = AppPaths.LogsDirectory,
                UseShellExecute = true,
            });
        };
        panel.Controls.Add(revealLogs, 0, 8);

        page.Controls.Add(panel);
        _tabs.TabPages.Add(page);
    }

    private void BuildAboutTab()
    {
        var page = new TabPage("About");
        var panel = new FlowLayoutPanel
        {
            Dock = DockStyle.Fill,
            FlowDirection = FlowDirection.TopDown,
            WrapContents = false,
            Padding = new Padding(12),
        };
        panel.Controls.Add(new Label
        {
            Text = "SuperGrok for Zed",
            AutoSize = true,
            Font = new Font(Font.FontFamily, 14, FontStyle.Bold),
        });
        panel.Controls.Add(new Label
        {
            Text = $"Version {typeof(SettingsForm).Assembly.GetName().Version?.ToString(3) ?? "1.0.0"}",
            AutoSize = true,
        });
        panel.Controls.Add(new Label
        {
            Text = "Native Windows tray app (.NET) for the local xAI / SuperGrok connector.",
            AutoSize = true,
            Margin = new Padding(0, 8, 0, 8),
        });
        panel.Controls.Add(new Label { Text = "Author: Andy Dennis", AutoSize = true });
        panel.Controls.Add(new Label { Text = "License: MIT", AutoSize = true });
        page.Controls.Add(panel);
        _tabs.TabPages.Add(page);
    }

    private void LoadFromStore()
    {
        _loading = true;
        try
        {
            _store.ReloadFromDisk();
            _apiKeyMode.Checked = _store.Config.AuthMode == AuthMode.ApiKey;
            _oauthMode.Checked = _store.Config.AuthMode == AuthMode.OAuth;
            _apiKey.Text = _store.Credentials.LoadApiKey() ?? "";
            _oauthStatus.Text = _store.HasOAuthSession ? "Signed in" : "Not signed in";
            _port.Value = Math.Clamp(_store.Config.Port, 1, 65535);
            _defaultModel.Text = _store.Config.DefaultModel;
            _aliases.Text = string.Join(
                Environment.NewLine,
                _store.Config.Aliases.OrderBy(p => p.Key).Select(p => $"{p.Key} = {p.Value}"));
            _upstream.Text = _store.Config.Upstream;
            _reqTimeout.Text = _store.Config.RequestTimeoutS.ToString();
            _connTimeout.Text = _store.Config.ConnectTimeoutS.ToString();
            _retries.Text = _store.Config.MaxRetries.ToString();
            _logLevel.Text = _store.Config.LogLevel;
            _logPrompts.Checked = _store.Config.LogPrompts;
        }
        finally
        {
            _loading = false;
        }
    }

    private async Task SaveApiKeyAsync()
    {
        var key = _apiKey.Text.Trim();
        if (string.IsNullOrEmpty(key))
        {
            MessageBox.Show(this, "Enter an API key first.", "API key",
                MessageBoxButtons.OK, MessageBoxIcon.Error);
            return;
        }

        _store.Credentials.SaveApiKey(key);
        if (_store.Config.AuthMode != AuthMode.ApiKey)
            await _store.SetAuthModeAsync(AuthMode.ApiKey, restartIfRunning: false);
        _store.RewriteEnvFromCredentials();
        if (_store.WantsRunning)
        {
            await _store.StopAsync();
            await _store.StartAsync();
        }

        MessageBox.Show(this, "API key saved.", "API key",
            MessageBoxButtons.OK, MessageBoxIcon.Information);
        LoadFromStore();
    }

    private async Task SignInAsync()
    {
        _oauthStatus.Text = "Waiting for browser sign-in…";
        try
        {
            var tokens = await XaiOAuthClient.SignInAsync().ConfigureAwait(true);
            _store.Credentials.SaveOAuthTokens(tokens);
            await _store.SetAuthModeAsync(AuthMode.OAuth, restartIfRunning: false);
            _store.RewriteEnvFromCredentials();
            if (_store.WantsRunning)
            {
                await _store.StopAsync();
                await _store.StartAsync();
            }

            MessageBox.Show(this, "Signed in with xAI.", "Sign in",
                MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
        catch (Exception ex)
        {
            MessageBox.Show(this, ex.Message, "Sign in",
                MessageBoxButtons.OK, MessageBoxIcon.Error);
        }

        LoadFromStore();
    }
}
