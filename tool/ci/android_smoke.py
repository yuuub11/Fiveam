"""Deep Work lock, alarms and widgets on an Android emulator.

Usage: python tool/ci/android_smoke.py <debug.apk> <output folder>
The APK is built from tool/android_smoke.dart. Needs a rootable image.
"""
import atexit
import datetime
import pathlib
import re
import subprocess
import sys
import time

APP = "app.fiveam"
HOST = f"{APP}/.SmokeWidgetHostActivity"
MAIN = f"{APP}/.MainActivity"
apk, out = sys.argv[1], pathlib.Path(sys.argv[2])
out.mkdir(parents=True, exist_ok=True)
results = []


def adb(*args, timeout=90):
    r = subprocess.run(["adb", *args], capture_output=True, timeout=timeout)
    return (r.stdout + r.stderr).decode("utf-8", "replace")


def sh(cmd, timeout=90):
    return adb("shell", cmd, timeout=timeout)


def shot(name):
    data = subprocess.run(["adb", "exec-out", "screencap", "-p"],
                          capture_output=True, timeout=60).stdout
    (out / f"{name}.png").write_bytes(data)


def ui():
    """Texts and descriptions on the screen, with the raw dump."""
    sh("rm -f /sdcard/ui.xml; uiautomator dump /sdcard/ui.xml")
    return sh("cat /sdcard/ui.xml")


def wait(what, seconds, step=2):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        value = what()
        if value:
            return value
        time.sleep(step)
    return None


def check(name, ok, note=""):
    results.append((name, bool(ok), note))
    print(("PASS " if ok else "FAIL ") + name + (f" ({note})" if note else ""), flush=True)
    if not ok:
        slug = re.sub(r"\W+", "_", name)
        shot(f"fail_{slug}")
        (out / f"fail_{slug}.xml").write_text(ui(), encoding="utf-8")


def set_clock(epoch):
    sh(f"date @{int(epoch)}")


def clock():
    return int(sh("date +%s").strip())


def root():
    adb("root")
    time.sleep(3)
    adb("wait-for-device")


def booted():
    adb("wait-for-device", timeout=300)
    assert wait(lambda: sh("getprop sys.boot_completed").strip() == "1", 300), "no boot"
    time.sleep(10)
    root()
    # "System UI isn't responding" on a slow runner covers the screen. An ANR
    # of the app itself is still found in the log.
    sh("settings put global hide_error_dialogs 1; am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS")
    sh("input keyevent KEYCODE_WAKEUP; wm dismiss-keyguard; settings put system screen_off_timeout 1800000")


def overlay():
    return "APPLICATION_OVERLAY" in "".join(
        block for block in sh("dumpsys window windows").split("Window #")
        if APP in block and "APPLICATION_OVERLAY" in block)


def notified(title):
    return title in sh("dumpsys notification --noredact")


def alarms(name):
    """The planned alarms, to read after a failed run."""
    text = "\n".join(line for line in sh("dumpsys alarm").splitlines() if APP in line or "fluttercommunity" in line)
    text += "\n" + sh(f"cat /data/data/{APP}/shared_prefs/*alarm_manager*.xml")
    text += "\n" + sh(f"am get-standby-bucket {APP}")
    (out / f"alarms_{name}.txt").write_text(text, encoding="utf-8")
    return text


def widgets(text, seconds=40):
    sh(f"am start -W -n {HOST}")
    return wait(lambda: text in ui(), seconds)


def summary():
    """Also after a crash of this script: what was checked so far."""
    lines = ["| Check | Result | Note |", "|---|---|---|"]
    lines += [f"| {n} | {'pass' if ok else '**FAIL**'} | {note} |" for n, ok, note in results]
    (out / "summary.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


atexit.register(summary)

booted()
sh("settings put global auto_time 0; settings put global auto_time_zone 0")
sh("cmd alarm set-timezone Europe/Kyiv")
today = datetime.date.today()
start = datetime.datetime(today.year, today.month, today.day, 6,
                          tzinfo=datetime.timezone.utc).timestamp()
set_clock(start)
check("test clock is set", abs(clock() - start) < 60, sh("date").strip())

print(adb("install", "-r", "-g", apk, timeout=300).strip())
sh(f"appops set {APP} SYSTEM_ALERT_WINDOW allow")
sh(f"appops set {APP} GET_USAGE_STATS allow")
print(sh(f"appwidget grantbind --package {APP} --user 0").strip())
adb("logcat", "-c")

# 1. Widgets placed before the first start of the app.
check("widget titles follow the phone language",
      widgets("Day plan") and "Schedule" in ui() and "Open Fiveam to refresh" in ui())
shot("1_widgets_before_start")

# 2. The app starts and locks the phone.
sh(f"am start -W -n {MAIN}")
ready = wait(lambda: re.search(r"SMOKE (ready lock=\w+|failed.*)", adb("logcat", "-d", "-s", "flutter")), 120)
check("app starts", ready and "lock=true" in ready[0], ready[0] if ready else "no answer")
lock_from = time.monotonic()
time.sleep(5)
shot("2_app")
sh("input keyevent KEYCODE_HOME")
check("Deep Work covers the home screen", wait(overlay, 15, 1))


def minutes():
    for node in re.findall(r"<node [^>]*>", ui()):
        m = re.search(r' text="(\d+)[^"]*"', node)
        if m and f' package="{APP}"' in node:
            return int(m[1])
    return None


before = minutes()
shot("3_lock")


def front():
    m = re.search(r"topResumedActivity=.*? ([\w.]+)/", sh("dumpsys activity activities"))
    return m[1] if m else ""


def tap(text):
    m = re.search(rf'text="{text}"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', ui())
    if not m:
        return False
    x1, y1, x2, y2 = map(int, m.groups())
    sh(f"input tap {(x1 + x2) // 2} {(y1 + y2) // 2}")
    return True


def in_recents():
    return re.findall(rf"taskId=(\d+): {re.escape(APP)}/", sh("am stack list"))


tapped = tap("Phone")
check("the Phone button opens the dialer",
      tapped and wait(lambda: re.search("dialer|phone|contacts", front()) and not overlay(), 20, 1), front())
shot("3_phone")
time.sleep(5)
check("the lock waits while the dialer is open", not overlay())
sh("input keyevent KEYCODE_HOME")
check("the lock is back after the dialer", wait(overlay, 20, 1))

tasks = in_recents()
for task in tasks:
    sh(f"am stack remove {task}")
time.sleep(3)
check("Deep Work stays after the app is swiped away", tasks and not in_recents() and overlay(),
      f"tasks {tasks} -> {in_recents()}")
shot("3_lock_swiped")
old = sh(f"pidof {APP}").strip()
sh(f"kill -9 {old}")
check("Deep Work comes back after Android stops the app",
      old and wait(lambda: overlay() and sh(f"pidof {APP}").strip() not in ("", old), 60, 2),
      f"pid {old} -> {sh(f'pidof {APP}').strip()}")
shot("3_lock_restarted")
before = minutes()
base = clock()
set_clock(base + 3600)
time.sleep(4)
ahead = minutes()
check("clock +1 h does not end the lock", overlay() and ahead and before and before - 2 <= ahead <= before,
      f"{before} -> {ahead} min")
set_clock(base - 7200)
time.sleep(4)
back = minutes()
check("clock -2 h does not extend the lock", overlay() and back and before and before - 2 <= back <= before,
      f"{before} -> {back} min")
set_clock(base + 10)
check("the lock ends by itself", wait(lambda: not overlay(), 450, 5),
      f"{time.monotonic() - lock_from:.0f} s of 420")
sh(f"am start -W -n {MAIN}")
time.sleep(2)
sh("input keyevent KEYCODE_HOME")
time.sleep(3)
check("no lock after the session", not overlay())
check("the lock service ends with the session", "DeepWorkLockService" not in sh(f"dumpsys activity services {APP}"))

# 3. Widgets with the data of the app, and a done mark from the widget.
check("widget shows the plan", widgets("Smoke today"))
shot("4_widgets")
prefs = f"cat /data/data/{APP}/shared_prefs/ScheduleWidgetPrefs.xml"
box = re.search(r'content-desc="Mark done"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', ui())
if box:
    x1, y1, x2, y2 = map(int, box.groups())
    sh(f"input tap {(x1 + x2) // 2} {(y1 + y2) // 2}")
check("a tap in the widget hides the done item", box and wait(lambda: "Smoke today" not in ui(), 20))
sh(f"am start -W -n {MAIN}")
check("the app takes the mark over", box and wait(lambda: "pendingDone" not in sh(prefs), 30))
check("the done item stays hidden", widgets("Smoke alarm closed") and "Smoke today" not in ui())

# 4. A reminder with the app closed.
sh("input keyevent KEYCODE_HOME")
time.sleep(3)
sh(f"am kill {APP}")
if sh(f"pidof {APP}").strip():
    sh(f"kill -9 $(pidof {APP})")
time.sleep(2)
check("reminders are planned", "990001" in alarms("1_closed") and not notified("Smoke alarm"))
set_clock(start + 2 * 3600 + 300)
check("reminder rings with the app closed", wait(lambda: notified("Smoke alarm closed"), 180, 5))
sh("cmd statusbar expand-notifications")
time.sleep(2)
shot("5_reminder")
sh("cmd statusbar collapse")
check("the later reminder waits", not notified("Smoke alarm reboot"))
(out / "logcat_1.txt").write_text(adb("logcat", "-d"), encoding="utf-8")

# 5. A reminder after a reboot, and the next day in the widget.
adb("reboot")
time.sleep(15)
booted()
alarms("2_after_boot")
set_clock(start + 6 * 3600 + 2100)
check("reminder rings after a reboot", wait(lambda: notified("Smoke alarm reboot"), 180, 5))
alarms("3_end")
set_clock(start + 24 * 3600)
check("widget moves to the next day", widgets("Smoke tomorrow", 60) and "Smoke today" not in ui())
shot("6_widgets_next_day")

log = adb("logcat", "-d")
(out / "logcat_2.txt").write_text(log, encoding="utf-8")
log += (out / "logcat_1.txt").read_text(encoding="utf-8")
crashes = [line for line in log.splitlines()
           if "[UNCAUGHT]" in line or f"Process: {APP}" in line or f"ANR in {APP}" in line]
check("no crashes", not crashes, "; ".join(crashes[:3]))

sys.exit(0 if all(ok for _, ok, _ in results) else 1)
