$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,WindowsBase,System.Windows.Forms
Add-Type @'
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class WinProbe {
    public delegate bool Visitor(IntPtr h,IntPtr data);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr parent,Visitor f,IntPtr data);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h,StringBuilder v,int count);
    public static IntPtr[] Handles(IntPtr h) {var items=new List<IntPtr>();EnumChildWindows(h,delegate(IntPtr i,IntPtr d){items.Add(i);return true;},IntPtr.Zero);return items.ToArray();}
    public static string Class(IntPtr h) {var s=new StringBuilder(512);GetClassName(h,s,512);return s.ToString();}
}
'@
$auto=[System.Windows.Automation.AutomationElement]
$scope=[System.Windows.Automation.TreeScope]::Descendants
$cond=[System.Windows.Automation.PropertyCondition]::new($auto::NameProperty,'Settings')
function Inspect($label,$target) {
    if(!$target){return}
    try {
        $settings=$target.FindFirst($scope,$cond)
        $children=$target.FindAll([System.Windows.Automation.TreeScope]::Children,[System.Windows.Automation.Condition]::TrueCondition)
        Write-Host "$label | $($target.Current.ClassName) | $($target.Current.Name) | settings=$([bool]$settings) | $(@($children | ForEach-Object {$_.Current.ClassName+' '+$_.Current.Name}) -join ', ')"
        if($settings){$script:passed=$true}
    } catch { Write-Host "$label $($_.Exception.Message)" }
}
$reg=Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Capu.Windows'
$exe=Join-Path (Join-Path $reg.InstallLocation $reg.BuildFolder) 'Capu.exe'
New-Item 'HKCU:\Software\Capu\Windows' -Force | Out-Null
New-ItemProperty 'HKCU:\Software\Capu\Windows' -Name EnvironmentSetupSeen -Value '1' -Force | Out-Null
foreach($case in @('default','full')) {
    if($case -eq 'full'){$env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS='--force-renderer-accessibility=complete'}
    $proc=Start-Process $exe -PassThru
    try {
        for($i=0;$i -lt 70;$i++) {
            Start-Sleep -Seconds 1
            $proc.Refresh()
            if($proc.HasExited){throw "Exited: $($proc.ExitCode)"}
            if($proc.MainWindowHandle -ne 0 -and ((Get-ItemProperty 'HKCU:\Software\Capu\Windows' -ErrorAction SilentlyContinue).WorkspaceDisplay -eq 'Ready')){break}
        }
        $h=$proc.MainWindowHandle
        [void][WinProbe]::SetForegroundWindow($h)
        $window=$auto::FromHandle($h)
        Inspect "$case root" $window
        $r=$window.Current.BoundingRectangle
        $points=@(@(65,65),@(75,118),@(410,200))
        foreach($xy in $points) {
            $hit=$auto::FromPoint([Windows.Point]::new($r.Left+$xy[0],$r.Top+$xy[1]))
            for($i=0;$hit -and $i -lt 6;$i++){
                Inspect "point $xy at ancestor $i" $hit
                $hit=[System.Windows.Automation.TreeWalker]::RawViewWalker.GetParent($hit)
            }
        }
        foreach($child in [WinProbe]::Handles($h)){Inspect ("child "+[WinProbe]::Class($child)) ($auto::FromHandle($child))}
        [System.Windows.Forms.SendKeys]::SendWait('{TAB}{TAB}{TAB}')
        Start-Sleep -Seconds 2
        Inspect 'after keyboard focus' $window
        Inspect 'focused' $auto::FocusedElement
        if($script:passed){Write-Host "Found Settings in $case"}
    } finally {if(!$proc.HasExited){[void]$proc.CloseMainWindow();[void]$proc.WaitForExit(7000)}}
}
if(!$script:passed){throw 'The test client could not reach the workspace accessibility tree.'}
