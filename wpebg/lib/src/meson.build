lib_sources = [
  'wpebg-source.c',
  'wpebg-player.c',
  'wpebg-skwd.c',
  'wpebg-stream.c',
  'wpebg-effect.c',
]

lib_headers = [
  'wpebg-source.h',
  'wpebg-player.h',
  'wpebg-stream.h',
  'wpebg-effect.h',
]

wpebg_lib = shared_library(
  'wpebg-' + api_version,
  lib_sources + lib_headers,
  dependencies: deps,
  c_args: ['-DWPEBG_PLUGIN_PATH="@0@"'.format(get_option('plugin_path'))],
  version: meson.project_version(),
  soversion: '0',
  install: true,
  install_dir: get_option('libdir'),
)

# Clutter-51.gir and Cogl-51.gir live in mutter's own private directory, not
# on the default search path, so point the scanner at that directory.
mutter_girdir = libmutter_dep.get_variable(pkgconfig: 'girdir')

wpebg_gir = gnome.generate_gir(
  wpebg_lib,
  sources: lib_sources + lib_headers,
  nsversion: api_version,
  namespace: 'WpeBg',
  symbol_prefix: 'wpebg',
  identifier_prefix: 'WpeBg',
  includes: ['GObject-2.0', 'Clutter-' + mutter_api_version, 'Cogl-' + mutter_api_version],
  extra_args: ['--include-uninstalled=' + mutter_girdir / 'Clutter-@0@.gir'.format(mutter_api_version)],
  dependencies: deps,
  install: true,
  install_dir_gir: get_option('datadir') / 'gir-1.0',
  install_dir_typelib: get_option('libdir') / 'girepository-1.0',
  fatal_warnings: false,
)

# The Workshop viewer's half: a GTK process, so none of Mutter.
gtk_sources = [
  'wpebg-skwd.c',
  'wpebg-gtk-scene.c',
]

gtk_headers = [
  'wpebg-gtk-scene.h',
]

wpebg_gtk_lib = shared_library(
  'wpebg-gtk-' + api_version,
  gtk_sources + gtk_headers + ['wpebg-skwd.h'],
  dependencies: gtk_deps,
  version: meson.project_version(),
  soversion: '0',
  install: true,
  install_dir: get_option('libdir'),
)

gnome.generate_gir(
  wpebg_gtk_lib,
  sources: ['wpebg-gtk-scene.c'] + gtk_headers,
  nsversion: api_version,
  namespace: 'WpeBgGtk',
  symbol_prefix: 'wpebg_gtk',
  identifier_prefix: 'WpeBgGtk',
  includes: ['Gtk-4.0'],
  dependencies: gtk_deps,
  install: true,
  install_dir_gir: get_option('datadir') / 'gir-1.0',
  install_dir_typelib: get_option('libdir') / 'girepository-1.0',
)
