# sable/shell

SableOS Native's QML for Marathon's shell process: the Flow gesture engine, the
Hub view, Frames, the key router, the lock screen and the status bar. Marathon's
compositor (`shell/`) is used unchanged; it loads these files through the hooks
listed in `sable/docs/HOOKS.md`.

What is here now:

- `qml/`: `SableLook` (the look and navigation switches every hook asks),
  `SableDock`, `SableHomeHeader`, `SableSplat`. `SableShell.cmake` adds them to
  Marathon's `MarathonOS.Shell` module as `qml/sable/`; the `core` link keeps
  their relative imports of `shell/qml/core` true in the source tree too.
- `fonts/`: Phosphor Light (MIT, `Phosphor-LICENSE`), from
  `@phosphor-icons/web` 2.1.2.
- `tests/`: `scripts/keel-host.sh sh sable/shell/tests/run.sh`, also CTest's
  `Sable_ShellQml`.
