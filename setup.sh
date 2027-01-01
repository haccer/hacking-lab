#!/bin/bash
# Sets up a hacking lab on Ubuntu, Debian and systems built on them (Intel/AMD or ARM64), in a VM, in WSL or on
# a server. There are three ways to run it:
#
#   bash setup.sh            Asks what you want, then shows the progress. The answers can also be options:
#
#   bash setup.sh --fresh    A fresh lab: the tools, a menu sorted by category, zsh, a wallpaper and dark
#                            theme, and the office, mail, media and game apps removed. Best for a new VM. It needs
#                            the GNOME desktop, so WSL and other desktops get only the tools, and servers get --server.
#   bash setup.sh --tools    Only the tools. Your menus, shell, wallpaper, theme and apps stay as they are.
#   bash setup.sh --server   Only the tools you use in a terminal, for a VPS or anything else without a desktop.
#
# Add software packs to either one with --with, by pack or by name:
#
#   notes      Obsidian, KeePassXC
#   code       VS Code
#   network    FreeRDP, smbclient, ProxyChains, socat
#   terminal   fzf, ripgrep, rlwrap, ExifTool, and zsh (a fresh lab always gets zsh)
#   ai         T3 Code, an app for AI agents, and every AI tool in the README's AI section. Never part of "all".
#
#   bash setup.sh --with notes,network
#   bash setup.sh --tools --with all
#   bash setup.sh --with obsidian,socat
#   bash setup.sh --with all,ai
#
# It asks for your password once, and remembers your choices for updates. Also:
#
#   bash setup.sh --status        Show what worked and what failed.
#   bash setup.sh --user          Only the parts that don't need sudo.
#   bash setup.sh --look          Set the wallpaper and theme again.
#   bash setup.sh --default-look  Go back to your system's own wallpaper and theme.
#
# To update later, run: hacking-lab upgrade. It works from any folder, so you don't have to keep this one.
# Each tool is installed the way its makers say to, and always the newest version, so there are no version numbers
# to maintain. Tools whose published version is far behind come straight from their repo.
# Logs: ~/.hacking-lab/logs and /var/log/hacking-lab
# Copyright 2026 Cody Zacharias. SPDX-License-Identifier: Apache-2.0

SELF=$(readlink -f "$0")
SYS=/var/log/hacking-lab
APT_DONE=/run/hacking-lab-apt-done
STATE=$HOME/.hacking-lab
REPO=$STATE/repo           # our own copy of this repo, for the hacking-lab command
LAB=$STATE/LAB.md          # what was installed
BIN=$HOME/.local/bin
TOOLS=$HOME/tools
LISTS=$HOME/wordlists
CACHE=$STATE/tmp/cache     # what the builds download. It's removed when they're done.
GH=https://github.com
MODE=${LAB_MODE:-$(cat "$STATE/mode" 2>/dev/null)}; MODE=${MODE:-fresh}    # fresh, tools or server
PICKS=${LAB_PICKS-$(cat "$STATE/packs" 2>/dev/null)}                       # optional software

want() { case " $PICKS " in *" $1 "*) return 0 ;; esac; [ "$1" = zsh ] && [ "$MODE" = fresh ]; }
pick() {  # pick NAME,NAME...   adds packs or single tools to what's already picked
  local n x
  for n in ${1//,/ }; do
    case ${n,,} in
      all)      x="obsidian keepassxc vscode freerdp smbclient proxychains socat fzf ripgrep rlwrap exiftool zsh" ;;
      notes)    x="obsidian keepassxc" ;;
      code)     x="vscode" ;;
      network)  x="freerdp smbclient proxychains socat" ;;
      terminal) x="fzf ripgrep rlwrap exiftool zsh" ;;
      ai)       x="t3code promptfoo burp-mcp ghidra-mcp fourfold cloudflare-audit trailofbits" ;;
      t3code|promptfoo|burp-mcp|ghidra-mcp|fourfold|cloudflare-audit|trailofbits) x=${n,,} ;;
      obsidian|keepassxc|vscode|freerdp|smbclient|proxychains|socat|fzf|ripgrep|rlwrap|exiftool|zsh) x=${n,,} ;;
      *) echo "There's no pack called '$n'. The packs are notes, code, network, terminal, all and ai."; exit 1 ;;
    esac
    for x in $x; do case " $PICKS " in *" $x "*) ;; *) PICKS="${PICKS:+$PICKS }$x" ;; esac; done
  done
}

[ "$(uname -s)" = Linux ] || { echo "Run this inside a Linux VM, or in WSL on Windows. It can't set up $(uname -s) itself."; exit 1; }
case $(uname -m) in
  x86_64)        GOARCH=amd64 UARCH=x86_64 RARCH=x86_64  XARCH=x64   BURP=linux ;;
  aarch64|arm64) GOARCH=arm64 UARCH=arm64  RARCH=aarch64 XARCH=arm64 BURP=linuxarm64 ;;
  *) echo "This needs a 64-bit Intel, AMD or ARM CPU. This one is $(uname -m)."; exit 1 ;;
esac

# What this runs on. BASE is the system its packages come from (ubuntu, debian, or empty if it's neither), and SUITE is
# the name of that release. Linux Mint has names of its own, so there SUITE is the release it's built on. Kali and Parrot
# come with their own hacking tools, and this lab is meant to replace them, so they're left out.
read_system() {
  local ID= ID_LIKE= NAME=Linux PRETTY_NAME= VERSION_CODENAME= UBUNTU_CODENAME= DEBIAN_CODENAME=
  . /etc/os-release
  DISTRO=$ID OS=${NAME%% GNU/Linux*} OS_FULL=${PRETTY_NAME:-$NAME}
  case " $ID $ID_LIKE " in
    " kali "*|" parrot "*) BASE= SUITE= ;;
    *" ubuntu "*) BASE=ubuntu SUITE=${UBUNTU_CODENAME:-$VERSION_CODENAME} ;;
    *" debian "*) BASE=debian SUITE=${DEBIAN_CODENAME:-$VERSION_CODENAME} ;;
    *)            BASE= SUITE= ;;
  esac
}
read_system
WSL=; ! grep -qiE 'microsoft|wsl' /proc/sys/kernel/osrelease || WSL=1
# The menu, theme and homepage are made for GNOME. Without it, everything else still works.
headless() { [ -z "$WSL" ] && ! compgen -G '/usr/share/*sessions/*.desktop' > /dev/null && ! command -v gnome-shell > /dev/null; }     # nothing to log in to with a screen
has_desktop() { [ -z "$WSL" ] && ! headless && { [ "$DISTRO" = ubuntu ] || command -v gnome-shell > /dev/null; }; }

# A server gets what "tools" gets, without anything that needs a window or a browser: SERVER is 1, and MODE is tools
GUI_ONLY="obsidian keepassxc vscode freerdp t3code burp-mcp ghidra-mcp"
server_mode() {
  local p keep= gone=; MODE=tools SERVER=1
  for p in $PICKS; do case " $GUI_ONLY " in *" $p "*) gone="$gone $p" ;; *) keep="$keep $p" ;; esac; done
  PICKS=${keep# }; [ -z "$gone" ] || [ -z "$CHOSEN" ] || echo "Left out, because they need a desktop:$gone"
}
mode_name() { if [ -n "$SERVER" ]; then echo server; else echo "$MODE"; fi; }
MEMORY=$(awk '/^(MemTotal|SwapTotal):/ {s += $2} END {print int(s / 1024)}' /proc/meminfo)      # with swap, in MB
SERVER=; LOW=; [ "$MEMORY" -ge 5000 ] || LOW=1      # build one thing at a time

say() { printf '\n== %s\n' "$*"; }

# Malware in a package is usually found within hours, so Python, Ruby and npm packages have to be public for two days.
# pip reads this by itself.
PIP_UPLOADED_PRIOR_TO=$(date -u -d '2 days ago' +%Y-%m-%dT%H:%M:%SZ); export PIP_UPLOADED_PRIOR_TO

release_page() {  # the newest release of OWNER/REPO, from its web page, in the same shape as the API's answer
  python3 -I - "$1" <<'PY'
import json, re, sys, urllib.request
site, repo = "https://github.com/", sys.argv[1]
def page(u): return urllib.request.urlopen(urllib.request.Request(u, headers={"User-Agent": "hacking-lab"}), timeout=30)
tag = page(f"{site}{repo}/releases/latest").geturl().split("/releases/tag/")[1]
assets = []
for m in re.finditer(r'href="/([^"]+/releases/download/[^"]+)"|(sha256:[0-9a-f]{64})', page(f"{site}{repo}/releases/expanded_assets/{tag}").read().decode()):
    if m[1]: assets.append({"name": m[1].split("/")[-1], "browser_download_url": site + m[1]})
    elif assets: assets[-1].setdefault("digest", m[2])
if not assets: sys.exit("No downloads listed for " + repo)
print(json.dumps({"tag_name": urllib.request.unquote(tag), "assets": assets}))
PY
}

latest() {  # latest OWNER/REPO REGEX   prints: tag url sha256
  local cache="$STATE/api/${1//\//_}.json"
  if [ -z "$(find "$cache" -mmin -60 2>/dev/null)" ]; then
    # GitHub's API allows 60 lookups an hour. After that, read the same list from the normal release page.
    wget -q --tries=2 ${GITHUB_TOKEN:+--header="Authorization: Bearer $GITHUB_TOKEN"} \
      -O "$cache.$BASHPID" "https://api.github.com/repos/$1/releases/latest" ||
      release_page "$1" > "$cache.$BASHPID" ||
      { rm -f "$cache.$BASHPID"; echo "GitHub didn't answer for $1." >&2; return 1; }
    touch "$cache.$BASHPID"; mv "$cache.$BASHPID" "$cache"     # wget keeps the server's date, so set today's
  fi
  python3 -I - "$cache" "$2" <<'PY'
import json, re, sys
r = json.load(open(sys.argv[1]))
m = [a for a in r["assets"] if re.search(sys.argv[2], a["name"])]
if not m:
    sys.exit("No download matches %s in %s" % (sys.argv[2], r["tag_name"]))
print(r["tag_name"], m[0]["browser_download_url"], (m[0].get("digest") or "-").replace("sha256:", ""))
PY
}

check_machine() {
  [ -n "$BASE" ] || { echo "This is for Ubuntu, Debian, and systems built on them, like Linux Mint. It doesn't support $OS_FULL."; exit 1; }
  if [ "$(systemd-detect-virt 2>/dev/null)" = none ] && [ -z "$LAB_NOT_A_VM$SERVER" ]; then
    echo "This doesn't look like a VM. To set it up here anyway: LAB_NOT_A_VM=1 bash setup.sh"; exit 1
  fi
}

check_ready() {   # what has to be right before a first install, with how to fix it
  local libc
  if [ "$(id -u)" = 0 ]; then
    if [ -n "$SUDO_USER" ] && [ "$SUDO_USER" != root ]; then echo "Run this as your normal user, without sudo. It asks for your password when it needs it."; exit 1; fi
    # Most VPS companies only give you root
    echo "You're logged in as root. The lab belongs in a normal user's own folder, so the tools don't all run as root."
    echo "Already have a user? Log in as them and run this again. If not, this makes one called \"lab\", and asks you for a password:"
    echo
    echo "  apt update; apt install -y sudo adduser git python3; adduser --gecos '' lab && usermod -aG sudo lab"
    [ ! -s "$HOME/.ssh/authorized_keys" ] || echo "  install -d -m 700 -o lab -g lab /home/lab/.ssh && install -m 600 -o lab -g lab ~/.ssh/authorized_keys /home/lab/.ssh/"
    echo "  su - lab"
    echo
    echo "Then download hacking-lab again as that user, and run it there."
    [ ! -s "$HOME/.ssh/authorized_keys" ] || echo "The second line lets you log in as lab with the SSH key you use now."
    exit 1
  fi
  # The C library is a version number that means the same on every one of these systems
  libc=$(getconf GNU_LIBC_VERSION | cut -d' ' -f2)
  if [ ! -e "$STATE/mode" ] && [ "$(printf '%s\n' 2.39 "$libc" | sort -V | head -1)" != 2.39 ]; then
    echo "$OS_FULL is too old for some of the tools. This needs Ubuntu 24.04, Debian 13, or something built on those or newer."; exit 1
  fi
  if [ ! -d /run/systemd/system ]; then
    if [ -z "$WSL" ]; then echo "This needs systemd, and it isn't running here."
    elif ! grep -qi 'wsl2' /proc/sys/kernel/osrelease && grep -q Microsoft /proc/sys/kernel/osrelease; then
      echo "This is WSL 1, and Docker and the sandbox need WSL 2. In PowerShell, run this, then try again:"
      echo "  wsl --set-version ${WSL_DISTRO_NAME:-$OS} 2"
    else
      echo "This needs systemd, and it's off in this WSL. Turn it on with this:"
      if grep -qs '^\[boot\]' /etc/wsl.conf; then echo "  sudo nano /etc/wsl.conf      and put systemd=true under [boot]"
      else echo "  printf '\n[boot]\nsystemd=true\n' | sudo tee -a /etc/wsl.conf"; fi
      echo "Then run \"wsl --shutdown\" in PowerShell, open $OS again, and run this again."
    fi
    exit 1
  fi
  if [ "$MEMORY" -lt 2700 ] && [ ! -e "$STATE/mode" ]; then      # nuclei's build runs out at 2 GB, and then the system picks what to stop
    echo "There's only $MEMORY MB of memory here, and building the tools takes about 3 GB. This adds 3 GB of swap, which is disk space used as extra memory:"
    echo "  sudo fallocate -l 3G /swapfile && sudo chmod 600 /swapfile && sudo mkswap /swapfile && sudo swapon /swapfile && echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab"
    echo "Then run this again."; exit 1
  fi
  case $(systemd-detect-virt -c) in lxc*|openvz)
    echo "This server is a container, not a full VM. Docker and the sandbox may not work, depending on what its host allows." ;;
  esac
  if ! command -v sudo > /dev/null; then      # Debian leaves it out when you give root a password
    no_sudo; exit 1
  fi
}
no_sudo() {
  echo "This needs sudo, and $USER can't use it yet. Run this and type root's password:"
  echo "  su - -c 'apt install -y sudo && usermod -aG sudo $USER'"
  echo "Then restart, and run this again."
}

# ---------------------------------------------------------------------------
# Part 1: needs sudo
# ---------------------------------------------------------------------------

# Apps a hacking lab doesn't need. Which ones are there depends on the system, and the choices made when installing it.
BLOAT="libreoffice* thunderbird* rhythmbox* shotwell* transmission-* evolution deja-dup simple-scan
  cheese gnome-snapshot totem showtime gnome-calendar gnome-contacts gnome-weather gnome-maps gnome-music
  gnome-tour usb-creator-gtk aisleriot gnome-mahjongg gnome-mines gnome-sudoku
  ubuntu-report ubuntu-insights whoopsie apport popularity-contest"
# Some apps look optional but take the desktop with them, so nothing is removed if one of these would go too.
# On Debian, gnome-core holds the desktop together.
KEEP='^(ubuntu-desktop-minimal|ubuntu-session|gnome-core|gnome-session|gnome-shell|gdm3|gnome-control-center|nautilus|ptyxis|gnome-terminal|network-manager|snapd|sudo|openssh-server|xdg-desktop-portal-gnome)$'

remove_bloat() {
  local p found gone removed=0
  for p in $BLOAT; do
    found=$(dpkg-query -W -f '${db:Status-Status} ${Package}\n' "$p" 2>/dev/null | awk '$1=="installed"{print $2}')
    [ -n "$found" ] || continue
    gone=$(apt-get -s purge $found 2>/dev/null | awk '$1=="Purg"||$1=="Remv"{print $2}')
    if grep -qE "$KEEP" <<< "$gone"; then echo "Keeping $p, because the desktop needs it"; continue; fi
    [ -n "$DRY_RUN" ] && { echo "Would remove:" $gone; continue; }
    apt-get -y -q -o DPkg::Lock::Timeout=600 purge $found && removed=$((removed+1))
  done
  for p in thunderbird; do
    if snap list $p > /dev/null 2>&1 && [ -z "$DRY_RUN" ]; then snap remove $p && removed=$((removed+1)); fi
  done
  echo "Removed $removed"
}

# Ubuntu blocks the sandbox Burp's own browser needs. This is the fix Burp gives: a rule that allows it for that
# one browser, so the sandbox stays on.
burp_browser() {
  local home f=/etc/apparmor.d/burpbrowser
  [ "$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null)" = 1 ] || return 0
  home=$(getent passwd "${SUDO_USER:-root}" | cut -d: -f6); [ -n "$home" ] || return 1
  cat > $f <<E
abi <abi/4.0>,
include <tunables/global>

profile burp-browser $home/BurpSuite/burpbrowser/*/chrome flags=(default_allow) {
  userns,
  include if exists <local/burpbrowser>
}
E
  sync $f    # so a VM that's switched off right after this doesn't end up with an empty file
  apparmor_parser -r $f && [ -s $f ]
}

# Ubuntu's own rule for the program behind the "sandbox" command. It's on from 25.04, and only an example in 24.04.
sandbox_rule() {
  local f=/etc/apparmor.d/bwrap-userns-restrict
  [ "$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null)" = 1 ] && [ ! -e $f ] || return 0
  apt-get -y -q -o DPkg::Lock::Timeout=600 install apparmor-profiles &&
    install -m 644 /usr/share/apparmor/extra-profiles/bwrap-userns-restrict $f && sync $f && apparmor_parser -r $f
}

firefox_home() {   # Firefox opens on the lab's page, with no welcome screens. The homepage can still be changed in its settings.
  local home f=/etc/firefox/policies/policies.json
  home=$(getent passwd "${SUDO_USER:-root}" | cut -d: -f6); [ -n "$home" ] || return 1
  if [ -e $f ] && ! grep -q '/tools/home.html"' $f; then echo "Firefox already has its own policies, so they're left alone."; return 0; fi
  mkdir -p ${f%/*}
  # Without DisableTelemetry, Firefox opens its privacy notice in a second tab
  cat > $f <<E
{ "policies": {
  "Homepage": { "URL": "file://$home/tools/home.html", "Locked": false, "StartPage": "homepage" },
  "OverrideFirstRunPage": "", "OverridePostUpdatePage": "", "DontCheckDefaultBrowser": true, "DisableTelemetry": true,
  "UserMessaging": { "SkipOnboarding": true, "WhatsNew": false, "ExtensionRecommendations": false, "FeatureRecommendations": false, "MoreFromMozilla": false }
} }
E
  # Debian's Firefox can have a settings folder of its own
  if [ -d /etc/firefox-esr ] && [ ! -e /etc/firefox-esr/policies ]; then ln -sfn ../firefox/policies /etc/firefox-esr/policies; fi
  sync $f; [ -s $f ]
}

# Package names differ a little between systems, and not every system has all of them
has_pkg()  { [ -n "$(apt-cache madison "$1" 2>/dev/null)" ]; }
first_of() { local p; for p in "$@"; do if has_pkg "$p"; then echo "$p"; return; fi; done; echo "$1"; }     # none? Then the first one fails, and says so
if_there() { local p; for p in "$@"; do if has_pkg "$p"; then echo "$p"; else echo "$OS doesn't have $p, so it's left out." >&2; fi; done; }
apt_update() {   # a new server is often still updating itself, and apt doesn't wait for that here like it does for installs
  local out _
  for _ in $(seq 60); do
    if out=$(LC_ALL=C apt-get -y -q update 2>&1); then echo "$out"; return 0; fi
    grep -q 'Could not get lock' <<< "$out" || break
    echo "Waiting for the system's own updates to finish."; sleep 10
  done
  echo "$out"; return 1
}
docker_desktop() { [ -n "$WSL" ] && [[ $(readlink -f "$(command -v docker)") = /mnt/wsl/* ]]; }     # Windows' Docker, shared with WSL

system_part() {
  [ "$(id -u)" = 0 ] || { echo "Run: sudo bash setup.sh --system"; exit 1; }
  mkdir -p $SYS/running; : > $SYS/status; chmod 755 $SYS $SYS/running; rm -f $APT_DONE $SYS/running/* $SYS/apt
  exec > >(tee -a $SYS/system.log) 2>&1
  export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
  local apt="apt-get -y -q -o DPkg::Lock::Timeout=600" p helper failed=()

  [ "$MODE" = tools ] || case $(systemd-detect-virt) in          # copy and paste, and screen resizing
    vmware)          helper="open-vm-tools-desktop" ;;
    oracle)          helper="virtualbox-guest-utils virtualbox-guest-x11" ;;
    kvm|qemu|apple)  helper="spice-vdagent qemu-guest-agent" ;;
  esac

  say "System packages"
  : > $SYS/running/system-packages; apt_update
  [ "$MODE" = tools ] || helper="$(if_there $helper fastfetch) $(first_of gnome-shell-extension-apps-menu gnome-shell-extensions) desktop-file-utils"
  want zsh         && helper="$helper zsh zsh-autosuggestions zsh-syntax-highlighting"
  want keepassxc   && helper="$helper keepassxc"
  want freerdp     && helper="$helper freerdp3-x11"
  want smbclient   && helper="$helper smbclient"
  want proxychains && helper="$helper proxychains4"
  want socat       && helper="$helper socat"
  want fzf         && helper="$helper fzf"
  want ripgrep     && helper="$helper ripgrep"
  want rlwrap      && helper="$helper rlwrap"
  want exiftool    && helper="$helper libimage-exiftool-perl"
  local pkgs="ca-certificates curl wget git gnupg unzip xz-utils 7zip tmux jq prips
    bind9-dnsutils openvpn pipx python3-venv python3-dev python3-pip build-essential pkg-config
    cmake ninja-build cargo rustc libssl-dev zlib1g-dev libgmp-dev libpcap-dev libbz2-dev libffi-dev
    libkrb5-dev libreadline-dev libyaml-dev libcurl4-openssl-dev libicu-dev libcapstone-dev
    python3-pyelftools python3-pwntools python3-requests $(first_of openjdk-25-jdk openjdk-21-jdk) $(if_there openjdk-8-jre-headless) php-cli ruby ruby-dev nmap wireshark hashcat
    pocl-opencl-icd krb5-user adb bubblewrap $helper"
  # A server gets Wireshark's terminal version, and a Java without windows. That's about 250 fewer packages.
  [ -z "$SERVER" ] || pkgs=$(sed -E 's/ wireshark / tshark /; s/(openjdk-[0-9]+-jdk) /\1-headless /' <<< "$pkgs" | tr '\n' ' ')
  # Wireshark's package asks if its "wireshark" group may capture traffic. Without that, it only works as root.
  # A Wireshark that was already here keeps its own setting.
  local shark=; if ! dpkg-query -W -f '${Status}' wireshark-common 2>/dev/null | grep -q 'ok installed'; then
    shark=1; echo "wireshark-common wireshark-common/install-setuid boolean true" | debconf-set-selections; fi
  command -v addgroup > /dev/null || $apt install adduser      # Wireshark's package needs it, but doesn't say so. A small Debian doesn't have it.
  # All at once is fast. If one package is missing, fall back to one at a time.
  if ! $apt -o APT::Status-Fd=5 install $pkgs 5> $SYS/apt; then
    # One that's half installed makes apt complain about all the others too, so look at each one itself
    for p in $pkgs; do
      $apt install "$p" || [ "$(dpkg-query -W -f '${db:Status-Status}' "$p" 2>/dev/null)" = installed ] || failed+=("$p"); done
  fi
  if [ -n "$shark" ] && [ -n "$SUDO_USER" ] && [ "$SUDO_USER" != root ] && getent group wireshark > /dev/null; then
    usermod -aG wireshark "$SUDO_USER"; fi
  touch $APT_DONE; rm -f $SYS/running/system-packages; : > $SYS/running/docker
  if [ ${#failed[@]} = 0 ]; then echo "OK system-packages" >> $SYS/status
  else echo "FAILED system-packages: ${failed[*]}" >> $SYS/status; fi

  say "Docker"
  local had; had=$(command -v dockerd)
  (
    set -e; if docker_desktop; then echo "Docker Desktop on Windows already shares its Docker with this WSL."; exit 0; fi
    url=https://download.docker.com/linux/$BASE suite=$SUITE
    # Docker has no packages for Debian testing, but it's close enough to stable Debian to use those.
    [ "$BASE" = ubuntu ] || curl -fsSL -o /dev/null "$url/dists/$suite/Release" || suite=trixie
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL "$url/gpg" -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
    printf 'Types: deb\nURIs: %s\nSuites: %s\nComponents: stable\nArchitectures: %s\nSigned-By: /etc/apt/keyrings/docker.asc\n' \
      "$url" "$suite" "$(dpkg --print-architecture)" > /etc/apt/sources.list.d/docker.sources
    apt_update || true     # one broken source, like an install disc that's gone, fails this but not the rest
    $apt install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  )
  if [ $? = 0 ]; then echo "OK docker"; else echo "FAILED docker"; fi >> $SYS/status; rm -f $SYS/running/docker
  # Docker waits until something uses it, instead of starting with the VM. This is only done once, and never
  # to a Docker that was here before a tools-only install.
  if ! docker_desktop && [ ! -e $SYS/docker-on-demand ] && { [ "$MODE" = fresh ] || [ -z "$had" ]; }; then
    systemctl enable docker.socket && systemctl disable docker.service containerd.service && touch $SYS/docker-on-demand
  fi

  say "Rules for the sandbox and Burp's browser"
  if sandbox_rule; then echo "OK sandbox-rule"; else echo "FAILED sandbox-rule"; fi >> $SYS/status
  [ -n "$SERVER" ] || if burp_browser; then echo "OK burp-browser"; else echo "FAILED burp-browser"; fi >> $SYS/status

  if [ "$MODE" = fresh ]; then
    say "Firefox's homepage"
    if firefox_home; then echo "OK firefox-home"; else echo "FAILED firefox-home"; fi >> $SYS/status
    say "Removing apps you don't need here"
    : > $SYS/running/remove-bloat; remove_bloat; echo "OK remove-bloat" >> $SYS/status; rm -f $SYS/running/remove-bloat
  fi
  if want zsh; then
    if [ -x /usr/bin/zsh ] && [ -n "$SUDO_USER" ] && [ "$SUDO_USER" != root ] && usermod -s /usr/bin/zsh "$SUDO_USER"
    then echo "OK zsh"; else echo "FAILED zsh"; fi >> $SYS/status
  fi

  cat > /usr/local/bin/hacking-lab <<'E'
#!/bin/bash
# Update or change your hacking lab, from any folder. setup.sh makes this file.
setup=$HOME/.hacking-lab/repo/setup.sh
[ -e "$setup" ] || { echo "There's no hacking lab set up for $(id -un)."; exit 1; }
exec bash "$setup" --lab "$@"
E
  chmod 755 /usr/local/bin/hacking-lab

  # The big downloads carry on in the background, so the terminal is free again.
  install -m 755 "$SELF" /usr/local/sbin/hacking-lab-setup
  systemctl reset-failed hacking-lab-big 2>/dev/null
  systemctl is-active -q hacking-lab-big ||
    systemd-run -q --unit=hacking-lab-big --collect --setenv=LAB_MODE="$(mode_name)" --setenv=LAB_PICKS="$PICKS" /bin/bash /usr/local/sbin/hacking-lab-setup --big
  say "The part that needs your password is done"
}

big_part() {
  export DEBIAN_FRONTEND=noninteractive HOME=/root
  STATE=$SYS; mkdir -p $SYS/api
  step() {
    local n=$1; shift; : > "$SYS/running/$n"
    ( set -e; "$@" ) > "$SYS/$n.log" 2>&1
    if [ $? = 0 ]; then echo "OK $n"; else echo "FAILED $n"; fi >> $SYS/status; rm -f "$SYS/running/$n"
  }
  juice() {      # only downloaded. The juice-shop command starts it.
    docker rm -f juice-shop 2>/dev/null || true      # older versions of this script left it running
    docker pull -q bkimminich/juice-shop:latest
  }
  metasploit() {
    local t; t=$(mktemp)
    curl -fsSL "https://raw.githubusercontent.com/rapid7/metasploit-omnibus/master/config/templates/metasploit-framework-wrappers/msfupdate.erb" -o "$t"
    sh "$t" || true
    # Their server swaps files in while a nightly build is published, so apt can fail for a few minutes.
    for _ in 1 2 3 4 5; do
      command -v msfconsole && break
      sleep 60; apt-get update; apt-get -y -q -o DPkg::Lock::Timeout=600 install metasploit-framework || true
    done
    rm -f "$t"; command -v msfconsole
  }
  bloodhound() {
    install -d /opt/bloodhound
    curl -fsSL "https://raw.githubusercontent.com/SpecterOps/BloodHound/main/examples/docker-compose/docker-compose.yml" \
      -o /opt/bloodhound/docker-compose.yml
    docker compose -f /opt/bloodhound/docker-compose.yml pull -q
  }
  obsidian() {   # the sandbox helper has to belong to root, so this can't live in the user's folder
    local t a= tag url sha; [ $GOARCH = arm64 ] && a=-arm64
    read -r tag url sha <<< "$(latest obsidianmd/obsidian-releases "^obsidian-[0-9.]+$a\.tar\.gz$")"; [ -n "$url" ]
    mkdir -p /usr/local/share/applications
    printf '[Desktop Entry]\nType=Application\nName=Obsidian\nComment=Notes for targets, boxes and reports.\nExec=/opt/obsidian/obsidian %%u\nIcon=/opt/obsidian/resources/icon.png\nStartupWMClass=md.obsidian.Obsidian\nMimeType=x-scheme-handler/obsidian;\nCategories=Office;\n' \
      > /usr/local/share/applications/obsidian.desktop
    [ "$(cat /opt/obsidian/.from 2>/dev/null)" != "$tag" ] || return 0
    t=$(mktemp -d); wget -nv --tries=3 -O "$t/o.tar.gz" "$url"; [ "$sha" = - ] || echo "$sha  $t/o.tar.gz" | sha256sum -c --quiet
    rm -rf /opt/obsidian; mkdir /opt/obsidian; tar -xzf "$t/o.tar.gz" -C /opt/obsidian --strip-components=1 --no-same-owner
    chmod 4755 /opt/obsidian/chrome-sandbox; rm -rf "$t"
    ln -sf /opt/obsidian/obsidian /usr/local/bin/obsidian
    echo "$tag" > /opt/obsidian/.from
  }
  vscode() {     # Microsoft's package adds its own repository, so it's updated with everything else
    command -v code && return 0
    local t a=x64; t=$(mktemp -d); [ $GOARCH = arm64 ] && a=arm64
    curl -fsSL "https://update.code.visualstudio.com/latest/linux-deb-$a/stable" -o "$t/code.deb"
    echo "code code/add-microsoft-repo boolean true" | debconf-set-selections
    chmod 755 "$t"; apt-get -y -q -o DPkg::Lock::Timeout=600 install "$t/code.deb"; rm -rf "$t"
  }
  t3code() {     # its own package. It also adds the rule Ubuntu needs to let the app sandbox itself.
    local t tag url sha
    read -r tag url sha <<< "$(latest pingdotgg/t3code "^T3-Code-[0-9.]+-$GOARCH\.deb$")"; [ -n "$url" ]
    [ "$(dpkg-query -W -f '${Version}' t3code 2>/dev/null)" != "${tag#v}" ] || return 0
    t=$(mktemp -d); wget -nv --tries=3 -O "$t/t3code.deb" "$url"; [ "$sha" = - ] || echo "$sha  $t/t3code.deb" | sha256sum -c --quiet
    chmod 755 "$t"; apt-get -y -q -o DPkg::Lock::Timeout=600 install "$t/t3code.deb"; rm -rf "$t"
  }
  chromium() {   # Ubuntu only has it as a snap. The others have a normal package.
    if snap list chromium 2>/dev/null; then return 0; fi
    if has_pkg chromium; then apt-get -y -q -o DPkg::Lock::Timeout=600 install chromium; return; fi
    command -v snap > /dev/null || apt-get -y -q -o DPkg::Lock::Timeout=600 install snapd      # small servers leave it out
    snap install chromium
  }
  [ -n "$SERVER" ] || step juice-shop juice
  want t3code   && step t3code t3code
  want obsidian && step obsidian obsidian
  want vscode   && step vscode vscode
  step chromium chromium      # pphack drives it
  [ -n "$SERVER" ] || step bloodhound bloodhound
  [ -n "$SERVER" ] || step mobsf docker pull -q opensecurity/mobile-security-framework-mobsf:latest
  step metasploit metasploit
  # Nothing is left running, unless the user has a container open
  if [ -e $SYS/docker-on-demand ] && [ -z "$(docker ps -q)" ]; then systemctl stop docker.service containerd.service; fi
  echo "BIG-DONE" >> $SYS/status
}

# ---------------------------------------------------------------------------
# Part 2: no sudo
# ---------------------------------------------------------------------------

run() {  # run NAME COMMAND...   logs it and records whether it worked
  local n=$1 t=$SECONDS rc; shift; : > "$STATE/running/$n"
  ( set -e; "$@" ) > "$STATE/logs/$n.log" 2>&1 < /dev/null; rc=$?
  if [ $rc = 0 ]; then echo "OK $n $((SECONDS-t))s"; else echo "FAILED $n $((SECONDS-t))s"; fi >> "$STATE/status"; rm -f "$STATE/running/$n"
}
bg() {   # same, in the background, with at most $POOL at once
  while [ "$(jobs -rp | wc -l)" -ge "${POOL:-6}" ]; do wait -n; done
  run "$@" &
}

release() {  # release NAME OWNER/REPO REGEX INSTALLER [ARGS]
  local name=$1 info tag url sha dir
  if ! info=$(latest "$2" "$3"); then
    [ -s "$STATE/versions/$name" ] || return 1
    echo "Couldn't look for a newer version, so $(cat "$STATE/versions/$name") stays."; return 0
  fi
  read -r tag url sha <<< "$info"
  if [ "$(cat "$STATE/versions/$name" 2>/dev/null)" = "$tag" ]; then echo "Already on $tag"; return 0; fi
  dir=$(mktemp -d "$STATE/tmp/$name.XXXX")
  wget -nv --tries=3 -O "$dir/${url##*/}" "$url"
  if [ "$sha" = - ]; then echo "No published checksum"; else echo "$sha  $dir/${url##*/}" | sha256sum -c --quiet; fi
  shift 3; local how=$1; shift
  "$how" "$dir/${url##*/}" "$@"
  rm -rf "$dir"; echo "$tag" > "$STATE/versions/$name"
}

unpack() {
  mkdir -p "$2"
  case $1 in *.zip) unzip -q "$1" -d "$2" ;; *) tar -xf "$1" -C "$2" ;; esac
}
raw()  { install -D -m 755 "$1" "$2"; }           # a single file: raw FILE DEST
bins() {                                          # commands in an archive: bins FILE NAME[:NEWNAME]...
  local x="$1.d" b f; unpack "$1" "$x"; shift
  for b in "$@"; do
    f=$(find "$x" -type f -name "${b%%:*}" | head -1); [ -n "$f" ]
    install -m 755 "$f" "$BIN/${b##*:}"
  done
}
tree() {                                          # a whole folder: tree FILE FOLDER
  local x="$1.d"; unpack "$1" "$x"
  while [ "$(ls -A "$x" | wc -l)" = 1 ] && [ -d "$x/$(ls -A "$x")" ]; do x="$x/$(ls -A "$x")"; done
  rm -rf "${TOOLS:?}/$2"; mv "$x" "$TOOLS/$2"
}
clone() {                                         # clone URL FOLDER   the newest code
  if [ ! -d "$2/.git" ]; then rm -rf "$2"; git init -q "$2"; git -C "$2" remote add origin "$1"; fi
  git -C "$2" fetch -q --depth 1 origin HEAD; git -C "$2" checkout -q --detach FETCH_HEAD
}
launcher() { rm -f "$BIN/$1"; printf '#!/bin/sh\n%s\n' "$2" > "$BIN/$1"; chmod +x "$BIN/$1"; }

pip_setup() {   # a pip that can leave out new uploads, because the system's can't. It has to be two days old as well.
  local url sha; mkdir -p "$STATE/pip"
  read -r url sha < <(wget -qO- https://pypi.org/pypi/pip/json | python3 -I -c '
import json, sys
ok = [f for fs in json.load(sys.stdin)["releases"].values() for f in fs
      if f["packagetype"] == "bdist_wheel" and not f["yanked"] and f["upload_time_iso_8601"] < sys.argv[1]]
f = max(ok, key=lambda f: f["upload_time_iso_8601"]); print(f["url"], f["digests"]["sha256"])' "$PIP_UPLOADED_PRIOR_TO")
  rm -f "$STATE"/pip/*.whl; wget -nv -P "$STATE/pip" "$url"; echo "$sha  $STATE/pip/${url##*/}" | sha256sum -c --quiet
  if pipx upgrade-shared --help > /dev/null 2>&1; then PIP_NO_INDEX=1 PIP_FIND_LINKS="$STATE/pip" pipx upgrade-shared
  else      # Ubuntu 24.04's pipx can't do that, so put it where pipx keeps its own
    local shared=$HOME/.local/share/pipx/shared
    [ -x "$shared/bin/python" ] || python3 -m venv "$shared"
    "$shared/bin/python" -m pip install -q --no-index "$STATE"/pip/pip-*.whl
  fi
}
pip_tool() {                                      # pip_tool NAME   from PyPI
  if [ -d "$HOME/.local/share/pipx/venvs/$1" ]; then pipx upgrade "$1"; else pipx install "$1"; fi
}
pip_repo() {                                      # pip_repo NAME OWNER/REPO   from its repo
  local d=$STATE/tmp/src-$1 v; v=$(git ls-remote "$GH/$2" HEAD | cut -f1); [ -n "$v" ]
  if [ "$(cat "$STATE/versions/$1" 2>/dev/null)" = "$v" ]; then return 0; fi
  clone "$GH/$2" "$d"; pipx install --force "$d"; rm -rf "$d"; echo "$v" > "$STATE/versions/$1"
}
venv() { [ -x "$1/bin/python" ] || python3 -m venv "$1"; "$1/bin/python" -m pip install -q --no-index "$STATE"/pip/pip-*.whl; }
venv_tool() {                                     # venv_tool COMMAND REPO SCRIPT PACKAGES...
  local d=$TOOLS/${2##*/} cmd=$1 script=$3; clone "$GH/$2" "$d"; shift 3
  venv "$d/.venv"
  if [ $# -gt 0 ]; then "$d/.venv/bin/pip" install -q -U "$@"
  elif [ -f "$d/requirements.txt" ]; then "$d/.venv/bin/pip" install -q -U -r "$d/requirements.txt"; fi
  [ -f "$d/$script" ]
  launcher "$cmd" "exec '$d/.venv/bin/python' '$d/$script' \"\$@\""
}
gem_tool() {                                      # gem_tool NAME
  # Ruby has no waiting time of its own, so any package under two days old is swapped for the version before
  local old; old=$(gem install "$1" --user-install --explain | too_new)
  [ -z "$old" ] || gem install --user-install -n "$BIN" --no-document --minimal-deps $old
  [ -z "$(gem install "$1" --user-install --minimal-deps --explain | too_new "$1")" ]
  [[ $old = *"$1:"* ]] || gem install "$1" --user-install -n "$BIN" --no-document --minimal-deps
}
too_new() {   # too_new [NAME]   reads Ruby's list of what it would install, and prints an older version of anything too new
  python3 -I -c '
import json, re, sys, urllib.request
for line in sys.stdin:
    m = re.match(r"\s+(\S+?)-(\d[\w.]*)(-\S+)?$", line)
    if not m or m[1] == sys.argv[2]: continue
    every = json.load(urllib.request.urlopen(f"https://rubygems.org/api/v1/versions/{m[1]}.json", timeout=60))
    ok = [v for v in every if v["created_at"] < sys.argv[1] and not v["prerelease"]]
    if not any(v["number"] == m[2] for v in ok): print(m[1] + ":" + max(ok, key=lambda v: v["created_at"])["number"])' "$PIP_UPLOADED_PRIOR_TO" "${1:-}"
}

go_() {
  local v sha; read -r v sha < <(wget -qO- 'https://go.dev/dl/?mode=json' |
    jq -r --arg a $GOARCH '.[0] | .version as $v | .files[] | select(.os=="linux" and .arch==$a and .kind=="archive") | $v+" "+.sha256')
  [ "$(cat "$STATE/versions/go" 2>/dev/null)" != "$v" ] || return 0
  wget -nv -O "$STATE/tmp/go.tgz" "https://dl.google.com/go/$v.linux-$GOARCH.tar.gz"; echo "$sha  $STATE/tmp/go.tgz" | sha256sum -c --quiet
  rm -rf "$HOME/.local/go"; tar -C "$HOME/.local" -xzf "$STATE/tmp/go.tgz"; rm -f "$STATE/tmp/go.tgz"
  ln -sf "$HOME/.local/go/bin/go" "$HOME/.local/go/bin/gofmt" "$BIN/"; echo "$v" > "$STATE/versions/go"
}
go_tool() {   # go_tool PATH@VERSION [NAME]   with "go install". Go checks the code and everything it needs.
  local p=${1%@*} b n mod have; b=$p; [[ $b != */v[0-9] ]] || b=${b%/*}; b=${b##*/}; n=${2:-$b}
  if [ -x "$BIN/$n" ]; then            # already the newest one, built with this Go? Then there's nothing to do.
    read -r mod have < <(go version -m "$BIN/$n" | awk '$1 == "mod" { print $2, $3 }')
    if [ "$(go version "$BIN/$n" | cut -d' ' -f2)" = "$(go env GOVERSION)" ] &&
       [ "$(go list -m -f '{{.Version}}' "$mod@${1#*@}")" = "$have" ]; then echo "Already on $have"; return 0; fi
  fi
  GOBIN=$CACHE/bin go install "github.com/$1"; mv "$CACHE/bin/$b" "$BIN/$n"
  [ "$(du -sm "$CACHE" | cut -f1)" -lt 4000 ] || rm -rf "${GOMODCACHE:?}" "${GOCACHE:?}"     # the downloads add up to 10 GB
}
rust_tool() {                                     # rust_tool OWNER/REPO PACKAGE   from its repo. The system's Rust is too old, so this gets its own.
  local v u f=$STATE/tmp/rustup-init; v=$(git ls-remote "$GH/$1" HEAD | cut -f1); [ -n "$v" ]
  if [ "$(cat "$STATE/versions/$2" 2>/dev/null)" = "$v" ]; then return 0; fi
  export CARGO_HOME=$CACHE/cargo RUSTUP_HOME=$CACHE/rustup CARGO_BUILD_JOBS=$([ -n "$LOW" ] && echo 1 || echo 3) CARGO_PROFILE_RELEASE_LTO=off CARGO_PROFILE_RELEASE_CODEGEN_UNITS=16
  u=https://static.rust-lang.org/rustup/dist/$RARCH-unknown-linux-gnu/rustup-init; wget -nv -O "$f" "$u"
  [ "$(wget -qO- "$u.sha256" | cut -d' ' -f1)" = "$(sha256sum "$f" | cut -d' ' -f1)" ]; chmod +x "$f"
  "$f" -y -q --profile minimal --no-modify-path
  "$CARGO_HOME/bin/cargo" install -q --locked --root "$CACHE/out" --git "$GH/$1" "$2"
  install -m 755 "$CACHE"/out/bin/* "$BIN/"; echo "$v" > "$STATE/versions/$2"
}
foundry() {   # Foundry's own installer. It checks what it downloads.
  mkdir -p "$HOME/.foundry/bin"; wget -nv -O "$HOME/.foundry/bin/foundryup" https://raw.githubusercontent.com/foundry-rs/foundry/HEAD/foundryup/foundryup
  chmod +x "$HOME/.foundry/bin/foundryup"; "$HOME/.foundry/bin/foundryup"
  local b; for b in forge cast anvil chisel foundryup; do ln -sf "$HOME/.foundry/bin/$b" "$BIN/$b"; done
}
burp() {   # Burp updates itself, so this only installs it once
  [ -x "$HOME/BurpSuite/BurpSuite" ] && { burp_font; return; }
  wget -nv -O "$STATE/tmp/burp.sh" "https://portswigger.net/burp/releases/startdownload?product=desktop&type=$BURP"
  sh "$STATE/tmp/burp.sh" -q -dir "$HOME/BurpSuite"; rm -f "$STATE/tmp/burp.sh"
  burp_font
}
burp_font() {   # Burp swaps Ubuntu's font for one that looks thin and uneven. This keeps Ubuntu's.
  local f=$HOME/BurpSuite/user.vmoptions
  grep -qs 'flatlaf.useUbuntuFont' "$f" || echo '-Dflatlaf.useUbuntuFont=true' >> "$f"
}
java8() {   # only for ysoserial. Debian doesn't have it, so it gets Eclipse's build, in a folder of its own.
  if compgen -G '/usr/lib/jvm/java-8-openjdk-*/jre/bin/java' > /dev/null; then echo "The system has it."; return 0; fi
  local a=$XARCH; [ $GOARCH = amd64 ] || a=aarch64
  release java8 adoptium/temurin8-binaries "^OpenJDK8U-jre_${a}_linux_hotspot_.*\.tar\.gz$" tree java8
}
pwndbg_()    { tree "$1" pwndbg; [ -x "$TOOLS/pwndbg/bin/pwndbg" ]; ln -sf "$TOOLS/pwndbg/bin/pwndbg" "$BIN/"; }
jadx_()      { tree "$1" jadx; ln -sf "$TOOLS/jadx/bin/jadx" "$TOOLS/jadx/bin/jadx-gui" "$BIN/"; }
cyberchef_() { tree "$1" cyberchef; ln -sf "$(cd "$TOOLS/cyberchef" && ls CyberChef_v*.html | head -1)" "$TOOLS/cyberchef/CyberChef.html"; }
ghidra_()    { tree "$1" ghidra; launcher ghidra "exec '$TOOLS/ghidra/ghidraRun'"; }
ghidra_native() {   # the release only has Intel files, so ARM64 builds its own
  [ $GOARCH = amd64 ] && return 0
  [ -d "$TOOLS/ghidra/Ghidra/Features/Decompiler/os/linux_arm_64" ] && return 0
  cd "$TOOLS/ghidra/support/gradle"; sh ./gradlew --no-daemon buildNatives
}
john() {   # the system's package isn't the jumbo version, which has the *2john tools
  clone $GH/openwall/john "$TOOLS/john"; cd "$TOOLS/john/src"
  local v; v=$(git rev-parse HEAD); [ "$(cat "$STATE/versions/john" 2>/dev/null)" = "$v" ] && return 0
  ./configure; make -s clean; make -sj"$(nproc)"
  launcher john "exec '$TOOLS/john/run/john' \"\$@\""; echo "$v" > "$STATE/versions/john"
}
firepwn() {   # a web page that has to be built first. Node is only here for that, and goes away again.
  local d=$TOOLS/firepwn t v sha file
  v=$(git ls-remote $GH/0xbigshaq/firepwn-tool HEAD | cut -f1); [ -n "$v" ]
  if [ -e "$d/index.html" ] && [ "$(cat "$STATE/versions/firepwn" 2>/dev/null)" = "$v" ]; then return 0; fi
  t=$(mktemp -d "$STATE/tmp/firepwn.XXXX"); cd "$t"
  read -r sha file < <(wget -qO- https://nodejs.org/dist/latest-v24.x/SHASUMS256.txt | grep "linux-$XARCH\.tar\.xz$")
  wget -nv --tries=3 "https://nodejs.org/dist/latest-v24.x/$file"; echo "$sha  $file" | sha256sum -c --quiet
  mkdir node; tar -xf "$file" -C node --strip-components=1
  git clone -q --depth 1 $GH/0xbigshaq/firepwn-tool src; cd src
  sed -i "s/^const nextConfig = {/&\n  output: 'export',/" next.config.mjs       # plain files, so it runs without Node
  export HOME=$t PATH=$t/node/bin:$PATH NEXT_TELEMETRY_DISABLED=1
  npm install --before="$PIP_UPLOADED_PRIOR_TO" --ignore-scripts --legacy-peer-deps --no-audit --no-fund     # not "npm ci": its lock file leaves out ARM64
  npx --no-install next build
  [ -e out/index.html ]; rm -rf "${d:?}"; mv out "$d"; cd "$TOOLS"; rm -rf "$t"
  launcher firepwn "echo 'Open http://localhost:3001. Press Ctrl+C to stop it.'; exec python3 -I -m http.server 3001 --bind 127.0.0.1 -d '$d' > /dev/null 2>&1"
  echo "$v" > "$STATE/versions/firepwn"
}
node_() {   # the system's Node is too old for promptfoo, so this gets the official one, in a folder of its own
  local d=$HOME/.local/node sha file t; t=$(mktemp -d "$STATE/tmp/node.XXXX")
  read -r sha file < <(wget -qO- https://nodejs.org/dist/latest-v24.x/SHASUMS256.txt | grep "linux-$XARCH\.tar\.xz$"); [ -n "$file" ]
  if [ "$(cat "$STATE/versions/node" 2>/dev/null)" != "$file" ]; then
    wget -nv --tries=3 -O "$t/$file" "https://nodejs.org/dist/latest-v24.x/$file"; (cd "$t"; echo "$sha  $file" | sha256sum -c --quiet)
    mkdir "$t/node"; tar -xf "$t/$file" -C "$t/node" --strip-components=1; rm -rf "$d"; mv "$t/node" "$d"; echo "$file" > "$STATE/versions/node"
  fi
  rm -rf "$t"
  # The commands are only added if there's no other Node here
  local b other; for b in node npm npx; do other=$(command -v $b || true); case $other in ""|"$BIN/$b") ln -sf "$d/bin/$b" "$BIN/$b" ;; esac; done
}
promptfoo() {   # with npm, like its makers say to. It brings a lot of packages, so they stay in its own folder.
  local d=$TOOLS/promptfoo; export PATH="$HOME/.local/node/bin:$PATH"; mkdir -p "$d"
  npm install -g --prefix "$d" --before="$PIP_UPLOADED_PRIOR_TO" --no-audit --no-fund promptfoo
  launcher promptfoo "PATH='$HOME/.local/node/bin':\$PATH exec '$d/bin/promptfoo' \"\$@\""
}
wheel() { pipx install --force "$1"; }             # a Python package from its makers' own download
ghidra_mcp() {   # two halves: an extension the user adds inside Ghidra, and the command their agent talks to
  release ghidra-mcp bethington/ghidra-mcp "^GhidraMCP-[0-9.]+\.zip$" raw "$TOOLS/ghidra-mcp/GhidraMCP.zip"
  release ghidra-mcp-bridge bethington/ghidra-mcp "^ghidra_mcp_bridge-.*\.whl$" wheel
}
fourfold() {   # audits are written inside this folder, so an update never throws the user's own work away
  if [ -d "$TOOLS/fourfold/.git" ]; then git -C "$TOOLS/fourfold" pull -q --ff-only; else git clone -q $GH/defuse/fourfold "$TOOLS/fourfold"; fi
}
h2spacex()  { mkdir -p "$TOOLS/h2spacex"; venv "$TOOLS/h2spacex/.venv"; "$TOOLS/h2spacex/.venv/bin/pip" install -q -U h2spacex; }
krbrelayx() {   # it listens on the ports Windows logs in to, and those need sudo
  local d=$TOOLS/krbrelayx t; venv_tool krbrelayx dirkjanm/krbrelayx krbrelayx.py impacket ldap3 ldap3-ad-auth dnspython
  launcher krbrelayx "case \"\$1\" in ''|-h|--help) s= ;; *) s=sudo ;; esac
exec \$s '$d/.venv/bin/python' '$d/krbrelayx.py' \"\$@\""
  for t in addspn dnstool printerbug; do launcher $t "exec '$d/.venv/bin/python' '$d/$t.py' \"\$@\""; done
}
hadrian() {   # its release leaves out the templates it tests with, so this builds it next to them
  local d=$TOOLS/hadrian v; clone $GH/praetorian-inc/hadrian "$d"; v=$(git -C "$d" rev-parse HEAD)
  if [ "$(cat "$STATE/versions/hadrian" 2>/dev/null)" != "$v" ]; then (cd "$d" && GOBIN=$d/.bin go install ./cmd/hadrian); fi
  launcher hadrian "case \"\$1 \$2\" in 'test rest'|'test graphql'|'test grpc') export HADRIAN_TEMPLATES=\"\${HADRIAN_TEMPLATES:-$d/templates/\$2}\" ;; esac
exec '$d/.bin/hadrian' \"\$@\""
  echo "$v" > "$STATE/versions/hadrian"
}
titus() {   # and its Burp extension, which looks for the command in ~/.titus
  release titus praetorian-inc/titus "^titus-linux-$GOARCH$" raw "$BIN/titus"
  release titus-burp praetorian-inc/titus '^titus-burp-v?[0-9.]+\.jar$' raw "$TOOLS/titus/titus-burp.jar"
  chmod 644 "$TOOLS/titus/titus-burp.jar"; mkdir -p "$HOME/.titus"; ln -sf "$BIN/titus" "$HOME/.titus/titus"
}
responder() {
  venv_tool responder lgandx/Responder Responder.py
  launcher responder "case \"\$1\" in -h|--help|--version) s= ;; *) s=sudo ;; esac
exec \$s '$TOOLS/Responder/.venv/bin/python' '$TOOLS/Responder/Responder.py' \"\$@\""
}
phpggc()    { clone $GH/ambionics/phpggc "$TOOLS/phpggc"; ln -sf "$TOOLS/phpggc/phpggc" "$BIN/"; }
blutter()   { clone $GH/worawit/blutter "$TOOLS/blutter"; launcher blutter "exec python3 '$TOOLS/blutter/blutter.py' \"\$@\""; }
semgrep_rules() {   # without its GitHub settings, because Semgrep reads those as broken rules
  local d=$TOOLS/semgrep-rules; clone $GH/trailofbits/semgrep-rules "$d"
  git -C "$d" sparse-checkout set --no-cone '/*' '!/.github/'
}
lse() {   # its repo keeps the checks for known bugs apart, and its last release is from 2023, so put them in with its own script
  local d; d=$(mktemp -d "$STATE/tmp/lse.XXXX"); clone $GH/diego-treitos/linux-smart-enumeration "$d/lse"; cd "$d/lse"
  bash tools/package_cvs_into_lse.sh; [ "$(wc -c < lse_cve.sh)" -gt "$(wc -c < lse.sh)" ]; bash -n lse_cve.sh
  install -D -m 755 lse_cve.sh "$TOOLS/lse/lse.sh"; cd "$TOOLS"; rm -rf "$d"
}
defihacklabs() { clone $GH/SunWeb3Sec/DeFiHackLabs "$TOOLS/DeFiHackLabs"; cd "$TOOLS/DeFiHackLabs"; git submodule update -q --init --recursive --depth 1; }
exploitdb() {
  clone https://gitlab.com/exploit-database/exploitdb.git "$TOOLS/exploitdb"; ln -sf "$TOOLS/exploitdb/searchsploit" "$BIN/"
  [ -e "$HOME/.searchsploit_rc" ] || sed -E "s#/opt/(exploit-database|exploitdb)#$TOOLS/exploitdb#g" "$TOOLS/exploitdb/.searchsploit_rc" > "$HOME/.searchsploit_rc"
}
assetnote() {   # the full set is about 15 GB of monthly copies, so take the manual lists and the newest month
  local u=https://wordlists-cdn.assetnote.io/data d=$LISTS/assetnote month
  mkdir -p "$d/manual" "$d/automated"
  month=$(wget -qO- $u/automated/ | grep -oE '20[0-9]{2}_[0-9]{2}_[0-9]{2}' | sort -u | tail -1); [ -n "$month" ]
  { wget -qO- $u/manual/    | grep -oE 'href="[^"/]+"'                  | cut -d'"' -f2 | sed 's/^/manual /'
    wget -qO- $u/automated/ | grep -oE "href=\"[^\"/]*${month}[^\"/]*\"" | cut -d'"' -f2 | sed 's/^/automated /'
  } | xargs -P 6 -L 1 bash -c 'get() { wget -nv -c -P "'"$d"'/$0" "'"$u"'/$0/$1"; }; get "$@" || { sleep 5; get "$@"; } || { sleep 15; get "$@"; }'
}
shell_path() {
  local rc line='for d in "$HOME/.local/bin" "$HOME/go/bin"; do case ":$PATH:" in *":$d:"*) ;; *) PATH="$d:$PATH" ;; esac; done'
  if want zsh && [ ! -e "$HOME/.zshrc" ]; then
    cat > "$HOME/.zshrc" <<'E'
HISTFILE=~/.zsh_history HISTSIZE=50000 SAVEHIST=50000
setopt share_history hist_ignore_all_dups hist_ignore_space auto_cd interactive_comments
bindkey -e
mkdir -p ~/.cache; autoload -Uz compinit && compinit -d ~/.cache/zcompdump
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-z}={A-Z}'
# Up and down search your history for what you've already typed
autoload -Uz up-line-or-beginning-search down-line-or-beginning-search
zle -N up-line-or-beginning-search; zle -N down-line-or-beginning-search
for k in '^[[A' '^[OA'; do bindkey "$k" up-line-or-beginning-search; done
for k in '^[[B' '^[OB'; do bindkey "$k" down-line-or-beginning-search; done
bindkey '^[[1;5C' forward-word; bindkey '^[[1;5D' backward-word; bindkey '^[[3~' delete-char
alias ls='ls --color=auto' ll='ls -alh --color=auto' grep='grep --color=auto'
[ -x /usr/bin/fzf ] && . <(fzf --zsh 2>/dev/null)     # Ctrl+R searches your history
PROMPT='%F{magenta}%n@%m%f %F{cyan}%~%f %(?.%F{green}.%F{red})%#%f '
precmd() { print -Pn '\e]0;%n@%m: %~\a' }     # the window's title
# Suggestions from your history (right arrow accepts one), and colours as you type
for f in autosuggestions syntax-highlighting; do
  [ -r /usr/share/zsh-$f/zsh-$f.zsh ] && . /usr/share/zsh-$f/zsh-$f.zsh
done
E
  fi
  # Labs set up before the title line was added get it too, if they still have our prompt
  if grep -qs '^PROMPT=.%F{magenta}%n@%m%f %F{cyan}' "$HOME/.zshrc" && ! grep -q 'precmd' "$HOME/.zshrc"; then
    sed -i "/^PROMPT=.%F{magenta}/a precmd() { print -Pn '\\\\e]0;%n@%m: %~\\\\a' }     # the window's title" "$HOME/.zshrc"
  fi
  for rc in "$HOME/.bashrc" "$HOME/.zshrc"; do
    [ ! -e "$rc" ] || grep -q '# hacking-lab' "$rc" || printf '\n# hacking-lab\n%s\n' "$line" >> "$rc"
  done
  # Some of its payloads can't be built on a newer Java, so this one tool uses Java 8
  launcher ysoserial 'for j in /usr/lib/jvm/java-8-openjdk-*/jre/bin/java "$HOME/tools/java8/bin/java"; do [ -x "$j" ] && exec "$j" -jar "$HOME/tools/ysoserial/ysoserial-all.jar" "$@"; done
echo "ysoserial needs Java 8, and it is not installed. To try again: hacking-lab upgrade" >&2; exit 127'
  [ -z "$SERVER" ] || return 0      # these three are for a browser
  launcher juice-shop "echo 'Open http://127.0.0.1:3000 once it has started. Press Ctrl+C to stop it.'; exec sudo docker run -it --rm --init --name juice-shop -p 127.0.0.1:3000:3000 bkimminich/juice-shop:latest"
  launcher bloodhound "c='sudo docker compose -f /opt/bloodhound/docker-compose.yml'
if [ \"\$1\" = stop ]; then exec \$c stop; fi
\$c up -d && echo 'Open http://127.0.0.1:8080. To stop it: bloodhound stop' && echo \"The first password is in: \$c logs bloodhound\""
  launcher mobsf "echo 'Open http://127.0.0.1:8000 once it has started. Press Ctrl+C to stop it.'; exec sudo docker run -it --rm -p 127.0.0.1:8000:8000 opensecurity/mobile-security-framework-mobsf:latest"
}

wait_apt() { if [ -n "$LAB_WAIT_APT" ]; then until [ -e $APT_DONE ]; do sleep 2; done; fi; }
user_part() {
  [ "$(id -u)" != 0 ] || { echo "Run this part without sudo."; exit 1; }
  mkdir -p "$STATE"/{api,logs,running,tmp,versions} "$BIN" "$TOOLS" "$LISTS" "$HOME/go/bin"
  exec 9> "$STATE/lock"; flock -n 9 || { echo "The setup is already running."; exit 1; }
  rm -rf "$STATE"/tmp/* "$STATE"/running/*; : > "$STATE/status"; echo "START $(date '+%F %T')" >> "$STATE/status"
  # WSL adds Windows' own programs to PATH, and a Windows npm or Python can't build anything here
  [ -z "$WSL" ] || PATH=$(tr : '\n' <<< "$PATH" | grep -v '^/mnt/' | paste -sd:)
  export PATH="$BIN:$HOME/.local/go/bin:$HOME/go/bin:$PATH"
  # Ubuntu's desktop has what the first downloads need. WSL and small installs don't, so they wait for the packages.
  local t; for t in wget python3 unzip xz jq; do command -v $t > /dev/null || { wait_apt; break; }; done
  run own-copy own_copy
  run shell-path shell_path
  run sandbox sandbox_command
  [ "$MODE" = tools ] || { run look look set; run homepage home_page; run fastfetch fastfetch_logo set; }

  # Their makers' own downloads, when that's also the latest version. It's much faster than building them here.
  # pspy and traitor run on other machines, so they come ready for each kind. These don't need the system's packages, so they start right away.
  ( POOL=8
    bg trufflehog   release trufflehog trufflesecurity/trufflehog "_linux_$GOARCH\.tar\.gz$" bins trufflehog
    bg sliver       release sliver BishopFox/sliver "^sliver-server_linux-$GOARCH$" raw "$BIN/sliver-server"
    for t in httpx katana; do bg $t release $t projectdiscovery/$t "^${t}_[0-9.]+_linux_$GOARCH\.zip$" bins $t; done
    bg ffuf         release ffuf ffuf/ffuf "^ffuf_[0-9.]+_linux_$GOARCH\.tar\.gz$" bins ffuf
    bg subjack      release subjack haccer/subjack "^subjack-linux-$GOARCH$" raw "$BIN/subjack"
    bg pphack       release pphack edoardottt/pphack "^pphack_[0-9.]+_linux_$GOARCH\.zip$" bins pphack
    bg sj           release sj BishopFox/sj "^sj_Linux_$UARCH\.tar\.gz$" bins sj
    bg cloudfox     release cloudfox BishopFox/cloudfox "^cloudfox-linux-$GOARCH\.zip$" bins cloudfox
    bg azurehound   release azurehound SpecterOps/AzureHound "^AzureHound_v[0-9.]+_linux_$GOARCH\.zip$" bins azurehound
    for t in proxy agent; do bg ligolo-$t release ligolo-$t nicocha30/ligolo-ng "^ligolo-ng_${t}_[0-9.]+_linux_$GOARCH\.tar\.gz$" bins $t:ligolo-$t; done
    bg safe-chain   safe_chain
    bg titus        titus
    [ -n "$SERVER" ] || bg cyberchef release cyberchef gchq/CyberChef "\.zip$" cyberchef_
    bg ysoserial    release ysoserial frohoff/ysoserial "^ysoserial-all\.jar$" raw "$TOOLS/ysoserial/ysoserial-all.jar"
    bg jadx         release jadx skylot/jadx "^jadx-[0-9.]+\.zip$" jadx_
    [ -n "$SERVER" ] || bg ghidra release ghidra NationalSecurityAgency/ghidra "^ghidra_.*\.zip$" ghidra_
    bg pwndbg       release pwndbg pwndbg/pwndbg "^pwndbg_[0-9.]+_$UARCH-portable" pwndbg_
    for f in linpeas.sh winPEASany.exe winPEASx64.exe winPEASx86.exe winPEAS.bat; do
      bg "peass-$f" release "peass-$f" peass-ng/PEASS-ng "^${f/./\\.}$" raw "$TOOLS/peass/$f"; done
    for f in pspy64 pspy64s pspy32 pspy32s; do
      bg $f release $f DominicBreuker/pspy "^$f$" raw "$TOOLS/pspy/$f"; done
    for f in traitor-amd64 traitor-386; do
      bg $f release $f liamg/traitor "^$f$" raw "$TOOLS/traitor/$f"; done
    bg go        go_
    [ -n "$SERVER" ] || bg burp burp
    # The AI tools, only the ones that were picked. fourfold and Cloudflare's skill need git, so they wait for the packages.
    if want promptfoo || want cloudflare-audit; then ( run node node_; if want promptfoo; then run promptfoo promptfoo; fi ) & fi
    wait ) &
  local downloads=$!

  wait_apt

  # Python tools, each in its own space
  ( export POOL=4
    run pip pip_setup; run git-dumper pip_tool git-dumper    # one at a time, so pipx can set itself up
    for t in recollapse badsecrets reset-tolkien schemathesis clairvoyance semgrep adidnsdump slither-analyzer \
             frida-tools objection hermes-dec; do bg $t pip_tool $t; done
    # Their makers say to use the repo, or the version on PyPI is months behind it
    while read -r name repo; do bg "$name" pip_repo "$name" "$repo"; done <<'E'
impacket fortra/impacket
netexec Pennyw0rth/NetExec
certipy ly4k/Certipy
coercer p0dalirius/Coercer
manspider blacklanternsecurity/MANSPIDER
pacu RhinoSecurityLabs/pacu
gato-x AdnaneKhan/gato-x
aura-inspector google/aura-inspector
E
    wait ) &

  # Tools that run from their own folder, and Ruby tools
  ( POOL=4; until grep -qE '^(OK|FAILED) pip ' "$STATE/status"; do sleep 1; done
    bg sqlmap        venv_tool sqlmap sqlmapproject/sqlmap sqlmap.py
    bg dirsearch     venv_tool dirsearch maurosoria/dirsearch dirsearch.py
    bg foundry       foundry
    bg ssrfmap       venv_tool ssrfmap swisskyrepo/SSRFmap ssrfmap.py dnslib dnspython flask requests tldextract
    bg supplyshark   venv_tool supplyshark haccer/supplyshark supplyshark.py
    bg malicious-pdf venv_tool malicious-pdf jonaslejon/malicious-pdf malicious-pdf.py
    bg responder     responder
    bg krbrelayx     krbrelayx
    bg sccmhunter    venv_tool sccmhunter garrettfoster13/sccmhunter sccmhunter.py
    bg h2spacex      h2spacex
    bg phpggc        phpggc
    bg blutter       blutter
    bg semgrep-rules semgrep_rules
    bg lse           lse
    bg frida-scripts clone $GH/httptoolkit/frida-interception-and-unpinning "$TOOLS/frida-interception-and-unpinning"
    want ghidra-mcp && bg ghidra-mcp ghidra_mcp
    want fourfold && bg fourfold fourfold
    want cloudflare-audit && bg cloudflare-audit clone $GH/cloudflare/security-audit-skill "$TOOLS/security-audit-skill"
    bg evil-winrm    gem_tool evil-winrm
    bg java8         java8
    wait; run wpscan gem_tool wpscan
    wait ) &

  # Tools whose download is behind their code, or doesn't fit every VM, so they're built here. Two lanes, one at a time in each, so a
  # small VM doesn't run out of memory.
  wait_for() { until grep -qE "^(OK|FAILED) $1 " "$STATE/status"; do sleep 1; done; }
  mkdir -p "$CACHE/tmp"                                     # /tmp is in memory, and too small for the big ones
  ( export TMPDIR=$CACHE/tmp
    run heimdall rust_tool Jon-Becker/heimdall-rs heimdall-cli
    run john john
    if [ -z "$SERVER" ]; then run firepwn firepwn; wait_for ghidra; run ghidra-native ghidra_native; fi ) &
  local others=$!
  [ -z "$LOW" ] || wait $others        # with little memory, one lane at a time
  ( export TMPDIR=$CACHE/tmp; wait_for go
    export GOGC=50 GOFLAGS="-p=$([ -n "$LOW" ] && echo 1 || echo 3) -modcacherw" GOMODCACHE=$CACHE/gomod GOCACHE=$CACHE/go
    while read -r name path; do run "$name" go_tool "$path"; done <<'E'
jsluice BishopFox/jsluice/cmd/jsluice@latest
snowpick BishopFox/snowpick@latest
sourcemapper denandz/sourcemapper@latest
hakoriginfinder hakluke/hakoriginfinder@latest
surf assetnote/surf/cmd/surf@latest
vespasian praetorian-inc/vespasian/cmd/vespasian@HEAD
interactsh projectdiscovery/interactsh/cmd/interactsh-client@HEAD
subfinder projectdiscovery/subfinder/v2/cmd/subfinder@HEAD
nuclei projectdiscovery/nuclei/v3/cmd/nuclei@HEAD
E
    run hadrian hadrian ) &
  local gotools=$!

  wait $downloads
  [ "$MODE" = tools ] || run menu-first-pass build_menu       # so the lab is usable while the rest installs

  # The biggest downloads, while the tools are being built
  ( POOL=3
    bg payloadsallthethings clone $GH/swisskyrepo/PayloadsAllTheThings "$LISTS/PayloadsAllTheThings"
    bg exploitdb            exploitdb
    bg defihacklabs         defihacklabs
    bg seclists             clone $GH/danielmiessler/SecLists "$LISTS/SecLists"
    bg assetnote            assetnote
    wait_for nuclei
    bg nuclei-templates     nuclei -update-templates
    wait ) &
  wait $others $gotools; rm -rf "$CACHE"
  wait

  run safe-chain-on safe_chain_on
  if [ -n "$LAB_WAIT_APT" ]; then
    for _ in $(seq 360); do grep -q BIG-DONE $SYS/status 2>/dev/null && break; sleep 5; done
  fi
  [ "$MODE" = tools ] || run menu build_menu
  check_tools
  write_report
  echo "ALL-DONE $(date '+%F %T')" >> "$STATE/status"
  login_note
}

# ---------------------------------------------------------------------------
# The Apps menu, sorted by category. Categories show in the order they appear here.
# ---------------------------------------------------------------------------
# Category | Name | What it opens | Description
#   help CMD    a terminal with the tool's help, then a normal prompt
#   run CMD     a terminal running the tool
#   app CMD     a program with its own window
#   open PATH   a folder, file or web page

menu_entries() { cat <<'E'
Recon|subfinder|help subfinder -h|Finds subdomains from public sources.
Recon|httpx|help httpx -h|Checks which hosts are live and what they run.
Recon|katana|help katana -h|Crawls a site to map its pages and endpoints.
Recon|hakoriginfinder|help hakoriginfinder -h|Finds the real server behind a WAF or proxy, from a list of IP addresses.
Recon|Nmap|help nmap --help|Finds open ports and what's running on them.
Recon|subjack|help subjack -h|Finds subdomains that can be taken over.
Web|Burp Suite|app ~/BurpSuite/BurpSuite|Reads, changes and replays web requests. Learn this one first.
Web|dirsearch|help dirsearch -h|Finds hidden files and folders.
Web|ffuf|help ffuf -h|Fuzzes parameters, virtual hosts and anything else in a request.
Web|REcollapse|help recollapse -h|Generates odd characters that slip past input filters and WAFs.
Web|nuclei|help nuclei -h|Scans for known bugs using community templates.
Web|sqlmap|help sqlmap -h|Finds and exploits SQL injection.
Web|Malicious PDF|help malicious-pdf -h|Makes test PDFs for upload forms, PDF converters and viewers.
Web|interactsh|help interactsh-client -h|Catches DNS and HTTP callbacks, for finding blind bugs like SSRF and XXE.
Web|surf|help surf -h|Filters a list of hosts down to the ones worth targeting through an SSRF.
Web|SSRFmap|help ssrfmap -h|Tests and exploits SSRF from a saved Burp request.
Web|pphack|help pphack -h|Scans for client-side prototype pollution.
Web|Reset Tolkien|help reset-tolkien -h|Finds password reset tokens that are based on the time.
Web|PHPGGC|help phpggc -h|Builds PHP deserialization payloads for common frameworks.
Web|ysoserial|help ysoserial|Builds Java deserialization payloads for common libraries.
Web|WPScan|help wpscan --help|Finds vulnerable WordPress plugins, themes and versions.
Web|firepwn|run firepwn|Checks what a Firebase project lets you read, write and delete.
Web|Juice Shop|run juice-shop|A broken web store you run in your own lab.
Code and APIs|git-dumper|help git-dumper -h|Downloads the source code from an exposed .git folder.
Code and APIs|Sourcemapper|help sourcemapper -h|Rebuilds a site's original JavaScript files from an exposed source map.
Code and APIs|jsluice|help jsluice --help|Pulls links, paths and secrets out of JavaScript files.
Code and APIs|TruffleHog|help trufflehog --help|Finds leaked keys and passwords in code, and checks if they still work.
Code and APIs|Titus|help titus --help|Finds leaked keys and passwords in files, code and Burp traffic.
Code and APIs|Semgrep|help semgrep scan --help|Searches source code for bugs. Trail of Bits' rules are in ~/tools/semgrep-rules.
Code and APIs|supplyshark|help supplyshark -h|Finds unclaimed package names, npm scopes and domains that public code depends on.
Code and APIs|sj|help sj -h|Takes an exposed Swagger file and checks each endpoint for weak authentication.
Code and APIs|Gato-X|help gato-x -h|Finds GitHub Actions workflows that can be exploited.
Code and APIs|badsecrets|help badsecrets -h|Checks if cookies and tokens were signed with a known or weak secret.
Code and APIs|Vespasian|help vespasian --help|Maps a site's API from its traffic, even when there are no docs for it.
Code and APIs|Hadrian|help hadrian --help|Checks if one user can reach another user's data through an API.
Code and APIs|Schemathesis|help schemathesis --help|Sends odd inputs to an API to find crashes and skipped validation.
Code and APIs|Clairvoyance|help clairvoyance -h|Recovers a GraphQL schema when introspection is turned off.
Code and APIs|aura-inspector|help aura-inspector -h|Finds exposed records in Salesforce Experience Cloud sites.
Code and APIs|snowpick|help snowpick -h|Finds data that a ServiceNow site shows to anyone.
Exploitation|searchsploit|help searchsploit -h|Searches Exploit-DB from your terminal.
Exploitation|Metasploit|run msfconsole|Exploits, payloads and listeners.
Exploitation|Sliver|run sliver-server|Controls the machines you've gained access to, from one place.
Exploitation|linPEAS and winPEAS|open ~/tools/peass|Search Linux and Windows for ways to get root or admin.
Exploitation|lse|open ~/tools/lse|Checks Linux for ways to get root, and shows only the serious ones first.
Exploitation|traitor|open ~/tools/traitor|Finds ways to get root on Linux, and can use them for you.
Exploitation|pspy|open ~/tools/pspy|Watches Linux processes and scheduled jobs without needing root.
Passwords and Wordlists|hashcat|help hashcat --help|Cracks hashes fast, using your graphics card.
Passwords and Wordlists|John the Ripper|help john --help|Cracks hashes, and pulls them out of zip files, SSH keys and more.
Passwords and Wordlists|SecLists|open ~/wordlists/SecLists|Wordlists for paths, usernames, passwords and more.
Passwords and Wordlists|Assetnote wordlists|open ~/wordlists/assetnote|Web wordlists for dirsearch and ffuf.
Passwords and Wordlists|PayloadsAllTheThings|open ~/wordlists/PayloadsAllTheThings|Payloads and bypasses for every web bug class.
Internal Networks|Wireshark|app wireshark|Shows the traffic on your network, packet by packet.
Internal Networks|Impacket|help ls ~/.local/share/pipx/venvs/impacket/bin|Python scripts for working with Windows protocols.
Internal Networks|NetExec|help nxc -h|Tests credentials and lists shares across many hosts.
Internal Networks|BloodHound CE|run bloodhound|Draws the paths from the user you have to Domain Admin.
Internal Networks|Evil-WinRM|help evil-winrm -h|Gives you a Windows shell when you have a password or hash.
Internal Networks|Certipy|help certipy -h|Finds and abuses weak certificate services (AD CS).
Internal Networks|Responder|help responder -h|Captures hashes from Windows name lookups on the network.
Internal Networks|adidnsdump|help adidnsdump -h|Lists the internal DNS records, using any domain account.
Internal Networks|Coercer|help coercer --help|Makes a Windows server log in to your machine, so you can relay it.
Internal Networks|krbrelayx|help krbrelayx --help|Relays Kerberos logins, and abuses unconstrained delegation.
Internal Networks|MANSPIDER|help manspider --help|Searches file shares across a network for passwords and other sensitive data.
Internal Networks|SCCMHunter|help sccmhunter --help|Finds and attacks SCCM, which companies use to manage their Windows machines.
Internal Networks|ligolo-ng|help ligolo-proxy -h|Reaches networks behind a machine you've compromised, like a VPN.
Cloud|CloudFox|help cloudfox --help|Shows what an attacker could reach in an AWS, Azure or Google Cloud account.
Cloud|Pacu|help pacu --help|Attacks AWS accounts, with modules for each step.
Cloud|AzureHound|help azurehound --help|Collects Azure and Entra ID data for BloodHound.
Reversing and Mobile|Ghidra|app ghidra|Turns compiled programs back into readable code.
Reversing and Mobile|pwndbg|run pwndbg|Makes GDB far easier to read for exploit work.
Reversing and Mobile|pwntools|help pwn --help|Writes exploits in Python. Start a script with: from pwn import *
Reversing and Mobile|jadx|app jadx-gui|Turns Android apps back into Java.
Reversing and Mobile|hermes-dec|help hbc-decompiler -h|Decompiles React Native apps built with Hermes.
Reversing and Mobile|Blutter|help blutter -h|Reverses Flutter apps. Android arm64 only.
Reversing and Mobile|MobSF|run mobsf|Scans Android and iOS apps and reports what it finds.
Reversing and Mobile|Frida|help frida --help|Changes how an app behaves while it runs.
Reversing and Mobile|Frida interception scripts|open ~/tools/frida-interception-and-unpinning|Ready-made Frida scripts that get past certificate pinning.
Reversing and Mobile|Objection|help objection --help|Explores and tests mobile apps from your terminal, built on Frida.
Smart Contracts|Foundry|help forge --help|Builds, tests and forks contracts.
Smart Contracts|Slither|help slither --help|Checks Solidity and Vyper code for known problems.
Smart Contracts|heimdall-rs|help heimdall --help|Decompiles contracts that have no published source.
Smart Contracts|DeFiHackLabs|open ~/tools/DeFiHackLabs|Real DeFi hacks, rebuilt in Foundry so you can run and study them.
Utilities|CyberChef|open ~/tools/cyberchef/CyberChef.html|Encodes, decodes and converts almost anything, in your browser.
Utilities|sandbox|help sandbox --help|Runs code you don't trust, where it can't see your files or use the internet.
Utilities|tmux|run tmux|Many terminals in one window, and they keep running if you disconnect.
E
  # Only what was picked. The ones with their own window are under Everyday Apps, set in build_menu.
  want freerdp     && echo "Internal Networks|FreeRDP|help xfreerdp3 --help|Remote desktop into Windows machines."
  want smbclient   && echo "Internal Networks|smbclient|help smbclient --help|Browses Windows file shares."
  want proxychains && echo "Internal Networks|ProxyChains|help proxychains4 -h|Sends any tool through a proxy or a machine you've compromised."
  want socat       && echo "Internal Networks|socat|help socat -h|Connects and forwards almost anything."
  want promptfoo   && echo "AI|promptfoo|help promptfoo --help|Tests chatbots and AI agents for prompt injection and data leaks."
  want fzf         && echo "Utilities|fzf|help fzf --help|Searches your history and files as you type."
  want ripgrep     && echo "Utilities|ripgrep|help rg --help|Searches huge folders fast."
  want rlwrap      && echo "Utilities|rlwrap|help rlwrap --help|Adds arrow keys and history to a basic shell."
  want exiftool    && echo "Utilities|ExifTool|help exiftool -ver|Reads hidden details in photos and documents."
  return 0
}

whole() { [ -e "$1/setup.sh" ] && [ -e "$1/AGENTS.md" ] && [ -e "$1/theme/menu/extension.js" ] && [ -e "$1/wallpapers/dot-field-dark.jpg" ]; }
get_repo() {     # puts the newest version of this repo in $REPO. If anything goes wrong, the one that's there stays.
  local t; mkdir -p "$STATE"; t=$(mktemp -d "$STATE/new.XXXX")
  # wget, because a new Ubuntu doesn't have curl yet when this runs
  if wget -q --tries=3 --timeout=30 -O "$t/repo.tar.gz" $GH/haccer/hacking-lab/archive/refs/heads/main.tar.gz && mkdir "$t/repo" &&
     tar -xzf "$t/repo.tar.gz" -C "$t/repo" --strip-components=1 && whole "$t/repo" && bash -n "$t/repo/setup.sh"
  then rm -rf "$REPO"; mv "$t/repo" "$REPO"; rm -rf "$t"; else rm -rf "$t"; return 1; fi
}
own_copy() {     # keeps a copy of this repo, so the hacking-lab command works without the folder it came in
  local from=${SELF%/*} f; [ "$from" != "$REPO" ] || return 0
  if whole "$from"; then
    rm -rf "$REPO"; mkdir -p "$REPO"
    for f in setup.sh AGENTS.md README.md LICENSE NOTICE licenses theme wallpapers; do [ ! -e "$from/$f" ] || cp -R "$from/$f" "$REPO/"; done
  else get_repo; cp "$SELF" "$REPO/setup.sh"; fi      # only the script is here, so the rest gets downloaded
}
theme_files() {  # sets THEME to a folder with theme/ and wallpapers/: this repo if it's here, else our copy of it
  THEME=${SELF%/*}; whole "$THEME" || { THEME=$REPO; whole "$THEME" || get_repo; }
}

lab() {          # the hacking-lab command
  local cmd=${1:-help}; [ $# = 0 ] || shift
  [ "$(id -u)" != 0 ] || { echo "Run it without sudo. It asks for your password when it needs it."; exit 1; }
  cd ~ || exit 1
  case $cmd in
    upgrade|update|add)
      if [ $cmd = add ]; then
        [ $# != 0 ] || { echo "Say what to add, like: hacking-lab add ai"; echo "Packs: notes, code, network, terminal, ai. You can also name one app or tool, like obsidian or t3code."; exit 1; }
        set -- --with "$(IFS=,; echo "$*")"
      else set --; fi
      if [ -e "$STATE/lock" ] && ! flock -n "$STATE/lock" true; then echo "It's already running."; follow; return; fi
      echo "Getting the newest setup."
      get_repo 2>/dev/null || { echo "It didn't download properly, so nothing changed. Check your internet connection and try again."; exit 1; }
      LAB_NOT_A_VM=1 exec bash "$REPO/setup.sh" "$@" ;;      # they said yes to this computer the first time
    status)           exec bash "$SELF" --status ;;
    look)             exec bash "$SELF" --look ;;
    default-look|ubuntu-look) exec bash "$SELF" --default-look ;;      # ubuntu-look is its old name
    info)  cat "$LAB" 2>/dev/null || { echo "The setup hasn't finished yet. See how far it is with: hacking-lab status"; exit 1; } ;;
    guide) # for the user's AI agent: what to do, what each add-on is, and what was picked
      echo "Help the user with their AI add-ons. LAB.md and the AI section of README.md are included below."; echo
      sed -n '/^## Adding AI add-ons/,/^## Changing/{/^## Changing/!p;}' "$REPO/AGENTS.md"
      echo "# From README.md"; echo; sed -n '/^## AI$/,/^## Wordlists/{/^## Wordlists/!p;}' "$REPO/README.md"
      echo "# LAB.md"; echo; cat "$LAB" 2>/dev/null || echo "The setup hasn't finished yet." ;;
    help|-h|--help) lab_help ;;
    *) echo "There's no '$cmd'."; echo; lab_help; exit 1 ;;
  esac
}
lab_help() {
  cat <<'E'
hacking-lab upgrade       Update everything, with the choices you already made
hacking-lab add ai        Add a pack, an app or a tool
hacking-lab info          What's installed, and how to use it
hacking-lab status        What worked and what failed
hacking-lab look          Set the wallpaper and theme again
hacking-lab default-look  Go back to your system's own wallpaper and theme
hacking-lab guide         Instructions for your AI agent, to connect your AI add-ons
E
}


MENU_LOOK=$HOME/.local/share/gnome-shell/extensions/hacking-lab-menu@xen.world
menu_look() {   # GNOME skips it on a version it wasn't made for, and the plain menu stays
  [ -e "$THEME/theme/menu/extension.js" ] && mkdir -p "$MENU_LOOK" && cp "$THEME"/theme/menu/* "$MENU_LOOK/"
}

build_menu() {
  # The menu only hands lab-open a tool's short name. Anything starting with a dash would be
  # read by Ubuntu's terminal launcher instead of the tool.
  cat > "$BIN/lab-open" <<'E'
#!/bin/bash
# lab-open NAME   opens a tool from the Apps menu in a terminal
export PATH="$HOME/.local/bin:$HOME/go/bin:$PATH"
sh=$(getent passwd "$(id -un)" | cut -d: -f7); sh=${sh:-/bin/bash}
IFS=$'\t' read -r _ kind name about cmd < <(grep -m1 "^$1"$'\t' "$HOME/.local/share/hacking-lab/menu.tsv")
[ -n "$cmd" ] || { echo "There's no tool called '$1' in the menu."; exec "$sh"; }
cd ~
printf '\033]0;%s\007\033[1m%s\033[0m  %s\n\033[35m$\033[0m %s\n\n' "$name" "$name" "$about" "$cmd"
if [ "$kind" = run ]; then eval "$cmd"
else (cd "$(mktemp -d)" && eval "timeout 30 $cmd" < /dev/null 2>&1); fi
# Put the title back, because Ubuntu's terminal remembers it for the next window
printf '\033]0;%s@%s: ~\007\n' "$(id -un)" "$(hostname)"; exec "$sh"
E
  chmod +x "$BIN/lab-open"
  local table; table=$(mktemp); menu_entries > "$table"
  export PATH="$BIN:$HOME/go/bin:$PATH" DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}"
  theme_files || echo "Couldn't get the theme's icons, so the menu uses plain ones."
  python3 -I - "$table" "$THEME/theme/icons" "$DISTRO" <<'PY'
import ast, glob, os, re, shutil, subprocess, sys, zipfile
home = os.path.expanduser("~")
share = home + "/.local/share"
apps, dirs, menus, icons, data = (share + "/applications", share + "/desktop-directories", home + "/.config/menus",
                                  share + "/hacking-lab/icons", share + "/hacking-lab")
for d in (apps, dirs, menus, icons):
    os.makedirs(d, exist_ok=True)
for f in glob.glob(apps + "/lab-*.desktop") + glob.glob(dirs + "/lab-*.directory") + [menus + "/applications-merged/hacking-lab.menu"]:
    if os.path.exists(f):
        os.remove(f)

# One icon per category, from theme/icons. The last one is for the apps that were already here.
rest = "Ubuntu Apps" if sys.argv[3] == "ubuntu" else "Other Apps"
order = ["Recon", "Web", "Code and APIs", "Exploitation", "Passwords and Wordlists", "Internal Networks", "Cloud",
         "Reversing and Mobile", "Smart Contracts", "AI", "Utilities", "Everyday Apps", rest]
slugify = lambda s: re.sub(r"[^a-z0-9]+", "-", s.lower()).strip("-")
icon_of = {}
for cat in order:
    icon_of[cat], drawn = f"{icons}/{slugify(cat)}.svg", f"{sys.argv[2]}/{slugify('Ubuntu Apps' if cat == rest else cat)}.svg"
    if os.path.exists(drawn):
        shutil.copyfile(drawn, icon_of[cat])
    elif not os.path.exists(icon_of[cat]):
        icon_of[cat] = "utilities-terminal"      # the system's own icon, so the menu still works

# Programs with their own window: the name their window goes by, so the dock knows which app it is,
# and the icon inside their own files
windows = {"Burp Suite": ("install4j-burp-StartBurp", "", ""),
           "Ghidra": ("ghidra-Ghidra", "/tools/ghidra/Ghidra/Framework/Gui/lib/Gui.jar", "images/GhidraIcon256.png"),
           "jadx": ("jadx-gui-JadxGUI", "/tools/jadx/lib/jadx-*-all.jar", "logos/jadx-logo.svg"),
           "Wireshark": ("org.wireshark.Wireshark", "", "org.wireshark.Wireshark")}      # its icon comes with its package
def own_icon(name, fallback):
    _, jar, inside = windows.get(name, ("", "", ""))
    if inside and not jar:
        return inside
    try:
        found = f"{icons}/{slugify(name)}{os.path.splitext(inside)[1]}"
        data_ = zipfile.ZipFile(glob.glob(home + jar)[0]).read(inside)
        open(found, "wb").write(data_)
        return found
    except (IndexError, KeyError, OSError, zipfile.BadZipFile):
        return fallback

q = lambda s: '"' + re.sub(r'(["`$\\])', r"\\\1", s).replace("%", "%%") + '"'
folders, skipped, table = {}, [], []
for line in open(sys.argv[1]):
    cat, name, action, comment = line.rstrip("\n").split("|")
    kind, typed = action.split(" ", 1)
    cmd = [os.path.expanduser(c) for c in typed.split()]
    if kind == "open":
        ok = cmd[0].startswith("http") or os.path.exists(cmd[0])
    else:
        full = shutil.which(cmd[0]); cmd[0] = full or cmd[0]
        ok = bool(full) and all(os.path.exists(c) for c in cmd[1:] if c.startswith("/"))
    if not ok:
        skipped.append(name); continue
    slug, icon, term = slugify(name), icon_of[cat], "false"
    if kind in ("help", "run"):
        run, term = [home + "/.local/bin/lab-open", slug], "true"
        table.append("\t".join((slug, kind, name, comment, typed)))
    elif kind == "app":
        run, icon = cmd, own_icon(name, icon)
        for own in glob.glob(apps + "/install4j*BurpSuite*.desktop") if "Burp" in name else []:
            txt = open(own).read(); m = re.search(r"^Icon=(.+)$", txt, re.M); icon = m[1] if m else icon
            # ours replaces it, so it isn't listed twice in the menu or the dock
            new = re.sub(r"^StartupWMClass=.*\n?", "", txt, flags=re.M).rstrip("\n") + "\n"
            if "NoDisplay=" not in new:
                new += "NoDisplay=true\n"
            if new != txt:
                open(own, "w").write(new)
    else:
        run = ["xdg-open"] + cmd
    with open(f"{apps}/lab-{slug}.desktop", "w") as f:
        f.write(f"[Desktop Entry]\nType=Application\nName={name}\nComment={comment}\nExec={' '.join(map(q, run))}\n"
                f"Terminal={term}\nIcon={icon}\nCategories=X-HackingLab;X-HackingLab-{slugify(cat)};\n"
                + (f"StartupWMClass={windows[name][0]}\n" if name in windows else ""))
    folders.setdefault(cat, []).append(f"lab-{slug}.desktop")
open(data + "/menu.tsv", "w").write("\n".join(table) + "\n")

# The menu in the top bar: the lab's categories in order, then the apps it adds, then everything else under "Ubuntu Apps" or "Other Apps"
everyday = ["obsidian.desktop", "org.keepassxc.KeePassXC.desktop", "com.microsoft.VSCode.desktop", "code.desktop",
            "code_code.desktop", "chromium_chromium.desktop", "chromium.desktop"]
ai_apps = ["t3code.desktop"]      # it has its own window and icon, so its own entry goes in the AI category
if os.path.exists("/usr/share/applications/t3code.desktop"):
    folders.setdefault("AI", [])
twice = ["chromium_daemon.desktop", "xfreerdp.desktop", "org.wireshark.Wireshark.desktop"]      # already in the menu under another entry
if any(os.path.exists(f"{d}/{f}") for f in everyday for d in
       ("/usr/share/applications", "/usr/local/share/applications", "/var/lib/snapd/desktop/applications", apps)):
    folders["Everyday Apps"] = []
names = lambda files: "".join(f"<Filename>{f}</Filename>" for f in files)
cats = [c for c in order if c in folders] + [rest]
xml = ['<!DOCTYPE Menu PUBLIC "-//freedesktop//DTD Menu 1.0//EN"',
       ' "http://www.freedesktop.org/standards/menu-spec/1.0/menu.dtd">', "<!-- Made by hacking-lab -->",
       "<Menu>", "  <Name>Applications</Name>", "  <DefaultAppDirs/>", "  <DefaultDirectoryDirs/>"]
for cat in cats:
    with open(f"{dirs}/lab-{slugify(cat)}.directory", "w") as f:
        f.write(f"[Desktop Entry]\nType=Directory\nName={cat}\nIcon={icon_of[cat]}\n")
    rule = (f"<Include><All/></Include><Exclude><Category>X-HackingLab</Category>{names(everyday + ai_apps + twice)}</Exclude>" if cat == rest
            else f"<Include>{names(everyday)}</Include>" if cat == "Everyday Apps"
            else f"<Include><Category>X-HackingLab-{slugify(cat)}</Category>{names(ai_apps) if cat == 'AI' else ''}</Include>")
    xml.append(f"  <Menu><Name>{cat}</Name><Directory>lab-{slugify(cat)}.directory</Directory>{rule}</Menu>")
xml += ["  <Layout>"] + [f"    <Menuname>{c}</Menuname>" for c in cats] + ["  </Layout>", "</Menu>", ""]
target = menus + "/gnome-applications.menu"
if os.path.exists(target) and "Made by hacking-lab" not in open(target).read():
    os.rename(target, target + ".before-hacking-lab")
open(target, "w").write("\n".join(xml))
print("Menu:", sum(map(len, folders.values())), "entries. Not installed yet:", ", ".join(skipped) or "none")

def get(schema, key):
    r = subprocess.run(["gsettings", "get", schema, key], capture_output=True, text=True)
    return ast.literal_eval(r.stdout.strip().replace("@as ", "")) if r.returncode == 0 else None
def put(schema, key, value):
    subprocess.run(["gsettings", "set", schema, key, str(value)], check=True)

ext = get("org.gnome.shell", "enabled-extensions")
if ext is None:
    print("No GNOME desktop here, so only the menu files were written."); sys.exit()
uid = "apps-menu@gnome-shell-extensions.gcampax.github.com"
if uid not in ext:
    put("org.gnome.shell", "enabled-extensions", ext + [uid])
# The menu is the way in, so the app grid is left alone. This only clears what earlier versions put there.
base = "org.gnome.desktop.app-folders"
old = get(base, "folder-children")
for fid in [c for c in old if c.startswith("lab-")]:
    subprocess.run(["gsettings", "reset-recursively", f"{base}.folder:/org/gnome/desktop/app-folders/folders/{fid}/"])
if any(c.startswith("lab-") for c in old):
    put(base, "folder-children", [c for c in old if not c.startswith("lab-")])
    subprocess.run(["gsettings", "reset", "org.gnome.shell", "app-picker-layout"])
PY
  local rc=$?; rm -f "$table"
  menu_look     # keeps it up to date. "look" is what turns it on.
  return $rc
}

# ---------------------------------------------------------------------------
# The look: wallpaper, dark mode, dock and terminal colours
# ---------------------------------------------------------------------------

look_settings() { cat <<E
org.gnome.desktop.background picture-uri 'file://$PIC'
org.gnome.desktop.background picture-uri-dark 'file://$PIC'
org.gnome.desktop.background picture-options 'zoom'
org.gnome.desktop.background primary-color '#070709'
org.gnome.desktop.interface color-scheme 'prefer-dark'
org.gnome.desktop.interface accent-color 'purple'
org.gnome.desktop.interface gtk-theme 'Yaru-purple-dark'
org.gnome.desktop.interface icon-theme 'Yaru-purple-dark'
org.gnome.desktop.peripherals.mouse natural-scroll true
org.gnome.shell.extensions.dash-to-dock dock-position 'BOTTOM'
org.gnome.shell.extensions.dash-to-dock extend-height false
org.gnome.shell.extensions.dash-to-dock dash-max-icon-size 32
org.gnome.shell.extensions.dash-to-dock custom-background-color true
org.gnome.shell.extensions.dash-to-dock background-color '#14141c'
org.gnome.shell.extensions.dash-to-dock transparency-mode 'FIXED'
org.gnome.shell.extensions.dash-to-dock background-opacity 0.7
org.gnome.shell.extensions.dash-to-dock show-trash false
org.gnome.shell.extensions.dash-to-dock show-mounts false
org.gnome.shell.extensions.dash-to-dock show-show-apps-button false
org.gnome.shell.extensions.ding show-home false
org.gnome.shell favorite-apps ['$TERM_APP', '$FIREFOX_APP', 'lab-burp-suite.desktop', 'org.gnome.Nautilus.desktop']
E
}

home_page() {   # the page Firefox opens on. firefox_home points Firefox at it.
  theme_files || { echo "Couldn't download the homepage."; return 1; }
  mkdir -p "$TOOLS"; sed "s|__HOME__|$HOME|g" "$THEME/theme/home.html" > "$TOOLS/home.html"
}
fastfetch_logo() {  # fastfetch_logo [set|force|reset]   our flask in fastfetch, unless the user has their own design
  local conf=${XDG_CONFIG_HOME:-$HOME/.config}/fastfetch art=$HOME/.local/share/hacking-lab/flask.txt f
  for f in "$conf"/config.json*; do
    [ ! -e "$f" ] || grep -q '^// From hacking-lab' "$f" || { echo "fastfetch already has its own design, so left alone."; return 0; }
  done
  if [ "$1" = reset ]; then rm -f "$conf/config.jsonc" "$art"; return; fi
  [ "$1" != set ] || [ ! -e "$STATE/fastfetch-done" ] || { echo "Already set once, so left alone."; return 0; }
  theme_files || { echo "Couldn't download the logo."; return 1; }
  mkdir -p "$conf" "${art%/*}" && cp "$THEME/theme/fastfetch/flask.txt" "$art" &&
    sed "s|__HOME__|$HOME|g" "$THEME/theme/fastfetch/config.jsonc" > "$conf/config.jsonc" && touch "$STATE/fastfetch-done"
}
look() {  # look [set|force|reset]   "set" only does it once, so an update never undoes the user's own changes
  export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}"
  command -v gsettings > /dev/null || return 0
  [ "$1" != set ] || [ ! -e "$STATE/look-done" ] || { echo "Already set once, so left alone."; return 0; }
  PIC=$HOME/.local/share/backgrounds/dot-field.jpg TERM_APP=org.gnome.Ptyxis.desktop
  if ! command -v ptyxis > /dev/null; then
    TERM_APP=org.gnome.Terminal.desktop
    command -v gnome-terminal > /dev/null || ! command -v kgx > /dev/null || TERM_APP=org.gnome.Console.desktop
  fi
  FIREFOX_APP=firefox_firefox.desktop     # Ubuntu's snap. The others have a normal package.
  if [ ! -e /var/lib/snapd/desktop/applications/$FIREFOX_APP ]; then
    for icon in firefox firefox-esr; do [ ! -e /usr/share/applications/$icon.desktop ] || FIREFOX_APP=$icon.desktop; done
  fi
  local schema key value id pals term icon
  if [ "$1" != reset ]; then
    theme_files || { echo "Couldn't download the theme."; return 1; }
    mkdir -p "${PIC%/*}"; cp "$THEME"/wallpapers/* "${PIC%/*}/"    # all of them, so they're in Settings > Appearance
    menu_look
  fi
  while read -r schema key value; do
    gsettings writable "$schema" "$key" > /dev/null 2>&1 || continue    # other versions of GNOME don't have all of these
    # Only Ubuntu comes with the purple theme. Without it, dark mode still works.
    case $value in *Yaru*) [ "$1" = reset ] || [ "$DISTRO" = ubuntu ] || [ -d /usr/share/themes/Yaru-purple-dark ] || continue ;; esac
    if [ "$1" = reset ]; then gsettings reset "$schema" "$key"; else gsettings set "$schema" "$key" "$value"; fi
  done < <(look_settings)

  # The terminal's icon: a copy of the system's entry for it, in the user's own folder, with ours in it
  term=$HOME/.local/share/applications/$TERM_APP icon=$HOME/.local/share/hacking-lab/icons/terminal.svg
  if [ ! -e "$term" ] || grep -q '^X-HackingLab=' "$term"; then
    rm -f "$term"
    if [ "$1" != reset ] && [ -e "/usr/share/applications/$TERM_APP" ]; then
      mkdir -p "${term%/*}" "${icon%/*}"; cp "$THEME/theme/icons/terminal.svg" "$icon"
      sed "s|^Icon=.*|Icon=$icon|; s|^\[Desktop Entry\]|&\nX-HackingLab=true|" "/usr/share/applications/$TERM_APP" > "$term"
    fi
  fi

  python3 -I - "$1" "$MENU_LOOK" <<'PY'
import ast, os, subprocess, sys
key, uid = ["org.gnome.shell", "enabled-extensions"], os.path.basename(sys.argv[2])
r = subprocess.run(["gsettings", "get", *key], capture_output=True, text=True)
if r.returncode == 0:
    old = ast.literal_eval(r.stdout.strip().replace("@as ", ""))
    new = [e for e in old if e != uid] + ([uid] if sys.argv[1] != "reset" and os.path.isdir(sys.argv[2]) else [])
    if new != old: subprocess.run(["gsettings", "set", *key, str(new)])
PY

  if command -v ptyxis > /dev/null; then
    pals=$HOME/.local/share/org.gnome.Ptyxis/palettes; mkdir -p "$pals"
    [ "$1" = reset ] || cp "$THEME/theme/hacking-lab.palette" "$pals/"
    id=$(gsettings get org.gnome.Ptyxis default-profile-uuid | tr -d "'")
    if [ -z "$id" ]; then      # the terminal hasn't been opened yet, so it has no profile
      id=$(tr -d - < /proc/sys/kernel/random/uuid)
      gsettings set org.gnome.Ptyxis profile-uuids "['$id']"; gsettings set org.gnome.Ptyxis default-profile-uuid "$id"
    fi
    if [ "$1" = reset ]; then gsettings reset "org.gnome.Ptyxis.Profile:/org/gnome/Ptyxis/Profiles/$id/" palette
    else gsettings set "org.gnome.Ptyxis.Profile:/org/gnome/Ptyxis/Profiles/$id/" palette hacking-lab; fi
  fi
  if [ "$1" = reset ]; then rm -f "$STATE/look-done"; echo "Back to $OS's own look."; else touch "$STATE/look-done"; echo "Look set."; fi
}

# ---------------------------------------------------------------------------
# Results
# ---------------------------------------------------------------------------

safe_chain() {   # it keeps its own files next to its program, so it goes in the folder its makers use
  release safe-chain AikidoSec/safe-chain "^safe-chain-linux-$XARCH$" raw "$HOME/.safe-chain/bin/safe-chain"
  ln -sf "$HOME/.safe-chain/bin/safe-chain" "$BIN/safe-chain"
}
safe_chain_on() {   # checks pip and npm packages before they install. Only turned on once, so it stays off if it's turned off.
  [ ! -e "$STATE/safe-chain-on" ] || return 0
  "$BIN/safe-chain" setup; grep -q 'init-posix.sh' "$HOME/.bashrc"; touch "$STATE/safe-chain-on"
}
sandbox_command() { cat > "$BIN/sandbox.new" <<'E'
#!/bin/bash
# sandbox   runs code you don't trust, where it can only see the folder you're in
net=
case $1 in
  -h|--help) cat <<'H'
Runs code you don't trust. It only sees the folder you're in, and it has no internet.

  cd ~/Downloads/some-exploit
  sandbox                                      opens a shell in there. Type exit to leave.
  sandbox python3 exploit.py                   runs one command
  sandbox --net python3 exploit.py 10.10.10.5  lets it use the network, to reach a target

It can change the files in that folder, and can't see the rest of your files, your keys or
your other programs. With --net it can reach anything your VM can.
H
    exit 0 ;;
  --net) net=1; shift ;;
  -*) echo "sandbox doesn't know $1. Try: sandbox --help" >&2; exit 2 ;;
esac
command -v bwrap > /dev/null || { echo "sandbox needs bubblewrap: sudo apt install bubblewrap" >&2; exit 127; }
here=$(pwd -P); home=$(cd ~ && pwd -P)
case $here:$home/ in /:*|"$here:$here"/*) echo "Go into the folder with the code first. In $here it would see all your files." >&2; exit 2 ;; esac
# In WSL, your Windows files are in /mnt/c
if grep -qi microsoft /proc/sys/kernel/osrelease && [[ ${here,,} =~ ^/mnt(/[a-z](/users(/[^/]+)?)?)?$ ]]; then
  echo "Go into the folder with the code first. In $here it would see your Windows files." >&2; exit 2
fi
case $here/ in
  "$home"/.*|/etc/*|/usr/*|/var/*|/run/*|/proc/*|/sys/*|/dev/*|/boot/*|/root/*)
    echo "Move the code to a folder of its own first, like ~/Downloads/some-exploit." >&2; exit 2 ;;
esac
a=(--ro-bind /usr /usr --ro-bind /etc /etc --proc /proc --dev /dev --tmpfs /tmp --tmpfs /run --tmpfs /var/tmp --tmpfs "$home")
for d in /bin /sbin /lib /lib64; do
  if [ -L $d ]; then a+=(--symlink "$(readlink $d)" $d); elif [ -d $d ]; then a+=(--ro-bind $d $d); fi
done
a+=(--bind "$here" "$here" --chdir "$here" --unshare-all --hostname sandbox --die-with-parent --clearenv
    --setenv HOME "$home" --setenv USER "$USER" --setenv PATH /usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
    --setenv TERM "${TERM:-xterm}" --setenv LANG "${LANG:-C.UTF-8}" --setenv PS1 '(sandbox) \w \$ ')
if [ -n "$net" ]; then
  a+=(--share-net); dns=$(readlink -f /etc/resolv.conf)
  case $dns in /run/*|/mnt/wsl/*) a+=(--ro-bind "$dns" "$dns") ;; esac
fi
# Where a program could type into your terminal after it ends, give it a session of its own
[ "$(cat /proc/sys/dev/tty/legacy_tiocsti 2>/dev/null)" = 0 ] || a+=(--new-session)
if [ $# = 0 ]; then
  echo "You're in the sandbox, with ${net:+the network and }only this folder. Type exit to leave."; set -- bash --norc --noprofile
fi
exec bwrap "${a[@]}" "$@"
E
  chmod +x "$BIN/sandbox.new"; mv "$BIN/sandbox.new" "$BIN/sandbox"
}
check_tools() {  # opens every command line tool's help, to be sure it really starts
  local cat name action rest dir; dir=$(mktemp -d); : > "$STATE/logs/check.log"
  export PATH="$BIN:$HOME/go/bin:$PATH"
  while IFS='|' read -r cat name action rest; do
    case $action in
      "help "*) action=${action#help } ;;
      "run msfconsole") action="msfconsole --version" ;;
      "run pwndbg") action="pwndbg --version" ;;
      "run sliver-server") action="sliver-server --help" ;;
      "app wireshark") action="wireshark --version"; [ -z "$SERVER" ] || { name=tshark action="tshark --version"; } ;;
      *) continue ;;
    esac
    while [ "$(jobs -rp | wc -l)" -ge 4 ]; do wait -n; done
    ( cd "$dir"; out=$(eval "timeout 90 $action" < /dev/null 2>&1); rc=$?
      if [ $rc = 124 ] || [ $rc = 126 ] || [ $rc = 127 ] || [ -z "$out" ] ||
         grep -qE 'Traceback \(most|ModuleNotFoundError|cannot open shared object|Exec format error' <<< "$out"; then
        echo "FAILED check: $name doesn't start" >> "$STATE/status"
        printf '== %s (exit %s)\n%s\n' "$name" $rc "$(tail -5 <<< "$out")" >> "$STATE/logs/check.log"
      else echo "OK check: $name" >> "$STATE/status"; fi ) &
  done < <(menu_entries)
  wait; rm -rf "$dir"
  if want zsh && [ -x /usr/bin/zsh ]; then
    if [ -n "$(zsh -ic 'command -v subfinder' 2>/dev/null)" ]
    then echo "OK check: zsh" >> "$STATE/status"; else echo "FAILED check: zsh can't find the tools" >> "$STATE/status"; fi
  fi
  if [ -n "$LAB_WAIT_APT" ] || [ -e /usr/local/bin/hacking-lab ]; then      # only the part with sudo adds it
    if /usr/local/bin/hacking-lab help 2>&1 | grep -q 'hacking-lab upgrade'
    then echo "OK check: hacking-lab" >> "$STATE/status"; else echo "FAILED check: hacking-lab doesn't start" >> "$STATE/status"; fi
  fi
  # that the sandbox really hides the home folder and the internet
  dir=$TOOLS/.sandbox-check; mkdir -p "$dir"
  out=$(cd "$dir" && "$BIN/sandbox" bash -c 'ls -A ~; tail -n +3 /proc/net/dev | grep -v lo:; echo done' 2>&1); rmdir "$dir"
  if [ "$out" = $'tools\ndone' ]; then echo "OK check: sandbox hides your files" >> "$STATE/status"
  else echo "FAILED check: sandbox doesn't hide your files" >> "$STATE/status"; printf '== sandbox\n%s\n' "$out" >> "$STATE/logs/check.log"; fi
  # that fastfetch can read our design
  if [ "$MODE" = fresh ] && [ -e "$HOME/.local/share/hacking-lab/flask.txt" ] && command -v fastfetch > /dev/null; then
    out=$(timeout 60 fastfetch < /dev/null 2>&1)
    if grep -q "OS.*${OS%% *}" <<< "$out" && grep -q '█' <<< "$out"; then echo "OK check: fastfetch" >> "$STATE/status"
    else echo "FAILED check: fastfetch doesn't show the logo" >> "$STATE/status"; printf '== fastfetch\n%s\n' "$out" >> "$STATE/logs/check.log"; fi
  fi
  # and that a menu entry really gets a terminal to run lab-open
  if [ "$MODE" = fresh ] && command -v xdg-terminal-exec > /dev/null; then
    if xdg-terminal-exec --print-cmd "$BIN/lab-open" nmap 2>&1 | tr '\n' ' ' | grep -q 'lab-open nmap'
    then echo "OK check: menu" >> "$STATE/status"; else echo "FAILED check: the menu can't open a terminal" >> "$STATE/status"; fi
  fi
}

show_status() {
  local all; all=$(cat "$STATE/status" $SYS/status 2>/dev/null)
  echo "Worked: $(grep -c '^OK ' <<< "$all")   Failed: $(grep -c '^FAILED ' <<< "$all")"
  grep '^FAILED ' <<< "$all"
  if grep -q '^ALL-DONE' <<< "$all"; then echo "Finished."; else echo "Still running."; fi
}
login_note() {   # GNOME only loads a new top bar menu at login, so say it on the VM's own screen
  local id=apps-menu@gnome-shell-extensions.gcampax.github.com
  export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
  export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"
  [ "$MODE" = fresh ] && command -v notify-send > /dev/null && command -v gnome-extensions > /dev/null || return 0
  pgrep -u "$(id -u)" -x gnome-shell > /dev/null && ! gnome-extensions info $id > /dev/null 2>&1 || return 0
  # No button on it, because Ubuntu's own rules don't let notify-send have one
  timeout 10 notify-send -u critical -a "Hacking Lab" "Your hacking lab is ready" \
    "Log out and back in to get the Apps menu in the top bar."
}
ai_report() {   # what's left to do for the AI tools, since only the user can sign in to their agent
  local n t=; for n in burp-mcp ghidra-mcp fourfold cloudflare-audit trailofbits; do ! want $n || t="$t $n"; done
  want t3code || [ -n "$t" ] || return 0
  echo; echo "## AI"; echo
  if want t3code; then
    echo "- T3 Code is $([ "$MODE" = tools ] && echo "with your other apps" || echo "in the Apps menu"), or type \`t3code\`. Its welcome page installs Claude Code, Codex or another agent, and signs you in."
    echo "- It starts on Full access, where the agent runs commands without asking. Pick Supervised under Settings > Threads > Permissions to approve each one."
  fi
  [ -n "$t" ] || return 0
  echo "- To finish the add-ons below, paste this into your agent: \`Run \"hacking-lab guide\", then finish my AI add-ons.\`"
  echo; echo "Add-ons picked:"; echo
  for n in $t; do case $n in
    burp-mcp)         echo "- Burp MCP Server: add it from Burp's BApp Store. Nothing is downloaded yet." ;;
    ghidra-mcp)       echo "- Ghidra MCP: the extension is \`~/tools/ghidra-mcp/GhidraMCP.zip\`, and the agent's command is \`~/.local/bin/bridge-mcp-ghidra\`." ;;
    fourfold)         echo "- fourfold: open \`~/tools/fourfold\` in Claude Code. It only works there." ;;
    cloudflare-audit) echo "- Cloudflare security-audit-skill: downloaded to \`~/tools/security-audit-skill\`." ;;
    trailofbits)      echo "- Trail of Bits skills: your agent adds these from their own catalog." ;;
  esac; done
}
write_report() {   # "hacking-lab info" shows it
  local old
  { echo "# My hacking lab"; echo; echo "Last set up or updated: $(date '+%F %H:%M')"; echo
    echo "- Commands: \`~/.local/bin\` and \`~/go/bin\`. Tools: \`~/tools\`. Wordlists: \`~/wordlists\`."
    echo "- Update everything: \`hacking-lab upgrade\`. Add something: \`hacking-lab add\` and its name."
    [ -n "$SERVER" ] || echo "- Nothing runs until you start it: \`juice-shop\`, \`bloodhound\`, \`mobsf\` or \`firepwn\`. Stop BloodHound with \`bloodhound stop\`, and the others with Ctrl+C."
    if [ -n "$WSL" ]; then
      echo "- Wireshark can see WSL's network after a restart: close this, then run \`wsl --shutdown\` in PowerShell. It can't see Windows' own network."
      echo "- Burp, Ghidra and Wireshark open in their own windows. Start them from here: \`~/BurpSuite/BurpSuite\`, \`ghidra\` or \`wireshark\`."
      echo "- Other machines can't connect to a listener in WSL unless you turn on mirrored networking in WSL's settings on Windows, and allow it in Windows' firewall."
    elif [ -n "$SERVER" ]; then
      echo "- This is a server setup, so there's nothing that needs a window: no Burp Suite, Ghidra, CyberChef, firepwn, BloodHound, MobSF or Juice Shop. To add them: \`bash ~/.hacking-lab/repo/setup.sh --tools\`."
      echo "- Nothing was opened to the internet, and your firewall is the way you left it. If you don't have one, anyone can reach a listener like ligolo-proxy or Sliver as soon as you start it."
      echo "- Keep a scan running when you disconnect: start it inside \`tmux\`, and get back to it with \`tmux attach\`."
      echo "- \`tshark\` is Wireshark for the terminal. It can see the network once you've logged out and back in."
    else echo "- Wireshark can see your network once you've logged out and back in."; fi
    echo "- Running an exploit you downloaded? Go into its folder and put \`sandbox\` in front of the command. See \`sandbox --help\`."
    [ ! -e "$STATE/safe-chain-on" ] || echo "- Safe Chain checks what you install with pip and npm for malware. Turn it off with \`safe-chain teardown\`, and back on with \`safe-chain setup\`."
    if [ "$MODE" = fresh ]; then
      echo "- Remove the menu: delete \`~/.local/share/applications/lab-*\` and \`~/.config/menus/gnome-applications.menu\`."
      echo "- Firefox opens on \`~/tools/home.html\`. To pick another page: Firefox's Settings, then Home."
      echo "- Get Firefox's own first-run screens and settings back: \`sudo rm /etc/firefox/policies/policies.json\`."
      echo "- Go back to $OS's own wallpaper, theme, menu style, fastfetch logo and scrolling: \`hacking-lab default-look\`."
    fi
    if want zsh; then
      echo "- Your terminal uses zsh. To go back to bash: \`chsh -s /bin/bash\`, then log out and back in."
    fi
    ai_report
    echo; echo "## Didn't install"; echo
    grep -h '^FAILED ' "$STATE/status" $SYS/status 2>/dev/null | sed 's/^FAILED /- /' | grep . || echo "Nothing. Everything worked."
    echo; echo "Logs: \`~/.hacking-lab/logs\` and \`/var/log/hacking-lab\`"
    echo; echo "## Versions"; echo
    for f in "$STATE"/versions/*; do echo "- ${f##*/}: $(cut -c1-40 "$f")"; done
    pipx list --short 2>/dev/null | sed 's/^/- /'
  } > "$LAB"
  # It used to be in the folder the script was in
  for old in "$HOME/LAB.md" "$HOME/hacking-lab/LAB.md" "${SELF%/*}/LAB.md"; do
    [ "$(head -1 "$old" 2>/dev/null)" != "# My hacking lab" ] || rm "$old"
  done
}

screen_code() { cat <<'LAB_SCREEN'
# The setup's screen: the questions, then live progress. It only reads the files the setup writes, so it can't slow
# the install down or break it, and closing it changes nothing. "ask" prints the answers, "watch" shows the progress.
import math, os, re, select, shutil, signal, sys, termios, time, tty

STATE, SYS = os.environ["STATE"], os.environ["SYS"]
FRESH, PICKS = os.environ.get("MODE") != "tools", os.environ.get("PICKS", "").split()
DESKTOP, WSL, SERVER = os.environ.get("DESKTOP") != "no", bool(os.environ.get("WSL")), bool(os.environ.get("SERVER"))     # without a desktop, there's no choice to make
NO_WINDOWS = "obsidian keepassxc vscode freerdp t3code burp-mcp ghidra-mcp".split() if SERVER else []
TRUE = os.environ.get("COLORTERM") in ("truecolor", "24bit") or "VTE_VERSION" in os.environ
STOPS = [(38, 139, 255), (124, 84, 255), (226, 70, 200), (255, 122, 70)]    # the wallpaper: blue, violet, pink, orange
WHITE, SOFT, FAINT, TRACK, GOOD, BAD = (240, 240, 245), (178, 178, 192), (134, 134, 152), (70, 70, 86), (64, 206, 160), (255, 92, 92)
LOGO = ["█   █ ▄▀▀▀▄ ▄▀▀▀▀ █ ▄▀  █ █▄  █ ▄▀▀▀▀    █    ▄▀▀▀▄ █▀▀▀▄", "█▀▀▀█ █▀▀▀█ █     █▀▄   █ █ ▀▄█ █  ▀█    █    █▀▀▀█ █▀▀▀▄", "▀   ▀ ▀   ▀  ▀▀▀▀ ▀  ▀  ▀ ▀   ▀  ▀▀▀▀    ▀▀▀▀ ▀   ▀ ▀▀▀▀ "]
SPIN = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"

# Every step, by what it's for. A number is about how many seconds it takes, when that's a lot, so the bar moves evenly.
GROUPS = [
    ("System", "system-packages:120 docker:30 sandbox-rule burp-browser own-copy shell-path pip go:8"),
    ("Your desktop", "look homepage fastfetch menu-first-pass menu firefox-home remove-bloat:15 zsh"),
    ("Protection", "sandbox safe-chain:20 safe-chain-on"),
    ("Recon", "subfinder:35 httpx:4 katana:4 interactsh:15 nuclei:110 nuclei-templates:9 hakoriginfinder surf:20 chromium:20"),
    ("Web and APIs", "burp:50 ffuf dirsearch:9 sqlmap ssrfmap:7 badsecrets:18 recollapse reset-tolkien:15 malicious-pdf phpggc ysoserial:20 "
     "pphack h2spacex:7 schemathesis:9 clairvoyance sj java8 vespasian:18 hadrian:8 aura-inspector firepwn:17 wpscan:27 juice-shop:20"),
    ("Code and secrets", "trufflehog:8 git-dumper:8 gato-x:10 supplyshark:8 jsluice:12 titus:3 semgrep:20 semgrep-rules sourcemapper subjack"),
    ("Office networks", "impacket:14 netexec:57 certipy:16 adidnsdump coercer:14 manspider:20 krbrelayx:9 sccmhunter:29 responder:7 "
     "bloodhound:60 evil-winrm:30 snowpick ligolo-proxy ligolo-agent sliver:30"),
    ("Cloud", "cloudfox:6 azurehound pacu:50"),
    ("Computers", "metasploit:90 john:34 exploitdb:8 lse traitor-amd64 traitor-386 pspy64 pspy64s pspy32 pspy32s peass-linpeas.sh peass-winPEASany.exe "
     "peass-winPEASx64.exe peass-winPEASx86.exe peass-winPEAS.bat"),
    ("Apps and phones", "ghidra:55 ghidra-native:33 jadx:9 pwndbg:7 frida-tools:5 frida-scripts objection:5 hermes-dec blutter mobsf:60"),
    ("Crypto", "foundry:10 slither-analyzer:11 heimdall:110 defihacklabs:3"),
    ("AI", "t3code:40 node:6 promptfoo:45 ghidra-mcp:8 fourfold cloudflare-audit"),
    ("Notes and lists", "obsidian:10 vscode:15 cyberchef seclists:50 payloadsallthethings assetnote:17"),
]
PICKED = {"node": "promptfoo cloudflare-audit"} | {n: n for n in "obsidian vscode t3code promptfoo ghidra-mcp fourfold cloudflare-audit".split()}    # only if asked for
STEPS, TITLE = {}, {}
for title, names in GROUPS:
    for n in names.split():
        n, _, w = n.partition(":")
        if not FRESH and n in "look homepage fastfetch menu-first-pass menu firefox-home remove-bloat".split(): continue
        if SERVER and n in "burp-browser burp ghidra ghidra-native cyberchef firepwn juice-shop bloodhound mobsf".split(): continue
        if n in PICKED and not set(PICKED[n].split()) & set(PICKS) or n == "zsh" and not FRESH and n not in PICKS: continue
        STEPS[n], TITLE[n] = int(w or 2), title


def sgr(c, bold=False):
    if TRUE: k = "38;2;%d;%d;%d" % c
    else: k = "38;5;%d" % (16 + 36 * round(c[0] / 51) + 6 * round(c[1] / 51) + round(c[2] / 51))
    return f"\033[0;{'1;' if bold else ''}{k}m"
def blend(t, light=1.0):
    t = min(max(t, 0), 1) * (len(STOPS) - 1); i = min(int(t), len(STOPS) - 2); f = t - i
    return tuple(int((a + (b - a) * f) * light) for a, b in zip(STOPS[i], STOPS[i + 1]))
def paint(text, start=0.0, end=1.0, bold=False):
    return "".join(sgr(blend(start + (end - start) * i / max(len(text) - 1, 1)), bold) + ch for i, ch in enumerate(text)) + "\033[0m"
def text(s, c=WHITE, bold=False): return sgr(c, bold) + s + "\033[0m"
def width(s): return len(re.sub(r"\033\[[0-9;]*m", "", s))
def pad(s, n): return s + " " * max(0, n - width(s))
def clock(s): return "%d:%02d" % divmod(int(max(s, 0)), 60)
def bar(part, w, start=0.0, end=1.0):
    full = part * w; out = ""
    for i in range(w): out += sgr(blend(start + (end - start) * i / max(w - 1, 1)) if i < full else TRACK) + ("━" if i + 0.5 < full or i >= full else "╸")
    return out + "\033[0m"

def wave(w, h, t, lit):
    """The lab's wallpaper in dots. Everything left of `lit` (0 to 1) is in color."""
    cells = [[0] * w for _ in range(h)]; dots = ((1, 8), (2, 16), (4, 32), (64, 128)); H = h * 4
    for line in range(7):
        depth = line / 6; top = H * (0.30 + 0.62 * depth); size = H * (0.13 + 0.14 * depth)
        for x in range(w * 2):
            y = int(top + size * (math.sin(x * 0.045 + line * 0.55 + t * 1.1) + 0.5 * math.sin(x * 0.021 - t * 0.7 + line)))
            if 0 <= y < H: cells[y // 4][x // 2] |= dots[y % 4][x % 2]
    rows = []
    for r, row in enumerate(cells):
        out, last = "", None
        for x, bits in enumerate(row):
            p = x / max(w - 1, 1)
            c = blend(p, 0.72 + 0.28 * r / max(h - 1, 1)) if p <= lit else (52, 52, 66)
            if bits and c != last: out += sgr(c); last = c
            out += chr(0x2800 + bits) if bits else " "
        rows.append(out + "\033[0m")
    return rows


class Screen:
    def __enter__(self):
        self.fd = os.open("/dev/tty", os.O_RDWR); self.old = termios.tcgetattr(self.fd); tty.setcbreak(self.fd)
        self.out = os.fdopen(os.dup(self.fd), "w", encoding="utf-8"); self.put("\033[?1049h\033[?25l\033[2J")
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(1)); signal.signal(signal.SIGHUP, lambda *_: sys.exit(1))
        return self
    def __exit__(self, *_):
        self.put("\033[0m\033[?25h\033[?1049l"); termios.tcsetattr(self.fd, termios.TCSADRAIN, self.old)
    def put(self, s): self.out.write(s); self.out.flush()
    def size(self): s = os.get_terminal_size(self.fd); return s.columns, s.lines
    def draw(self, rows):
        w, h = self.size(); rows = rows[:h]
        self.put("\033[?2026h\033[H" + "\r\n".join(r + "\033[0m\033[K" for r in rows) + "\033[J\033[?2026l")
    def key(self, wait):
        if not select.select([self.fd], [], [], wait)[0]: return ""
        k = os.read(self.fd, 16).decode(errors="ignore")
        return {"\033[A": "up", "\033OA": "up", "k": "up", "\033[B": "down", "\033OB": "down", "j": "down", "\t": "down",
                "\r": "enter", "\n": "enter", " ": "space", "\033": "esc"}.get(k, k.lower())

def frame(w): return min(w - 4, 120)
def top(w, t, lit, right=("", ""), h=4):
    W = frame(w); L = "  "; rows = [""]
    for i, l in enumerate(LOGO):
        r = right[i] if i < len(right) and width(l) + width(right[i]) < W else ""; rows.append(L + pad(paint(l), W - width(r)) + r)
    return rows + [L + r for r in wave(W, h, t, lit)]


# --- the questions -----------------------------------------------------------------------------------------------
APPS = [("obsidian", "Obsidian", "Notes for targets, boxes and reports"), ("keepassxc", "KeePassXC", "Keeps your passwords in one locked file"),
        ("vscode", "VS Code", "Reads and writes code"), ("freerdp", "FreeRDP", "Remote desktop into Windows machines"),
        ("smbclient", "smbclient", "Browses Windows file shares"), ("proxychains", "ProxyChains", "Sends any tool through a proxy"),
        ("socat", "socat", "Connects and forwards almost anything"), ("fzf", "fzf", "Searches your history and files as you type"),
        ("ripgrep", "ripgrep", "Searches huge folders fast"), ("rlwrap", "rlwrap", "Adds arrow keys and history to a basic shell"),
        ("exiftool", "ExifTool", "Reads hidden details in photos and documents"), ("zsh", "zsh", "A nicer terminal, with suggestions as you type")]
AI = [("t3code", "T3 Code", "An app for AI agents, like Claude Code and Codex"),
      ("burp-mcp", "Burp MCP", "Lets your agent work with your Burp traffic"), ("ghidra-mcp", "Ghidra MCP", "Lets your agent read programs in Ghidra"),
      ("trailofbits", "Trail of Bits", "Security review skills for Claude Code and Codex"), ("cloudflare-audit", "Cloudflare", "A skill that turns your agent into a code auditor"),
      ("fourfold", "fourfold", "Checks code against one rule you set, with Claude Code"), ("promptfoo", "promptfoo", "Tests chatbots and agents for prompt injection")]

APPS, AI = [[a for a in l if a[0] not in NO_WINDOWS] for l in (APPS, AI)]

def ask():
    page, at, t0, mode, picked, came = "mode" if DESKTOP else "apps", 0, time.time(), "fresh" if DESKTOP else "tools", {"apps": set(), "ai": set()}, "apps"
    with Screen() as s:
        while True:
            w, h = s.size(); t = time.time() - t0; W = frame(w); apps = [a for a in APPS if mode == "tools" or a[0] != "zsh"]
            list_ = {"apps list": apps, "ai list": AI}.get(page); kind = page.split()[0]
            if page == "mode":
                q, note = "How should I set it up?", "↑ ↓ to move   Enter to pick   q to quit"
                items = [("Fresh lab", "Every tool, plus a sorted Apps menu, a dark theme and a wallpaper.", "Best for a new VM."),
                         ("Only the tools", "Every tool. Your menus, theme and apps stay as they are.", "Best for a system you already use.")]
            elif page == "apps":
                q, note = "Want the extra apps too?", "↑ ↓ to move   Enter to pick   " + ("Esc to go back" if DESKTOP else "q to quit")
                items = [("All of them", "Extras for networks and the terminal, like zsh, fzf and ProxyChains." if SERVER else "Obsidian, KeePassXC, VS Code, and extras for networks and the terminal.", ""),
                         ("None", "Only the lab's own tools.", ""), ("Let me choose", "Pick them one by one.", "")]
            elif page == "ai":
                q, note = "Want AI in your lab?", "↑ ↓ to move   Enter to pick   Esc to go back"
                items = [("Not now", "You can add it later.", ""), ("T3 Code and the AI tools", "An app for AI agents, plus every AI tool we recommend.", ""),
                         ("Only T3 Code", "One app for Claude Code, Codex and more. Bring your own account.", ""), ("Let me choose", "Pick them one by one.", "")]
                if SERVER: items = [items[0], ("The AI tools", "Every AI tool we recommend that works without a desktop.", ""), items[3]]
            else:
                q, note = {"apps list": "Pick your apps", "ai list": "Pick your AI tools"}[page], "Space to pick   a for all   Enter when you're done   Esc to go back"
            if list_:
                on = picked[kind]; room = h - 10; tall = min(8, max(2, room - len(list_) + 2)); show = max(3, h - tall - 9)
                rows = top(w, t, min(1, t / 0.9), h=tall) + ["", "  " + pad(text(q, WHITE, True), W - 9) + text("%9s" % (f"{len(on)} picked" if on else ""), SOFT), ""]
                first = min(max(0, at - show + 1), max(0, len(list_) - show))
                for i, (key, name, about) in list(enumerate(list_))[first:first + show]:
                    me = i == at; c = blend(i / max(len(list_) - 1, 1) * 0.8)
                    rows.append("  " + sgr(c) + ("▌ " if me else "  ") + (sgr(c) + "● " if key in on else text("○ ", FAINT)) + pad(text(name, WHITE if me or key in on else SOFT, me), 15) + text(about[:W - 20], SOFT if me else FAINT))
                rows += ["", "  " + text(note[:W], FAINT)]
            else:
                rows = top(w, t, min(1, t / 0.9), h=min(8, max(2, h - 20))) + ["", "  " + text(q, WHITE, True), ""]
                for i, (a, b, c) in enumerate(items):
                    me = i == at; edge = sgr(blend(i / max(len(items) - 1, 1) * 0.8)) + ("▌ " if me else "  ")
                    rows.append("  " + edge + text(a, WHITE if me else SOFT, me))
                    rows.append("  " + edge + text(b[:W - 4], SOFT if me else FAINT))
                    if c and h >= 22: rows.append("  " + edge + text(c, SOFT if me else FAINT))
                    if h >= 24 or len(items) < 4: rows.append("")
                rows += ["  " + text(note, FAINT)]
            s.draw(rows); k = s.key(0.07); n = len(list_ or items)
            if k == "up": at = (at - 1) % n
            elif k == "down": at = (at + 1) % n
            elif k == "q": return None
            elif k == "esc" and page != "mode" and (DESKTOP or page != "apps"): page, at = {"apps": "mode", "apps list": "apps", "ai": came, "ai list": "ai"}[page], 0
            elif k == "space" and list_: on ^= {list_[at][0]}
            elif k == "a" and list_: picked[kind] = set() if len(on) == len(list_) else {a[0] for a in list_}
            elif k == "enter":
                if page == "mode": mode, page, at = ("fresh", "tools")[at], "apps", 0
                elif page == "apps" and at < 2: picked["apps"], page, came, at = {a[0] for a in APPS} if at == 0 else set(), "ai", "apps", 0
                elif page == "apps": page, at = "apps list", 0
                elif page == "apps list": page, came, at = "ai", "apps list", 0
                elif page == "ai" and at == len(items) - 1: page, at = "ai list", 0
                else:
                    if page == "ai": picked["ai"] = (set(), {a[0] for a in AI}, {"t3code"})[at]
                    return mode, " ".join(a[0] for a in APPS + AI if a[0] in picked["apps"] | picked["ai"])


# --- live progress -----------------------------------------------------------------------------------------------
def read(p):
    try: return open(p, errors="replace").read()
    except OSError: return ""
def busy():
    now, out = time.time(), []
    for d in (STATE, SYS):
        try: out += [(e.stat().st_mtime, e.name, d) for e in os.scandir(d + "/running")]
        except OSError: pass
    return sorted(out)
def apt():
    m = re.findall(r"^(dlstatus|pmstatus):([^:]*):([\d.]+):(.*)$", read(SYS + "/apt")[-4000:], re.M)
    if not m: return 0, "Getting ready"
    kind, pkg, p, what = m[-1]
    return (float(p) * 0.35 if kind == "dlstatus" else 35 + float(p) * 0.65) / 100, "Downloading" if kind == "dlstatus" else what

class Work:
    def look(self):
        self.lines = [l for l in (read(SYS + "/status") + read(STATE + "/status")).splitlines() if l]
        self.done, self.bad, self.checks = {}, [], 0
        for l in self.lines:
            a = l.split(None, 1)
            if a[0] in ("OK", "FAILED") and len(a) > 1:
                if a[1].startswith("check: "): self.checks += 1; name = a[1]
                else: name = a[1].split()[0].rstrip(":"); self.done[name] = a[0] == "OK"
                if a[0] == "FAILED": self.bad.append(re.sub(r" \d+s$", "", a[1]))
        self.busy = busy(); self.over = any(l.startswith("ALL-DONE") for l in self.lines)
        m = re.search(r"^START (.+)$", "\n".join(self.lines), re.M)
        self.start = time.mktime(time.strptime(m[1], "%Y-%m-%d %H:%M:%S")) if m else time.time()
        self.part = {}
        for at, n, _ in self.busy:
            if n not in STEPS: continue
            self.part[n] = apt()[0] if n == "system-packages" else 0.92 * (1 - math.exp(-(time.time() - at) / STEPS[n]))
        total = sum(STEPS.values()); got = sum(w * (1 if n in self.done else self.part.get(n, 0)) for n, w in STEPS.items())
        self.share = 1 if self.over else 0.99 * got / total
        return self
    def group(self, title):
        names = [n for n in STEPS if TITLE[n] == title]; got = [n for n in names if n in self.done]
        w = sum(STEPS[n] for n in names); p = sum(STEPS[n] * (1 if n in self.done else self.part.get(n, 0)) for n in names)
        return p / w if w else 1, len(got), len(names), any(not self.done[n] for n in got)

def log_tail(work, n, w):
    for _, name, d in reversed(work.busy):
        l = [re.sub(r"\033\[[0-9;?]*[A-Za-z]|[\x00-\x08\x0b-\x1f]", "", x) for x in read(f"{d}/{'logs/' if d == STATE else ''}{name}.log")[-6000:].splitlines()]
        l = [x for x in l if x.strip()]
        if l: return [text(name, SOFT, True)] + [text(x[:w], FAINT) for x in l[-(n - 1):]]
    return [text("Nothing to show yet.", FAINT)]

def watch():
    shown, log, t0, work, seen = 0.0, False, time.time(), Work().look(), 0
    with Screen() as s:
        while True:
            now = time.time(); w, h = s.size(); W = frame(w)
            if now - seen > 0.4: work.look(); seen = now
            shown += (work.share - shown) * 0.18
            if work.over and work.share - shown < 0.002: break
            names = [g for g, _ in GROUPS if any(TITLE[n] == g for n in STEPS)]; half = (len(names) + 1) // 2
            done = sum(n in work.done for n in STEPS); pct = "%d%%" % (shown * 100)
            fail = text(f"{len(work.bad)} failed  ", BAD) if work.bad else ""
            tall = max(0, min(9, h - 23))
            rows = top(w, now - t0, shown, (paint(pct, shown, shown, True), text(clock(now - work.start), SOFT), fail + text(f"{done} of {len(STEPS)}", SOFT)), tall)
            rows += ["  " + bar(shown, W), ""]
            room = h - len(rows) - half - 3
            two = W >= 70; col = (W - 4) // 2 if two else W
            def line(g):
                p, a, b, bad = work.group(g); i = names.index(g) / max(len(names) - 1, 1); full = a == b
                mark = text("✗ " if bad else "✓ ", BAD if bad else GOOD) if full else "  "
                return mark + pad(text(g, WHITE if 0 < p < 1 else SOFT), 18) + bar(p, max(col - 27, 6), i * 0.7, i * 0.7 + 0.3) + text(f" {a:>2}/{b:<2}", SOFT if a else FAINT)
            if two:
                for i in range(half): rows.append("  " + pad(line(names[i]), col + 4) + (line(names[i + half]) if i + half < len(names) else ""))
            else: rows += ["  " + line(g) for g in names]; room -= len(names) - half
            rows.append("")
            if room > 0:
                live = []
                for at, n, _ in work.busy[-room * 2:] if not log else []:
                    what = n.replace("peass-", "")
                    if n == "system-packages": what += "  " + apt()[1]
                    age = int(now - at); live.append(paint(SPIN[int(now * 11 + len(live)) % 10], 0.3, 1) + " " + text(what[:col - 12], WHITE) + text(f"  {clock(age)}" if age > 2 else "", FAINT))
                if log: rows += ["  " + x for x in log_tail(work, room, W)]
                elif two: rows += ["  " + pad(live[i], col + 4) + (live[i + 1] if i + 1 < len(live) else "") for i in range(0, len(live), 2)]
                else: rows += ["  " + x for x in live[:room]]
                if not live and not log: rows.append("  " + text("Making sure every tool starts" if work.checks else "Starting up", SOFT) + text(f"  {work.checks} checked" if work.checks else "", FAINT))
            rows = rows[:h - 2]; rows += [""] * (h - 2 - len(rows))
            rows += ["", "  " + text("l", SOFT) + text(" hide the log   " if log else " show the log   ", FAINT) + text("q", SOFT) + text((" close this screen, but leave WSL open" if WSL else " close this screen, and it keeps installing") if W > 62 else " close, and it keeps going", FAINT)]
            s.draw(rows); k = s.key(0.09)
            if k == "l": log = not log
            if k in ("q", "esc"): return False
    return True

def finish():
    work = Work().look(); w = shutil.get_terminal_size().columns; end = next((l[9:] for l in work.lines if l.startswith("ALL-DONE")), None)
    took = time.mktime(time.strptime(end, "%Y-%m-%d %H:%M:%S")) - work.start if end else 0
    print("\n".join(top(w, 1.5, 1, ("", "", ""), 3)))
    good = sum(work.done.values()); print("\n  " + paint("Your lab is ready.", 0, 0.7, True) + text(f"  {good} steps in {clock(took)}, and {work.checks} tools checked." if took else "", SOFT))
    for b in work.bad: print("  " + text("✗ ", BAD) + text(b, WHITE))
    if work.bad: print("  " + text("Run hacking-lab upgrade to try again. The logs are in ~/.hacking-lab/logs.", SOFT))
    print("\n  " + text("Log out and back in, and your tools are in the Apps menu in the top bar." if FRESH else "Log out and back in, and the tools are ready to use." if SERVER else "Open a new terminal, and the tools are ready to use.", WHITE))
    more = {"burp-mcp", "ghidra-mcp", "fourfold", "cloudflare-audit", "trailofbits"} & set(PICKS)
    if "t3code" in PICKS: print("  " + text("Open T3 Code to sign in to your AI agent.", WHITE))
    if more: print("  " + text("To finish your AI add-ons, paste this into your agent:", WHITE) + "\n    " + text('Run "hacking-lab guide", then finish my AI add-ons.', SOFT))
    print("  " + text("To update everything later: ", WHITE) + text("hacking-lab upgrade", SOFT))
    print()

if __name__ == "__main__":
    try:
        if sys.argv[1] == "ask":
            a = ask()
            if not a: sys.exit(3)
            print(a[0]); print(a[1])
        elif watch(): finish()
        else: print("\n  " + paint("It keeps installing.", 0, 0.7, True) + text("  To see this screen again: hacking-lab status\n" + ("  Leave this window open until it's done, because WSL stops when you close it.\n" if WSL else ""), SOFT))
    except KeyboardInterrupt: sys.exit(3 if sys.argv[1] == "ask" else 0)
LAB_SCREEN
}
can_draw() {   # is there a person at a terminal that's big enough? Agents and small windows get plain text.
  [ -t 0 ] && [ -t 1 ] && [ -z "$LAB_PLAIN" ] && [ "${TERM:-dumb}" != dumb ] && command -v python3 > /dev/null || return 1
  local h w; read -r h w < <(stty size); [ "${w:-0}" -ge 60 ] && [ "${h:-0}" -ge 20 ]
}
screen() { STATE=$STATE SYS=$SYS MODE=$MODE PICKS=$PICKS WSL=$WSL SERVER=$SERVER DESKTOP=$(has_desktop || echo no) python3 -I -X utf8 <(screen_code) "$1"; }
follow() {     # shows the progress until it's done
  if can_draw && screen watch; then return; fi
  while read -r line; do
    echo "$line"; case $line in ALL-DONE*) break ;; esac
  done < <(exec tail -n +1 -f "$STATE/status")
  kill $! 2>/dev/null
  show_status
  if [ "$MODE" = fresh ]; then echo "Log out and back in to see the Apps menu in the top bar."
  elif [ -n "$SERVER" ]; then echo "Log out and back in, and the tools are ready to use."
  else echo "Open a new terminal, and the tools are ready to use."; fi
}

everything() {
  check_machine; check_ready
  if [ -n "$ONLY_TOOLS" ] && [ "$CHOSEN" = fresh ]; then
    echo "A fresh lab needs the GNOME desktop, and $([ -n "$WSL" ] && echo "WSL doesn't have one" || echo "this doesn't have it"), so you're getting only the tools$([ -z "$SERVER" ] || echo " that work in a terminal")."; fi
  local free answers; free=$(df --output=avail -BG "$HOME" | tail -1 | tr -dc 0-9)
  if [ -e "$STATE/lock" ] && ! flock -n "$STATE/lock" true; then echo "It's already running."; follow; return; fi
  [ "$free" -ge 25 ] || [ -e "$STATE/status" ] || { echo "This needs about 25 GB free. You have $free GB."; exit 1; }
  if [ -z "$CHOSEN" ] && [ ! -e "$STATE/mode" ] && can_draw; then
    answers=$(screen ask) || { echo "Nothing was installed."; exit 1; }
    { read -r MODE; read -r PICKS; } <<< "$answers"      # on a server this says tools, and SERVER stays 1
  fi
  if [ "$MODE" = fresh ]; then echo "Setting up a fresh hacking lab."; elif [ -n "$SERVER" ]; then echo "Installing the tools for a server, without anything that needs a desktop."; else echo "Installing only the tools."; fi
  [ -z "$PICKS" ] || echo "With: $PICKS"
  [ -z "$LOW" ] || echo "There isn't much memory here, so it builds one thing at a time. That takes longer."
  # Cloud servers often have a user without a password. "sudo -v" would still ask for one.
  if sudo -n true 2>/dev/null; then echo "It runs by itself from here. $([ -n "$SERVER" ] && echo "You can even disconnect.")"
  else echo "Type your password once, and the rest runs by itself. $([ -n "$WSL" ] && echo "Leave this window open until it's done, because WSL stops when you close it." || { [ -n "$SERVER" ] && echo "You can even disconnect." || echo "You can even close this window."; })"; fi
  sudo -n true 2>/dev/null || sudo -v || { id -nG | grep -qwE 'sudo|admin|wheel' || no_sudo; exit 1; }
  mkdir -p "$STATE"; echo "$(mode_name)" > "$STATE/mode"; echo "$PICKS" > "$STATE/packs"; : > "$STATE/status"
  # Both parts run on their own, so closing the window doesn't stop them
  sudo systemctl reset-failed hacking-lab-system 2>/dev/null
  sudo systemd-run -q --unit=hacking-lab-system --collect --setenv=SUDO_USER="$USER" --setenv=LAB_NOT_A_VM="$LAB_NOT_A_VM" \
    --setenv=LAB_MODE="$(mode_name)" --setenv=LAB_PICKS="$PICKS" /bin/bash "$SELF" --system || exit 1
  LAB_WAIT_APT=1 setsid nohup bash "$SELF" --user > "$STATE/setup.log" 2>&1 < /dev/null &
  follow
}

CHOSEN=
while :; do
  case ${1:-} in
    --fresh)  MODE=fresh CHOSEN=fresh; shift ;;
    --tools)  MODE=tools CHOSEN=1; shift ;;
    --server|--no-gui) MODE=server CHOSEN=1; shift ;;
    --with)   [ -n "${2:-}" ] || { echo "Say which packs, like: --with notes,network"; exit 1; }; pick "$2"; CHOSEN=${CHOSEN:-1}; shift 2 ;;
    --with=*) pick "${1#*=}"; CHOSEN=${CHOSEN:-1}; shift ;;
    *) break ;;
  esac
done
ONLY_TOOLS=; if [ "$MODE" = fresh ] && ! has_desktop; then ONLY_TOOLS=1; if headless; then MODE=server; else MODE=tools; fi; fi
[ "$MODE" != server ] || server_mode
case ${1:-} in
  "")       everything ;;
  --system) check_machine; system_part ;;
  --big)    big_part ;;
  --user)   check_machine; user_part ;;
  --menu)   build_menu ;;
  --lab)    shift; lab "$@" ;;
  --look)   mkdir -p "$STATE"; look force; fastfetch_logo force ;;
  --default-look|--ubuntu-look) look reset; fastfetch_logo reset ;;
  --status) if can_draw && [ -e "$STATE/lock" ] && ! flock -n "$STATE/lock" true; then screen watch; else show_status; fi ;;
  *)        sed -n '2,/^# Logs:/p' "$SELF"; exit 1 ;;
esac
