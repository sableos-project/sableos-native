# MMS

How Marathon sends and receives MMS through
[mmsd-tng](https://gitlab.com/kop316/mmsd), and the API apps and Settings use.
Status: being built (steps 1–7 and 9 below); group threads come after
one-to-one MMS works.

## Pieces

| Piece | Where | Does |
|---|---|---|
| mmsd-tng | session service `org.ofono.mms` | Fetches, stores and sends MMS over the modem's MMS bearer |
| marathon-telephonyd | `crates/marathon-telephonyd` | Messages, conversations and attachments in `messages.db`; routes a send to SMS (ModemManager) or MMS (mmsd-tng, `mms.rs`) |
| `Sms1` | `org.marathonos.Shell.Sms1` on `/org/marathonos/Shell/Sms`, bus name `org.marathonos.Telephony` | The apps' API, behind the `sms` permission, which the shell checks (`Permissions1.Admit`) |
| `Sms` | `crates/marathon-app-native/src/sms.rs` | `SMSService` in an app's QML |

## Rules

- Attachments cross the bus as file descriptors, never paths. A sandboxed
  app opens its own files and passes the descriptors; the daemon copies
  them into its store. A path from an app is never opened.
- A message that needs MMS (an attachment, or more than one recipient) is
  never sent as SMS instead. Without mmsd-tng it is stored as failed and
  `SendFailed` says why.
- Pictures are scaled down by the daemon to fit mmsd-tng's
  `TotalMaxAttachmentSize` (300 KB when mmsd-tng reports none).

## Each SIM by itself

mmsd-tng sees to one modem, and each SIM has its own. Once there is a SIM in
the phone, telephonyd therefore does MMS itself, with one SIM or two
(`picture.rs`), and mmsd-tng is told a modem number that none has, so that it
leaves them alone. It still keeps the settings that a person made:

- a picture goes by the SIM of its chat, or the one picked beside the text
  (`SendMmsFrom`), and one that arrives is fetched by the SIM it was sent to,
  whichever has mobile data, and on Wi-Fi too;
- the MMS settings are those of that SIM's own carrier (`mms::carrier`);
- `mmsc.rs` talks to the carrier over sockets bound to that SIM's bearer, with
  its own name servers, `pdu.rs` writes and reads the messages;
- a message that could not be fetched stays on the SIM's modem and is tried
  again after 1, 2, 5, 15 and 60 minutes, then every four hours, and what
  waited for a network as soon as its SIM has one (`StateChanged`). One the
  carrier no longer has shows as incomplete;
- a notice that comes over Wi-Fi calling (`WifiTexts1.Pushed`) is kept in
  `messages.db`, as no modem has it. The message shows as `waiting` in its chat
  until it is fetched;
- a SIM with no network of its own that is signed in with Wi-Fi calling fetches
  and sends over that (`Route::Internet`). `mmsc.rs` then talks through
  sable-wificalling's `Reach`, which opens a second tunnel to the carrier, to
  its APN for MMS, as the centre is reached from the carrier's network only.
  What doesn't come that way is asked for at once when the SIM has a network.

Where the network refuses a connection on the listed APN, the message goes by
the SIM's mobile data. A SIM that was chosen and is not in the phone any more
gives way to the one that is.

A modem that has data on one SIM at a time, as the Titan 2's, lends it to the
other for the message: its bearer is asked for with `apn-type` MMS.

## The MMS bearer with mmsd-tng

mmsd-tng sends and fetches only over a connected bearer on `MMS_APN`, bound
to that bearer's interface. Where the MMS APN isn't the internet one (eir's
`mms.mymeteor.ie`), or mobile data is off, there is none: mmsd-tng sends
`BearerHandlerError` 4 or 1 and holds the message. telephonyd (`bearer.rs`)
then starts root's `marathon-mms-bearer@<apn>.service`, which:

- creates a bearer on the APN through ModemManager and connects it;
- asks for IPv4 and IPv6 as mobile data does, and for IPv4 alone if that is
  refused;
- gives the bearer's interface its static IPv4 address, with no route or
  DNS and with IPv6 off, so only sockets bound to it use it.

telephonyd then calls `ProcessMessageQueue()`, and stops the unit once MMS
has been quiet for 90 s, which disconnects and deletes the bearer. A polkit
rule (`50-marathon-mms.rules`) lets the phone's user start and stop only
that unit. NetworkManager can't do this: it hides the modem's network ports.

## Storage

`messages.db` (marathon-telephonyd), migrated in place:

- `messages`: adds `status` (`sending`, `sent`, `failed`, `received`),
  `participants` (JSON array of numbers, for group threads later) and
  `mmsPath` (mmsd-tng's message object).
- `attachments`: `id`, `messageId`, `contentType`, `name`, `size`, `path`.
  Files live in `$XDG_DATA_HOME/marathon/mms/<messageId>/`, copied out of
  mmsd-tng's store when a message arrives or is sent.

## Sms1 additions

| Member | |
|---|---|
| `SendMms(as recipients, s text, a(ssh) attachments) → i` | Each attachment is (content type, file name, fd). Returns the stored message id. |
| `SendMmsFrom(as recipients, s text, a(ssh) attachments, i sim) → i` | The same by the SIM in slot 1 or 2; 0 for the chat's. |
| `OpenAttachment(i id) → h` | A read-only fd of a stored attachment. |
| `GetMessages(s conversationId)` | Each message gains `status` and `attachments` (`[{id, contentType, name, size}]`). |
| `IsMmsAvailable() → b`, signal `MmsAvailableChanged(b)` | mmsd-tng is on the bus with a service. |
| signal `MessageStatusChanged(i id, s status)` | A sent message became `sent` or `failed`. |

### MMS settings (for Settings › Mobile network › MMS)

Settings reads and changes mmsd-tng's carrier settings through Sms1, not
mmsd-tng directly, so the `sms` gate and the daemon's view of MMS stay in
one place. Callable only by the Settings app (system permission).

| Member | |
|---|---|
| `GetMmsSettings() → a{sv}` | mmsd-tng's `ViewSettings()` merged with its service's `GetProperties()`; empty when mmsd-tng is not running |
| `SetMmsSettings(a{sv})` | The modem keys go to `ChangeAllSettings()`, then `ProcessMessageQueue()` so queued messages retry; the service keys go to `SetProperty()` one by one |
| signal `MmsSettingsChanged(a{sv})` | After a change, or mmsd-tng's own `SettingsChanged(apn, mmsc, proxy)` from its auto-configuration |
| signal `MmsBearerError(u code)` | mmsd-tng's `BearerHandlerError` that telephonyd couldn't fix: 0 MMSC misconfigured, 1 no bearer active, 2 interface disconnected, 3 APN not connected, 4 no bearer on the MMS APN |

Keys (mmsd-tng's names, to verify on a device with mmsd-tng running):

| Key | Type | From | Meaning |
|---|---|---|---|
| `CarrierMMSC` | s | `org.ofono.mms.ModemManager` | The MMSC URL |
| `MMS_APN` | s | ModemManager plugin | The APN that carries MMS (may be the internet APN) |
| `CarrierMMSProxy` | s | ModemManager plugin | The MMS proxy, `"NULL"` for none |
| `DefaultModemNumber` | s | ModemManager plugin | Own number when the SIM does not report it |
| `AutoProcessOnConnection` | b | ModemManager plugin | Send the queue when mobile data comes up |
| `UseDeliveryReports` | b | `org.ofono.mms.Service` | Ask for delivery reports |
| `TotalMaxAttachmentSize` | i | Service | Carrier limit in bytes (read-only in Settings) |
| `MaxAttachments` | i | Service | Carrier limit (read-only in Settings) |

## Steps

1. Storage migration and the attachment store.
2. Incoming MMS keeps its attachments.
3. Sends that need MMS never fall back to SMS; status from mmsd-tng.
4. Sms1: `SendMms`, `OpenAttachment`, `MmsAvailable`, statuses, settings.
5. `SmsClient`: `sendMms`, `openAttachment`, `mmsAvailable`.
6. Messages: attach in the composer, statuses in the thread.
7. Messages: picture bubbles.
8. Group threads (later).
9. Messages as a share target for pictures.
