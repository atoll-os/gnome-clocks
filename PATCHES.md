# Atoll's patches to GNOME Clocks

`atoll-51` is upstream's [gnome-clocks](https://gitlab.gnome.org/GNOME/gnome-clocks) tag `51.0`
(the version in Debian sid) plus the commits below, rebased onto every upstream tag. Atoll builds it
as the Debian package `gnome-clocks` (`atoll/clocks` in [atoll-os/atoll](https://github.com/atoll-os/atoll)).
Every commit is written to go upstream; offering one there is done by hand, not by an agent.

| Commit | From | State |
| --- | --- | --- |
| alarm: Wake the system for alarms through vibeos.Wakeup | Atoll | carried |
| build: Add an autostart entry to keep alarms ringing after a wake-up | Atoll | carried |
| alarm: Don't assert on alarms without repeat days | Atoll | carried |
| alarm: Reload alarms when the setting changes | Atoll | carried |

Without `vibeos.Wakeup` on the system bus Clocks behaves as upstream. The test is
`tests/alarm-wakeup.py` (meson test `alarm-wakeup`): it runs the scheduling against a fake
`vibeos.Wakeup` and a fake logind on a private bus.

The reload has a by-hand before/after check, `tests/alarm-reload-scenario.py` (see
`tests/README.md`): it starts the real app under Xvfb and waits for an alarm to ring.
