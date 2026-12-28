# Clocks on a phone

What Atoll changes in GNOME Clocks 51 and why. Measured at 360x780 logical pixels in German, with
invented alarms, at text size 1.0 and 1.5.

## What gets in the way

| On a phone I want to | Clocks 51.0 |
| --- | --- |
| stop what rings | a page inside the main window; Escape, a second alarm or a timer leads off it while the bell goes on, and no button is left to stop it |
| hear that a timer ran out | one short sound, and no page to answer it |
| take back a deleted alarm | gone at a tap on the small x in its row |
| read large text | the switch of an alarm and the Timer tab are out of the window |
| set 06:30 | up to 24 taps on 34 px keys; a tap into the number puts a cursor there, so typed digits mix with the old ones |
| know when it rings | only after it is set |
| hear a sound before choosing it | it plays over and over, and goes on when the dialog closes from the list of sounds, by its x or a swipe down; no button is left to stop it |

## What changes

| Change | Where |
| --- | --- |
| What rings has a window of its own. "Snooze" is 96 px high, blue and has the focus; "Stop" is smaller, red and below. If two things ring, the second follows. Closing the window snoozes. | everywhere |
| A timer rings until it is stopped, for five minutes at most. "Keep Going" gives it one more minute. | everywhere |
| Undo after deleting an alarm, a location or a timer | everywhere |
| A tap selects the hour or the minute; two digits replace it, and after the hour come the minutes | everywhere |
| "Rings in 7 hours, 20 minutes" while setting an alarm | everywhere |
| New Alarm, Add Location and New Timer at the bottom, buttons of 48 px; in the header bar 44 px with Priel, of which 34 px are painted | narrow window |
| Cancel and Add or Save in the header bar of a dialog, as in Atoll's other apps: the keyboard would cover the bottom. The title gives way to large text | everywhere |
| Escape, or going back, closes the dialog for a city; it closed the search only and left an empty dialog | everywhere |
| The rows of alarms and cities have no x: a swipe or a long press deletes them. Without Priel the cities keep it | narrow window |
| A sound in the list plays once, for ten seconds at most, and stops with its page, the dialog, the window, and when another app or the lock screen is in front. One plays at a time, and none while something rings | everywhere |
| Large numbers stop growing where they would not fit | everywhere |

The time is chosen in one widget, `ClocksTimeChooser`. Clocks knows only its `seconds` and its signal
`changed`. Without Priel it has the fields of `src/time-chooser.vala`, with Priel the time picker below.

## Over the lock

The window has the Wayland app ID `org.gnome.clocks.Ringing`, so that a lock screen can show this window
and nothing else of Clocks. The shell has to know it; until then the notification with its buttons is
what shows on the lock screen.

## With Priel

| Gesture | Does | Second way |
| --- | --- | --- |
| Swipe a row towards the start | deletes it, with Undo | the x of the row in a wide window; alarm: its dialog and the menu; location: the menu; timer: the button in the row |
| Long press, right click or Menu key | alarm: edit, delete; location: open, delete | tapping the row, and as above |

The main menu of a narrow window is a sheet, without the keyboard shortcuts (`src/menu-sheet.vala`).

The time of an alarm and the duration of a timer are set with `PrielTimePicker` (`src/time-chooser-priel.vala`):

- A finger on a number rolls it; the page scrolls from beside the numbers. The arrows are the second way.
- A tap on a number opens the digits of the on-screen keyboard. It does not come with the focus, so the dialog for a
  new alarm opens at its full height.
- 12 or 24 hours follow the setting of the system, also while the dialog is open.
- The arrows have the stock 34 px, not the 48 px of the other buttons. The number does the same and is larger.

The buttons in the header bar get their size from the class `priel-touch`. The window has it on its navigation view,
and a breakpoint takes it away when the window is wide; a dialog gets it from `update_dialog_buttons ()`. The style is
there from the start, because the page for a new timer has a time picker.

A running timer cannot be swiped away, as it has no delete button either: pause it first.

**Left out: swiping between the tabs.** `PrielViewPager` fits, the four pages are fixed. But the same movement
would then delete an alarm when it starts on a row and turn the page when it starts beside one. Whoever pages
past the alarms half asleep would delete one, and an alarm that does not ring is the worst thing Clocks can do.
The tabs are at the bottom, in reach of the thumb.

Each gesture names its item by ID (`src/row-touch.vala`), never by row: the list may change while a row settles.
