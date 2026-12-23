/* A command line over Clocks.Timer.Item, for timer-item.py.
 *
 * The countdown is driven against a fake wall clock that only this driver
 * moves, so the test can advance wall time far past the deadline while the
 * monotonic clock barely moves — which is what suspend looked like to the
 * old, monotonic-based countdown.
 *
 * Reads commands from stdin, one per line:
 *   new <hours> <minutes> <seconds>   create an item on the fake clock
 *   start | pause | resume | reset
 *   extend <seconds>                  run once more after it ran out
 *   tick                              what the face does on the resumed signal
 *   advance <seconds>                 move the fake wall clock, not the monotonic one
 *   remaining                         appends "remaining <s>" to the log
 *   stored                            appends "stored <h> <m> <s>" to the log
 *   quit
 */

namespace Clocks {
    // The two members of src/widgets.vala that timer-item.vala implements;
    // the file itself cannot be copied here without pulling in GTK.
    public interface ContentItem : GLib.Object {
        public abstract string? name { get; set; }
        public abstract void serialize (GLib.VariantBuilder builder);
    }
}

namespace Utils {
    // Mirrors time_to_hms in src/utils.vala, which cannot be copied here
    // without its extern C helpers.
    public void time_to_hms (double t, out int h, out int m, out int s, out double remainder) {
        h = (int) t / 3600;
        t = t % 3600;
        m = (int) t / 60;
        t = t % 60;
        s = (int) t;
        remainder = t - s;
    }

    public string format_time_span (GLib.TimeSpan time_span, bool abbreviated) {
        return "";
    }
}

class FakeClockItem : Clocks.Timer.Item {
    public int64 fake_now;

    public FakeClockItem (int h, int m, int s, string? name) {
        Object (hours: h, minutes: m, seconds: s, name: name);
    }

    public override int64 now_us () {
        return fake_now;
    }
}

int main (string[] args) {
    var loop = new MainLoop ();
    var log = FileStream.open (args[1], "a");
    FakeClockItem? item = null;

    var input = new DataInputStream (new UnixInputStream (0, false));
    AsyncReadyCallback? next_line = null;
    next_line = (obj, res) => {
        try {
            var line = input.read_line_async.end (res);
            if (line == null) {
                loop.quit ();
                return;
            }

            var words = line.split (" ");
            switch (words[0]) {
            case "new":
                item = new FakeClockItem (int.parse (words[1]), int.parse (words[2]),
                                          int.parse (words[3]), "timer");
                item.fake_now = GLib.get_real_time ();
                item.ring.connect (() => {
                    log.printf ("ring\n");
                    log.flush ();
                });
                item.countdown_updated.connect ((h, m, s) => {
                    log.printf ("countdown %d %d %d\n", h, m, s);
                    log.flush ();
                });
                break;
            case "start":
                item.state = Clocks.Timer.Item.State.RUNNING;
                break;
            case "pause":
                item.state = Clocks.Timer.Item.State.PAUSED;
                break;
            case "resume":
                item.state = Clocks.Timer.Item.State.RUNNING;
                break;
            case "reset":
                item.state = Clocks.Timer.Item.State.STOPPED;
                break;
            case "extend":
                item.extend (int.parse (words[1]));
                break;
            case "tick":
                item.tick ();
                break;
            case "advance":
                item.fake_now += (int64) (double.parse (words[1]) * GLib.TimeSpan.SECOND);
                item.tick ();
                break;
            case "remaining":
                log.printf ("remaining %.0f\n", item.get_remaining ());
                log.flush ();
                break;
            case "stored":
                log.printf ("stored %d %d %d\n", item.get_stored_hour (),
                            item.get_stored_minute (), item.get_stored_second ());
                log.flush ();
                break;
            case "quit":
                loop.quit ();
                return;
            }
        } catch (Error e) {
            loop.quit ();
            return;
        }
        input.read_line_async.begin (Priority.DEFAULT, null, next_line);
    };
    input.read_line_async.begin (Priority.DEFAULT, null, next_line);

    loop.run ();
    return 0;
}
