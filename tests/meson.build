gio_unix = dependency('gio-unix-2.0', version: '>= 2.72')

# copied next to the driver: Vala names the C file after the path, and one outside this directory has no place in the build tree
wakeup_vala = fs.copyfile('../src/alarm-wakeup.vala')
wakeup_vapi = fs.copyfile('../src/config.vapi')

# same for the timer: ContentItem and Utils.time_to_hms come from the driver
# itself, whose copies would pull in GTK and extern C helpers
timer_vala = fs.copyfile('../src/timer-item.vala')
# timer-item.vala uses Math.ceil, which is in libm — the glib-only deps of
# the driver do not pull it in the way the app's GTK stack does
m_lib = meson.get_compiler('c').find_library('m', required: false)

wakeup_driver = executable(
  'wakeup-driver',
  files('wakeup-driver.vala'), wakeup_vala, wakeup_vapi,
  include_directories: config_h_dir,
  vala_args: ['--target-glib', '2.72', '--vapidir', meson.project_source_root() / 'src'],
  c_args: ['-DGETTEXT_PACKAGE="@0@"'.format(meson.project_name()), '-w'],
  dependencies: [glib, gio, gobject, gio_unix],
)

timer_driver = executable(
  'timer-driver',
  files('timer-driver.vala'), timer_vala,
  vala_args: ['--target-glib', '2.72', '--vapidir', meson.project_source_root() / 'src'],
  c_args: ['-DGETTEXT_PACKAGE="@0@"'.format(meson.project_name()), '-w'],
  dependencies: [glib, gio, gobject, gio_unix, m_lib],
)

# and for the alarm: everything alarm-item.vala needs from files with GTK in
# them is mirrored in the test
alarm_vala = fs.copyfile('../src/alarm-item.vala')

alarm_sound = executable(
  'alarm-sound',
  files('alarm-sound.vala'), alarm_vala,
  vala_args: ['--target-glib', '2.72'],
  c_args: ['-DGETTEXT_PACKAGE="@0@"'.format(meson.project_name()), '-w'],
  dependencies: [glib, gio, gobject],
)

test('alarm-sound', alarm_sound)

test(
  'undo-delete',
  executable(
    'undo-delete',
    files('undo-delete.vala'),
    fs.copyfile('../src/deleted-items.vala'),
    fs.copyfile('../src/widgets.vala'),
    vala_args: ['--target-glib', '2.72'],
    c_args: ['-DGETTEXT_PACKAGE="@0@"'.format(meson.project_name()), '-w'],
    dependencies: [glib, gio, gobject, gtk, libadwaita],
  ),
)

test_schemas = custom_target(
  'test-schemas',
  output: 'gschemas.compiled',
  command: ['glib-compile-schemas', '--targetdir', '@OUTDIR@', meson.project_build_root() / 'data'],
  build_by_default: true,
)

# the whole program without its main (), for what needs its windows
app_test = executable(
  'app-test',
  files('app-test.vala'), clocks_test_sources,
  include_directories: config_h_dir,
  vala_args: clocks_vala_args,
  c_args: clocks_c_args + clocks_vala_c_args,
  dependencies: clocks_dependencies,
)

python = find_program('python3', required: false)
if python.found()
  test(
    'timer-item',
    python,
    args: [files('timer-item.py'), timer_driver],
    timeout: 60,
  )
endif

dbus_run_session = find_program('dbus-run-session', required: false)
xvfb_run = find_program('xvfb-run', required: false)
if xvfb_run.found() and dbus_run_session.found()
  parts = {'app': '100', 'dialogs': '200', 'layout': '300'}
  if priel.found()
    parts += {'touch': '400'}
  endif
  # servers of their own, xvfb-run may choose one number twice at the same time
  foreach part, server : parts
    test(
      part,
      dbus_run_session,
      args: ['--', xvfb_run, '-a', '-n', server, '-s', '-screen 0 1280x1024x24', app_test, '-p', '/' + part],
      env: {
        'GSETTINGS_BACKEND': 'memory',
        'GSETTINGS_SCHEMA_DIR': meson.current_build_dir(),
        'GDK_BACKEND': 'x11',
        'GSK_RENDERER': 'cairo',
        'GTK_A11Y': 'none',
        'LC_ALL': 'C.UTF-8',
        'ADW_DISABLE_PORTAL': '1',
      },
      depends: test_schemas,
      timeout: 60,
    )
  endforeach

  # How many streams play, with a sound server of their own that plays into
  # nothing
  sound_parts = {
    'sound-close': '500',
    'sound-leave': '510',
    'sound-taps': '520',
    'sound-end': '530',
    'sound-alarm': '540',
    'sound-ringing': '550',
  }
  foreach part, server : sound_parts
    test(
      part,
      files('with-null-sink.sh'),
      args: [dbus_run_session, '--', xvfb_run, '-a', '-n', server, '-s', '-screen 0 1280x1024x24', app_test, '-p', '/' + part],
      env: {
        'GSETTINGS_BACKEND': 'memory',
        'GSETTINGS_SCHEMA_DIR': meson.current_build_dir(),
        'GDK_BACKEND': 'x11',
        'GSK_RENDERER': 'cairo',
        'GTK_A11Y': 'none',
        'LC_ALL': 'C.UTF-8',
        'ADW_DISABLE_PORTAL': '1',
        'CLOCKS_TEST_SOUNDS': meson.project_build_root() / 'data' / 'sounds' / 'alarms',
      },
      depends: test_schemas,
      timeout: 90,
    )
  endforeach
endif

if python.found() and dbus_run_session.found()
  test(
    'alarm-wakeup',
    dbus_run_session,
    args: ['--', python, files('alarm-wakeup.py'), wakeup_driver],
    timeout: 120,
  )
  test(
    'timer-wakeup',
    dbus_run_session,
    args: ['--', python, files('timer-wakeup.py'), wakeup_driver],
    timeout: 120,
  )
endif
