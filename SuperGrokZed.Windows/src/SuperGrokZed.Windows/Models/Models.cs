namespace SuperGrokZed.Windows.Models;

public enum AuthMode
{
    ApiKey,
    OAuth
}

public static class AuthModeExtensions
{
    public static string ToConfigValue(this AuthMode mode) =>
        mode == AuthMode.OAuth ? "oauth" : "api_key";

    public static AuthMode FromConfigValue(string? value) =>
        string.Equals(value?.Trim(), "oauth", StringComparison.OrdinalIgnoreCase)
            ? AuthMode.OAuth
            : AuthMode.ApiKey;

    public static string DisplayName(this AuthMode mode) =>
        mode == AuthMode.OAuth ? "Subscription (OAuth)" : "API key";
}

public sealed class ConnectorConfig
{
    public string Host { get; set; } = "127.0.0.1";
    public int Port { get; set; } = 8787;
    public string DefaultModel { get; set; } = "grok-4.5";
    public string Upstream { get; set; } = "https://api.x.ai/v1";
    public double RequestTimeoutS { get; set; } = 600;
    public double ConnectTimeoutS { get; set; } = 10;
    public int MaxRetries { get; set; } = 2;
    public string LogLevel { get; set; } = "info";
    public bool LogPrompts { get; set; }
    public AuthMode AuthMode { get; set; } = AuthMode.ApiKey;
    public Dictionary<string, string> Aliases { get; set; } = new(StringComparer.Ordinal)
    {
        ["supergrok"] = "grok-4.5",
        ["grok"] = "grok-4.5",
    };

    public string HealthUrl => $"http://{Host}:{Port}/healthz";
    public string OpenAiBaseUrl => $"http://{Host}:{Port}/v1";
}

public sealed class OAuthTokens
{
    public string AccessToken { get; set; } = "";
    public string RefreshToken { get; set; } = "";
    public double ExpiresAt { get; set; }

    public bool HasUsableSession =>
        !string.IsNullOrWhiteSpace(AccessToken) && !string.IsNullOrWhiteSpace(RefreshToken);
}

public enum ServiceStatus
{
    Stopped,
    Starting,
    Connected,
    Error
}

public static class ServiceStatusExtensions
{
    public static string Title(this ServiceStatus status) => status switch
    {
        ServiceStatus.Starting => "Starting…",
        ServiceStatus.Connected => "Connected",
        ServiceStatus.Error => "Error",
        _ => "Stopped",
    };

    public static bool IsConnected(this ServiceStatus status) => status == ServiceStatus.Connected;
}
