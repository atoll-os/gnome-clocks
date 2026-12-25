/*
 * Copyright (C) 2026  The Atoll authors
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

namespace Clocks {

/* The main menu of a narrow window: a sheet at the bottom, with rows that are
 * tall enough for fingers. Only built with Priel.
 */
namespace MenuSheet {
    // There is seldom a keyboard with a narrow window
    private const string[] LEFT_OUT = { "app.shortcuts" };

    public delegate bool IsNarrow ();

    // Opens the menu of @button in a sheet as long as @is_narrow says so
    public void use_when_narrow (Gtk.MenuButton button, string title, owned IsNarrow is_narrow) {
        var model = (MenuModel) button.menu_model;

        // GTK calls this before each opening. Without a menu the button leaves it to us.
        button.set_create_popup_func ((button) => {
            if (!is_narrow ()) {
                if (button.menu_model == null) {
                    button.menu_model = model;
                }
                return;
            }

            button.menu_model = null;
            var sheet = new Priel.MenuSheet (copy_model (model));
            sheet.title = title;
            sheet.closed.connect (() => button.popdown ());
            sheet.present (button);
        });
    }

    // The same menu without the entries that a sheet has no use for
    private Menu copy_model (MenuModel model) {
        var copy = new Menu ();

        for (var i = 0; i < model.get_n_items (); i++) {
            string? action = null;
            model.get_item_attribute (i, Menu.ATTRIBUTE_ACTION, "s", out action);
            if (action != null && (string) action in LEFT_OUT) {
                continue;
            }

            var item = new MenuItem.from_model (model, i);
            var section = model.get_item_link (i, Menu.LINK_SECTION);
            if (section != null) {
                item.set_section (copy_model ((MenuModel) section));
            }
            copy.append_item (item);
        }

        return copy;
    }
}

} // namespace Clocks
