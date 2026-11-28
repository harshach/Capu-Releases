# Exercise the setup watchdog before WebView2 finishes creating its first window.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Executable)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class SetupStartupTest {
    public static void SignalStartupTimer(IntPtr window) { SendMessage(window, 0x0113, new UIntPtr(2), IntPtr.Zero); }
    [DllImport("user32.dll")] private static extern IntPtr SendMessage(IntPtr h, uint msg, UIntPtr w, IntPtr l);
    public static IntPtr Status(IntPtr parent) { return FindWindowEx(parent, IntPtr.Zero, "Static", null); }
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder text, int size);
}
'@
$app = Start-Process -FilePath $Executable -ArgumentList '--environment' -PassThru
try {
    $until = [DateTime]::UtcNow.AddSeconds(45)
    do {
        $app.Refresh()
        if ($app.HasExited) { throw "Setup exited with $($app.ExitCode)." }
        $window = $app.MainWindowHandle
        $status = [IntPtr]::Zero
        if ($window -ne [IntPtr]::Zero) {
            $status = [SetupStartupTest]::Status($window)
        }
        if ($status -eq [IntPtr]::Zero) { Start-Sleep -Milliseconds 10 }
    } until ($status -ne [IntPtr]::Zero -or [DateTime]::UtcNow -gt $until)
    if ($status -eq [IntPtr]::Zero) { throw "The native setup status did not appear in '$($app.MainWindowTitle)'." }
    # WM_TIMER with the startupTimer ID sends the same message Windows posts after 30 seconds.
    [SetupStartupTest]::SignalStartupTimer($window)
    $message = [Text.StringBuilder]::new(256)
    [void][SetupStartupTest]::GetWindowText($status,$message,$message.Capacity)
    if (!$message.ToString().StartsWith('Waiting for the setup page')) {
        throw "Setup did not enter its slow-start state: $message"
    }
    $root = [Windows.Automation.AutomationElement]::FromHandle($window)
    $named = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'Workspace tools')
    $until = [DateTime]::UtcNow.AddMinutes(3)
    do {
        foreach ($control in $root.FindAll([Windows.Automation.TreeScope]::Descendants,$named)) {
            if (!$control.Current.IsOffscreen) {
                Write-Output 'The interactive setup page appeared after its startup timer elapsed.'
                return
            }
        }
        Start-Sleep -Milliseconds 250
    } until ([DateTime]::UtcNow -gt $until)
    throw 'The setup page never replaced its slow-start controls.'
} finally {
    if (!$app.HasExited) { [void]$app.CloseMainWindow(); [void]$app.WaitForExit(10000) }
    $app.Dispose()
}
