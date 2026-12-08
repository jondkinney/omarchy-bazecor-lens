# Bazecor Layer Lens

[Bazecor](https://github.com/Dygmalab/Bazecor)'s Layer Lens overlay in the
Omarchy bar: the window rules that make it behave like an overlay on Hyprland,
and Bazecor's own Layer Lens controls beside them.

Layer Lens draws your current keyboard layer on screen. On Wayland an
application cannot float, pin, or place its own window — those are the
compositor's to decide — so Bazecor cannot make its own overlay behave like one
no matter what it does internally. This plugin supplies the missing half.

It also carries everything in Bazecor's tray menu, so the overlay has one place
for all of its settings, and a switch that takes Bazecor's tray icon away.

![Layer Lens overlay floating above Bazecor, with the plugin's drop-down open](preview.jpg)

*The overlay up top, the plugin's switches on the right, Bazecor itself below.*

## Install

```bash
omarchy plugin add https://github.com/jondkinney/omarchy-bazecor-lens
omarchy bar move io.github.jondkinney.bazecor-lens --section right
omarchy restart shell
```

The restart matters: the service half only starts on a full shell restart,
and `rescanPlugins` alone will not bring it up.

Bazecor needs to be reachable as `bazecor` for the show/hide button. A
packaged install already is; for a local build, either link it onto your PATH
or set `bazecorCommand` in the plugin's entry in `~/.config/omarchy/shell.json`
to the binary's full path.

## Remove

```bash
omarchy plugin remove io.github.jondkinney.bazecor-lens
omarchy restart shell
```

That takes the plugin and its bar entry with it. Nothing is left behind
elsewhere: the plugin never writes to your Hyprland config, and its window
rules are applied at runtime, so they are gone the moment the shell stops.
If you installed the optional launcher entry, remove that too:

```bash
rm ~/.local/share/applications/omarchy-bazecor-lens.desktop
```

## What it does

The drop-down has two halves. The lower one is the overlay's window, which is
this plugin's own work:

| Setting | Default | Effect |
|---|---|---|
| Keep the overlay floating | on | Stops the overlay being tiled into your layout |
| Overlay follows you across workspaces | on | Pins it, so it is visible wherever you are |
| Border in your theme colour | on | Themed border while focused, none when not |
| Keep the Bazecor window on its own workspace | on | Only the overlay follows you |
| Leave keyboard focus where it is | on | The overlay no longer takes your typing each time it appears |
| No title bar on the overlay | on | Leaves off the bar Omarchy puts on floating windows |
| No blur behind the overlay | on | What is under the overlay stays as sharp as its opacity allows |

All seven are switches in the bar drop-down; the defaults above are what most
people will want.

The upper half is Bazecor's own Layer Lens settings, the ones in its tray menu.
They are Bazecor's to keep: the plugin asks the running Bazecor to change them
and shows what Bazecor has saved, so they stay in step with Bazecor's
Preferences and its tray menu.

| Control | What it does |
|---|---|
| Show / Hide the overlay | The same as the Lens key or "Toggle Layer Lens" |
| Resize Mode | Lets you move and resize the overlay |
| Show on layer change | Brings the overlay up while a layer is held |
| Display time | How long a layer change keeps it up, 1 to 10 seconds |
| Opacity | 10% to 100% |
| Tray icon | Whether Bazecor keeps its own icon and menu in the tray |
| Open Bazecor | Brings up Bazecor's window, starting Bazecor if need be |
| Quit Bazecor | Quits the running Bazecor |

When Bazecor is not running, that half is a single "Start Bazecor" button. The
window settings work either way.

### Doing without Bazecor's tray icon

With all of the above in the drop-down, the tray icon has nothing left that is
only there, and the "Tray icon" switch turns it off. Bazecor takes the icon
away itself, keeps running, and remembers the choice. Opening Bazecor again,
from here or from the app launcher, brings its window up as before. The switch
is greyed out while Bazecor is not set to keep running in the background,
because it has no tray icon then.

This is done in Bazecor, not by hiding the icon in Omarchy's tray, for a
reason. Omarchy's tray knows an icon by the name it registers under, and
Bazecor's is `chrome_status_icon_1`. That name comes from Chromium, and Bazecor
cannot change it on the Electron it ships with (34); from Electron 41 the app's
name is used instead. Google Chrome and every app on an older Electron register
under the same name, so hiding Bazecor's icon there hides theirs too.

## Using it

The bar icon dims while the overlay is hidden.

| Action | Effect |
|---|---|
| Left click | Open the drop-down |
| Right click | Toggle the overlay without opening anything, or start Bazecor if it is not running |

Everything the drop-down asks of Bazecor is a launch of `bazecor` with one
flag, which reaches the running app through its single-instance lock — the only
route in on Wayland, where a global shortcut registered by an application never
fires. Point `bazecorCommand` at your binary if Bazecor is not on `PATH`.

| Flag | Used for |
|---|---|
| `--toggle-lens` | Show / Hide the overlay |
| `--lens-resize-mode=on\|off` | Resize Mode |
| `--lens-auto-show=on\|off` | Show on layer change |
| `--lens-display-time=<seconds>` | Display time |
| `--lens-opacity=<percent>` | Opacity |
| `--tray-icon=on\|off` | Tray icon |
| `--quit` | Quit Bazecor |

A flag is only ever sent to a Bazecor that is running, and only if that Bazecor
is seen to have it (see [Requires](#requires)). Whether one is running comes
from the lock Bazecor holds in its data directory, `~/.config/Bazecor`, and the
settings shown come from `config.json` beside it, which the plugin reads and
never writes. A Bazecor that keeps its data somewhere else, a Flatpak for one,
is not seen by either.

## Launcher entry (optional)

The bar icon and the app launcher are separate mechanisms, and installing a
plugin never touches `.desktop` files — so link this one yourself if you want
Layer Lens in the launcher as well as the bar:

```bash
cp ~/.config/omarchy/plugins/io.github.jondkinney.bazecor-lens/omarchy-bazecor-lens.desktop \
   ~/.local/share/applications/
update-desktop-database ~/.local/share/applications
```

Launching it toggles the overlay; its "Layer Lens settings" action opens the
drop-down. Remove it again with:

```bash
rm ~/.local/share/applications/omarchy-bazecor-lens.desktop
```

`Exec` runs `bazecor` through a login shell, so a Bazecor that lives on your
`PATH` only via `~/.profile` (a local build linked into `~/.local/bin`, say) is
still found — a plain `bash -c` inherits the session `PATH`, which typically
has no `~/.local/bin` in it.

## Notes

Rules are applied at runtime rather than written into your Hyprland config, so
nothing here edits files you own. They are re-applied after a config reload —
which is also when a theme change is picked up, so the border colour follows
`omarchy theme set` on its own.

Window rules normally only take effect when a window maps, so each pass also
brings any already-open Bazecor window into line. Toggling a setting takes
effect immediately, without restarting Bazecor.

The overlay is matched on its exact window title, `Dygma Lens`, and the
configurator on `Bazecor`. Both share the `Bazecor` window class, which is why
neither rule matches on class alone.

## Requires

Hyprland 0.55+ (for the Lua configuration API), and a build of Bazecor that
works on Wayland.

Every flag above is part of the pull request below, from commit `1ee1ff90`
on, and so is in the build `install-bazecor.sh` fetches. A build from before a
flag existed takes it for an ordinary second launch and brings up its main
window instead.

So the drop-down looks at the Bazecor that is running before it offers
anything. The flags a build reads are spelled out in its main script, which a
packaged Bazecor keeps unpacked beside its program, and the plugin reads that
file to see which are there:

| The running Bazecor has | The drop-down offers |
|---|---|
| Every flag | Everything |
| `--toggle-lens` and no more, which is the build the installer fetched before plugin 1.1.0 | Show/hide, the window settings, and a line saying how to update |
| None of them, which is every official release so far | The window settings |

Where that script cannot be found, a development run for one, everything is
offered.

### You need my build of Bazecor, for now

Layer Lens does not really work on Wayland in released Bazecor. The overlay
cannot be resized, the Lens key needs several presses before the overlay
appears, and once the overlay window is gone neither the key nor the tray item
brings it back. Those are all fixed in a pull request that is open upstream:

**https://github.com/Dygmalab/Bazecor/pull/1142**

Until that lands, install the build this plugin was tested against:

```bash
./install-bazecor.sh
```

That is `v1.13.0-wayland.1`: Bazecor 1.13.0 with the pull request on top.

The version and its SHA-256 are pinned in the installer in this
repository, so what you end up running is fixed by a file you can read here
rather than by whatever a release currently points at. The download is checked
against that digest and refused outright if it does not match, before the file
is ever made executable. Every redirect is checked before the next request and
may only use HTTPS on GitHub's release hosts. Downloads and local copies have a
256 MiB ceiling. Already have the AppImage? Pass it as an argument: it is opened
without following a final symlink, copied once through that held descriptor,
and the exact staged inode is verified against the same digest before it is
published.

It installs to `~/.local/share/bazecor/Bazecor.AppImage`, symlinks it as
`~/.local/bin/bazecor` — which is what this plugin's show/hide button runs —
and writes `~/.local/share/applications/bazecor.desktop`. An AppImage does none
of that for itself. It prints that list when it finishes, along with the one
line that undoes all of it.

To run the AppImage yourself instead, set `bazecorCommand` to its full path in
this plugin's entry in `~/.config/omarchy/shell.json`, or the show/hide button
will tell you it cannot find Bazecor. That setting takes one executable name or
absolute path; anything else is refused rather than run.

Layer Lens needs read access to the keyboard over HID. Bazecor offers to
install the udev rules for you the first time it starts and cannot reach the
board; accept, and replug the keyboard.

Prefer to build it yourself? Bazecor's own README covers the build, and the
release notes name the exact commit the AppImage was built from.

Once the PR is merged, any release containing it will do and none of this is
needed — the plugin does not care how Bazecor got there.

### Updating from the earlier build

Up to version 1.0.0 the installer fetched `v1.10.0-wayland.1`, which has
`--toggle-lens` and none of the flags the drop-down's settings need. Updating
the plugin does not replace it, because the plugin never installs anything by
itself. Run the installer again, then quit Bazecor from its tray menu and
start it again:

```bash
~/.config/omarchy/plugins/io.github.jondkinney.bazecor-lens/install-bazecor.sh
```

The new AppImage goes in over the old one. A Bazecor that is running keeps
running the build it was started from until it is quit, and the drop-down goes
by that one.

One thing does not carry over. The earlier build treated a very short hold of
the Lens key as a tap, because the keyboard sometimes reports a press that
way. Dygma would rather fix that in the firmware, so it was taken out of the
pull request and is not in this build.
