/* The real application and its windows, on a display of its own and with
 * settings that are kept in memory.
 *
 * An alarm rings when it is ticked with a ring time that has just passed,
 * which is what the wall clock does once a minute.
 */

using Clocks;

Clocks.Application app;
Clocks.Window window;

void iterate (uint milliseconds = 100) {
    var done = false;
    Timeout.add (milliseconds, () => {
        done = true;
        return Source.REMOVE;
    });
    while (!done) {
        MainContext.default ().iteration (true);
    }
}

Variant stored_alarm (string id, bool rings, int[] days = {}) {
    var now = new DateTime.now_local ();
    var time = rings ? now.add_seconds (-2) : now.add_hours (2);
    var builder = new VariantBuilder (new VariantType ("a{sv}"));
    builder.add ("{sv}", "name", new Variant.string (id));
    builder.add ("{sv}", "id", new Variant.string (id));
    builder.add ("{sv}", "hour", new Variant.int32 (time.get_hour ()));
    builder.add ("{sv}", "minute", new Variant.int32 (time.get_minute ()));
    builder.add ("{sv}", "ring_time", new Variant.string (time.format_iso8601 ()));
    return builder.end ();
}

// Writes the setting as another process does, which Clocks follows
void set_alarms (Variant[] alarms) {
    var settings = new GLib.Settings ("org.gnome.clocks");
    settings.set_value ("alarms", new Variant.array (new VariantType ("a{sv}"), alarms));
    iterate ();
}

uint count_alarms () {
    return (uint) new GLib.Settings ("org.gnome.clocks").get_value ("alarms").n_children ();
}

T? find<T> (Gtk.Widget widget, string? css_class = null) {
    if (widget.get_type ().is_a (typeof (T)) && (css_class == null || widget.has_css_class (css_class))) {
        return (T) widget;
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find<T> (child, css_class);
        if (found != null) {
            return found;
        }
    }
    return null;
}

void press (string css_class) {
    var button = find<Gtk.Button> ((Gtk.Widget) window.ringing_window, css_class);
    assert_nonnull (button);
    ((Gtk.Button) button).clicked ();
    iterate ();
}

string ringing_name () {
    return (string) ((ContentItem) ((RingingWindow) window.ringing_window).current).name;
}

void let_ring () {
    Utils.WallClock.get_default ().refresh ();
    iterate ();
}

void clear () {
    set_alarms ({});
    let_ring ();
    assert_null (window.ringing_window);
}

void test_snooze () {
    set_alarms ({ stored_alarm ("a", true) });
    let_ring ();
    var alarm = (Alarm.Item) ((RingingWindow) window.ringing_window).current;
    press ("ringing-later");
    assert_null (window.ringing_window);
    assert_true (alarm.state == Alarm.Item.State.SNOOZING);
    assert_true (alarm.active);
    clear ();
}

void test_stop () {
    set_alarms ({ stored_alarm ("a", true) });
    let_ring ();
    var alarm = (Alarm.Item) ((RingingWindow) window.ringing_window).current;
    press ("ringing-stop");
    assert_null (window.ringing_window);
    assert_true (alarm.state == Alarm.Item.State.READY);
    clear ();
}

// The second must not go on ringing without a button to stop it
void test_two_alarms () {
    set_alarms ({ stored_alarm ("a", true), stored_alarm ("b", true) });
    let_ring ();
    var first = ringing_name ();
    press ("ringing-stop");
    assert_nonnull (window.ringing_window);
    assert_cmpstr (ringing_name (), NE, first);
    press ("ringing-stop");
    assert_null (window.ringing_window);
    clear ();
}

void test_close () {
    set_alarms ({ stored_alarm ("a", true) });
    let_ring ();
    var ringing = (RingingWindow) window.ringing_window;
    var alarm = (Alarm.Item) ringing.current;
    ringing.close ();
    iterate ();
    assert_null (window.ringing_window);
    assert_true (alarm.state == Alarm.Item.State.SNOOZING);
    clear ();
}

// Closed behind the ringing window, the main window keeps the alarm
void test_close_main () {
    set_alarms ({ stored_alarm ("a", true), stored_alarm ("b", false) });
    let_ring ();
    window.close ();
    iterate ();
    assert_nonnull (window.ringing_window);
    assert_true (((Alarm.Item) ((RingingWindow) window.ringing_window).current).state == Alarm.Item.State.RINGING);
    // Not stopped here: nothing would hold the hidden window any more
    window.present ();
    iterate ();
    press ("ringing-stop");
    clear ();
}

void test_delete_ringing () {
    set_alarms ({ stored_alarm ("a", true) });
    let_ring ();
    var row = find<Alarm.Row> (window);
    assert_nonnull (row);
    ((Alarm.Row) row).remove_alarm ();
    iterate ();
    assert_null (window.ringing_window);
    assert_cmpuint (count_alarms (), EQ, 0);
    clear ();
}

Clocks.Timer.Item start_timer (string name) {
    var face = (Clocks.Timer.Face) find<Clocks.Timer.Face> (window);
    var item = new Clocks.Timer.Item (0, 0, 1, name);
    face.start (item);
    return item;
}

void test_timer () {
    var item = start_timer ("tea");
    iterate (1300);
    assert_true (item.ringing);
    assert_true (Alarm.Wakeup.get_default ().timer_ringing);
    // Alarms go first
    set_alarms ({ stored_alarm ("a", true) });
    let_ring ();
    assert_cmpstr (ringing_name (), EQ, "a");
    press ("ringing-stop");
    assert_cmpstr (ringing_name (), EQ, "tea");

    press ("ringing-later");
    assert_null (window.ringing_window);
    assert_false (Alarm.Wakeup.get_default ().timer_ringing);
    assert_true (item.state == Clocks.Timer.Item.State.RUNNING);
    assert_cmpfloat (item.get_remaining (), GT, 50);
    item.state = Clocks.Timer.Item.State.STOPPED;
    clear ();
}

void test_timer_stop () {
    var item = start_timer ("eggs");
    iterate (1300);
    press ("ringing-stop");
    assert_null (window.ringing_window);
    assert_false (item.ringing);
    assert_false (Alarm.Wakeup.get_default ().timer_ringing);
}

int main (string[] args) {
    Test.init (ref args);
    // A sound that cannot be played is no failure here
    Log.set_always_fatal (LogLevelFlags.LEVEL_CRITICAL | LogLevelFlags.LEVEL_ERROR);

    app = new Clocks.Application ();
    app.flags |= ApplicationFlags.NON_UNIQUE;
    GLib.Application.set_default (app);

    Test.add_func ("/app/snooze", test_snooze);
    Test.add_func ("/app/stop", test_stop);
    Test.add_func ("/app/two-alarms", test_two_alarms);
    Test.add_func ("/app/close", test_close);
    Test.add_func ("/app/close-main", test_close_main);
    Test.add_func ("/app/delete-ringing", test_delete_ringing);
    Test.add_func ("/app/timer", test_timer);
    Test.add_func ("/app/timer-stop", test_timer_stop);

    try {
        app.register ();
    } catch (Error e) {
        error ("Cannot register: %s", e.message);
    }
    app.activate ();
    window = (Clocks.Window) app.active_window;
    iterate ();

    return Test.run ();
}
