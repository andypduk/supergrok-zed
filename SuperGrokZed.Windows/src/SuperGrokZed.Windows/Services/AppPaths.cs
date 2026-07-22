using System.Text;
using SuperGrokZed.Windows.Models;

namespace SuperGrokZed.Windows.Services;

public static class AppPaths
{
    public static string ConfigDirectory
    {
        get
        {
            var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            return Path.Combine(appData, "SuperGrokZed");
        }
    }

    public static string ConfigFile => Path.Combine(ConfigDirectory, "config.toml");
    public static string EnvFile => Path.Combine(ConfigDirectory, "env");

    public static string LogsDirectory
    {
        get
        {
            var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            return Path.Combine(local, "SuperGrokZed", "Logs");
        }
    }

    public static string AppRoot
    {
        get
        {
            var exe = Environment.ProcessPath;
            if (!string.IsNullOrEmpty(exe))
                return Path.GetDirectoryName(exe)!;
            return AppContext.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        }
    }

    public static string? FindConnectorRoot()
    {
        foreach (var candidate in new[]
                 {
                     Path.Combine(AppRoot, "Resources", "connector"),
                     Path.Combine(AppRoot, "connector"),
                 })
        {
            if (Directory.Exists(candidate))
                return candidate;
        }

        return null;
    }

    public static void EnsureDirectories()
    {
        Directory.CreateDirectory(ConfigDirectory);
        Directory.CreateDirectory(LogsDirectory);
    }
}

public static class TomlConfig
{
    public static Models.ConnectorConfig Load(string path)
    {
        var cfg = new Models.ConnectorConfig();
        if (!File.Exists(path))
            return cfg;

        string? section = null;
        foreach (var raw in File.ReadAllLines(path, Encoding.UTF8))
        {
            var line = raw.Trim();
            if (line.Length == 0 || line.StartsWith('#'))
                continue;
            if (line.StartsWith('[') && line.EndsWith(']'))
            {
                section = line[1..^1].Trim();
                continue;
            }

            var eq = line.IndexOf('=');
            if (eq <= 0)
                continue;
            var key = line[..eq].Trim();
            var value = Unquote(line[(eq + 1)..].Trim());

            if (string.Equals(section, "aliases", StringComparison.OrdinalIgnoreCase))
            {
                cfg.Aliases[key] = value;
                continue;
            }

            switch (key)
            {
                case "host":
                    cfg.Host = "127.0.0.1";
                    break;
                case "port" when int.TryParse(value, out var port):
                    cfg.Port = port;
                    break;
                case "default_model":
                    cfg.DefaultModel = value;
                    break;
                case "upstream":
                    cfg.Upstream = value;
                    break;
                case "request_timeout_s" when double.TryParse(value, out var rt):
                    cfg.RequestTimeoutS = rt;
                    break;
                case "connect_timeout_s" when double.TryParse(value, out var ct):
                    cfg.ConnectTimeoutS = ct;
                    break;
                case "max_retries" when int.TryParse(value, out var mr):
                    cfg.MaxRetries = mr;
                    break;
                case "log_level":
                    cfg.LogLevel = value;
                    break;
                case "log_prompts":
                    cfg.LogPrompts = value is "true" or "1" or "yes" or "on";
                    break;
                case "auth_mode":
                    cfg.AuthMode = Models.AuthModeExtensions.FromConfigValue(value);
                    break;
            }
        }

        cfg.Host = "127.0.0.1";
        return cfg;
    }

    public static void Save(string path, Models.ConnectorConfig cfg)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var sb = new StringBuilder();
        sb.AppendLine("# SuperGrok Zed Connector");
        sb.AppendLine($"host = {Q(cfg.Host)}");
        sb.AppendLine($"port = {cfg.Port}");
        sb.AppendLine($"default_model = {Q(cfg.DefaultModel)}");
        sb.AppendLine($"upstream = {Q(cfg.Upstream)}");
        sb.AppendLine($"request_timeout_s = {cfg.RequestTimeoutS}");
        sb.AppendLine($"connect_timeout_s = {cfg.ConnectTimeoutS}");
        sb.AppendLine($"max_retries = {cfg.MaxRetries}");
        sb.AppendLine($"log_level = {Q(cfg.LogLevel)}");
        sb.AppendLine($"log_prompts = {(cfg.LogPrompts ? "true" : "false")}");
        sb.AppendLine($"auth_mode = {Q(cfg.AuthMode.ToConfigValue())}");
        sb.AppendLine();
        sb.AppendLine("[aliases]");
        foreach (var pair in cfg.Aliases.OrderBy(p => p.Key, StringComparer.Ordinal))
            sb.AppendLine($"{pair.Key} = {Q(pair.Value)}");
        File.WriteAllText(path, sb.ToString(), Encoding.UTF8);
    }

    public static void WriteEnvFile(
        string path,
        Models.AuthMode mode,
        string? apiKey,
        Models.OAuthTokens? oauth)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        string body;
        if (mode == Models.AuthMode.ApiKey)
        {
            body = $"XAI_API_KEY={BashQuote(apiKey ?? "")}\n";
        }
        else if (oauth is { HasUsableSession: true })
        {
            body =
                $"XAI_ACCESS_TOKEN={BashQuote(oauth.AccessToken)}\n" +
                $"XAI_REFRESH_TOKEN={BashQuote(oauth.RefreshToken)}\n" +
                $"XAI_TOKEN_EXPIRES_AT={BashQuote(((long)oauth.ExpiresAt).ToString())}\n";
        }
        else
        {
            body = "# oauth — sign in with xAI in SuperGrok for Zed\n";
        }

        File.WriteAllText(path, body, Encoding.UTF8);
    }

    public static Models.OAuthTokens? ReadOAuthFromEnv(string path)
    {
        if (!File.Exists(path))
            return null;
        string? access = null, refresh = null;
        double? expires = null;
        foreach (var raw in File.ReadAllLines(path))
        {
            var line = raw.Trim();
            if (line.Length == 0 || line.StartsWith('#') || !line.Contains('='))
                continue;
            var eq = line.IndexOf('=');
            var key = line[..eq];
            var value = UnquoteEnv(line[(eq + 1)..]);
            switch (key)
            {
                case "XAI_ACCESS_TOKEN":
                    access = value;
                    break;
                case "XAI_REFRESH_TOKEN":
                    refresh = value;
                    break;
                case "XAI_TOKEN_EXPIRES_AT" when double.TryParse(value, out var e):
                    expires = e;
                    break;
            }
        }

        if (string.IsNullOrEmpty(access) || string.IsNullOrEmpty(refresh))
            return null;
        return new Models.OAuthTokens
        {
            AccessToken = access,
            RefreshToken = refresh,
            ExpiresAt = expires ?? 0,
        };
    }

    private static string Q(string value) =>
        "\"" + value.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\"";

    private static string Unquote(string raw)
    {
        if (raw.Length >= 2 && raw[0] == '"' && raw[^1] == '"')
            return raw[1..^1].Replace("\\\"", "\"").Replace("\\\\", "\\");
        if (raw.Length >= 2 && raw[0] == '\'' && raw[^1] == '\'')
            return raw[1..^1];
        return raw;
    }

    private static string BashQuote(string value) =>
        "'" + value.Replace("'", "'\\''") + "'";

    private static string UnquoteEnv(string raw)
    {
        var s = raw.Trim();
        if (s.Length >= 2 && s[0] == '\'' && s[^1] == '\'')
            return s[1..^1].Replace("'\\''", "'");
        return Unquote(s);
    }
}
