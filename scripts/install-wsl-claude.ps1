param([Parameter(Mandatory)][string]$Executable)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$auto=[Windows.Automation.AutomationElement]
$tree=[Windows.Automation.TreeScope]::Descendants
. (Join-Path $PSScriptRoot 'workspace-automation.ps1')
function Ready-Control($window,$name,$type) {
    $named=[Windows.Automation.PropertyCondition]::new($auto::NameProperty,$name)
    $kind=[Windows.Automation.PropertyCondition]::new($auto::ControlTypeProperty,$type)
    $condition=[Windows.Automation.AndCondition]::new($kind,$named)
    $end=[datetime]::UtcNow.AddSeconds(100)
    do {
        try {
            foreach($control in $window.FindAll($tree,$condition)){
                if(!$control.Current.IsEnabled){continue}
                if($control.Current.IsOffscreen){
                    $scroll=$null
                    if($control.TryGetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scroll)){$scroll.ScrollIntoView()}
                    else{$control.SetFocus()}
                }
                if(!$control.Current.IsOffscreen){return $control}
            }
        } catch [Windows.Automation.ElementNotAvailableException]{}
        Start-Sleep -Milliseconds 400
    } while([datetime]::UtcNow -lt $end)
    throw "Workspace tools did not show an enabled $name control."
}
$wizard=Start-Process $Executable -ArgumentList '--environment' -PassThru
try {
    $end=[datetime]::UtcNow.AddSeconds(80)
    do {$wizard.Refresh();if($wizard.MainWindowHandle -eq 0){Start-Sleep -Milliseconds 400}} while($wizard.MainWindowHandle -eq 0 -and [datetime]::UtcNow -lt $end)
    $window=$auto::FromHandle($wizard.MainWindowHandle)
    $button=[Windows.Automation.ControlType]::Button
    Invoke-CapuAutomationButton (Ready-Control $window 'Workspace tools' $button)
    $choice=(Ready-Control $window 'Select Claude Code' ([Windows.Automation.ControlType]::CheckBox)).GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)
    if($choice.Current.ToggleState -eq [Windows.Automation.ToggleState]::Off){$choice.Toggle()}
    Invoke-CapuAutomationButton (Ready-Control $window 'Install selected (1)' $button)
    python (Join-Path $PSScriptRoot 'check-wsl-claude.py') $Executable
    if($LASTEXITCODE){throw 'The installed WSL agent did not verify.'}
} finally {if(!$wizard.HasExited){[void]$wizard.CloseMainWindow()}}
