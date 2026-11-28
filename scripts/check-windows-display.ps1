# Run on a clean interactive Windows desktop. The default check cancels installation.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Installer,
    [string] $ScreenshotDirectory,
    [switch] $InstallAndOpen,
    [switch] $CheckRecovery,
    [switch] $ExpectReadyWsl,
    [string] $ExpectedDistribution
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $PSScriptRoot 'workspace-automation.ps1')
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class DisplayTestWindow {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr window, int id);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr dc, uint flags);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
}
'@
[void][DisplayTestWindow]::SetProcessDPIAware()
$element = [System.Windows.Automation.AutomationElement]
$root = $element::RootElement
$children = [System.Windows.Automation.TreeScope]::Children
$descendants = [System.Windows.Automation.TreeScope]::Descendants

function Name-Condition($name) {
    return [System.Windows.Automation.PropertyCondition]::new($element::NameProperty, $name)
}

function Get-Button($window, $label) {
    $window = Get-CapuAutomationSurface $window
    $button = [System.Windows.Automation.PropertyCondition]::new(
        $element::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
    $condition = [System.Windows.Automation.AndCondition]::new((Name-Condition $label), $button)
    foreach ($control in $window.FindAll($descendants, $condition)) {
        if (!$control.Current.IsOffscreen) { return $control }
    }
    # Some UI Automation clients expose the classic Win32 buttons as generic HWNDs.
    $id = switch ($label) {
        'Install with default settings' { 1 }
        'Cancel' { 2 }
        'Continue to Capu' { 2 }
    }
    if ($id) {
        $handle = [DisplayTestWindow]::GetDlgItem([IntPtr]$window.Current.NativeWindowHandle, $id)
        if ($handle -ne [IntPtr]::Zero) {
            $native = $element::FromHandle($handle)
            if ($native.Current.Name -eq $label -and !$native.Current.IsOffscreen) { return $native }
        }
    }
}

function Wait-Page($title, $buttonName, $expectedCopy, $timeoutSeconds = 75) {
    $end = [DateTime]::UtcNow.AddSeconds($timeoutSeconds)
    $titleCondition = Name-Condition $title
    $copyCondition = Name-Condition $expectedCopy
    do {
        try {
            $window = $root.FindFirst($children, $titleCondition)
            if ($window) {
                $button = Get-Button $window $buttonName
                $copy = (Get-CapuAutomationSurface $window).FindFirst($descendants, $copyCondition)
                if ($button -and $copy -and !$copy.Current.IsOffscreen -and !$button.Current.IsOffscreen) {
                    $bounds = $button.Current.BoundingRectangle
                    if ($bounds.Width -gt 0 -and $bounds.Height -gt 0) { return $window }
                }
            }
        } catch [System.Windows.Automation.ElementNotAvailableException] {}
        Start-Sleep -Milliseconds 350
    } while ([DateTime]::UtcNow -lt $end)
    if ($title -eq 'Capu') {
        $state = Get-ItemPropertyValue 'HKCU:\Software\Capu\Windows' 'WorkspaceDisplay' -ErrorAction SilentlyContinue
        if ($state) { Write-Host "Workspace display reported '$state'." }
    }
    if ($window) {
        $labels = (Get-CapuAutomationSurface $window).FindAll($descendants, [System.Windows.Automation.Condition]::TrueCondition) |
            ForEach-Object { $_.Current.Name } | Where-Object { $_ } | Select-Object -First 30
        Write-Host ("Window found. Visible labels: " + ($labels -join ', '))
        foreach ($name in @($buttonName, $expectedCopy)) {
            foreach ($found in $window.FindAll($descendants, (Name-Condition $name))) {
                $info = $found.Current
                Write-Host "$name type=$($info.ControlType.ProgrammaticName) offscreen=$($info.IsOffscreen) rect=$($info.BoundingRectangle)"
            }
        }
        if ($ScreenshotDirectory) { Assert-Rendered $window 'failed-window.png' }
    }
    throw "Could not locate visible '$buttonName' and '$expectedCopy' in '$title'."
}

function Assert-SetupChoices($window, [switch]$InstallerPage) {
    $radioType = [System.Windows.Automation.PropertyCondition]::new(
        $element::ControlTypeProperty, [System.Windows.Automation.ControlType]::RadioButton)
    $radios = @($window.FindAll($descendants, $radioType) | Where-Object { !$_.Current.IsOffscreen })
    if ($InstallerPage) {
        $names = @($radios | ForEach-Object { $_.Current.Name })
        if ($names.Count -ne 2 -or !($names -like 'Just for me (recommended)*') -or
            !($names -like 'Everyone who uses this PC*')) {
            throw "Expected exactly the two installation scopes. Found: $($names -join ', ')"
        }
    } elseif ($radios.Count -ne 0) {
        throw 'First run displayed a mode selector.'
    }
    foreach ($obsolete in @('Where will your agents run?', 'Connect to a remote Host', 'Local agents on this PC', 'Windows (PowerShell)')) {
        $control = $window.FindFirst($descendants, (Name-Condition $obsolete))
        if ($control -and !$control.Current.IsOffscreen) { throw "Setup offered the retired choice '$obsolete'." }
    }
}

function Wait-SetupResult($window, [string[]] $labels) {
    $deadline = [DateTime]::UtcNow.AddSeconds(75)
    do {
        foreach ($label in $labels) {
            $control = $window.FindFirst($descendants, (Name-Condition $label))
            if ($control -and !$control.Current.IsOffscreen) {
                Write-Host "Windows setup reported '$label'."
                return
            }
        }
        Start-Sleep -Milliseconds 350
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Windows setup did not report its readiness result in '$($window.Current.Name)'."
}

function Assert-Rendered($window, $fileName) {
    $handle = [IntPtr]$window.Current.NativeWindowHandle
    [void][DisplayTestWindow]::SetForegroundWindow($handle)
    Start-Sleep -Milliseconds 500
    $bounds = $window.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([int]$bounds.Width, [int]$bounds.Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        # Capture this HWND even if Windows has placed another window over the runner desktop.
        $dc = $graphics.GetHdc()
        try { $printed = [DisplayTestWindow]::PrintWindow($handle, $dc, 2) }
        finally { $graphics.ReleaseHdc($dc) }
        if (!$printed) { throw "Windows could not capture the $fileName window." }
        $colors = [Collections.Generic.HashSet[int]]::new()
        for ($y = 12; $y -lt $bitmap.Height - 6; $y += 3) {
            for ($x = 12; $x -lt $bitmap.Width - 6; $x += 3) {
                [void]$colors.Add($bitmap.GetPixel($x, $y).ToArgb())
            }
        }
        if ($ScreenshotDirectory) {
            [void][IO.Directory]::CreateDirectory($ScreenshotDirectory)
            $bitmap.Save((Join-Path $ScreenshotDirectory $fileName), [Drawing.Imaging.ImageFormat]::Png)
        }
        if (![Windows.Forms.SystemInformation]::HighContrast -and $fileName -in @('installer.png', 'installing.png', 'installed.png', 'update.png', 'display-recovery.png')) {
            foreach ($sample in @(
                @{ X = 0.03; Y = 0.75; Gray = 28 },
                @{ X = 0.98; Y = 0.60; Gray = 32 },
                @{ X = 0.55; Y = 0.022; Gray = 32 }
            )) {
                $pixel = $bitmap.GetPixel([int]($sample.X * $bitmap.Width), [int]($sample.Y * $bitmap.Height))
                if ([Math]::Abs($pixel.R - $sample.Gray) -gt 2 -or
                    [Math]::Abs($pixel.G - $sample.Gray) -gt 2 -or
                    [Math]::Abs($pixel.B - $sample.Gray) -gt 2) {
                    throw "The Capu frame in $fileName has an unexpected rail, panel or title bar at $($sample.X), $($sample.Y): $pixel."
                }
            }
        }
        if ($colors.Count -lt 15) { throw "Only $($colors.Count) screen colors appeared in $fileName." }
        Write-Host "$fileName rendered with $($colors.Count) sampled screen colors."
    } finally {
        $graphics.Dispose()
        $bitmap.Dispose()
    }
}

function Invoke-Button($window, $label) {
    $button = Get-Button $window $label
    $pattern = $null
    if ($button.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) {
        $pattern.Invoke()
    } elseif ($button.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern, [ref]$pattern)) {
        $pattern.Toggle()
    } elseif ($button.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern, [ref]$pattern)) {
        $pattern.Select()
    } elseif ($button.Current.NativeWindowHandle -and $button.Current.ClassName -ieq 'Button') {
        if (![DisplayTestWindow]::PostMessage([IntPtr]$button.Current.NativeWindowHandle, 0xF5,
            [IntPtr]::Zero, [IntPtr]::Zero)) { throw "Could not click the native $label button." }
    } else { throw "The $label control cannot be invoked." }
}

function Close-Window($window) {
    if (!$window) { return }
    try {
        [void][DisplayTestWindow]::PostMessage([IntPtr]$window.Current.NativeWindowHandle, 0x10,
            [IntPtr]::Zero, [IntPtr]::Zero)
    } catch [System.Windows.Automation.ElementNotAvailableException] {}
}

$Installer = (Resolve-Path -LiteralPath $Installer).Path
$uninstallKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\Capu.Windows'
if ($InstallAndOpen -and ((Test-Path "HKCU:\$uninstallKey") -or (Test-Path "HKLM:\$uninstallKey"))) {
    throw 'The installation check requires a clean Windows account and machine without an existing Capu install.'
}
if ($CheckRecovery) {
    # Extract the installer helper without its WebView loader so recovery uses native Windows controls.
    $isolated = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
    try {
        & 7z x -y "-o$isolated" '-ir!CapuSetupUI.exe' '-ir!libunwind.dll' $Installer | Out-Null
        if ($LASTEXITCODE) { throw "Recovery fixture extraction failed with $LASTEXITCODE." }
        $isolatedHelper = (Get-ChildItem -LiteralPath $isolated -Recurse -Filter 'CapuSetupUI.exe' | Select-Object -First 1).FullName
        $recoveryProcess = Start-Process -FilePath $isolatedHelper -ArgumentList ('--installer "' + $Installer + '"') -PassThru
        $recovery = Wait-Page 'Capu Setup' 'Install with default settings' 'Cancel'
        Assert-Rendered $recovery 'display-recovery.png'
        Invoke-Button $recovery 'Install with default settings'
        if (!$recoveryProcess.WaitForExit(10000) -or $recoveryProcess.ExitCode -ne 3) {
            throw 'The native button did not request a per-user default installation.'
        }
        Write-Host 'The native recovery window requested the per-user default install after the button was clicked.'
    } finally {
        if ($recoveryProcess) {
            if (!$recoveryProcess.HasExited) {
                if (!$recovery) { $recovery = $root.FindFirst($children, (Name-Condition 'Capu Setup')) }
                Close-Window $recovery
                [void]$recoveryProcess.WaitForExit(5000)
            }
            $recoveryExited = $recoveryProcess.HasExited
            $recoveryProcess.Dispose()
        }
        if ((!$recoveryProcess -or $recoveryExited) -and (Test-Path -LiteralPath $isolated)) { Remove-Item -LiteralPath $isolated -Force -Recurse }
    }
}
$installerProcess = Start-Process -FilePath $Installer -PassThru
try {
    $setup = Wait-Page 'Capu Setup' 'Install' 'Install Capu'
    Assert-SetupChoices $setup -InstallerPage
    Wait-SetupResult $setup @('Linux sessions need one more step on this PC', 'Ready for local Linux sessions')
    Assert-Rendered $setup 'installer.png'
    if ($InstallAndOpen) {
        Invoke-Button $setup 'Install'
        $installing = Wait-Page 'Capu Setup' 'Cancel' 'Installing Capu'
        Assert-Rendered $installing 'installing.png'
        $finished = Wait-Page 'Capu Setup' 'Finish' 'Capu is installed' 180
        Assert-Rendered $finished 'installed.png'
        Invoke-Button $finished 'Finish'
    } else {
        Invoke-Button $setup 'Cancel'
    }
    if (!$installerProcess.WaitForExit(15000)) { throw 'The installer did not close.' }
    if ($installerProcess.ExitCode) { throw "The installer exited with $($installerProcess.ExitCode)." }
} finally {
    if (!$installerProcess.HasExited) { Close-Window $setup }
    $installerProcess.Dispose()
}

try {
    if (!$InstallAndOpen) {
        $files = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
        & 7z x -y "-o$files" $Installer | Out-Null
        if ($LASTEXITCODE) { throw "Archive extraction failed with $LASTEXITCODE." }
        $receipt = Get-ChildItem -LiteralPath $files -Recurse -Filter 'host-payload.json' | Select-Object -First 1
        $helper = Join-Path $receipt.Directory.FullName 'CapuSetupUI.exe'
        $wizardProcess = Start-Process -FilePath $helper -ArgumentList '--environment' -PassThru
    }
    $wizard = Wait-Page ('Capu ' + [char]0x00b7 + ' Set up') 'Continue to Capu' 'Set up this PC'
    Assert-SetupChoices $wizard
    if ($ExpectReadyWsl -or $ExpectedDistribution) {
        Wait-SetupResult $wizard @('WSL is installed')
        Wait-SetupResult $wizard @('Set up Linux')
    } else {
        Wait-SetupResult $wizard @('Turn on and continue', 'Install WSL', 'Restart to firmware settings',
            'WSL did not respond', 'Windows could not start the Linux virtual machine', 'Set up Linux',
            'Open Storage settings', 'Open Windows Update', 'Restart now', 'Open Capu')
    }
    Assert-Rendered $wizard 'linux-setup.png'
    if ($ExpectedDistribution) {
        Wait-SetupResult $wizard @('Use an existing distribution')
        Invoke-Button $wizard 'Use an existing distribution'
        Wait-SetupResult $wizard @('Use this distribution')
        $picker = $wizard.FindFirst($descendants, [System.Windows.Automation.PropertyCondition]::new(
            $element::ControlTypeProperty, [System.Windows.Automation.ControlType]::ComboBox))
        $selection = $picker.GetCurrentPattern([System.Windows.Automation.SelectionPattern]::Pattern).GetCurrentSelection()
        if (!($selection | Where-Object { $_.Current.Name -eq ("$ExpectedDistribution " + [char]0xb7 + ' WSL 2') })) {
            throw "The existing WSL 2 distribution '$ExpectedDistribution' was not selected."
        }
    }
    Invoke-Button $wizard 'Workspace tools'
    $toolsPage = Wait-Page ('Capu ' + [char]0x00b7 + ' Set up') 'Continue to Capu' 'GitHub CLI (gh)'
    Wait-SetupResult $toolsPage @('Waiting for a workspace')
    Assert-Rendered $toolsPage 'workspace-tools.png'
    Invoke-Button $wizard 'Continue to Capu'
    if ($InstallAndOpen) {
        $app = Wait-Page 'Capu' 'Pair a machine' 'Settings'
        Invoke-Button $app 'Pair a machine'
        $pairing = Wait-Page 'Capu' 'Pair' 'Pairing code or ticket'
        Assert-Rendered $pairing 'machine-pairing.png'
        Write-Host 'The installed app opened Home and accepted the machine pairing action.'
    }
} finally {
    Close-Window $app
    Close-Window $wizard
    if ($wizardProcess) {
        $exited = $wizardProcess.WaitForExit(10000)
        $wizardProcess.Dispose()
        if (!$exited) { throw 'Linux setup did not close.' }
    }
    if ($files -and (Test-Path -LiteralPath $files)) { Remove-Item -LiteralPath $files -Recurse -Force }
}

if ($InstallAndOpen) {
    $updateProcess = Start-Process -FilePath $Installer -PassThru
    try {
        $repair = Wait-Page 'Capu Setup' 'Repair or update' 'Update or repair Capu'
        Assert-SetupChoices $repair -InstallerPage
        Assert-Rendered $repair 'update.png'
        Invoke-Button $repair 'Cancel'
        if (!$updateProcess.WaitForExit(10000)) { throw 'The update window did not close.' }
        Write-Host 'The installer found the existing per-user installation and offered repair or update.'
    } finally {
        if (!$updateProcess.HasExited) { Close-Window $repair }
        $updateProcess.Dispose()
    }
}
