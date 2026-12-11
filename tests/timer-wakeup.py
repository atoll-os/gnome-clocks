#!/usr/bin/env python3
# Runs wakeup-driver (Clocks.Alarm.Wakeup) against a fake vibeos.Wakeup and a
# fake logind on a private bus: dbus-run-session -- timer-wakeup.py <driver>.
# The driver's "system bus" is that private bus; its alarm commands are
# covered by alarm-wakeup.py. Exit 77 skips the test.
import os
import select
import subprocess
import sys
import tempfile
import time

try:
    import gi
    gi.require_version("Gio", "2.0")
    from gi.repository import Gio, GLib
except Exception as e:
    print("no PyGObject:", e)
    sys.exit(77)

driver_path = sys.argv[1]
os.environ["DBUS_SYSTEM_BUS_ADDRESS"] = os.environ["DBUS_SESSION_BUS_ADDRESS"]

WAKEUP_XML = """<node><interface name='vibeos.Wakeup'>
<method name='Set'><arg type='s' direction='in'/><arg type='x' direction='in'/>
<arg type='a{sv}' direction='in'/></method></interface></node>"""
LOGIND_XML = """<node><interface name='org.freedesktop.login1.Manager'>
<method name='Inhibit'><arg type='s' direction='in'/><arg type='s' direction='in'/>
<arg type='s' direction='in'/><arg type='s' direction='in'/><arg type='h' direction='out'/></method>
<signal name='PrepareForSleep'><arg type='b'/></signal></interface></node>"""

bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
sets = []        # (name, time, options) as the fake vibeos.Wakeup got them
inhibits = []    # the arguments of every logind Inhibit
inhibitor_fds = []  # our read ends: EOF when the driver let go


def on_wakeup(conn, sender, path, iface, method, params, invocation):
    name, when, options = params.unpack()
    sets.append((name, when, options))
    invocation.return_value(None)


def on_logind(conn, sender, path, iface, method, params, invocation):
    inhibits.append(params.unpack())
    r, w = os.pipe()
    fds = Gio.UnixFDList()
    fds.append(w)
    os.close(w)
    inhibitor_fds.append(r)
    invocation.return_value_with_unix_fd_list(GLib.Variant("(h)", (0,)), fds)


bus.register_object("/vibeos/Wakeup", Gio.DBusNodeInfo.new_for_xml(WAKEUP_XML).interfaces[0],
                    on_wakeup, None, None)
bus.register_object("/org/freedesktop/login1", Gio.DBusNodeInfo.new_for_xml(LOGIND_XML).interfaces[0],
                    on_logind, None, None)

Gio.bus_own_name_on_connection(bus, "org.freedesktop.login1", Gio.BusNameOwnerFlags.NONE, None, None)

ctx = GLib.MainContext.default()
failed = 0


def pump(until=None, timeout=5.0):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        while ctx.iteration(False):
            pass
        if until is not None and until():
            return True
        time.sleep(0.01)
    return until is None or until()


def check(what, ok):
    global failed
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        failed += 1


tmp = tempfile.mkdtemp()
log = os.path.join(tmp, "log")
open(log, "w").close()
driver = subprocess.Popen([driver_path, log], stdin=subprocess.PIPE, text=True)


def say(line):
    driver.stdin.write(line + "\n")
    driver.stdin.flush()


def log_lines():
    return open(log).read().splitlines()


def status():
    n = len([l for l in log_lines() if l.startswith("status")])
    say("status")
    pump(lambda: len([l for l in log_lines() if l.startswith("status")]) > n)
    return [l for l in log_lines() if l.startswith("status")][-1]


def released(i):
    r, _, _ = select.select([inhibitor_fds[i]], [], [], 0)
    return bool(r) and os.read(inhibitor_fds[i], 1) == b""


now = int(time.time())
t1, t2 = now + 3600, now + 7200

# 1. no vibeos.Wakeup on the bus: as upstream
pump(lambda: status() is not None, 3)
say("tset t1 %d" % t1)
say("tringing 1")
pump(timeout=0.5)
check("without vibeos.Wakeup: not available, does not keep the app running",
      status() == "status available=false keeps-running=false")
check("without vibeos.Wakeup: no logind inhibitor taken", inhibits == [])
say("tringing 0")

# 2. vibeos.Wakeup appears: the running timer is Set
w_id = Gio.bus_own_name_on_connection(bus, "vibeos.Wakeup", Gio.BusNameOwnerFlags.NONE, None, None)
check("vibeos.Wakeup appears: the running timer is Set", pump(lambda: len(sets) == 1))
check("  name, time and options", sets and sets[0][0] == "timer-t1" and sets[0][1] == t1
      and sets[0][2] == {"alarm-clock": True, "app": "org.gnome.clocks"})
check("keeps the app running for the timer alone",
      status() == "status available=true keeps-running=true")

# 3. changes
say("tset t1 %d" % t2)
check("a changed timer replaces its time", pump(lambda: len(sets) == 2) and sets[1][:2] == ("timer-t1", t2))
say("tset t2 %d" % t1)
check("a second timer has its own name", pump(lambda: len(sets) == 3) and sets[2][:2] == ("timer-t2", t1))
n = len(sets)
say("tset t2 %d" % t1)
pump(timeout=0.5)
check("an unchanged timer is not sent again", len(sets) == n)
say("tset t3 %d" % (now - 60))
pump(timeout=0.5)
check("a time that has passed is not sent", len(sets) == n)
say("tdel t2")
check("a paused, reset or deleted timer is removed (time 0)",
      pump(lambda: len(sets) == n + 1) and sets[-1][:2] == ("timer-t2", 0))
say("tdel t1")
check("the last one removed: app no longer kept",
      pump(lambda: len(sets) == n + 2) and sets[-1][:2] == ("timer-t1", 0)
      and status() == "status available=true keeps-running=false")

# 4. alarms and timers together
say("set a1 %d" % t1)
say("tset t1 %d" % t2)
check("an alarm and a timer are told apart by name",
      pump(lambda: len(sets) == n + 4) and sets[n + 2][:2] == ("alarm-a1", t1)
      and sets[n + 3][:2] == ("timer-t1", t2))

# 5. a ringing timer holds a logind sleep inhibitor
say("tringing 1")
check("a ringing timer takes a logind sleep block inhibitor", pump(lambda: len(inhibits) == 1)
      and inhibits[0][0] == "sleep" and inhibits[0][3] == "block")
check("  under the timer's own reason", inhibits[0][2] == "A timer is ringing")
pump(timeout=0.3)
check("  and holds it", not released(0))
say("tringing 0")
check("  released when the timer's ring ends", pump(lambda: released(0)))

# 6. vibeos-wakeup restarts: it knows nothing, everything is Set again
sets.clear()
Gio.bus_unown_name(w_id)
pump(timeout=0.5)
check("while it is away: not available", status() == "status available=false keeps-running=false")
w_id = Gio.bus_own_name_on_connection(bus, "vibeos.Wakeup", Gio.BusNameOwnerFlags.NONE, None, None)
check("it comes back: the alarm and the timer are Set again",
      pump(lambda: len(sets) == 2) and sets[0][:2] == ("alarm-a1", t1)
      and sets[1][:2] == ("timer-t1", t2))

# 7. resume from sleep: look at the timers now
bus.emit_signal(None, "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "PrepareForSleep",
                GLib.Variant("(b)", (False,)))
check("resume from sleep is reported", pump(lambda: "resumed" in log_lines()))

say("quit")
driver.wait(5)
print("%d failed" % failed if failed else "all passed")
sys.exit(1 if failed else 0)
