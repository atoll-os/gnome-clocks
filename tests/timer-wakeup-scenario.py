#!/usr/bin/env python3
# Before/after evidence that Clocks tells vibeos.Wakeup when a timer
# runs, so a suspended phone wakes up in time to ring it.
#
# Runs the real gnome-clocks under Xvfb, with the keyfile backend for
# org.gnome.clocks, against a fake vibeos.Wakeup and a fake logind on
# the private session bus (which the app also uses as its system bus).
# A running timer cannot come from the keyfile, so the script clicks
# the "One minute" quick-start button on the Timer panel itself, over
# AT-SPI (the app runs with a real accessibility bridge for that).
#
#   dbus-run-session -- python3 timer-wakeup-scenario.py \
#       <gnome-clocks> <schema-dir> <wakeup|baseline>
#
# <wakeup>   the fixed tree is expected to tell the wake-up service:
#            Set("timer-…" , ~a minute ahead) when the button starts the
#            timer, Set(…, 0) when its ring starts, and a logind sleep
#            inhibitor held until "Stop" is clicked in the ringing window.
# <baseline> the unfixed behaviour instead: no Set and no inhibitor at
#            all during the timer's whole life.
# The exit status says whether the run showed what its last argument
# promised; the log is chronological evidence.
import os
import select
import signal
import subprocess
import sys
import tempfile
import time

try:
    import gi
    gi.require_version("Gio", "2.0")
    gi.require_version("Atspi", "2.0")
    from gi.repository import Gio, GLib, Atspi
except Exception as e:
    print("no PyGObject/Atspi:", e)
    sys.exit(77)

app_path, schema_dir, want = sys.argv[1:4]
if want not in ("wakeup", "baseline"):
    sys.exit("usage: timer-wakeup-scenario.py <app> <schema-dir> "
             "<wakeup|baseline>")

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
sets = []           # (name, time, options) as the fake vibeos.Wakeup got them
inhibits = []       # (what, who, why, kind) of every logind Inhibit
inhibitor_fds = []  # our read ends: EOF when the app let go


def on_wakeup(conn, sender, path, iface, method, params, invocation):
    name, when, options = params.unpack()
    sets.append((name, when, options))
    note("vibeos.Wakeup.Set(%s, %d, app=%s)" % (name, when, options.get("app")))
    invocation.return_value(None)


def on_logind(conn, sender, path, iface, method, params, invocation):
    what, who, why, kind = params.unpack()
    inhibits.append((what, who, why, kind))
    note("logind.Inhibit(%s, %s) taken — %s" % (what, kind, why))
    r, w = os.pipe()
    fds = Gio.UnixFDList()
    fds.append(w)
    os.close(w)
    inhibitor_fds.append(r)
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


# --- the setting, keyfile-backed; the Timer panel open from the start --

subprocess.run(["glib-compile-schemas", schema_dir], check=True)

cfg = tempfile.mkdtemp(prefix="clocks-config")
xenv = dict(os.environ,
            GSETTINGS_BACKEND="keyfile",
            XDG_CONFIG_HOME=cfg,
            GSETTINGS_SCHEMA_DIR=schema_dir)
# the window opens the panel the setting names, so the quick-start
# buttons are on screen without a click on the sidebar
subprocess.run(["gsettings", "set", "org.gnome.clocks.state.window",
                "panel-id", "'timer'"],
               env=xenv, check=True)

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
    sys.exit("Xvfb did not come up on %s" % display)

app_log_path = os.path.join(tempfile.mkdtemp(prefix="clocks-log"), "app.log")
app_log = open(app_log_path, "w")
# GTK_A11Y stays at its default: the AT-SPI bridge is how the script
# reaches the quick-start button.
app = subprocess.Popen([app_path],
                       env=dict(xenv, GDK_BACKEND="x11", GSK_RENDERER="cairo",
                                DISPLAY=display),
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


# --- find the quick-start button over AT-SPI and click it -------------

def walk(node, name, depth):
    if depth > 30:
        return None
    try:
        if (node.get_role() == Atspi.Role.PUSH_BUTTON
                and node.get_name() == name):
            return node
        count = node.get_child_count()
    except Exception:
        return None
    for i in range(count):
        child = node.get_child_at_index(i)
        if child is not None:
            found = walk(child, name, depth + 1)
            if found is not None:
                return found
    return None


def find_button(name):
    try:
        desktop = Atspi.get_desktop(0)
        for i in range(desktop.get_child_count()):
            app_acc = desktop.get_child_at_index(i)
            if app_acc is not None:
                found = walk(app_acc, name, 0)
                if found is not None:
                    return found
    except Exception:
        return None
    return None


button = None
for _ in range(60):
    if not alive():
        bail("APP DIED before it showed the Timer panel")
    button = find_button("One minute")
    if button is not None:
        break
    pump(timeout=0.5)
if button is None:
    bail("the One-minute quick-start button never appeared on the a11y bus")

click_now = int(time.time())
if not button.get_action().do_action(0):
    bail("AT-SPI could not click the quick-start button")
note('clicked "One minute" at %d — a timer runs until %d'
     % (click_now, click_now + 60))

timer_sets = lambda: [s for s in sets if s[0].startswith("timer-")]

# --- the timer's whole life, one minute and until it is stopped -------

if want == "wakeup":
    if not pump(lambda: len(timer_sets()) == 1, 15):
        bail("the running timer was never told to the wake-up service")
    note("the running timer got its wake time")

# let the minute pass (the ring's Set(0) and the inhibitor arrive through
# the same pumped context), then read the evidence
if want == "wakeup":
    pump(lambda: inhibits, 75)
    # longer than the sound, which starts again
    pump(timeout=5)
    held = bool(inhibits) and not released(0)
    stop = find_button("Stop")
    if stop is not None:
        note("click Stop")
        stop.get_action().do_action(0)
    pump(lambda: inhibits and released(0), 5)
else:
    pump(timeout=75)
if not alive():
    bail("APP DIED during the timer's life")

if want == "wakeup":
    first = timer_sets()[0]
    name, when, options = first
    expect("the wake-up service got the timer's ring time (Set(%s, %d))"
           % (name, when),
           name.startswith("timer-") and abs(when - (click_now + 60)) <= 10
           and options.get("app") == "org.gnome.clocks"
           and options.get("alarm-clock") is True)
    expect("the wake-up was dropped when the timer rang (Set(%s, 0))" % name,
           len(timer_sets()) >= 2 and timer_sets()[-1][:2] == (name, 0))
    expect("the ringing timer held a logind sleep block inhibitor",
           len(inhibits) == 1 and inhibits[0][0] == "sleep"
           and inhibits[0][3] == "block")
    expect("  under the timer's own reason",
           inhibits and inhibits[0][2] == "A timer is ringing")
    expect("it went on ringing", held)
    expect("a window came up with a button to stop it", stop is not None)
    expect("the inhibitor was released when it was stopped",
           bool(inhibits) and released(0))
else:
    expect("baseline: the wake-up service was never told about the timer",
           not timer_sets())
    expect("baseline: no sleep inhibitor while it rang", not inhibits)

stop_app()
print("%d failed" % len(failed) if failed else "all passed", flush=True)
sys.exit(1 if failed else 0)
