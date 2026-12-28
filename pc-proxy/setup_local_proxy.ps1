$ErrorActionPreference = 'Stop'
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'ERROR: Right-click setup_local_proxy.bat -> Run as administrator.'
    exit 1
}

$printerIp  = '192.168.110.207'
$name       = 'HP M1005 ESP32 RAW9100'
$drv        = 'HP LaserJet M1005 Class Driver'
$localPort  = 'ESP32_M1005_LOCAL'
$listenPort = 19101
$dir        = Split-Path -Parent $MyInvocation.MyCommand.Path
$exe        = Join-Path $dir 'm1005_raw_proxy.exe'
$py         = Join-Path $dir 'm1005_raw_proxy.py'
$pythonw    = 'C:\Users\LENOVO\.workbuddy\binaries\python\versions\3.13.12\pythonw.exe'
$useExe     = Test-Path $exe
if ($useExe) {
    $launchExe  = $exe
    $launchArgs = $null
    $launchCmd  = '"' + $exe + '"'
    Write-Host "== Proxy binary: $exe"
} elseif (Test-Path $py) {
    if (-not (Test-Path $pythonw)) { throw "Missing $pythonw (this PC has no bundled exe)" }
    $launchExe  = $pythonw
    $launchArgs = '"' + $py + '"'
    $launchCmd  = '"' + $pythonw + '" "' + $py + '"'
    Write-Host "== Proxy script: $py"
} else {
    throw "Missing m1005_raw_proxy.exe / m1005_raw_proxy.py next to this script"
}

function Test-ProxyPort {
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $c.Connect('127.0.0.1', $listenPort)
        $c.Close()
        return $true
    } catch { return $false }
}

function Start-Proxy {
    if ($launchArgs) {
        Start-Process -FilePath $launchExe -ArgumentList $launchArgs -WindowStyle Hidden
    } else {
        Start-Process -FilePath $launchExe -WindowStyle Hidden
    }
}

Write-Host '== 0/7 Ensure HP M1005 XQX print driver is installed'
$haveDrv = Get-PrinterDriver -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $drv }
if (-not $haveDrv) {
    $inf = Join-Path $dir 'drvstore\prnhpcl1.inf'
    if (-not (Test-Path $inf)) {
        throw "Driver '$drv' not installed and drvstore\prnhpcl1.inf is missing. Copy the complete pc2_package folder."
    }
    Write-Host "   installing driver from $inf ..."
    & pnputil.exe /add-driver $inf /install | Out-Host
    Start-Sleep -Seconds 2
    $haveDrv = Get-PrinterDriver -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $drv }
    if (-not $haveDrv) { throw "pnputil finished but driver '$drv' is still not listed." }
}
Write-Host "   driver OK: $drv"

Write-Host '== 1/7 Start local XQX normalizer'
if (-not (Test-ProxyPort)) {
    Start-Proxy
    Start-Sleep -Seconds 2
}
if (-not (Test-ProxyPort)) { throw "Proxy failed to listen on 127.0.0.1:$listenPort" }
Write-Host "   listening 127.0.0.1:$listenPort -> ${printerIp}:9100"

Write-Host "== 2/7 Create/verify local RAW port $localPort"
if (-not (Get-PrinterPort -Name $localPort -ErrorAction SilentlyContinue)) {
    Add-PrinterPort -Name $localPort -PrinterHostAddress '127.0.0.1' -PortNumber $listenPort
}
$portKey = "HKLM:\SYSTEM\CurrentControlSet\Control\Print\Monitors\Standard TCP/IP Port\Ports\$localPort"
if (Test-Path $portKey) {
    New-ItemProperty -Path $portKey -Name 'Protocol'    -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $portKey -Name 'SNMPEnabled' -Value 0 -PropertyType DWord -Force | Out-Null
}

Write-Host "== 3/7 Point printer '$name' to local normalizer port"
if (-not (Get-Printer -Name $name -ErrorAction SilentlyContinue)) {
    Add-Printer -Name $name -DriverName $drv -PortName $localPort
} else {
    Set-Printer -Name $name -PortName $localPort
}
$pkey = "HKLM:\SYSTEM\CurrentControlSet\Control\Print\Printers\$name"
if (Test-Path $pkey) {
    New-ItemProperty -Path $pkey -Name 'BiDi' -Value 0 -PropertyType DWord -Force | Out-Null
}

Write-Host '== 4/7 Enable auto-start at logon'
$startup = [Environment]::GetFolderPath('Startup')
$vbs = Join-Path $startup 'M1005_RAW_Proxy.vbs'
$escapedCmd = $launchCmd.Replace('"', '""')
$vbsContent = 'Set sh = CreateObject("WScript.Shell")' + "`r`n" + 'sh.Run "' + $escapedCmd + '", 0, False' + "`r`n"
Set-Content -Path $vbs -Value $vbsContent -Encoding ASCII
Write-Host "   startup: $vbs"

Write-Host '== 5/7 Restart print spooler'
try { Restart-Service -Name Spooler -Force -ErrorAction Stop } catch { Write-Host ('   spooler restart skipped: ' + $_.Exception.Message) }
Start-Sleep -Seconds 3
if (-not (Test-ProxyPort)) {
    Start-Proxy
    Start-Sleep -Seconds 2
}

Write-Host '== 6/7 Check printer mapping'
Get-Printer -Name $name | Format-List Name, DriverName, PortName, PrinterStatus

Write-Host '== 7/7 Send a test page through the normalizer'
Start-Sleep -Seconds 1
try {
    $w = Get-CimInstance Win32_Printer -Filter "Name='$name'"
    $r = Invoke-CimMethod -InputObject $w -MethodName PrintTestPage
    Write-Host ("   TestPage ReturnValue=" + $r.ReturnValue + " (0=OK). Check printer output.")
} catch {
    Write-Host ("   Could not auto-send test page: " + $_.Exception.Message)
}
Write-Host ('DONE. Log: ' + (Join-Path $dir 'm1005_raw_proxy.log'))
