#!/usr/bin/env python3
"""Vovy "Your Mac Wrapped" — local collector.

Usage: python3 collect.py [--exclude apps,browser,files,system,coding,night] [--list] > data.json

Reads only local data, computes aggregate numbers, writes WrappedData JSON.
No file names, paths, URLs or titles are written to the output.
stdlib only, so it runs on any Mac with /usr/bin/python3.
"""
import base64, datetime as dt, glob, json, os, re, shutil, sqlite3, struct, subprocess, sys, tempfile
from collections import Counter, defaultdict

HOME = os.path.expanduser("~")
LIB = f"{HOME}/Library/Application Support"
MAC_EPOCH = 978307200  # 2001-01-01
NOW = dt.datetime.now()
APP_HOURS = {}
USED_BUNDLES = None  # bundle ids seen in Screen Time, filled by app_usage()
notes = []  # what we could / couldn't read, shown in terminal


def ro_copy(path):
    """Copy a (possibly locked) SQLite db + wal to temp so we never touch the live file."""
    d = tempfile.mkdtemp(prefix="vw-")
    for suf in ("", "-wal", "-shm"):
        if os.path.exists(path + suf):
            shutil.copy2(path + suf, os.path.join(d, "db" + suf))
    return os.path.join(d, "db")


def q(path, sql):
    con = sqlite3.connect(ro_copy(path))
    try:
        return con.execute(sql).fetchall()
    finally:
        con.close()


# ---------- app name + icon ----------
_app_cache = {}


def app_info(bundle_id):
    if bundle_id in _app_cache:
        return _app_cache[bundle_id]
    name, icon = bundle_id.split(".")[-1].title(), None
    try:
        paths = subprocess.run(["mdfind", f"kMDItemCFBundleIdentifier == '{bundle_id}'"],
                               capture_output=True, text=True, timeout=5).stdout.split("\n")
        app = next((p for p in paths if p.endswith(".app")), None)
        if app:
            name = os.path.basename(app)[:-4]
            icns = None
            try:
                import plistlib
                with open(f"{app}/Contents/Info.plist", "rb") as f:
                    pl = plistlib.load(f)
                ic = pl.get("CFBundleIconFile") or pl.get("CFBundleIconName")
                if ic:
                    ic = ic if ic.endswith(".icns") else ic + ".icns"
                    cand = f"{app}/Contents/Resources/{ic}"
                    icns = cand if os.path.exists(cand) else None
            except Exception:
                pass
            if not icns:  # Assets.car-only apps: let sips/qlmanage-free fallback use any icns
                c = glob.glob(f"{app}/Contents/Resources/*.icns")
                icns = c[0] if c else None
            if icns:
                out = tempfile.mktemp(suffix=".png")
                subprocess.run(["sips", "-s", "format", "png", "-Z", "160", icns, "--out", out],
                               capture_output=True, timeout=10)
                if os.path.exists(out):
                    icon = "data:image/png;base64," + base64.b64encode(open(out, "rb").read()).decode()
    except Exception:
        pass
    _app_cache[bundle_id] = (name, icon)
    return name, icon


# ---------- 1. app usage (Screen Time / knowledgeC) ----------
def app_usage():
    db = f"{LIB}/Knowledge/knowledgeC.db"
    try:
        rows = q(db, """select ZVALUESTRING, ZSTARTDATE, ZENDDATE from ZOBJECT
                        where ZSTREAMNAME='/app/usage' and ZVALUESTRING is not null""")
    except Exception as e:
        notes.append(f"app usage: blocked ({e.__class__.__name__}) — give Terminal Full Disk Access for this")
        return None
    if not rows:
        notes.append("app usage: Screen Time has no data")
        return None
    global USED_BUNDLES
    hours, late, byhour, byday = defaultdict(float), Counter(), Counter(), Counter()
    first = min(r[1] for r in rows)
    for b, s, e in rows:
        dur = max(0, (e or s) - s) / 3600
        hours[b] += dur
        t = dt.datetime.fromtimestamp(s + MAC_EPOCH)
        h = t.hour
        byhour[h] += dur
        byday[t.strftime("%A")] += dur
        if 0 <= h < 4:
            late[b] += 1
    USED_BUNDLES = set(hours)
    global APP_HOURS
    APP_HOURS = dict(hours)
    skip = {"com.apple.loginwindow", "com.apple.ScreenSaver.Engine"}
    top = [(b, h) for b, h in sorted(hours.items(), key=lambda x: -x[1]) if b not in skip][:5]
    days = max(1, round((NOW.timestamp() - (first + MAC_EPOCH)) / 86400))
    out = {
        "days": days,
        "since": dt.datetime.fromtimestamp(first + MAC_EPOCH).strftime("%b %-d"),
        "topApps": [],
        "appSwitches": len(rows),
        "screenHours": round(sum(hours.values())),
        "peakHour": byhour.most_common(1)[0][0],
        "busiestDay": byday.most_common(1)[0][0],
    }
    wk = sum(v for d, v in byday.items() if d in ("Saturday", "Sunday"))
    out["weekendShare"] = round(100 * wk / max(1, sum(byday.values())))
    for b, h in top:
        n, ic = app_info(b)
        out["topApps"].append({"name": n, "bundleId": b, "hours": round(h), "icon": ic})
    if late:
        b, c = late.most_common(1)[0]
        n, ic = app_info(b)
        out["lateNightApp"] = {"name": n, "count": c, "icon": ic}
    # hidden time sink: utility apps nobody brags about
    sinks = ["com.apple.finder", "com.apple.systempreferences", "com.apple.Preview", "com.apple.mail",
             "com.apple.iCal", "us.zoom.xos", "com.microsoft.teams2", "com.apple.ActivityMonitor"]
    best = max(sinks, key=lambda b: hours.get(b, 0))
    if hours.get(best, 0) >= 1:
        n, ic = app_info(best)
        out["hiddenTimeSink"] = {"app": n, "hours": round(hours[best]), "icon": ic}
    notes.append(f"app usage: ok, {len(rows)} sessions over {days} days")
    return out


# ---------- 2. tabs (Firefox session file, mozlz4) ----------
def lz4_block(src, size):
    dst, i = bytearray(), 0
    while i < len(src):
        tok = src[i]; i += 1
        lit = tok >> 4
        if lit == 15:
            while True:
                b = src[i]; i += 1; lit += b
                if b != 255: break
        dst += src[i:i + lit]; i += lit
        if i >= len(src): break
        off = src[i] | (src[i + 1] << 8); i += 2
        ml = tok & 15
        if ml == 15:
            while True:
                b = src[i]; i += 1; ml += b
                if b != 255: break
        ml += 4
        start = len(dst) - off
        for k in range(ml):
            dst.append(dst[start + k])
    return bytes(dst)


def firefox_tabs():
    files = glob.glob(f"{LIB}/Firefox/Profiles/*/sessionstore-backups/recovery.jsonlz4")
    if not files:
        return None
    f = max(files, key=os.path.getmtime)
    raw = open(f, "rb").read()
    if raw[:8] != b"mozLz40\0":
        return None
    data = json.loads(lz4_block(raw[12:], struct.unpack("<I", raw[8:12])[0]))
    tabs = [t for w in data.get("windows", []) for t in w.get("tabs", [])]
    ages = [(NOW.timestamp() * 1000 - t["lastAccessed"]) / 86400000 for t in tabs if t.get("lastAccessed")]
    stale = sum(1 for a in ages if a > 7)
    notes.append(f"firefox tabs: ok, {len(tabs)} open")
    return {"openTabs": len(tabs), "staleTabs": stale, "oldestTab": {"days": round(max(ages)) if ages else 0}}


def chrome_tabs():
    """Live tabs via AppleScript, only if Chrome is already running (asks Automation permission once)."""
    try:
        running = subprocess.run(["pgrep", "-x", "Google Chrome"], capture_output=True).returncode == 0
        if not running or os.environ.get("VW_NO_APPLESCRIPT"):
            return 0
        r = subprocess.run(["osascript", "-e",
                            'tell application "Google Chrome" to count (tabs of every window)'],
                           capture_output=True, text=True, timeout=8)
        return sum(int(x) for x in re.findall(r"\d+", r.stdout))
    except Exception:
        return 0


def browsing():
    out = {}
    ff = firefox_tabs()
    if ff:
        out.update(ff)
    ct = chrome_tabs()
    if ct:
        out["openTabs"] = out.get("openTabs", 0) + ct
        notes.append(f"chrome tabs: ok, {ct} open")
    # late-night site visits from history (counts only)
    visits, late = 0, 0
    for p in glob.glob(f"{LIB}/Firefox/Profiles/*/places.sqlite"):
        try:
            for (t,) in q(p, "select visit_date from moz_historyvisits"):
                visits += 1
                if dt.datetime.fromtimestamp(t / 1e6).hour < 4: late += 1
        except Exception:
            pass
    for p in glob.glob(f"{LIB}/Google/Chrome/*/History") + glob.glob(f"{LIB}/Arc/User Data/*/History"):
        try:
            for (t,) in q(p, "select visit_time from visits"):
                visits += 1
                if dt.datetime.fromtimestamp(t / 1e6 - 11644473600).hour < 4: late += 1
        except Exception:
            pass
    if visits:
        out["pageVisits"] = visits
        out["lateNightVisits"] = late
        notes.append(f"browser history: ok, {visits} visits (counts only)")
    return out


# ---------- 3. downloads + desktop ----------
def mdls_last_used(paths):
    if not paths:
        return []
    r = subprocess.run(["mdls", "-name", "kMDItemLastUsedDate", "-raw", *paths],
                       capture_output=True, text=True, timeout=60)
    return r.stdout.split("\0")


def downloads():
    d = f"{HOME}/Downloads"
    try:
        items = [os.path.join(d, n) for n in os.listdir(d) if not n.startswith(".")]
    except Exception:
        notes.append("downloads: blocked — needs Files & Folders permission")
        return None
    files = [p for p in items if os.path.isfile(p)]
    final = sum(1 for p in files if re.search(r"final|v\d|copy|\(\d+\)|real", os.path.basename(p), re.I))
    unopened_bytes, unopened = 0, 0
    for p, lu in zip(files, mdls_last_used(files)):
        if lu.strip() in ("(null)", ""):
            unopened += 1
            unopened_bytes += os.path.getsize(p)
    total = sum(os.path.getsize(p) for p in files)
    notes.append(f"downloads: ok, {len(items)} items")
    return {"count": len(items), "totalGB": round(total / 1e9, 1), "unopened": unopened,
            "unopenedGB": round(unopened_bytes / 1e9, 1), "finalVersions": final}


def desktop():
    d = f"{HOME}/Desktop"
    try:
        names = [n for n in os.listdir(d) if not n.startswith(".")]
    except Exception:
        notes.append("desktop: blocked — needs Files & Folders permission")
        return None
    shot_re = re.compile(r"^(Screen ?Shot|Screenshot|Screen Recording|CleanShot)", re.I)
    shots = sum(1 for n in names if shot_re.match(n))
    loc = subprocess.run(["defaults", "read", "com.apple.screencapture", "location"],
                         capture_output=True, text=True).stdout.strip()
    if loc and os.path.isdir(os.path.expanduser(loc)) and os.path.realpath(os.path.expanduser(loc)) != os.path.realpath(d):
        shots += sum(1 for n in os.listdir(os.path.expanduser(loc)) if shot_re.match(n))
    chaos = min(9.9, round(len(names) / 12 + shots / 25, 1))
    notes.append(f"desktop: ok, {len(names)} items")
    return {"files": len(names), "screenshots": shots, "chaosScore": chaos}


# ---------- 4. system: storage, uptime, battery, trash, dusty apps, node_modules ----------
def sh(*cmd, timeout=15):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout).stdout
    except Exception:
        return ""


def system(w_days=None):
    out = {}
    # storage: APFS container numbers match what "About This Mac" shows better than df
    info = sh("diskutil", "info", "/")
    tot = re.search(r"Container Total Space:.*?\((\d+) Bytes", info)
    free = re.search(r"Container Free Space:.*?\((\d+) Bytes", info)
    if tot and free:
        t, f = int(tot.group(1)), int(free.group(1))
        out["storage"] = {"totalGB": round(t / 1e9), "freeGB": round(f / 1e9, 1), "usedPct": round(100 * (t - f) / t)}
    # days since restart
    m = re.search(r"sec = (\d+)", sh("sysctl", "-n", "kern.boottime"))
    if m:
        out["uptimeDays"] = int((NOW.timestamp() - int(m.group(1))) / 86400)
    # battery (laptops only)
    io = sh("ioreg", "-r", "-c", "AppleSmartBattery")
    m = re.search(r'^\s*"CycleCount" = (\d+)', io, re.M)
    if m:
        out["batteryCycles"] = int(m.group(1))
    # trash (needs FDA; silently skipped without it)
    m = re.match(r"(\d+)", sh("du", "-sk", f"{HOME}/.Trash"))
    if m:
        out["trashGB"] = round(int(m.group(1)) / 1e6, 1)
    # apps not opened during the Screen Time window (Spotlight alone is unreliable: null for many used apps)
    if USED_BUNDLES is not None and w_days:
        import plistlib
        cutoff = NOW - dt.timedelta(days=w_days)
        apps = [f"/Applications/{a}" for a in os.listdir("/Applications") if a.endswith(".app")]
        dusty = 0
        for app, lu in zip(apps, mdls_last_used(apps)):
            try:
                bid = plistlib.load(open(f"{app}/Contents/Info.plist", "rb")).get("CFBundleIdentifier")
            except Exception:
                continue
            if bid in USED_BUNDLES:
                continue
            lu = lu.strip()
            try:
                recent = lu != "(null)" and dt.datetime.strptime(lu[:19], "%Y-%m-%d %H:%M:%S") >= cutoff
            except ValueError:
                recent = True
            if not recent:
                dusty += 1
        out["apps"] = {"installed": len(apps), "dusty": dusty, "days": w_days}
    # top-level node_modules folders (Spotlight, ~1s)
    nm = [p for p in sh("mdfind", "-onlyin", HOME, "kMDItemFSName == 'node_modules'").split("\n")
          if p and p.count("node_modules") == 1]
    if nm:
        out["nodeModules"] = len(nm)
    notes.append("system: ok (" + ", ".join(out) + ")")
    return out


# ---------- 5. coding: terminal/editor hours + AI coding agent sessions ----------
DEV_RE = re.compile(r"Terminal|iterm|VSCode|vscodium|todesktop|cursor|zed|ghostty|warp|Xcode|jetbrains|sublime|nova", re.I)


def _ts(t):
    return dt.datetime.fromisoformat(t.replace("Z", "+00:00")).astimezone()


def coding(app_hours):
    out = {}
    dev = {b: h for b, h in (app_hours or {}).items() if DEV_RE.search(b)}
    if dev:
        out["devHours"] = round(sum(dev.values()))
        topdev = max(dev, key=dev.get)
        out["devApp"] = {"name": app_info(topdev)[0], "icon": app_info(topdev)[1]}
    # Claude Code transcripts: count sessions/prompts, active time = gaps < 10 min
    files = glob.glob(f"{HOME}/.claude/projects/*/*.jsonl")
    sess = prompts = late = 0
    active = 0.0
    first = None
    for f in files:
        ts, p = [], 0
        try:
            for line in open(f, errors="ignore"):
                if '"timestamp"' not in line:
                    continue
                try:
                    o = json.loads(line)
                except ValueError:
                    continue
                t = o.get("timestamp")
                if not t:
                    continue
                t = _ts(t)
                ts.append(t)
                if o.get("type") == "user" and not o.get("isMeta") and not o.get("isSidechain"):
                    c = o.get("message", {}).get("content")
                    if isinstance(c, str) or (isinstance(c, list) and any(
                            isinstance(x, dict) and x.get("type") == "text" for x in c)):
                        p += 1
                        if t.hour < 4:
                            late += 1
        except Exception:
            continue
        if not ts or not p:
            continue
        sess += 1
        prompts += p
        ts.sort()
        first = min(first, ts[0]) if first else ts[0]
        active += sum(min((b - a).total_seconds(), 600) for a, b in zip(ts, ts[1:]) if (b - a).total_seconds() < 600)
    if sess:
        out["claudeCode"] = {"sessions": sess, "prompts": prompts, "activeHours": round(active / 3600),
                             "latePrompts": late, "since": first.strftime("%b %-d")}
    cx = glob.glob(f"{HOME}/.codex/sessions/**/*.jsonl", recursive=True)
    if cx:
        out["codexSessions"] = len(cx)
    notes.append("coding: ok (" + ", ".join(out) + ")")
    return out


# ---------- personality + fixes (rules, numbers only) ----------
def personality(w):
    apps = {a["bundleId"]: a["hours"] for a in w.get("topApps", [])}
    days = w.get("days", 30)
    dev = sum(h for b, h in apps.items() if DEV_RE.search(b))
    cc = w.get("claudeCode", {})
    win = w.get("os") == "windows"
    rules = [
        (cc.get("prompts", 0) >= 500, "The Builder",
         f"{cc.get('prompts', 0):,} prompts across {cc.get('sessions', 0):,} coding sessions"),
        (w.get("openTabs", 0) >= 80, "Tab Collector",
         f"{w.get('openTabs')} tabs open, oldest untouched {w.get('oldestTab', {}).get('days', 0)} days"),
        (w.get("lateNightApp", {}).get("count", 0) >= 50, "Night Owl",
         f"{w.get('lateNightApp', {}).get('count')} {w.get('lateNightApp', {}).get('name', '').lower()} sessions after midnight"),
        (w.get("appSwitches", 0) / days >= 150, "The Multitasker",
         f"{round(w.get('appSwitches', 0) / days)} {'window' if win else 'app'} switches a day"),
        (dev >= 20, "Terminal Regular", f"{dev} hrs in the terminal"),
        (w.get("desktop", {}).get("screenshots", 0) >= 40, "Screenshot Archivist",
         f"{w.get('desktop', {}).get('screenshots')} screenshots on your desktop"),
        (w.get("downloads", {}).get("unopenedGB", 0) >= 5, "Download Collector",
         f"{w.get('downloads', {}).get('unopenedGB')} GB downloaded, never opened"),
    ]
    for ok, label, reason in rules:
        if ok:
            return {"label": label, "reason": reason}
    return {"label": "The Steady One", "reason": "balanced, focused, slightly suspicious"}


# Each fix is something Vovy can actually do on the computer for you (computer use),
# picked from the user's own numbers. Productivity + coding first, one cleanup at most.
COMMS = {"com.tinyspeck.slackmacgap": "Slack", "com.apple.mail": "Mail", "com.microsoft.Outlook": "Outlook",
         "com.microsoft.teams2": "Teams", "com.hnc.Discord": "Discord"}
SHEETS = {"com.microsoft.Excel": "Excel", "com.apple.iWork.Numbers": "Numbers"}


def fixes(w):
    f = []
    top = {a.get("bundleId"): a for a in w.get("topApps", [])}
    cc = w.get("claudeCode", {})
    if cc.get("sessions") or w.get("devHours", 0) >= 20:
        f.append("run builds and tests while you're away")
    comm = next((COMMS[b] for b in top if b in COMMS), None)
    if comm: f.append(f"catch you up on {comm} every morning")
    sheet = next((SHEETS[b] for b in top if b in SHEETS), None)
    if sheet: f.append(f"do the copy-paste work in {sheet}")
    if w.get("staleTabs", 0) >= 10: f.append(f"turn {w['staleTabs']} old tabs into notes")
    st = w.get("storage", {})
    if st.get("usedPct", 0) >= 85: f.append(f"free up space ({st['freeGB']:g} GB left)")
    elif w.get("desktop", {}).get("screenshots", 0) >= 20: f.append(f"file {w['desktop']['screenshots']} screenshots")
    elif w.get("downloads", {}).get("unopened", 0) >= 20: f.append("sort your downloads")
    if len(f) < 3 and w.get("appSwitches"): f.append("do the app-hopping for you")
    return f[:3]


# What the person can leave out. Excluded categories are never read, not just hidden.
CATEGORIES = {
    "apps": "Screen Time: top apps, hours, app switches",
    "browser": "open tab count + page-visit counts (never URLs or titles)",
    "files": "Downloads + Desktop counts (never file names)",
    "system": "storage left, uptime, battery cycles, unused apps",
    "coding": "Claude Code / Codex session counts, terminal hours",
    "night": "anything about after-midnight activity",
}


def parse_args(argv):
    ex = set(x for x in re.split(r"[,\s]+", os.environ.get("VW_EXCLUDE", "")) if x)
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("--list", "-l"):
            for k, v in CATEGORIES.items():
                print(f"{k}\t{v}")
            sys.exit(0)
        if a.startswith("--exclude="):
            ex |= set(x for x in a.split("=", 1)[1].split(",") if x)
        elif a == "--exclude" and i + 1 < len(argv):
            i += 1
            ex |= set(x for x in argv[i].split(",") if x)
        i += 1
    bad = ex - set(CATEGORIES)
    if bad:
        sys.exit(f"unknown category: {', '.join(sorted(bad))} (choose from {', '.join(CATEGORIES)})")
    return ex


def device_name():
    m = re.search(r"Model Name: (.+)", sh("system_profiler", "SPHardwareDataType"))
    return m.group(1).strip() if m else "Mac"


def main():
    ex = parse_args(sys.argv[1:])
    w = {"year": NOW.year, "source": "mac", "os": "mac", "device": device_name()}
    if "apps" not in ex:
        u = app_usage()
        if u: w.update(u)
    if "browser" not in ex:
        w.update(browsing())
    if "files" not in ex:
        dl = downloads()
        if dl: w["downloads"] = dl
        dk = desktop()
        if dk: w["desktop"] = dk
    if "system" not in ex:
        w.update(system(w.get("days")))
    if "coding" not in ex:
        w.update(coding(APP_HOURS))
    if "night" in ex:
        for k in ("lateNightApp", "lateNightVisits", "peakHour"):
            w.pop(k, None)
        w.get("claudeCode", {}).pop("latePrompts", None)
    w["excluded"] = sorted(ex)
    w["personality"] = personality(w)
    w["fixes"] = fixes(w)
    if w["personality"]["label"] in ("The Builder", "Terminal Regular") and w.get("devApp"):
        w["personality"]["icon"] = w["devApp"]["icon"]
    if w["personality"]["label"] == "Tab Collector":
        b = "org.mozilla.firefox" if os.path.exists("/Applications/Firefox.app") else "com.google.Chrome"
        w["personality"]["icon"] = app_info(b)[1]
    json.dump(w, sys.stdout)
    for n in notes:
        print("  · " + n, file=sys.stderr)
    if ex:
        print("  · left out: " + ", ".join(sorted(ex)), file=sys.stderr)


if __name__ == "__main__":
    main()
