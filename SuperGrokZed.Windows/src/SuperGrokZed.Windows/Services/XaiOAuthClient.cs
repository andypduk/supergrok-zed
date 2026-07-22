using System.Collections.Specialized;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using SuperGrokZed.Windows.Models;

namespace SuperGrokZed.Windows.Services;

public sealed class OAuthError : Exception
{
    public OAuthError(string message) : base(message) { }
}

public static class XaiOAuthClient
{
    public const string ClientId = "b1a00492-073a-47ea-816f-4c329264a828";
    public const string AuthorizeUrl = "https://auth.x.ai/oauth2/authorize";
    public const string TokenUrl = "https://auth.x.ai/oauth2/token";
    public const string RedirectUri = "http://127.0.0.1:56121/callback";
    public const string Scope = "openid profile email offline_access grok-cli:access api:access";
    public const int CallbackPort = 56121;

    public static async Task<OAuthTokens> SignInAsync(
        TimeSpan? timeout = null,
        CancellationToken ct = default)
    {
        var verifier = RandomUrlSafe(64);
        var challenge = CodeChallengeS256(verifier);
        var state = RandomUrlSafe(32);
        var timeoutTs = timeout ?? TimeSpan.FromSeconds(180);

        using var listener = new HttpListener();
        listener.Prefixes.Add($"http://127.0.0.1:{CallbackPort}/");
        try
        {
            listener.Start();
        }
        catch (HttpListenerException ex)
        {
            if (ex.ErrorCode is 32 or 183 or 5)
                throw new OAuthError("Port 56121 is in use. Close the other app using it, then try again.");
            throw new OAuthError($"Could not start sign-in listener: {ex.Message}");
        }

        var authUrl =
            $"{AuthorizeUrl}?response_type=code" +
            $"&client_id={Uri.EscapeDataString(ClientId)}" +
            $"&redirect_uri={Uri.EscapeDataString(RedirectUri)}" +
            $"&scope={Uri.EscapeDataString(Scope)}" +
            $"&state={Uri.EscapeDataString(state)}" +
            $"&code_challenge={Uri.EscapeDataString(challenge)}" +
            "&code_challenge_method=S256" +
            "&plan=generic" +
            "&referrer=supergrok-zed";

        try
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
            {
                FileName = authUrl,
                UseShellExecute = true,
            });
        }
        catch (Exception ex)
        {
            listener.Stop();
            throw new OAuthError($"Could not open browser: {ex.Message}");
        }

        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(timeoutTs);

        HttpListenerContext ctx;
        try
        {
            ctx = await listener.GetContextAsync().WaitAsync(cts.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            listener.Stop();
            throw new OAuthError("Sign-in timed out. Try again.");
        }

        var req = ctx.Request;
        var code = req.QueryString["code"];
        var returnedState = req.QueryString["state"];
        var responseHtml =
            "<html><body><h1>Signed in</h1><p>You can close this window and return to SuperGrok for Zed.</p></body></html>";
        var buffer = Encoding.UTF8.GetBytes(responseHtml);
        ctx.Response.ContentType = "text/html; charset=utf-8";
        ctx.Response.ContentLength64 = buffer.Length;
        await ctx.Response.OutputStream.WriteAsync(buffer, cts.Token).ConfigureAwait(false);
        ctx.Response.OutputStream.Close();
        listener.Stop();

        if (string.IsNullOrEmpty(code) || string.IsNullOrEmpty(returnedState))
            throw new OAuthError("No authorization code received.");
        if (!string.Equals(returnedState, state, StringComparison.Ordinal))
            throw new OAuthError("OAuth state mismatch. Try signing in again.");

        return await ExchangeCodeAsync(code, verifier, cts.Token).ConfigureAwait(false);
    }

    private static async Task<OAuthTokens> ExchangeCodeAsync(
        string code,
        string verifier,
        CancellationToken ct)
    {
        using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(30) };
        using var content = new FormUrlEncodedContent(new Dictionary<string, string>
        {
            ["grant_type"] = "authorization_code",
            ["code"] = code,
            ["redirect_uri"] = RedirectUri,
            ["client_id"] = ClientId,
            ["code_verifier"] = verifier,
        });
        using var resp = await http.PostAsync(TokenUrl, content, ct).ConfigureAwait(false);
        var body = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
        if (!resp.IsSuccessStatusCode)
            throw new OAuthError($"Token exchange failed: {body[..Math.Min(body.Length, 200)]}");

        using var doc = JsonDocument.Parse(body);
        var root = doc.RootElement;
        if (!root.TryGetProperty("access_token", out var accessEl) ||
            accessEl.GetString() is not { Length: > 0 } access)
        {
            throw new OAuthError("Invalid OAuth response from xAI.");
        }

        var refresh = root.TryGetProperty("refresh_token", out var refreshEl)
            ? refreshEl.GetString() ?? ""
            : "";
        var expiresIn = root.TryGetProperty("expires_in", out var expEl) && expEl.TryGetDouble(out var e)
            ? e
            : 3600d;

        return new OAuthTokens
        {
            AccessToken = access,
            RefreshToken = refresh,
            ExpiresAt = DateTimeOffset.UtcNow.ToUnixTimeSeconds() + expiresIn,
        };
    }

    private static string RandomUrlSafe(int n)
    {
        var bytes = RandomNumberGenerator.GetBytes(n);
        return Convert.ToBase64String(bytes)
            .TrimEnd('=')
            .Replace('+', '-')
            .Replace('/', '_')[..n];
    }

    private static string CodeChallengeS256(string verifier)
    {
        var hash = SHA256.HashData(Encoding.UTF8.GetBytes(verifier));
        return Convert.ToBase64String(hash).TrimEnd('=').Replace('+', '-').Replace('/', '_');
    }
}
