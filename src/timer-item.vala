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

public class Item : Object, ContentItem {
    public enum State {
        STOPPED,
        RUNNING,
        PAUSED
    }

    private State _state;
    public State state {
        get { return _state; }

        set {
            if (_state == value) {
                return;
            }

            var old_state = _state;
            _state = value;
            update_state (old_state);
        }
    }

    // Identifies the timer to the wake-up service while it runs.
    // Generated rather than persisted: a running timer does not
    // survive a restart anyway.
    public string id { get; construct; }

    public string? name { get ; set; }
    public int hours { get; construct; }
    public int minutes { get; construct; }
    public int seconds { get; construct; }

    // The wall-clock time at which the timer will ring, in microseconds
    // since the epoch, valid while the timer is RUNNING.  The deadline is
    // kept in wall time (and not measured against the monotonic clock) so
    // that the timer keeps running while the system is suspended: the
    // monotonic clock does not advance during suspend, which used to make
    // running timers freeze and ring only long after the system woke up.
    public int64 end { get; private set; default = 0; }

    // Ran out, and nobody has stopped the sound yet
    public bool ringing { get; set; default = false; }

    // Seconds left, captured when the timer is paused.
    private double remaining;

    private uint timeout_id;
    private int stored_hour;
    private int stored_minute;
    private int stored_second;

    public signal void ring ();
    public signal void countdown_updated (int hours, int minutes, int seconds);

    // The wall clock the deadline is computed against, in microseconds
    // since the epoch.  Virtual so tests can drive a fake clock past the
    // deadline while the monotonic clock barely moves.
    public virtual int64 now_us () {
        return GLib.get_real_time ();
    }

    construct {
        if (id == null) {
            id = GLib.DBus.generate_guid ();
        }
        update_state (State.STOPPED);
    }

    private int get_total_seconds () {
        return hours * 3600 + minutes * 60 + seconds;
    }

    public double get_remaining () {
        switch (state) {
        case State.RUNNING:
            var left = (end - now_us ()) / (double) GLib.TimeSpan.SECOND;
            return left > 0 ? left : 0;

        case State.PAUSED:
            return remaining > 0 ? remaining : 0;

        case State.STOPPED:
        default:
            return get_total_seconds ();
        }
    }

    public void serialize (GLib.VariantBuilder builder) {
        builder.open (new GLib.VariantType ("a{sv}"));
        builder.add ("{sv}", "duration", new GLib.Variant.int32 (get_total_seconds ()));
        if (name != null) {
            builder.add ("{sv}", "name", new GLib.Variant.string ((string) name));
        }
        builder.close ();
    }

    public static Item? deserialize (Variant time_variant) {
        string key;
        Variant val;
        int duration = 0;
        string? name = null;

        var iter = time_variant.iterator ();
        while (iter.next ("{sv}", out key, out val)) {
            switch (key) {
                case "duration":
                    duration = (int32) val;
                    break;
                case "name":
                    name = (string) val;
                    break;
            }
        }

        return duration != 0 ? (Item?) new Item.from_seconds (duration, name) : null;
    }

    public Item.from_seconds (int seconds, string? name) {
        int h = seconds / 3600;
        int m = (seconds / 60) % 60;
        int s = seconds % 60;
        Object (hours: h, minutes: m, seconds: s, name: name);
    }

    public Item (int h, int m, int s, string? name) {
        Object (hours: h, minutes: m, seconds: s, name: name);
    }

    ~Item () {
        if (timeout_id != 0) {
            Source.remove (timeout_id);
            timeout_id = 0;
        }
    }

    private void update_state (State old_state) {
        if (timeout_id != 0) {
            Source.remove (timeout_id);
            timeout_id = 0;
        }

        switch (_state) {
        case State.STOPPED:
            end = 0;
            remaining = get_total_seconds ();
            stored_hour = hours;
            stored_minute = minutes;
            stored_second = seconds;
            countdown_updated (stored_hour, stored_minute, stored_second);
            break;
        case State.PAUSED:
            // Only a RUNNING timer has a live deadline to capture; from
            // any other state the previously stored span is kept as-is.
            if (old_state == State.RUNNING) {
                var left = (end - now_us ()) / (double) GLib.TimeSpan.SECOND;
                remaining = left > 0 ? left : 0;
            }
            break;
        case State.RUNNING:
            ringing = false;
            end = now_us () + (int64) (remaining * GLib.TimeSpan.SECOND);
            timeout_id = GLib.Timeout.add (100, tick_cb);
            update_countdown ();
            break;
        }
    }

    // Run once more for @seconds after it ran out. The duration stays.
    public void extend (int seconds) {
        if (_state != State.STOPPED) {
            return;
        }

        remaining = seconds;
        state = State.RUNNING;
    }

    // Re-read the wall clock and emit the countdown signal if the
    // displayed second changed.  Public so the face can refresh running
    // timers as soon as the system reports that it resumed from suspend,
    // instead of waiting for the next tick.
    public void tick () {
        tick_cb ();
    }

    private bool tick_cb () {
        if (state != State.RUNNING) {
            timeout_id = 0;
            return Source.REMOVE;
        }

        var left = get_remaining ();
        if (left <= 0) {
            timeout_id = 0;
            state = Item.State.STOPPED;
            ring ();
            return Source.REMOVE;
        }

        var elapsed = Math.ceil (left);
        int h;
        int m;
        int s;
        double r;
        Utils.time_to_hms (elapsed, out h, out m, out s, out r);

        if (stored_hour != h || stored_minute != m || stored_second != s) {
            stored_hour = h;
            stored_minute = m;
            stored_second = s;
            countdown_updated (h, m, s);
        }

        return Source.CONTINUE;
    }

    private void update_countdown () {
        var elapsed = Math.ceil (get_remaining ());
        int h;
        int m;
        int s;
        double r;
        Utils.time_to_hms (elapsed, out h, out m, out s, out r);

        stored_hour = h;
        stored_minute = m;
        stored_second = s;
        countdown_updated (h, m, s);
    }

    // "3 minutes": how long the timer runs, in words
    public string duration_label {
        owned get {
            return Utils.format_time_span (get_total_seconds () * GLib.TimeSpan.SECOND, false);
        }
    }

    public int get_stored_hour () {
        return stored_hour;
    }

    public int get_stored_minute () {
        return stored_minute;
    }

    public int get_stored_second () {
        return stored_second;
    }

    public static int compare (Item a, Item b) {
        if (a.state == STOPPED && b.state != STOPPED)
            return 1;

        if (a.state != STOPPED && b.state == STOPPED)
            return -1;

        if (a.state != STOPPED) {
            var a_remaining = a.get_remaining ();
            var b_remaining = b.get_remaining ();

            if (a_remaining < b_remaining)
                return -1;

            if (a_remaining > b_remaining)
                return 1;

            return 0;
        }

        int a_seconds = a.get_total_seconds ();
        int b_seconds = b.get_total_seconds ();

        if (a_seconds < b_seconds)
            return -1;

        if (a_seconds > b_seconds)
            return 1;

        return 0;
    }
}

} // namespace Timer
} // namespace Clocks
