# Vovy "Your PC Wrapped". Run in PowerShell:
#
#   irm https://raw.githubusercontent.com/Vovy-AI/vovy-wrapped/main/wrapped.ps1 | iex
#
# Leave categories out (they are never read):
#   $env:VW_EXCLUDE="browser,night"; irm https://raw.githubusercontent.com/Vovy-AI/vovy-wrapped/main/wrapped.ps1 | iex
#
# Everything is computed on this PC. Nothing is uploaded. Source: https://github.com/Vovy-AI/vovy-wrapped
& {
$ErrorActionPreference = 'Stop'
$BASE = if ($env:VW_BASE) { $env:VW_BASE } else { 'https://raw.githubusercontent.com/Vovy-AI/vovy-wrapped/main' }
$OUT = if ($env:VW_OUT) { $env:VW_OUT } else { Join-Path $env:USERPROFILE 'vovy-wrapped' }
$EXCLUDE = "$env:VW_EXCLUDE"
$ASK = -not $EXCLUDE -and -not $env:VW_YES
$OPEN = -not $env:VW_NO_OPEN
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'

Write-Host ''
Write-Host '  vovy' -ForegroundColor Cyan -NoNewline; Write-Host ' · your pc wrapped'
Write-Host '  computed on this pc. nothing is uploaded.' -ForegroundColor DarkGray
Write-Host ''

# --- get the files: local checkout if run from the repo, otherwise from GitHub ---
$cards = Join-Path $OUT 'cards'
New-Item -ItemType Directory -Force -Path $cards | Out-Null
$here = if ($PSCommandPath) { Split-Path $PSCommandPath } else { $null }
$files = 'collect.ps1', 'picker.html', 'styles/common.js', 'styles/festive.js', 'styles/vovy.png', 'styles/minimal.html', 'styles/desktop-pc.html', 'styles/holo.html'
foreach ($f in $files) {
  $dest = if ($f -like 'styles/*') { Join-Path $cards ($f -replace '^styles/', '') } else { Join-Path $OUT $f }
  $local = if ($here) { Join-Path $here $f } else { $null }
  if ($local -and (Test-Path $local)) { Copy-Item $local $dest -Force }
  else { Invoke-WebRequest -UseBasicParsing "$BASE/$f" -OutFile $dest }
}
$collector = [scriptblock]::Create((Get-Content -Raw -Encoding UTF8 (Join-Path $OUT 'collect.ps1')))

# --- ask what to leave out ---
if ($ASK) {
  Write-Host '  what goes in your wrapped? ' -NoNewline; Write-Host 'everything is included unless you leave it out.' -ForegroundColor DarkGray
  Write-Host '  left-out categories are never read.' -ForegroundColor DarkGray
  Write-Host ''
  $keys = @(); $i = 0
  foreach ($line in (& $collector -List)) {
    $k, $desc = $line -split "`t", 2; $i++; $keys += $k
    Write-Host ("   {0}  " -f $i) -ForegroundColor Cyan -NoNewline; Write-Host ("{0,-8} " -f $k) -NoNewline; Write-Host $desc -ForegroundColor DarkGray
  }
  Write-Host ''
  $ans = Read-Host '  numbers to leave out (e.g. 2 3), or Enter to include everything'
  $picked = foreach ($n in ($ans -split '[,\s]+' | Where-Object { $_ -match '^\d+$' })) { if ([int]$n -ge 1 -and [int]$n -le $keys.Count) { $keys[[int]$n - 1] } }
  $EXCLUDE = (@($picked) | Select-Object -Unique) -join ','
  Write-Host ''
}

# --- collect ---
Write-Host '  > reading your pc...'
$data = Join-Path $OUT 'data.json'
& $collector -Exclude $EXCLUDE -Out $data
$js = 'window.W=' + [IO.File]::ReadAllText($data) + ";`n"
$utf8 = New-Object Text.UTF8Encoding $false
[IO.File]::WriteAllText((Join-Path $cards 'data.js'), $js, $utf8)
[IO.File]::WriteAllText((Join-Path $OUT 'data.js'), $js, $utf8)

# --- render the three cards with Edge (always on Windows) or Chrome ---
$browser = @(
  "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
  "$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
  "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"
) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
Remove-Item (Join-Path $OUT 'vovy-wrapped-*.png') -ErrorAction SilentlyContinue
if ($browser) {
  Write-Host '  > drawing your cards...'
  $jobs = @(); $profs = @()
  foreach ($s in 'minimal', 'desktop-pc', 'holo') {
    $name = $s -replace '-pc$', ''
    $prof = Join-Path ([IO.Path]::GetTempPath()) ('vovy-wrapped-' + [guid]::NewGuid().ToString('N')); $profs += $prof
    $url = ([Uri](Join-Path $cards "$s.html")).AbsoluteUri
    $png = Join-Path $OUT "vovy-wrapped-$name.png"
    $jobs += Start-Process -FilePath $browser -PassThru -WindowStyle Hidden -ArgumentList @(
      '--headless=new', '--disable-gpu', '--hide-scrollbars', '--no-first-run', "--user-data-dir=`"$prof`"",
      '--force-device-scale-factor=2', '--window-size=1080,1350', '--virtual-time-budget=6000', "--screenshot=`"$png`"", $url)
  }
  $jobs | Wait-Process -Timeout 90 -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 500
  $profs | ForEach-Object { Remove-Item -Recurse -Force $_ -ErrorAction SilentlyContinue }
} else {
  Write-Host '  no Edge or Chrome found, so the cards stay as live pages you can screenshot.' -ForegroundColor DarkGray
}
Copy-Item (Join-Path $OUT 'picker.html') (Join-Path $OUT 'index.html') -Force

# --- put the images in Downloads, ready to share ---
$dl = try { (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path } catch { $null }
if (-not $dl -or -not (Test-Path $dl)) { $dl = Join-Path $env:USERPROFILE 'Downloads' }
$pngs = @(Get-ChildItem (Join-Path $OUT 'vovy-wrapped-*.png') -ErrorAction SilentlyContinue)
$pngs | Copy-Item -Destination $dl -Force

Write-Host ''
Write-Host '  done. ' -NoNewline -ForegroundColor Green; Write-Host 'pick the one you like: ' -NoNewline; Write-Host (Join-Path $OUT 'index.html') -ForegroundColor Cyan
if ($pngs.Count) { Write-Host "  your $($pngs.Count) cards are also in $dl" -ForegroundColor DarkGray }
if ($EXCLUDE) { Write-Host "  left out: $EXCLUDE" -ForegroundColor DarkGray }
Write-Host "  the raw numbers are in $data" -ForegroundColor DarkGray
Write-Host ''
if ($OPEN) { Start-Process (Join-Path $OUT 'index.html') }
}
