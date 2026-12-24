using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

internal static class ConsoleSession
{
    private sealed class Agent
    {
        public string exe { get; set; }
        public string flags { get; set; }
    }

    private sealed class Settings
    {
        public bool icons { get; set; }
        public string[] pathDirs { get; set; }
        public Dictionary<string, Agent> agents { get; set; }
    }

    [STAThread]
    private static int Main(string[] args)
    {
        try
        {
            if (args.Length != 1 && args.Length != 2)
                throw new ArgumentException("expected an agent name and optional arguments");

            string name = args[0].ToLowerInvariant();
            string config = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "agents.json");
            var settings = new JavaScriptSerializer().Deserialize<Settings>(File.ReadAllText(config));
            Agent agent;
            if (name == "shell")
            {
                agent = new Agent
                {
                    exe = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
                    flags = "-NoLogo"
                };
            }
            else if (!settings.agents.TryGetValue(name, out agent))
            {
                throw new ArgumentException("unknown agent " + name);
            }

            var arguments = new List<string>(agent.flags.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries));
            if (args.Length == 2)
            {
                // The 'a' prefix distinguishes a single empty argument from no arguments.
                arguments.AddRange(Encoding.UTF8.GetString(Convert.FromBase64String(args[1].Substring(1))).Split('\0'));
            }

            Console.Title = "yolowin " + name + " - " + new DirectoryInfo(Environment.CurrentDirectory).Name;
            if (settings.icons && name != "shell")
                ConsoleIcon.Apply(name);

            // Attach the supervisor first so every child is contained from its first instruction.
            SessionJob.Join();
            Console.CancelKeyPress += (sender, e) => { e.Cancel = true; };
            using (Process host = SessionJob.WatchHost())
            using (Process child = Process.Start(GetStartInfo(agent.exe, arguments, settings.pathDirs)))
            {
                child.WaitForExit();
                return child.ExitCode;
            }
        }
        catch (Exception e)
        {
            Console.Error.WriteLine("yolowin: " + e.Message);
            return 1;
        }
    }

    private static ProcessStartInfo GetStartInfo(string exe, List<string> args, string[] pathDirs)
    {
        var info = new ProcessStartInfo(exe) { UseShellExecute = false };
        if (exe.EndsWith(".cmd", StringComparison.OrdinalIgnoreCase) ||
            exe.EndsWith(".bat", StringComparison.OrdinalIgnoreCase))
        {
            info.FileName = Path.Combine(Environment.SystemDirectory, "cmd.exe");
            if (args.Any(arg => arg.IndexOfAny(new[] { '\r', '\n' }) >= 0))
                throw new ArgumentException("batch agents do not accept line breaks in arguments");
            // Batch shims reparse arguments through %*. Escape both cmd parsing passes.
            info.Arguments = "/d /v:off /s /c \"" + EscapeCmd(exe) + " " +
                string.Join(" ", args.Select(arg => EscapeCmd(EscapeCmd(Quote(arg))))) + "\"";
        }
        else
        {
            info.Arguments = string.Join(" ", args.Select(Quote));
        }

        info.EnvironmentVariables["DISABLE_AUTOUPDATER"] = "1";
        if (pathDirs.Length != 0)
            info.EnvironmentVariables["PATH"] = string.Join(";", pathDirs) + ";" + info.EnvironmentVariables["PATH"];
        return info;
    }

    private static string Quote(string arg)
    {
        // Escape quotes and the backslashes that precede them or the closing quote.
        string escaped = Regex.Replace(arg, @"(\\*)""", "$1$1\\\"");
        return "\"" + Regex.Replace(escaped, @"\\+$", "$0$0") + "\"";
    }

    private static string EscapeCmd(string text)
    {
        return Regex.Replace(text, @"([()\][%!^""\x60<>&|;, *?])", "^$1");
    }
}
