/*
 * Copyright (C) 2013  Paolo Borelli <pborelli@gnome.org>
 * Copyright (C) 2020  Bilal Elmoussaoui <bilal.elmoussaoui@gnome.org>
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
namespace Timer {

[GtkTemplate (ui = "/org/gnome/clocks/ui/timer-setup.ui")]
public class Setup : Gtk.Box {
    public signal void duration_changed (int seconds);
    public signal void start_timer ();
    [GtkChild]
    private unowned TimeChooser time_chooser;
    [GtkChild]
    private unowned Gtk.Entry title_entry;

    static construct {
        typeof (TimeChooser).ensure ();
    }

    public Setup () {
        var actions = new SimpleActionGroup ();
        // The duration here represents a number of minutes
        var duration_type = new GLib.VariantType ("i");
        var start_timer_action = new SimpleAction ("start-timer", duration_type);
        start_timer_action.activate.connect ((action, param) => {
            time_chooser.seconds = (int32) param * 60;
            this.start_timer ();
        });
        actions.add_action (start_timer_action);
        insert_action_group ("timer-setup", actions);

        time_chooser.changed.connect (() => duration_changed (time_chooser.seconds));
    }

    public Item get_timer () {
        return (new Item.from_seconds (time_chooser.seconds, title_entry.text));
    }
}

} // namespace Timer
} // namespace Clocks
