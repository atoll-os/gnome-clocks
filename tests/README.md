# Tests

`alarm-wakeup` runs under `meson test`. `alarm-reload-scenario.py` is
run by hand instead: it starts its own X server and the real app, and
waits minutes for an alarm to ring.

## alarm-reload-scenario.py

Before/after evidence that Clocks follows an external write to the
`alarms` setting while an alarm rings, and does not clobber it with
the save it makes when the ring ends.

The script seeds alarm A, waits for it to ring, then writes the
setting from the outside — `[A, B]` in `add` mode, `[]` in `remove`
mode — and checks what the app made of that:

* `add reload` — B gets its wake-up registered, A keeps ringing
  through the reload, and B survives the ring-end save.
* `remove reload` — the outside removal stops the ringing alarm,
  and A stays gone.
* `add noreload` / `remove noreload` — assert the unfixed behaviour
  instead: B is lost, A resurrected. Run them against a build without
  the fix; together the four runs are the before/after evidence.

    dbus-run-session -- python3 tests/alarm-reload-scenario.py \
        _build/src/gnome-clocks _build/data add reload

Needs PyGObject, Xvfb and dbus-run-session; the schemas are compiled
into the directory given as the second argument. The app runs under
the script's own Xvfb, on a private bus that also serves faked
`vibeos.Wakeup` and `logind` services — their logs (the wake-up `Set`
calls, the sleep inhibitor's lifetime) are the evidence, and the exit
status says whether the run showed what its last argument promised.
