$ErrorActionPreference = 'Stop'
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'ERROR: Right-click setup_phone_print.bat -> Run as administrator.'
    exit 1
}

$dir       = Split-Path -Parent $MyInvocation.MyCommand.Path
$server    = Join-Path $dir 'phone_print_server.py'
$printPs1  = Join-Path $dir 'print_image.ps1'
$pythonw   = 'C:\Users\LENOVO\.workbuddy\binaries\python\versions\3.13.12\pythonw.exe'
$proxyPy   = Join-Path $dir 'm1005_raw_proxy.py'
$proxyExe  = Join-Path $dir 'm1005_raw_proxy.exe'
$httpPort  = 8080
$proxyPort = 19101
foreach ($f in @($server, $printPs1, $pythonw)) {
    if (-not (Test-Path $f)) { throw "Missing required file: $f" }
}

function Test-LocalPort([int]$port) {
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $c.Connect('127.0.0.1', $port)
        $c.Close()
        return $true
    } catch { return $false }
}

Write-Host '== 1/6 Ensure RAW XQX normalizer is running (port 19101)'
if (-not (Test-LocalPort $proxyPort)) {
    if (Test-Path $proxyExe) {
        Start-Process -FilePath $proxyExe -WorkingDirectory $dir -WindowStyle Hidden
    } elseif (Test-Path $proxyPy) {
        Start-Process -FilePath $pythonw -ArgumentList ('"' + $proxyPy + '"') -WorkingDirectory $dir -WindowStyle Hidden
    } else {
        throw 'm1005_raw_proxy.exe / .py not found. Run setup_local_proxy.bat first.'
    }
    Start-Sleep -Seconds 2
}
if (-not (Test-LocalPort $proxyPort)) { throw 'RAW normalizer is not listening on 127.0.0.1:19101. Run setup_local_proxy.bat first.' }
Write-Host '   OK 127.0.0.1:19101'

Write-Host "== 2/6 Add firewall rule for phone upload page (TCP $httpPort)"
$ruleName = 'M1005 Phone Print (TCP 8080)'
Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
New-NetFirewallRule -DisplayName $ruleName -Direction Inbound -Protocol TCP -LocalPort $httpPort -Action Allow -Profile Any | Out-Null
Write-Host '   firewall rule added'

Write-Host '== 3/6 Start phone upload server'
if (-not (Test-LocalPort $httpPort)) {
    Start-Process -FilePath $pythonw -ArgumentList ('"' + $server + '"') -WorkingDirectory $dir -WindowStyle Hidden
    Start-Sleep -Seconds 2
}
if (-not (Test-LocalPort $httpPort)) { throw "Phone print server failed to listen on port $httpPort" }

Write-Host '== 4/6 Enable auto-start at logon'
$startup = [Environment]::GetFolderPath('Startup')
$vbs = Join-Path $startup 'M1005_Phone_Print.vbs'
$launchCmd = '"' + $pythonw + '" "' + $server + '"'
$escapedCmd = $launchCmd.Replace('"', '""')
$vbsContent = 'Set sh = CreateObject("WScript.Shell")' + "`r`n" + 'sh.Run "' + $escapedCmd + '", 0, False' + "`r`n"
Set-Content -Path $vbs -Value $vbsContent -Encoding ASCII
Write-Host "   startup: $vbs"

Write-Host '== 5/6 Check HTTP health from this PC'
try {
    $c = New-Object System.Net.Sockets.TcpClient
    $c.Connect('127.0.0.1', $httpPort)
    $stream = $c.GetStream()
    $stream.ReadTimeout = 3000
    $req = [Text.Encoding]::ASCII.GetBytes("GET /health HTTP/1.0`r`nHost: 127.0.0.1`r`n`r`n")
    $stream.Write($req, 0, $req.Length)
    $reader = New-Object System.IO.StreamReader($stream)
    $reply = $reader.ReadToEnd()
    $c.Close()
    if ($reply -notmatch 'ok') { throw "Unexpected health reply: $reply" }
    Write-Host '   health OK'
} catch {
    throw ('Phone print server health check failed: ' + $_.Exception.Message)
}

Write-Host '== 6/6 Phone URL (same Wi-Fi / LAN as this PC)'
$ips = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
       Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
       Select-Object -ExpandProperty IPAddress -Unique
if (-not $ips) { $ips = @('192.168.110.89') }
foreach ($ip in $ips) {
    Write-Host ("   http://$ip`:8080")
}
Write-Host ''
Write-Host 'Open the URL above in the phone browser (connected to the same clinic Wi-Fi).'
Write-Host 'Choose a photo, tap 上传并打印 -> PC prints it at native 600 dpi on HP M1005.'
Write-Host ('Logs: ' + (Join-Path $dir 'phone_print.log'))
