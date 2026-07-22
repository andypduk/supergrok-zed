using System.Runtime.Versioning;
using Microsoft.Win32.TaskScheduler;
using SuperGrokZed.Windows.Models;
using Task = System.Threading.Tasks.Task;

namespace SuperGrokZed.Windows.Services;

[SupportedOSPlatform("windows")]
public sealed class ServiceController
{
    public const string TaskName = "SuperGrokZedConnector";

    public (string Executable, string Arguments) ResolveServeCommand()
    {
        var root = AppPaths.FindConnectorRoot();
        if (root is null)
        {
            throw new InvalidOperationException(
                "Bundled connector is missing. Reinstall SuperGrok for Zed or run the connector bundle step.");
        }

        foreach (var name in new[] { "Scripts\\python.exe", "Scripts\\python", "python\\python.exe" })
        {
            var python = Path.Combine(root, name);
            if (File.Exists(python))
                return (python, "-m supergrok_zed serve");
        }

        var script = Path.Combine(root, "Scripts", "supergrok-zed.exe");
        if (File.Exists(script))
            return (script, "serve");

        throw new InvalidOperationException(
            "Bundled connector is missing a python executable under Resources\\connector.");
    }

    public bool IsTaskInstalled()
    {
        using var ts = new TaskService();
        return ts.GetTask(TaskName) is not null;
    }

    public void InstallAndStart(ConnectorConfig config)
    {
        AppPaths.EnsureDirectories();
        var (exe, args) = ResolveServeCommand();
        var logs = AppPaths.LogsDirectory;
        Directory.CreateDirectory(logs);
        var stdout = Path.Combine(logs, "stdout.log");
        var stderr = Path.Combine(logs, "stderr.log");
        var envFile = AppPaths.EnvFile;

        // cmd.exe sets host/port/env path then launches python with log redirection.
        var cmdArgs =
            $"/c set SUPERGROK_ZED_HOST={QuoteCmd(config.Host)}&& " +
            $"set SUPERGROK_ZED_PORT={QuoteCmd(config.Port.ToString())}&& " +
            $"set SUPERGROK_ZED_ENV={QuoteCmd(envFile)}&& " +
            $"{QuoteCmd(exe)} {args} >> {QuoteCmd(stdout)} 2>> {QuoteCmd(stderr)}";

        using var ts = new TaskService();
        try { ts.RootFolder.DeleteTask(TaskName); } catch { /* not present */ }

        var td = ts.NewTask();
        td.RegistrationInfo.Description = "SuperGrok Zed local OpenAI-compatible connector";
        td.RegistrationInfo.Author = "SuperGrok for Zed";
        td.Triggers.Add(new LogonTrigger { Enabled = true });
        td.Actions.Add(new ExecAction("cmd.exe", cmdArgs, Path.GetDirectoryName(exe)));
        td.Settings.AllowDemandStart = true;
        td.Settings.DisallowStartIfOnBatteries = false;
        td.Settings.StopIfGoingOnBatteries = false;
        td.Settings.ExecutionTimeLimit = TimeSpan.Zero;
        td.Settings.MultipleInstances = TaskInstancesPolicy.IgnoreNew;
        td.Settings.StartWhenAvailable = true;
        td.Settings.RestartCount = 3;
        td.Settings.RestartInterval = TimeSpan.FromMinutes(1);
        td.Principal.RunLevel = TaskRunLevel.LUA;
        td.Principal.LogonType = TaskLogonType.InteractiveToken;

        ts.RootFolder.RegisterTaskDefinition(
            TaskName,
            td,
            TaskCreation.CreateOrUpdate,
            null,
            null,
            TaskLogonType.InteractiveToken);

        ts.GetTask(TaskName)?.Run();
    }

    public void Stop()
    {
        using var ts = new TaskService();
        var task = ts.GetTask(TaskName);
        if (task is null)
            return;
        try
        {
            task.Stop();
        }
        catch
        {
            // ignore
        }

        try { ts.RootFolder.DeleteTask(TaskName); } catch { /* ignore */ }
    }

    public async Task<bool> WaitUntilHealthyAsync(
        HealthClient health,
        string healthUrl,
        TimeSpan timeout,
        CancellationToken ct = default)
    {
        var deadline = DateTime.UtcNow + timeout;
        while (DateTime.UtcNow < deadline)
        {
            ct.ThrowIfCancellationRequested();
            if (await health.IsHealthyAsync(healthUrl, ct).ConfigureAwait(false))
                return true;
            await Task.Delay(400, ct).ConfigureAwait(false);
        }

        return false;
    }

    private static string QuoteCmd(string value)
    {
        if (string.IsNullOrEmpty(value))
            return "\"\"";
        if (value.IndexOfAny([' ', '\t', '"', '&', '<', '>', '|', '^', '%']) >= 0)
            return "\"" + value.Replace("\"", "\"\"") + "\"";
        return value;
    }
}
