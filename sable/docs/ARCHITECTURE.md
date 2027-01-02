# SableOS Native architecture

SableOS Native changes two layers of Marathon OS, the QML inside its shell
process and the apps, and adds a few Rust services. The compositor, Marathon's
own daemons and the OS base are reused.

```text
Apps (Wayland clients)      SableOS apps (Qt, Rust) | Flatpak / native | Android (Deckard)
        | Wayland                    | session D-Bus: org.sableos.*
Shell process (Qt 6, QML)   Compositor (Marathon) | Home, Frames, Hub, Lock (SableOS)
        | session D-Bus
Rust services               sabled: one job at a time, started when asked
                            + Marathon: shell-native, telephonyd, maild, davd, radiod
        | system D-Bus, input events
Phone                       sable/device/<phone>/: kernel, boot, keys, screen, sound, image
```

## One repository, several phones

The Zinwa Q25, the Unihertz Titan 2 and the Pixel 7 are built from this
repository. What a phone needs of its own is in its folder and nowhere else:

| Folder | Phone | What it brings |
|---|---|---|
| `sable/device/common/` | All of them | Packages, fonts, sound, startup screen, Android settings |
| `sable/device/zinwa-q25/` | Zinwa Q25 | Image recipe over Marathon's release, device tree, backlight module, keys |
| `sable/device/unihertz-titan2/` | Unihertz Titan 2 | The Q25's image on Serlk's mainline Linux; owner development device, release qualification pending |
| `sable/device/pixel7/` | Pixel 7 | Its profile only; needs an on-screen keyboard layout and a tall screen |

- Stock firmware, vendor blobs and backups of a phone never go into Git.
- A kernel gets a repository of its own only when SableOS has to change it. A
  single module, such as the Q25's backlight, stays in the phone's folder.
- A phone without a keyboard is a setting of the shared shell and apps, asked
  for by what the phone has (a keyboard, a trackpad, a square screen), never by
  its name.

## Rules

- Shell QML, the shared controls, the services and the apps do not check which
  phone they run on.
- Sizes are density-independent units, never pixels: the same layout serves the
  Q25 (720x720) and the Titan 2 (1440x1440).
- Services reach hardware only through system services (ModemManager,
  NetworkManager, UPower, PipeWire). Only the shell owns windows, input focus
  and the freezing of apps.
- New D-Bus names are `org.sableos.*`; Marathon's `org.marathonos.*` are used as
  they are.
- Logic is in Rust wherever it can be, screens are in QML, and every screen can
  be used from the keyboard alone.
- Contracts shared with the Android editions live in
  [sableos-project/platform_sable](https://github.com/sableos-project/platform_sable).

## The shell

`sable/shell/qml/` is added to Marathon's shell module and reached through the
hooks in [HOOKS.md](HOOKS.md). Each hook asks `SableLook.on`; with it off, the
shell is Marathon's.

## The apps

| Kind | Where | Examples |
|---|---|---|
| SableOS's own | `apps/<app>/` | Compass, Contacts, Games, Print To Go, Reader, Spaces, Tasks, Vault, Weather |
| Marathon's engine, SableOS's pages | `apps/<app>/sable/`, on unless `sable` is false | Phone, Messages, Mail, Calendar, Camera, Notes, Files, Clock, Calculator, Media, Terminal, Photos, Maps |
| Marathon's app with SableOS parts | in its `ui/` folder | Browser (Pacific), Store (Reef) |

Marathon QML apps use the shared controls in `sable/apps/ui/` and AppRunner's sandbox.
Sable Health is an independent Rust/Qt/QML Wayland executable in
`apps/sablehealth/`, discovered through a desktop entry. Its standalone manifest
is not a shell permission grant. See [Sable Health](SABLE_HEALTH.md).

**Games** is a Rust library, `apps/games/core/`: each game has its rules, takes
keys, touches, tilt and time, and gives back a list of shapes to draw. The Qt
side only plays that list back, so a game is tested without a screen. The
pictures and the physics are in the library too; it needs no game engine.

## The Rust services

`sable/crates/sabled` is one program started for one job at a time, by D-Bus or a
timer, and gone when idle. Nothing of it stays in memory.

| Name on the session bus | Job |
|---|---|
| `org.sableos.Contacts1` | Import and merge contacts |
| `org.sableos.News1` | Headlines from RSS and Atom feeds, for Cosgrove |
| `org.sableos.Podcasts1` | Podcasts and audiobooks |
| `org.sableos.Print1` | Print To Go: a printer on the local network that keeps PDFs |
| `org.sableos.Reader1` | Books, catalogs, dictionary, notes |
| `org.sableos.Sound1` | Where sound plays, LDAC's rate, the equalizer |
| `org.sableos.Tasks1` | Tasks and reminders |
| `org.sableos.Tools1` | True north, units, weather alerts |
| `org.sableos.Work1` | Spaces: a second set of some apps in an encrypted folder |
| `org.shipwright.Pilot.Voice` | Hold Space to talk: records, and turns speech into text with whisper.cpp |

`sable/crates/sable-settings` holds the schemas of the phone settings
(`flow.toml`, `keys.toml`).

Earlier plans had separate daemons for the Hub, frames, keys and search. The
shell does these itself, which takes less memory; they come back only if a job
must go on while the shell does not run.

## How Cosgrove answers

`crates/pilotd` tries the cheapest first and stops at the first that knows:

1. The words alone (`quick.rs`, `intents.rs`, `texts.rs`): clocks, music,
   switches, sums, people, texts, the calendar, weather and news. No model.
2. A small model on the phone sorts what is left: something to do, a question, or
   something for the web.
3. Something to do is filled in by the phone's language model and shown before it
   is done.
4. A question goes to the person's own server, with the web's pages when it needs
   them. Without one, a question of fact is answered from Wikipedia or a search
   (`wiki.rs`), and sentences with names or numbers that are in neither are left
   out. Only advice, writing and talk come from the phone's model alone.

`q25-shell.sh questions` times 30 fixed questions on the phone against how long
each may take.

## From source to the phone

`q25-shell.sh update` fetches the source, cross-compiles the shell, apps and
services for arm64 in a container, puts them into a copy of Marathon's signed
root image, and installs that next to the running system. `sable/VERSION` is the
release; the image also has a build number made of the date. The kernel and the
boot loader are Marathon's.
