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
function Get-CapuAutomationSurface($window) {
    if ($window.Current.ClassName -eq 'WinUIDesktopWin32WindowClass' -and $window.Current.Name -eq 'Capu') {
        $site = [CapuAutomationSite]::Find([IntPtr]$window.Current.NativeWindowHandle)
        if ($site -ne [IntPtr]::Zero) { return [System.Windows.Automation.AutomationElement]::FromHandle($site) }
    }
    return $window
}
