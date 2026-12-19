# wpebg

A GNOME Shell extension that shows a Wallpaper Engine wallpaper — a Steam
Workshop item of app 431960, video, scene or web — as the desktop background.

## Why inside the Shell

Wallpaper Engine has no Linux build, and the Linux reimplementations do not
reach a GNOME desktop on their own: linux-wallpaperengine and skwd-paper
draw through `wlr-layer-shell`, which Mutter does not implement, and the KDE
plugins are Plasma wallpaper plugins. So wpebg adds an effect to
`Meta.BackgroundActor` inside the compositor process, and the wallpaper is
the background itself wherever the Shell draws one: the desktop, the
workspaces in the overview, blurred panels. Mutter can still cull the
background behind windows.

## Video and scene wallpapers

Both draw through that effect (`lib/`, `gi://WpeBg`):

- **Video**: decoded by GStreamer inside the Shell, uploaded as two planes.
- **Scene**: rendered by skwd-paper with Vulkan, in its own process, so a
  scene that crashes it does not take the Shell along. Its Plasma presenter
  (`present-plasma`) hands over three slots of GPU memory with a semaphore
  each; `WpeBg.Stream` imports them into the Shell's GL context
  (`EXT_memory_object_fd`, then an EGLImage that Cogl can wrap) and
  releases a slot once a fence says the GPU is done reading it. No frame is
  copied. The protocol is internal to skwd-paper, so a release that moves
  the pin can break it; `lib/src/wpebg-skwd.c` describes what it expects.

  Scenes draw with shaders and materials from Wallpaper Engine's own
  `assets`, so the first scene download in the viewer also installs
  Wallpaper Engine (Windows build, about 700 MB to download) next to the
  SteamCMD data. If the renderer stops, the ordinary background stays and
  the journal names the scene.

One video or scene serves every monitor, cropped to each.

## Web wallpapers

`wpebg-web`, a WebKitGTK view, runs as a helper process, one per monitor,
which the Shell starts with `Meta.WaylandClient`. That lets the extension
recognise the helper's window and make it a desktop window
(`Meta.WindowType.DESKTOP`): below all windows, on every workspace, outside
the window lists and the overview. Its size is set when the window is
created, before the first configure; set later, GTK has already sized
itself to the work area.

The window itself is transparent. Each `Meta.BackgroundActor` of its monitor
gets a `Clutter.Clone` of it, sized to the actor, so the page shows wherever
the background does, the same as the effect.

The page reaches only its own item directory, through a `wpebg-item://`
scheme rather than `file://`, since Workshop pages are anyone's upload. The
page API gets the item's default properties; audio and media listeners
never fire. Links open in the browser, and only on a click.

A fullscreen window stops (`SIGSTOP`) the helper of its monitor. The window
and its last frame stay where they are, and the helper continues on
`SIGCONT`.

## Where items come from

Open **Wallpaper Workshop** from the app launcher or from the extension
preferences. It has two pages. **Discover** shows public wallpapers in a
scrolling mosaic with up to five columns, search, sorting and Steam tags. Open
the filter sidebar to pick a type (video, scene or web; any of them by
default, never Windows applications), set a minimum star rating or
resolution, or browse the tag groups. The groups for Workshop assets and
scripts are left out. Minimum resolution uses the shorter edge of the tagged image
dimensions, including portrait and ultrawide wallpapers.
Under **Curation**, filter by **Approved**, the Steam Workshop tag for
wallpapers hand-picked by the Wallpaper Engine team.
Search within larger groups. Each tag's menu has **Include**, **Exclude**,
and **Remove Filter** for an active tag. Filters update the results as you
select them.
Trending covers the past 30 days by default, with 7 days and 1 year
available in the sort menu. The viewer remembers applied filters and sorting.
Browsing requires an internet connection.

Select a wallpaper to see its uncropped image and details. **Preview** plays
a downloaded wallpaper as it really draws, at the size of the window's
monitor: the video, the page in WebKit, or the scene from skwd-paper. Other
listings get **Preview** when Steam has an animated or video preview of
them. A scene preview runs in the viewer's own process: `gi://WpeBgGtk`
imports skwd-paper's frames into a GL context of GTK's and reads each one
back into a texture, a copy per frame that is cheap at preview size.
The **+** in the header bar opens an item from a Workshop link, a
`steam://url/CommunityFilePage/` link or a bare item ID.
On x86-64,
**Download** runs Valve's SteamCMD in the background. The first download asks
for the Steam account that owns Wallpaper Engine; after a successful one, the
next downloads start straight away with it. Progress shows in the details
and on the wallpaper's card, measured from the files SteamCMD stages. Further
downloads wait in a queue. A dialog opens only when SteamCMD asks for a
password or a Steam Guard code, or wants the sign-in approved in the Steam
Mobile app. Use **Use Another Steam Account** in the Download menu to change
the account. The console output is behind the terminal button next to the
progress bar, and in **Show Log** on the toast of a failed download.
SteamCMD runs in its own network namespace, so Steam treats it as a separate
machine and does not log the desktop Steam client off.
The viewer keeps these downloads in its own data directory and offers
**Set as Wallpaper** when it finds the downloaded wallpaper, and **Delete**
for its own downloads.

**Installed** lists every item found on this computer, with the GNOME
background as **None**. Click one to make it the wallpaper. The secondary
click or a long press opens **Preview**, **Steam Workshop** and,
for the viewer's own downloads, **Delete**. Items that cannot be shown are
dimmed and say why. The page reads the libraries again whenever it is opened
or the window becomes active, so items the Steam client downloads appear on
their own.

**Steam Workshop** opens the Steam page if you prefer to subscribe there.

Workshop items need a Steam account that owns Wallpaper Engine; Steam itself
downloads them into
`steamapps/workshop/content/431960/<id>/` of a library. The preferences list
every item in every library named in `libraryfolders.vdf`, plus the app's
own `projects/defaultprojects` and `projects/myprojects` if it is installed.
Each item is a directory with a `project.json`; `type` says what it is and
`file` names the video, the page or the scene. `video`, `scene` and `web`
items can be shown; applications are listed greyed out.

Workshop content belongs to its authors. Nothing of it goes in this
repository — the setting stores only the item's path.

## The video path

    playbin (VA-API decoder, picked by rank)
      → videoconvert (passthrough for NV12)
      → appsink, NV12 in system memory
      → two textures: R8 luma, RG88 chroma
      → a Cogl snippet turning YCbCr into RGB, matrix and range from the caps

The decoder is the GPU's video engine, so decoding costs the shader cores
nothing. NV12 is 1.5 bytes a pixel to upload against RGBA's 4, and no colour
conversion runs on the CPU. Frames arrive on GStreamer's streaming thread and
only the newest is kept; the upload happens when the effect is painted, so a
culled background costs a decode and nothing else. An effect that asked for a
repaint and was not painted stops asking until something paints it again,
which keeps a covered background from making Mutter recomposite at the
video's frame rate.

Looping is a segment seek: `SEGMENT_DONE` instead of EOS, and the next pass
queued without a flush, so there is no hitch at the loop point.

The Shell's wrapper puts only core, base and good on the plugin path. The
library bakes in bad (VA decoders, parsers) and libav (software fallback) and
scans them on a worker thread, because the first scan is seconds the
compositor must not spend frozen.

Fit is cover: the video is scaled until it fills the screen, the overhang
cropped evenly. Audio is never decoded.

## Pausing

Per screen, a fullscreen window freezes that screen's copy. The decoder or
the scene renderer pauses once every screen is covered, and while the
session is locked. A scene renderer whose frames nobody draws also stops
on its own: it waits for a released slot, and only a paint releases one.

## Testing

To test the colour matrix, run a headless Shell with `--no-x11` in a
separate D-Bus session. Play a video made with
`videotestsrc pattern=smpte100` and check its primary colour bars in a
screenshot. Use `dbus-run-session --config-file=…/share/dbus-1/session.conf`
to select the session configuration explicitly.

A new typelib reaches the Shell only through `GI_TYPELIB_PATH` at login, and
a new extension only shows up after one too.
