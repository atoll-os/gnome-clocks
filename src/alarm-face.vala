/*
 * Copyright (C) 2013  Paolo Borelli <pborelli@gnome.org>
 * Copyright (C) 2020  Zander Brown <zbrown@gnome.org>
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
namespace Alarm {

[GtkTemplate (ui = "/org/gnome/clocks/ui/alarm-face.ui")]
public class Face : Adw.Bin, Clocks.Clock {
    public PanelId panel_id { get { return ALARM; } }
    public ButtonMode button_mode { get; set; default = NEW; }
    public bool narrow { get; set; default = false; }
    // Translators: Tooltip for the + button
    public string? new_label { get; default = _("New Alarm"); }

    private ContentStore alarms;
    private Gtk.SortListModel sorted_alarms;
    private GLib.Settings settings;
    // The value our last save () wrote. The "changed" handler skips it.
    private GLib.Variant last_written_alarms;
    [GtkChild]
    private unowned Gtk.Widget empty_view;
    [GtkChild]
    private unowned Gtk.ListBox listbox;
    [GtkChild]
    private unowned Gtk.ScrolledWindow list_view;
    [GtkChild]
    private unowned Gtk.Stack stack;
    private Adw.Toast? ring_time_toast;
    private Alarm.Item? ring_time_toast_alarm;
    private Wakeup wakeup;
    private DeletedItems deleted_alarms;

    construct {
        alarms = new ContentStore ();
        deleted_alarms = new DeletedItems (alarms, (n) => {
            return ngettext ("Alarm deleted", "%u alarms deleted", n).printf (n);
        });
        deleted_alarms.restoring.connect ((item) => ((Item) item).skip_passed_ring_time ());
        settings = new GLib.Settings ("org.gnome.clocks");

        sorted_alarms = new Gtk.SortListModel (
            alarms,
            new Gtk.CustomSorter ((a, b) => Item.compare ((Item) a, (Item) b))
        );

        var app = (!) GLib.Application.get_default ();
        var action = (GLib.SimpleAction) app.lookup_action ("stop-alarm");
        action.activate.connect ((action, param) => {
            var a = alarms.find ((a) => {
                return ((Item) a).id == (string) param;
            });

            if (a != null) {
                // The button of a notification can be pressed after the
                // ringing. The alarm may be set anew then: leave it.
                var item = (Item) a;
                if (item.state == Item.State.RINGING || item.state == Item.State.SNOOZING) {
                    item.stop ();
                }
            }
        });

        action = (GLib.SimpleAction) app.lookup_action ("snooze-alarm");
        action.activate.connect ((action, param) => {
            var a = alarms.find ((a) => {
                return ((Item) a).id == (string) param;
            });

            if (a != null) {
                ((Item) a).snooze ();
            }
        });

        listbox.bind_model (sorted_alarms, (item) => {
            var row = new Row ((Item) item);

            bind_property ("narrow", row, "narrow", SYNC_CREATE);
            row.remove_alarm.connect (() => delete_alarm ((Item) item));

#if HAVE_PRIEL
            var id = ((Item) item).id;
            new RowTouch (row, "win.delete-alarm", id,
                          RowTouch.create_menu (_("Edit Alarm"), "win.edit-alarm", "win.delete-alarm", id));
#endif

            return row;
        });

        listbox.row_activated.connect ((row) => {
            var alarm = ((Row) row).alarm;
            this.edit (alarm);
        });

        wakeup = Wakeup.get_default ();
        wakeup.resumed.connect (() => {
            Utils.WallClock.get_default ().refresh ();
        });

        load ();
        last_written_alarms = settings.get_value ("alarms");

        // Another process may write "alarms": a tool that manages the
        // alarms of the system, or Clocks with a synced setting. Follow
        // such a write, but not the echo of our own save () — it wrote
        // the very value seen last.
        settings.changed["alarms"].connect (() => {
            var value = settings.get_value ("alarms");
            if (value.equal (last_written_alarms)) {
                return;
            }

            reload_alarms (value);
        });

        alarms.items_changed.connect ((position, removed, added) => {
            save ();
            update_wakeup ();
            reset_view ();
        });

        reset_view ();
        update_wakeup ();

        // Start ticking...
        Utils.WallClock.get_default ().tick.connect (() => {
            alarms.foreach ((i) => {
                var a = (Item)i;
                if (a.tick ()) {
                    if (a.state == Item.State.RINGING) {
                        ring (a);
                    }
                }
            });
        });
    }

    internal signal void ring (Item item);

    private void connect_item (Item item) {
        item.notify["time"].connect (() => {
            sorted_alarms.sorter.changed (DIFFERENT);
        });
        item.notify["ring-time"].connect (() => {
            update_wakeup ();
            show_ring_time_toast (item);
            save ();
        });
        item.notify["state"].connect (() => {
            update_wakeup ();
            // A missed alarm keeps its notification, it tells of it
            if (item.state == Item.State.READY || item.state == Item.State.SNOOZING) {
                GLib.Application.get_default ().withdraw_notification (item.notification_id);
            }
        });
    }

    private Item? find_alarm (string id) {
        return (Item?) alarms.find ((alarm) => ((Item) alarm).id == id);
    }

    internal void edit_by_id (string id) {
        var alarm = find_alarm (id);
        if (alarm != null) {
            edit ((Item) alarm);
        }
    }

    internal void delete_by_id (string id) {
        var alarm = find_alarm (id);
        if (alarm != null) {
            delete_alarm ((Item) alarm);
        }
    }

    private void delete_alarm (Item alarm) {
        var toast = deleted_alarms.delete (alarm);

        // Nobody could stop it any more
        if (alarm.state == Item.State.RINGING) {
            alarm.stop ();
        }

        if (ring_time_toast != null && alarm == ring_time_toast_alarm) {
            ring_time_toast_alarm = null;
            ring_time_toast.dismiss ();
        }

        ((Clocks.Window) get_root ()).add_toast (toast);
    }

    private void load () {
        alarms.deserialize (settings.get_value ("alarms"), Item.deserialize);

        alarms.foreach (item => connect_item ((Item) item));
    }

    // Tell the wake-up service when the alarms ring, and whether one rings now.
    private void update_wakeup () {
        var times = new HashTable<string, GLib.DateTime> (str_hash, str_equal);
        var ringing = false;

        alarms.foreach ((i) => {
            var a = (Item) i;
            if (a.ring_time != null) {
                times[a.id] = (!) a.ring_time;
            }
            if (a.state == Item.State.RINGING) {
                ringing = true;
            }
        });

        wakeup.set_alarms (times);
        wakeup.ringing = ringing;
    }

    // Bring the store in line with a value of the "alarms" setting that
    // another process wrote. An alarm that is stored the same as before
    // keeps its Item, and with it the state that says whether it rings
    // or snoozes right now. What is stored differently is taken over,
    // what is gone is dropped — and a new alarm joins the store.
    private void reload_alarms (Variant value) {
        var seen = new HashTable<string, bool> (str_hash, str_equal);

        Variant entry;
        var iter = value.iterator ();
        while (iter.next ("@a{sv}", out entry)) {
            var fresh = (Item?) Item.deserialize (entry);
            if (fresh == null) {
                continue;
            }

            var item = (!) fresh;
            seen[item.id] = true;

            var existing = (Item?) alarms.find ((a) => {
                return ((Item) a).id == item.id;
            });

            if (existing == null) {
                alarms.add (item);
                connect_item (item);
            } else if (!((!) existing).equal_stored (item)) {
                ((!) existing).update_from (item);
            }
        }

        // An alarm that is gone from the setting goes from the store,
        // too. One that rings has to stop with its item: the ringing
        // panel answers through the store and would find nothing.
        var dropped = new List<Item> ();
        alarms.foreach ((i) => {
            var a = (Item) i;
            if (!seen.contains (a.id)) {
                dropped.append (a);
            }
        });

        foreach (var a in dropped) {
            if (a.state == Item.State.RINGING) {
                a.stop ();
            }

            alarms.remove (a);
        }

        // In-place updates fire no items_changed, so tell the wake-up
        // service here again. save () normalizes the value we took
        // over: a new alarm gets the id it was stored without.
        update_wakeup ();
        save ();
    }

    private void save () {
        last_written_alarms = alarms.serialize ();
        settings.set_value ("alarms", last_written_alarms);
    }

    private void show_ring_time_toast (Item alarm) {
        if (alarm.ring_time == null || !Utils.list_model_contains (alarms, alarm)) {
            return;
        }

        var window = (Clocks.Window) get_root ();
        var now = new GLib.DateTime.now ();
        // Round the time left up to the next minute.
        var time_left = Utils.ceil_time_span (alarm.ring_time.difference (now), GLib.TimeSpan.MINUTE);
        var time_left_string = Utils.format_time_span (time_left, false);
        if (ring_time_toast == null) {
            ring_time_toast = new Adw.Toast ("");
        } else {
            ring_time_toast.dismiss ();
        }

        ring_time_toast.set_title (_("Alarm set for %s from now").printf (time_left_string));
        ring_time_toast_alarm = alarm;

        ulong handler_id1 = 0;
        ulong handler_id2 = 0;
        handler_id1 = ring_time_toast.dismissed.connect (() => {
            if (alarm == ring_time_toast_alarm) {
                ring_time_toast_alarm = null;
            }
            ring_time_toast.disconnect (handler_id1);
            alarm.disconnect (handler_id2);
        });

        handler_id2 = alarm.notify["active"].connect (() => {
            if (alarm == ring_time_toast_alarm && !alarm.active) {
                ring_time_toast.dismiss ();
                ring_time_toast_alarm = null;
            }
        });

        window.add_toast (ring_time_toast);
    }

    internal void edit (Item alarm) {
        var dialog = new SetupDialog (alarm, alarms);

        dialog.response.connect ((dialog, response) => {
            if (response == SetupDialog.Response.ADD) {
                ((SetupDialog) dialog).apply_to_alarm (alarm);
                // Activate the alarm after editing it
                alarm.active = true;
                save ();
            } else if (response == DELETE_ALARM) {
                delete_alarm (alarm);
            }
            dialog.close ();
        });
        dialog.present (this);
    }

    private void reset_view () {
        stack.visible_child = alarms.get_n_items () == 0 ? empty_view : list_view;
        button_mode = alarms.get_n_items () == 0 ? ButtonMode.EMPTY : ButtonMode.NEW;
    }

    public void activate_new () {
        var dialog = new SetupDialog (null, alarms);
        dialog.response.connect ((dialog, response) => {
            if (response == SetupDialog.Response.ADD) {
                var alarm = new Item ();
                ((SetupDialog) dialog).apply_to_alarm (alarm);
                alarms.add (alarm);
                connect_item (alarm);
                // We need to send the toast manually since the ring time doesn't change
                show_ring_time_toast (alarm);
                save ();
            }
            dialog.close ();
        });
        dialog.present (this);
    }
}

} // namespace Alarm
} // namespace Clocks
