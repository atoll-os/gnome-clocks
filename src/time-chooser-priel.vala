/*
 * Copyright (C) 2026  The Atoll authors
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License
 * as published by the Free Software Foundation; either version 2
 * of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA.
 */

namespace Clocks {

/* Where a time is chosen, with the time picker of Priel: its numbers roll
 * under a finger, a tap on one opens the on-screen keyboard.
 *
 * Built instead of time-chooser.vala, with the same properties and signal.
 */
public class TimeChooser : Adw.Bin {
    // Whether this is a duration instead of a time of the day
    public bool is_duration { get; construct; default = false; }

    // The time as it is shown, in seconds: since midnight, or the duration.
    // A number that is being typed counts already.
    public int seconds {
        get {
            return picker.seconds;
        }
        set {
            picker.seconds = value;
        }
    }

    public signal void changed ();

    private Priel.TimePicker picker;

    construct {
        picker = new Priel.TimePicker ();
        picker.halign = CENTER;
        if (is_duration) {
            picker.mode = DURATION;
            picker.show_seconds = true;
        } else {
            // Also when the setting changes while the dialog is open
            Utils.WallClock.get_default ().bind_property (
                "format", picker, "twelve-hour", SYNC_CREATE,
                (binding, from, ref to) => {
                    to.set_boolean (from.get_enum () == Utils.WallClock.Format.TWELVE);
                    return true;
                });
        }
        picker.notify["seconds"].connect (() => changed ());
        child = picker;
    }

    public override bool grab_focus () {
        return picker.grab_focus ();
    }
}

} // namespace Clocks
