#!/usr/bin/env bash
# Keeps a Zulu JRE (one Java major version) up to date using the Azul Metadata API.
# Installs each build in its own directory, repoints a "current" symlink, and
# restarts the configured services only when a new build was installed.
set -euo pipefail

CONFIG="${JAVA_UPDATER_CONFIG:-$HOME/.config/java-updater/java-updater.conf}"
[[ -f "$CONFIG" ]] && source "$CONFIG"

JAVA_VERSION="${JAVA_VERSION:?Set JAVA_VERSION (e.g. 25) in $CONFIG}"
INSTALL_DIR="${INSTALL_DIR:-$HOME/java}"          # contains versioned dirs + "current" symlink
RESTART_SERVICES="${RESTART_SERVICES:-}"          # space separated systemd unit names
SYSTEMCTL_MODE="${SYSTEMCTL_MODE:-system}"        # system (Pi, needs root/sudo) | user (Uberspace)
SYSTEMCTL_PREFIX="${SYSTEMCTL_PREFIX:-}"          # e.g. "sudo" if not running as root in system mode
PACKAGE_TYPE="${PACKAGE_TYPE:-jre}"               # jre | jdk
KEEP_VERSIONS="${KEEP_VERSIONS:-2}"               # old builds kept for rollback
API_URL="https://api.azul.com/metadata/v1/zulu/packages/"

log() { echo "[java-updater] $*"; }

case "$(uname -m)" in
  x86_64)         ARCH=x64 ;;
  aarch64|arm64)  ARCH=aarch64 ;;
  armv7l|armv6l)  ARCH=aarch32hf ;;
  *) log "Unsupported architecture $(uname -m)"; exit 1 ;;
esac

mkdir -p "$INSTALL_DIR"
exec 9>"$INSTALL_DIR/.lock"
flock -n 9 || { log "Another run is in progress"; exit 0; }

# --- Ask Azul for the latest GA build (glibc, no CRaC, no JavaFX) ---
query="java_version=${JAVA_VERSION}&os=linux&arch=${ARCH}&archive_type=tar.gz&java_package_type=${PACKAGE_TYPE}"
query+="&javafx_bundled=false&crac_supported=false&lib_c_type=glibc&latest=true&release_status=ga"
query+="&availability_types=CA&sort_by=version&sort_order=desc&page_size=1&include_fields=sha256_hash"

json="$(curl -fsSL --retry 3 --max-time 30 "${API_URL}?${query}")"
read -r name url sha256 < <(python3 -I -c '
import json,sys
d=json.load(sys.stdin)
if not d: sys.exit("no package found")
p=d[0]; print(p["name"], p["download_url"], p.get("sha256_hash",""))' <<<"$json")

dirname="${name%.tar.gz}"
target="$INSTALL_DIR/$dirname"
current="$(readlink "$INSTALL_DIR/current" 2>/dev/null || true)"

if [[ "$current" == "$target" ]]; then
  log "Up to date: $dirname"
  exit 0
fi

# --- Download, verify, unpack ---
if [[ ! -d "$target" ]]; then
  work="$(mktemp -d "$INSTALL_DIR/.download.XXXXXX")"
  trap 'rm -rf "$work"' EXIT
  log "Downloading $url"
  curl -fsSL --retry 3 -o "$work/$name" "$url"
  if [[ -n "$sha256" ]]; then
    echo "$sha256  $work/$name" | sha256sum -c --quiet - || { log "Checksum mismatch, aborting"; exit 1; }
  fi
  tar -xzf "$work/$name" -C "$work"
  [[ -x "$work/$dirname/bin/java" ]] || { log "Unexpected archive layout"; exit 1; }
  mv "$work/$dirname" "$target"
fi

# --- Atomically switch the symlink ---
ln -sfn "$target" "$INSTALL_DIR/current.new"
mv -T "$INSTALL_DIR/current.new" "$INSTALL_DIR/current"
log "Installed $dirname (was: ${current:-none})"

# --- Restart dependent services ---
rc=0
ctl="systemctl"; [[ "$SYSTEMCTL_MODE" == "user" ]] && ctl="systemctl --user"
for svc in $RESTART_SERVICES; do
  log "Restarting $svc"
  $SYSTEMCTL_PREFIX $ctl restart "$svc" || { log "FAILED to restart $svc"; rc=1; }
done

# --- Prune old builds, keep the newest KEEP_VERSIONS (never the current one) ---
mapfile -t old < <(find "$INSTALL_DIR" -maxdepth 1 -type d -name 'zulu*' ! -path "$target" -printf '%T@ %p\n' | sort -rn | awk '{print $2}' | tail -n +"$KEEP_VERSIONS")
for d in "${old[@]}"; do [[ -n "$d" ]] && { log "Removing old build $d"; rm -rf "$d"; }; done

exit $rc
