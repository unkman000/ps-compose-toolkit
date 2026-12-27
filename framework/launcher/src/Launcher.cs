// Launcher.cs - PowerShell スクリプトのキッカー (配布時専用)
using System;
using System.Diagnostics;
using System.IO;
using System.Windows;

internal static class Launcher
{
    [STAThread]
    private static int Main(string[] args)
    {
        try
        {
            string baseDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
            string mainPs1 = Path.Combine(baseDir, "framework", "scripts", "main.ps1");

            if (!File.Exists(mainPs1))
            {
                MessageBox.Show("main.ps1 not found:\n" + mainPs1, "Launcher Error");
                return 1;
            }

            string psArgs = string.Format(
                "-NoProfile -ExecutionPolicy Bypass -STA -File \"{0}\" " +
                "-DbPath \"{1}\\data\\data.accdb\" " +
                "-SqlDir \"{1}\\framework\\sql\" " +
                "-FormsDir \"{1}\\framework\\forms\" " +
                "-ConfigPath \"{1}\\framework\\config\\app.config.json\" " +
                "-AppsDir \"{1}\\apps\" " +
                "-BaseDir \"{1}\"",
                mainPs1, baseDir);

            ProcessStartInfo psi = new ProcessStartInfo
            {
                FileName        = "powershell.exe",
                Arguments       = psArgs,
                UseShellExecute = false,
                CreateNoWindow  = true,
                WorkingDirectory = baseDir
            };

            using (Process proc = Process.Start(psi))
            {
                proc.WaitForExit();
                return proc.ExitCode;
            }
        }
        catch (Exception ex)
        {
            MessageBox.Show("Launcher Fatal:\n" + ex.Message, "Launcher Error");
            return 2;
        }
    }
}
