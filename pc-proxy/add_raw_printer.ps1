$ErrorActionPreference = 'Stop'
$ip   = '192.168.110.207'
$port = 'ESP32_M1005_9100'
$name = 'HP M1005 ESP32 RAW9100'
$drv  = 'HP LaserJet M1005 Class Driver'

Write-Host "== Remove old entries (if any)"
Get-Printer -Name $name -ErrorAction SilentlyContinue | Remove-Printer -ErrorAction SilentlyContinue
Get-PrinterPort -Name $port -ErrorAction SilentlyContinue | Remove-PrinterPort -ErrorAction SilentlyContinue

Write-Host "== Add TCP/IP port $port -> $ip : 9100 (RAW)"
Add-PrinterPort -Name $port -PrinterHostAddress $ip -PortNumber 9100

Write-Host "== Add printer using existing HP XQX driver"
Add-Printer -Name $name -DriverName $drv -PortName $port

# Force RAW protocol + no SNMP + no bidirectional in registry
$portKey = "HKLM:\SYSTEM\CurrentControlSet\Control\Print\Monitors\Standard TCP/IP Port\Ports\$port"
if (Test-Path $portKey) {
    New-ItemProperty -Path $portKey -Name 'Protocol'   -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $portKey -Name 'SNMPEnabled' -Value 0 -PropertyType DWord -Force | Out-Null
}
$pkey = "HKLM:\SYSTEM\CurrentControlSet\Control\Print\Printers\$name"
if (Test-Path $pkey) {
    New-ItemProperty -Path $pkey -Name 'BiDi' -Value 0 -PropertyType DWord -Force | Out-Null
}

Write-Host "== Restart print spooler to apply port settings"
try { Restart-Service -Name Spooler -Force -ErrorAction Stop } catch { Write-Host ("Spooler restart skipped: " + $_.Exception.Message) }

Write-Host "== Result"
Get-Printer -Name $name | Format-List Name, DriverName, PortName, PrinterStatus

Start-Sleep -Seconds 3
try {
    $w = Get-CimInstance Win32_Printer -Filter "Name='$name'"
    $r = Invoke-CimMethod -InputObject $w -MethodName PrintTestPage
    Write-Host ("Test page job sent, ReturnValue=" + $r.ReturnValue + " (0=OK). Check the printer output.")
} catch {
    Write-Host ("Test page not auto-sent: " + $_.Exception.Message)
}
Write-Host "DONE. Select printer '$name' when printing photos from Windows."
