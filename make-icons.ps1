Add-Type -AssemblyName System.Drawing

$root = 'C:\Users\Me\Documents\GitHub\kapuka_food'
$master = Join-Path $root 'vibe_images\house-of-ox-mark-master_1796940427433_17d8151a.png'
$work = Join-Path $env:TEMP 'hox-silhouette.png'

# The generated mark is nearly full-bleed, so it is keyed to alpha, cropped to its own
# bounding box and then re-padded per target: an adaptive foreground has to leave the outer
# 22% of the canvas empty or the launcher mask cuts the horn tips off.
function New-TightSilhouette($src, $dst) {
  $source = New-Object System.Drawing.Bitmap($src)
  $w = $source.Width
  $h = $source.Height
  # LockBits with a 32-bit request against a 24-bit bitmap hands back a scratch buffer whose
  # edits are dropped on UnlockBits, so the master is redrawn into a bitmap that is genuinely
  # Format32bppArgb before any pixel work happens.
  $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $prep = [System.Drawing.Graphics]::FromImage($bmp)
  $prep.DrawImage($source, 0, 0, $w, $h)
  $prep.Dispose()
  $source.Dispose()
  $rect = New-Object System.Drawing.Rectangle(0, 0, $w, $h)
  $data = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadWrite, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $bytes = New-Object byte[] ($data.Stride * $data.Height)
  [System.Runtime.InteropServices.Marshal]::Copy($data.Scan0, $bytes, 0, $bytes.Length)
  $lo = 18.0
  $span = 92.0
  $minX = $w; $minY = $h; $maxX = -1; $maxY = -1
  $clear = 0
  $solid = 0
  for ($y = 0; $y -lt $h; $y++) {
    $row = $y * $data.Stride
    for ($x = 0; $x -lt $w; $x++) {
      $i = $row + $x * 4
      $lum = 0.299 * $bytes[$i + 2] + 0.587 * $bytes[$i + 1] + 0.114 * $bytes[$i]
      $a = ($lum - $lo) / $span
      if ($a -lt 0) { $a = 0 } elseif ($a -gt 1) { $a = 1 }
      $alpha = [byte][Math]::Round($a * 255)
      $bytes[$i] = 255; $bytes[$i + 1] = 255; $bytes[$i + 2] = 255; $bytes[$i + 3] = $alpha
      if ($alpha -eq 0) { $clear += 1 }
      if ($alpha -gt 200) {
        $solid += 1
        if ($x -lt $minX) { $minX = $x }
        if ($x -gt $maxX) { $maxX = $x }
        if ($y -lt $minY) { $minY = $y }
        if ($y -gt $maxY) { $maxY = $y }
      }
    }
  }
  [System.Runtime.InteropServices.Marshal]::Copy($bytes, 0, $data.Scan0, $bytes.Length)
  $bmp.UnlockBits($data)
  Write-Output "keyed pixels: transparent=$clear solid=$solid of $($w * $h)"
  $bw = $maxX - $minX + 1
  $bh = $maxY - $minY + 1
  $side = [Math]::Max($bw, $bh)
  $cx = [int][Math]::Round($minX + $bw / 2 - $side / 2)
  $cy = [int][Math]::Round($minY + $bh / 2 - $side / 2)
  if ($cx -lt 0) { $cx = 0 }
  if ($cy -lt 0) { $cy = 0 }
  if ($cx + $side -gt $w) { $side = $w - $cx }
  if ($cy + $side -gt $h) { $side = $h - $cy }
  $crop = New-Object System.Drawing.Rectangle($cx, $cy, $side, $side)
  $tight = $bmp.Clone($crop, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $tight.Save($dst, [System.Drawing.Imaging.ImageFormat]::Png)
  $tight.Dispose()
  $bmp.Dispose()
  Write-Output "mark bbox ${bw}x${bh} cropped to square $side at $cx,$cy"
}

function Get-TintMatrix([int]$r, [int]$g, [int]$b) {
  # The silhouette is pure white carrying only a keyed alpha ramp, so scaling each channel by
  # the target colour tints it without disturbing that ramp.
  $m = New-Object System.Drawing.Imaging.ColorMatrix
  $m.Matrix00 = $r / 255.0
  $m.Matrix11 = $g / 255.0
  $m.Matrix22 = $b / 255.0
  $m.Matrix33 = 1.0
  $m.Matrix44 = 1.0
  return $m
}

function New-Canvas($size, $fill) {
  $bmp = New-Object System.Drawing.Bitmap($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $gfx = [System.Drawing.Graphics]::FromImage($bmp)
  $gfx.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $gfx.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
  $gfx.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $gfx.Clear([System.Drawing.Color]::Transparent)
  if ($fill) {
    $brush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, $fill[0], $fill[1], $fill[2]))
    $gfx.FillRectangle($brush, 0, 0, $size, $size)
    $brush.Dispose()
  }
  return @($bmp, $gfx)
}

function Write-Mark($pair, $sil, $size, $fraction, $tint) {
  $draw = [int][Math]::Round($size * $fraction)
  $off = [int][Math]::Round(($size - $draw) / 2)
  $rect = New-Object System.Drawing.Rectangle($off, $off, $draw, $draw)
  $attrs = New-Object System.Drawing.Imaging.ImageAttributes
  $attrs.SetColorMatrix((Get-TintMatrix $tint[0] $tint[1] $tint[2]))
  $pair[1].DrawImage($sil, $rect, 0, 0, $sil.Width, $sil.Height, [System.Drawing.GraphicsUnit]::Pixel, $attrs)
  $attrs.Dispose()
}

function Save-Canvas($pair, $dst) {
  $pair[1].Dispose()
  $pair[0].Save($dst, [System.Drawing.Imaging.ImageFormat]::Png)
  $pair[0].Dispose()
}

New-TightSilhouette $master $work
$sil = New-Object System.Drawing.Bitmap($work)

# field = launcher background, mark = artwork colour on that field,
# splash = artwork colour on the black native splash (never the field colour's ink).
$apps = @(
  @{ dir = 'customer'; sub = 'assets\images'; field = @(0, 0, 0);      mark = @(199, 204, 209); splash = @(199, 204, 209) },
  @{ dir = 'admin';    sub = 'assets\images'; field = @(251, 191, 36); mark = @(0, 0, 0);      splash = @(251, 191, 36) },
  @{ dir = 'driver';   sub = 'assets';         field = @(114, 191, 0); mark = @(0, 0, 0);      splash = @(114, 191, 0) }
)

foreach ($a in $apps) {
  $base = Join-Path $root ($a.dir + '\' + $a.sub)
  $field = $a.field
  $mark = $a.mark

  $p = New-Canvas 1024 $field; Write-Mark $p $sil 1024 0.70 $mark; Save-Canvas $p (Join-Path $base 'icon.png')
  $p = New-Canvas 432 $null;   Write-Mark $p $sil 432 0.60 $mark;  Save-Canvas $p (Join-Path $base 'android-icon-foreground.png')
  $p = New-Canvas 432 $null;   Write-Mark $p $sil 432 0.60 @(255, 255, 255); Save-Canvas $p (Join-Path $base 'android-icon-monochrome.png')
  $p = New-Canvas 432 $field;  Save-Canvas $p (Join-Path $base 'android-icon-background.png')
  $p = New-Canvas 1024 $null;  Write-Mark $p $sil 1024 0.92 $a.splash; Save-Canvas $p (Join-Path $base 'splash-icon.png')
  $p = New-Canvas 512 $field;  Write-Mark $p $sil 512 0.70 $mark;  Save-Canvas $p (Join-Path $base 'store-icon.png')
  $p = New-Canvas 64 $field;   Write-Mark $p $sil 64 0.70 $mark;   Save-Canvas $p (Join-Path $base 'favicon.png')

  Write-Output "$($a.dir) -> $base"
}

$sil.Dispose()
Remove-Item $work -Force
