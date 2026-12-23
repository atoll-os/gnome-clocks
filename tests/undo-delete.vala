/* What Undo brings back after deleting: the same items, each one once.
 *
 * Runs the real src/deleted-items.vala and src/widgets.vala without a window.
 * AdwToast is no widget, its signals are emitted as the toast overlay does.
 */

class Thing : Object, Clocks.ContentItem {
    public string? name { get; set; }

    public Thing (string name) {
        Object (name: name);
    }

    public void serialize (GLib.VariantBuilder builder) {
        builder.open (new GLib.VariantType ("a{sv}"));
        builder.add ("{sv}", "name", new GLib.Variant.string ((string) name));
        builder.close ();
    }

    public bool is_same (Clocks.ContentItem other) {
        return other.name == name;
    }
}

string names (Clocks.ContentStore store) {
    var names = new StringBuilder ();
    store.foreach ((item) => names.append ((string) item.name));
    return names.str;
}

Clocks.ContentStore new_store (out Clocks.DeletedItems deleted) {
    var store = new Clocks.ContentStore ();
    foreach (unowned var name in new string[] { "a", "b", "c" }) {
        store.add (new Thing (name));
    }
    deleted = new Clocks.DeletedItems (store, (n) => "%u".printf (n));
    return store;
}

Clocks.ContentItem get (Clocks.ContentStore store, string name) {
    return (Clocks.ContentItem) store.find ((item) => item.name == name);
}

void press_undo (Adw.Toast toast) {
    toast.button_clicked ();
    toast.dismissed ();
}

void test_undo () {
    Clocks.DeletedItems deleted;
    var store = new_store (out deleted);
    var b = get (store, "b");
    var toast = deleted.delete (b);
    // Gone at once, not when the toast is
    assert_cmpstr (names (store), EQ, "ac");
    press_undo (toast);
    assert_cmpstr (names (store), EQ, "acb");
    assert_true (get (store, "b") == b);
}

// Upstream's !346 remembers one alarm only: here the first would be lost
void test_two () {
    Clocks.DeletedItems deleted;
    var store = new_store (out deleted);
    var toast = deleted.delete (get (store, "a"));
    assert_true (deleted.delete (get (store, "b")) == toast);
    assert_cmpstr (toast.title, EQ, "2");
    press_undo (toast);
    assert_cmpstr (names (store), EQ, "cab");
}

void test_dismissed () {
    Clocks.DeletedItems deleted;
    var store = new_store (out deleted);
    deleted.delete (get (store, "a")).dismissed ();
    var toast = deleted.delete (get (store, "b"));
    assert_cmpstr (toast.title, EQ, "1");
    press_undo (toast);
    assert_cmpstr (names (store), EQ, "cb");
}

// The setting was written from outside meanwhile and has the item again
void test_already_back () {
    Clocks.DeletedItems deleted;
    var store = new_store (out deleted);
    var toast = deleted.delete (get (store, "a"));
    store.add (new Thing ("a"));
    press_undo (toast);
    assert_cmpstr (names (store), EQ, "bca");
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/undo-delete/undo", test_undo);
    Test.add_func ("/undo-delete/two", test_two);
    Test.add_func ("/undo-delete/dismissed", test_dismissed);
    Test.add_func ("/undo-delete/already-back", test_already_back);
    return Test.run ();
}
