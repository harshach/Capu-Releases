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
function Press-Button($window, $label) {
    $button = Find-Control $window $tree $label ([Windows.Automation.ControlType]::Button)
    Invoke-CapuAutomationButton $button
}
$installed = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Capu.Windows'
$directory = Join-Path $installed.InstallLocation $installed.BuildFolder
$app = Start-Process (Join-Path $directory Capu.exe) -PassThru
$end = [DateTime]::UtcNow.AddSeconds(65)
do {
    $app.Refresh()
    if ($app.HasExited) { throw "Capu exited with $($app.ExitCode)." }
    if ($app.MainWindowHandle -eq [IntPtr]::Zero) { Start-Sleep -Milliseconds 250 }
} until ($app.MainWindowHandle -ne [IntPtr]::Zero -or [DateTime]::UtcNow -gt $end)
if ($app.MainWindowHandle -eq [IntPtr]::Zero) { throw 'The new Capu window did not appear.' }
$rootWindow = $auto::FromHandle($app.MainWindowHandle)
Press-Button $rootWindow 'Pair a machine'
$edit = Find-Control $rootWindow $tree '' ([Windows.Automation.ControlType]::Edit)
$edit.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue([IO.File]::ReadAllText($TicketPath).Trim())
Press-Button $rootWindow 'Pair'
$labelFile = Join-Path $env:RUNNER_TEMP 'release-workspace-label'
python (Join-Path $PSScriptRoot 'release-paired-session.py') $labelFile
if ($LASTEXITCODE -ne 0) { throw 'The paired session check failed.' }
$expected=[IO.File]::ReadAllText($labelFile)
$buttonType=[Windows.Automation.ControlType]::Button
$null=Find-Control $rootWindow $tree 'codex' $buttonType
Press-Button $rootWindow 'codex'
$null=Find-Control $rootWindow $tree 'Message' ([Windows.Automation.ControlType]::Edit)
Write-Host 'Opened the live paired Linux session from Windows Home.'
Press-Button $rootWindow 'Machines'
try {
    $choice=Find-Control $rootWindow $tree $expected $buttonType 8
} catch {
    $picker=Find-Control $rootWindow $tree 'Machines' $buttonType
    $picker.SetFocus()
    (New-Object -ComObject WScript.Shell).SendKeys(' ')
    $choice=Find-Control $rootWindow $tree $expected $buttonType 14
}
Invoke-CapuAutomationButton $choice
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
