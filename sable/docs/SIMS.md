# How a SIM is chosen

One set of rules says which SIM something goes by and whether a SIM has
service. They are in `crates/marathon-rt/src/sims.rs`, and the shell and
marathon-telephonyd both use them. Settings, Phone, Messages and the status bar
show what those two say and decide nothing about it themselves.

## A SIM's service

Each SIM has one `service`, worked out in one place (`sims::service`):

| `service` | Calls and texts | Pictures | Settings says |
|---|---|---|---|
| `off` | no | no | Off |
| `mobile` | by its own network | yes | LTE, 5G |
| `wifi` | over Wi-Fi | only if it is `registered` too | Wi-Fi calling |
| `sim` | over the other SIM's data | only if it is `registered` too | Calls over the other SIM's data |
| `connecting`, `failed` | not yet | no | Connecting, Couldn't connect |
| `none` | no | no | Airplane mode, No service |

## Which SIM

The first of these that says anything:

| | Calls | Texts and picture messages |
|---|---|---|
| 1 | The SIM picked for this one call | The SIM picked with the button in the chat |
| 2 | The number's own rule in Phone, if there is one | The SIM of the chat's last message |
| 3 | Settings, Calls | Settings, Texts |

Then, for all of them:

- A SIM that is off or not in the phone is never chosen. With one SIM left,
  that is the one (`sims::settle`). What was chosen is kept, and holds again
  when the SIM is back.
- **No SIM gives way to the other by itself for want of service.** People know
  each by its number. Phone and Messages say that the SIM has no service and
  offer the other.
- An emergency call goes by any SIM that has a network.
- Mobile data goes by the SIM in Settings, Mobile data. It alone may move by
  itself, and only with "Move mobile data to the other SIM" on.

## Settings that depend on each other

- The SIM that mobile data goes by can't be switched off while data is on.
- Settings offers only the SIMs that are on, and a SIM that is off shows only
  what still means something: its name, switch, hours, number and identity.
- "Home network only" leaves out "Data roaming", as the SIM never roams.
- Airplane mode turns off the mobile network of both SIMs. Wi-Fi calling goes on.
- Picture messages need the mobile network. A notice that comes over Wi-Fi is
  kept, the chat shows that a picture waits, and it is fetched when the SIM is
  on a mobile network.

## Where it is kept

The choice of SIMs is in `~/.local/state/marathon/sims`, by slot. What is set for
a SIM itself (name, sounds, hours, roaming, Wi-Fi calling) is kept by its card,
so it moves with the card.
