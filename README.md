# linux-server-java-update-service

Keeps a Java runtime on a Linux server up to date, automatically.

- Asks the [Azul Metadata API](https://api.azul.com/metadata/v1/docs/swagger) for the latest GA build of one Java major version (Zulu JRE or JDK, glibc).
- Verifies the SHA-256, unpacks into a versioned folder, atomically repoints `current`.
- Restarts your service(s) **only** when a new build was installed.
- Runs as a systemd timer (daily, randomized). Works as a system unit (root) or user unit (no root).
- Keeps the last N builds so you can roll back by repointing the symlink.

Requires: `bash`, `curl`, `python3`, `tar`, `flock`, `sha256sum`, systemd. Architectures: x64, aarch64, aarch32hf.

## Before you install: check how Java runs today

The updater only helps if your app starts Java through the `current` symlink. Check first:

```bash
# 1. Which Java is on the PATH, and where does it really live?
which java && readlink -f "$(which java)" && java -version

# 2. Which Java is the running app actually using? (the PATH one may differ)
ps -eo pid,user,args | grep '[j]ava'
readlink -f /proc/<PID>/exe

# 3. How is the app started? Find the unit and its ExecStart / Environment
systemctl list-units --type=service | grep -i <app>          # use --user on rootless hosts
systemctl cat <app>.service                                  # look for ExecStart=, JAVA_HOME=
```

Note down:

- **Service name**: goes into `RESTART_SERVICES`.
- **System or user unit**: decides `system` vs `user` install and `SYSTEMCTL_MODE`.
- **How Java is referenced**: absolute path, `JAVA_HOME`, or plain `java` from the PATH. Change it to `$INSTALL_DIR/current/bin/java` (or set `JAVA_HOME=$INSTALL_DIR/current`) and restart the app once.
- **Existing Java installs** (apt, SDKMAN, manual): the updater doesn't touch them. Leave them or remove them after confirming the app runs on the new path.

## Install

```bash
git clone <this repo> && cd linux-server-java-update-service
sudo ./install.sh system    # root-managed server (e.g. Raspberry Pi)
./install.sh user           # shared hosting without root (e.g. Uberspace)
```

Then edit the config (`/etc/java-updater.conf` or `~/.config/java-updater/java-updater.conf`; see `examples/`) and test:

```bash
sudo systemctl start java-updater.service && journalctl -u java-updater -n 20     # system
systemctl --user start java-updater.service && journalctl --user -u java-updater -n 20   # user
```

Make your app use `$INSTALL_DIR/current/bin/java` (e.g. `ExecStart=/opt/java/current/bin/java -jar ...`), so a symlink switch + restart is all it takes.

## Configuration

| Variable | Default | Meaning |
|---|---|---|
| `JAVA_VERSION` | required | Java major version to track |
| `PACKAGE_TYPE` | `jre` | `jre` or `jdk` |
| `INSTALL_DIR` | `$HOME/java` | Where builds and `current` live |
| `RESTART_SERVICES` | empty | systemd units to restart after an update |
| `SYSTEMCTL_MODE` | `system` | `system` or `user` |
| `SYSTEMCTL_PREFIX` | empty | e.g. `sudo` |
| `KEEP_VERSIONS` | `2` | Builds kept for rollback |

Change the schedule in `systemd/java-updater.timer` (`OnCalendar`).

## Examples

- `examples/raspberry-pi.conf`: Raspberry Pi running a Java web API, system-level systemd.
- `examples/uberspace.conf`: Uberspace account, `systemctl --user` services.
