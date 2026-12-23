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

/* Deletes items of a store and keeps a way back while a toast shows.
 *
 * An item is gone from the store at once, so what follows the store (the
 * setting, the wake-ups) never waits for the toast. Items deleted while the
 * toast still shows share it: Undo brings all of them back.
 */
public class DeletedItems : Object {
    public delegate string TitleFunc (uint n_items);

    private ContentStore store;
    private TitleFunc title_func;
    private GenericArray<ContentItem> items = new GenericArray<ContentItem> ();
    private Adw.Toast? toast = null;

    // Undo is about to add @item to the store again
    public signal void restoring (ContentItem item);

    public DeletedItems (ContentStore store, owned TitleFunc title_func) {
        this.store = store;
        this.title_func = (owned) title_func;
    }

    // Returns the toast to show. Showing one again restarts its time.
    public Adw.Toast delete (ContentItem item) {
        store.remove (item);
        items.add (item);

        if (toast == null) {
            var new_toast = new Adw.Toast ("");
            new_toast.button_label = _("_Undo");
            new_toast.priority = HIGH;
            new_toast.button_clicked.connect (undo);
            new_toast.dismissed.connect (() => {
                // Deleting for good is nothing but forgetting the items
                items = new GenericArray<ContentItem> ();
                toast = null;
            });
            toast = new_toast;
        }

        ((!) toast).title = title_func (items.length);
        return (!) toast;
    }

    private void undo () {
        var restored = items;
        items = new GenericArray<ContentItem> ();

        for (var i = 0; i < restored.length; i++) {
            var item = restored[i];
            // The item may be back already, through the setting
            if (store.find ((other) => other.is_same (item)) == null) {
                restoring (item);
                store.add (item);
            }
        }
    }
}

} // namespace Clocks
