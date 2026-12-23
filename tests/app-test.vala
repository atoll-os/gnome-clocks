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

// Opens the dialog for a new alarm, location or timer
Adw.Dialog open_dialog () {
    // The sounds are found once Clocks is installed, which does not matter here
    Test.log_set_fatal_handler ((domain, levels, message) => !message.contains ("Sound file"));
    ((Gtk.Widget) window).activate_action ("win.new", null);
    iterate (200);
    assert_nonnull (window.visible_dialog);
    return (Adw.Dialog) window.visible_dialog;
}

// Digits as they are typed on the on-screen keyboard
void type_text (Gtk.SpinButton spin_button, string text) {
    spin_button.grab_focus ();
    iterate (50);
    int start, end;
    assert_true (spin_button.get_selection_bounds (out start, out end));
    assert_cmpint (end - start, EQ, spin_button.text.char_count ());
    spin_button.get_delegate ().delete_selection ();
    for (var i = 0; i < text.length; i++) {
        var position = spin_button.get_delegate ().cursor_position;
        spin_button.get_delegate ().insert_text (text.substring (i, 1), 1, ref position);
        spin_button.get_delegate ().set_position (position);
    }
    iterate (50);
}

Gtk.SpinButton[] spin_buttons (Gtk.Widget widget) {
    Gtk.SpinButton[] found = {};
    var box = (Gtk.Widget) find<TimeChooser> (widget).child;
    for (var child = box.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child is Gtk.SpinButton && child.visible) {
            found += (Gtk.SpinButton) child;
        }
    }
    return found;
}

void test_type_alarm () {
    ((Gtk.Widget) window).activate_action ("set-page", "s", "alarm");
    var dialog = (Alarm.SetupDialog) open_dialog ();
    var fields = spin_buttons (dialog);
    assert_cmpint (fields.length, EQ, 2);
    assert_true (((Gtk.Text) fields[0].get_delegate ()).input_purpose == Gtk.InputPurpose.DIGITS);
    assert_true (fields[0].get_delegate ().has_focus);

    type_text (fields[0], "7");
    // No hour begins with 7, so the minutes are next
    assert_true (fields[1].get_delegate ().has_focus);
    type_text (fields[1], "05");
    // Without leaving the field
    var item = new Alarm.Item ();
    dialog.apply_to_alarm (item);
    assert_cmpint (item.time.hour, EQ, 7);
    assert_cmpint (item.time.minute, EQ, 5);

    type_text (fields[0], "1");
    assert_true (fields[0].get_delegate ().has_focus);
    dialog.force_close ();
    iterate (200);
}

void test_type_timer () {
    ((Gtk.Widget) window).activate_action ("set-page", "s", "timer");
    open_dialog ();
    var chooser = (TimeChooser) find<TimeChooser> (window.visible_dialog);
    var fields = spin_buttons (window.visible_dialog);
    assert_cmpint (fields.length, EQ, 3);
    // 90 minutes are an hour and a half
    type_text (fields[1], "90");
    assert_cmpint (chooser.seconds, EQ, 90 * 60);
    fields[2].grab_focus ();
    iterate (50);
    assert_cmpint (chooser.seconds, EQ, 90 * 60);
    assert_cmpint (fields[0].get_value_as_int (), EQ, 1);
    window.visible_dialog.force_close ();
    iterate (200);
}

// The dialog tells when the alarm rings
void test_ring_time_label () {
    ((Gtk.Widget) window).activate_action ("set-page", "s", "alarm");
    open_dialog ();
    var chooser = (TimeChooser) find<TimeChooser> (window.visible_dialog);
    var label = (Gtk.Label) chooser.get_next_sibling ();
    var time = new DateTime.now_local ().add_minutes (7 * 60 + 20);
    chooser.seconds = time.get_hour () * 3600 + time.get_minute () * 60;
    iterate ();
    assert_true (label.label.has_prefix ("Rings in 7 hours"));
    window.visible_dialog.force_close ();
    iterate (200);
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

    Test.add_func ("/dialogs/type-alarm", test_type_alarm);
    Test.add_func ("/dialogs/type-timer", test_type_timer);
    Test.add_func ("/dialogs/ring-time", test_ring_time_label);

    try {
        app.register ();
    } catch (Error e) {
        error ("Cannot register: %s", e.message);
    }
    app.activate ();
    ((Gtk.Settings) Gtk.Settings.get_default ()).gtk_enable_animations = false;
    window = (Clocks.Window) app.active_window;
    iterate ();

    return Test.run ();
}
