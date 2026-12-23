#!/bin/bash
# Prepares this Mac to be a rig. mac-mobile-lab runs it once, as root, after macOS has asked for your
# password. Safe to run again: it only changes what is not set yet. It
#   1. adds _mml, a hidden user without a password, which runs devices and builds instead of you
#   2. lets you start things as _mml, and nothing as root
#   3. keeps this Mac awake on power, also with the lid closed
#   4. gives the Thunderbolt cable its fixed address
#   5. starts the rig server with this Mac, as _mml
#   6. installs Apple's command line tools and Homebrew, if they are missing
set -euo pipefail
OWNER="$1" ADDRESS="$2" RIG="$3"
[[ "$OWNER" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*$ && "$OWNER" != root ]] || { echo "Not an account: $OWNER" >&2; exit 1; }
[[ "$ADDRESS" =~ ^[0-9.]+$ && "$RIG" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "Not an address or a name" >&2; exit 1; }
HOME_OF_MML=/var/mml
SERVICE=io.github.mks-01.mac-mobile-lab.mmld
SUPPORT="/Library/Application Support/mac-mobile-lab"
SERVER="$SUPPORT/server"

# 1. The _mml user: an id below 500, no password, no login shell.
if ! dscl . -read /Users/_mml >/dev/null 2>&1; then
  used=" $(dscl . -list /Users UniqueID | awk '{print $2}' | tr '\n' ' ') $(dscl . -list /Groups PrimaryGroupID | awk '{print $2}' | tr '\n' ' ') "
  id=""
  for i in $(seq 499 -1 400); do
    case "$used" in *" $i "*) ;; *) id=$i; break ;; esac
  done
  [ -n "$id" ] || { echo "No free user id between 400 and 499" >&2; exit 1; }
  dscl . -create /Groups/_mml
  dscl . -create /Groups/_mml PrimaryGroupID "$id"
  dscl . -create /Groups/_mml RealName "mac-mobile-lab"
  dscl . -create /Groups/_mml Password "*"
  dscl . -create /Users/_mml
  dscl . -create /Users/_mml UniqueID "$id"
  dscl . -create /Users/_mml PrimaryGroupID "$id"
  dscl . -create /Users/_mml UserShell /usr/bin/false
  dscl . -create /Users/_mml NFSHomeDirectory "$HOME_OF_MML"
  dscl . -create /Users/_mml RealName "mac-mobile-lab"
  dscl . -create /Users/_mml Password "*"
  dscl . -create /Users/_mml IsHidden 1
fi
mkdir -p "$HOME_OF_MML"
chown _mml:_mml "$HOME_OF_MML"
chmod 700 "$HOME_OF_MML"

# 2. The owner may run commands as _mml without a password; nothing as root.
rule=$(mktemp)
echo "$OWNER ALL=(_mml) NOPASSWD: ALL" >"$rule"
visudo -cf "$rule" >/dev/null
install -m 0440 -o root -g wheel "$rule" /etc/sudoers.d/mml
rm -f "$rule"

# 3. Awake on power.
pmset -c sleep 0
pmset -a disablesleep 1

# 4. Thunderbolt.
network=$(networksetup -listallnetworkservices | sed 's/^\*//' | grep -i 'thunderbolt bridge' | head -1 || true)
[ -n "$network" ] || { echo "This Mac has no Thunderbolt Bridge in its network settings." >&2; exit 1; }
has_address() { [[ "$(ifconfig bridge0 2>/dev/null)" == *"inet $ADDRESS "* ]]; }
if ! has_address; then
  networksetup -setnetworkserviceenabled "$network" on
  networksetup -setmanual "$network" "$ADDRESS" 255.255.255.0
  for _ in 1 2 3 4 5; do has_address && break; sleep 1; done
  # macOS sometimes keeps the address it made up until the service restarts.
  if ! has_address; then
    networksetup -setnetworkserviceenabled "$network" off
    sleep 2
    networksetup -setnetworkserviceenabled "$network" on
  fi
fi

# The server's folder is inside one that only root can write to, so no other account can put a file there
# first and have it run as _mml. The owner puts the server in it.
mkdir -p "$SERVER"
chown root:wheel "$SUPPORT"
chmod 755 "$SUPPORT"
chown "$OWNER" "$SERVER"
chmod 755 "$SERVER"

# 5. The rig server. It has nothing to run until setup copies it into place, and it won't start before a
# Mac is paired; launchd tries again every 10 seconds.
plist=/Library/LaunchDaemons/$SERVICE.plist
new=$(mktemp)
cat >"$new" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$SERVICE</string>
  <key>UserName</key><string>_mml</string>
  <key>GroupName</key><string>_mml</string>
  <key>WorkingDirectory</key><string>/</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>HOME</key><string>$HOME_OF_MML</string>
    <key>PATH</key><string>/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>ProgramArguments</key>
  <array>
    <string>/opt/homebrew/bin/bun</string>
    <string>$SERVER/mmld.js</string>
    <string>--bind</string><string>$ADDRESS</string>
    <string>--home</string><string>$HOME_OF_MML/.mml</string>
    <string>--rig</string><string>$RIG</string>
    <string>--source</string><string>emulator</string>
    <string>--helper</string><string>$SERVER/mml-helper</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <!-- Emulators outlive a restart of the server; launchd would stop them with it. -->
  <key>AbandonProcessGroup</key><true/>
  <key>StandardOutPath</key><string>$HOME_OF_MML/mmld.log</string>
  <key>StandardErrorPath</key><string>$HOME_OF_MML/mmld.log</string>
</dict>
</plist>
PLIST
plutil -lint "$new" >/dev/null
if ! cmp -s "$new" "$plist" || ! launchctl print "system/$SERVICE" >/dev/null 2>&1; then
  install -m 0644 -o root -g wheel "$new" "$plist"
  launchctl bootout "system/$SERVICE" 2>/dev/null || true
  # One started by hand would keep the port.
  pkill -u _mml -f 'apps/daemon/src/index.ts' || true
  for _ in 1 2 3 4 5; do launchctl bootstrap system "$plist" 2>/dev/null && break; sleep 1; done
  launchctl print "system/$SERVICE" >/dev/null 2>&1 || { echo "launchd did not take the rig server." >&2; exit 1; }
fi
rm -f "$new"

# 6. The big downloads go on after this script has returned. How they ended is in tools.status.
# One installer at a time: a running one is left alone, and its script is not written over.
# Without -q: grep would leave early, and pipefail would read that as not running.
if ps -axww -o command= | grep -xF "/bin/bash $SUPPORT/tools.sh" >/dev/null; then exit 0; fi
cat >"$SUPPORT/tools.sh" <<'TOOLS'
#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")"
finish() { echo "$1" >tools.status; exit 0; }
echo "installing Apple's command line tools" >tools.status
if [ ! -x /Library/Developer/CommandLineTools/usr/bin/git ]; then
  # softwareupdate lists the tools only while this file exists.
  asked=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
  touch "$asked"
  label=$(softwareupdate -l 2>/dev/null | sed -n 's/^ *\* Label: \(Command Line Tools.*\)$/\1/p' | sort -V | tail -1)
  [ -n "$label" ] && softwareupdate -i "$label"
  rm -f "$asked"
  [ -x /Library/Developer/CommandLineTools/usr/bin/git ] || finish "failed: Apple's command line tools did not install"
fi
echo "installing Homebrew" >tools.status
if [ ! -x /opt/homebrew/bin/brew ]; then
  folder=$(mktemp -d)
  curl -fsSL --retry 3 -o "$folder/Homebrew.pkg" https://github.com/Homebrew/brew/releases/latest/download/Homebrew.pkg ||
    finish "failed: Homebrew did not download"
  # Only Homebrew's own signed and notarized package is installed.
  signature=$(pkgutil --check-signature "$folder/Homebrew.pkg") || finish "failed: Homebrew's package is not signed"
  [[ "$signature" == *"(927JGANW46)"* && "$signature" == *"trusted by the Apple notary service"* ]] ||
    finish "failed: Homebrew's package is signed by someone else"
  installer -pkg "$folder/Homebrew.pkg" -target / || finish "failed: Homebrew did not install"
  rm -rf "$folder"
fi
finish done
TOOLS
chmod 755 "$SUPPORT/tools.sh"
if [ -x /Library/Developer/CommandLineTools/usr/bin/git ] && [ -x /opt/homebrew/bin/brew ]; then
  echo "done" >"$SUPPORT/tools.status"
else
  echo "starting" >"$SUPPORT/tools.status"
  nohup /bin/bash "$SUPPORT/tools.sh" >"$SUPPORT/tools.log" 2>&1 </dev/null &
fi
