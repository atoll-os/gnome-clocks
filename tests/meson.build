gio_unix = dependency('gio-unix-2.0', version: '>= 2.72')

# copied next to the driver: Vala names the C file after the path, and one outside this directory has no place in the build tree
wakeup_vala = fs.copyfile('../src/alarm-wakeup.vala')
wakeup_vapi = fs.copyfile('../src/config.vapi')

wakeup_driver = executable(
  'wakeup-driver',
  files('wakeup-driver.vala'), wakeup_vala, wakeup_vapi,
  include_directories: config_h_dir,
  vala_args: ['--target-glib', '2.72', '--vapidir', meson.project_source_root() / 'src'],
  c_args: ['-DGETTEXT_PACKAGE="@0@"'.format(meson.project_name()), '-w'],
  dependencies: [glib, gio, gobject, gio_unix],
)

python = find_program('python3', required: false)
dbus_run_session = find_program('dbus-run-session', required: false)
if python.found() and dbus_run_session.found()
  test(
    'alarm-wakeup',
    dbus_run_session,
    args: ['--', python, files('alarm-wakeup.py'), wakeup_driver],
    timeout: 120,
  )
endif
