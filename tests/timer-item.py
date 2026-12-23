#!/usr/bin/env python3
# Runs timer-driver (Clocks.Timer.Item) on a fake wall clock: the test
# advances the fake clock past the deadline while the monotonic clock
# barely moves — the situation the old, monotonic-based countdown could not
# handle, which made running timers freeze over suspend.
import os
import subprocess
import sys
import tempfile
import time

driver_path = sys.argv[1]

tmp = tempfile.mkdtemp()
log = os.path.join(tmp, "log")
open(log, "w").close()
driver = subprocess.Popen([driver_path, log], stdin=subprocess.PIPE, text=True)

failed = 0


def say(line):
    driver.stdin.write(line + "\n")
    driver.stdin.flush()


def log_lines():
    return open(log).read().splitlines()


def grows(n, timeout=5.0):
    # wait until the log has more than n lines
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        if len(log_lines()) > n:
            return True
        time.sleep(0.01)
    return len(log_lines()) > n


def after(line, timeout=5.0):
    # send a command, wait for its log line, return it
    n = len(log_lines())
    say(line)
    grows(n, timeout)
    return log_lines()[n:]


def check(what, ok):
    global failed
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        failed += 1


# 1. the countdown follows the wall clock, not the monotonic clock
say("new 0 2 0")
after("start")
lines = after("advance 60")
check("60 wall-clock seconds gone: the countdown shows 1:00 left",
      "countdown 0 1 0" in lines)
lines = after("stored")
check("  and the monotonic clock barely moved", lines and lines[-1] == "stored 0 1 0")

# 2. a deadline that passed "while suspended" rings
lines = after("advance 61")
check("the deadline passed while the monotonic clock stood still: it rings",
      "ring" in lines)

# 3. pause keeps the remaining span, no matter what the wall clock does
say("new 0 2 0")
after("start")
after("advance 10")
lines = after("stored")
check("10 seconds in: 1:50 left", lines and lines[-1] == "stored 0 1 50")
say("pause")
say("advance 30")  # the driver logs nothing while paused
lines = after("stored")
check("wall time moves while paused: the span stays 1:50",
      lines and lines[-1] == "stored 0 1 50")
lines = after("resume")
check("resume shows the captured span at once",
      lines and lines[-1] == "countdown 0 1 50")
lines = after("remaining")
check("  and keeps counting it down", lines and lines[-1] == "remaining 110")
lines = after("advance 110")
check("the paused span still rings at its end", "ring" in lines)

# 4. reset brings the timer back to its full duration
say("new 0 2 0")
after("start")
after("advance 10")
lines = after("reset")
check("reset returns to the full 2:00", lines and lines[-1] == "countdown 0 2 0")
lines = after("remaining")
check("  with the whole span back", lines and lines[-1] == "remaining 120")

# 5. a timer that ran out goes on for a minute, and keeps its duration
say("new 0 2 0")
after("start")
after("advance 121")
after("extend 60")
lines = after("remaining")
check("extended after it ran out: 60 seconds left", lines and lines[-1] == "remaining 60")
lines = after("advance 61")
check("  it rings again", "ring" in lines)
lines = after("remaining")
check("  and still is a timer of 2:00", lines and lines[-1] == "remaining 120")
after("start")
say("extend 60")
lines = after("remaining")
check("a running timer is not extended", lines and lines[-1] == "remaining 120")

say("quit")
driver.wait(5)
print("%d failed" % failed if failed else "all passed")
sys.exit(1 if failed else 0)
