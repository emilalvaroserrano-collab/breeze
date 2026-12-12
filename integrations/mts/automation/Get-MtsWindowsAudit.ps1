# MTS Windows configuration audit: read-only, no repair and no external network probes.
# Windows PowerShell 5.1+, run via an authorized RMM task.
param(
    [string]$ComputerName = $env:BREEZE_PARAM_COMPUTER_NAME,
    [string]$MinFreePercent = $env:BREEZE_PARAM_MIN_FREE_PERCENT,
    [string]$RequiredServices = $env:BREEZE_PARAM_REQUIRED_SERVICES,
    [string]$ExpectedPrinterName = $env:BREEZE_PARAM_EXPECTED_PRINTER_NAME,
    [string]$ExpectedPrinterDriver = $env:BREEZE_PARAM_EXPECTED_PRINTER_DRIVER,
    [string]$ExpectedPrinterIP = $env:BREEZE_PARAM_EXPECTED_PRINTER_IP
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$checks = New-Object 'System.Collections.Generic.List[object]'
$report = [ordered]@{
    schema = 'mts.windows.audit.v1'
    computer = $env:COMPUTERNAME
    collectedAt = [DateTime]::UtcNow.ToString('o')
    status = 'review_required'
    context = 'machine'
    changesMade = $false
    functionalPrintVerified = $false
    checks = @()
}
function Add-Check([string]$Id,[string]$State,[string]$Detail) {
    $checks.Add([ordered]@{ id=$Id; state=$State; detail=$Detail })
}
function Safe-Input([string]$Value) {
    return (-not [string]::IsNullOrWhiteSpace($Value) -and $Value.Length -le 255 -and $Value -notmatch '[\x00-\x1f\x7f]')
}
function Emit-Report {
    $report.checks = @($checks.ToArray())
    $report | ConvertTo-Json -Depth 5 -Compress
}
try {
    if (-not (Safe-Input $ComputerName) -or $ComputerName -ine $env:COMPUTERNAME) {
        Add-Check 'target' 'unknown' 'Explicit approved hostname is required and must match this computer.'
        Emit-Report
        exit 1
    }
    if ([string]::IsNullOrWhiteSpace($MinFreePercent)) { $MinFreePercent = '10' }
    $minimum = 0
    if (-not [int]::TryParse($MinFreePercent,[ref]$minimum) -or $minimum -lt 1 -or $minimum -gt 95) {
        Add-Check 'profile' 'unknown' 'Free disk threshold must be an integer from 1 to 95.'
        Emit-Report
        exit 1
    }
    $allow = @('Spooler','W32Time','Dnscache','LanmanWorkstation','Winmgmt')
    $required = @()
    if (-not [string]::IsNullOrWhiteSpace($RequiredServices)) {
        $required = @($RequiredServices -split ',' | ForEach-Object { $_.Trim() } | Select-Object -Unique)
        if (@($required | Where-Object { $_ -notin $allow }).Count -gt 0) {
            Add-Check 'profile' 'unknown' 'Required services must be explicitly selected from the documented allowlist.'
            Emit-Report
            exit 1
        }
    }
    $printerValues = @($ExpectedPrinterName,$ExpectedPrinterDriver,$ExpectedPrinterIP)
    $provided = @($printerValues | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count
    $expectedIP = $null
    if ($provided -gt 0 -and ($provided -ne 3 -or -not (Safe-Input $ExpectedPrinterName) -or -not (Safe-Input $ExpectedPrinterDriver) -or $ExpectedPrinterName -match '[*?]' -or $ExpectedPrinterDriver -match '[*?]' -or $ExpectedPrinterIP -notmatch '^\d{1,3}(\.\d{1,3}){3}$' -or -not [Net.IPAddress]::TryParse($ExpectedPrinterIP,[ref]$expectedIP) -or $expectedIP.AddressFamily -ne 'InterNetwork' -or $expectedIP.ToString() -ne $ExpectedPrinterIP)) {
        Add-Check 'profile' 'unknown' 'Printer expectation requires exact queue, driver and canonical IPv4 address together.'
        Emit-Report
        exit 1
    }
    Add-Check 'target' 'pass' 'Explicit target matches local hostname.'
    try {
        $os = Get-CimInstance Win32_OperatingSystem -OperationTimeoutSec 15
        $uptime = [Math]::Max(0,[Math]::Floor(((Get-Date)-$os.LastBootUpTime).TotalHours))
        Add-Check 'os' 'observed' ('Windows build ' + [string]$os.BuildNumber + '; uptime ' + $uptime + ' hours.')
    } catch { Add-Check 'os' 'unknown' 'OS inventory unavailable.' }
    try {
        $disks = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -OperationTimeoutSec 15)
        if ($disks.Count -eq 0) { Add-Check 'disk' 'unknown' 'No fixed disks reported.' }
        foreach ($disk in $disks) {
            $id = 'disk:' + [string]$disk.DeviceID
            if (-not $disk.Size -or $null -eq $disk.FreeSpace -or $disk.FreeSpace -gt $disk.Size -or $disk.FreeSpace -lt 0) { Add-Check $id 'unknown' 'Capacity unavailable.'; continue }
            $pct = 100.0 * [double]$disk.FreeSpace / [double]$disk.Size
            $state = if ($pct -lt $minimum) { 'drift' } else { 'pass' }
            Add-Check $id $state ('Free space ' + [Math]::Round($pct,1) + '%; threshold ' + $minimum + '%.')
        }
    } catch { Add-Check 'disk' 'unknown' 'Disk inventory unavailable.' }
    foreach ($name in $required) {
        try {
            $svc = Get-Service -Name $name
            $state = if ($svc.Status -eq 'Running') { 'pass' } else { 'drift' }
            Add-Check ('service:' + $name) $state ('Expected Running; observed ' + [string]$svc.Status + '.')
        } catch { Add-Check ('service:' + $name) 'unknown' 'Required service unavailable.' }
    }
    if ($required.Count -eq 0) { Add-Check 'service' 'observed' 'No required-service baseline supplied; no service compliance verdict.' }
    try {
        $adapters = @(Get-NetAdapter | Where-Object { $_.Status -eq 'Up' })
        Add-Check 'network' 'observed' ($adapters.Count.ToString() + ' active adapter(s); no connectivity test performed.')
    } catch { Add-Check 'network' 'unknown' 'Adapter inventory unavailable.' }
    try {
        $pending = (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending' -ErrorAction Stop) -or (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired' -ErrorAction Stop)
        if ($pending) { Add-Check 'restart' 'observed' 'A servicing/update reboot marker is present; no restart attempted.' }
        else { Add-Check 'restart' 'observed' 'Neither of the two checked reboot markers is present; other reboot conditions may exist.' }
    } catch { Add-Check 'restart' 'unknown' 'Reboot marker inspection unavailable.' }
    foreach ($log in @('System','Application')) {
        try {
            $events = @(Get-WinEvent -FilterHashtable @{LogName=$log; Level=1,2; StartTime=(Get-Date).AddHours(-24)} -MaxEvents 50 -ErrorAction Stop)
            Add-Check ('events:' + $log) 'observed' ($events.Count.ToString() + ' recent critical/error events (capped at 50); message contents omitted.')
        } catch {
            if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') { Add-Check ('events:' + $log) 'observed' 'No matching critical/error events in the checked window.' }
            else { Add-Check ('events:' + $log) 'unknown' 'Event query unavailable.' }
        }
    }
    try {
        Import-Module PrintManagement -ErrorAction Stop
        $spooler = Get-Service -Name Spooler
        Add-Check 'printer:spooler' 'observed' ('Print Spooler: ' + [string]$spooler.Status + '.')
        if ($spooler.Status -ne 'Running') {
            if ($provided -eq 3) { Add-Check 'printer:assignment' 'unknown' 'Cannot verify assigned queue while spooler is stopped.' }
        } else {
            $queues = @(Get-Printer)
            Add-Check 'printer:inventory' 'observed' ($queues.Count.ToString() + ' queue(s) visible to the RMM execution identity.')
            if ($provided -eq 3) {
                $match = @($queues | Where-Object { $_.Name -ieq $ExpectedPrinterName })
                if ($match.Count -ne 1) { Add-Check 'printer:assignment' 'drift' 'Expected printer queue is missing or ambiguous.' }
                else {
                    $ports = @(Get-PrinterPort | Where-Object { $_.Name -ieq $match[0].PortName })
                    if ($match[0].DriverName -ine $ExpectedPrinterDriver -or $ports.Count -ne 1 -or $ports[0].PrinterHostAddress -ne $ExpectedPrinterIP -or $ports[0].PortNumber -ne 9100) {
                        Add-Check 'printer:assignment' 'drift' 'Assigned direct-IP queue, driver or RAW TCP port differs from profile.'
                    } else { Add-Check 'printer:assignment' 'pass' 'Assigned queue, driver name and RAW TCP port match; physical printing is not verified.' }
                }
            }
        }
    } catch { Add-Check 'printer' 'unknown' 'Printer inventory unavailable in this execution context.' }
    if (@($checks.ToArray() | Where-Object { $_.state -in @('drift','unknown') }).Count -eq 0) { $report.status = 'no_detected_drift' }
} catch {
    Add-Check 'audit' 'unknown' 'Audit stopped unexpectedly; review the RMM execution record.'
}
Emit-Report
if ($report.status -eq 'no_detected_drift') { exit 0 }
exit 1
