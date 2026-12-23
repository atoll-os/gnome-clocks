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

/* What rings right now: an alarm, or a timer that has run out.
 *
 * A window of its own with a Wayland app ID of its own, so that a lock screen
 * can show this window and nothing else of Clocks. It lives as long as
 * something rings. More than one thing can ring: each waits here for its turn,
 * alarms first, so that nothing rings without a button to stop it.
 */
[GtkTemplate (ui = "/org/gnome/clocks/ui/ringing-window.ui")]
public class RingingWindow : Adw.Window {
    private const string WINDOW_APP_ID = Config.APP_ID + ".Ringing";

    // Nothing rings any more
    public signal void finished ();

    public ContentItem? current {
        get {
            return items.length > 0 ? items[0] : null;
        }
    }

    private GenericArray<ContentItem> items = new GenericArray<ContentItem> ();

    [GtkChild]
    private unowned Gtk.Image icon;
    [GtkChild]
    private unowned Gtk.Label kind_label;
    [GtkChild]
    private unowned Gtk.Label time_label;
    [GtkChild]
    private unowned Gtk.Label name_label;
    [GtkChild]
    private unowned Gtk.Button later_button;
    [GtkChild]
    private unowned Gtk.Label later_label;
    [GtkChild]
    private unowned Gtk.Label later_detail;
    [GtkChild]
    private unowned Gtk.Button stop_button;

    public RingingWindow (Gtk.Application app) {
        Object (application: app);

        if (Config.PROFILE == "Devel") {
            add_css_class ("devel");
        }
    }

    internal void add_alarm (Alarm.Item alarm) {
        if (items.find (alarm)) {
            return;
        }

        uint n_alarms = 0;
        while (n_alarms < items.length && items[n_alarms] is Alarm.Item) {
            n_alarms++;
        }
        items.insert ((int) n_alarms, alarm);
        alarm.notify["state"].connect (on_alarm_state);
        update ();
    }

    public void add_timer (Timer.Item timer) {
        if (items.find (timer)) {
            return;
        }

        items.add (timer);
        timer.notify["ringing"].connect (on_timer_ringing);
        update ();
    }

    private void on_alarm_state (Object object, ParamSpec pspec) {
        var alarm = (Alarm.Item) object;
        if (alarm.state != Alarm.Item.State.RINGING) {
            alarm.notify["state"].disconnect (on_alarm_state);
            remove (alarm);
        }
    }

    private void on_timer_ringing (Object object, ParamSpec pspec) {
        var timer = (Timer.Item) object;
        if (!timer.ringing) {
            timer.notify["ringing"].disconnect (on_timer_ringing);
            remove (timer);
        }
    }

    private new void remove (ContentItem item) {
        items.remove (item);
        if (items.length == 0) {
            finished ();
        } else {
            update ();
        }
    }

    private void update () {
        if (current is Alarm.Item) {
            show_alarm ((Alarm.Item) current);
        } else if (current is Timer.Item) {
            show_timer ((Timer.Item) current);
        }

        var name = ((ContentItem) current).name;
        name_label.label = name ?? "";
        name_label.visible = name_label.label != "";
    }

    // Half asleep, a thumb may hit either button. The one that is easier to
    // hit is the one that rings again.
    private void show_alarm (Alarm.Item alarm) {
        title = _("Alarm");
        icon.icon_name = "alarm-symbolic";
        kind_label.label = _("Alarm");
        time_label.label = alarm.time_label;

        later_label.label = _("Snooze");
        later_detail.label = Utils.format_time_span (alarm.snooze_minutes * GLib.TimeSpan.MINUTE, false);
        later_button.action_target = alarm.id;
        later_button.action_name = "app.snooze-alarm";
        later_button.add_css_class ("suggested-action");

        stop_button.action_target = alarm.id;
        stop_button.action_name = "app.stop-alarm";
        stop_button.remove_css_class ("suggested-action");
        stop_button.add_css_class ("destructive-action");

        focus_widget = later_button;
    }

    private void show_timer (Timer.Item timer) {
        title = _("Timer");
        icon.icon_name = "timer-symbolic";
        kind_label.label = _("Time is up!");
        time_label.label = timer.duration_label;

        later_label.label = _("Keep Going");
        later_detail.label = Utils.format_time_span (Timer.Face.MORE_SECONDS * GLib.TimeSpan.SECOND, false);
        later_button.action_target = timer.id;
        later_button.action_name = "app.extend-timer";
        later_button.remove_css_class ("suggested-action");

        stop_button.action_target = timer.id;
        stop_button.action_name = "app.stop-timer";
        stop_button.remove_css_class ("destructive-action");
        stop_button.add_css_class ("suggested-action");

        focus_widget = stop_button;
    }

    // Closed without an answer, from the overview or by a key: an alarm rings
    // again later, it is never lost this way
    public override bool close_request () {
        for (var i = items.length - 1; i >= 0; i--) {
            var item = items[i];
            if (item is Alarm.Item) {
                ((Alarm.Item) item).snooze ();
            } else {
                ((Timer.Item) item).ringing = false;
            }
        }

        // finished () has the window destroyed
        return true;
    }

    public override void map () {
        base.map ();

#if HAVE_WAYLAND
        // GDK takes an app ID only for a toplevel the compositor knows. This
        // is still before the first frame, with which the window appears.
        var toplevel = get_surface () as Gdk.Wayland.Toplevel;
        if (toplevel != null) {
            ((Gdk.Wayland.Toplevel) toplevel).set_application_id (WINDOW_APP_ID);
        }
#endif
    }
}

} // namespace Clocks
