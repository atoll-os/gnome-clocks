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
namespace Alarm {

/* A sleeping phone runs no code, so the clock cannot ring an alarm at 7:00 by itself.
 * vibeos-wakeup (system bus, vibeos.Wakeup) holds a CLOCK_REALTIME_ALARM timer for
 * all apps and wakes the phone at the earliest time asked for. This class tells it
 * when the alarms and the running timers ring, takes a logind sleep inhibitor while
 * one of them rings, and keeps the application alive in the background while an
 * alarm or a timer is waiting.
 *
 * Without vibeos.Wakeup on the bus nothing here does anything: `available` stays
 * false, no call is made and the application is not held.
 */
private class Wakeup : Object {
    private const string WAKEUP_NAME = "vibeos.Wakeup";
    private const string WAKEUP_PATH = "/vibeos/Wakeup";
    private const string LOGIND_NAME = "org.freedesktop.login1";
    private const string LOGIND_PATH = "/org/freedesktop/login1";
    private const string LOGIND_MANAGER = "org.freedesktop.login1.Manager";

    private static Wakeup? instance;

    public static Wakeup get_default () {
        if (instance == null) {
            instance = new Wakeup (Config.APP_ID, GLib.Application.get_default ());
        }
        return (Wakeup) instance;
    }

    public bool available { get; private set; default = false; }

    // The application has to start or stop staying alive in the background.
    public signal void changed ();

    // Whether the application has to stay alive: an alarm or a timer is
    // waiting, or one of them rings.
    public bool keeps_running {
        get {
            return available && (wanted.size () > 0 || timers_wanted.size () > 0
                                 || _ringing || _timer_ringing);
        }
    }

    private bool _ringing = false;
    public bool ringing {
        get {
            return _ringing;
        }
        set {
            _ringing = value;
            update_inhibitor ();
            update_hold ();
        }
    }

    // The alarm face recomputes `ringing` from the alarm states, so the timer
    // keeps a flag of its own: one shared flag would have a ringing timer
    // clobber a ringing alarm and drop its inhibitor.
    private bool _timer_ringing = false;
    public bool timer_ringing {
        get {
            return _timer_ringing;
        }
        set {
            _timer_ringing = value;
            update_inhibitor ();
            update_hold ();
        }
    }

    // The system woke up from sleep: look at the alarms again now.
    public signal void resumed ();

    private string app_id;
    private GLib.Application? app;
    private DBusConnection? bus = null;
    private HashTable<string, GLib.DateTime> wanted;
    private HashTable<string, GLib.DateTime> sent;
    private HashTable<string, GLib.DateTime> timers_wanted;
    private HashTable<string, GLib.DateTime> timers_sent;
    private UnixFDList? inhibitor = null;
    private bool inhibit_pending = false;
    private bool held = false;

    public Wakeup (string app_id, GLib.Application? app = null) {
        this.app_id = app_id;
        this.app = app;
        wanted = new HashTable<string, GLib.DateTime> (str_hash, str_equal);
        sent = new HashTable<string, GLib.DateTime> (str_hash, str_equal);
        timers_wanted = new HashTable<string, GLib.DateTime> (str_hash, str_equal);
        timers_sent = new HashTable<string, GLib.DateTime> (str_hash, str_equal);

        try {
            bus = Bus.get_sync (BusType.SYSTEM);
        } catch (Error e) {
            debug ("No system bus, alarms do not wake the system: %s", e.message);
            return;
        }

        try {
            // Known at once, so that a service started without a window knows
            // whether it has to keep one.
            var reply = ((!) bus).call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus",
                                             "org.freedesktop.DBus", "NameHasOwner",
                                             new Variant ("(s)", WAKEUP_NAME),
                                             new VariantType ("(b)"), DBusCallFlags.NONE, -1);
            available = reply.get_child_value (0).get_boolean ();
        } catch (Error e) {
            debug ("Cannot ask the bus for %s: %s", WAKEUP_NAME, e.message);
        }

        Bus.watch_name_on_connection ((!) bus, WAKEUP_NAME, BusNameWatcherFlags.NONE,
                                      on_appeared, on_vanished);
        ((!) bus).signal_subscribe (LOGIND_NAME, LOGIND_MANAGER, "PrepareForSleep", LOGIND_PATH,
                                    null, DBusSignalFlags.NONE, on_prepare_for_sleep);
    }

    // The ring time of every alarm that is waiting, by alarm id. What is not in
    // @alarms is removed; a time that has passed is not a time to wake for.
    public void set_alarms (HashTable<string, GLib.DateTime> alarms) {
        wanted = times_ahead (alarms);
        flush ();
        update_hold ();
    }

    // The ring time of every running timer, by timer id, told the same way.
    public void set_timers (HashTable<string, GLib.DateTime> timers) {
        timers_wanted = times_ahead (timers);
        flush ();
        update_hold ();
    }

    private HashTable<string, GLib.DateTime> times_ahead (HashTable<string, GLib.DateTime> times) {
        var now = new GLib.DateTime.now_utc ();
        var next = new HashTable<string, GLib.DateTime> (str_hash, str_equal);

        times.foreach ((id, time) => {
            if (time.compare (now) > 0) {
                next[id] = time;
            }
        });

        return next;
    }

    private void on_appeared () {
        // vibeos-wakeup knows nothing of ours after it (re)started
        available = true;
        sent.remove_all ();
        timers_sent.remove_all ();
        flush ();
        update_inhibitor ();
        update_hold ();
    }

    private void on_vanished () {
        available = false;
        sent.remove_all ();
        timers_sent.remove_all ();
        update_inhibitor ();
        update_hold ();
    }

    private void on_prepare_for_sleep (DBusConnection connection, string? sender, string path,
                                       string interface_name, string signal_name, Variant parameters) {
        if (!parameters.get_child_value (0).get_boolean () && available) {
            resumed ();
        }
    }

    private void flush () {
        if (!available) {
            return;
        }

        flush_set (wanted, sent, "alarm-");
        flush_set (timers_wanted, timers_sent, "timer-");
    }

    // Tell the service about everything in @wanted_set that it does not know
    // yet or knows differently, and forget what is not wanted any more.
    private void flush_set (HashTable<string, GLib.DateTime> wanted_set,
                            HashTable<string, GLib.DateTime> sent_set,
                            string prefix) {
        var gone = new GenericArray<string> ();
        sent_set.foreach ((id, time) => {
            if (!wanted_set.contains (id)) {
                gone.add (id);
            }
        });
        for (var i = 0; i < gone.length; i++) {
            send (prefix + gone[i], 0);
            sent_set.remove (gone[i]);
        }

        var changed = new GenericArray<string> ();
        wanted_set.foreach ((id, time) => {
            var old = sent_set[id];
            if (old == null || !old.equal (time)) {
                changed.add (id);
            }
        });
        for (var i = 0; i < changed.length; i++) {
            var time = wanted_set[changed[i]];
            send (prefix + changed[i], time.to_unix ());
            sent_set[changed[i]] = time;
        }
    }

    // @id arrives with its prefix, so the service tells alarms and timers apart.
    private void send (string id, int64 time) {
        var options = new VariantDict ();
        options.insert_value ("alarm-clock", new Variant.boolean (true));
        options.insert_value ("app", new Variant.string (app_id));

        ((!) bus).call.begin (WAKEUP_NAME, WAKEUP_PATH, WAKEUP_NAME, "Set",
                              new Variant.tuple ({ new Variant.string (id),
                                                   new Variant.int64 (time),
                                                   options.end () }),
                              null, DBusCallFlags.NONE, -1, null, (obj, res) => {
            try {
                ((!) bus).call.end (res);
            } catch (Error e) {
                warning ("Cannot tell %s when to wake: %s", WAKEUP_NAME, e.message);
            }
        });
    }

    // While an alarm or a timer rings the system must not go back to sleep:
    // the wake-up holds it up for a few seconds only.
    private void update_inhibitor () {
        var wanted_now = available && (_ringing || _timer_ringing);

        if (!wanted_now) {
            // dropping the list closes the file descriptor, which releases the lock
            inhibitor = null;
            return;
        }
        if (inhibitor != null || inhibit_pending) {
            return;
        }

        inhibit_pending = true;
        ((!) bus).call_with_unix_fd_list.begin (LOGIND_NAME, LOGIND_PATH, LOGIND_MANAGER, "Inhibit",
                                                new Variant ("(ssss)", "sleep", _("Clocks"),
                                                             _ringing ? _("An alarm is ringing")
                                                                      : _("A timer is ringing"),
                                                             "block"),
                                                new VariantType ("(h)"), DBusCallFlags.NONE, -1,
                                                null, null, (obj, res) => {
            inhibit_pending = false;
            try {
                UnixFDList fds;
                ((!) bus).call_with_unix_fd_list.end (res, out fds);
                if (available && (_ringing || _timer_ringing)) {
                    inhibitor = fds;
                }
            } catch (Error e) {
                warning ("Cannot keep the system awake while an alarm or timer rings: %s", e.message);
            }
        });
    }

    private void update_hold () {
        var want = keeps_running;

        if (app == null || want == held) {
            return;
        }

        held = want;
        changed ();
        if (want) {
            ((!) app).hold ();
        } else {
            ((!) app).release ();
        }
    }
}

} // namespace Alarm
} // namespace Clocks
