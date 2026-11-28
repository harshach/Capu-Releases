[CmdletBinding()]
param([Parameter(Mandatory)][string]$Executable,[Parameter(Mandatory)][string]$Mode,[string]$ExpectedDistribution)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
$element=[System.Windows.Automation.AutomationElement]
$scope=[System.Windows.Automation.TreeScope]
function Find-Name($parent,$name,$depth) {
    $cond=[System.Windows.Automation.PropertyCondition]::new($element::NameProperty,$name)
    $parent.FindFirst($depth,$cond)
}
function Wait-Any($parent,$names,$seconds=80) {
    $end=[datetime]::UtcNow.AddSeconds($seconds)
    do {
        foreach($name in $names) {
            $node=Find-Name $parent $name $scope::Descendants
            if ($node -and !$node.Current.IsOffscreen) { return $node }
        }
        Start-Sleep -Milliseconds 400
    } while ([datetime]::UtcNow -lt $end)
    $labels=$parent.FindAll($scope::Descendants,[System.Windows.Automation.Condition]::TrueCondition) | ForEach-Object {$_.Current.Name} | Where-Object {$_} | Select-Object -First 40
    throw ("Expected " + ($names -join ', ') + ". Visible labels: " + ($labels -join ' | '))
}
function Press($node) {
    $label=$node.Current.Name
    $end=[datetime]::UtcNow.AddSeconds(80)
    do {
        try {
            $fresh=Find-Name $window $label $scope::Descendants
            if($fresh -and $fresh.Current.IsEnabled -and !$fresh.Current.IsOffscreen) {
                $fresh.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
                return
            }
        } catch {
            $cause=$_.Exception.GetBaseException()
            if ($cause -isnot [System.Windows.Automation.ElementNotEnabledException] -and
                $cause -isnot [System.Windows.Automation.ElementNotAvailableException]) { throw }
        }
        Start-Sleep -Milliseconds 350
    } while([datetime]::UtcNow -lt $end)
    throw "The wizard did not enable $label."
}
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class WslWizardCapture {
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@
[void][WslWizardCapture]::SetProcessDPIAware()
function Save-Wizard($window,$file) {
    $dir=Join-Path $env:RUNNER_TEMP 'wsl-images'
    [void][IO.Directory]::CreateDirectory($dir)
    $rect=$window.Current.BoundingRectangle
    $bmp=[Drawing.Bitmap]::new([int]$rect.Width,[int]$rect.Height)
    $g=[Drawing.Graphics]::FromImage($bmp)
    try {
        $dc=$g.GetHdc()
        try { $painted=[WslWizardCapture]::PrintWindow([intptr]$window.Current.NativeWindowHandle,$dc,2) }
        finally { $g.ReleaseHdc($dc) }
        if(!$painted){throw 'Windows did not render the setup window.'}
        $bmp.Save((Join-Path $dir $file),[Drawing.Imaging.ImageFormat]::Png)
    } finally { $g.Dispose(); $bmp.Dispose() }
}
$windowTitle='Capu '+[char]0xb7+' Set up'
$proc=Start-Process $Executable -ArgumentList '--environment' -PassThru
try {
    $end=[datetime]::UtcNow.AddSeconds(65)
    do {
        $window=Find-Name $element::RootElement $windowTitle $scope::Children
        if($window){break}
        Start-Sleep -Milliseconds 300
    }while([datetime]::UtcNow -lt $end)
    if(!$window){throw 'The setup window did not open.'}
    if($Mode -eq 'missing') {
        $item=Wait-Any $window @('Install Windows Subsystem for Linux','Turn on Virtual Machine Platform')
        Write-Host "The actual wizard correctly reported: $($item.Current.Name)"
        return
    }
    $item=Wait-Any $window @('WSL is installed')
    $button=Wait-Any $window @('Set up Linux')
    Write-Host 'The graphical wizard recognized the installed Microsoft WSL runtime.'
    if($ExpectedDistribution) {
        $choose=Wait-Any $window @('Use an existing distribution')
        Save-Wizard $window 'existing-ubuntu.png'
        Press $choose
        $picker=$window.FindFirst($scope::Descendants,[System.Windows.Automation.PropertyCondition]::new($element::ControlTypeProperty,[System.Windows.Automation.ControlType]::ComboBox))
        $pattern=$picker.GetCurrentPattern([System.Windows.Automation.SelectionPattern]::Pattern)
        $expectedName="$ExpectedDistribution "+[char]0xb7+' WSL 2'
        if (!($pattern.GetCurrentSelection() | Where-Object {$_.Current.Name -eq $expectedName})) {
            throw "The selection did not contain $expectedName"
        }
        Write-Host "The setup picker selected the existing registration: $expectedName"
    }
    if($Mode -eq 'managed') {
        Save-Wizard $window 'wsl-detected.png'
        Press $button
        $item = Wait-Any $window @('GitHub CLI (gh)','Turn on nested virtualization in Hyper-V','Turn on nested virtualization in Azure','Windows could not start the Linux virtual machine','Linux setup needs attention','Check Linux readiness') 720
        $outcome=$item.Current.Name
        Write-Host "Managed setup outcome: $outcome"
        if($outcome -eq 'GitHub CLI (gh)') {
            $detail=Wait-Any $window @('Install gh','Sign in to GitHub','Install Git') 80
            Write-Host "Workspace tools inspected the new Linux account: $($detail.Current.Name)."
            if ($detail.Current.Name -eq 'Install gh') { Press $detail }
            $gh=Wait-Any $window @('Sign in to GitHub') 200
            Write-Host "The wizard verified GitHub CLI installation and offered '$($gh.Current.Name)' for the Linux account."
            Save-Wizard $window 'linux-workspace-tools.png'
            python .\scripts\check-managed-session.py "$Executable"
            if ($LASTEXITCODE) { throw 'Local Windows-to-WSL Session check failed.' }
        } else {
            $tech=Find-Name $window 'Technical details' $scope::Descendants
            $pattern=$null
            if($tech -and $tech.TryGetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern,[ref]$pattern)) {$pattern.Expand()}
            Start-Sleep -Milliseconds 300
            foreach($label in $window.FindAll($scope::Descendants,[System.Windows.Automation.Condition]::TrueCondition)) {
                if($label.Current.Name -match 'HCS_|0x80|Wsl/|error|timed out|setup needs attention|missing|permission denied|failed|installed in'){
                    Write-Host ($label.Current.Name.Substring(0,[Math]::Min(2600,$label.Current.Name.Length)))
                }
            }
            if($env:CAPU_TEST_REQUIRE_LOCAL -eq 'yes' -or ($outcome -notlike '*virtualization*' -and $outcome -notlike '*virtual machine*')){throw "Managed setup failed: $outcome"}
        }
    }
}finally{
    if($window){try{$window.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern).Close()}catch{}}
    if(!$proc.WaitForExit(12000)){Write-Host 'The wizard is still finishing its work.'}
    $proc.Dispose()
}
