#!/usr/bin/env bash
# Usage: ./install.sh system   systemd timer, root (e.g. Raspberry Pi)   -> run with sudo
#        ./install.sh user     systemd timer, no root (host with systemctl --user)
#        ./install.sh cron     cron job, no root, no systemd (e.g. Uberspace 7)
set -euo pipefail
mode="${1:?usage: $0 system|user|cron}"
here="$(cd "$(dirname "$0")" && pwd)"

case "$mode" in
  system)
    [[ $EUID -eq 0 ]] || { echo "Run with sudo"; exit 1; }
    bin=/usr/local/bin/java-updater.sh; conf=/etc/java-updater.conf; units=/etc/systemd/system
    ctl="systemctl"; jctl="journalctl"; manager=systemd; dir=/opt/java ;;
  user)
    bin="$HOME/bin/java-updater.sh"; conf="$HOME/.config/java-updater/java-updater.conf"
    units="$HOME/.config/systemd/user"; ctl="systemctl --user"; jctl="journalctl --user"
    manager=systemd-user; dir='$HOME/java' ;;
  cron)
    bin="$HOME/bin/java-updater.sh"; conf="$HOME/.config/java-updater/java-updater.conf"
    manager=supervisord; dir='$HOME/java' ;;
  *) echo "usage: $0 system|user|cron"; exit 1 ;;
esac

mkdir -p "$(dirname "$bin")" "$(dirname "$conf")"
install -m 755 "$here/java-updater.sh" "$bin"
if [[ ! -f "$conf" ]]; then
  install -m 644 "$here/examples/generic.conf" "$conf"
  # portable in-place edit (GNU and BSD sed)
  sed "s#^SERVICE_MANAGER=.*#SERVICE_MANAGER=$manager#; s#^INSTALL_DIR=.*#INSTALL_DIR=$dir#" "$conf" > "$conf.tmp" && mv "$conf.tmp" "$conf"
  echo "Created $conf - edit JAVA_VERSION and RESTART_SERVICES"
fi

if [[ "$mode" == "cron" ]]; then
  line="30 4 * * * PATH=\"$PATH\" JAVA_UPDATER_CONFIG=\"$conf\" $bin >> \$HOME/java-updater.log 2>&1"
  if crontab -l 2>/dev/null | grep -qF "$bin"; then
    echo "Cron entry already present."
  else
    ( crontab -l 2>/dev/null; echo "$line" ) | crontab -
    echo "Added cron entry (daily 04:30)."
  fi
  echo "Test now with: JAVA_UPDATER_CONFIG=$conf $bin   (log of scheduled runs: ~/java-updater.log)"
  exit 0
fi

mkdir -p "$units"
sed "s#@SCRIPT@#$bin#; s#@CONFIG@#$conf#" "$here/systemd/java-updater.service" > "$units/java-updater.service"
install -m 644 "$here/systemd/java-updater.timer" "$units/java-updater.timer"
$ctl daemon-reload
$ctl enable --now java-updater.timer
echo "Done. Test now with: $ctl start java-updater.service && $jctl -u java-updater -n 20"
