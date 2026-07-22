using System.Runtime.Versioning;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using SuperGrokZed.Windows.Models;

namespace SuperGrokZed.Windows.Services;

[SupportedOSPlatform("windows")]
public sealed class CredentialStore
{
    private static readonly byte[] Entropy = Encoding.UTF8.GetBytes("com.andypduk.supergrok-zed");
    private readonly string _apiKeyPath;
    private readonly string _oauthPath;

    public CredentialStore()
    {
        var dir = Path.Combine(AppPaths.ConfigDirectory, "credentials");
        Directory.CreateDirectory(dir);
        _apiKeyPath = Path.Combine(dir, "api-key.dpapi");
        _oauthPath = Path.Combine(dir, "oauth.dpapi");
    }

    public void SaveApiKey(string key) => WriteProtected(_apiKeyPath, Encoding.UTF8.GetBytes(key));

    public string? LoadApiKey()
    {
        var bytes = ReadProtected(_apiKeyPath);
        if (bytes is null || bytes.Length == 0)
            return null;
        var value = Encoding.UTF8.GetString(bytes).Trim();
        return string.IsNullOrEmpty(value) ? null : value;
    }

    public void DeleteApiKey()
    {
        if (File.Exists(_apiKeyPath))
            File.Delete(_apiKeyPath);
    }

    public void SaveOAuthTokens(OAuthTokens tokens)
    {
        var json = JsonSerializer.Serialize(tokens);
        WriteProtected(_oauthPath, Encoding.UTF8.GetBytes(json));
    }

    public OAuthTokens? LoadOAuthTokens()
    {
        var bytes = ReadProtected(_oauthPath);
        if (bytes is null || bytes.Length == 0)
            return null;
        try
        {
            return JsonSerializer.Deserialize<OAuthTokens>(Encoding.UTF8.GetString(bytes));
        }
        catch
        {
            return null;
        }
    }

    public void DeleteOAuthTokens()
    {
        if (File.Exists(_oauthPath))
            File.Delete(_oauthPath);
    }

    private static void WriteProtected(string path, byte[] data)
    {
        var protectedBytes = ProtectedData.Protect(data, Entropy, DataProtectionScope.CurrentUser);
        File.WriteAllBytes(path, protectedBytes);
    }

    private static byte[]? ReadProtected(string path)
    {
        if (!File.Exists(path))
            return null;
        try
        {
            var protectedBytes = File.ReadAllBytes(path);
            return ProtectedData.Unprotect(protectedBytes, Entropy, DataProtectionScope.CurrentUser);
        }
        catch
        {
            return null;
        }
    }
}
