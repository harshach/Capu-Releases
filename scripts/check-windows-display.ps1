param([Parameter(Mandatory)][string] $Installer, [string] $ScreenshotDirectory, [string] $TestHelper)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class TestWindow {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
}
'@
[void][TestWindow]::SetProcessDPIAware()
$element = [System.Windows.Automation.AutomationElement]
$root = $element::RootElement
$desc = [System.Windows.Automation.TreeScope]::Descendants

function Named($parent, $name) {
    $condition = [System.Windows.Automation.PropertyCondition]::new($element::NameProperty, $name)
    return $parent.FindFirst($desc, $condition)
}
function Invoke-Control($control) {
    $control.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
}
function Test-Page($title, $action, $expectedCopy, $imageName) {
    $end = [DateTime]::UtcNow.AddSeconds(75)
    $window = $null
    $ready = $false
    $condition = [System.Windows.Automation.PropertyCondition]::new($element::NameProperty, $title)
    try {
        do {
            try {
                $window = $root.FindFirst([System.Windows.Automation.TreeScope]::Children, $condition)
                if ($window) {
                    $control = Named $window $action
                    if ($control -and (Named $window $expectedCopy) -and !$control.Current.IsOffscreen) {
                        $bounds=$control.Current.BoundingRectangle
                        if ($bounds.Width -gt 0 -and $bounds.Height -gt 0) { $ready = $true; break }
                    }
                }
            } catch [System.Windows.Automation.ElementNotAvailableException] {}
            Start-Sleep -Milliseconds 350
        } while ([DateTime]::UtcNow -lt $end)
        if (!$ready) {
            if ($window) {
                $visible=$window.FindAll($desc, [System.Windows.Automation.Condition]::TrueCondition) |
                    ForEach-Object { $_.Current.Name } | Where-Object { $_ } | Select-Object -First 18
                Write-Output ("Window found. Visible labels: " + ($visible -join ', '))
            } else {
                Write-Output 'The requested top-level window did not appear.'
            }
            throw "Could not locate the visible '$action' and '$expectedCopy' in '$title'."
        }
        $hwnd = [IntPtr]$window.Current.NativeWindowHandle
        [void][TestWindow]::SetForegroundWindow($hwnd)
        Start-Sleep -Milliseconds 500
        $r = $window.Current.BoundingRectangle
        $width=[int]$r.Width
        $height=[int]$r.Height
        $bitmap = [Drawing.Bitmap]::new($width,$height)
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        try {
            $graphics.CopyFromScreen([int]$r.X,[int]$r.Y,0,0,$bitmap.Size)
            $colors=[Collections.Generic.HashSet[int]]::new()
            for ($y=12; $y -lt $height-6; $y+=3) {
                for ($x=12; $x -lt $width-6; $x+=3) { [void]$colors.Add($bitmap.GetPixel($x,$y).ToArgb()) }
            }
            if ($colors.Count -lt 15) { throw "Only $($colors.Count) screen colors were rendered in $title" }
            Write-Output "$title displayed '$expectedCopy' and '$action' with $($colors.Count) sampled screen colors."
            if ($ScreenshotDirectory) {
                [void][IO.Directory]::CreateDirectory($ScreenshotDirectory)
                $bitmap.Save((Join-Path $ScreenshotDirectory $imageName),[Drawing.Imaging.ImageFormat]::Png)
            }
        } finally { $graphics.Dispose(); $bitmap.Dispose() }
        if ($title -eq 'Capu Setup') { Invoke-Control (Named $window 'Cancel') } else { Invoke-Control $control }
    } finally {
        if ($window) {
            try { [void][TestWindow]::PostMessage([IntPtr]$window.Current.NativeWindowHandle,0x10,[IntPtr]::Zero,[IntPtr]::Zero) } catch {}
        }
    }
}
if ($TestHelper) {
    $installerProcess=Start-Process -FilePath $TestHelper -ArgumentList ('--installer "'+$Installer+'"') -PassThru
} else { $installerProcess=Start-Process -FilePath $Installer -PassThru }
try { Test-Page 'Capu Setup' 'Install' 'Install Capu' 'installer.png' }
finally { $installerProcess.Dispose() }
$files=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
& 7z x -y "-o$files" $Installer | Out-Null
if ($LASTEXITCODE) { throw "Archive extraction failed with $LASTEXITCODE" }
$receipt = Get-ChildItem -LiteralPath $files -Recurse -Filter 'host-payload.json' | Select-Object -First 1
$helper = Join-Path $receipt.Directory.FullName 'CapuSetupUI.exe'
if ($TestHelper) { Copy-Item -Force -LiteralPath $TestHelper -Destination $helper }
$local=Start-Process -FilePath $helper -ArgumentList '--environment' -PassThru
try { Test-Page ('Capu '+[char]0x00b7+' Set up') 'Continue to Capu' 'Set up this PC' 'linux-setup.png' }
finally {
    if ($local.WaitForExit(10000)) { Remove-Item -LiteralPath $files -Recurse -Force }
    $local.Dispose()
}
