#!/usr/bin/env bats
#
# Tests for run_after_soundsource.sh.tmpl, which merges the SoundSource settings stored
# in this repo (soundsource/, written by soundsource-export, encrypted with age) into
# the live ones on a chezmoi apply. The real chezmoi renders the template from a
# fixture source holding the stored copies, encrypted to a throwaway key that this Mac
# has; the rendered script then runs with the real age and plutil against a stubbed
# defaults that holds each preferences domain in a file, and stubbed osascript, pgrep
# and open that stand in for the running app.

bats_require_minimum_version 1.5.0
load harness

MAIN=com.rogueamoeba.soundsource
DEVICES=com.rogueamoeba.device-overrides
# The main preferences' key for the license, which this Mac keeps and the repo never holds.
LICENSE=registrationInfo
PRESETS_DIR='Library/Application Support/SoundSource'

# A source whose stored copies are empty; a test stores what it cares about with
# stored and stored_presets, and sets up what is live with live and live_presets.
setup() {
  sandbox_init
  SRC=$SANDBOX/source
  KEY=$HOME/.config/chezmoi/key.txt
  MARKER=$HOME/.local/state/soundsource/applied
  mkdir -p "$SRC/soundsource"
  RECIPIENT=$(age_identity "$KEY")
  chezmoi_config source="$SRC"
  stored $MAIN ''
  stored $DEVICES ''
  stored_presets '<array/>'
}

# plist ENTRIES: an XML plist whose top-level dictionary holds ENTRIES.
plist() {
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>%s</dict></plist>\n' "$1"
}

# stored DOMAIN ENTRIES: the copy soundsource-export stored for DOMAIN, encrypted to this
# Mac's key.
stored() { plist "$2" | in_sandbox age -a -r "$RECIPIENT" >"$SRC/soundsource/$1.plist.age"; }

# stored_presets PLIST_BODY: the stored copy of the presets file.
stored_presets() {
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0">%s</plist>\n' "$1" |
    in_sandbox age -a -r "$RECIPIENT" >"$SRC/soundsource/Presets.v2.plist.age"
}

# stored_plain DOMAIN: what the stored copy of DOMAIN holds, decrypted.
stored_plain() { in_sandbox age -d -i "$KEY" "$SRC/soundsource/$1.plist.age"; }

# live DOMAIN ENTRIES: what SoundSource already has in DOMAIN on this Mac.
live() { plist "$2" | stub defaults set "$1"; }

# live_presets PLIST_BODY: the presets file SoundSource already has on this Mac.
live_presets() {
  mkdir -p "$HOME/$PRESETS_DIR"
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0">%s</plist>\n' "$1" \
    >"$HOME/$PRESETS_DIR/Presets.v2.plist"
}

# render_script: what chezmoi writes for the template, given the stored copies.
render_script() { render run_after_soundsource.sh.tmpl >"$HOME/run.sh"; }

# apply: render the script and run it, as chezmoi does on an apply.
apply() {
  render_script || return 1
  run in_sandbox sh "$HOME/run.sh"
}

# domain DOMAIN: the live settings of DOMAIN as one line of sorted, compact JSON.
domain() { stub defaults get "$1" | in_sandbox plutil -convert json -o - - | jq -S -c .; }

@test "stored settings replace the live value of the same key and add the ones live lacks" {
  stored $MAIN '<key>latencyMode</key><string>low</string><key>deviceGroups.v1</key><dict><key>groups</key><array/></dict>'
  live $MAIN '<key>latencyMode</key><string>high</string>'
  apply
  [ "$status" -eq 0 ]
  [ "$(domain $MAIN)" = '{"deviceGroups.v1":{"groups":[]},"latencyMode":"low"}' ]
}

@test "keeps what the repo does not store: the license key and this Mac's own state" {
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  live $MAIN "
    <key>$LICENSE</key><dict><key>licenseCode</key><string>MY-LICENSE</string></dict>
    <key>launchCount</key><integer>42</integer>
    <key>latencyMode</key><string>high</string>"
  apply
  [ "$status" -eq 0 ]
  [ "$(domain $MAIN)" = '{"latencyMode":"low","launchCount":42,"registrationInfo":{"licenseCode":"MY-LICENSE"}}' ]
}

@test "device overrides: a stored device replaces the live one, and a device the repo does not list is kept" {
  stored $DEVICES '
    <key>dac</key><dict><key>nickname</key><string>Desk DAC</string></dict>
    <key>speakers</key><dict><key>nickname</key><string>Speakers</string></dict>'
  live $DEVICES '
    <key>dac</key><dict><key>nickname</key><string>old name</string><key>maxVolume</key><real>0.5</real></dict>
    <key>headphones</key><dict><key>nickname</key><string>Cans</string></dict>'
  apply
  [ "$status" -eq 0 ]
  [ "$(domain $DEVICES)" = '{"dac":{"nickname":"Desk DAC"},"headphones":{"nickname":"Cans"},"speakers":{"nickname":"Speakers"}}' ]
}

@test "keys with dots, quotes, spaces and brackets arrive under their own names" {
  stored $DEVICES '
    <key>{"i":false,"uid":"com.rogueamoeba.APEnabler::00:00:5E"}</key><dict><key>n</key><string>airplay</string></dict>
    <key>two words</key><dict><key>n</key><string>spaced</string></dict>
    <key>x[owner]</key><dict><key>n</key><string>bracketed</string></dict>
    <key>a.b.c</key><dict><key>n</key><string>dotted</string></dict>'
  live $DEVICES '<key>a</key><dict><key>b</key><dict><key>c</key><string>an unrelated nest</string></dict></dict>'
  apply
  [ "$status" -eq 0 ]
  [ "$(domain $DEVICES | jq -c 'to_entries | map([.key, (.value.n // .value.b.c)])')" = '[["a","an unrelated nest"],["a.b.c","dotted"],["two words","spaced"],["x[owner]","bracketed"],["{\"i\":false,\"uid\":\"com.rogueamoeba.APEnabler::00:00:5E\"}","airplay"]]' ]
}

# key_xml DOMAIN KEY: a live top-level key's value as XML.
key_xml() { stub defaults get "$1" | in_sandbox plutil -extract "$(printf '%s' "$2" | sed 's/\./\\./g')" xml1 -o - -; }

# stored_key_xml DOMAIN KEY: the same key of the stored copy, decrypted. plutil reads a
# file here: piping age's output into it lost its input now and then (about one run in
# a hundred).
stored_key_xml() {
  stored_plain "$1" >"$HOME/stored.plist" &&
    in_sandbox plutil -extract "$(printf '%s' "$2" | sed 's/\./\\./g')" xml1 -o - "$HOME/stored.plist"
}

@test "values arrive exactly: data, dates, numbers, booleans, arrays and nested dictionaries" {
  stored $MAIN '
    <key>hotkeys.v1</key><dict>
      <key>combo</key><data>AAEC</data><key>since</key><date>2026-01-02T03:04:05Z</date>
      <key>gain</key><real>0.25</real><key>count</key><integer>3</integer><key>on</key><true/>
      <key>list</key><array><string>a</string><dict><key>b</key><false/></dict></array>
    </dict>'
  apply
  [ "$status" -eq 0 ]
  [ "$(key_xml $MAIN hotkeys.v1)" = "$(stored_key_xml $MAIN hotkeys.v1)" ]
  [[ $(key_xml $MAIN hotkeys.v1) == *AAEC*0.25*2026-01-02T03:04:05Z* ]] || false
}

# names DIR: what is in DIR, one name per line, in byte order.
names() { LC_ALL=C ls -A "$1"; }

# presets: the live presets file as one line of sorted, compact JSON.
presets() { in_sandbox plutil -convert json -o - "$HOME/$PRESETS_DIR/Presets.v2.plist" | jq -S -c .; }

@test "the stored presets replace the live presets file, and nothing else is left in its folder" {
  stored_presets '<array><dict><key>name</key><string>Quick Config</string></dict></array>'
  live_presets '<array><dict><key>name</key><string>an earlier preset</string></dict></array>'
  echo 'not mine' >"$HOME/$PRESETS_DIR/Models.v2.plist"
  apply
  [ "$status" -eq 0 ]
  [ "$(presets)" = '[{"name":"Quick Config"}]' ]
  [ "$(names "$HOME/$PRESETS_DIR")" = "Models.v2.plist
Presets.v2.plist" ]
  [ "$(cat "$HOME/$PRESETS_DIR/Models.v2.plist")" = 'not mine' ]
}

@test "a Mac with no SoundSource settings at all gets the stored ones" {
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  stored $DEVICES '<key>dac</key><dict><key>nickname</key><string>Desk DAC</string></dict>'
  stored_presets '<array><dict><key>name</key><string>Quick Config</string></dict></array>'
  apply
  [ "$status" -eq 0 ]
  [ "$(domain $MAIN)" = '{"latencyMode":"low"}' ]
  [ "$(domain $DEVICES)" = '{"dac":{"nickname":"Desk DAC"}}' ]
  [ "$(presets)" = '[{"name":"Quick Config"}]' ]
}

@test "merging the same stored copies again leaves the same settings and presets as merging them once" {
  stored $MAIN '<key>latencyMode</key><string>low</string><key>hotkeys.v1</key><dict><key>a</key><integer>1</integer></dict>'
  stored $DEVICES '<key>dac</key><dict><key>nickname</key><string>Desk DAC</string></dict>'
  stored_presets '<array><dict><key>name</key><string>Quick Config</string></dict></array>'
  live $MAIN "<key>$LICENSE</key><dict><key>licenseCode</key><string>MY-LICENSE</string></dict>"
  live $DEVICES '<key>headphones</key><dict><key>nickname</key><string>Cans</string></dict>'
  apply
  [ "$status" -eq 0 ]
  once="$(domain $MAIN) $(domain $DEVICES) $(presets)"
  rm "$MARKER"
  apply
  [ "$status" -eq 0 ]
  [ "$(domain $MAIN) $(domain $DEVICES) $(presets)" = "$once" ]
}

@test "SoundSource is quit before its settings change, and started again afterwards, when it was running" {
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  stub pgrep start SoundSource
  apply
  [ "$status" -eq 0 ]
  [ "$(stub osascript calls)" = "-e $(printf %q 'tell application "SoundSource" to quit')" ]
  [ "$(domain $MAIN)" = '{"latencyMode":"low"}' ]
  [ "$(stub open calls)" = "-a SoundSource" ]
  [ "$(stub pgrep running)" = SoundSource ]
}

@test "SoundSource is left alone when it was not running" {
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  apply
  [ "$status" -eq 0 ]
  [ -z "$(stub osascript calls)" ]
  [ -z "$(stub open calls)" ]
  [ -z "$(stub pgrep running)" ]
}

@test "a SoundSource that has not quit when the wait ends fails the apply, with its settings untouched, and is opened again" {
  # It may still be on its way out, having been asked to quit, so the apply opens it
  # again rather than leave it quit: for an app still running, open only brings it forward.
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  live $MAIN '<key>latencyMode</key><string>high</string>'
  stub pgrep start SoundSource
  stub osascript stubborn SoundSource
  apply
  [ "$status" -ne 0 ]
  [[ $output == *"SoundSource did not quit"* ]] || false
  [ "$(domain $MAIN)" = '{"latencyMode":"high"}' ]
  [ "$(stub open calls)" = "-a SoundSource" ]
  [ "$(stub pgrep running)" = SoundSource ]
  [ ! -e "$MARKER" ]
}

@test "SoundSource is opened again when asking it to quit reports an error, since it may have quit anyway" {
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  live $MAIN '<key>latencyMode</key><string>high</string>'
  stub pgrep start SoundSource
  stub osascript fail -e 1 'execution error: SoundSource got an error: Connection is invalid. (-609)'
  apply
  [ "$status" -ne 0 ]
  [[ $output == *"could not ask SoundSource to quit"* ]] || false
  [ "$(domain $MAIN)" = '{"latencyMode":"high"}' ]
  [ "$(stub open calls)" = "-a SoundSource" ]
  [ "$(stub pgrep running)" = SoundSource ]
  [ ! -e "$MARKER" ]
}

@test "SoundSource is started again when the merge fails, so a failed apply does not leave it quit" {
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  stub pgrep start SoundSource
  stub defaults fail 'import com.rogueamoeba.soundsource' 1 'defaults: boom'
  apply
  [ "$status" -ne 0 ]
  [ "$(stub open calls)" = "-a SoundSource" ]
}

@test "a stored copy that decrypts to something that is not a plist fails the apply before any setting changes" {
  echo 'not a plist' | in_sandbox age -a -r "$RECIPIENT" >"$SRC/soundsource/$MAIN.plist.age"
  live $MAIN '<key>latencyMode</key><string>high</string>'
  apply
  [ "$status" -ne 0 ]
  [ "$(domain $MAIN)" = '{"latencyMode":"high"}' ]
  [ -z "$(stub defaults calls | grep '^import' || true)" ]
  [ ! -e "$MARKER" ]
}

# --- Before age and the key arrive: a new Mac's first apply

@test "does nothing before age is installed, so a new machine's first apply passes" {
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  live $MAIN '<key>latencyMode</key><string>high</string>'
  stub pgrep start SoundSource
  hide age
  apply
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ $output == "soundsource: skipped"*"age is not installed"* ]] || false
  [ "$(domain $MAIN)" = '{"latencyMode":"high"}' ]
  [ -z "$(stub defaults calls | grep '^import' || true)" ]
  [ -z "$(stub osascript calls)" ]
  [ -z "$(stub open calls)" ]
  [ ! -e "$MARKER" ]
  [ ! -e "$HOME/$PRESETS_DIR" ]
}

@test "does nothing before the age key is on this Mac, and says where to put it" {
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  live $MAIN '<key>latencyMode</key><string>high</string>'
  stub pgrep start SoundSource
  rm "$KEY"
  apply
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ $output == "soundsource: skipped"*"no age key at $HOME/.config/chezmoi/key.txt"* ]] || false
  [ "$(domain $MAIN)" = '{"latencyMode":"high"}' ]
  [ -z "$(stub defaults calls | grep '^import' || true)" ]
  [ -z "$(stub osascript calls)" ]
  [ ! -e "$MARKER" ]
  [ ! -e "$HOME/$PRESETS_DIR" ]
}

@test "an apply after the key arrives applies the settings the earlier apply skipped" {
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  stored_presets '<array><dict><key>name</key><string>Quick Config</string></dict></array>'
  mv "$KEY" "$HOME/key.away"
  apply
  [ "$status" -eq 0 ]
  [ "$(domain $MAIN)" = '{}' ]
  mv "$HOME/key.away" "$KEY"
  apply
  [ "$status" -eq 0 ]
  [ "$(domain $MAIN)" = '{"latencyMode":"low"}' ]
  [ "$(presets)" = '[{"name":"Quick Config"}]' ]
}

@test "an apply after age is installed applies the settings the earlier apply skipped" {
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  hide age
  apply
  [ "$status" -eq 0 ]
  [ "$(domain $MAIN)" = '{}' ]
  ln -s "$SUITE_TOOLS/age" "$SANDBOX/path/age"
  apply
  [ "$status" -eq 0 ]
  [ "$(domain $MAIN)" = '{"latencyMode":"low"}' ]
}

# --- Applying once per stored change

@test "a second apply with the same stored copies changes nothing and never quits SoundSource" {
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  apply
  [ "$status" -eq 0 ]
  live $MAIN '<key>latencyMode</key><string>changed by hand</string>'
  stub pgrep start SoundSource
  calls=$(stub defaults calls)
  apply
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(domain $MAIN)" = '{"latencyMode":"changed by hand"}' ]
  [ "$(stub defaults calls)" = "$calls" ]
  [ -z "$(stub osascript calls)" ]
  [ -z "$(stub open calls)" ]
  [ "$(stub pgrep running)" = SoundSource ]
}

@test "the Mac that exported leaves SoundSource and its newer settings alone on its next apply" {
  in_sandbox age-keygen -y "$KEY" >"$SRC/soundsource/recipient.txt"
  live $MAIN '<key>latencyMode</key><string>low</string>'
  live_presets '<array/>'
  stub pgrep start SoundSource
  run soundsource-export
  [ "$status" -eq 0 ]
  live $MAIN '<key>latencyMode</key><string>high</string>'
  apply
  [ "$status" -eq 0 ]
  [ "$(domain $MAIN)" = '{"latencyMode":"high"}' ]
  [ -z "$(stub osascript calls)" ]
  [ -z "$(stub open calls)" ]
}

@test "a new export is applied by the next apply, whichever copy changed" {
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  stored $DEVICES '<key>dac</key><dict><key>nickname</key><string>Desk DAC</string></dict>'
  stored_presets '<array><dict><key>name</key><string>Quick Config</string></dict></array>'
  apply
  [ "$status" -eq 0 ]
  stored_presets '<array><dict><key>name</key><string>Movie Night</string></dict></array>'
  apply
  [ "$status" -eq 0 ]
  [ "$(presets)" = '[{"name":"Movie Night"}]' ]
  stored $DEVICES '<key>dac</key><dict><key>nickname</key><string>Renamed</string></dict>'
  apply
  [ "$status" -eq 0 ]
  [ "$(domain $DEVICES)" = '{"dac":{"nickname":"Renamed"}}' ]
  stored $MAIN '<key>latencyMode</key><string>high</string>'
  apply
  [ "$status" -eq 0 ]
  [ "$(domain $MAIN)" = '{"latencyMode":"high"}' ]
}

@test "an apply that failed is tried again by the next one, and only then is it done" {
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  stored $DEVICES '<key>dac</key><dict><key>nickname</key><string>Desk DAC</string></dict>'
  stub defaults fail "import $DEVICES" 1 'defaults: boom'
  apply
  [ "$status" -ne 0 ]
  [ ! -e "$MARKER" ]
  rm "$STUB_STATE/defaults/fail"
  apply
  [ "$status" -eq 0 ]
  [ "$(domain $MAIN) $(domain $DEVICES)" = '{"latencyMode":"low"} {"dac":{"nickname":"Desk DAC"}}' ]
  [ -e "$MARKER" ]
  calls=$(stub defaults calls)
  apply
  [ "$(stub defaults calls)" = "$calls" ]
}

@test "a stored copy that this Mac's key cannot open fails the apply, with SoundSource still running and nothing changed" {
  stranger=$(age_identity "$HOME/stranger.txt")
  plist '<key>latencyMode</key><string>low</string>' | in_sandbox age -a -r "$stranger" >"$SRC/soundsource/$MAIN.plist.age"
  live $MAIN '<key>latencyMode</key><string>high</string>'
  stub pgrep start SoundSource
  apply
  [ "$status" -ne 0 ]
  [[ $output == *"could not decrypt $HOME/.local/share/chezmoi/soundsource/$MAIN.plist.age"* ]] || false
  [ "$(domain $MAIN)" = '{"latencyMode":"high"}' ]
  [ -z "$(stub osascript calls)" ]
  [ ! -e "$MARKER" ]
}

@test "a stored copy missing from the repo fails the apply, with nothing changed" {
  stored $MAIN '<key>latencyMode</key><string>low</string>'
  rm "$SRC/soundsource/Presets.v2.plist.age"
  apply
  [ "$status" -ne 0 ]
  [[ $output == *"no stored copy at $HOME/.local/share/chezmoi/soundsource/Presets.v2.plist.age"* ]] || false
  [ "$(domain $MAIN)" = '{}' ]
  [ ! -e "$MARKER" ]
}

# --- No plaintext left behind

# private_age: puts an age on PATH ahead of the real one that writes down the umask it
# runs under, then is the real age, so a test can see whether the files it decrypts
# are readable by anyone but their owner.
private_age() {
  cat >"$HOME/.local/bin/age" <<WATCHED
#!/bin/sh
umask >>"$SANDBOX/umasks"
exec "$SUITE_TOOLS/age" "\$@"
WATCHED
  chmod +x "$HOME/.local/bin/age"
}

@test "decrypted settings are private to their owner, and nothing of them is left behind after a good apply or a failed one" {
  stored $DEVICES '<key>airplay</key><dict><key>serial</key><string>SERIAL-X1Y2</string></dict>'
  private_age
  apply
  [ "$status" -eq 0 ]
  [ "$(sort -u "$SANDBOX/umasks")" = 0077 ]
  [ "$(grep -c '' "$SANDBOX/umasks")" -eq 3 ]
  [ -z "$(names "$SANDBOX/tmp")" ]
  run grep -rl SERIAL-X1Y2 "$HOME"
  [ "$status" -eq 1 ]
  rm "$MARKER"
  stub defaults fail "import $DEVICES" 1 'defaults: boom'
  apply
  [ "$status" -ne 0 ]
  [ -z "$(names "$SANDBOX/tmp")" ]
  run grep -rl SERIAL-X1Y2 "$HOME"
  [ "$status" -eq 1 ]
}

# --- The script itself

@test "the script chezmoi writes is valid sh" {
  render_script
  run in_sandbox sh -n "$HOME/run.sh"
  [ "$status" -eq 0 ]
}

@test "the script runs on every apply, not only when it changes, since it decides from the stored copies itself" {
  [ ! -e "$REPO_ROOT/run_onchange_after_soundsource.sh.tmpl" ]
  [ -f "$REPO_ROOT/run_after_soundsource.sh.tmpl" ]
  render_script
  run grep -c 'sha256sum' "$HOME/run.sh"
  [ "$output" = 0 ]
}

@test "this repo's own stored copies are age ciphertext with no plaintext plist, license key or device address, and the script renders from them" {
  chezmoi_config
  repo_stored=$REPO_ROOT/soundsource
  [ "$(names "$repo_stored")" = "Presets.v2.plist.age
$DEVICES.plist.age
$MAIN.plist.age
recipient.txt" ]
  for copy in Presets.v2.plist.age $DEVICES.plist.age $MAIN.plist.age; do
    [ "$(head -1 "$repo_stored/$copy")" = '-----BEGIN AGE ENCRYPTED FILE-----' ]
    [ "$(tail -1 "$repo_stored/$copy")" = '-----END AGE ENCRYPTED FILE-----' ]
  done
  run grep -rlE '<plist|<key>|registrationInfo|([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}' "$repo_stored"
  [ "$status" -eq 1 ]
  [ "$(grep -c '' "$repo_stored/recipient.txt")" -eq 1 ]
  grep -Eqx 'age1[0-9a-z]{58}' "$repo_stored/recipient.txt"
  render_script
  run in_sandbox sh -n "$HOME/run.sh"
  [ "$status" -eq 0 ]
}
