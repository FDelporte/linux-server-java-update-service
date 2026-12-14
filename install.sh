#!/usr/bin/env bash
# Usage: ./install.sh system   (Raspberry Pi, run with sudo)
#        ./install.sh user     (Uberspace, no root)
set -euo pipefail
mode="${1:?usage: $0 system|user}"
here="$(cd "$(dirname "$0")" && pwd)"

if [[ "$mode" == "system" ]]; then
  [[ $EUID -eq 0 ]] || { echo "Run with sudo"; exit 1; }
  bin=/usr/local/bin/java-updater.sh; conf=/etc/java-updater.conf; units=/etc/systemd/system; ctl="systemctl"; jctl="journalctl"
else
  bin="$HOME/bin/java-updater.sh"; conf="$HOME/.config/java-updater/java-updater.conf"
  units="$HOME/.config/systemd/user"; ctl="systemctl --user"; jctl="journalctl --user"
fi

mkdir -p "$(dirname "$bin")" "$(dirname "$conf")" "$units"
install -m 755 "$here/java-updater.sh" "$bin"
if [[ ! -f "$conf" ]]; then
  install -m 644 "$here/examples/generic.conf" "$conf"
  [[ "$mode" == "user" ]] && sed -i 's#^INSTALL_DIR=.*#INSTALL_DIR=$HOME/java#; s#^SYSTEMCTL_MODE=.*#SYSTEMCTL_MODE=user#' "$conf"
  echo "Created $conf - edit JAVA_VERSION and RESTART_SERVICES"
fi
sed "s#@SCRIPT@#$bin#; s#@CONFIG@#$conf#" "$here/systemd/java-updater.service" > "$units/java-updater.service"
install -m 644 "$here/systemd/java-updater.timer" "$units/java-updater.timer"

$ctl daemon-reload
$ctl enable --now java-updater.timer
[[ "$mode" == "user" ]] && echo "Tip: run 'loginctl enable-linger \$USER' if the timer must survive logout (Uberspace has this on by default)."
echo "Done. Test now with: $ctl start java-updater.service && $jctl -u java-updater -n 20"
