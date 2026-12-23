/*
 * Copyright (C) 2026  Pascal Garber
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

/* Where a time is chosen, for an alarm (a time of the day, in the 12 or 24
 * hour clock) and for a timer (a duration with seconds, up to 99 hours).
 *
 * The rest of Clocks knows only `seconds` and `changed`, so that another way
 * to choose, such as wheels, takes the place of the fields in here.
 */
[GtkTemplate (ui = "/org/gnome/clocks/ui/time-chooser.ui")]
public class TimeChooser : Adw.Bin {
    // Whether this is a duration instead of a time of the day
    public bool is_duration { get; construct; default = false; }

    // The time as it is shown, in seconds: since midnight, or the duration.
    // A number that is being typed counts already.
    public int seconds {
        get {
            var hours = read (h_spinbutton);
            if (twelve_hours) {
                hours = hours % 12 + (am_pm_button.choice == AmPmToggleButton.AmPm.PM ? 12 : 0);
            }
            return hours * 3600 + read (m_spinbutton) * 60 + (is_duration ? read (s_spinbutton) : 0);
        }
        set {
            var hours = value / 3600;
            if (twelve_hours) {
                am_pm_button.choice = hours < 12 ? AmPmToggleButton.AmPm.AM : AmPmToggleButton.AmPm.PM;
                hours = hours % 12 == 0 ? 12 : hours % 12;
            }
            h_spinbutton.value = hours;
            m_spinbutton.value = value / 60 % 60;
            s_spinbutton.value = value % 60;
        }
    }

    public signal void changed ();

    private bool twelve_hours = false;
    private bool formatting = false;

    [GtkChild]
    private unowned Gtk.Box box;
    [GtkChild]
    private unowned Gtk.SpinButton h_spinbutton;
    [GtkChild]
    private unowned Gtk.SpinButton m_spinbutton;
    [GtkChild]
    private unowned Gtk.Label s_separator;
    [GtkChild]
    private unowned Gtk.SpinButton s_spinbutton;
    [GtkChild]
    private unowned AmPmToggleButton am_pm_button;

    static construct {
        typeof (AmPmToggleButton).ensure ();
    }

    construct {
        // Force LTR since we do not want to reverse [hh] : [mm]
        box.set_direction (Gtk.TextDirection.LTR);

        s_separator.visible = is_duration;
        s_spinbutton.visible = is_duration;

        twelve_hours = !is_duration &&
                       Utils.WallClock.get_default ().format == Utils.WallClock.Format.TWELVE;
        am_pm_button.visible = twelve_hours;
        am_pm_button.clicked.connect (() => changed ());
        if (is_duration) {
            h_spinbutton.set_range (0, 99);
        } else if (twelve_hours) {
            h_spinbutton.set_range (1, 12);
        }

        foreach (unowned var spin_button in new Gtk.SpinButton[] { h_spinbutton, m_spinbutton, s_spinbutton }) {
            set_up_typing (spin_button);
        }
    }

    public override bool grab_focus () {
        return h_spinbutton.grab_focus ();
    }

    // Typing needs no deleting first, and brings up the digits of an
    // on-screen keyboard
    private void set_up_typing (Gtk.SpinButton spin_button) {
        var text = (Gtk.Text) spin_button.get_delegate ();
        text.input_purpose = Gtk.InputPurpose.DIGITS;
        // A digit too many must not make another hour of it
        text.max_length = 2;

        // GTK selects the number for the keyboard focus, but a tap puts the
        // cursor into it, and typed digits would mix with the old ones
        var controller = new Gtk.EventControllerLegacy ();
        controller.propagation_phase = Gtk.PropagationPhase.CAPTURE;
        controller.event.connect ((event) => {
            var type = event.get_event_type ();
            if (type == Gdk.EventType.BUTTON_RELEASE || type == Gdk.EventType.TOUCH_END) {
                Idle.add (() => {
                    if (text.is_focus ()) {
                        text.select_region (0, -1);
                    }
                    return Source.REMOVE;
                });
            }
            return Gdk.EVENT_PROPAGATE;
        });
        text.add_controller (controller);
    }

    private int read (Gtk.SpinButton spin_button) {
        double min, max;
        spin_button.get_range (out min, out max);
        if (is_duration) {
            // 90 minutes are fine, they become 1:30
            return int.max (0, int.parse (spin_button.text));
        }
        return spin_button.text == "" ? spin_button.get_value_as_int ()
                                      : int.parse (spin_button.text).clamp ((int) min, (int) max);
    }

    // On `changed` (from `Gtk.Editable`) rather than on `value-changed` (from
    // `Gtk.SpinButton`), which comes only when the field loses the focus
    [GtkCallback]
    private void text_changed (Gtk.Editable editable) {
        // Setting a text deletes the old one first
        if (editable.text == "" && !editable.get_delegate ().has_focus) {
            return;
        }

        changed ();

        if (!formatting && !is_duration && editable == h_spinbutton && editable.get_delegate ().has_focus &&
            is_hour_complete (editable.text)) {
            Idle.add (() => {
                m_spinbutton.grab_focus ();
                return Source.REMOVE;
            });
        }
    }

    // Whether no other digit can follow: "07", "23", and also "7"
    private bool is_hour_complete (string text) {
        return text.length >= 2 || int.parse (text) * 10 > (twelve_hours ? 12 : 23);
    }

    [GtkCallback]
    private bool show_leading_zeros (Gtk.SpinButton spin_button) {
        formatting = true;
        spin_button.set_text ("%02i".printf (spin_button.get_value_as_int ()));
        formatting = false;
        return true;
    }

    // What is more than 59 is carried to the field before
    [GtkCallback]
    private int input (Gtk.SpinButton spin_button, out double new_value) {
        var entered = int.parse (spin_button.text);
        new_value = entered;

        if (is_duration && entered > 59) {
            var before = spin_button == s_spinbutton ? m_spinbutton : h_spinbutton;
            var sum = before.get_value_as_int () + entered / 60;
            if (before == m_spinbutton && sum > 59) {
                h_spinbutton.value = double.min (99, h_spinbutton.get_value_as_int () + sum / 60);
                sum = sum % 60;
            }
            before.value = double.min (99, sum);
            new_value = entered % 60;
        }

        return 1;
    }
}

} // namespace Clocks
