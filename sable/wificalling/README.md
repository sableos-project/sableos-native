# Wi-Fi calling

A program of its own that signs in to the carrier's phone service over the
internet, with [ims-go](https://github.com/damonto/ims-go). It is licensed under
the GPL, version 3 (`LICENSE`), unlike the rest of SableOS Native.

- `sim.go` reads the SIM and has it sign in, through the modem's AT commands
  (`AT+CRSM`, `AT+CSIM`). It selects nothing on the SIM, which the modem shares.
- `carriers.json` has the carriers that want more than the standard's values.
- `patches/` are our changes to ims-go, which `build.sh` applies.
- `private.go` keeps numbers, addresses and keys out of the log.

So far it is a trial: `sable/device/common/phone/wifi-calling-try.sh` builds it,
runs it once on a phone, and removes it.
