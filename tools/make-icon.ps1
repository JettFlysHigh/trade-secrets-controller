# Renders src\app.ico (16-256 px) for the Trade Secrets Control window and shortcuts: a rounded square with the
# app's blue-to-violet gradient and a rising trend line. Re-run after changing the design; commit the .ico.
param([string]$Out = (Join-Path (Split-Path $PSScriptRoot) 'src\app.ico'), [string]$PreviewPng)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
function New-Frame([int]$s) {
  $bmp = New-Object Drawing.Bitmap $s, $s, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'; $g.Clear([Drawing.Color]::Transparent)
  $pad = [math]::Max(0.5, $s * 0.04); $w = $s - 2 * $pad; $r = $w * 0.24
  $path = New-Object Drawing.Drawing2D.GraphicsPath
  $path.AddArc($pad, $pad, 2 * $r, 2 * $r, 180, 90); $path.AddArc($pad + $w - 2 * $r, $pad, 2 * $r, 2 * $r, 270, 90)
  $path.AddArc($pad + $w - 2 * $r, $pad + $w - 2 * $r, 2 * $r, 2 * $r, 0, 90); $path.AddArc($pad, $pad + $w - 2 * $r, 2 * $r, 2 * $r, 90, 90); $path.CloseFigure()
  $bg = New-Object Drawing.Drawing2D.LinearGradientBrush ((New-Object Drawing.PointF 0, 0), (New-Object Drawing.PointF $s, $s), [Drawing.Color]::FromArgb(255, 0x2F, 0x6F, 0xE4), [Drawing.Color]::FromArgb(255, 0x8B, 0x6C, 0xF6))
  $g.FillPath($bg, $path)
  # soft top highlight
  $hl = New-Object Drawing.Drawing2D.LinearGradientBrush ((New-Object Drawing.PointF 0, 0), (New-Object Drawing.PointF 0, ($s + 1)), [Drawing.Color]::FromArgb(40, 255, 255, 255), [Drawing.Color]::FromArgb(0, 255, 255, 255))
  $bl = New-Object Drawing.Drawing2D.Blend 3; $bl.Factors = [single[]](0, 1, 1); $bl.Positions = [single[]](0, 0.55, 1); $hl.Blend = $bl
  $g.FillPath($hl, $path)
  # rising trend line
  $pts = if ($s -le 20) { @(@(0.22, 0.70), @(0.45, 0.48), @(0.58, 0.60), @(0.80, 0.30)) } else { @(@(0.20, 0.70), @(0.40, 0.50), @(0.55, 0.61), @(0.80, 0.31)) }
  $pf = [Drawing.PointF[]]($pts | ForEach-Object { New-Object Drawing.PointF ($_[0] * $s), ($_[1] * $s) })
  $pen = New-Object Drawing.Pen ([Drawing.Color]::White), ([math]::Max(1.6, $s * 0.085))
  $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
  $g.DrawLines($pen, $pf)
  if ($s -ge 24) {   # end dot
    $d = $s * 0.15; $e = $pf[-1]
    $g.FillEllipse([Drawing.Brushes]::White, $e.X - $d / 2, $e.Y - $d / 2, $d, $d)
  }
  $g.Dispose(); $bmp
}
$sizes = 16, 20, 24, 32, 40, 48, 64, 128, 256
$pngs = foreach ($s in $sizes) { $b = New-Frame $s; $ms = New-Object IO.MemoryStream; $b.Save($ms, [Drawing.Imaging.ImageFormat]::Png); if ($PreviewPng -and $s -eq 256) { $b.Save($PreviewPng) }; $b.Dispose(); , $ms.ToArray() }
$fs = [IO.File]::Create($Out); $bw = New-Object IO.BinaryWriter $fs
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$off = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
  $s = $sizes[$i]; $bw.Write([byte]$(if ($s -ge 256) { 0 } else { $s })); $bw.Write([byte]$(if ($s -ge 256) { 0 } else { $s }))
  $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$pngs[$i].Length); $bw.Write([uint32]$off); $off += $pngs[$i].Length
}
foreach ($p in $pngs) { $bw.Write($p) }
$bw.Close(); "wrote $Out"

