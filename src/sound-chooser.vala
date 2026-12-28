/*
 * Copyright (C) 2025  Adrien Plazas <aplazas@gnome.org>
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

[GtkTemplate (ui = "/org/gnome/clocks/ui/sound-chooser.ui")]
private class SoundChooser : Adw.NavigationPage {
    public ListModel model { get; construct; }
    public Sound silent_sound { get { return silent_row.sound; } }
    public Sound sound { get; set; }

    [GtkChild]
    private unowned SoundChooserRow silent_row;
    [GtkChild]
    private unowned Adw.PreferencesGroup sound_group;

    private Utils.Bell? bell;
    private GenericArray<unowned SoundChooserRow> rows = new GenericArray<unowned SoundChooserRow> ();
    private unowned Gtk.Window? window;
    // The dialog around this page is about to go
    private bool closed = false;

    public const string SILENT_SOUND_URI = "resource:///org/gnome/clocks/sounds/silent";

    static construct {
        typeof (SoundChooserRow).ensure ();
    }

    construct {
        notify["sound"].connect (() => {
            update ();
        });
        // Told when another page comes, and at the start of a swipe back, but
        // not when the dialog or the window closes with this page open
        hiding.connect (stop_preview);
        unmap.connect (() => {
            stop_preview ();
            if (window != null) {
                ((Gtk.Window) window).notify["is-active"].disconnect (window_changed);
                ((Gtk.Window) window).notify["suspended"].disconnect (window_changed);
                window = null;
            }
        });
        map.connect (() => {
            window = get_root () as Gtk.Window;
            if (window != null) {
                ((Gtk.Window) window).notify["is-active"].connect (window_changed);
                ((Gtk.Window) window).notify["suspended"].connect (window_changed);
            }
        });
        sound_group.bind_model (model, (item) => {
            var row = new SoundChooserRow ((Sound) item);
            row.activated.connect (row_activated);
            rows.add (row);
            update_row (row);
            return row;
        });
        update ();
    }

    // Silence, and no preview any more: the dialog closes
    public void close () {
        closed = true;
        stop_preview ();
    }

    private void stop_preview () {
        if (stop_bell ()) {
            update ();
        }
    }

    // Another app, the lock screen or a dark screen
    private void window_changed () {
        if (window == null || !((Gtk.Window) window).is_active || ((Gtk.Window) window).suspended) {
            stop_preview ();
        }
    }

    // Not from a tap that comes while the page leaves: nothing would stop it
    private bool can_preview () {
        var view = get_ancestor (typeof (Adw.NavigationView)) as Adw.NavigationView;
        return !closed && get_mapped () && (view == null || ((Adw.NavigationView) view).visible_page == this);
    }

    private void ring_bell () {
        if (sound.uri == SILENT_SOUND_URI || !can_preview ()) {
            return;
        }

        var preview = new Utils.Bell (GLib.File.new_for_uri (sound.uri));
        preview.preview_ended.connect (() => {
            bell = null;
            update ();
        });
        if (preview.preview ()) {
            bell = preview;
        }
    }

    private bool stop_bell () {
        if (bell != null) {
            ((Utils.Bell) bell).stop ();
            bell = null;
            return true;
        }
        return false;
    }

    [GtkCallback]
    private void row_activated (Adw.ActionRow row) {
        var sound_chooser_row = row as SoundChooserRow;
        var activated_sound = sound_chooser_row.sound;

        if (sound == activated_sound) {
            // Toggle ringing the already selected sound.
            if (!stop_bell ()) {
                ring_bell ();
            }
            update ();
        } else {
            freeze_notify ();
            sound = activated_sound;

            stop_bell ();
            ring_bell ();
            thaw_notify ();
        }
    }

    private void update_row (SoundChooserRow row) {
        if (row.sound == sound) {
            row.selected = true;
            row.ringing = bell != null;
        } else {
            row.selected = false;
            row.ringing = false;
        }
    }

    private void update () {
        update_row (silent_row);
        rows.foreach ((row) => update_row (row));
    }
}

} // namespace Clocks
