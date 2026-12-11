/* A command line over Clocks.Alarm.Wakeup, for alarm-wakeup.py.
 *
 * Reads commands from stdin, one per line:
 *   set <id> <unix time>   an alarm waits for that time
 *   del <id>               it is gone
 *   ringing <0|1>
 *   status                 appends "status available=<b> keeps-running=<b>" to the log
 *   quit
 * Appends "resumed" to the log file (argv[1]) when the system woke up.
 */

int main (string[] args) {
    var loop = new MainLoop ();
    var log = FileStream.open (args[1], "a");
    var alarms = new HashTable<string, GLib.DateTime> (str_hash, str_equal);
    var wakeup = new Clocks.Alarm.Wakeup ("org.gnome.clocks");

    wakeup.resumed.connect (() => {
        log.printf ("resumed\n");
        log.flush ();
    });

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
            case "set":
                alarms[words[1]] = new GLib.DateTime.from_unix_utc (int64.parse (words[2]));
                wakeup.set_alarms (alarms);
                break;
            case "del":
                alarms.remove (words[1]);
                wakeup.set_alarms (alarms);
                break;
            case "ringing":
                wakeup.ringing = words[1] == "1";
                break;
            case "status":
                log.printf ("status available=%s keeps-running=%s\n", wakeup.available.to_string (),
                            wakeup.keeps_running.to_string ());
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
