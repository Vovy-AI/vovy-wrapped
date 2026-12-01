<#
Vovy "Your PC Wrapped": local collector for Windows.

Usage:  collect.ps1 [-Exclude apps,browser,files,system,coding,night] [-List] [-Out data.json]

Reads only local data, computes aggregate numbers, writes WrappedData JSON.
No file names, paths, URLs or titles are written to the output.
Works in Windows PowerShell 5.1 (built into Windows 10/11) and PowerShell 7. No admin needed.
#>
param([string]$Exclude = $env:VW_EXCLUDE, [switch]$List, [string]$Out = "")

$ErrorActionPreference = 'Stop'
$CATS = [ordered]@{
  apps    = 'app focus time + counts (Windows UserAssist): top apps, hours, window switches'
  browser = 'open tab count + page-visit counts (never URLs or titles)'
  files   = 'Downloads, Desktop + Screenshots counts (never file names)'
  system  = 'storage left, uptime, battery cycles, installed apps'
  coding  = 'Claude Code / Codex session counts, terminal hours'
  night   = 'anything about after-midnight activity'
}
if ($List) { foreach ($k in $CATS.Keys) { "$k`t$($CATS[$k])" }; return }
$ex = @(($Exclude -split '[,\s]+') | Where-Object { $_ })
$bad = @($ex | Where-Object { -not $CATS.Contains($_) })
if ($bad.Count) { throw "unknown category: $($bad -join ', ') (choose from $($CATS.Keys -join ', '))" }

$NOW = Get-Date
$notes = New-Object System.Collections.ArrayList
function Note($s) { [void]$notes.Add($s) }
function Has($k) { $ex -notcontains $k }

# ---------- native helpers: SQLite (winsqlite3.dll ships with Windows 10+), mozLz4, Claude Code transcripts ----------
if (-not ('VW' -as [type])) { Add-Type -Language CSharp -TypeDefinition @'
using System; using System.IO; using System.Text; using System.Collections.Generic;
using System.Runtime.InteropServices; using System.Text.RegularExpressions;
public static class VW {
  [DllImport("winsqlite3.dll")] static extern int sqlite3_open_v2(byte[] f, out IntPtr db, int flags, IntPtr vfs);
  [DllImport("winsqlite3.dll")] static extern int sqlite3_prepare_v2(IntPtr db, byte[] sql, int n, out IntPtr st, IntPtr tail);
  [DllImport("winsqlite3.dll")] static extern int sqlite3_step(IntPtr st);
  [DllImport("winsqlite3.dll")] static extern long sqlite3_column_int64(IntPtr st, int col);
  [DllImport("winsqlite3.dll")] static extern int sqlite3_finalize(IntPtr st);
  [DllImport("winsqlite3.dll")] static extern int sqlite3_close(IntPtr db);
  static byte[] U(string s) { return Encoding.UTF8.GetBytes(s + "\0"); }

  // Run a query that returns one row of integers. Opens a copy read-only.
  public static long[] Row(string path, string sql, int cols) {
    IntPtr db, st; var r = new long[cols];
    if (sqlite3_open_v2(U(path), out db, 1, IntPtr.Zero) != 0) throw new Exception("open failed");
    try {
      if (sqlite3_prepare_v2(db, U(sql), -1, out st, IntPtr.Zero) != 0) throw new Exception("bad query");
      if (sqlite3_step(st) == 100) for (int i = 0; i < cols; i++) r[i] = sqlite3_column_int64(st, i);
      sqlite3_finalize(st);
    } finally { sqlite3_close(db); }
    return r;
  }

  // Firefox session file: "mozLz40\0" + uint32 size + LZ4 block.
  public static string MozLz4(string path) {
    byte[] raw = File.ReadAllBytes(path);
    if (raw.Length < 12 || Encoding.ASCII.GetString(raw, 0, 7) != "mozLz40") return null;
    int size = BitConverter.ToInt32(raw, 8); var dst = new byte[size]; int i = 12, o = 0;
    while (i < raw.Length) {
      int tok = raw[i++], lit = tok >> 4;
      if (lit == 15) { int b; do { b = raw[i++]; lit += b; } while (b == 255); }
      Array.Copy(raw, i, dst, o, lit); i += lit; o += lit;
      if (i >= raw.Length) break;
      int off = raw[i] | (raw[i + 1] << 8); i += 2;
      int ml = tok & 15;
      if (ml == 15) { int b; do { b = raw[i++]; ml += b; } while (b == 255); }
      ml += 4; int s = o - off;
      for (int k = 0; k < ml; k++) dst[o++] = dst[s + k];
    }
    return Encoding.UTF8.GetString(dst, 0, o);
  }

  // Claude Code transcripts: sessions, prompts, active seconds (gaps < 10 min), prompts 0-4am, first timestamp.
  static Regex TS = new Regex("\"timestamp\":\"([^\"]+)\"");
  public static double[] Claude(string root) {
    double sess = 0, prompts = 0, active = 0, late = 0; DateTime first = DateTime.MaxValue;
    if (!Directory.Exists(root)) return new double[] { 0, 0, 0, 0, 0 };
    foreach (var dir in Directory.GetDirectories(root))
      foreach (var f in Directory.GetFiles(dir, "*.jsonl")) {
        var ts = new List<DateTime>(); int p = 0;
        try {
          foreach (var line in File.ReadLines(f)) {
            var m = TS.Match(line); if (!m.Success) continue;
            DateTime t; if (!DateTime.TryParse(m.Groups[1].Value, null, System.Globalization.DateTimeStyles.RoundtripKind, out t)) continue;
            t = t.ToLocalTime(); ts.Add(t);
            if (line.Contains("\"type\":\"user\"") && !line.Contains("\"isMeta\":true") && !line.Contains("\"isSidechain\":true")
                && !line.Contains("\"tool_result\"") && (line.Contains("\"content\":\"") || line.Contains("\"type\":\"text\""))) {
              p++; if (t.Hour < 4) late++;
            }
          }
        } catch { continue; }
        if (ts.Count == 0 || p == 0) continue;
        sess++; prompts += p; ts.Sort(); if (ts[0] < first) first = ts[0];
        for (int k = 1; k < ts.Count; k++) { double g = (ts[k] - ts[k - 1]).TotalSeconds; if (g < 600) active += g; }
      }
    return new double[] { sess, prompts, active, late, sess > 0 ? first.Ticks : 0 };
  }
}
'@ }

function Copy-Temp($path) {
  $d = Join-Path ([IO.Path]::GetTempPath()) ("vw-" + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $d | Out-Null
  foreach ($suf in '', '-wal', '-shm', '-journal') { if (Test-Path -LiteralPath ($path + $suf)) { Copy-Item -LiteralPath ($path + $suf) -Destination (Join-Path $d ("db" + $suf)) } }
  Join-Path $d 'db'
}

Add-Type -AssemblyName System.Drawing
function Get-IconB64($exe) {
  try {
    $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($exe); $bmp = $ico.ToBitmap()
    $ms = New-Object IO.MemoryStream; $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    'data:image/png;base64,' + [Convert]::ToBase64String($ms.ToArray())
  } catch { $null }
}

function Device-Name {
  try {
    $m = (Get-CimInstance Win32_ComputerSystem).Model
    if ($m -and $m.Length -lt 32 -and $m -notmatch 'O\.E\.M|System Product|Default|Virtual|To Be Filled') { return $m.Trim() }
  } catch {}
  'PC'
}

$w = [ordered]@{ year = $NOW.Year; source = 'pc'; os = 'windows'; device = (Device-Name) }
$DEV_RE = 'Code|Cursor|WindowsTerminal|Terminal|powershell|pwsh|cmd\.exe|devenv|Visual Studio|idea|pycharm|webstorm|rider|clion|goland|sublime|zed|wezterm|alacritty|warp'

# ---------- 1. apps: UserAssist focus time (per user, kept by Windows since the profile was created) ----------
$appHours = @{}
if (Has 'apps') {
  try {
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\UserAssist\{CEBFF5CD-ACE2-4F4F-9178-9926F41749EA}\Count'
    $props = (Get-Item $key).Property
    $folders = @{
      '{6D809377-6AF0-444B-8957-A3773F02200E}' = $env:ProgramFiles
      '{7C5A40EF-A0FB-4BFC-874A-C0F2E0B9FA8E}' = ${env:ProgramFiles(x86)}
      '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}' = "$env:WINDIR\System32"
      '{F38BF404-1D43-42F2-9305-67DE0B28FC23}' = $env:WINDIR
    }
    $skip = 'explorer|SearchHost|ShellExperienceHost|StartMenuExperienceHost|LockApp|ApplicationFrameHost|Microsoft\.Windows\.Shell|UEME_|Shell\.RunDialog|SystemSettings'
    $NICE = @{ 'EXCEL' = 'Excel'; 'WINWORD' = 'Word'; 'OUTLOOK' = 'Outlook'; 'OutlookForWindows' = 'Outlook'; 'POWERPNT' = 'PowerPoint'; 'MSTeams' = 'Teams'
              'WindowsTerminal' = 'Terminal'; 'Code' = 'VS Code'; 'Visual Studio Code' = 'VS Code'; 'msedge' = 'Edge'; 'chrome' = 'Chrome'; 'firefox' = 'Firefox' }
    $apps = @{}; $switches = 0; $totalMs = 0
    foreach ($p in $props) {
      $name = -join ($p.ToCharArray() | ForEach-Object {
        $c = [int]$_
        if ($c -ge 65 -and $c -le 90) { [char](65 + ($c - 65 + 13) % 26) } elseif ($c -ge 97 -and $c -le 122) { [char](97 + ($c - 97 + 13) % 26) } else { $_ } })
      $data = (Get-ItemProperty $key -Name $p).$p
      if ($data -isnot [byte[]] -or $data.Length -lt 16) { continue }
      $focus = [BitConverter]::ToInt32($data, 8); $ms = [BitConverter]::ToUInt32($data, 12)
      if ($ms -le 0 -or $name -match $skip) { continue }
      $switches += [Math]::Max(0, $focus); $totalMs += $ms
      foreach ($g in $folders.Keys) { if ($folders[$g]) { $name = $name.Replace($g, $folders[$g]) } }
      $exe = $null; $label = $null
      if ($name -match '\.exe$') {
        $exe = $name; $leaf = [IO.Path]::GetFileNameWithoutExtension($name)
        try { $label = (Get-Item -LiteralPath $exe).VersionInfo.FileDescription } catch {}
        if (-not $label) { $label = $leaf }
      } else {
        # App ids: Microsoft.Office.EXCEL.EXE.15, MSTeams_8wekyb3d8bbwe!MSTeams, Chrome, ...
        if ($name -match 'Office\.(\w+)\.EXE') { $label = $Matches[1] }
        else { $label = ($name -split '[_!]')[0] -replace '^Microsoft\.(Windows)?', '' }
      }
      $label = ($label -replace '^(Microsoft|Google) ', '' -replace '\s+(Application|\(x64\)|x64)$', '').Trim()
      if (-not $label) { continue }
      if ($NICE.ContainsKey($label)) { $label = $NICE[$label] }
      if (-not $apps.ContainsKey($label)) { $apps[$label] = @{ ms = 0; exe = $null } }
      $apps[$label].ms += $ms
      if ($exe -and (Test-Path -LiteralPath $exe)) { $apps[$label].exe = $exe }
    }
    if ($apps.Count) {
      foreach ($k in $apps.Keys) { $appHours[$k] = $apps[$k].ms / 3600000 }
      $created = (Get-Item $env:USERPROFILE).CreationTime
      $days = [Math]::Max(1, [int]($NOW - $created).TotalDays)
      $w.days = $days; $w.since = $created.ToString('MMM d', [Globalization.CultureInfo]::InvariantCulture)
      $w.topApps = @($apps.GetEnumerator() | Sort-Object { $_.Value.ms } -Descending | Select-Object -First 5 | ForEach-Object {
        [ordered]@{ name = $_.Key; bundleId = $_.Key; hours = [int][Math]::Round($_.Value.ms / 3600000); icon = $(if ($_.Value.exe) { Get-IconB64 $_.Value.exe } else { $null }) } })
      $w.appSwitches = $switches
      $w.screenHours = [int][Math]::Round($totalMs / 3600000)
      Note "app usage: ok, $($apps.Count) apps since $($w.since)"
    } else { Note 'app usage: Windows has no focus-time data for this account' }
  } catch { Note "app usage: unavailable ($($_.Exception.Message))" }
}

# ---------- 2. browser: Firefox tabs (session file) + visit counts (history, counts only) ----------
if (Has 'browser') {
  try {
    $ff = Get-ChildItem "$env:APPDATA\Mozilla\Firefox\Profiles\*\sessionstore-backups\recovery.jsonlz4" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($ff) {
      $txt = [VW]::MozLz4($ff.FullName)
      $nowMs = [DateTimeOffset]::Now.ToUnixTimeMilliseconds()
      try {
        $tabs = @((ConvertFrom-Json $txt).windows | ForEach-Object { $_.tabs })
        $ages = @($tabs | Where-Object { $_.lastAccessed } | ForEach-Object { ($nowMs - $_.lastAccessed) / 86400000 })
      } catch { # very large sessions: fall back to counting lastAccessed stamps
        $ages = @([regex]::Matches($txt, '"lastAccessed":(\d{13})') | ForEach-Object { ($nowMs - [long]$_.Groups[1].Value) / 86400000 })
        $tabs = $ages
      }
      $w.openTabs = $tabs.Count
      $w.staleTabs = @($ages | Where-Object { $_ -gt 7 }).Count
      $w.oldestTab = [ordered]@{ days = $(if ($ages.Count) { [int][Math]::Round(($ages | Measure-Object -Maximum).Maximum) } else { 0 }) }
      Note "firefox tabs: ok, $($tabs.Count) open"
    }
  } catch { Note "firefox tabs: unavailable ($($_.Exception.Message))" }
  $visits = 0; $late = 0
  $chromium = @('Google\Chrome', 'Microsoft\Edge', 'BraveSoftware\Brave-Browser', 'Vivaldi') | ForEach-Object { Get-ChildItem "$env:LOCALAPPDATA\$_\User Data\*\History" -ErrorAction SilentlyContinue }
  foreach ($h in $chromium) {
    try { $r = [VW]::Row((Copy-Temp $h.FullName), "select count(*), coalesce(sum(cast(strftime('%H', visit_time/1000000-11644473600, 'unixepoch', 'localtime') as int) < 4), 0) from visits", 2); $visits += $r[0]; $late += $r[1] } catch {}
  }
  foreach ($h in (Get-ChildItem "$env:APPDATA\Mozilla\Firefox\Profiles\*\places.sqlite" -ErrorAction SilentlyContinue)) {
    try { $r = [VW]::Row((Copy-Temp $h.FullName), "select count(*), coalesce(sum(cast(strftime('%H', visit_date/1000000, 'unixepoch', 'localtime') as int) < 4), 0) from moz_historyvisits", 2); $visits += $r[0]; $late += $r[1] } catch {}
  }
  if ($visits) { $w.pageVisits = $visits; $w.lateNightVisits = $late; Note "browser history: ok, $visits visits (counts only)" }
}

# ---------- 3. files: Downloads, Desktop, Screenshots ----------
function Shell-Folder($name, $fallback) {
  try { $p = (New-Object -ComObject Shell.Application).NameSpace("shell:$name").Self.Path; if ($p -and (Test-Path -LiteralPath $p)) { return $p } } catch {}
  $fallback
}
if (Has 'files') {
  try {
    $dl = Shell-Folder 'Downloads' "$env:USERPROFILE\Downloads"
    $items = @(Get-ChildItem -LiteralPath $dl -Force -ErrorAction Stop | Where-Object { $_.Name -notmatch '^\.|^desktop\.ini$' })
    $files = @($items | Where-Object { -not $_.PSIsContainer })
    $final = @($files | Where-Object { $_.Name -match 'final|v\d|copy|\(\d+\)|real' }).Count
    $total = ($files | Measure-Object Length -Sum).Sum
    # "Never opened" needs NTFS last-access times; only trust them if some file was clearly opened after it was created.
    $tracked = @($files | Where-Object { ($_.LastAccessTime - $_.CreationTime).TotalDays -gt 1 }).Count -gt 0
    $d = [ordered]@{ count = $items.Count; totalGB = [Math]::Round($total / 1e9, 1); finalVersions = $final }
    if ($tracked) {
      $un = @($files | Where-Object { ($_.LastAccessTime - $_.CreationTime).TotalMinutes -lt 1 })
      $d.unopened = $un.Count; $d.unopenedGB = [Math]::Round((($un | Measure-Object Length -Sum).Sum) / 1e9, 1)
    }
    $w.downloads = $d
    Note "downloads: ok, $($items.Count) items"
  } catch { Note 'downloads: unavailable' }
  try {
    $desk = Shell-Folder 'Desktop' "$env:USERPROFILE\Desktop"
    $names = @(Get-ChildItem -LiteralPath $desk -Force -ErrorAction Stop | Where-Object { $_.Name -notmatch '^\.|^desktop\.ini$' -and $_.Extension -ne '.lnk' })
    $shotRe = '^(Screenshot|Screen ?Shot|Screen Recording|Capture|Snip|CleanShot)'
    $shots = @($names | Where-Object { $_.Name -match $shotRe }).Count
    $pics = Shell-Folder 'My Pictures' "$env:USERPROFILE\Pictures"
    foreach ($sd in @("$pics\Screenshots", "$env:USERPROFILE\Videos\Captures")) {
      if (Test-Path -LiteralPath $sd) { $shots += @(Get-ChildItem -LiteralPath $sd -File -ErrorAction SilentlyContinue).Count }
    }
    $w.desktop = [ordered]@{ files = $names.Count; screenshots = $shots; chaosScore = [Math]::Min(9.9, [Math]::Round($names.Count / 12 + $shots / 25, 1)) }
    Note "desktop: ok, $($names.Count) items, $shots screenshots"
  } catch { Note 'desktop: unavailable' }
}

# ---------- 4. system ----------
if (Has 'system') {
  try {
    $c = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'"
    $w.storage = [ordered]@{ totalGB = [int][Math]::Round($c.Size / 1e9); freeGB = [Math]::Round($c.FreeSpace / 1e9, 1); usedPct = [int][Math]::Round(100 * ($c.Size - $c.FreeSpace) / $c.Size) }
  } catch {}
  try { $w.uptimeDays = [int][Math]::Floor(($NOW - (Get-CimInstance Win32_OperatingSystem).LastBootUpTime).TotalDays) } catch {}
  try { $bc = (Get-CimInstance -Namespace root\wmi -ClassName BatteryCycleCount -ErrorAction Stop | Select-Object -First 1).CycleCount; if ($bc -gt 0) { $w.batteryCycles = [int]$bc } } catch {}
  try {
    $un = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $inst = @(Get-ItemProperty $un -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and -not $_.SystemComponent -and -not $_.ParentKeyName } | Select-Object -ExpandProperty DisplayName -Unique)
    if ($inst.Count) { $w.apps = [ordered]@{ installed = $inst.Count } }
  } catch {}
  # top-level node_modules folders in the usual code folders (doesn't descend into node_modules or .git)
  try {
    $nm = 0; $seen = 0
    $q = New-Object System.Collections.Queue
    foreach ($r in 'source', 'repos', 'code', 'projects', 'dev', 'src', 'Documents', 'Desktop', 'github') { $p = Join-Path $env:USERPROFILE $r; if (Test-Path -LiteralPath $p) { $q.Enqueue(@($p, 0)) } }
    while ($q.Count -and $seen -lt 30000) {
      $cur = $q.Dequeue(); $seen++
      foreach ($d in [IO.Directory]::GetDirectories($cur[0])) {
        $leaf = [IO.Path]::GetFileName($d)
        if ($leaf -eq 'node_modules') { $nm++ } elseif ($leaf -notmatch '^\.' -and $cur[1] -lt 5) { $q.Enqueue(@($d, $cur[1] + 1)) }
      }
    }
    if ($nm) { $w.nodeModules = $nm }
  } catch {}
  Note "system: ok ($((@('storage', 'uptimeDays', 'batteryCycles', 'apps', 'nodeModules') | Where-Object { $w.Contains($_) }) -join ', '))"
}

# ---------- 5. coding ----------
if (Has 'coding') {
  $dev = @{}; foreach ($k in $appHours.Keys) { if ($k -match $DEV_RE) { $dev[$k] = $appHours[$k] } }
  if ($dev.Count) {
    $w.devHours = [int][Math]::Round(($dev.Values | Measure-Object -Sum).Sum)
    $top = ($dev.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1).Key
    $ta = @($w.topApps | Where-Object { $_.name -eq $top }) | Select-Object -First 1
    $w.devApp = [ordered]@{ name = $top; icon = $(if ($ta) { $ta.icon } else { $null }) }
  }
  try {
    $r = [VW]::Claude("$env:USERPROFILE\.claude\projects")
    if ($r[0] -gt 0) {
      $w.claudeCode = [ordered]@{ sessions = [int]$r[0]; prompts = [int]$r[1]; activeHours = [int][Math]::Round($r[2] / 3600); latePrompts = [int]$r[3]
        since = ([DateTime][long]$r[4]).ToString('MMM d', [Globalization.CultureInfo]::InvariantCulture) }
    }
  } catch {}
  try { $cx = @(Get-ChildItem "$env:USERPROFILE\.codex\sessions" -Recurse -Filter *.jsonl -ErrorAction Stop).Count; if ($cx) { $w.codexSessions = $cx } } catch {}
  Note "coding: ok ($((@('devHours', 'claudeCode', 'codexSessions') | Where-Object { $w.Contains($_) }) -join ', '))"
}

if (-not (Has 'night')) {
  foreach ($k in 'lateNightApp', 'lateNightVisits', 'peakHour') { if ($w.Contains($k)) { $w.Remove($k) } }
  if ($w.Contains('claudeCode')) { $w.claudeCode.Remove('latePrompts') }
}
$w.excluded = @($ex | Sort-Object)

# ---------- personality + fixes: same rules as collect.py ----------
function G($o, $k, $d = 0) { if ($o -and $o.Contains($k) -and $null -ne $o[$k]) { $o[$k] } else { $d } }
$cc = G $w 'claudeCode' $null; $prompts = G $cc 'prompts'; $sessions = G $cc 'sessions'
$days = G $w 'days' 30; $sw = G $w 'appSwitches'; $devH = G $w 'devHours'
$shots = G (G $w 'desktop' $null) 'screenshots'; $ungb = G (G $w 'downloads' $null) 'unopenedGB'
$rules = @(
  @(($prompts -ge 500), 'The Builder', ('{0:N0} prompts across {1:N0} coding sessions' -f $prompts, $sessions)),
  @(((G $w 'openTabs') -ge 80), 'Tab Collector', ("$(G $w 'openTabs') tabs open, oldest untouched $(G (G $w 'oldestTab' $null) 'days') days")),
  @(($sw / $days -ge 150), 'The Multitasker', ("$([Math]::Round($sw / $days)) window switches a day")),
  @(($devH -ge 20), 'Terminal Regular', "$devH hrs in the terminal"),
  @(($shots -ge 40), 'Screenshot Archivist', "$shots screenshots saved"),
  @(($ungb -ge 5), 'Download Collector', "$ungb GB downloaded, never opened")
)
$w.personality = [ordered]@{ label = 'The Steady One'; reason = 'balanced, focused, slightly suspicious' }
foreach ($r in $rules) { if ($r[0]) { $w.personality = [ordered]@{ label = $r[1]; reason = $r[2] }; break } }
if ($w.personality.label -in 'The Builder', 'Terminal Regular' -and $w.Contains('devApp') -and $w.devApp.icon) { $w.personality.icon = $w.devApp.icon }

$names = @(G $w 'topApps' @() | ForEach-Object { $_.name })
$f = New-Object System.Collections.ArrayList
if ($sessions -or $devH -ge 20) { [void]$f.Add("run builds and tests while you're away") }
$comm = $names | Where-Object { $_ -match '^(Slack|Outlook|Teams|Mail|Discord|Thunderbird)$' } | Select-Object -First 1
if ($comm) { [void]$f.Add("catch you up on $comm every morning") }
$sheet = $names | Where-Object { $_ -match '^Excel$' } | Select-Object -First 1
if ($sheet) { [void]$f.Add("do the copy-paste work in $sheet") }
if ((G $w 'staleTabs') -ge 10) { [void]$f.Add("turn $($w.staleTabs) old tabs into notes") }
$st = G $w 'storage' $null
if ((G $st 'usedPct') -ge 85) { [void]$f.Add("free up space ($($st.freeGB) GB left)") }
elseif ($shots -ge 20) { [void]$f.Add("file $shots screenshots") }
elseif ((G (G $w 'downloads' $null) 'unopened') -ge 20) { [void]$f.Add('sort your downloads') }
if ($f.Count -lt 3 -and $sw) { [void]$f.Add('do the window-juggling for you') }
$w.fixes = @($f | Select-Object -First 3)

$json = $w | ConvertTo-Json -Depth 8 -Compress
if ($Out) { [IO.File]::WriteAllText($Out, $json, (New-Object Text.UTF8Encoding $false)) } else { $json }
foreach ($n in $notes) { [Console]::Error.WriteLine("  - $n") }
if ($ex.Count) { [Console]::Error.WriteLine("  - left out: $($ex -join ', ')") }
