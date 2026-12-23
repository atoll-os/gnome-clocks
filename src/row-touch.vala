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

/* The gestures of a row in a list: a swipe towards the start deletes the
 * item, a long press opens a menu. Only built with Priel.
 *
 * Both name the item by its ID. The action never asks what a row shows, so
 * it cannot hit another item when the list changes meanwhile.
 */
public class RowTouch : Object {
    // Whether a swipe does anything
    public bool can_delete { get; set; default = true; }

    public RowTouch (Gtk.ListBoxRow row, string delete_action, string id, Menu? menu = null) {
        var action = new Priel.SwipeAction ();
        action.title = _("Delete");
        action.icon_name = "user-trash-symbolic";
        action.role = Priel.SwipeRole.DESTRUCTIVE;
        action.dismisses = true;
        action.action_name = delete_action;
        action.action_target = new Variant.string (id);
        bind_property ("can-delete", action, "enabled", SYNC_CREATE);

        var child = (Gtk.Widget) row.child;
        row.child = null;
        var swipe_bin = new Priel.SwipeBin ();
        swipe_bin.child = child;
        swipe_bin.end_action = action;

        if (menu != null) {
            var context_bin = new Priel.ContextBin ();
            context_bin.child = swipe_bin;
            context_bin.menu_model = menu;
            row.child = context_bin;
        } else {
            row.child = swipe_bin;
        }

        // Lives as long as the row
        row.set_data<RowTouch> ("clocks-row-touch", this);
    }

    public static Menu create_menu (string open_label, string open_action, string delete_action, string id) {
        var target = new Variant.string (id);
        var menu = new Menu ();

        var item = new MenuItem (open_label, null);
        item.set_action_and_target_value (open_action, target);
        menu.append_item (item);

        var section = new Menu ();
        item = new MenuItem (_("Delete"), null);
        item.set_action_and_target_value (delete_action, target);
        section.append_item (item);
        menu.append_section (null, section);

        return menu;
    }
}

} // namespace Clocks
