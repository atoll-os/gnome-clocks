#!/usr/bin/env python3
# Before/after evidence that Clocks follows an external write to the
# "alarms" setting.
#
# Runs the real gnome-clocks under Xvfb, with the keyfile backend for
# org.gnome.clocks, against a fake vibeos.Wakeup and a fake logind on
# the private session bus (which the app also uses as its system bus):
#
#   dbus-run-session -- python3 alarm-reload-scenario.py \
#       <gnome-clocks> <schema-dir> <add|remove> <reload|noreload>
#
# <add>    seeds alarm A, lets it ring, then writes [A, B] to the
#          setting from the outside while A rings (A stored exactly
#          as before). Reports whether B survives the save Clocks
#          makes when A's ring ends, and whether the wake-up service
#          is told about B. With the reload code, A must keep ringing
#          through the reload.
# <remove> seeds alarm A, lets it ring, then writes [] — A removed
#          from the outside while it rings. Reports whether A stays
#          gone, and whether its ring is stopped early.
# <reload|noreload> is what the run is expected to show; the exit
# status says whether it did. The log is chronological evidence.
#
# The wake-up service is told about an alarm as Set("alarm-" + id),
# and holds a logind sleep inhibitor while one rings: the Set log is
# the app's heartbeat, the inhibitor fd's EOF is the ring's end.
import os
import re
import select
import signal
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timedelta

try:
    import gi
    gi.require_version("Gio", "2.0")
    from gi.repository import Gio, GLib
except Exception as e:
    print("no PyGObject:", e)
    sys.exit(77)

app_path, schema_dir, mode, want = sys.argv[1:5]
if mode not in ("add", "remove") or want not in ("reload", "noreload"):
    sys.exit("usage: alarm-reload-scenario.py <app> <schema-dir> "
             "<add|remove> <reload|noreload>")

os.environ["DBUS_SYSTEM_BUS_ADDRESS"] = os.environ["DBUS_SESSION_BUS_ADDRESS"]
os.environ["XDG_RUNTIME_DIR"] = tempfile.mkdtemp(prefix="clocks-runtime")

start = time.monotonic()


def note(what):
    print("[%6.1fs] %s" % (time.monotonic() - start, what), flush=True)


# --- the fake system services, as in alarm-wakeup.py ------------------

WAKEUP_XML = """<node><interface name='vibeos.Wakeup'>
<method name='Set'><arg type='s' direction='in'/><arg type='x' direction='in'/>
<arg type='a{sv}' direction='in'/></method></interface></node>"""
LOGIND_XML = """<node><interface name='org.freedesktop.login1.Manager'>
<method name='Inhibit'><arg type='s' direction='in'/><arg type='s' direction='in'/>
<arg type='s' direction='in'/><arg type='s' direction='in'/><arg type='h' direction='out'/></method>
<signal name='PrepareForSleep'><arg type='b'/></signal></interface></node>"""

bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
sets = []           # (name, time) as the fake vibeos.Wakeup got them
inhibits = []       # the "what" of every logind Inhibit
inhibitor_fds = []  # our read ends: EOF when the app let go


def on_wakeup(conn, sender, path, iface, method, params, invocation):
    name, when, options = params.unpack()
    sets.append((name, when))
    note("vibeos.Wakeup.Set(%s, %d, app=%s)" % (name, when, options.get("app")))
    invocation.return_value(None)


def on_logind(conn, sender, path, iface, method, params, invocation):
    what, who, why, kind = params.unpack()
    inhibits.append(what)
    r, w = os.pipe()
    fds = Gio.UnixFDList()
    fds.append(w)
    os.close(w)
    inhibitor_fds.append(r)
    note("logind.Inhibit(%s, %s) taken" % (what, kind))
    invocation.return_value_with_unix_fd_list(GLib.Variant("(h)", (0,)), fds)


bus.register_object("/vibeos/Wakeup", Gio.DBusNodeInfo.new_for_xml(WAKEUP_XML).interfaces[0],
                    on_wakeup, None, None)
bus.register_object("/org/freedesktop/login1",
                    Gio.DBusNodeInfo.new_for_xml(LOGIND_XML).interfaces[0], on_logind, None, None)
Gio.bus_own_name_on_connection(bus, "org.freedesktop.login1", Gio.BusNameOwnerFlags.NONE, None, None)
Gio.bus_own_name_on_connection(bus, "vibeos.Wakeup", Gio.BusNameOwnerFlags.NONE, None, None)

ctx = GLib.MainContext.default()


def pump(until=None, timeout=5.0):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        while ctx.iteration(False):
            pass
        if until is not None and until():
            return True
        time.sleep(0.01)
    return until is None or until()


def released(i):
    try:
        r, _, _ = select.select([inhibitor_fds[i]], [], [], 0)
        return bool(r) and os.read(inhibitor_fds[i], 1) == b""
    except OSError:
        return True


# --- the setting, keyfile-backed, and the external writes -------------

subprocess.run(["glib-compile-schemas", schema_dir], check=True)

cfg = tempfile.mkdtemp(prefix="clocks-config")
xenv = dict(os.environ,
            GSETTINGS_BACKEND="keyfile",
            XDG_CONFIG_HOME=cfg,
            GSETTINGS_SCHEMA_DIR=schema_dir)


def gset(value):
    subprocess.run(["gsettings", "set", "org.gnome.clocks", "alarms", value],
                   env=xenv, check=True)


def gget():
    r = subprocess.run(["gsettings", "get", "org.gnome.clocks", "alarms"],
                       env=xenv, check=True, capture_output=True, text=True)
    return r.stdout.strip()


def alarm_ids(text):
    return re.findall(r"'id': <'([^']*)'>", text)


def entry(alarm_id, name, ring, ring_minutes):
    local = ring.astimezone()
    return ("{'name': <'%s'>, 'id': <'%s'>, 'hour': <int32 %d>, 'minute': <int32 %d>, "
            "'ring_time': <'%s'>, 'snooze_minutes': <int32 10>, "
            "'ring_minutes': <int32 %d>, 'sound_uri': "
            "<'resource:///org/gnome/clocks/sounds/alarms/beep-beep.oga'>}"
            % (name, alarm_id, local.hour, local.minute, ring.isoformat(), ring_minutes))


now = datetime.now().astimezone().replace(microsecond=0)
# Utils.WallClock (Gnome.WallClock) ticks at whole minutes unless a
# world-city subpage is open, so put A's ring time just past the next
# minute boundary: the first tick after it is at most a minute away.
ring_a = now + timedelta(seconds=(60 - now.second) + 2)
ring_b = ring_a + timedelta(seconds=100)
a = entry("a", "A", ring_a, 1)
b = entry("b", "B", ring_b, 5)

gset("[%s]" % a)
note("seeded alarms = [A] (A rings %s, for 1 minute)" % ring_a.isoformat())

# --- the application, under our own Xvfb (xvfb-run needs xauth) -------

xvfb = None


def start_xvfb():
    global xvfb
    rfd, wfd = os.pipe()
    xvfb = subprocess.Popen(["Xvfb", "-displayfd", str(wfd), "-screen", "0",
                             "1280x1024x24"],
                            pass_fds=(wfd,),
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    os.close(wfd)
    display_no = os.read(rfd, 8).decode().strip()
    os.close(rfd)
    return ":%s" % display_no


display = start_xvfb()

# -displayfd means Xvfb wrote the number only after it created the
# socket, but wait for the socket anyway: launching the app before
# it appears produces "Failed to open display".
if not pump(lambda: os.path.exists("/tmp/.X11-unix/X%s" % display[1:]), 10):
    xvfb_alive = xvfb.poll() is None
    sys.exit("Xvfb did not come up on %s (alive: %s)" % (display, xvfb_alive))

app_log_path = os.path.join(tempfile.mkdtemp(prefix="clocks-log"), "app.log")
app_log = open(app_log_path, "w")
app = subprocess.Popen([app_path],
                       env=dict(xenv, GDK_BACKEND="x11", GSK_RENDERER="cairo",
                                GTK_A11Y="none", DISPLAY=display),
                       stdout=app_log, stderr=subprocess.STDOUT,
                       start_new_session=True)
note("launched %s on display %s" % (app_path, display))


def alive():
    return app.poll() is None


def app_log_tail(n=40):
    try:
        with open(app_log_path) as f:
            return "".join(f.readlines()[-n:])
    except OSError:
        return "(no app log)"


def bail(why):
    note(why + " — app.log tail:\n" + app_log_tail())
    stop_app()
    sys.exit(1)


def stop_app():
    try:
        os.killpg(app.pid, signal.SIGTERM)
    except Exception:
        pass
    try:
        app.wait(10)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(app.pid, signal.SIGKILL)
        except Exception:
            pass
    try:
        xvfb.terminate()
        xvfb.wait(5)
    except Exception:
        pass


failed = []


def expect(what, ok):
    print(("ok   " if ok else "FAIL ") + what, flush=True)
    if not ok:
        failed.append(what)


# --- the run ------------------------------------------------------------

if not pump(lambda: any(n == "alarm-a" and t > 0 for (n, t) in sets), 20):
    bail("NO app heartbeat: the wake-up service was never told about A")
note("app is up: registered A's wake time (Set(alarm-a, %d))" % ring_a.timestamp())
expect("the wake-up service gets A's ring time from the model",
       sets and sets[0] == ("alarm-a", int(ring_a.timestamp())))

# A whole-minute tick starts the ring, and the second we launched in
# decides how far away that tick is: up to two minutes.
if not pump(lambda: len(inhibits) == 1, 150):
    bail("A never rang")
time.sleep(2)

if mode == "add":
    gset("[%s, %s]" % (a, b))
    note("external write: alarms = [A (unchanged), B (new)] — while A rings")
else:
    gset("[]")
    note("external write: alarms = [] — A removed while it rings")

set_b_seen = False
if mode == "add":
    set_b_seen = pump(lambda: any(n == "alarm-b" for (n, t) in sets), 10)
    if set_b_seen:
        note("reload: the new alarm B got its wake time registered (Set(alarm-b))")
    else:
        note("no Set(alarm-b) within 10s — Clocks did not follow the write")

time.sleep(3)
if not alive():
    bail("APP DIED after the external write")
still_ringing = not released(0)
note("inhibit %s across the external write — A %s ringing"
     % ("held" if still_ringing else "GONE", "still" if still_ringing else "no longer"))

early = False
if mode == "remove":
    early = pump(lambda: released(0), 10)
    if early and not alive():
        bail("APP DIED during the removal")
    if early:
        note("the ring was stopped from the outside (inhibit released early)")
    else:
        note("inhibit still held 10s after the removal — the ring was not stopped")

if not (mode == "remove" and early):
    ended = pump(lambda: released(0), 90)
    if not ended:
        bail("the ring never ended within 90s")
    note("ring ended naturally: inhibit released")
    time.sleep(2)  # let the save that ends the ring reach the keyfile
else:
    time.sleep(2)  # let the reload's own save reach the keyfile

final = gget()
final_ids = alarm_ids(final)
note("final alarms setting: %s" % (final_ids if final_ids else "empty"))

stop_app()

if mode == "add":
    if want == "reload":
        expect("the reloaded alarm B got its wake time registered", set_b_seen)
        expect("the unchanged alarm A kept ringing across the reload", still_ringing)
        expect("B survived the save Clocks made on its own", "b" in final_ids)
    else:
        expect("baseline: no wake-up registered for B", not set_b_seen)
        expect("baseline: B was lost by the save Clocks made on its own",
               "b" not in final_ids)
else:
    if want == "reload":
        expect("the outside removal stopped the ringing alarm early", early)
        expect("A stayed gone after the outside removal", final_ids == [])
    else:
        expect("baseline: the outside removal did not stop the ring", not early)
        expect("baseline: A was resurrected by the save Clocks made on its own",
               final_ids == ["a"])

print("%d failed" % len(failed) if failed else "all passed", flush=True)
sys.exit(1 if failed else 0)
