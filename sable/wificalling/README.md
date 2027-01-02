# Wi-Fi calling

Carries the calls and texts of a SIM over the internet while it has no network
of its own: without a signal, in flight mode or roaming. It goes over Wi-Fi, or
over the other SIM's mobile data, as each SIM's page in Settings allows. It is
a program of its own that signs in to the carrier's phone service with
[ims-go](https://github.com/damonto/ims-go), and is licensed under the GPL,
version 3 (`LICENSE`), unlike the rest of SableOS Native.

- `decide.go` says which SIM signs in and over what. The SIM's own network comes
  first: the carrier sends calls to where the SIM signed in last, so two at once
  would take them from each other.
- `serve.go` is the service on the session's bus, `org.marathonos.WifiCalling`,
  for the shell (calls) and marathon-telephonyd (texts), and for nobody else.
- `signin.go` keeps a SIM signed in, and `calls.go` has the calls.
- `link.go`, `speech.go` and `sound.go` take a call's sound between the network,
  the codecs and the phone's speaker and microphone.
- `pictures.go` reaches the carrier's centre for picture messages. It opens a
  second tunnel with a network stack of its own, and gives marathon-telephonyd
  a pipe to the centre (`Reach`).
- `phone.go` asks ModemManager and NetworkManager, and `sim.go` reads the SIM and
  has it sign in (`AT+CRSM`, `AT+CSIM`). It selects nothing on the SIM, which the
  modem shares.
- `carriers.go` has what every carrier is offered, and looks up the access point
  for picture messages over Wi-Fi. No carrier is named in the code: the access
  points come from Android's list of all carriers, as LineageOS keeps it, which
  `build.sh` fetches. Where that has none, the one for the mobile network is
  asked for.
- `private.go` keeps numbers, addresses and keys out of the log.
- `build.sh` builds it and lays out what an image needs, from `data/`.

What it needs of a phone: a ModemManager that takes those two commands on
`Command` and lets the SIM answer in flight mode. The Titan 2's has both
(`sable/device/unihertz-titan2/modem/plugin/0008` and `0009`).

Emergency calls never go this way, as the carrier would not know where the
phone is. The notice of a picture message is given to marathon-telephonyd, which
fetches the picture.

Not every carrier takes picture messages from the internet. The log then has
"not connected for pictures" with the carrier's reason, or "the centre for
pictures is not reached".

A log of a sign-in: `systemctl --user edit sable-wificalling`, with
`Environment=SABLE_WIFICALLING_DEBUG=1` under `[Service]`.
