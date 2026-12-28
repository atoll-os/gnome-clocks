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
| timer: Keep the deadline in wall-clock time | Atoll | carried |
| timer: Wake the system for timers through vibeos.Wakeup | Atoll | carried |
| main: Give alarm sounds the "Alarm" media role | Atoll | carried |
| alarm: Ring with the sound that is set | Atoll | carried |
| Undo deleting an alarm, a location or a timer | Atoll, after upstream !346 | carried |
| Show what rings in a window of its own | Atoll | carried |
| Type a time, and tell when the alarm rings | Atoll | carried |
| Fit a phone, also with large text | Atoll | carried |
| Do not ring late after Undo | Atoll | carried |
| Label the new buttons in every language | Atoll | carried |
| Keep an alarm that snoozes without the wake-up service | Atoll | carried |
| Swipe a row to delete it, long press for a menu | Atoll, with [Priel](https://github.com/atoll-os/priel) | carried |
| Set times with the time picker of Priel | Atoll, with Priel | carried |
| Main menu as a sheet in a narrow window | Atoll, with Priel | carried |
| Cancel and Save in the header bar, 44px to touch | Atoll | carried |
| No delete button in rows of a narrow window | Atoll, for cities with Priel | carried |
| window: Header buttons with the class of Priel | Atoll, with Priel; replaces the style of the one with 44px | carried |
| Test the menu, the words and the rows | Atoll | carried |
| End the preview of a sound with its page | Atoll | carried |
| Test what plays by counting streams | Atoll | carried |

What the last fifteen change and why: [docs/atoll-mobile.md](docs/atoll-mobile.md).

Without `vibeos.Wakeup` on the system bus Clocks behaves as upstream. The alarm's scheduling is
tested by `tests/alarm-wakeup.py` (meson test `alarm-wakeup`), the timer's by `tests/timer-wakeup.py`
(meson test `timer-wakeup`): they run the scheduling against a fake `vibeos.Wakeup` and a fake
logind on a private bus.

Both have a by-hand before/after check, `tests/alarm-reload-scenario.py` and
`tests/timer-wakeup-scenario.py` (see `tests/README.md`): each starts the real app under Xvfb and
waits minutes for something to ring.

Priel is optional: `-Dpriel=enabled`, `disabled` or `auto`. A package passes `enabled`, or a missing build
dependency drops the gestures, the time picker and the larger header buttons silently. It needs Priel 0.0.9.
