using System.Diagnostics;
using System.Runtime.Versioning;
using SuperGrokZed.Windows.Models;
using SuperGrokZed.Windows.Services;
using SuperGrokZed.Windows.UI;

namespace SuperGrokZed.Windows.Forms;

[SupportedOSPlatform("windows")]
public sealed class SettingsForm : Form
{
    private readonly ServiceStore _store;
    private bool _loading;

    private readonly Panel _sidebar = new() { Dock = DockStyle.Left, Width = 200, BackColor = UiTheme.Sidebar };
    private readonly Panel _contentHost = new() { Dock = DockStyle.Fill, BackColor = UiTheme.Canvas, Padding = new Padding(28) };
    private readonly Dictionary<string, Panel> _pages = new();
    private readonly List<NavButton> _nav = new();

    private ChoiceCard? _supergrokCard;
    private ChoiceCard? _apiKeyCard;
    private Panel? _supergrokPanel;
    private Panel? _apiKeyPanel;
    private readonly TextBox _apiKey = UiTheme.Field(password: true);
    private readonly Label _oauthStatus = new() { AutoSize = true, Font = UiTheme.FontUi(10f, FontStyle.Bold) };
    private readonly Label _oauthHint = UiTheme.Muted("");
    private readonly Button _signInBtn = UiTheme.PrimaryButton("Continue with SuperGrok", 220);
    private readonly Button _signOutBtn = UiTheme.SecondaryButton("Sign out", 110);
    private readonly NumericUpDown _port = new()
    {
        Minimum = 1,
        Maximum = 65535,
        Width = 120,
        Font = UiTheme.FontUi(10f),
        BorderStyle = BorderStyle.FixedSingle,
    };
    private readonly TextBox _defaultModel = UiTheme.Field(320);
    private readonly TextBox _aliases = new()
    {
        Multiline = true,
        ScrollBars = ScrollBars.Vertical,
        Height = 180,
        Width = 440,
        Font = new Font("Consolas", 9.5f),
        BorderStyle = BorderStyle.FixedSingle,
        BackColor = UiTheme.Surface,
    };
    private readonly TextBox _upstream = UiTheme.Field(360);
    private readonly TextBox _reqTimeout = UiTheme.Field(120);
    private readonly TextBox _connTimeout = UiTheme.Field(120);
    private readonly TextBox _retries = UiTheme.Field(120);
    private readonly TextBox _logLevel = UiTheme.Field(120);
    private readonly CheckBox _logPrompts = new()
    {
        Text = "Log prompts to connector output",
        AutoSize = true,
        Font = UiTheme.FontUi(9.75f),
        ForeColor = UiTheme.TextPrimary,
    };

    public SettingsForm(ServiceStore store)
    {
        _store = store;
        Text = "Settings · SuperGrok for Zed";
        StartPosition = FormStartPosition.CenterScreen;
        Size = new Size(780, 580);
        MinimumSize = new Size(720, 520);
        FormBorderStyle = FormBorderStyle.Sizable;
        MaximizeBox = false;
        ShowInTaskbar = true;
        UiTheme.StyleForm(this);

        BuildShell();
        BuildAccountPage();
        BuildGeneralPage();
        BuildModelsPage();
        BuildAdvancedPage();
        BuildAboutPage();
        ShowPage("Account");
        LoadFromStore();
    }

    public void Reload() => LoadFromStore();

    private void BuildShell()
    {
        var brand = new Label
        {
            Text = "SuperGrok for Zed",
            ForeColor = Color.White,
            Font = UiTheme.FontUi(11f, FontStyle.Bold),
            AutoSize = true,
            Location = new Point(20, 22),
        };
        var brandSub = new Label
        {
            Text = "Settings",
            ForeColor = UiTheme.SidebarMuted,
            Font = UiTheme.FontUi(9f),
            AutoSize = true,
            Location = new Point(20, 46),
        };
        _sidebar.Controls.Add(brand);
        _sidebar.Controls.Add(brandSub);

        var navHost = new Panel
        {
            Location = new Point(0, 88),
            Width = 200,
            Height = 320,
            BackColor = UiTheme.Sidebar,
        };
        var names = new[] { "Account", "General", "Models", "Advanced", "About" };
        // DockStyle.Top stacks in reverse add-order; add bottom-up.
        for (var i = names.Length - 1; i >= 0; i--)
        {
            var name = names[i];
            var btn = new NavButton(name);
            btn.Click += (_, _) => ShowPage(name);
            _nav.Insert(0, btn);
            navHost.Controls.Add(btn);
        }

        _sidebar.Controls.Add(navHost);
        Controls.Add(_contentHost);
        Controls.Add(_sidebar);
    }

    private void ShowPage(string name)
    {
        foreach (var btn in _nav)
            btn.SetActive(btn.Text == name);
        _contentHost.Controls.Clear();
        if (_pages.TryGetValue(name, out var page))
        {
            page.Dock = DockStyle.Fill;
            _contentHost.Controls.Add(page);
        }
    }

    private Panel Page(string key)
    {
        var p = new Panel
        {
            AutoScroll = true,
            BackColor = UiTheme.Canvas,
            Padding = new Padding(4),
        };
        _pages[key] = p;
        return p;
    }

    private void BuildAccountPage()
    {
        var page = Page("Account");
        var stack = new FlowLayoutPanel
        {
            Dock = DockStyle.Top,
            AutoSize = true,
            FlowDirection = FlowDirection.TopDown,
            WrapContents = false,
            Width = 520,
        };

        stack.Controls.Add(UiTheme.Heading("How do you want to use SuperGrok?"));
        stack.Controls.Add(UiTheme.Muted(
            "Pick one. SuperGrok uses your X / xAI subscription. A developer API key bills separately per token."));

        _supergrokCard = new ChoiceCard(
            "SuperGrok plan",
            "Sign in with your xAI account and use SuperGrok or X Premium in Zed.",
            "RECOMMENDED");
        _apiKeyCard = new ChoiceCard(
            "Developer API key",
            "Paste a key from console.x.ai. Pay-per-token — separate from SuperGrok.",
            "ADVANCED");
        _supergrokCard.Width = 520;
        _apiKeyCard.Width = 520;
        _supergrokCard.Selected += async (_, _) => await SelectModeAsync(AuthMode.OAuth);
        _apiKeyCard.Selected += async (_, _) => await SelectModeAsync(AuthMode.ApiKey);

        _supergrokPanel = BuildSuperGrokDetail();
        _apiKeyPanel = BuildApiKeyDetail();

        stack.Controls.Add(_supergrokCard);
        stack.Controls.Add(_supergrokPanel);
        stack.Controls.Add(_apiKeyCard);
        stack.Controls.Add(_apiKeyPanel);
        page.Controls.Add(stack);
    }

    private Panel BuildSuperGrokDetail()
    {
        var card = UiTheme.Card();
        card.Width = 520;
        card.Height = 168;
        var title = new Label
        {
            Text = "Sign in to SuperGrok",
            AutoSize = true,
            Font = UiTheme.FontUi(11f, FontStyle.Bold),
            Location = new Point(20, 16),
        };
        _oauthStatus.Location = new Point(20, 46);
        _oauthHint.Location = new Point(20, 72);
        _oauthHint.MaximumSize = new Size(460, 0);
        _oauthHint.Text = "Opens your browser to auth.x.ai. We’ll use that session for the local Zed connector.";

        _signInBtn.Location = new Point(20, 112);
        _signInBtn.Click += async (_, _) => await SignInAsync();
        _signOutBtn.Location = new Point(252, 112);
        _signOutBtn.Click += async (_, _) =>
        {
            _store.Credentials.DeleteOAuthTokens();
            _store.RewriteEnvFromCredentials();
            LoadFromStore();
            await Task.CompletedTask;
        };

        card.Controls.Add(title);
        card.Controls.Add(_oauthStatus);
        card.Controls.Add(_oauthHint);
        card.Controls.Add(_signInBtn);
        card.Controls.Add(_signOutBtn);
        return card;
    }

    private Panel BuildApiKeyDetail()
    {
        var card = UiTheme.Card();
        card.Width = 520;
        card.Height = 168;
        var title = new Label
        {
            Text = "API key",
            AutoSize = true,
            Font = UiTheme.FontUi(11f, FontStyle.Bold),
            Location = new Point(20, 16),
        };
        var hint = UiTheme.Muted("From console.x.ai · stored securely on this PC · not written into Zed");
        hint.Location = new Point(20, 44);
        _apiKey.Location = new Point(20, 72);
        _apiKey.Width = 460;

        var save = UiTheme.PrimaryButton("Save key", 120);
        save.Location = new Point(20, 116);
        save.Click += async (_, _) => await SaveApiKeyAsync();
        var clear = UiTheme.SecondaryButton("Clear", 90);
        clear.Location = new Point(152, 116);
        clear.Click += (_, _) =>
        {
            _store.Credentials.DeleteApiKey();
            _store.RewriteEnvFromCredentials();
            _apiKey.Text = "";
            LoadFromStore();
        };
        var openConsole = UiTheme.SecondaryButton("Open console.x.ai", 150);
        openConsole.Location = new Point(254, 116);
        openConsole.Click += (_, _) =>
            Process.Start(new ProcessStartInfo { FileName = "https://console.x.ai", UseShellExecute = true });

        card.Controls.Add(title);
        card.Controls.Add(hint);
        card.Controls.Add(_apiKey);
        card.Controls.Add(save);
        card.Controls.Add(clear);
        card.Controls.Add(openConsole);
        return card;
    }

    private void BuildGeneralPage()
    {
        var page = Page("General");
        var stack = Stack();
        stack.Controls.Add(UiTheme.Heading("General"));
        stack.Controls.Add(UiTheme.Muted("The connector listens only on your machine."));

        var card = UiTheme.Card();
        card.Width = 520;
        card.Height = 160;
        var hostLabel = FieldLabel("Host", 20, 18);
        var host = UiTheme.Field(200);
        host.Text = "127.0.0.1";
        host.ReadOnly = true;
        host.Location = new Point(20, 42);
        var portLabel = FieldLabel("Port", 20, 86);
        _port.Location = new Point(20, 110);
        card.Controls.Add(hostLabel);
        card.Controls.Add(host);
        card.Controls.Add(portLabel);
        card.Controls.Add(_port);
        stack.Controls.Add(card);

        var save = UiTheme.PrimaryButton("Save", 120);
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
        stack.Controls.Add(save);
        page.Controls.Add(stack);
    }

    private void BuildModelsPage()
    {
        var page = Page("Models");
        var stack = Stack();
        stack.Controls.Add(UiTheme.Heading("Models"));
        stack.Controls.Add(UiTheme.Muted("Aliases map friendly names in Zed to upstream xAI model IDs."));

        var card = UiTheme.Card();
        card.Width = 520;
        card.Height = 300;
        var dm = FieldLabel("Default model", 20, 16);
        _defaultModel.Location = new Point(20, 40);
        var al = FieldLabel("Aliases", 20, 88);
        _aliases.Location = new Point(20, 112);
        card.Controls.Add(dm);
        card.Controls.Add(_defaultModel);
        card.Controls.Add(al);
        card.Controls.Add(_aliases);
        stack.Controls.Add(card);

        var save = UiTheme.PrimaryButton("Save", 120);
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
        stack.Controls.Add(save);
        page.Controls.Add(stack);
    }

    private void BuildAdvancedPage()
    {
        var page = Page("Advanced");
        var stack = Stack();
        stack.Controls.Add(UiTheme.Heading("Advanced"));
        stack.Controls.Add(UiTheme.Muted("Timeouts, upstream URL, and local log folders."));

        var card = UiTheme.Card();
        card.Width = 520;
        card.Height = 280;
        int y = 16;
        void Row(string label, Control field)
        {
            card.Controls.Add(FieldLabel(label, 20, y));
            y += 22;
            field.Location = new Point(20, y);
            card.Controls.Add(field);
            y += 40;
        }

        Row("Upstream URL", _upstream);
        Row("Request timeout (seconds)", _reqTimeout);
        Row("Connect timeout (seconds)", _connTimeout);
        Row("Max retries", _retries);
        Row("Log level", _logLevel);
        _logPrompts.Location = new Point(20, y);
        card.Controls.Add(_logPrompts);
        stack.Controls.Add(card);

        var save = UiTheme.PrimaryButton("Save", 120);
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
        stack.Controls.Add(save);

        var revealConfig = UiTheme.SecondaryButton("Reveal config folder", 180);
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
        var revealLogs = UiTheme.SecondaryButton("Reveal logs folder", 160);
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
        var row = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 8, 0, 0) };
        row.Controls.Add(revealConfig);
        row.Controls.Add(revealLogs);
        stack.Controls.Add(row);
        page.Controls.Add(stack);
    }

    private void BuildAboutPage()
    {
        var page = Page("About");
        var stack = Stack();
        stack.Controls.Add(UiTheme.Heading("SuperGrok for Zed"));
        stack.Controls.Add(new Label
        {
            Text = $"Version {typeof(SettingsForm).Assembly.GetName().Version?.ToString(3) ?? "1.0.0"}",
            AutoSize = true,
            Font = UiTheme.FontUi(10f),
            ForeColor = UiTheme.TextSecondary,
            Margin = new Padding(0, 0, 0, 12),
        });
        stack.Controls.Add(UiTheme.Muted(
            "A local OpenAI-compatible connector so Zed can use your SuperGrok plan or an xAI API key."));
        stack.Controls.Add(UiTheme.Muted("Author: Andy Dennis · License: MIT"));
        var github = UiTheme.SecondaryButton("Open GitHub", 140);
        github.Click += (_, _) =>
            Process.Start(new ProcessStartInfo
            {
                FileName = "https://github.com/andypduk/supergrok-zed",
                UseShellExecute = true,
            });
        stack.Controls.Add(github);
        page.Controls.Add(stack);
    }

    private static FlowLayoutPanel Stack() =>
        new()
        {
            Dock = DockStyle.Top,
            AutoSize = true,
            FlowDirection = FlowDirection.TopDown,
            WrapContents = false,
            Width = 540,
        };

    private static Label FieldLabel(string text, int x, int y) =>
        new()
        {
            Text = text,
            AutoSize = true,
            Font = UiTheme.FontUi(9f, FontStyle.Bold),
            ForeColor = UiTheme.TextSecondary,
            Location = new Point(x, y),
        };

    private async Task SelectModeAsync(AuthMode mode)
    {
        if (_loading)
            return;
        ApplyModeUi(mode);
        await _store.SetAuthModeAsync(mode);
        LoadFromStore();
    }

    private void ApplyModeUi(AuthMode mode)
    {
        var oauth = mode == AuthMode.OAuth;
        _supergrokCard?.SetSelected(oauth);
        _apiKeyCard?.SetSelected(!oauth);
        if (_supergrokPanel is not null)
            _supergrokPanel.Visible = oauth;
        if (_apiKeyPanel is not null)
            _apiKeyPanel.Visible = !oauth;
    }

    private void LoadFromStore()
    {
        _loading = true;
        try
        {
            _store.ReloadFromDisk();
            ApplyModeUi(_store.Config.AuthMode);
            _apiKey.Text = _store.Credentials.LoadApiKey() ?? "";

            if (_store.HasOAuthSession)
            {
                _oauthStatus.Text = "Signed in to SuperGrok";
                _oauthStatus.ForeColor = UiTheme.Success;
                _oauthHint.Text = "Your SuperGrok / X Premium session is ready for the local connector.";
                _signInBtn.Text = "Sign in again";
                _signOutBtn.Visible = true;
            }
            else
            {
                _oauthStatus.Text = "Not signed in";
                _oauthStatus.ForeColor = UiTheme.TextSecondary;
                _oauthHint.Text = "Opens your browser to auth.x.ai. Use the same account as SuperGrok or X Premium.";
                _signInBtn.Text = "Continue with SuperGrok";
                _signOutBtn.Visible = false;
            }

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
        _oauthStatus.Text = "Waiting for browser…";
        _oauthStatus.ForeColor = UiTheme.Warning;
        _signInBtn.Enabled = false;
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

            MessageBox.Show(this,
                "You’re signed in with SuperGrok.\n\nStart the connector from the home window or tray when you’re ready.",
                "SuperGrok",
                MessageBoxButtons.OK,
                MessageBoxIcon.Information);
        }
        catch (Exception ex)
        {
            MessageBox.Show(this, ex.Message, "SuperGrok sign-in",
                MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
        finally
        {
            _signInBtn.Enabled = true;
            LoadFromStore();
        }
    }
}
