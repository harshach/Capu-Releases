# WinUI hosts the workspace's automation provider at its input site HWND.
# Re-rooting at that child exposes the native toolbar and the embedded document.
if (-not ('CapuAutomationSite' -as [type])) {
    Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class CapuAutomationSite {
    private delegate bool Visitor(IntPtr window, IntPtr parameter);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr parent, Visitor visitor, IntPtr parameter);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetClassName(IntPtr window, StringBuilder name, int limit);
    public static IntPtr Find(IntPtr window) {
        IntPtr result = IntPtr.Zero;
        EnumChildWindows(window, delegate(IntPtr child, IntPtr unused) {
            var name = new StringBuilder(128);
            GetClassName(child, name, name.Capacity);
            if (name.ToString() != "InputSiteWindowClass") return true;
            result = child;
            return false;
        }, IntPtr.Zero);
        return result;
    }
}
'@
}
function Get-CapuAutomationSurface($window, [switch]$Native) {
    if ($window.Current.ClassName -eq 'WinUIDesktopWin32WindowClass' -and $window.Current.Name -eq 'Capu') {
        if (!$Native) {
            $automation = [System.Windows.Automation.AutomationElement]
            $named = [System.Windows.Automation.PropertyCondition]::new($automation::NameProperty,'Capu workspace')
            $windows = $automation::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children,$named)
            foreach ($view in $windows) {
                if ($view.Current.ClassName -ne 'Chrome_WidgetWin_1') { continue }
                $processId = $view.Current.ProcessId
                $owner = $window.Current.ProcessId
                $key = "$owner/$processId"
                if ($script:capuRendererOwner -eq $key) { return $view }
                for ($i = 0; $processId -gt 0 -and $i -lt 12; $i++) {
                    if ($processId -eq $owner) {
                        $script:capuRendererOwner = $key
                        return $view
                    }
                    $process = Get-CimInstance Win32_Process -Filter "ProcessId=$processId"
                    if (!$process -or $process.ParentProcessId -eq $processId) { break }
                    $processId = $process.ParentProcessId
                }
            }
        }
        $site = [CapuAutomationSite]::Find([IntPtr]$window.Current.NativeWindowHandle)
        if ($site -ne [IntPtr]::Zero) { return [System.Windows.Automation.AutomationElement]::FromHandle($site) }
    }
    return $window
}
function Invoke-CapuAutomationButton($control) {
    $pattern = $null
    if ($control.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)) {
        $pattern.Invoke()
    } elseif ($control.TryGetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern,[ref]$pattern)) {
        $pattern.Expand()
    } elseif ($control.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern,[ref]$pattern)) {
        $pattern.Toggle()
    } else {
        $control.SetFocus()
        (New-Object -ComObject WScript.Shell).SendKeys('{ENTER}')
    }
}
