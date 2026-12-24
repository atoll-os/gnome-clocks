/*
 * © 2013 Paolo Borelli <pborelli@gnome.org>
 * © 2019 Bilal Elmoussaoui <bilal.elmoussaoui@gnome.org> &
 *        Zander Brown <zbrown@gnome.org>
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


public enum Clocks.ButtonMode {
    NEW,
    // Like NEW, for a page that has a large button for it as well
    EMPTY,
    NONE
}

[GtkTemplate (ui = "/org/gnome/clocks/ui/header-bar.ui")]
public class Clocks.HeaderBar : Adw.Bin {
    public ButtonMode button_mode {
        get {
            return _button_mode;
        }

        set {
            _button_mode = value;
            update_new_button ();
        }
    }

    // Whether the button for a new item is at the bottom of the window instead
    public bool narrow {
        get {
            return _narrow;
        }

        set {
            _narrow = value;
            update_new_button ();
        }
    }

    public Gtk.Widget title_widget {
        get {
            return header_bar.title_widget;
        }

        set {
            header_bar.title_widget = value;
        }
    }

    public Adw.ViewStack stack { get; set; }
    public Adw.ViewSwitcherBar switcher_bar { get; set; }
    public string? new_label { get; set; }

    private ButtonMode _button_mode;
    private bool _narrow = false;

    [GtkChild]
    private unowned Adw.ViewStack start_button_stack;
    [GtkChild]
    private unowned Adw.HeaderBar header_bar;
    [GtkChild]
    private unowned Gtk.MenuButton menu_button;

#if HAVE_PRIEL
    construct {
        MenuSheet.use_when_narrow (menu_button, _("Main Menu"), () => narrow);
    }
#endif

    private void update_new_button () {
        start_button_stack.visible_child_name = narrow || button_mode == NONE ? "empty" : "new";
    }
}
