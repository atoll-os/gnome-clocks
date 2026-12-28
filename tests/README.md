# Tests

`alarm-wakeup`, `alarm-sound`, `timer-wakeup`, `timer-item` and `undo-delete` run under
`meson test`, and so does `app-test.vala`, the real app in Xvfb, in three parts: `app` (what
rings), `dialogs` (setting a time) and `layout` (360 px, text 1.0 and 1.5: everything fits
and every button is large enough for a thumb). With Priel there is a fourth, `touch`,
and `dialogs` types into its time picker instead of the fields.
The `sound-*` tests play for real and count the streams that a sound server of their own has
(`with-null-sink.sh`, into nothing): no preview outlives its page, and an alarm that is
stopped is silent. They need PipeWire, WirePlumber and `pactl`, and are skipped without.
`alarm-reload-scenario.py` and `timer-wakeup-scenario.py` are
run by hand instead: they start their own X server and the real app,
and wait minutes for something to ring.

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

## timer-wakeup-scenario.py

Before/after evidence that Clocks tells `vibeos.Wakeup` when a timer
runs, so a suspended phone wakes up in time to ring it.

The script seeds nothing — a running timer cannot come from the
keyfile. It opens the app straight on the Timer panel (a keyfile
setting), clicks the "One minute" quick-start button over AT-SPI, and
watches the fake services through the timer's whole life:

* `wakeup` — the fixed tree registers the running timer
  (`Set("timer-…"`, ~a minute ahead), drops the registration when its
  ring starts (`Set(…, 0)`), and holds a logind sleep inhibitor until
  the script clicks "Stop" in the window that comes up.
* `baseline` — the unfixed behaviour instead: no `Set` and no
  inhibitor during the timer's whole life. Run it against a build
  without the fix; together the two runs are the before/after
  evidence.

    dbus-run-session -- python3 tests/timer-wakeup-scenario.py \
        _build/src/gnome-clocks _build/data wakeup

As above, plus the Atspi typelib (the app runs with a real
accessibility bridge — that is how the button is clicked).
