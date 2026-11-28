$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
$root=[System.Windows.Automation.AutomationElement]::RootElement
$tree=[System.Windows.Automation.TreeScope]
function Find-Element($parent,$label,$scope) {
    $parent.FindFirst($scope,[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::NameProperty,$label))
}
function Wait-Button($label,$timeout) {
    $end=[datetime]::UtcNow.AddSeconds($timeout)
    do {
        try {
            $window=Find-Element $root 'Capu Setup' $tree::Children
            if($window) {
                $item=Find-Element $window $label $tree::Descendants
                if($item -and $item.Current.IsEnabled -and !$item.Current.IsOffscreen){return $item}
            }
        } catch [System.Windows.Automation.ElementNotAvailableException] {}
        Start-Sleep -Milliseconds 350
    }while([datetime]::UtcNow -lt $end)
    throw "The installer did not show '$label'."
}
function Fetch-Version($v) {
    $name="Capu-$v-windows-x64-setup.exe"
    $base="https://github.com/harshach/Capu-Releases/releases/download/v$v"
    $path=Join-Path $env:RUNNER_TEMP $name
    Invoke-WebRequest -UseBasicParsing "$base/$name" -OutFile $path
    $expected=(Invoke-RestMethod -UseBasicParsing "$base/SHA256SUMS").Split([char]10)
    $sum=(Get-FileHash $path).Hash.ToLowerInvariant()
    if ($expected -notcontains "$sum  $name") {throw "Checksum mismatch for $name"}
    return $path
}
$key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Capu.Windows'
$old=Fetch-Version '0.8.71'
$install=Start-Process $old -ArgumentList '/quiet' -Wait -PassThru
if ($install.ExitCode) {throw "Could not install the baseline, exit $($install.ExitCode)"}
$before=Get-ItemProperty $key
if($before.DisplayVersion -ne '0.8.71'){throw 'The test account does not have 0.8.71.'}
python scripts/download-release-check.py x64
if($LASTEXITCODE){throw 'Candidate download failed.'}
$new=Join-Path $env:RUNNER_TEMP 'Capu-0.8.72-windows-x64-setup.exe'
$update=Start-Process $new -PassThru
$repair=Wait-Button 'Repair or update' 65
$repair.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
$finish=Wait-Button 'Finish' 150
$finish.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
if(!$update.WaitForExit(20000) -or $update.ExitCode){throw 'The update did not finish.'}
$after=Get-ItemProperty $key
if($after.DisplayVersion -ne '0.8.72' -or $before.BuildFolder -eq $after.BuildFolder -or
   $before.InstallLocation -ne $after.InstallLocation -or $before.Options -ne $after.Options){throw 'The update did not preserve the user install.'}
$end=[datetime]::UtcNow.AddSeconds(80)
do {
    $window=Find-Element $root ('Capu '+[char]0xb7+' Set up') $tree::Children
    if ($window) {
        $recognized=Find-Element $window 'WSL is installed' $tree::Descendants
        if ($recognized -and !$recognized.Current.IsOffscreen){break}
    }
    Start-Sleep -Milliseconds 350
}while([datetime]::UtcNow -lt $end)
if (!$recognized -or $recognized.Current.IsOffscreen){throw 'The upgraded app did not recognize installed WSL.'}
Write-Host 'Repair or update upgraded a public 0.8.71 installation in place and the 0.8.72 application recognized WSL.'
