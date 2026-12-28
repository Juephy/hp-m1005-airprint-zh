param(
    [Parameter(Mandatory=$true)][string]$ImagePath,
    [string]$PrinterName = 'HP M1005 ESP32 RAW9100',
    [int]$MarginMm = 8,
    [string]$PrintToFile = ''
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$img = [System.Drawing.Image]::FromFile($ImagePath)
try {
    $doc = New-Object System.Drawing.Printing.PrintDocument
    $doc.PrinterSettings.PrinterName = $PrinterName
    if (-not $doc.PrinterSettings.IsValid) { throw "Printer not found: $PrinterName" }
    $doc.DocumentName = 'Phone Photo'
    $doc.PrintController = New-Object System.Drawing.Printing.StandardPrintController

    $margin = [int]($MarginMm * 100 / 25.4)
    $doc.DefaultPageSettings.Margins = New-Object System.Drawing.Printing.Margins($margin, $margin, $margin, $margin)
    $doc.DefaultPageSettings.Landscape = ($img.Width -gt $img.Height * 1.05)

    if ($PrintToFile) {
        $doc.PrinterSettings.PrintToFile = $true
        $doc.PrinterSettings.PrintFileName = $PrintToFile
    }

    $script:printImg = $img
    $doc.add_PrintPage({
        param($sender, $e)
        $g = $e.Graphics
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
        $b = $e.MarginBounds
        $iw = $script:printImg.Width
        $ih = $script:printImg.Height
        $scale = [Math]::Min($b.Width / $iw, $b.Height / $ih)
        $w = [int][Math]::Round($iw * $scale)
        $h = [int][Math]::Round($ih * $scale)
        $x = [int]($b.X + ($b.Width - $w) / 2)
        $y = [int]($b.Y + ($b.Height - $h) / 2)
        $g.DrawImage($script:printImg, $x, $y, $w, $h)
        $e.HasMorePages = $false
    })
    $doc.Print()
    $doc.Dispose()
} finally {
    $img.Dispose()
}
