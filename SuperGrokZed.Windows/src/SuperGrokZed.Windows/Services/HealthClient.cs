namespace SuperGrokZed.Windows.Services;

public sealed class HealthClient
{
    private readonly HttpClient _http = new()
    {
        Timeout = TimeSpan.FromSeconds(2),
    };

    public async Task<bool> IsHealthyAsync(string url, CancellationToken ct = default)
    {
        try
        {
            using var resp = await _http.GetAsync(url, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode)
                return false;
            var body = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            return body.Contains("ok", StringComparison.OrdinalIgnoreCase);
        }
        catch
        {
            return false;
        }
    }
}
