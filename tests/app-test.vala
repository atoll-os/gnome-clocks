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

Variant stored_alarm (string id, bool rings) {
    return stored_alarm_in (id, rings ? -2 : 7200);
}

Variant stored_alarm_in (string id, int seconds) {
    var time = new DateTime.now_local ().add_seconds (seconds);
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

// Without the wake-up service only the main window keeps Clocks running, and
// with it an alarm that snoozes
void test_open_ringing () {
    set_alarms ({ stored_alarm ("a", true) });
    let_ring ();
    window.close ();
    iterate ();
    assert_false (window.visible);
    app.activate ();
    iterate ();
    assert_true (window.visible);
    assert_nonnull (window.ringing_window);
    press ("ringing-later");
    assert_true (app.active_window == window);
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

void press_undo () {
    var overlay = (Gtk.Widget) find<Adw.ToastOverlay> (window);
    // The toast comes after the content of the overlay
    var button = find<Gtk.Button> ((Gtk.Widget) overlay.get_last_child ());
    assert_nonnull (button);
    assert_cmpstr (((Gtk.Button) button).label, EQ, "_Undo");
    ((Gtk.Button) button).clicked ();
    iterate ();
}

// Undo after the ring time of a deleted alarm: it must not ring late
void check_late_undo (Alarm.Item alarm) {
    while (((DateTime) alarm.ring_time).compare (new DateTime.now_local ()) >= 0) {
        iterate ();
    }
    let_ring ();
    assert_null (window.ringing_window);

    press_undo ();
    let_ring ();
    assert_null (window.ringing_window);
    assert_true (alarm.state == Alarm.Item.State.READY);
    assert_true (alarm.active);
    assert_true (((DateTime) alarm.ring_time).difference (new DateTime.now_local ()) > 23 * TimeSpan.HOUR);
    // The setting has the new time, too
    var stored = (Alarm.Item) Alarm.Item.deserialize (
        new GLib.Settings ("org.gnome.clocks").get_value ("alarms").get_child_value (0));
    assert_true (((DateTime) stored.ring_time).equal ((DateTime) alarm.ring_time));
    clear ();
}

void test_undo_late () {
    set_alarms ({ stored_alarm_in ("a", 2) });
    var row = (Alarm.Row) find<Alarm.Row> (window);
    var alarm = row.alarm;
    row.remove_alarm ();
    check_late_undo (alarm);
}

void test_undo_late_snoozing () {
    set_alarms ({ stored_alarm ("a", true) });
    let_ring ();
    var row = (Alarm.Row) find<Alarm.Row> (window);
    var alarm = row.alarm;
    alarm.snooze_minutes = 0;
    alarm.snooze ();
    assert_true (alarm.state == Alarm.Item.State.SNOOZING);
    row.remove_alarm ();
    check_late_undo (alarm);
}

// In time, Undo leaves the ring time alone
void test_undo_in_time () {
    set_alarms ({ stored_alarm ("a", false) });
    var row = (Alarm.Row) find<Alarm.Row> (window);
    var alarm = row.alarm;
    var ring_time = (DateTime) alarm.ring_time;
    row.remove_alarm ();
    iterate ();
    press_undo ();
    assert_cmpuint (count_alarms (), EQ, 1);
    assert_true (((DateTime) alarm.ring_time).equal (ring_time));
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
    // See main ()
    Test.log_set_fatal_handler ((domain, levels, message) => !message.contains ("Sound file"));
    ((Gtk.Widget) window).activate_action ("win.new", null);
    iterate (200);
    assert_nonnull (window.visible_dialog);
    return (Adw.Dialog) window.visible_dialog;
}

// The focus moves when the window has it, which takes longer on a busy machine
void wait_for_focus (Gtk.Widget field) {
    var widget = field;
    if (field is Gtk.SpinButton) {
        widget = (Gtk.Widget) ((Gtk.SpinButton) field).get_delegate ();
    }
    for (var i = 0; i < 100 && !widget.has_focus; i++) {
        iterate (50);
    }
    assert_true (widget.has_focus);
}

#if HAVE_PRIEL
Priel.SwipeBin find_swipe (Gtk.Widget list, string name) {
    for (var row = list.get_first_child (); row != null; row = row.get_next_sibling ()) {
        if (row is Alarm.Row && ((Alarm.Row) row).alarm.name == name ||
            row is Clocks.Timer.Row && ((Clocks.Timer.Row) row).item.name == name) {
            return (Priel.SwipeBin) find<Priel.SwipeBin> (row);
        }
    }
    assert_not_reached ();
}

string[] alarm_names () {
    string[] names = {};
    var alarms = new GLib.Settings ("org.gnome.clocks").get_value ("alarms");
    for (var i = 0; i < alarms.n_children (); i++) {
        names += alarms.get_child_value (i).lookup_value ("name", null).get_string ();
    }
    return names;
}

// The list changes while a row settles: the one that was swiped goes
void test_swipe () {
    ((Gtk.Widget) window).activate_action ("set-page", "s", "alarm");
    set_alarms ({ stored_alarm ("a", false), stored_alarm ("b", false) });
    var face = (Alarm.Face) find<Alarm.Face> (window);
    var list = (Gtk.Widget) find<Gtk.ListBox> (face);

    // Keep the row while it is taken out of the list
    var swipe = find_swipe (list, "a");
    var action = (Priel.SwipeAction) swipe.end_action;
    set_alarms ({ stored_alarm ("c", false), stored_alarm ("b", false), stored_alarm ("a", false) });
    ((Gtk.Widget) window).activate_action_variant (action.action_name, action.action_target);
    iterate ();
    assert_cmpstr (string.joinv (" ", alarm_names ()), EQ, "b c");

    // The same through the row
    assert_true (find_swipe (list, "b").activate_action ("swipe.end", null));
    iterate (300);
    assert_cmpstr (string.joinv (" ", alarm_names ()), EQ, "c");

    // Twice is not another one
    ((Gtk.Widget) window).activate_action_variant (action.action_name, action.action_target);
    iterate ();
    assert_cmpstr (string.joinv (" ", alarm_names ()), EQ, "c");
    clear ();
}

// What a swipe does is in the menu as well
void test_menu () {
    set_alarms ({ stored_alarm ("a", false) });
    var row = (Gtk.Widget) find<Alarm.Row> (window);
    var swipe = (Priel.SwipeAction) ((Priel.SwipeBin) find<Priel.SwipeBin> (row)).end_action;
    var menu = (MenuModel) ((Priel.ContextBin) find<Priel.ContextBin> (row)).menu_model;
    var section = (MenuModel) menu.get_item_link (1, Menu.LINK_SECTION);
    assert_cmpstr ((string) section.get_item_attribute_value (0, Menu.ATTRIBUTE_ACTION, null), EQ, swipe.action_name);
    assert_cmpvariant (section.get_item_attribute_value (0, Menu.ATTRIBUTE_TARGET, null), swipe.action_target);
    clear ();
}

bool has_action (MenuModel model, string name) {
    for (var i = 0; i < model.get_n_items (); i++) {
        string? action = null;
        model.get_item_attribute (i, Menu.ATTRIBUTE_ACTION, "s", out action);
        var section = model.get_item_link (i, Menu.LINK_SECTION);
        if (action == name || (section != null && has_action ((MenuModel) section, name))) {
            return true;
        }
    }
    return false;
}

Gtk.Widget? find_close (Gtk.Widget widget) {
    if (widget is Gtk.Button && widget.has_css_class ("close")) {
        return widget;
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var close = find_close (child);
        if (close != null) {
            return close;
        }
    }
    return null;
}

// A sheet in a narrow window, and a popover in a wide one, also after that
void test_main_menu () {
    var button = (Gtk.MenuButton) find<Gtk.MenuButton> ((Gtk.Widget) find<HeaderBar> (window));

    window.set_default_size (360, 700);
    iterate (300);
    button.popup ();
    iterate (300);
    assert_true (window.visible_dialog is Priel.MenuSheet);
    var sheet = (Priel.MenuSheet) window.visible_dialog;
    assert_cmpstr (sheet.title, EQ, "Main Menu");
    assert_true (has_action ((MenuModel) sheet.menu_model, "win.about"));
    assert_false (has_action ((MenuModel) sheet.menu_model, "app.shortcuts"));
    // The button is large enough for a finger, but the circle in it stays small
    var close = find_close (sheet);
    assert_nonnull (close);
    assert_cmpint (close.get_first_child ().get_width (), GT, 0);
    // An icon, without the 4 px around it
    assert_cmpint (close.get_first_child ().get_width (), LE, 16);
    sheet.force_close ();
    iterate (300);
    assert_false (button.active);

    window.set_default_size (900, 700);
    iterate (300);
    button.popup ();
    iterate (300);
    assert_null (window.visible_dialog);
    assert_true (has_action ((MenuModel) button.menu_model, "app.shortcuts"));
    button.popdown ();
    iterate (300);
}

// A swipe is hard to find with a mouse: the button is there in a wide window
void test_delete_button () {
    set_alarms ({ stored_alarm ("a", false) });
    var world = (World.Face) find<World.Face> (window);
    var berlin = ((GWeather.Location) GWeather.Location.get_world ()).find_nearest_city (52.5, 13.4);
    world.add_location ((GWeather.Location) berlin);
    iterate ();
    var alarm = (Gtk.Widget) find<Alarm.Row> (window);
    var city = (Gtk.Widget) find<World.Row> (window);

    foreach (var width in new int[] { 360, 900, 360 }) {
        window.set_default_size (width, 700);
        iterate (300);
        assert_true (((Gtk.Widget) find<Gtk.Button> (alarm, "circular")).visible == (width == 900));
        assert_true (((Gtk.Widget) find<Gtk.Button> (city, "circular")).visible == (width == 900));
        // The menu is there at any width
        assert_nonnull (((Priel.ContextBin) find<Priel.ContextBin> (alarm)).menu_model);
        assert_nonnull (((Priel.ContextBin) find<Priel.ContextBin> (city)).menu_model);
    }

    window.set_default_size (900, 700);
    iterate (300);
    ((Gtk.Button) find<Gtk.Button> (city, "circular")).clicked ();
    iterate ();
    assert_null (find<World.Row> (window));
    clear ();
}

void test_swipe_running_timer () {
    ((Gtk.Widget) window).activate_action ("set-page", "s", "timer");
    var face = (Clocks.Timer.Face) find<Clocks.Timer.Face> (window);
    var item = new Clocks.Timer.Item (0, 5, 0, "tea");
    face.start (item);
    iterate ();
    var list = (Gtk.Widget) find<Gtk.ListBox> (face);
    var action = (Priel.SwipeAction) find_swipe (list, "tea").end_action;
    assert_false (action.enabled);
    item.state = Clocks.Timer.Item.State.PAUSED;
    assert_true (action.enabled);
    find_swipe (list, "tea").activate_action ("swipe.end", null);
    iterate (300);
    assert_cmpuint ((uint) new GLib.Settings ("org.gnome.clocks").get_value ("timers").n_children (), EQ, 0);
}
#endif

// Where digits are typed: the numbers of Priel's time picker, or the fields of
// spin buttons in a build without it
Gtk.Widget[] number_fields (Gtk.Widget widget) {
    Gtk.Widget[] found = {};
#if HAVE_PRIEL
    var column = find_node ((Gtk.Widget) find<TimeChooser> (widget), "time-column");
#else
    var column = ((Gtk.Widget) find<TimeChooser> (widget).child).get_first_child ();
#endif
    for (; column != null; column = column.get_next_sibling ()) {
#if HAVE_PRIEL
        if (column.visible) {
#else
        if (column is Gtk.SpinButton && column.visible) {
#endif
            found += (Gtk.Widget) column;
        }
    }
    return found;
}

#if HAVE_PRIEL
Gtk.Widget? find_node (Gtk.Widget widget, string css_name) {
    if (widget.get_css_name () == css_name) {
        return widget;
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_node (child, css_name);
        if (found != null) {
            return found;
        }
    }
    return null;
}

Gtk.IMContext input_method (Gtk.Widget field) {
    var controllers = field.observe_controllers ();
    for (var i = 0; i < controllers.get_n_items (); i++) {
        var keys = controllers.get_item (i) as Gtk.EventControllerKey;
        if (keys != null && ((Gtk.EventControllerKey) keys).get_im_context () != null) {
            return (Gtk.IMContext) ((Gtk.EventControllerKey) keys).get_im_context ();
        }
    }
    assert_not_reached ();
}
#endif

// Which keys an on-screen keyboard shows
Gtk.InputPurpose input_purpose (Gtk.Widget field) {
#if HAVE_PRIEL
    return input_method (field).input_purpose;
#else
    return ((Gtk.Text) ((Gtk.SpinButton) field).get_delegate ()).input_purpose;
#endif
}

// Digits as they are typed on the on-screen keyboard
void type_text (Gtk.Widget field, string text) {
    field.grab_focus ();
    wait_for_focus (field);
    iterate (50);
#if HAVE_PRIEL
    for (var i = 0; i < text.length; i++) {
        Signal.emit_by_name (input_method (field), "commit", text.substring (i, 1));
    }
#else
    var spin_button = (Gtk.SpinButton) field;
    int start, end;
    assert_true (spin_button.get_selection_bounds (out start, out end));
    assert_cmpint (end - start, EQ, spin_button.text.char_count ());
    spin_button.get_delegate ().delete_selection ();
    for (var i = 0; i < text.length; i++) {
        var position = spin_button.get_delegate ().cursor_position;
        spin_button.get_delegate ().insert_text (text.substring (i, 1), 1, ref position);
        spin_button.get_delegate ().set_position (position);
    }
#endif
    iterate (50);
}

void test_type_alarm () {
    ((Gtk.Widget) window).activate_action ("set-page", "s", "alarm");
    var dialog = (Alarm.SetupDialog) open_dialog ();
    var fields = number_fields (dialog);
    assert_cmpint (fields.length, EQ, 2);
    assert_true (input_purpose (fields[0]) == Gtk.InputPurpose.DIGITS);
    wait_for_focus (fields[0]);

    type_text (fields[0], "7");
    // No hour begins with 7, so the minutes are next
    wait_for_focus (fields[1]);
    type_text (fields[1], "05");
    // Without leaving the field
    var item = new Alarm.Item ();
    dialog.apply_to_alarm (item);
    assert_cmpint (item.time.hour, EQ, 7);
    assert_cmpint (item.time.minute, EQ, 5);

    type_text (fields[0], "1");
    wait_for_focus (fields[0]);
    dialog.force_close ();
    iterate (200);
}

void test_type_timer () {
    ((Gtk.Widget) window).activate_action ("set-page", "s", "timer");
    open_dialog ();
    var chooser = (TimeChooser) find<TimeChooser> (window.visible_dialog);
    var start = (Gtk.Button) find<Gtk.Button> (window.visible_dialog.child, "pill");
    assert_false (start.sensitive);
    var fields = number_fields (window.visible_dialog);
    assert_cmpint (fields.length, EQ, 3);
    // 90 minutes are an hour and a half
    type_text (fields[1], "90");
    assert_cmpint (chooser.seconds, EQ, 90 * 60);
    assert_true (start.sensitive);
    fields[2].grab_focus ();
    iterate (50);
    assert_cmpint (chooser.seconds, EQ, 90 * 60);
    type_text (fields[2], "15");
    assert_cmpint (chooser.seconds, EQ, 90 * 60 + 15);
    // Up to 99 hours
    type_text (fields[0], "99");
    assert_cmpint (chooser.seconds, EQ, 99 * 3600 + 30 * 60 + 15);
    window.visible_dialog.force_close ();
    iterate (200);
}

// The hours of the 12 hour clock, and 12 AM is midnight
void test_twelve_hours () {
    var settings = new GLib.Settings ("org.gnome.desktop.interface");
    settings.set_string ("clock-format", "12h");
    iterate ();
    ((Gtk.Widget) window).activate_action ("set-page", "s", "alarm");
    open_dialog ();
    var chooser = (TimeChooser) find<TimeChooser> (window.visible_dialog);
    var fields = number_fields (window.visible_dialog);
    chooser.seconds = 5 * 3600;
    type_text (fields[0], "12");
    assert_cmpint (chooser.seconds, EQ, 0);
    chooser.seconds = 13 * 3600 + 5 * 60;
    // From 1 PM to 9 PM
    type_text (fields[0], "9");
    assert_cmpint (chooser.seconds, EQ, 21 * 3600 + 5 * 60);

#if HAVE_PRIEL
    // The dialog follows the setting
    var half = (Gtk.Widget) find<Adw.ToggleGroup> (chooser);
    assert_true (half.visible);
    settings.set_string ("clock-format", "24h");
    iterate ();
    assert_false (half.visible);
    assert_cmpint (chooser.seconds, EQ, 21 * 3600 + 5 * 60);
    type_text (fields[0], "13");
    assert_cmpint (chooser.seconds, EQ, 13 * 3600 + 5 * 60);
#endif
    window.visible_dialog.force_close ();
    settings.reset ("clock-format");
    iterate (200);
}

// Looking at an alarm and closing the dialog with "Done" leaves its time, in
// both clocks
void test_edit_keeps_time () {
    var settings = new GLib.Settings ("org.gnome.desktop.interface");
    foreach (unowned var format in new string[] { "24h", "12h" }) {
        settings.set_string ("clock-format", format);
        iterate ();
        foreach (var minutes in new int[] { 0, 6 * 60 + 52, 12 * 60, 23 * 60 + 59 }) {
            var alarm = new Alarm.Item ();
            alarm.name = "";
            alarm.time = { minutes / 60, minutes % 60 };
            var dialog = new Alarm.SetupDialog (alarm, new GLib.ListStore (typeof (Alarm.Item)));
            dialog.present (window);
            iterate ();
            var edited = new Alarm.Item ();
            dialog.apply_to_alarm (edited);
            assert_cmpint (edited.time.hour * 60 + edited.time.minute, EQ, minutes);
            dialog.force_close ();
            iterate ();
        }
    }
    settings.reset ("clock-format");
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
    assert_true (label.label.has_prefix ("Rings in \u20687 hours"));
    window.visible_dialog.force_close ();
    iterate (200);
}

Gtk.Button? find_label (Gtk.Widget widget, string label) {
    if (widget is Gtk.Button && ((Gtk.Button) widget).label == label && widget.get_mapped ()) {
        return (Gtk.Button) widget;
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_label (child, label);
        if (found != null) {
            return found;
        }
    }
    return null;
}

// Cancel and Add or Save are in the header bar, and nowhere else
void check_words (Adw.Dialog dialog, string word) {
    var header_bar = (Gtk.Widget) find<Adw.HeaderBar> (dialog.child);
    assert_nonnull (find_label (header_bar, "_Cancel"));
    assert_nonnull (find_label (header_bar, word));
    assert_null (find<Gtk.Button> (dialog.child, "pill"));
}

void test_words () {
    window.set_default_size (360, 700);
    foreach (unowned var page in new string[] { "world", "alarm" }) {
        ((Gtk.Widget) window).activate_action ("set-page", "s", page);
        iterate (200);
        check_words (open_dialog (), "_Add");
        window.visible_dialog.force_close ();
        iterate (200);
    }

    var alarm = new Alarm.Item ();
    alarm.name = "";
    alarm.time = { 6, 52 };
    var dialog = new Alarm.SetupDialog (alarm, new GLib.ListStore (typeof (Alarm.Item)));
    dialog.present (window);
    iterate (200);
    check_words (dialog, "_Save");
    dialog.force_close ();
    iterate (200);
}

// It closed the search bar only, and left a dialog without one
void test_escape_search () {
    ((Gtk.Widget) window).activate_action ("set-page", "s", "world");
    var dialog = open_dialog ();
    var entry = (Gtk.SearchEntry) find<Gtk.SearchEntry> (dialog.child);
    entry.stop_search ();
    iterate (300);
    assert_null (window.visible_dialog);
}

// The minimum width of what is shown, in the narrow window of a phone
bool assert_fits (Gtk.Widget widget, string name) {
    int min;
    widget.measure (Gtk.Orientation.HORIZONTAL, -1, out min, null, null, null);
    if (min <= 360) {
        return true;
    }

    // Tell what is the reason
    var fits = true;
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        fits &= assert_fits (child, name + " " + child.get_css_name ());
    }
    if (fits) {
        Test.message ("%s needs %i px", name, min);
        Test.fail ();
    }
    return false;
}

// Buttons that a thumb can hit
void assert_targets (Gtk.Widget widget, string name) {
    if (!widget.get_mapped () || widget is Adw.Banner) {
        return;
    }
#if HAVE_PRIEL
    // The arrows have the stock size. The numbers do the same, and are what
    // a thumb rolls or taps.
    if (widget is Priel.TimePicker) {
        foreach (var field in number_fields (widget.parent)) {
            Graphene.Rect number;
            field.compute_bounds (field, out number);
            if (number.get_width () < 48 || number.get_height () < 48) {
                Test.message ("%s: a number of %g × %g px", name, number.get_width (), number.get_height ());
                Test.fail ();
            }
        }
        return;
    }
#endif
    if ((widget is Gtk.Button || widget is Gtk.Switch) && !(widget.parent is Gtk.MenuButton && widget.parent.parent is Gtk.Text)) {
        Graphene.Rect bounds;
        widget.compute_bounds (widget, out bounds);
        // Seven days share the width of one row
        var width = widget.parent.has_css_class ("day-picker") ? 40 : 48;
        var height = 48;
        // The height of the header bar has no room for more, and without Priel
        // its buttons have the stock size
        if (widget.get_ancestor (typeof (Adw.HeaderBar)) != null) {
#if HAVE_PRIEL
            width = height = 44;
#else
            width = height = 34;
#endif
        }
        if (bounds.get_width () < width || bounds.get_height () < height) {
            Test.message ("%s: a %s of %g × %g px", name, widget.get_type ().name (),
                          bounds.get_width (), bounds.get_height ());
            Test.fail ();
        }
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        assert_targets (child, name);
    }
}

void check_dialog (string name) {
    var dialog = open_dialog ();
    assert_fits (dialog.child, name);
    assert_targets (dialog.child, name);
    dialog.force_close ();
    iterate (200);
}

void test_narrow () {
    var settings = (Gtk.Settings) Gtk.Settings.get_default ();
    var dpi = settings.gtk_xft_dpi;
    // A phone has no buttons for windows
    settings.gtk_decoration_layout = ":";
    set_alarms ({ stored_alarm ("An alarm with a name that does not fit in a single line", false) });
    window.set_default_size (360, 700);

    foreach (var scale in new double[] { 1.0, 1.5 }) {
        settings.gtk_xft_dpi = (int) (96 * 1024 * scale);
        foreach (unowned var page in new string[] { "world", "alarm", "stopwatch", "timer" }) {
            ((Gtk.Widget) window).activate_action ("set-page", "s", page);
            iterate (200);
            var name = "%s at %g".printf (page, scale);
            assert_fits (window.content, name);
            assert_targets (window.content, name);
            if (page != "stopwatch") {
                check_dialog (name + ", dialog");
            }
        }
        var item = start_timer ("A timer with a name that does not fit in a single line");
        iterate (200);
        assert_fits (window.content, "running timer at %g".printf (scale));
        assert_targets (window.content, "running timer at %g".printf (scale));
        item.state = Clocks.Timer.Item.State.PAUSED;
        iterate (200);
        assert_targets (window.content, "paused timer at %g".printf (scale));
        item.state = Clocks.Timer.Item.State.STOPPED;
    }
    settings.gtk_xft_dpi = dpi;
    clear ();
}

#if HAVE_PRIEL
// The buttons at the ends of the header bar that is shown
void assert_header_buttons (Gtk.Widget widget, string name, int size, ref int found) {
    if (!widget.get_mapped ()) {
        return;
    }
    if (widget is Gtk.Button && widget.get_ancestor (typeof (Adw.HeaderBar)) != null
        && widget.get_ancestor (typeof (Adw.ViewSwitcher)) == null) {
        Graphene.Rect bounds;
        widget.compute_bounds (widget, out bounds);
        found++;
        if (bounds.get_height () != size) {
            Test.message ("%s: a %s of %g × %g px", name, widget.get_type ().name (),
                          bounds.get_width (), bounds.get_height ());
            Test.fail ();
        }
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        assert_header_buttons (child, name, size, ref found);
    }
}

// For a finger only while the window is narrow, also after it was wide, and
// in a dialog that is open meanwhile
void test_header_buttons () {
    ((Gtk.Widget) window).activate_action ("set-page", "s", "alarm");
    foreach (var width in new int[] { 360, 900, 360, 900, 360 }) {
        window.set_default_size (width, 700);
        iterate (300);
        var found = 0;
        assert_header_buttons (window.content, "window at %i".printf (width), width == 360 ? 44 : 34, ref found);
        assert_cmpint (found, GT, 0);
    }

    var dialog = open_dialog ();
    foreach (var width in new int[] { 360, 900, 360 }) {
        window.set_default_size (width, 700);
        iterate (300);
        var found = 0;
        assert_header_buttons (dialog.child, "dialog at %i".printf (width), width == 360 ? 44 : 34, ref found);
        assert_cmpint (found, GT, 0);
    }
    dialog.force_close ();
    iterate (200);
}
#endif

// The streams that play right now, as the sound server of the test sees them
int count_streams () {
    string output;
    int status;
    try {
        Process.spawn_command_line_sync ("pactl list sink-inputs", out output, null, out status);
        Process.check_wait_status (status);
    } catch (Error e) {
        error ("pactl: %s", e.message);
    }
    // A stream that is held is corked
    var n = 0;
    foreach (unowned string line in output.split ("\n")) {
        n += line.contains ("Corked: no") ? 1 : 0;
    }
    return n;
}

void wait_for_streams (int n) {
    for (var i = 0; i < 100 && count_streams () != n; i++) {
        iterate (50);
    }
    assert_cmpint (count_streams (), EQ, n);
}

// Soon, not when the sound is over, and long enough for a player that was
// stopped before it was ready
void assert_silent () {
    for (var i = 0; i < 15 && count_streams () != 0; i++) {
        iterate (50);
    }
    for (var i = 0; i < 10; i++) {
        iterate (150);
        assert_cmpint (count_streams (), EQ, 0);
    }
}

void all_sound_rows (Gtk.Widget widget, GenericArray<SoundChooserRow> rows) {
    if (widget is SoundChooserRow) {
        rows.add ((SoundChooserRow) widget);
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        all_sound_rows (child, rows);
    }
}

SoundChooserRow find_sound (Adw.Dialog dialog, string file) {
    var rows = new GenericArray<SoundChooserRow> ();
    all_sound_rows (dialog, rows);
    foreach (var row in rows) {
        if (row.sound.uri.has_suffix ("/" + file)) {
            return row;
        }
    }
    assert_not_reached ();
}

// See main (). GTK 4.24 unrefs a source it does not have yet when a player is
// taken apart early.
void allow_player_messages () {
    Test.log_set_fatal_handler ((domain, levels, message) => {
        return !message.contains ("Sound file") && !message.contains ("g_object_unref");
    });
}

Adw.NavigationView open_sounds () {
    ((Gtk.Widget) window).activate_action ("set-page", "s", "alarm");
    var dialog = open_dialog ();
    allow_player_messages ();
    var view = (Adw.NavigationView) find<Adw.NavigationView> (dialog);
    view.push_by_tag ("sound-chooser");
    iterate (400);
    return view;
}

Adw.Dialog preview (string file = "toys.oga") {
    open_sounds ();
    var dialog = (Adw.Dialog) window.visible_dialog;
    find_sound (dialog, file).activate ();
    wait_for_streams (1);
    return dialog;
}

void close_dialog () {
    if (window.visible_dialog != null) {
        ((Adw.Dialog) window.visible_dialog).force_close ();
    }
    iterate (300);
    clear ();
}

void test_preview_close () {
    preview ().close ();
    assert_silent ();
    // As fast as the player can be told
    open_sounds ();
    var dialog = (Adw.Dialog) window.visible_dialog;
    find_sound (dialog, "toys.oga").activate ();
    dialog.close ();
    assert_silent ();
    close_dialog ();
}

// The dialog goes from the memory, too
void test_preview_freed () {
    var freed = false;
    {
        var dialog = preview ();
        dialog.weak_ref ((object) => { freed = true; });
        dialog.close ();
    }
    for (var i = 0; i < 40 && !freed; i++) {
        iterate (50);
    }
    assert_true (freed);
    assert_silent ();
}

void test_preview_add () {
    ((Alarm.SetupDialog) preview ()).response (Alarm.SetupDialog.Response.ADD);
    assert_silent ();
    close_dialog ();
}

void test_preview_cancel () {
    ((Alarm.SetupDialog) preview ()).response (Alarm.SetupDialog.Response.CANCEL);
    assert_silent ();
    close_dialog ();
}

void test_preview_window () {
    preview ();
    window.close ();
    assert_silent ();
    window.present ();
    iterate (300);
    close_dialog ();
}

// Another window in front, as another app or the lock screen is
void test_preview_background () {
    preview ("guitar.oga");
    assert_true (window.is_active);
    var other = new Gtk.Window ();
    other.present ();
    assert_silent ();
    assert_false (window.is_active);
    other.destroy ();
    window.present ();
    iterate (300);
    close_dialog ();
}

void test_preview_back () {
    var dialog = preview ();
    var view = (Adw.NavigationView) find<Adw.NavigationView> (dialog);
    var row = find_sound (dialog, "toys.oga");
    view.pop ();
    assert_silent ();
    // From the page that has left
    row.activate ();
    assert_silent ();
    close_dialog ();
}

void test_preview_same () {
    var row = find_sound (preview (), "toys.oga");
    assert_true (row.ringing);
    row.activate ();
    assert_false (row.ringing);
    assert_silent ();
    row.activate ();
    row.activate ();
    assert_silent ();
    row.activate ();
    wait_for_streams (1);
    close_dialog ();
    assert_silent ();
}

void test_preview_many () {
    open_sounds ();
    var dialog = (Adw.Dialog) window.visible_dialog;
    string[] files = { "bird.oga", "bonfire.oga", "digitone.oga", "sonar.oga", "jolly.oga", "guitar.oga" };
    foreach (unowned string file in files) {
        find_sound (dialog, file).activate ();
        iterate (60);
        assert_cmpint (count_streams (), LE, 1);
    }
    for (var i = 0; i < 15; i++) {
        iterate (100);
        assert_cmpint (count_streams (), LE, 1);
    }
    wait_for_streams (1);
    close_dialog ();
    assert_silent ();
}

// Once, and the row tells that it is over
void test_preview_ends () {
    var row = find_sound (preview ("mystery.oga"), "mystery.oga");
    iterate (4500);
    assert_cmpint (count_streams (), EQ, 0);
    assert_false (row.ringing);
    close_dialog ();
}

// A sound of 19 seconds
void test_preview_long () {
    var row = find_sound (preview ("guitar.oga"), "guitar.oga");
    iterate (7000);
    assert_cmpint (count_streams (), EQ, 1);
    iterate (4000);
    assert_cmpint (count_streams (), EQ, 0);
    assert_false (row.ringing);
    close_dialog ();
}

// The alarm goes first, before and after
void test_preview_alarm () {
    var row = find_sound (preview ("guitar.oga"), "guitar.oga");
    set_alarms ({ stored_alarm ("a", true) });
    let_ring ();
    assert_false (row.ringing);
    iterate (1500);
    assert_cmpint (count_streams (), EQ, 1);
    row.activate ();
    assert_false (row.ringing);
    iterate (1000);
    assert_cmpint (count_streams (), EQ, 1);
    press ("ringing-stop");
    assert_silent ();
    close_dialog ();
}

// The alarm itself: it rings on, past the end of its sound, until it is told
Alarm.Item ring_alarm (uint milliseconds = 0) {
    allow_player_messages ();
    set_alarms ({ stored_alarm ("a", true) });
    let_ring ();
    if (milliseconds > 0) {
        wait_for_streams (1);
        iterate (milliseconds);
        wait_for_streams (1);
    }
    return (Alarm.Item) ((RingingWindow) window.ringing_window).current;
}

void test_alarm_stop () {
    ring_alarm ();
    press ("ringing-stop");
    assert_silent ();
    clear ();
    ring_alarm (6500);
    press ("ringing-stop");
    assert_silent ();
    clear ();
}

void test_alarm_snooze () {
    ring_alarm ();
    press ("ringing-later");
    assert_silent ();
    clear ();
    ring_alarm (4700);
    press ("ringing-later");
    assert_silent ();
    clear ();
}

void test_alarm_notification () {
    foreach (unowned string action in new string[] { "stop-alarm", "snooze-alarm" }) {
        var alarm = ring_alarm (500);
        app.activate_action (action, alarm.id);
        assert_silent ();
        clear ();
    }
}

// Changed in the dialog, switched off, deleted from outside while it rings
void test_alarm_changed () {
    var alarm = ring_alarm (500);
    var dialog = new Alarm.SetupDialog (alarm, new ListStore (typeof (Alarm.Item)));
    dialog.apply_to_alarm (alarm);
    assert_silent ();
    clear ();
    alarm = ring_alarm (500);
    alarm.active = false;
    assert_silent ();
    clear ();
    ring_alarm (500);
    set_alarms ({});
    assert_silent ();
    clear ();
}

void test_timer_silent () {
    allow_player_messages ();
    start_timer ("tea");
    iterate (1300);
    wait_for_streams (1);
    press ("ringing-stop");
    assert_silent ();
}

int main (string[] args) {
    Test.init (ref args);
    // A sound that cannot be played is no failure here, and the files are
    // found only once Clocks is installed
    Log.set_default_handler ((domain, levels, message) => {
        if (!message.contains ("Sound file")) {
            Log.default_handler (domain, levels, message);
        }
    });
    Log.set_always_fatal (LogLevelFlags.LEVEL_CRITICAL | LogLevelFlags.LEVEL_ERROR);

    // Set for the tests that play something
    Alarm.SoundModel.sounds_dir = Environment.get_variable ("CLOCKS_TEST_SOUNDS");

    app = new Clocks.Application ();
    app.flags |= ApplicationFlags.NON_UNIQUE;
    GLib.Application.set_default (app);

    Test.add_func ("/app/snooze", test_snooze);
    Test.add_func ("/app/stop", test_stop);
    Test.add_func ("/app/two-alarms", test_two_alarms);
    Test.add_func ("/app/close", test_close);
    Test.add_func ("/app/close-main", test_close_main);
    Test.add_func ("/app/open-ringing", test_open_ringing);
    Test.add_func ("/app/delete-ringing", test_delete_ringing);
    Test.add_func ("/app/undo-in-time", test_undo_in_time);
    Test.add_func ("/app/undo-late", test_undo_late);
    Test.add_func ("/app/undo-late-snoozing", test_undo_late_snoozing);
    Test.add_func ("/app/timer", test_timer);
    Test.add_func ("/app/timer-stop", test_timer_stop);

    Test.add_func ("/dialogs/type-alarm", test_type_alarm);
    Test.add_func ("/dialogs/type-timer", test_type_timer);
    Test.add_func ("/dialogs/twelve-hours", test_twelve_hours);
    Test.add_func ("/dialogs/edit-keeps-time", test_edit_keeps_time);
    Test.add_func ("/dialogs/ring-time", test_ring_time_label);
    Test.add_func ("/dialogs/words", test_words);
    Test.add_func ("/dialogs/escape-search", test_escape_search);
#if HAVE_PRIEL
    // First: the style of Priel comes with the time picker of the timer page,
    // which is there from the start, not with what a test opens
    Test.add_func ("/layout/header-buttons", test_header_buttons);
#endif
    Test.add_func ("/layout/narrow", test_narrow);
#if HAVE_PRIEL
    Test.add_func ("/touch/swipe", test_swipe);
    Test.add_func ("/touch/menu", test_menu);
    Test.add_func ("/touch/delete-button", test_delete_button);
    Test.add_func ("/touch/main-menu", test_main_menu);
    Test.add_func ("/touch/swipe-running-timer", test_swipe_running_timer);
#endif

    Test.add_func ("/sound-close/close", test_preview_close);
    Test.add_func ("/sound-close/freed", test_preview_freed);
    Test.add_func ("/sound-close/add", test_preview_add);
    Test.add_func ("/sound-close/cancel", test_preview_cancel);
    Test.add_func ("/sound-leave/window", test_preview_window);
    Test.add_func ("/sound-leave/background", test_preview_background);
    Test.add_func ("/sound-leave/back", test_preview_back);
    Test.add_func ("/sound-taps/same", test_preview_same);
    Test.add_func ("/sound-taps/many", test_preview_many);
    Test.add_func ("/sound-end/ends", test_preview_ends);
    Test.add_func ("/sound-end/long", test_preview_long);
    Test.add_func ("/sound-end/alarm", test_preview_alarm);
    Test.add_func ("/sound-alarm/stop", test_alarm_stop);
    Test.add_func ("/sound-alarm/snooze", test_alarm_snooze);
    Test.add_func ("/sound-ringing/notification", test_alarm_notification);
    Test.add_func ("/sound-ringing/changed", test_alarm_changed);
    Test.add_func ("/sound-ringing/timer", test_timer_silent);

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
