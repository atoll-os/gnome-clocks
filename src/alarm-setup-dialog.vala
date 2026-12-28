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

// Response used for the "Delete Alarm" button in the edit dialogue
const int DELETE_ALARM = 2;

private class Duration : Object {
    public int minutes { get; set ; default = 0; }
    public string label { get; set; }

    public Duration (int minutes, string label) {
        this.minutes = minutes;
        this.label = label;
    }
}

private class DurationModel : ListModel, Object {
    Duration store[6];

    construct {
        store[0] = new Duration (1, _("1 minute"));
        store[1] = new Duration (5, _("5 minutes"));
        store[2] = new Duration (10, _("10 minutes"));
        store[3] = new Duration (15, _("15 minutes"));
        store[4] = new Duration (20, _("20 minutes"));
        store[5] = new Duration (30, _("30 minutes"));
    }

    public Type get_item_type () {
        return typeof (Duration);
    }

    public uint get_n_items () {
        return 6;
    }

    public Object? get_item (uint n) {
        if (n > 5) {
            return null;
        }
        return store[n];
    }

    public int find_by_duration (int minutes) {
        for (var i = 0; i < get_n_items (); i++) {
            var d = (Duration) get_item (i);
            if (d.minutes == minutes) {
                return i;
            }
        }
        return -1;
    }
}

[GtkTemplate (ui = "/org/gnome/clocks/ui/alarm-setup-dialog.ui")]
internal class SetupDialog : Adw.Dialog {
    public enum Response {
        CANCEL,
        ADD,
    }

    public Sound sound { get; set; }

    [GtkChild]
    private unowned TimeChooser time_chooser;
    [GtkChild]
    private unowned Gtk.Label ring_time_label;
    [GtkChild]
    private unowned Adw.EntryRow name_entry;
    [GtkChild]
    private unowned Adw.ActionRow sound_row;
    [GtkChild]
    private unowned Adw.ComboRow snooze_duration;
    [GtkChild]
    private unowned Adw.ComboRow ring_duration;
    [GtkChild]
    private unowned DayPickerRow repeats;
    [GtkChild]
    private unowned Adw.Banner banner;
    [GtkChild]
    private unowned Adw.PreferencesGroup delete_group;
    [GtkChild]
    private unowned Gtk.Button ok_button;
    [GtkChild]
    private unowned Adw.HeaderBar header_bar;
    [GtkChild]
    private unowned SoundChooser sound_chooser;
    private List<Item> other_alarms;
    private DurationModel duration_model;
    // A field: a closure over a variable would keep the dialog alive
    private ulong tick_id = 0;

    static construct {
        typeof (DayPickerRow).ensure ();
        typeof (Duration).ensure ();
        typeof (SoundChooser).ensure ();
        typeof (SoundModel).ensure ();
        typeof (TimeChooser).ensure ();
    }

    construct {
        Utils.hide_title_when_tight (this, header_bar);
        time_chooser.changed.connect (update_alarm);
        // The time left gets shorter while the dialog is open
        var clock = Utils.WallClock.get_default ();
        tick_id = clock.tick.connect (update_ring_time);
        closed.connect (() => {
            sound_chooser.close ();
            if (tick_id != 0) {
                Utils.WallClock.get_default ().disconnect (tick_id);
                tick_id = 0;
            }
        });

        notify["sound"].connect (() => update_accessibility ());
        update_accessibility ();
    }

    public SetupDialog (Item? alarm, ListModel all_alarms) {
        Object (title: alarm != null ? _("Edit Alarm") : _("New Alarm"));

        if (alarm != null) {
            // GTK has this one in every language
            ok_button.label = dgettext ("gtk40", "_Save");
        }

        delete_group.visible = alarm != null;

        other_alarms = new List<Item> ();
        var n = all_alarms.get_n_items ();
        for (int i = 0; i < n; i++) {
            var item = (Item) all_alarms.get_object (i);
            if (alarm != item) {
                other_alarms.prepend ((Item) all_alarms.get_object (i));
            }
        }

        duration_model = new DurationModel ();

        var expression = new Gtk.CClosureExpression (typeof (string),
                                                     null, {},
                                                     (Callback) duration_label,
                                                     null, null);

        snooze_duration.set_expression (expression);
        snooze_duration.set_model (duration_model);

        ring_duration.set_expression (expression);
        ring_duration.set_model (duration_model);

        set_from_alarm (alarm);
        update_alarm ();

        // The time comes first for a new alarm. Changing one may be about
        // something else, that needs no on-screen keyboard.
        if (alarm == null) {
            focus_widget = time_chooser;
        }
    }

    private static string duration_label (Duration item) {
        return item.label;
    }

    // Sets up the dialog to show the values of alarm.
    public void set_from_alarm (Item? alarm) {
        string? name;
        bool active;
        int hour;
        int minute;
        int snooze_minutes;
        int ring_minutes;
        File sound_file;
        unowned Utils.Weekdays? days;

        if (alarm == null) {
            var wc = Utils.WallClock.get_default ();
            // Not great but we can't null it
            name = "";
            hour = wc.date_time.get_hour ();
            minute = wc.date_time.get_minute ();
            days = null;
            active = true;
            ring_minutes = 5;
            snooze_minutes = 10;
            sound_file = SoundModel.build_default_file ();
        } else {
            name = ((Item) alarm).name;
            hour = ((Item) alarm).time.hour;
            minute = ((Item) alarm).time.minute;
            days = ((Item) alarm).days;
            active = ((Item) alarm).active;
            ring_minutes = ((Item) alarm).ring_minutes;
            snooze_minutes = ((Item) alarm).snooze_minutes;
            sound_file = ((Item) alarm).sound_file;
        }

        ring_duration.set_selected (duration_model.find_by_duration (ring_minutes));
        snooze_duration.set_selected (duration_model.find_by_duration (snooze_minutes));

        time_chooser.seconds = hour * 3600 + minute * 60;

        // Set the name.
        name_entry.set_text ((string) name);

        if (days != null) {
            repeats.load ((Utils.Weekdays) days);
        }

        // Set the silent sound.
        var silent_sound = sound_chooser.silent_sound;
        if (sound_file.equal (silent_sound.file)) {
            sound = silent_sound;
            return;
        }

        // Set the sound from the model.
        var sound_model = sound_chooser.model as SoundModel;
        assert (sound_model != null);
        sound = sound_model.find_by_file (sound_file);
        if (sound != null) {
            return;
        }

        critical ("Couldn't find alarm sound object for \"%s\".", sound_file.get_uri ());
        sound_file = SoundModel.build_default_file ();
        sound = sound_model.find_by_file (sound_file);
        assert (sound != null);
    }

    // Sets alarm according to the current dialog settings.
    public void apply_to_alarm (Item alarm) {
        var name = name_entry.get_text ();
        var hour = time_chooser.seconds / 3600;
        var minute = time_chooser.seconds / 60 % 60;
        var snooze_item = (Duration) duration_model.get_item (snooze_duration.get_selected ());
        var ring_item = (Duration) duration_model.get_item (ring_duration.get_selected ());

        AlarmTime time = { hour, minute };

        var days = repeats.store ();

        alarm.freeze_notify ();

        alarm.name = name;
        alarm.time = time;
        alarm.days = days;
        alarm.snooze_minutes = snooze_item.minutes;
        alarm.ring_minutes = ring_item.minutes;
        alarm.sound_file = (sound != null && sound.file != null) ? sound.file : SoundModel.build_default_file ();

        // Force update of ring_time before notifying the changes
        alarm.reset ();

        alarm.thaw_notify ();
    }

    // Avoids a second alarm for the same time
    private void update_alarm () {
        var alarm = new Item ();
        apply_to_alarm (alarm);

        var duplicate = alarm.check_duplicate_alarm (other_alarms);
        ok_button.sensitive = !duplicate;
        banner.set_revealed (duplicate);
        show_ring_time (alarm);
    }

    private void update_ring_time () {
        var alarm = new Item ();
        apply_to_alarm (alarm);
        show_ring_time (alarm);
    }

    private void show_ring_time (Item alarm) {
        var time_left = ((GLib.DateTime) alarm.ring_time).difference (new GLib.DateTime.now ());
        // Round the time left up to the next minute.
        // Translators: %s is the time left, such as "7 hours and 20 minutes"
        ring_time_label.label = _("Rings in %s").printf (Utils.isolate (
            Utils.format_time_span (Utils.ceil_time_span (time_left, GLib.TimeSpan.MINUTE), false)));
    }

    private void update_accessibility () {
        sound_row.update_property (Gtk.AccessibleProperty.VALUE_TEXT, sound != null ? sound.label : "");
    }

    [GtkCallback]
    private void days_changed () {
        update_alarm ();
    }

    [GtkCallback]
    private void entry_changed (Gtk.Editable editable) {
        update_alarm ();
    }

    [GtkCallback]
    private void delete () {
        response (DELETE_ALARM);
    }

    [GtkCallback]
    private void add () {
        response (Response.ADD);
    }

    [GtkCallback]
    private void cancel () {
        response (Response.CANCEL);
    }

    public signal void response (Response response);
}

} // namespace Alarm
} // namespace Clocks
