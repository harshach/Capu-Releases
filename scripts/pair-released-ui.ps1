param([Parameter(Mandatory=$true)][string]$TicketPath)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
. (Join-Path $PSScriptRoot 'workspace-automation.ps1')
$auto = [Windows.Automation.AutomationElement]
$child = [Windows.Automation.TreeScope]::Children
$tree = [Windows.Automation.TreeScope]::Descendants
function Find-Control($parent, $scope, $name, $type, $waitSeconds=65) {
    $deadline = [DateTime]::UtcNow.AddSeconds($waitSeconds)
    $kind = [Windows.Automation.PropertyCondition]::new($auto::ControlTypeProperty, $type)
    $condition = $kind
    if ($name) {
        $title = [Windows.Automation.PropertyCondition]::new($auto::NameProperty, $name)
        $condition = [Windows.Automation.AndCondition]::new($kind,$title)
    }
    do {
        try {
            foreach ($match in (Get-CapuAutomationSurface $parent).FindAll($scope,$condition)) {
                if (!$match.Current.IsOffscreen) { return $match }
                if ($name -eq 'Continue to Capu') {
                    $scroll = $null
                    try {
                        if ($match.TryGetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern, [ref]$scroll)) {
                            $scroll.ScrollIntoView()
                        } else { $match.SetFocus() }
                        if (!$match.Current.IsOffscreen) { return $match }
                    } catch [System.InvalidOperationException] {}
                }
            }
        } catch [Windows.Automation.ElementNotAvailableException] {}
        Start-Sleep -Milliseconds 350
    } while ([DateTime]::UtcNow -lt $deadline)
    if($parent.Current.Name -eq 'Capu') {
        $surface=Get-CapuAutomationSurface $parent
        $buttons=$surface.FindAll($tree,[Windows.Automation.PropertyCondition]::new($auto::ControlTypeProperty,[Windows.Automation.ControlType]::Button))
        Write-Host ("Visible workspace actions: "+(@($buttons|Where-Object {!$_.Current.IsOffscreen}|ForEach-Object {$_.Current.Name}|Where-Object {$_.Length -lt 140}|Select-Object -First 30) -join ', '))
    }
    throw "No visible $type control called '$name'."
}
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class PairingPointer {
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr handle);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags,uint x,uint y,uint data,UIntPtr extra);
}
'@
[void][PairingPointer]::SetProcessDPIAware()
function Open-MachinePicker($window) {
    $target=Find-Control $window $tree 'Machines' ([Windows.Automation.ControlType]::Button)
    $rect=$target.Current.BoundingRectangle
    [void][PairingPointer]::SetForegroundWindow([IntPtr]$window.Current.NativeWindowHandle)
    Start-Sleep -Milliseconds 200
    [void][PairingPointer]::SetCursorPos([int]($rect.X+$rect.Width/2),[int]($rect.Y+$rect.Height/2))
    [PairingPointer]::mouse_event(2,0,0,0,[UIntPtr]::Zero)
    Start-Sleep -Milliseconds 80
    [PairingPointer]::mouse_event(4,0,0,0,[UIntPtr]::Zero)
    Write-Host "Opened the machine picker at its visible Windows control ($rect)."
}
function Press-Button($window, $label) {
    $button = Find-Control $window $tree $label ([Windows.Automation.ControlType]::Button)
    Invoke-CapuAutomationButton $button
}
$installed = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Capu.Windows'
$directory = Join-Path $installed.InstallLocation $installed.BuildFolder
Start-Process (Join-Path $directory Capu.exe)
$rootWindow = Find-Control $auto::RootElement $child 'Capu' ([Windows.Automation.ControlType]::Window)
Press-Button $rootWindow 'Pair a machine'
$edit = Find-Control $rootWindow $tree '' ([Windows.Automation.ControlType]::Edit)
$edit.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue([IO.File]::ReadAllText($TicketPath).Trim())
Press-Button $rootWindow 'Pair'
$labelFile = Join-Path $env:RUNNER_TEMP 'release-workspace-label'
python (Join-Path $PSScriptRoot 'release-paired-session.py') $labelFile
if ($LASTEXITCODE -ne 0) { throw 'The paired session check failed.' }
$label = [IO.File]::ReadAllText($labelFile)
$null=Find-Control $rootWindow $tree 'Pairing fixture' ([Windows.Automation.ControlType]::Button)
Open-MachinePicker $rootWindow
Press-Button $rootWindow $label
Press-Button $rootWindow 'Settings'
Press-Button $rootWindow 'Workspace tools'
$toolWindow = Find-Control $auto::RootElement $child ('Capu ' + [char]0x00b7 + ' Set up') ([Windows.Automation.ControlType]::Window)
$deadline = [DateTime]::UtcNow.AddSeconds(90)
do {
    $labels = @($toolWindow.FindAll($tree,[Windows.Automation.Condition]::TrueCondition) |
        ForEach-Object { $_.Current.Name } | Where-Object { $_ })
    if (($labels -contains 'Codex') -and ($labels -contains 'Installed') -and
        ($labels -match 'to install tools or configure accounts')) { break }
    Start-Sleep -Milliseconds 450
} while ([DateTime]::UtcNow -lt $deadline)
if (!($labels -contains 'Installed') -or !($labels -contains 'Codex') -or
    !($labels -match 'to install tools or configure accounts')) { throw "No live Linux agent inventory in Workspace tools: $($labels -join ', ')" }
if ($labels -contains 'Sign in to GitHub') { throw 'Owner login was offered on a paired machine.' }
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class CaptureWorkspaceWindow {
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr hdc, uint flags);
}
'@
$bounds = $toolWindow.Current.BoundingRectangle
$bitmap = [Drawing.Bitmap]::new([int]$bounds.Width, [int]$bounds.Height)
$graphics = [Drawing.Graphics]::FromImage($bitmap)
try {
    $dc = $graphics.GetHdc()
    try { $captured = [CaptureWorkspaceWindow]::PrintWindow([IntPtr]$toolWindow.Current.NativeWindowHandle,$dc,2) }
    finally { $graphics.ReleaseHdc($dc) }
    if (!$captured) { throw 'Could not capture the paired workspace.' }
    $bitmap.Save((Join-Path $env:RUNNER_TEMP 'paired-tools.png'),[Drawing.Imaging.ImageFormat]::Png)
} finally { $graphics.Dispose(); $bitmap.Dispose() }
Write-Host 'Windows Home paired the Linux Host. Workspace tools showed the remote Codex installation and identified where accounts are managed.'
Press-Button $toolWindow 'Continue to Capu'
