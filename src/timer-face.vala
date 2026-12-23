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

[GtkTemplate (ui = "/org/gnome/clocks/ui/timer-face.ui")]
public class Face : Adw.Bin, Clocks.Clock {
    // What "Keep Going" adds to a timer that ran out
    public const int MORE_SECONDS = 60;
    // The sound goes on until it is stopped, but not forever
    private const uint RING_SECONDS = 5 * 60;

    private Setup timer_setup;
    [GtkChild]
    private unowned Gtk.ListBox timers_list;
    [GtkChild]
    private unowned Gtk.Button start_button;
    [GtkChild]
    private unowned Adw.ViewStack stack;
    [GtkChild]
    private unowned Adw.Bin timer_bin;

    public PanelId panel_id { get { return TIMER; } }
    public ButtonMode button_mode { get; set; default = NONE; }
    public bool is_running { get; set; default = false; }
    // Translators: Tooltip for the + button
    public string? new_label { get; default = _("New Timer"); }

    private ContentStore timers;
    private DeletedItems deleted_timers;
    private Gtk.SortListModel sorted_timers;
    private GLib.Settings settings;
    private Utils.Bell bell;
    private uint ring_timeout_id = 0;
    private Alarm.Wakeup wakeup;

    construct {
        timer_setup = new Setup ();

        settings = new GLib.Settings ("org.gnome.clocks");
        timers = new ContentStore ();
        deleted_timers = new DeletedItems (timers, (n) => {
            return ngettext ("Timer deleted", "%u timers deleted", n).printf (n);
        });

        sorted_timers = new Gtk.SortListModel (
            timers,
            new Gtk.CustomSorter ((a, b) => Item.compare ((Item) a, (Item) b))
        );

        timers_list.bind_model (sorted_timers, (timer) => {
            var row = new Row ((Item) timer);
            row.deleted.connect (() => remove_timer ((Item) timer));

#if HAVE_PRIEL
            // A running timer is paused first, like with the button. The
            // buttons are all in the row, so it has no menu.
            var touch = new RowTouch (row, "win.delete-timer", ((Item) timer).id);
            ((Item) timer).bind_property ("state", touch, "can-delete", SYNC_CREATE, (binding, src, ref target) => {
                target.set_boolean ((Item.State) src.get_enum () != Item.State.RUNNING);
                return true;
            });
#endif
            return row;
        });

        timers.items_changed.connect ( (added, removed, position) => {
            if (this.timers.get_n_items () > 0) {
                stack.visible_child_name = "timers";
                this.button_mode = NEW;
            } else {
                stack.visible_child_name = "empty";
                this.button_mode = NONE;
            }
            save ();
            update_wakeup ();
            this.is_running = this.get_total_active_timers () != 0;
        });

        bell = new Utils.Bell (GLib.File.new_for_uri ("resource:///org/gnome/clocks/sounds/complete.oga"));

        var app = (!) GLib.Application.get_default ();
        ((GLib.SimpleAction) app.lookup_action ("stop-timer")).activate.connect ((action, param) => {
            var timer = find_timer ((string) param);
            if (timer != null) {
                ((Item) timer).ringing = false;
                withdraw_notification ((Item) timer);
            }
        });
        ((GLib.SimpleAction) app.lookup_action ("extend-timer")).activate.connect ((action, param) => {
            var timer = find_timer ((string) param);
            if (timer != null && ((Item) timer).ringing) {
                ((Item) timer).extend (MORE_SECONDS);
            }
        });

        wakeup = Alarm.Wakeup.get_default ();
        // The monotonic clock does not advance during suspend, so a
        // RUNNING timer ticks at once when the system reports that it
        // came back: one whose deadline passed in the sleep rings now,
        // the rest show the time that is really left.
        wakeup.resumed.connect (() => {
            timers.foreach ((i) => {
                var t = (Item) i;
                if (t.state == Item.State.RUNNING) {
                    t.tick ();
                }
            });
        });

        timer_bin.child = timer_setup;
        stack.set_visible_child_name ("empty");

        start_button.set_sensitive (false);
        timer_setup.duration_changed.connect ((duration) => {
            start_button.set_sensitive (duration != 0);
        });
        timer_setup.start_timer.connect (() => {
            start (this.timer_setup.get_timer ());
        });
        start_button.clicked.connect (() => {
            start (this.timer_setup.get_timer ());
        });
        load ();
        update_wakeup ();
    }

    private int get_total_active_timers () {
        var total_items = 0;
        this.timers.foreach ((timer) => {
            if (((Item)timer).state == Item.State.RUNNING) {
                total_items += 1;
            }
        });
        return total_items;
    }

    private Item? find_timer (string id) {
        return (Item?) timers.find ((timer) => ((Item) timer).id == id);
    }

    internal void delete_by_id (string id) {
        var timer = find_timer (id);
        if (timer != null && ((Item) timer).state != Item.State.RUNNING) {
            remove_timer ((Item) timer);
        }
    }

    private void remove_timer (Item item) {
        item.ringing = false;
        withdraw_notification (item);
        ((Clocks.Window) get_root ()).add_toast (deleted_timers.delete (item));
    }

    public void activate_new () {
        var dialog = new SetupDialog ();
        dialog.done.connect ((dialog) => {
            start (((SetupDialog) dialog).timer_setup.get_timer ());
            dialog.close ();
        });
        dialog.present (this);
    }

    internal void start (Item timer) {
        timers.add (timer);
        connect_item (timer);
        timer.state = Item.State.RUNNING;
    }

    private void connect_item (Item item) {
        item.notify["name"].connect (() => save ());
        item.ring.connect (() => {
            item.ringing = true;
            ring (item);
        });
        item.notify["ringing"].connect (update_ringing);
        item.notify["state"].connect (() => {
            this.is_running = this.get_total_active_timers () != 0;
            update_wakeup ();
            if (item.state == Item.State.RUNNING) {
                withdraw_notification (item);
            }
        });
        item.notify["hours"].connect (() => {
            sorted_timers.sorter.changed (DIFFERENT);
        });
        item.notify["minutes"].connect (() => {
            sorted_timers.sorter.changed (DIFFERENT);
        });
        item.notify["seconds"].connect (() => {
            sorted_timers.sorter.changed (DIFFERENT);
        });
        item.notify["state"].connect (() => {
            sorted_timers.sorter.changed (DIFFERENT);
        });
    }

    private void load () {
        timers.deserialize (settings.get_value ("timers"), Item.deserialize);

        timers.foreach (item => connect_item ((Item) item));
    }

    private void save () {
        settings.set_value ("timers", timers.serialize ());
    }

    // Tell the wake-up service when the running timers ring. What is not
    // RUNNING — paused, reset, deleted or run out — is no wake-up any
    // more and is told so.
    private void update_wakeup () {
        var times = new HashTable<string, GLib.DateTime> (str_hash, str_equal);

        timers.foreach ((i) => {
            var t = (Item) i;
            if (t.state == Item.State.RUNNING) {
                // Whole seconds only: the wake-up comes up to a second
                // early, never late.
                times[t.id] = new GLib.DateTime.from_unix_utc (
                    t.end / GLib.TimeSpan.SECOND);
            }
        });

        wakeup.set_timers (times);
    }

    public virtual signal void ring (Item item) {
        var notification = new GLib.Notification (_("Time is up!"));
        notification.set_body (item.name != null && item.name != "" ? item.name
                                                                    : _("Timer countdown finished"));
        notification.set_priority (HIGH);
        notification.add_button (_("Stop"), "app.stop-timer::".concat (item.id));
        ((Clocks.Application) GLib.Application.get_default ()).send_notification (
            get_notification_id (item), notification);
    }

    private static string get_notification_id (Item item) {
        return "timer-is-up-" + item.id;
    }

    private void withdraw_notification (Item item) {
        GLib.Application.get_default ().withdraw_notification (get_notification_id (item));
    }

    // One sound for all the timers that ran out, from the first one until the
    // last one is stopped. It holds the system awake that long.
    private void update_ringing () {
        var ringing = false;
        timers.foreach ((timer) => {
            ringing = ringing || ((Item) timer).ringing;
        });

        if (ringing == wakeup.timer_ringing) {
            return;
        }

        wakeup.timer_ringing = ringing;
        if (ringing) {
            bell.ring ();
            ring_timeout_id = Timeout.add_seconds (RING_SECONDS, () => {
                ring_timeout_id = 0;
                // The notifications stay and tell of the timers
                timers.foreach ((timer) => {
                    ((Item) timer).ringing = false;
                });
                return Source.REMOVE;
            });
        } else {
            bell.stop ();
            if (ring_timeout_id != 0) {
                Source.remove (ring_timeout_id);
                ring_timeout_id = 0;
            }
        }
    }

    public override bool grab_focus () {
        if (timers.get_n_items () == 0) {
            start_button.grab_focus ();
            return true;
        }

        return false;
    }

    public bool escape_pressed () {
        var res = false;
        this.timers.foreach ((item) => {
                var timer = (Item) item;
                if (timer.state == Item.State.RUNNING) {
                    timer.state = Item.State.PAUSED;
                    res = true;
                }
            });
        return res;
    }
}

} // namespace Timer
} // namespace Clocks
