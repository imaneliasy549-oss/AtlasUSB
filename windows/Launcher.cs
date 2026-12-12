using System;
using System.IO;
using System.Text;
using System.Diagnostics;
using System.Security.Principal;
using System.Reflection;

// Keep the console owner alive through elevation, script startup and unexpected exits.
class AtlasUSB {
    static readonly string Log = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AtlasUSB", "startup.log");
    static readonly object Sync = new object();
    static void Record(string message) {
        lock(Sync) {
            Console.Error.WriteLine(message);
            try {
                Directory.CreateDirectory(Path.GetDirectoryName(Log));
                File.AppendAllText(Log, DateTime.UtcNow.ToString("s") + "Z " + message + Environment.NewLine);
            } catch (Exception e) { Console.Error.WriteLine("Cannot save diagnostic log: " + e.Message); }
        }
    }
    static int Run(string mode) {
        bool test = mode == "--self-test";
        if (!test && mode != "" && mode != "--admin") throw new ArgumentException("Supported option: --self-test");
        string exe = Assembly.GetExecutingAssembly().Location;
        if (!test && !new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator)) {
            if (mode == "--admin") throw new Exception("Administrator access was not granted.");
            var elevated = new ProcessStartInfo(exe, "--admin") { UseShellExecute=true, Verb="runas" };
            using (var child=Process.Start(elevated)) {
                if (child==null) throw new Exception("Windows could not start the elevated process.");
                child.WaitForExit();
                return child.ExitCode;
            }
        }
        // Load the bundled resource from this executable. No commands are built from user paths.
        string command = "$ErrorActionPreference='Stop'; try { " +
            "$a=[Reflection.Assembly]::LoadFile($env:ATLAS_BINARY); " +
            "$reader=New-Object IO.StreamReader($a.GetManifestResourceStream('AtlasUSB.ps1')); " +
            "$body=$reader.ReadToEnd(); $reader.Dispose(); " +
            "& ([scriptblock]::Create($body)) " + (test ? "-SelfTest " : "") +
            "} catch { [Console]::Error.WriteLine(($_ | Out-String) + $_.ScriptStackTrace); exit 1 }";
        var info = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
            "-NoLogo -NoProfile -STA -Command \"" + command + "\"");
        info.UseShellExecute=false;
        info.WorkingDirectory=Environment.SystemDirectory;
        info.EnvironmentVariables["ATLAS_BINARY"]=exe;
        info.RedirectStandardError=true;
        using (var ps = new Process()) {
            ps.StartInfo=info;
            ps.ErrorDataReceived += delegate(object sender, DataReceivedEventArgs e) { if(e.Data!=null) Record(e.Data); };
            ps.Start();
            ps.BeginErrorReadLine();
            ps.WaitForExit();
            return ps.ExitCode;
        }
    }
    static int Main(string[] args) {
        int result=1;
        string mode=args.Length==0 ? "" : args[0];
        try {
            Console.WriteLine("Starting AtlasUSB 0.0.2 ...");
            result=Run(mode);
            if(result!=0) Record("AtlasUSB exited with code " + result);
        } catch(Exception e) { Record(e.ToString()); }
        if(result!=0) {
            Console.Error.WriteLine("Diagnostic log: " + Log);
            if(mode!="--self-test" && !Console.IsInputRedirected) {
                Console.WriteLine("Press Enter to close.");
                Console.ReadLine();
            }
        }
        return result;
    }
}
