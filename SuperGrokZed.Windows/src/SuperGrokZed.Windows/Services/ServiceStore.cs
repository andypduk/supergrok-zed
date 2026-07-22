using System.Runtime.Versioning;
using SuperGrokZed.Windows.Models;

namespace SuperGrokZed.Windows.Services;

[SupportedOSPlatform("windows")]
public sealed class ServiceStore
{
    public const int HealthFailureThreshold = 2;

    private readonly HealthClient _health = new();
    private readonly CredentialStore _credentials = new();
    private readonly ServiceController _controller = new();
    private readonly object _gate = new();
    private CancellationTokenSource? _pollCts;
    private int _consecutiveFailures;

    public event Action? Changed;

    public ServiceStatus Status { get; private set; } = ServiceStatus.Stopped;
    public string? LastError { get; private set; }
    public ConnectorConfig Config { get; private set; } = new();
    public bool HasApiKey { get; private set; }
    public bool HasOAuthSession { get; private set; }
    public bool WantsRunning { get; private set; }

    public CredentialStore Credentials => _credentials;

    public bool HasActiveCredentials =>
        Config.AuthMode == AuthMode.ApiKey ? HasApiKey : HasOAuthSession;

    public string CredentialsHint =>
        Config.AuthMode == AuthMode.ApiKey
            ? "Add an API key in Settings before starting."
            : "Sign in with xAI in Settings before starting.";

    public string BaseUrl => Config.OpenAiBaseUrl;

    public string ZedSnippet =>
        "// Merge these keys into your existing Zed settings.json root object.\n" +
        "// Do not paste as a second JSON object after the closing brace.\n" +
        "// In Agent settings, set OpenAI API key to any dummy value (e.g. local).\n" +
        "// Select model \"supergrok\" (not gpt-*). api_url routes ALL openai provider traffic to the connector.\n" +
        "\"language_models\": {\n" +
        "  \"openai\": {\n" +
        $"    \"api_url\": \"{BaseUrl}\",\n" +
        "    \"available_models\": [\n" +
        "      {\n" +
        "        \"name\": \"supergrok\",\n" +
        "        \"display_name\": \"SuperGrok (local connector)\",\n" +
        "        \"max_tokens\": 128000\n" +
        "      },\n" +
        "      {\n" +
        "        \"name\": \"grok-4.5\",\n" +
        "        \"display_name\": \"Grok 4.5 (local connector)\",\n" +
        "        \"max_tokens\": 128000\n" +
        "      }\n" +
        "    ]\n" +
        "  }\n" +
        "},\n" +
        "\"agent\": {\n" +
        "  \"default_model\": {\n" +
        "    \"provider\": \"openai\",\n" +
        "    \"model\": \"supergrok\"\n" +
        "  }\n" +
        "}\n";

    public void ReloadFromDisk()
    {
        AppPaths.EnsureDirectories();
        Config = TomlConfig.Load(AppPaths.ConfigFile);
        HasApiKey = !string.IsNullOrEmpty(_credentials.LoadApiKey());
        if (Config.AuthMode == AuthMode.OAuth)
        {
            var synced = TomlConfig.ReadOAuthFromEnv(AppPaths.EnvFile);
            if (synced is { HasUsableSession: true })
                _credentials.SaveOAuthTokens(synced);
        }

        var tokens = _credentials.LoadOAuthTokens();
        HasOAuthSession = tokens?.HasUsableSession == true;
        Notify();
    }

    public void SaveConfig(ConnectorConfig config)
    {
        config.Host = "127.0.0.1";
        TomlConfig.Save(AppPaths.ConfigFile, config);
        Config = config;
        Notify();
    }

    public void RewriteEnvFromCredentials()
    {
        TomlConfig.WriteEnvFile(
            AppPaths.EnvFile,
            Config.AuthMode,
            _credentials.LoadApiKey(),
            _credentials.LoadOAuthTokens());
        ReloadFromDisk();
    }

    public async Task SetAuthModeAsync(AuthMode mode, bool restartIfRunning = true)
    {
        Config.AuthMode = mode;
        SaveConfig(Config);
        RewriteEnvFromCredentials();
        if (restartIfRunning &&
            (WantsRunning || Status.IsConnected() || Status == ServiceStatus.Starting) &&
            HasActiveCredentials)
        {
            await StopAsync().ConfigureAwait(false);
            await StartAsync().ConfigureAwait(false);
        }
    }

    public void BeginLifecycle()
    {
        ReloadFromDisk();
        _pollCts = new CancellationTokenSource();
        _ = PollLoopAsync(_pollCts.Token);
        _ = AdoptExistingAsync();
    }

    public void ShutdownLifecycle()
    {
        _pollCts?.Cancel();
    }

    public async Task StartAsync()
    {
        lock (_gate)
        {
            if (!HasActiveCredentials)
            {
                Status = ServiceStatus.Error;
                LastError = CredentialsHint;
                Notify();
                return;
            }

            WantsRunning = true;
            Status = ServiceStatus.Starting;
            LastError = null;
            Notify();
        }

        try
        {
            if (!File.Exists(AppPaths.ConfigFile))
                TomlConfig.Save(AppPaths.ConfigFile, Config);
            else
                SaveConfig(Config);
            RewriteEnvFromCredentials();
            _controller.InstallAndStart(Config);
            var ok = await _controller.WaitUntilHealthyAsync(
                _health,
                Config.HealthUrl,
                TimeSpan.FromSeconds(25)).ConfigureAwait(false);
            lock (_gate)
            {
                if (ok)
                {
                    Status = ServiceStatus.Connected;
                    _consecutiveFailures = 0;
                    LastError = null;
                }
                else
                {
                    Status = ServiceStatus.Error;
                    LastError = "Connector did not become healthy in time. Check logs.";
                }
            }
        }
        catch (Exception ex)
        {
            lock (_gate)
            {
                Status = ServiceStatus.Error;
                LastError = ex.Message;
            }
        }

        Notify();
    }

    public Task StopAsync()
    {
        lock (_gate)
        {
            WantsRunning = false;
            Status = ServiceStatus.Stopped;
            LastError = null;
        }

        try
        {
            _controller.Stop();
        }
        catch (Exception ex)
        {
            lock (_gate)
            {
                Status = ServiceStatus.Error;
                LastError = ex.Message;
            }
        }

        Notify();
        return Task.CompletedTask;
    }

    private async Task AdoptExistingAsync()
    {
        await RefreshHealthAsync(allowRecover: false).ConfigureAwait(false);
        if (Status.IsConnected())
        {
            WantsRunning = true;
            Notify();
            return;
        }

        if (_controller.IsTaskInstalled() && HasActiveCredentials)
        {
            WantsRunning = true;
            await RecoverIfNeededAsync("adopt").ConfigureAwait(false);
        }
    }

    private async Task PollLoopAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                await Task.Delay(2500, ct).ConfigureAwait(false);
                await RefreshHealthAsync(allowRecover: true).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                break;
            }
            catch
            {
                // ignore transient poll errors
            }
        }
    }

    private async Task RefreshHealthAsync(bool allowRecover)
    {
        var healthy = await _health.IsHealthyAsync(Config.HealthUrl).ConfigureAwait(false);
        lock (_gate)
        {
            if (healthy)
            {
                _consecutiveFailures = 0;
                if (Status != ServiceStatus.Starting || WantsRunning)
                {
                    Status = ServiceStatus.Connected;
                    LastError = null;
                }
            }
            else
            {
                _consecutiveFailures++;
                if (Status != ServiceStatus.Starting && !WantsRunning)
                    Status = ServiceStatus.Stopped;
                else if (WantsRunning && _consecutiveFailures >= HealthFailureThreshold &&
                         Status != ServiceStatus.Starting)
                    Status = ServiceStatus.Stopped;
            }
        }

        Notify();

        if (allowRecover &&
            WantsRunning &&
            !healthy &&
            _consecutiveFailures >= HealthFailureThreshold)
        {
            await RecoverIfNeededAsync("health").ConfigureAwait(false);
        }
    }

    private async Task RecoverIfNeededAsync(string reason)
    {
        if (!WantsRunning || !HasActiveCredentials)
            return;
        try
        {
            _controller.Stop();
            await Task.Delay(500).ConfigureAwait(false);
            RewriteEnvFromCredentials();
            _controller.InstallAndStart(Config);
            var ok = await _controller.WaitUntilHealthyAsync(
                _health,
                Config.HealthUrl,
                TimeSpan.FromSeconds(20)).ConfigureAwait(false);
            lock (_gate)
            {
                if (ok)
                {
                    Status = ServiceStatus.Connected;
                    _consecutiveFailures = 0;
                    LastError = null;
                }
                else
                {
                    Status = ServiceStatus.Error;
                    LastError = $"Recovery failed ({reason}).";
                }
            }
        }
        catch (Exception ex)
        {
            lock (_gate)
            {
                Status = ServiceStatus.Error;
                LastError = ex.Message;
            }
        }

        Notify();
    }

    private void Notify() => Changed?.Invoke();
}
