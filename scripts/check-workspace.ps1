# Exercise the installed WinUI process on an interactive Windows desktop.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][string]$ScreenshotDirectory,
    [switch]$Populated,
    [string]$SessionTitle
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,System.Drawing
. (Join-Path $PSScriptRoot 'workspace-automation.ps1')
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class WorkspaceTestWindow {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern int GetDpiForWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr dc, uint flags);
}
'@
[void][WorkspaceTestWindow]::SetProcessDPIAware()
$auto=[Windows.Automation.AutomationElement]
$tree=[Windows.Automation.TreeScope]::Descendants
$bounds=@{}
$null=New-Item -ItemType Directory -Force -Path $ScreenshotDirectory
function Control($parent, [string]$name, $type=$null, [int]$timeout=45) {
    $condition=[Windows.Automation.PropertyCondition]::new($auto::NameProperty,$name)
    if ($type) {
        $kind=[Windows.Automation.PropertyCondition]::new($auto::ControlTypeProperty,$type)
        $condition=[Windows.Automation.AndCondition]::new($condition,$kind)
    }
    $until=[DateTime]::UtcNow.AddSeconds($timeout)
    do {
        $surface=Get-CapuAutomationSurface $parent -Native:($name -in 'Toggle sidebar','New session')
        $all=$surface.FindAll($tree,$condition)
        foreach ($it in $all) {
            try { if (!$it.Current.IsOffscreen) {return $it} }
            catch [Windows.Automation.ElementNotAvailableException] {}
        }
        Start-Sleep -Milliseconds 250
    } while ([DateTime]::UtcNow -lt $until)
    throw "Control '$name' did not appear in the installed Windows workspace."
}
function Press([string]$name) {
    $deadline=[DateTime]::UtcNow.AddSeconds(12)
    do {
        try {
            $control=Control $window $name ([Windows.Automation.ControlType]::Button)
            Invoke-CapuAutomationButton $control
            return
        } catch {
            if ($_.Exception.GetBaseException() -isnot [Windows.Automation.ElementNotAvailableException]) { throw }
            Start-Sleep -Milliseconds 200
        }
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "The Windows control '$name' kept changing before activation."
}
function Dismiss-Dialog($inside) {
    $inside.SetFocus()
    (New-Object -ComObject WScript.Shell).SendKeys('{ESC}')
}
function Capture([string]$name) {
    $b=$window.Current.BoundingRectangle
    $bitmap=[Drawing.Bitmap]::new([int]$b.Width,[int]$b.Height)
    $g=[Drawing.Graphics]::FromImage($bitmap)
    try {
        $dc=$g.GetHdc()
        try {if(![WorkspaceTestWindow]::PrintWindow($handle,$dc,2)){throw 'PrintWindow failed.'}}
        finally {$g.ReleaseHdc($dc)}
        $colors=[Collections.Generic.HashSet[int]]::new()
        for($y=24;$y -lt $bitmap.Height;$y+=13) {
            for($x=8;$x -lt $bitmap.Width;$x+=13) {[void]$colors.Add($bitmap.GetPixel($x,$y).ToArgb())}
        }
        if($colors.Count -lt 18){throw "The captured workspace has only $($colors.Count) colors."}
        $bitmap.Save((Join-Path $ScreenshotDirectory "$name.png"),[Drawing.Imaging.ImageFormat]::Png)
    } finally {$g.Dispose();$bitmap.Dispose()}
}
function Measure-ControlBounds($element,[string]$name) {
    $r=$element.Current.BoundingRectangle
    $b=$window.Current.BoundingRectangle
    $bounds[$name]=@{x=($r.X-$b.X)/$scale;y=($r.Y-$b.Y)/$scale;width=$r.Width/$scale;height=$r.Height/$scale}
}
$proc=Start-Process -FilePath (Resolve-Path -LiteralPath $Executable).Path -PassThru
$handle=[IntPtr]::Zero
try {
    $deadline=[DateTime]::UtcNow.AddSeconds(50)
    do {
        $proc.Refresh()
        if($proc.HasExited){throw "Capu exited on launch with $($proc.ExitCode)."}
        $handle=$proc.MainWindowHandle
        if($handle -eq [IntPtr]::Zero){Start-Sleep -Milliseconds 250}
    } while($handle -eq [IntPtr]::Zero -and [DateTime]::UtcNow -lt $deadline)
    if($handle -eq [IntPtr]::Zero){throw 'The Windows workspace did not open.'}
    $window=$auto::FromHandle($handle)
    $scale=[WorkspaceTestWindow]::GetDpiForWindow($handle)/96.0
    [void][WorkspaceTestWindow]::SetWindowPos($handle,[IntPtr]::Zero,0,0,[int](1440*$scale),[int](880*$scale),0x0040)
    [void][WorkspaceTestWindow]::SetForegroundWindow($handle)
    $button=[Windows.Automation.ControlType]::Button
    $null=Control $window 'Settings' $button
    $null=Control $window 'Toggle sidebar' $button
    if($Populated -and $SessionTitle) {
        $null=Control $window $SessionTitle $button 120
    }
    Capture 'workspace-home'
    Press 'Settings'
    foreach($appearance in @('Solid','Acrylic','Liquid Glass')) {
        Press $appearance
        $null=Control $window 'Linux environment' $button
    }
    Dismiss-Dialog (Control $window 'Linux environment' $button)
    Press 'Pair a machine'
    $ticket=Control $window 'Pairing code or ticket' ([Windows.Automation.ControlType]::Edit)
    Capture 'workspace-pair'
    Dismiss-Dialog $ticket
    if($Populated) {
        Press 'New session'
        $prompt=Control $window 'Session prompt' ([Windows.Automation.ControlType]::Edit)
        $prompt.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('Verify this workspace')
        $null=Control $window 'Project' ([Windows.Automation.ControlType]::ComboBox)
        $null=Control $window 'Agent or preset' ([Windows.Automation.ControlType]::ComboBox)
        Measure-ControlBounds $prompt 'prompt'
        $ancestor=$prompt
        for($i=0;$i -lt 10;$i++) {
            $ancestor=[Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($ancestor)
            if(!$ancestor){break}
            $r=$ancestor.Current.BoundingRectangle
            if($r.Width/$scale -gt 790 -and $r.Width/$scale -lt 850 -and $r.Height/$scale -gt 300){
                Measure-ControlBounds $ancestor 'dialog'
                break
            }
        }
        Capture 'workspace-new-session'
        if([Math]::Abs($bounds.prompt.width-786) -gt 2 -or [Math]::Abs($bounds.prompt.height-172) -gt 2){
            throw "Prompt geometry differs from the prototype: $($bounds.prompt | ConvertTo-Json -Compress)"
        }
        Dismiss-Dialog $prompt
        if($SessionTitle) {
            $session=Control $window $SessionTitle $button
        } else {
            $session=(Get-CapuAutomationSurface $window).FindAll($tree,[Windows.Automation.PropertyCondition]::new($auto::ClassNameProperty,'session-row')) |
                Where-Object {!$_.Current.IsOffscreen} | Select-Object -First 1
        }
        if(!$session){throw 'The seeded Host session was absent from its project.'}
        Press $session.Current.Name
        $null=Control $window 'Conversation'
        $null=Control $window 'Plan'
        $null=Control $window 'Todos'
        Capture 'workspace-session'
    }
    $bounds | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $ScreenshotDirectory 'workspace-bounds.json')
    Write-Host 'Passed installed workspace launch, appearance, pairing and requested session views.'
} catch {
    if($window -and !$proc.HasExited){Capture 'workspace-at-failure'}
    throw
} finally {
    if(!$proc.HasExited){[void]$proc.CloseMainWindow();[void]$proc.WaitForExit(9000)}
}
