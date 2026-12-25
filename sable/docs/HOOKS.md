# Hooks: SableOS Native changes to Marathon's own files

Every change to a file outside `sable/` (and outside the SableOS-only files
`NOTICE`, `BRANDING.md`, `.gitleaksignore`, `.github/README.md`, `.github/dependabot.yml`
and `.github/workflows/sable-*.yml`) is listed here. Keep each one small: a
signal, a setting, or a loader for SableOS QML. If a hook conflicts on two
syncs in a row, propose it upstream (`SYNC.md`).

| File | Change | Why | Upstreamable? | Added |
|---|---|---|---|---|
| `CMakeLists.txt` | `add_subdirectory(sable)` after `add_subdirectory(crates)` | Registers SableOS tests (`sable/CMakeLists.txt`) with CTest, so Marathon's CI runs them and `Lint_TestReachability` passes | No (SableOS only) | 2026-11-15 |
| `shell/main.cpp` | The PIN pad after a restart in SableOS's blue | The approved look | No | 2026-12-23 |
| `shell/CMakeLists.txt` | `include(sable/shell/SableShell.cmake)` after `QML_FILES`; `${SABLE_UI_RESOURCES}` in the module's `RESOURCES` | Adds SableOS's QML and the Phosphor Light font to the `MarathonOS.Shell` module | No (SableOS only) | 2026-12-23 |
| `shell/qml/MarathonShell.qml` | Swipe up or Home goes to Frames, or to the apps with nothing open; swipe right drives the Hub peek; no left-edge peek inside apps; `SableDock` in place of `MarathonBottomBar`, pushed out by the Hub page; the peek's Frames button; no wallpaper; `SableProfiles` over the home screen, and Q held for it; Phone's call rules handed to `Modem`; no sound or vibration where the rules or the profile say so; the Hub, pulled in, pushes home or the app aside; a PIN typed on the lock screen goes to the pad | The approved navigation and look | The navigation, as a setting | 2026-12-23 |
| `shell/qml/components/MarathonNavBar.qml` | `peekEnabled` with `peekStarted`, `peekMoved`, `peekEnded`; `pillOnly` | Hub peek from the bottom bar: right, or up then right | Yes: off by default | 2026-12-23 |
| `shell/qml/components/MarathonPeek.qml` | No left-edge peek inside apps; the Hub lies still and is uncovered, with no stop at the icons; `framesRequested`; no dim | The left edge belongs to the app; the approved peek | The navigation, as a setting | 2026-12-23 |
| `shell/qml/components/MarathonPageView.qml` | Grid page size; closing the Hub goes to the home page; `hubShown`; pages settle a little slower | Six apps across on the Q25; Frames as home | No | 2026-12-23 |
| `shell/qml/components/MarathonAppGrid.qml` | Columns, rows, icon size, line icons, star badge | The approved launcher | No | 2026-12-23 |
| `shell/qml/ui/MAppIcon.qml`, `NotificationIcon.qml` | `shown`: a system app's icon file becomes its line icon, the updater's mark a phone | The same icon while an app opens, on its card, in search and in the Hub | No | 2026-12-23 |
| `shell/qml/components/MarathonTaskSwitcher.qml` | Date, weather and the sound profile over the cards; square cards with a banner | Frames as home | No | 2026-12-23 |
| `shell/qml/components/TaskCard.qml` | Square card, edge line, banner without the icon | Frames as home | No | 2026-12-23 |
| `shell/qml/components/MarathonHub.qml` | Black background, no frosted wallpaper; a loader for `SableHub` over Marathon's list, which takes the trackpad; `framesRequested` | The approved Hub | No | 2026-12-23 |
| `shell/qml/components/MarathonLockScreen.qml` | No wallpaper; a loader for `SableLock` in place of the clock, the cards and the buttons | The approved look | No | 2026-12-23 |
| `shell/qml/components/MarathonPinScreen.qml` | On a square screen, larger keys and one line for the title, the dots and the message; black background | Readable on the Q25 | The key size | 2026-12-23 |
| `shell/qml/components/MarathonHomeUnlock.qml` | The same keys and line on the startup PIN pad | Readable on the Q25 | The key size | 2026-12-23 |
| `shell/qml/components/KeelAmbienceBackground.qml` | Black in place of the wallpaper, behind native apps and system sheets | The approved look | No | 2026-12-23 |
| `shell/qml/components/MarathonBootSplash.qml` | "SableOS" under the mark, on the Marathon releases that draw it as text | The startup screen is SableOS's | The name | 2026-12-23 |
| `shell/qml/components/MarathonStatusBar.qml` | The time left, on the lock screen too, the radios and the battery right; larger icons, texts and clock; the sound profile's icon | The approved look, readable on the Q25 | No | 2026-12-23 |
| `shell/qml/core/Constants.qml` | Status bar 36 and dock 56 units high, from 28 and 44 | Readable on the Q25 | No | 2026-12-23 |
| `shell/qml/core/AmbienceController.qml` | Fixed accent, dark scheme, no wallpaper | The shell's and every app's colours follow it | No | 2026-12-23 |
| `shell/qml/ui/GlyphIcon.qml` | Phosphor Light in place of Thin | The approved icon weight | No | 2026-12-23 |
| `apps/music/MusicApp.qml` | With `sable` on, its default, the first page is Sable Media's (`apps/music/sable/`); `radio`, `center`, `recordings` and `openRoute()` for it; FM recordings are kept out of the songs | Songs, FM and online radio in one app | No | 2026-12-23 |
| `apps/music/Player.qml` | `rate`, `resumeAt()`, a track's own `art`, and `ended` | Podcasts: their speed, place and picture, and an audiobook's next chapter | No | 2026-12-23 |
| `apps/music/manifest.json`, `apps/music/CMakeLists.txt` | Named Media; may talk to the radio, podcast and sound services and load logos; the icon fonts | Same | No | 2026-12-23 |
| `apps/music/tests/tst_musicapp.qml`, `tst_playlistpages.qml` | `sable: false`: they test Marathon's pages | Same | No | 2026-12-23 |
| `apps/radio/manifest.json` | Named World Radio | It is the globe of online stations; FM is in Media | No | 2026-12-23 |
| `crates/marathon-radiod/` | `recorder.rs` with `Record`, `StopRecording`, `DeleteRecording` and `recordingSince`; `PlayOnline`; US call signs from the RDS code | FM recordings; an online station that never turns into FM | Yes | 2026-12-23 |
| `apps/settings/pages/AboutPage.qml` | Names SableOS, based on Marathon OS, when os-release does | The version is SableOS's | No | 2026-12-23 |
| `apps/settings/pages/BluetoothPage.qml`, `apps/settings/tests/tst_connectivity.qml` | Named devices first, by signal, the others behind a switch; Codec in a connected device's menu, with `BluetoothCodecPage.qml` and `BluetoothCodecs.js` | Readable pairing; a choice of sound quality | Yes | 2026-12-23 |
| `crates/marathon-shell-native/src/bluetooth.rs`, `lib.rs` | `Codecs` and `SetCodec` on `Shell.Bluetooth1`, from `bluetooth_codecs.rs` | Same | Yes | 2026-12-23 |
| `apps/phone/PhoneApp.qml`, `apps/phone/CMakeLists.txt` | With `sable` on, its default, the first page is Sable Phone's (`apps/phone/sable/`, with `sable/apps/ui/` linked in); `desk` holds what its pages share | The approved Phone; blocking, speed dial and search | No | 2026-12-23 |
| `apps/phone/tests/` | `sable: false` in the suites that test Marathon's pages | Same | No | 2026-12-23 |
| `apps/messages/MessagesApp.qml`, `apps/messages/CMakeLists.txt`, `apps/messages/tests/` | With `sable` on, its default, the pages are Sable Messages' (`apps/messages/sable/`, with Phone's `CallRules.qml` and `People.js` linked in); `sable: false` in the suites that test Marathon's pages | The approved Messages; blocked senders, search that finds people, keys for everything | No | 2026-12-23 |
| `apps/CMakeLists.txt` | `add_subdirectory(contacts)` | Contacts, an app of its own on Phone's pages | No | 2026-12-23 |
| `crates/marathon-shell-native/src/modem.rs`, `contacts.rs`, `lib.rs` | A caller the rules block (`call_rules.rs`) is hung up on before it rings and logged as `blocked`; `setCallRules`, `isQuietCaller`, `isBlockedSender`; a second for the network to name a caller, only while a rule for hidden ones is on | Blocked numbers | Yes | 2026-12-23 |
| `crates/marathon-shell-native/src/audio.rs`, `notifications.rs`, `settings.rs`, `lib.rs` | What rings, sounds and vibrates follows `sound_profiles.rs`, with `calls` and `bedside` added; a silent profile no longer mutes music and alarms, and Loud leaves the volume alone; `buzzes` | Sound profiles for calls and alerts | Yes | 2026-12-23 |
| `tests/ui/stubs/MarathonOS/Shell/` | What the hooks above call, on the `Modem`, `Display`, `AudioManagerCpp` and `SettingsManagerCpp` stubs; `SableLook` stub with the look off, three SableOS types, `openSearch` on the `UIStore` stub, `weight` on the `GlyphIcon` stub | Marathon's UI suites keep testing Marathon's own shell | No (SableOS only) | 2026-12-23 |
| `shell/qml/components/MarathonSearch.qml` | Pilot is called Cosgrove | Plain names | No | 2026-12-23 |
| `crates/marathon-apps/src/apps.rs` | Pacific, Reef and Pilot are Browser, Store and Cosgrove; search still finds them by their own names | Plain names | No | 2026-12-23 |
| `apps/CMakeLists.txt` | Compass, Weather, Tasks, Reader, Print To Go, Spaces and Vault | SableOS's own apps | No | 2026-12-23 |
| `crates/marathon-shell-native/src/compass.rs`, `display.rs` | `UpChanged`: which way up the phone is held, with the heading | The Compass card leans with the phone | Yes | 2026-12-23 |
| `apps/terminal/TerminalApp.qml`, `pages/TerminalPage.qml`, `manifest.json`, `CMakeLists.txt` | Saved hosts (`apps/terminal/sable/`), a session that runs a command, the dark colours first; may use the network | Saved SSH hosts | No | 2026-12-23 |
| `crates/marathon-shell-native/src/tasks/dbus.rs` | A book or a PDF opens in Reader; files in Work open in no other app | Reader, Spaces | No | 2026-12-23 |
| `crates/marathon-shell-native/src/tasks/launch.rs`, `apps.rs`, `notifications.rs`, `session.rs`, `security.rs`, `tasks.rs`, `tasks/lifecycle.rs`, `lib.rs`, `i18n/en/` | Ask `app_rules.rs`: private and frozen apps are on no list and do not start, offline ones start without the network, a private app's notification does not say what it is; `security::check` for Vault's PIN | Vault | No | 2026-12-23 |
| `crates/marathon-shell-native/src/notifications.rs` | A paused app's notification is stored, not announced (`app_rules::paused`) | Focus and Student mode | The call in `receive` | 2026-12-24 |
| `crates/marathon-shell-native/src/apps.rs` | The grid is sorted by name, not by id (`by_name`) | An app is found by its name | Yes | 2026-12-24 |
| `crates/marathon-shell-native/src/sandbox.rs` | `work-<id>`, an app's copy, gets its data and folders from the Work space | Spaces | No | 2026-12-23 |
| `apps/notes/NotesApp.qml` | Its copy in Work keeps its notes in `WorkStore.qml`, not in the settings all apps share | Spaces | No | 2026-12-23 |
| `apps/clock/ClockApp.qml`, `CMakeLists.txt`, `tests/tst_clockapp.qml`, `tests/tst_clockactions.qml` | SableOS's pages (`apps/clock/sable/`) unless `sable` is false, as in Marathon's tests | The approved Clock; times typed on the keyboard | No | 2026-12-23 |
| `apps/calculator/CalculatorApp.qml`, `CMakeLists.txt`, `tests/tst_calculatorapp.qml`, `tests/tst_calculatorpage.qml` | SableOS's page (`apps/calculator/sable/`) unless `sable` is false, as in Marathon's tests | The approved Calculator; whole sums typed on the keyboard, and a unit converter | No | 2026-12-23 |
| `apps/files/FilesApp.qml`, `CMakeLists.txt`, `tests/tst_filesapp.qml`, `tests/stubs/MarathonOS/Files/FolderModel.qml` | SableOS's pages (`apps/files/sable/`) unless `sable` is false, as in Marathon's tests | The approved Files; a key for every action, search, and the newest files | No | 2026-12-23 |
| `crates/marathon-app-native/src/files.rs` | `find()` lists files by name in every folder below, or the newest; `get()` reads one row; places say how many items they hold | Search and Recent in Files | Yes | 2026-12-23 |
| `crates/marathon-app-native/src/music.rs` | More kinds of file count as songs | The library left out APE, WavPack, DSD and AIFF, which the phone plays | Yes | 2026-12-23 |
| `shell/main.cpp`, `shell/CMakeLists.txt`, `tools/marathon-app-runner/main.cpp`, `tools/marathon-app-runner/CMakeLists.txt` | `sable/silica/sablesilica.h` on each QML engine, and its files as resources | Plain switches, sliders, progress lines and a back arrow in place of Silica's glowing dots, without changing the Silica library | No | 2026-12-23 |
| `apps/settings/cover/SettingsCover.qml` | No battery line on a wide card | It lay under the card's buttons | Yes | 2026-12-23 |
| `crates/marathon-maild/src/oauth.rs`, `secrets.rs` | Microsoft's sign-in returns to `http://localhost`, asks for mail and for the address in two tokens, and keeps each new refresh token | Outlook sign-in could not have worked: no address, and it ended after 90 days | Yes | 2026-12-23 |
| `crates/marathon-maild/src/main.rs`, `store.rs`, `imap.rs` | POP3 accounts, in `pop.rs` and `store/pop.rs`: the incoming server's security counts 10 more for POP3 and 20 more when mail is also deleted there | Mail providers without IMAP | Yes | 2026-12-23 |
| `apps/email/EmailApp.qml`, `CMakeLists.txt`, `tests/tst_mailpages.qml`, `tst_emailapp.qml` | SableOS's pages (`apps/email/sable/`) unless `sable` is false, as in Marathon's tests; reply to all, an account by POP | The approved look and a key for every action | No | 2026-12-23 |
| `apps/camera/`: `CameraApp.qml`, `CameraPage.qml`, `capture/`, `gallery/`, `CMakeLists.txt`, `tests/run.sh`, `tests/tst_camerapage.qml` | On a square screen the picture beside a strip of buttons, `apps/camera/sable/CameraDeck.qml`, and a key for every control; keys for the last pictures; `sable: false` in Marathon's tests | The approved Camera, with Sable Camera's keys, exposure steps, held focus and exposure, and three exposures | No | 2026-12-23 |
| `apps/calendar/CalendarApp.qml`, `CMakeLists.txt`, `tests/tst_calendarapp.qml` | SableOS's pages (`apps/calendar/sable/`) unless `sable` is false, as in Marathon's tests | The approved Calendar; week and day views, an event with keys alone | No | 2026-12-23 |
| `apps/notes/NotesApp.qml`, `CMakeLists.txt`, `tests/tst_notesapp.qml`, `tests/tst_notespages.qml` | SableOS's pages (`apps/notes/sable/`) unless `sable` is false, as in Marathon's tests; a note can be started in a folder | The approved Notes; tasks ticked in the text, everything by keys | No | 2026-12-23 |
| `apps/reef/ui/shipwright-reef.qml`, `actions/ReefActions.qml`, `cover/CoverPage.qml`, `components/Texts.js`, `shipwright-reef.desktop` | Named Store, with SableOS's pages (`apps/reef/ui/sable/`) unless `sable` is false; tests in `apps/reef/tests/` | The approved Store, and a key for everything | No | 2026-12-24 |
| `shell/qml/MarathonShell.qml` | The BlackBerry key goes home, also from search, quick settings, the peek and the sound profiles | As its owner asked | No | 2026-12-24 |
| `marathon-silica/Marathon/Silica/TrackpadSteps.qml`, `qmldir`, `marathon-silica/tests/tst_trackpadlists.qml` | A page that takes the arrow keys itself, with no list, gets the trackpad's steps as those keys | Games and SableOS's own pages by trackpad | Yes | 2026-12-24 |
| `apps/camera/CameraPage.qml` | The same, while it takes pictures | The camera's keys by trackpad | With the above | 2026-12-24 |
| `shell/src/services/trackpadinput.cpp`, `apps/settings/pages/TrackpadPage.qml` | The trackpad's speed is the pointer's and the caret's too | One setting for all of it | Yes | 2026-12-24 |
| `shell/src/services/trackpadinput.*`, `shell/qml/MarathonShell.qml` | The trackpad counts as use of the phone, and the screen dims ten seconds before it goes off, not thirty | The screen went off on who only used the trackpad | The call of `userActivity` in `used()`, and `dimAdvanceMs` | 2026-12-24 |
| `shell/qml/components/MarathonLockScreen.qml` | A lock screen that is not unlocked goes off after 30 seconds, not 10, or after the screen's own time where that is shorter | Time to read it | `glanceMs` | 2026-12-24 |
| `apps/pacific/ui/qml/pages/BrowserPage.qml`, `components/AddressBar.qml`, `components/AddressSheet.qml` | SableOS's bar, menu, tabs and new tab (`apps/pacific/ui/qml/sable/`) unless `sable` is false; a key for each act while no text is typed | The approved look, and a browser for the keyboard | No | 2026-12-23 |
| `crates/marathon-shell-native/src/settings.rs`, `apps/settings/pages/SoundPage.qml` | A sound profile that comes into use puts its own tones and levels in the settings (`sound_profiles.rs`); the profile is chosen over them | A volume and a tone for each profile | No | 2026-12-23 |
| `crates/marathon-shell-native/src/tasks.rs`, `apps/settings/pages/AndroidPage.qml` | `tasks/android_idle.rs` closes Android ten minutes after the last of its apps, unless the switch keeps it | Android takes a gigabyte or more of memory while it runs | Yes | 2026-12-23 |
| `crates/marathon-shell-native/src/search.rs`, `contacts.rs`, `lib.rs`, `i18n/en/`, `shell/qml/components/MarathonSearch.qml`, `tests/ui/tst_search.qml` | Search asks `commands.rs` first; the address book is kept for it | Command: a task, note, call, text or switch typed in search | No | 2026-12-24 |
| `apps/{tasks,notes,calendar}`, `apps/email/EmailApp.qml`, `apps/pacific/ui/qml/shipwright-pacific.qml` | Routes that open a new item, an email, an address or a web search filled in | What Command opens | Email's and the browser's | 2026-12-24 |
| `shell/src/wayland/keyrouting.h`, `waylandcompositor.{h,cpp}`, `shell/CMakeLists.txt`, `tests/shell/` | `altshortcuts.{h,cpp}`: keys held with the Q25's Alt | SableOS's shortcuts | No | 2026-12-24 |
| `shell/qml/MarathonShell.qml`, `components/MarathonStatusBar.qml` | What those shortcuts do: `SableSystemMenu`, `SablePrivacyScreen`, incognito's mark | The same | No | 2026-12-24 |
| `crates/marathon-shell-native/src/clipboard.rs`, `words.rs` | `incognito`: nothing is remembered or learnt | Alt+Shift+I | Yes | 2026-12-24 |
| `crates/marathon-shell-native/src/tasks.rs`, `tasks/lifecycle.rs`, `apps/settings/pages/AndroidAppDetails.qml`, `apps/settings/tests/` | `android_size.rs`: a density for each Android app, on while it is in front | App compatibility on a square screen | Yes | 2026-12-24 |
| `crates/marathon-shell-native/src/status_led.rs`, `notifications.rs`, `apps/settings/pages/NotificationsPage.qml` | A colour for each thing the notification light shows; cyan for the battery on the Q25, whose red never lights | The Q25 shows only green, blue and cyan | Yes | 2026-12-24 |
| `shell/qml/components/MarathonQuickSettings.qml`, `MarathonStatusBar.qml`, `shell/qml/ui/MQSTile.qml`, `MQSCard.qml` | On a square screen, names a quarter larger with less beside them, short statuses, no chevrons; a SIM's number is not shown as its name; Do not disturb has its own sign, not Night's moon | Readable on the Q25 | The sizes | 2026-12-24 |
| `apps/phone/pages/ActiveCallPage.qml` | Keys for mute, speaker and the keypad | Calls without touch | Yes | 2026-12-24 |
| `shell/CMakeLists.txt` | `-fno-lto` where Qt's static library is linked | Alpine's GCC 16 refuses the bytecode of 15 | Yes | 2026-12-24 |
| `apps/CMakeLists.txt` | `add_subdirectory(games)` | Sable Games (`apps/games/`) | No | 2026-12-24 |
| `crates/marathon-shell-native/src/device.rs`, `settings.rs`, `shell/qml/MarathonShell.qml`, `shell/qml/components/FirstUseHints.qml`, `apps/settings/pages/DisplayPage.qml` | On the Q25 the navigation bar goes, once; Settings > Display brings it back. Without it the Hub is pulled in from the left edge, over apps too, and its hints are not shown | A pull down on it opened Quick Settings over apps; the phone's keys go back and home | The device's own profile, yes | 2026-12-24 |
| `shell/qml/models/FilteredAppModel.qml` | No app comes first on the app pages: all go from A to Z | An app is found by its name | No | 2026-12-24 |
| `crates/marathon-shell-native/src/notifications.rs` | `rowCount` is the rows' own number while they change | The first message in an empty Hub was not shown until the list was filtered anew | Yes | 2026-12-24 |
| `crates/marathon-davd/`, `crates/marathon-app-native/src/dav.rs`, `apps/settings/pages/AccountsPage.qml`, `AccountCalendarsPage.qml` | Google accounts, signed in through the browser; each calendar Personal, Work or not shown; repeating events on all their days | Calendars at Google, which takes no passwords | Yes | 2026-12-24 |
| `crates/pilotd/src/adapters/agenda.rs`, `intents.rs`, `apps/pilot/components/AgendaCard.qml` | The schedule comes from the synced calendars and the tasks too, with work marked and left out while Work is paused | "What's my schedule?" | In part | 2026-12-24 |
| `crates/pilotd/src/cosgrove.rs`, `pipeline.rs`, `remote.rs`, `settings.rs`, `dbus.rs`, `apps/pilot/pages/ServerPage.qml` | Open questions can go to a server the person chose, on their own network unless they say otherwise; the phone answers when it can't | Tenseven Cosgrove's servers | Yes | 2026-12-24 |
| `crates/pilotd/src/texts.rs`, `adapters/marathon.rs`, `pipeline.rs` | "Text Anna: …" makes the card without the model, and past texts are found by person or word | Texts by asking | Yes | 2026-12-24 |
| `crates/pilotd/src/weather.rs`, `intents.rs`, `pipeline.rs`, `daemon.rs` | Plain weather questions are answered with no model, and a town the model made up is left out | "What's the weather?" was answered slowly, for London | Yes | 2026-12-24 |
| `crates/pilotd/src/adapters/voice.rs`, `daemon.rs`, `dbus.rs`, `crates/marathon-app-native/src/pilot.rs`, `apps/pilot/components/HoldToTalk.qml`, `Orb.qml`, `Conversation.qml` | Listening for as long as Space is held, by `sabled listen` instead of Marathon's speech service, and the download of its model | Talking with a keyboard | In part | 2026-12-24 |
| `shell/qml/core/PinKeys.js`, `crates/marathon-shell-native/src/device.rs`, `shell/main.cpp`, `devices/device.schema.json` | `PIN_LETTERS`: which letters carry 0 to 9 comes from the device's profile | The Titan 2 prints them on other keys | Yes | 2026-12-24 |
| `shell/src/services/trackpadinput.{h,cpp}`, `shell/CMakeLists.txt`, `shell/main.cpp`, `crates/marathon-shell-native/src/device.rs`, `devices/device.schema.json`, `tests/shell/` | `TOUCH_KEYS` and `touchkeys.{h,cpp}`: keys that feel touch are the trackpad, with quick swipes while typing | The Titan 2 has no trackpad; its keys feel touch | Yes | 2026-12-24 |
| `shell/qml/MarathonShell.qml` | On such a phone, `SableWordBar` above the keys, and the room apps give it | A quick swipe up takes the word above the finger | In part | 2026-12-24 |

The hooks in `shell/qml/` all ask `SableLook` (`sable/shell/qml/SableLook.qml`):
with its `on` false the shell is Marathon's own, but for the two heights in
`Constants.qml`, which marathon-app-runner loads without `SableLook`.

## Reported upstream, no SableOS change

Findings in Marathon's own code that SableOS does not patch. Check them at
each sync; nothing to remove here when they are fixed.

| Issue | What | Where it shows here |
|---|---|---|
| [Marathon-Shell#59](https://github.com/patrickjquinn/Marathon-Shell/issues/59) | Unmaintained crates | Report step of `sable-rust-deps` in `sable-security.yml` |
| [Marathon-Shell#60](https://github.com/patrickjquinn/Marathon-Shell/issues/60) | Workflow actions pinned by tag, unpinned `archlinux:latest` | Report step of `sable-workflows` in `sable-security.yml` |
