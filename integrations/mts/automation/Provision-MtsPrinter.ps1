# MTS approved direct-IP printer provisioning. Windows PowerShell 5.1, 64-bit.
# Run through an authorized RMM job. Default plan mode makes no changes.
# The administrator must independently verify printer identity and site assignment.
# Existing mismatched queues/ports are never overwritten. No subnet scans or test pages.
param(
  [string]$Mode = $env:BREEZE_PARAM_MODE,
  [string]$ComputerName = $env:BREEZE_PARAM_COMPUTER_NAME,
  [string]$PrinterName = $env:BREEZE_PARAM_PRINTER_NAME,
  [string]$PrinterIP = $env:BREEZE_PARAM_PRINTER_IP,
  [string]$DriverName = $env:BREEZE_PARAM_DRIVER_NAME,
  [string]$PackageUrl = $env:BREEZE_PARAM_PACKAGE_URL,
  [string]$PackageSha256 = $env:BREEZE_PARAM_PACKAGE_SHA256,
  [string]$InfRelativePath = $env:BREEZE_PARAM_INF_RELATIVE_PATH
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if ([string]::IsNullOrWhiteSpace($Mode)) { $Mode = 'plan' }
$stage = $null
$result = [ordered]@{ computer = $env:COMPUTERNAME; mode = $Mode; status = 'failed'; steps = @(); functionalPrintVerified = $false }
$code = 1

function Record([string]$message) { $result.steps += $message }
function Fail([string]$message) { throw $message }

try {
  if ($Mode -notin @('audit','plan','apply')) { Fail 'Invalid mode. Use audit, plan or apply.' }
  if (-not [Environment]::Is64BitProcess) { Fail 'Use a 64-bit Windows PowerShell process.' }
  Import-Module PrintManagement -ErrorAction Stop
  $spooler = Get-Service -Name Spooler
  $result.spooler = [string]$spooler.Status

  if ($Mode -eq 'audit') {
    # Machine-wide observations in the RMM execution context, not user queues.
    if ($spooler.Status -eq 'Running') {
      $result.printers = @(Get-Printer | Select-Object Name, DriverName, PortName, PrinterStatus)
      $result.drivers = @(Get-PrinterDriver | Select-Object Name, Manufacturer)
      $result.ports = @(Get-PrinterPort | Select-Object Name, PrinterHostAddress, PortNumber)
      $result.status = 'observed'
      $code = 0
    } else {
      $result.status = 'review_required'
      Record 'Print Spooler is not running. No service change was attempted.'
    }
  } else {
    foreach ($value in @($ComputerName,$PrinterName,$PrinterIP,$DriverName)) {
      if ([string]::IsNullOrWhiteSpace($value) -or $value.Length -gt 255 -or $value -match '[\x00-\x1f\x7f]') { Fail 'Required input is missing or invalid.' }
    }
    if ($ComputerName -ine $env:COMPUTERNAME) { Fail 'Target hostname does not match approved input.' }
    if ($PrinterName -match '[*?]' -or $DriverName -match '[*?]') { Fail 'Wildcard names are not accepted.' }
    $ip = $null
    if ($PrinterIP -notmatch '^\d{1,3}(\.\d{1,3}){3}$' -or -not [Net.IPAddress]::TryParse($PrinterIP,[ref]$ip) -or $ip.AddressFamily -ne 'InterNetwork' -or $ip.ToString() -ne $PrinterIP -or [Net.IPAddress]::IsLoopback($ip)) { Fail 'An exact canonical IPv4 printer address is required.' }
    $bytes = $ip.GetAddressBytes()
    if ($bytes[0] -eq 0 -or $bytes[0] -ge 224 -or ($bytes[0] -eq 169 -and $bytes[1] -eq 254)) { Fail 'Unsupported destination address.' }
    $portName = 'MTS_IP_' + $PrinterIP
    $result.printer = $PrinterName
    $result.address = $PrinterIP
    $result.driver = $DriverName
    if ($spooler.Status -ne 'Running') { Fail 'Print Spooler stopped; approved service repair required.' }

    $queue = @(Get-Printer | Where-Object { $_.Name -ieq $PrinterName })
    if ($queue.Count -gt 1) { Fail 'Ambiguous printer queue.' }
    if ($queue.Count -eq 1 -and ($queue[0].PortName -ine $portName -or $queue[0].DriverName -ine $DriverName)) { Fail 'Existing printer differs from approved configuration. Review required; no overwrite.' }
    $port = @(Get-PrinterPort | Where-Object { $_.Name -ieq $portName })
    if ($port.Count -gt 1 -or ($port.Count -eq 1 -and ($port[0].PrinterHostAddress -ne $PrinterIP -or $port[0].PortNumber -ne 9100))) { Fail 'Existing port conflicts with approved configuration.' }
    $driver = @(Get-PrinterDriver | Where-Object { $_.Name -ieq $DriverName })

    # Single explicitly approved address, bounded TCP connection. Not a physical print test.
    $client = New-Object Net.Sockets.TcpClient
    try {
      $pending = $client.ConnectAsync($ip,9100)
      if (-not $pending.Wait(5000) -or -not $client.Connected) { Fail 'Printer TCP 9100 is not reachable.' }
    } finally { $client.Dispose() }
    Record 'Approved destination TCP 9100 reachable; physical printer identity is not inferred from connectivity.'

    $packageSupplied = -not [string]::IsNullOrWhiteSpace($PackageUrl) -or -not [string]::IsNullOrWhiteSpace($PackageSha256) -or -not [string]::IsNullOrWhiteSpace($InfRelativePath)
    if ($packageSupplied) {
      $uri = $null
      if (-not [Uri]::TryCreate($PackageUrl,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or $uri.UserInfo -or $uri.Fragment) { Fail 'Approved package must be an HTTPS URL without embedded credentials or fragments.' }
      if ($PackageSha256 -notmatch '^[0-9a-fA-F]{64}$') { Fail 'Approved SHA-256 pin required.' }
      if ([string]::IsNullOrWhiteSpace($InfRelativePath) -or [IO.Path]::IsPathRooted($InfRelativePath) -or $InfRelativePath -match '[:*?]' -or $InfRelativePath -notmatch '\.inf$' -or ($InfRelativePath -split '[\\/]' | Where-Object { $_ -in @('','.','..') })) { Fail 'Exact relative INF path required.' }
    }

    if ($queue.Count -eq 1 -and $port.Count -eq 1 -and $driver.Count -ge 1) {
      $result.status = 'already_configured'
      Record 'Queue, port and registered driver match. No changes made.'
      $code = 0
    } elseif ($Mode -eq 'plan') {
      if ($driver.Count -eq 0) { Record $(if ($packageSupplied) { 'Would download pinned ZIP, stage its approved INF and register the exact driver.' } else { 'Driver must be staged by an approved package deployment or supplied as a pinned ZIP.' }) }
      if ($port.Count -eq 0) { Record 'Would create a dedicated RAW TCP 9100 port.' }
      if ($queue.Count -eq 0) { Record 'Would create the named printer queue.' }
      $result.status = 'plan_only'
      $code = 0
    } else {
      $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
      $principal = New-Object Security.Principal.WindowsPrincipal($identity)
      if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Fail 'Approved elevated RMM execution required.' }
      if ($driver.Count -eq 0) {
        if ($packageSupplied) {
          if ($PSVersionTable.PSEdition -ne 'Desktop') { Fail 'ZIP staging requires Windows PowerShell 5.1.' }
          # New private staging directory, protected ACL at creation. Never take a user-supplied local directory.
          $stageCandidate = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) ('MTS-Printer-' + [Guid]::NewGuid().ToString('N'))
          $acl = New-Object Security.AccessControl.DirectorySecurity
          $acl.SetAccessRuleProtection($true,$false)
          foreach ($sid in @('S-1-5-18','S-1-5-32-544')) {
            $rule = New-Object Security.AccessControl.FileSystemAccessRule(
              (New-Object Security.Principal.SecurityIdentifier($sid)), 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
            $acl.AddAccessRule($rule)
          }
          [IO.Directory]::CreateDirectory($stageCandidate,$acl) | Out-Null
          $stage = $stageCandidate
          if ((Get-Item -LiteralPath $stage).Attributes -band [IO.FileAttributes]::ReparsePoint) { Fail 'Unsafe staging directory.' }
          $zip = Join-Path $stage 'driver.zip'
          $curl = Join-Path ([Environment]::SystemDirectory) 'curl.exe'
          if (-not (Test-Path -LiteralPath $curl -PathType Leaf)) { Fail 'Windows curl.exe is unavailable.' }
          $downloaded = $false
          for ($attempt=1; $attempt -le 3; $attempt++) {
            # Retry the same partial file when the server supports HTTP Range. No redirects or TLS bypass.
            $args = @('--disable','--silent','--show-error','--fail','--proto','=https','--connect-timeout','30','--max-time','600','--max-filesize','1073741824','--output',$zip)
            if (Test-Path -LiteralPath $zip -PathType Leaf) { $args += @('--continue-at','-') }
            $args += @('--',$PackageUrl)
            $savedPreference = $ErrorActionPreference
            try {
              $ErrorActionPreference = 'Continue'
              & $curl @args 2>$null | Out-Null
              $curlCode = $LASTEXITCODE
            } finally { $ErrorActionPreference = $savedPreference }
            if ($curlCode -eq 0) { $downloaded = $true; break }
            Record ('Package transfer attempt ' + $attempt + ' failed with curl exit ' + $curlCode + '.')
            if ($curlCode -in @(33,36) -and (Test-Path -LiteralPath $zip)) { Remove-Item -LiteralPath $zip -Force }
            if ($curlCode -notin @(5,6,7,18,28,33,35,36,52,55,56,92)) { break }
            if ($attempt -lt 3) { Start-Sleep -Seconds (2*$attempt) }
          }
          if (-not $downloaded) { Fail 'Approved package download failed after bounded retries.' }
          if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ine $PackageSha256) { Fail 'Package SHA-256 mismatch. No driver installed.' }
          Record 'Approved package SHA-256 verified.'

          # Extract files manually to a private directory, reject path escapes and oversized archives.
          Add-Type -AssemblyName System.IO.Compression.FileSystem
          $expanded = Join-Path $stage 'expanded'
          [IO.Directory]::CreateDirectory($expanded) | Out-Null
          $prefix = [IO.Path]::GetFullPath($expanded) + [IO.Path]::DirectorySeparatorChar
          $archive = [IO.Compression.ZipFile]::OpenRead($zip)
          try {
            if ($archive.Entries.Count -gt 10000) { Fail 'Archive entry limit exceeded.' }
            $total = [long]0
            foreach ($entry in $archive.Entries) {
              $total += $entry.Length
              if ($total -gt 1073741824) { Fail 'Expanded package exceeds one GiB.' }
              $rel = $entry.FullName.Replace('/','\')
              $segments = $rel.TrimEnd('\') -split '\\'
              if ([IO.Path]::IsPathRooted($rel) -or $rel -match '[:*?]' -or ($segments | Where-Object { $_ -in @('','.','..') -or $_ -match '[. ]$' -or $_ -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)' })) { Fail 'Unsafe archive path.' }
              $dest = [IO.Path]::GetFullPath((Join-Path $expanded $rel))
              if (-not $dest.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) { Fail 'Archive path escapes staging.' }
              if ($rel.EndsWith('\')) { [IO.Directory]::CreateDirectory($dest) | Out-Null; continue }
              [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest)) | Out-Null
              $src = $entry.Open()
              try {
                $dst = [IO.File]::Open($dest,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
                try {
                  $buffer = New-Object byte[] 65536
                  $written = [long]0
                  while (($read = $src.Read($buffer,0,$buffer.Length)) -gt 0) {
                    $written += $read
                    if ($written -gt $entry.Length) { Fail 'Archive entry exceeded its declared length.' }
                    $dst.Write($buffer,0,$read)
                  }
                  if ($written -ne $entry.Length) { Fail 'Archive entry length mismatch.' }
                } finally { $dst.Dispose() }
              } finally { $src.Dispose() }
            }
          } finally { $archive.Dispose() }
          $inf = [IO.Path]::GetFullPath((Join-Path $expanded $InfRelativePath))
          if (-not $inf.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $inf -PathType Leaf)) { Fail 'Approved INF is missing.' }
          # Windows driver-store/signature policy is authoritative. Do not execute any bundled EXE or bypass signing.
          $pnputil = Join-Path ([Environment]::SystemDirectory) 'pnputil.exe'
          & $pnputil /add-driver $inf | Out-Null
          if ($LASTEXITCODE -ne 0) { Fail ('Driver staging failed or requires intervention; pnputil exit ' + $LASTEXITCODE) }
          Record 'Approved INF staged through Windows driver store.'
        }
        Add-PrinterDriver -Name $DriverName -ErrorAction Stop
        if (-not @(Get-PrinterDriver | Where-Object { $_.Name -ieq $DriverName }).Count) { Fail 'Exact printer driver registration was not verified.' }
        Record 'Exact printer driver registered.'
      }
      if ($port.Count -eq 0) {
        Add-PrinterPort -Name $portName -PrinterHostAddress $PrinterIP -PortNumber 9100
        Record 'Dedicated printer port created.'
      }
      if ($queue.Count -eq 0) {
        Add-Printer -Name $PrinterName -DriverName $DriverName -PortName $portName
        Record 'Printer queue created.'
      }
      $actual = @(Get-Printer | Where-Object { $_.Name -ieq $PrinterName })
      $actualPort = @(Get-PrinterPort | Where-Object { $_.Name -ieq $portName })
      if ($actual.Count -ne 1 -or $actual[0].DriverName -ine $DriverName -or $actual[0].PortName -ine $portName -or $actualPort.Count -ne 1 -or $actualPort[0].PrinterHostAddress -ne $PrinterIP -or $actualPort[0].PortNumber -ne 9100) { Fail 'Post-installation configuration verification failed.' }
      $result.status = 'configured'
      Record 'Queue and port configuration verified; physical print test still required.'
      $code = 0
    }
  }
} catch {
  # Never emit raw exceptions: URLs, account details and package paths can be sensitive.
  $result.status = 'review_required'
  $result.error = 'Automation stopped. Review recorded steps and Windows/RMM diagnostics. Existing configuration was not deliberately removed.'
  # Controlled failures above are useful; other errors return a type only.
  if ($_.FullyQualifiedErrorId -eq $_.Exception.Message -and $_.Exception.Message -notmatch 'https?://') {
    $result.error = $_.Exception.Message
  } else {
    $result.errorType = $_.Exception.GetType().Name
  }
} finally {
  if ($stage) {
    try {
      if (-not ((Get-Item -LiteralPath $stage).Attributes -band [IO.FileAttributes]::ReparsePoint)) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction Stop }
    } catch { Record 'Private package staging cleanup requires administrator review.' }
  }
}
$result | ConvertTo-Json -Depth 5 -Compress
exit $code
