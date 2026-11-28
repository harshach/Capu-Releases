param([Parameter(Mandatory=$true)][string]$TicketPath)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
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
            foreach ($match in $parent.FindAll($scope,$condition)) {
                if (!$match.Current.IsOffscreen) { return $match }
            }
        } catch [Windows.Automation.ElementNotAvailableException] {}
        Start-Sleep -Milliseconds 350
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "No visible $type control called '$name'."
}
function Press-Button($window, $label) {
    $button = Find-Control $window $tree $label ([Windows.Automation.ControlType]::Button)
    $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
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
Press-Button $rootWindow $label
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
Press-Button $toolWindow 'Continue to Capu'
Write-Host 'Windows Home paired the Linux Host. Workspace tools showed the remote Codex installation and identified where accounts are managed.'
