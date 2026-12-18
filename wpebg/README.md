# wpebg

A GNOME Shell extension that plays a Wallpaper Engine video wallpaper —
a Steam Workshop item of app 431960 — as the desktop background.

## Why inside the Shell

Wallpaper Engine has no Linux build, and the Linux reimplementations do not
reach a GNOME desktop: linux-wallpaperengine draws through `wlr-layer-shell`,
which Mutter does not implement, and the KDE plugin is a Plasma wallpaper
plugin. wpebg adds an effect to `Meta.BackgroundActor` inside the compositor
process. Mutter can still cull the background behind windows.

## Where items come from

Open **Wallpaper Workshop** from the app launcher or from the extension
preferences. The native Adwaita viewer shows public video wallpapers in a
scrolling mosaic with up to five columns, search, sorting and Steam tags. Open
the filter sidebar to set a minimum star rating or resolution, or browse
the tag groups. Minimum resolution uses the shorter edge of the tagged image
dimensions, including portrait and ultrawide wallpapers.
Under **Curation**, filter by **Approved**, the Steam Workshop tag for
wallpapers hand-picked by the Wallpaper Engine team.
Search within larger groups. Each tag's menu has **Include**, **Exclude**,
and **Remove Filter** for an active tag. Filters update the results as you
select them.
Trending covers the past 30 days by default, with 7 days and 1 year
available in the sort menu. The viewer remembers applied filters and sorting.
Browsing requires an internet connection.

Select a wallpaper to see its uncropped image and details. **Preview** appears
for downloaded videos and listings with animated or video previews on Steam.
For a downloaded video, **Preview on Desktop** shows it on the GNOME
background for 15 seconds. The selected wallpaper returns automatically.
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
**Set as Wallpaper** when it finds the downloaded video.

**Steam Workshop** opens the Steam page if you prefer to subscribe there.
After a Steam client download, return to the viewer or use **Refresh
downloaded wallpapers** in the header.

Workshop items need a Steam account that owns Wallpaper Engine; Steam itself
downloads them into
`steamapps/workshop/content/431960/<id>/` of a library. The preferences list
every item in every library named in `libraryfolders.vdf`, plus the app's
own `projects/defaultprojects` and `projects/myprojects` if it is installed.
Each item is a directory with a `project.json`; `type` says what it is and
`file` names the video. Only `video` items can be shown; `scene` and `web`
are listed greyed out.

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

Per screen, a fullscreen window freezes that screen's copy. The decoder
pauses once every screen is covered, and while the session is locked.

## Testing

To test the colour matrix, run a headless Shell with `--no-x11` in a
separate D-Bus session. Play a video made with
`videotestsrc pattern=smpte100` and check its primary colour bars in a
screenshot. Use `dbus-run-session --config-file=…/share/dbus-1/session.conf`
to select the session configuration explicitly.

A new typelib reaches the Shell only through `GI_TYPELIB_PATH` at login, and
a new extension only shows up after one too.
