# FUTSU server metrics for Windows PowerShell 5.1 / Windows Server 2016+
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (C) 2026 oddoov | https://github.com/oddoov/fswl_monitor_board
[CmdletBinding()]
param([switch]$Run, [switch]$Uninstall)
$ErrorActionPreference = 'Stop'
$baseUrl = 'https://monitor.example.invalid/monitor/api/'
$folder = Join-Path $env:ProgramFiles 'FUTSU Probe'
$config = Join-Path $folder 'node.json'
$marker = Join-Path $folder 'reboot.json'
$program = Join-Path $folder 'fswl-agent.ps1'
$taskName = 'FUTSU Host Metrics'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Send-ProbeData($Path, $Token, $Body) {
    $headers = @{ Authorization = "Bearer $Token" }
    Invoke-RestMethod -Uri ($baseUrl + $Path) -Method Post -Headers $headers -ContentType 'application/json' -Body ($Body | ConvertTo-Json -Compress) -MaximumRedirection 0 -TimeoutSec 10
}

function Get-ProbeCommand($Node, $ControlKey) {
    try {
        return Invoke-RestMethod -Uri ($baseUrl + 'control/' + $Node + '/command') -Method Get -Headers @{Authorization="Bearer $ControlKey"} -MaximumRedirection 0 -TimeoutSec 10
    } catch {
        if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 204) { return $null }
        throw
    }
}

function Complete-ProbeCommand($Node, $ControlKey, $CommandId, $Result) {
    $payload = @{result=$Result}
    Send-ProbeData ('control/' + $Node + '/command/' + $CommandId + '/complete') $ControlKey $payload | Out-Null
}

function Confirm-PendingCommand($Node, $Marker) {
    if (-not (Test-Path -LiteralPath $Marker -PathType Leaf)) { return }
    try {
        $pending = Get-Content -LiteralPath $Marker -Raw | ConvertFrom-Json
        $boot = (Get-CimInstance -ClassName Win32_OperatingSystem).LastBootUpTime.ToUniversalTime().Ticks
        $rebooted = [long]$pending.boot -ne [long]$boot
        $overdue = [DateTime]::UtcNow.Ticks - [long]$pending.created -ge [TimeSpan]::FromSeconds(60).Ticks
        if (-not $rebooted -and -not $overdue) { return }
        $result = if ($rebooted) { 'completed' } else { 'failed' }
        Complete-ProbeCommand $Node.id $Node.controlKey $pending.id $result
        Remove-Item -LiteralPath $Marker -Force
    } catch { Write-Warning 'Previous restart could not be confirmed yet.' }
}

function Get-ProbeTraffic {
    $received = 0L
    $sent = 0L
    foreach ($adapter in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($adapter.OperationalStatus -ne 'Up' -or $adapter.NetworkInterfaceType -in @('Loopback','Tunnel')) { continue }
        $stats = $adapter.GetIPStatistics()
        $received += $stats.BytesReceived
        $sent += $stats.BytesSent
    }
    return @{ rx=$received; tx=$sent; time=[Diagnostics.Stopwatch]::GetTimestamp() }
}

function Get-ProbeMetrics($Previous, $Current) {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $cpu = Get-CimInstance -ClassName Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'"
    if ($null -eq $cpu.PercentProcessorTime) { throw 'CPU counters unavailable' }
    $disk = [IO.DriveInfo]::new($env:SystemDrive)
    $seconds = ($Current.time - $Previous.time) / [double][Diagnostics.Stopwatch]::Frequency
    return @{
        os='Windows'; arch=$env:PROCESSOR_ARCHITECTURE; cores=[Environment]::ProcessorCount
        uptime=[long]((Get-Date) - $os.LastBootUpTime).TotalSeconds
        cpu=[math]::Min(100.0,[double]$cpu.PercentProcessorTime)
        memoryTotal=[long]$os.TotalVisibleMemorySize * 1024
        memory=([long]$os.TotalVisibleMemorySize - [long]$os.FreePhysicalMemory) * 1024
        diskTotal=$disk.TotalSize; disk=($disk.TotalSize - $disk.TotalFreeSpace)
        rx=[long][math]::Max(0.0,($Current.rx - $Previous.rx)/$seconds)
        tx=[long][math]::Max(0.0,($Current.tx - $Previous.tx)/$seconds)
    }
}

if ($Run) {
    $node = Get-Content -LiteralPath $config -Raw | ConvertFrom-Json
    Confirm-PendingCommand $node $marker
    $last = Get-ProbeTraffic
    $delay = 5
    $nextControl = [Diagnostics.Stopwatch]::GetTimestamp() + [Diagnostics.Stopwatch]::Frequency * 10
    while ($true) {
        Start-Sleep -Seconds $delay
        try {
            $now = Get-ProbeTraffic
            $metrics = Get-ProbeMetrics $last $now
            $last = $now
            Send-ProbeData ('report/' + $node.id) $node.key $metrics | Out-Null
            $delay = 5
            Confirm-PendingCommand $node $marker
            if ([Diagnostics.Stopwatch]::GetTimestamp() -ge $nextControl) {
                $nextControl = [Diagnostics.Stopwatch]::GetTimestamp() + [Diagnostics.Stopwatch]::Frequency * 10
                $command = Get-ProbeCommand $node.id $node.controlKey
                if ($null -ne $command) {
                    if ($command.action -cne 'reboot' -or $command.id -cnotmatch '^[0-9a-f-]{36}$') {
                        throw 'Unrecognized control message.'
                    }
                    $boot = (Get-CimInstance -ClassName Win32_OperatingSystem).LastBootUpTime.ToUniversalTime().Ticks
                    @{id=$command.id;boot=$boot;created=[DateTime]::UtcNow.Ticks} | ConvertTo-Json -Compress | Set-Content -LiteralPath $marker -Encoding Ascii
                    $shutdown = Start-Process -FilePath "${env:SystemRoot}\System32\shutdown.exe" -ArgumentList @('/r','/t','0','/f') -Wait -PassThru -NoNewWindow
                    if ($shutdown.ExitCode -ne 0) {
                        Complete-ProbeCommand $node.id $node.controlKey $command.id 'failed'
                        Remove-Item -LiteralPath $marker -Force
                        Write-Warning 'Server restart request failed.'
                    } else {
                        Write-Output 'Restarting this server.'
                    }
                }
            }
        } catch {
            Write-Warning ('Report failed: ' + $_.Exception.GetType().Name)
            $delay = [math]::Min(60, $delay * 2)
        }
    }
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run Windows PowerShell as Administrator.'
}
$existing = Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction SilentlyContinue
if ($Uninstall) {
    if ($existing) {
        Stop-ScheduledTask -InputObject $existing
        Unregister-ScheduledTask -InputObject $existing -Confirm:$false
    }
    foreach ($file in @($program,$config)) {
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file }
    }
    $stateFolder=Join-Path $folder 'state'
    if (Test-Path -LiteralPath $stateFolder -PathType Container) { Remove-Item -LiteralPath $stateFolder -Recurse -Force }
    Write-Host 'Probe removed. Revoke the node in the monitoring panel.'
    exit 0
}
if ($existing -and (Read-Host 'Replace the existing probe? Type YES') -cne 'YES') { exit 0 }
$first = Get-ProbeTraffic
Start-Sleep -Seconds 1
Get-ProbeMetrics $first (Get-ProbeTraffic) | Out-Null
New-Item -Path $folder -ItemType Directory -Force | Out-Null
# LocalService only needs read/execute. Keep configuration out of the web root.
icacls.exe $folder /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' '*S-1-5-19:(OI)(CI)RX' | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Unable to restrict the probe folder.' }
    $inputCode = Read-Host 'Paste the one-time pairing code' -AsSecureString
$code = [Net.NetworkCredential]::new('', $inputCode).Password.Trim()
if ($code -cnotmatch '^n-[0-9a-f]{20}\.[A-Za-z0-9_-]{24}$') { throw 'Invalid pairing code format.' }
try {
    $registration = Send-ProbeData 'pair' $code @{}
    if ($registration.id -cne $code.Split('.')[0] -or $registration.key -cnotmatch '^[A-Za-z0-9_-]{43}$' -or $registration.controlKey -cnotmatch '^[A-Za-z0-9_-]{43}$') {
        throw 'Invalid pairing response.'
    }
} catch {
    throw 'Pairing failed. Check the dashboard version, HTTPS connection and pairing code.'
} finally {
    $code = $null
    $inputCode.Dispose()
}
if ($existing) { Stop-ScheduledTask -InputObject $existing }
$registration | ConvertTo-Json -Compress | Set-Content -LiteralPath $config -Encoding Ascii
if ($PSCommandPath -ne $program) { Copy-Item -LiteralPath $PSCommandPath -Destination $program -Force }
$action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument ('-NoProfile -NonInteractive -File "' + $program + '" -Run')
$trigger = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 1) -StartWhenAvailable
Register-ScheduledTask -TaskName $taskName -TaskPath '\' -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
Start-ScheduledTask -TaskName $taskName
Start-Sleep -Seconds 2
if ((Get-ScheduledTask -TaskName $taskName).State -ne 'Running') { throw 'Check FUTSU Host Metrics in Task Scheduler.' }
Write-Host 'Probe started. Check the first sample on your FUTSU dashboard.'
