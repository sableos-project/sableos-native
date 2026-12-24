# Unihertz Titan 2 backend (not started)

The next phone after the Q25 (`sable/docs/ROADMAP.md`). Nothing is built, flashed
or tested on it until its owner says so, and not before the way back to its stock
system is proven.

It will build on Serlk's mainline Linux
(MT6878, Linux 7.2, https://github.com/Serlk/titan2-tools) and on Marathon's
announced Titan 2 port. Rules already known:

- Keep Serlk's ModemManager and `mtk-ccci` plugin pair as tested; adapt
  SableOS and Marathon to it, never replace it with the Q25 package.
- Keep `t2-speechd` and its Voice Call UCM routing for call audio.
- Keep the start order `t2-modem` -> ModemManager -> `t2-speechd`.
- 1440x1440 main display; the rear display is optional.
