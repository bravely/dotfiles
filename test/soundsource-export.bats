#!/usr/bin/env bats
#
# Tests for dot_local/bin/executable_soundsource-export, which copies this Mac's
# SoundSource settings into the soundsource/ folder of the chezmoi source, encrypted
# with age because the repo is public. The script runs as chezmoi installs it, with
# the real plutil, chezmoi and age, against a stubbed defaults that holds each
# preferences domain in a file. The source is a fixture in the sandbox with a
# throwaway recipient, and the tests open the stored copies with its key, so what the
# script wrote is what the tests read back.

bats_require_minimum_version 1.5.0
load harness

MAIN=com.rogueamoeba.soundsource
DEVICES=com.rogueamoeba.device-overrides
# The main preferences' key for the license, which must never be stored.
LICENSE=registrationInfo

# A world where SoundSource has no main settings or device overrides and one empty
# preset list; a test changes what it cares about with live and live_presets. This
# Mac has the age key the settings are encrypted to, and the source names its recipient.
setup() {
  sandbox_init
  SRC=$SANDBOX/source
  STORED=$SRC/soundsource
  KEY=$HOME/.config/chezmoi/key.txt
  mkdir -p "$STORED"
  age_identity "$KEY" >"$STORED/recipient.txt"
  chezmoi_config source="$SRC"
  live_presets '<array/>'
}

# plist ENTRIES: an XML plist whose top-level dictionary holds ENTRIES.
plist() {
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>%s</dict></plist>\n' "$1"
}

# live DOMAIN ENTRIES: what SoundSource has stored in DOMAIN on this Mac.
live() { plist "$2" | stub defaults set "$1"; }

# live_presets PLIST_BODY: the presets file SoundSource keeps in Application Support.
live_presets() {
  mkdir -p "$HOME/Library/Application Support/SoundSource"
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0">%s</plist>\n' "$1" \
    >"$HOME/Library/Application Support/SoundSource/Presets.v2.plist"
}

# names DIR: what is in DIR, one name per line, in byte order.
names() { LC_ALL=C ls -A "$1"; }

# decrypted FILE: the plaintext of a stored copy (FILE is its name without .age), opened
# with this Mac's key.
decrypted() { in_sandbox age -d -i "$KEY" "$STORED/$1.age"; }

# plain FILE: the same, in a file in the sandbox, for plutil to read. Piping age's output
# into plutil lost its input now and then (about one run in a hundred), so plutil is
# always given a file.
plain() { decrypted "$1" >"$HOME/plain.plist" && printf '%s\n' "$HOME/plain.plist"; }

# stored FILE: a stored copy as one line of sorted, compact JSON, so a test compares
# what a person reading the file would see, whatever the plist's layout.
stored() { in_sandbox plutil -convert json -o - "$(plain "$1")" | jq -S -c .; }

# The three copies, in the order names lists them.
COPIES="Presets.v2.plist.age
$DEVICES.plist.age
$MAIN.plist.age"
# The same with the recipient, which names lists last.
EVERYTHING="$COPIES
recipient.txt"

@test "stores the main settings worth keeping, encrypted, under the domain's own name" {
  live $MAIN '<key>latencyMode</key><string>low</string><key>menuBarIcon</key><string>dot</string>'
  run soundsource-export
  [ "$status" -eq 0 ]
  [ "$(stored $MAIN.plist)" = '{"latencyMode":"low","menuBarIcon":"dot"}' ]
}

# key_xml KEY FILE: that top-level key of the plist FILE, as XML.
key_xml() { in_sandbox plutil -extract "$(printf '%s' "$1" | sed 's/\./\\./g')" xml1 -o - "$2"; }

@test "never stores the license key or this Mac's own state" {
  live $MAIN "
    <key>$LICENSE</key><dict><key>licenseCode</key><string>SECRET-LICENSE-KEY</string></dict>
    <key>NSWindow Frame AudioDevicesWindow</key><string>10 10 400 300 0 0 1440 900</string>
    <key>launchCount</key><integer>42</integer>
    <key>SULastCheckTime</key><date>2026-11-28T00:00:00Z</date>
    <key>versionLastLaunched</key><string>6.0.1</string>
    <key>bluetoothDevicesSeen</key><array><string>AA:BB:CC</string></array>
    <key>mainPopoverState</key><dict><key>open</key><true/></dict>
    <key>latencyMode</key><string>low</string>"
  run soundsource-export
  [ "$status" -eq 0 ]
  [ "$(stored $MAIN.plist)" = '{"latencyMode":"low"}' ]
  plaintext=$(decrypted $MAIN.plist)
  [[ $plaintext != *SECRET-LICENSE-KEY* ]] || false
  [[ $plaintext != *$LICENSE* ]] || false
}

@test "stores every key worth keeping, dotted names and all value types intact" {
  live $MAIN '
    <key>hotkeys.v1</key><dict>
      <key>combo</key><data>AAEC</data><key>since</key><date>2026-01-02T03:04:05Z</date>
      <key>gain</key><real>0.25</real><key>count</key><integer>3</integer><key>on</key><true/>
    </dict>
    <key>deviceGroups.v1</key><dict><key>groups</key><array/></dict>
    <key>preferredOutputDeviceSorting</key><true/>
    <key>priorityOutputs</key><array><string>BuiltInSpeakerDevice</string></array>'
  run soundsource-export
  [ "$status" -eq 0 ]
  stub defaults get $MAIN >"$HOME/live.plist"
  stored=$(plain $MAIN.plist)
  for key in hotkeys.v1 deviceGroups.v1 preferredOutputDeviceSorting priorityOutputs; do
    [ "$(key_xml $key "$stored")" = "$(key_xml $key "$HOME/live.plist")" ]
  done
  [[ $(key_xml hotkeys.v1 "$stored") == *AAEC* ]] || false
}

@test "a key worth keeping that this Mac does not have is skipped, not an error" {
  run soundsource-export
  [ "$status" -eq 0 ]
  [ "$(stored $MAIN.plist)" = '{}' ]
}

@test "stores the device overrides whole, whatever the device identity strings hold" {
  live $DEVICES '
    <key>{"i":false,"uid":"com.rogueamoeba.APEnabler::00:00:5E"}</key>
      <dict><key>APEServiceName</key><string>MacBook Air</string></dict>
    <key>{"gid":"AppleUSB:Schiit Modi+::","n":"Schiit Modi+"}</key>
      <dict><key>nickname</key><string>DAC</string><key>maxVolume</key><real>0.8</real></dict>'
  run soundsource-export
  [ "$status" -eq 0 ]
  [ "$(stored $DEVICES.plist | jq length)" -eq 2 ]
  dac='{"gid":"AppleUSB:Schiit Modi+::","n":"Schiit Modi+"}'
  [ "$(stored $DEVICES.plist | jq -r --arg device "$dac" '.[$device].nickname')" = DAC ]
  stub defaults get $DEVICES >"$HOME/live.plist"
  [ "$(stored $DEVICES.plist)" = "$(in_sandbox plutil -convert json -o - "$HOME/live.plist" | jq -S -c .)" ]
}

@test "stores the presets as an XML plist, whichever format SoundSource wrote them in" {
  live_presets '<array><dict><key>name</key><string>Quick Config</string><key>uuid</key><string>ABC</string></dict></array>'
  in_sandbox plutil -convert binary1 "$HOME/Library/Application Support/SoundSource/Presets.v2.plist"
  run soundsource-export
  [ "$status" -eq 0 ]
  [ "$(stored Presets.v2.plist)" = '[{"name":"Quick Config","uuid":"ABC"}]' ]
  [ "$(decrypted Presets.v2.plist | head -c 5)" = '<?xml' ]
}

@test "what lands in the repo is age ciphertext: no plist, no key, no device address or serial" {
  live $MAIN '<key>latencyMode</key><string>low</string>'
  live $DEVICES '
    <key>{"uid":"AirPlay::00:00:5E:00:53:AF"}</key>
      <dict><key>nickname</key><string>Living Room</string><key>serial</key><string>SERIAL-X1Y2</string></dict>'
  live_presets '<array><dict><key>name</key><string>Quick Config</string></dict></array>'
  run soundsource-export
  [ "$status" -eq 0 ]
  for copy in $COPIES; do
    [ "$(head -1 "$STORED/$copy")" = '-----BEGIN AGE ENCRYPTED FILE-----' ]
  done
  run grep -rlE '<plist|<key>|registrationInfo|latencyMode|Living Room|SERIAL-X1Y2|([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}|53:AF' "$STORED"
  [ "$status" -eq 1 ]
}

@test "encrypts to the recipient in the source, and to nobody else" {
  live $MAIN '<key>latencyMode</key><string>low</string>'
  age_identity "$HOME/stranger.txt" >/dev/null
  run soundsource-export
  [ "$status" -eq 0 ]
  run in_sandbox age -d -i "$HOME/stranger.txt" "$STORED/$MAIN.plist.age"
  [ "$status" -ne 0 ]
  [ "$(stored $MAIN.plist)" = '{"latencyMode":"low"}' ]
}

# earlier_copies: the stored copies an earlier export left in the source.
earlier_copies() {
  recipient=$(cat "$STORED/recipient.txt")
  plist '<key>latencyMode</key><string>earlier</string>' | in_sandbox age -a -r "$recipient" >"$STORED/$MAIN.plist.age"
  plist '<key>an earlier device</key><dict/>' | in_sandbox age -a -r "$recipient" >"$STORED/$DEVICES.plist.age"
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><array/></plist>\n' |
    in_sandbox age -a -r "$recipient" >"$STORED/Presets.v2.plist.age"
}

# copies_sum: one checksum of the three stored copies, as they are now. It fails when
# there are none, so a test cannot compare two sums of nothing.
copies_sum() {
  [ "$(names "$STORED" | grep -c '\.age$')" -eq 3 ] || return 1
  cat "$STORED"/*.age | in_sandbox shasum
}

@test "exporting twice from the same settings leaves every stored copy byte for byte as it was, so git sees no change" {
  live $MAIN '<key>hotkeys.v1</key><dict><key>a</key><integer>1</integer></dict><key>latencyMode</key><string>low</string>'
  live $DEVICES '<key>device</key><dict><key>nickname</key><string>DAC</string></dict>'
  soundsource-export
  first=$(copies_sum)
  run soundsource-export
  [ "$status" -eq 0 ]
  [ "$(copies_sum)" = "$first" ]
}

@test "a changed setting rewrites its own stored copy and leaves the other two as they were" {
  live $MAIN '<key>latencyMode</key><string>low</string>'
  live $DEVICES '<key>device</key><dict><key>nickname</key><string>DAC</string></dict>'
  soundsource-export
  devices_before=$(in_sandbox shasum <"$STORED/$DEVICES.plist.age")
  presets_before=$(in_sandbox shasum <"$STORED/Presets.v2.plist.age")
  main_before=$(in_sandbox shasum <"$STORED/$MAIN.plist.age")
  live $MAIN '<key>latencyMode</key><string>high</string>'
  run soundsource-export
  [ "$status" -eq 0 ]
  [ "$(stored $MAIN.plist)" = '{"latencyMode":"high"}' ]
  [ "$(in_sandbox shasum <"$STORED/$MAIN.plist.age")" != "$main_before" ]
  [ "$(in_sandbox shasum <"$STORED/$DEVICES.plist.age")" = "$devices_before" ]
  [ "$(in_sandbox shasum <"$STORED/Presets.v2.plist.age")" = "$presets_before" ]
}

@test "a second export replaces the first: a key SoundSource no longer has is gone from the copy" {
  live $MAIN '<key>latencyMode</key><string>low</string><key>menuBarIcon</key><string>dot</string>'
  soundsource-export
  live $MAIN '<key>latencyMode</key><string>high</string>'
  run soundsource-export
  [ "$status" -eq 0 ]
  [ "$(stored $MAIN.plist)" = '{"latencyMode":"high"}' ]
}

@test "without the key on this Mac it still exports, and the copies open later with the key" {
  live $MAIN '<key>latencyMode</key><string>low</string>'
  soundsource-export
  mv "$KEY" "$HOME/key.away"
  live $MAIN '<key>latencyMode</key><string>high</string>'
  run soundsource-export
  [ "$status" -eq 0 ]
  mv "$HOME/key.away" "$KEY"
  [ "$(stored $MAIN.plist)" = '{"latencyMode":"high"}' ]
}

@test "a copy that this Mac's key opens but that was sealed to an earlier recipient is sealed again to the one in the source" {
  live $MAIN '<key>latencyMode</key><string>low</string>'
  soundsource-export
  later=$(age_identity "$HOME/later.txt")
  printf '%s\n' "$later" >"$STORED/recipient.txt"
  run soundsource-export
  [ "$status" -eq 0 ]
  run in_sandbox age -d -i "$HOME/later.txt" "$STORED/$MAIN.plist.age"
  [ "$status" -eq 0 ]
  [[ $output == *"<key>latencyMode</key>"*"<string>low</string>"* ]] || false
}

@test "a stored copy this key cannot open, or that is not ciphertext at all, is replaced" {
  live $MAIN '<key>latencyMode</key><string>low</string>'
  stranger=$(age_identity "$HOME/stranger.txt")
  plist '<key>latencyMode</key><string>low</string>' | in_sandbox age -a -r "$stranger" >"$STORED/$MAIN.plist.age"
  echo 'garbled' >"$STORED/$DEVICES.plist.age"
  run soundsource-export
  [ "$status" -eq 0 ]
  [ "$(stored $MAIN.plist)" = '{"latencyMode":"low"}' ]
  [ "$(stored $DEVICES.plist)" = '{}' ]
}

@test "a failed export leaves every earlier stored copy as it was, even one it had already read" {
  earlier_copies
  before=$(copies_sum)
  live $MAIN '<key>latencyMode</key><string>low</string>'
  stub defaults fail "export $DEVICES" 1 'defaults: boom'
  run soundsource-export
  [ "$status" -ne 0 ]
  [ "$(copies_sum)" = "$before" ]
}

@test "a Mac with no presets file is refused, and the earlier copies are left alone" {
  earlier_copies
  before=$(copies_sum)
  rm "$HOME/Library/Application Support/SoundSource/Presets.v2.plist"
  run soundsource-export
  [ "$status" -eq 1 ]
  [[ $output == *"no presets file at $HOME/Library/Application Support/SoundSource/Presets.v2.plist"* ]] || false
  [ "$(copies_sum)" = "$before" ]
}

@test "a presets file that is not a plist is refused, and the earlier copies are left alone" {
  earlier_copies
  before=$(copies_sum)
  echo 'not a plist' >"$HOME/Library/Application Support/SoundSource/Presets.v2.plist"
  run soundsource-export
  [ "$status" -ne 0 ]
  [ "$(copies_sum)" = "$before" ]
}

# watched_age [FAIL_ON]: puts an age on PATH ahead of the real one that looks in the
# source before every call, writing down any file that holds plaintext, and that fails
# the FAIL_ON-th encryption (none, by default). Otherwise it is the real age.
watched_age() {
  echo "${1:-0}" >"$SANDBOX/age-fail-on"
  cat >"$HOME/.local/bin/age" <<WATCHED
#!/bin/sh
grep -rl '<plist' "$SRC" >>"$SANDBOX/plaintext-in-source" 2>/dev/null
case " \$* " in
  *" -d "*) ;;
  *)
    n=\$(cat "$SANDBOX/age-encryptions" 2>/dev/null || echo 0)
    n=\$((n + 1))
    echo "\$n" >"$SANDBOX/age-encryptions"
    if [ "\$n" = "\$(cat "$SANDBOX/age-fail-on")" ]; then echo 'age: boom' >&2; exit 1; fi ;;
esac
exec "$SUITE_TOOLS/age" "\$@"
WATCHED
  chmod +x "$HOME/.local/bin/age"
}

@test "no plaintext is in the source at any point of an export, and none is left in TMPDIR after it" {
  live $MAIN '<key>latencyMode</key><string>low</string>'
  watched_age
  run soundsource-export
  [ "$status" -eq 0 ]
  [ "$(cat "$SANDBOX/age-encryptions")" -eq 3 ]
  [ ! -s "$SANDBOX/plaintext-in-source" ]
  [ -z "$(names "$SANDBOX/tmp")" ]
}

@test "an encryption that fails midway leaves the earlier copies as they were, and no plaintext anywhere" {
  earlier_copies
  before=$(copies_sum)
  live $MAIN '<key>latencyMode</key><string>low</string>'
  watched_age 2
  run soundsource-export
  [ "$status" -ne 0 ]
  [ "$(cat "$SANDBOX/age-encryptions")" -eq 2 ]
  [ "$(copies_sum)" = "$before" ]
  [ "$(names "$STORED")" = "$EVERYTHING" ]
  [ ! -s "$SANDBOX/plaintext-in-source" ]
  [ -z "$(names "$SANDBOX/tmp")" ]
}

@test "a source folder it cannot write to fails the export, with no plaintext left in TMPDIR" {
  live $MAIN '<key>latencyMode</key><string>low</string>'
  chmod 555 "$STORED"
  run soundsource-export
  chmod 755 "$STORED"
  [ "$status" -ne 0 ]
  [ -z "$(names "$SANDBOX/tmp")" ]
  [ "$(names "$STORED")" = recipient.txt ]
}

@test "leaves nothing behind but the three stored copies and the recipient, after a good run and after a failed one" {
  run soundsource-export
  [ "$status" -eq 0 ]
  [ "$(names "$STORED")" = "$EVERYTHING" ]
  [ -z "$(names "$SANDBOX/tmp")" ]
  stub defaults fail "export $MAIN" 1 'defaults: boom'
  run soundsource-export
  [ "$status" -ne 0 ]
  [ "$(names "$STORED")" = "$EVERYTHING" ]
  [ -z "$(names "$SANDBOX/tmp")" ]
}

@test "it only reads this Mac's settings, and writes nothing in the source but the stored copies" {
  echo 'a note' >"$SRC/README.md"
  run soundsource-export
  [ "$status" -eq 0 ]
  [ "$(stub defaults calls)" = "export $MAIN -
export $DEVICES -" ]
  [ "$(names "$SRC")" = "README.md
soundsource" ]
}

@test "a source with no recipient is refused, with nothing written" {
  rm "$STORED/recipient.txt"
  run soundsource-export
  [ "$status" -eq 1 ]
  [[ $output == *"no recipient at $HOME/.local/share/chezmoi/soundsource/recipient.txt"* ]] || false
  [ -z "$(names "$STORED")" ]
}

@test "a recipient file that is not exactly one age recipient is refused, with nothing written" {
  for contents in 'not a recipient' '' "$(cat "$STORED/recipient.txt")
$(cat "$STORED/recipient.txt")"; do
    printf '%s\n' "$contents" >"$STORED/recipient.txt"
    run soundsource-export
    [ "$status" -eq 1 ]
    [[ $output == *"$HOME/.local/share/chezmoi/soundsource/recipient.txt is not one age recipient"* ]] || false
    [ "$(names "$STORED")" = recipient.txt ]
  done
}

@test "-h and --help print usage and exit 0, without reading anything" {
  for flag in -h --help; do
    run soundsource-export $flag
    [ "$status" -eq 0 ]
    [[ $output == "Usage: soundsource-export"* ]] || false
  done
  [ -z "$(stub defaults calls)" ]
}

@test "any other argument exits 2 with usage on stderr" {
  run --separate-stderr soundsource-export now
  [ "$status" -eq 2 ]
  [[ $stderr == "Usage: soundsource-export"* ]] || false
  [ -z "$(stub defaults calls)" ]
}

@test "refuses when chezmoi is not installed" {
  hide chezmoi
  run soundsource-export
  [ "$status" -eq 1 ]
  [[ $output == *"chezmoi not found"* ]] || false
}

@test "refuses when age is not installed, before reading any setting" {
  hide age
  run soundsource-export
  [ "$status" -eq 1 ]
  [[ $output == *"age not found"* ]] || false
  [ -z "$(stub defaults calls)" ]
  [ "$(names "$STORED")" = recipient.txt ]
}
