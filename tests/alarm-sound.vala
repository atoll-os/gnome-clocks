/* Which sound an alarm rings with: always the one that is set when it rings,
 * in whatever order the alarm got its name and its sound.
 *
 * Runs the real src/alarm-item.vala. What it needs from the files that pull in
 * GTK is mirrored here: a wall clock that only this test moves, and a bell that
 * writes down what it is told to play.
 */

namespace Clocks {
    // From src/widgets.vala
    public interface ContentItem : GLib.Object {
        public abstract string? name { get; set; }
        public abstract void serialize (GLib.VariantBuilder builder);
        public virtual bool is_same (ContentItem other) { return this == other; }
    }

    // From src/application.vala
    public class Application : GLib.Application {
        public new void send_notification (string? id, GLib.Notification notification) {}
    }

    namespace Alarm.SoundModel {
        public File build_default_file () {
            return File.new_for_uri ("resource:///default.oga");
        }

        public File build_fallback_file () {
            return File.new_for_uri ("resource:///fallback.oga");
        }
    }

    namespace Utils {
        public class WallClock : Object {
            private static WallClock? instance;

            public GLib.DateTime date_time { get; set; }
            public GLib.TimeZone timezone { get; set; }

            public static WallClock get_default () {
                if (instance == null) {
                    instance = new WallClock ();
                    instance.timezone = new GLib.TimeZone.utc ();
                    instance.date_time = new GLib.DateTime.utc (2026, 1, 1, 6, 0, 0);
                }
                return instance;
            }

            public string format_time (GLib.DateTime date_time, bool seconds) {
                return date_time.format ("%H:%M");
            }
        }

        public class Weekdays {
            public enum Day { MON, TUE, WED, THU, FRI, SAT, SUN }
            public bool empty { get { return true; } }
            public bool get (Day d) { return false; }
            public string get_label () { return ""; }
            public GLib.Variant serialize () { return new GLib.Variant ("ai"); }
            public static Weekdays deserialize (GLib.Variant days) { return new Weekdays (); }
        }

        public class Bell : Object {
            public static string? playing = null;
            private File file;

            public Bell (File sound) {
                file = sound;
            }

            public void ring () {
                playing = file.get_uri ();
            }

            public void stop () {
                if (playing == file.get_uri ()) {
                    playing = null;
                }
            }
        }
    }
}

const string CHOSEN = "file:///chosen.oga";
const string OTHER = "file:///other.oga";

// Move the clock past the alarm's time, a day further for each alarm
void let_ring (Clocks.Alarm.Item alarm) {
    var clock = Clocks.Utils.WallClock.get_default ();
    alarm.reset ();
    clock.date_time = ((!) alarm.ring_time).add_seconds (1);
    assert_true (alarm.tick ());
    assert_true (alarm.state == Clocks.Alarm.Item.State.RINGING);
}

Clocks.Alarm.Item stored_alarm (string? sound_uri) {
    var builder = new VariantBuilder (new VariantType ("a{sv}"));
    builder.add ("{sv}", "name", new Variant.string ("Alarm"));
    builder.add ("{sv}", "id", new Variant.string ("id"));
    builder.add ("{sv}", "hour", new Variant.int32 (7));
    builder.add ("{sv}", "minute", new Variant.int32 (0));
    if (sound_uri != null) {
        builder.add ("{sv}", "sound_uri", new Variant.string ((!) sound_uri));
    }
    return (Clocks.Alarm.Item) Clocks.Alarm.Item.deserialize (builder.end ());
}

// The order in which the dialog's apply_to_alarm () sets them
Clocks.Alarm.Item new_alarm (string sound_uri) {
    var alarm = new Clocks.Alarm.Item ();
    alarm.name = "Alarm";
    alarm.time = { 7, 0 };
    alarm.sound_file = File.new_for_uri (sound_uri);
    return alarm;
}

void test_stored () {
    var alarm = stored_alarm (CHOSEN);
    let_ring (alarm);
    assert_cmpstr (Clocks.Utils.Bell.playing, EQ, CHOSEN);
    alarm.stop ();
    assert_null (Clocks.Utils.Bell.playing);
}

void test_stored_without_sound () {
    var alarm = stored_alarm (null);
    let_ring (alarm);
    assert_cmpstr (Clocks.Utils.Bell.playing, EQ, "resource:///fallback.oga");
    alarm.stop ();
}

void test_new () {
    var alarm = new_alarm (CHOSEN);
    let_ring (alarm);
    assert_cmpstr (Clocks.Utils.Bell.playing, EQ, CHOSEN);
    alarm.stop ();
}

void test_edited () {
    var alarm = new_alarm (CHOSEN);
    alarm.name = "Edited";
    alarm.sound_file = File.new_for_uri (OTHER);
    let_ring (alarm);
    assert_cmpstr (Clocks.Utils.Bell.playing, EQ, OTHER);
    alarm.stop ();
}

// Renamed and given another sound while it rings: it can still be stopped
void test_edited_while_ringing () {
    var alarm = new_alarm (CHOSEN);
    let_ring (alarm);
    alarm.name = "Edited";
    alarm.sound_file = File.new_for_uri (OTHER);
    alarm.stop ();
    assert_null (Clocks.Utils.Bell.playing);
}

// "Snooze" of a notification that outlived the ringing
void test_late_snooze () {
    var alarm = new_alarm (CHOSEN);
    let_ring (alarm);
    alarm.stop ();
    alarm.snooze ();
    assert_true (alarm.state == Clocks.Alarm.Item.State.READY);
    assert_false (alarm.active);
}

int main (string[] args) {
    Test.init (ref args);
    var app = new Clocks.Application ();
    GLib.Application.set_default (app);

    Test.add_func ("/alarm-sound/stored", test_stored);
    Test.add_func ("/alarm-sound/stored-without-sound", test_stored_without_sound);
    Test.add_func ("/alarm-sound/new", test_new);
    Test.add_func ("/alarm-sound/edited", test_edited);
    Test.add_func ("/alarm-sound/edited-while-ringing", test_edited_while_ringing);
    Test.add_func ("/alarm-sound/late-snooze", test_late_snooze);
    return Test.run ();
}
