# linux-server-java-update-service

Keeps a Java runtime on a Linux server up to date, automatically.

- Asks the [Azul Metadata API](https://api.azul.com/metadata/v1/docs/swagger) for the latest GA build of one Java major version (Zulu JRE or JDK, glibc).
- Verifies the SHA-256, unpacks into a versioned folder, atomically repoints `current`.
- Restarts your service(s) **only** when a new build was installed.
- Runs once a day: as a systemd timer (system unit with root, or user unit without), or from cron on hosts without systemd (restarting services through supervisord).
- Keeps the last N builds so you can roll back by repointing the symlink.

Requires: `bash` (4.2 or newer), `curl`, `python3`, `tar`, `flock`, `sha256sum`, and either systemd or cron. Architectures: x64, aarch64, aarch32hf.

## How it works

Every run does the same eight steps:

1. Detect the CPU architecture (`uname -m`).
2. Ask the Azul Metadata API for the latest GA Zulu build of `JAVA_VERSION` (glibc, no CRaC, no JavaFX) and read the SHA-256 from the same response.
3. If `<INSTALL_DIR>/current` already points to that build: log `Up to date` and stop. This is what happens on almost every run.
4. Download the tarball, verify the SHA-256, unpack it in a temporary folder.
5. Move it to `<INSTALL_DIR>/<build>`.
6. Switch `current` atomically (`ln -sfn` to a temporary name, then `mv -T`).
7. Restart each service in `RESTART_SERVICES`. Only now, and only because a new build was installed.
8. Remove old builds, keeping the newest `KEEP_VERSIONS`.

A `flock` prevents two runs from overlapping. Running Java processes keep using the old build until they are restarted, which is why step 7 exists.

The query has two filters that are easy to forget: without `crac_supported=false` the first result can be a CRaC build, and without `lib_c_type=glibc` it can be a musl (Alpine) build.

## Before you install: check how Java runs today

The updater only helps if your app starts Java through the `current` symlink. Spend five minutes answering these questions first; the answers are the values you need in the next steps. Each step shows what to run, what you should see, and what to write down.

### 1. Is the app running, and which Java binary does it use?

```bash
ps -eo pid,user,args | grep '[j]ava'
```

Example output:

```
548 root  /home/ft/.sdkman/candidates/java/current/bin/java -Dspring.profiles.active=production -jar app.jar
```

Read it as: `pid  user  full command`.

- **User column**: `root` means a system-level service, so use `sudo ./install.sh system`. Your own user on a host without root means `./install.sh user` (systemd available: `systemctl --user` works) or `./install.sh cron` (no systemd, e.g. Uberspace 7 with supervisord).
- **Path to `java`**: a full path (as above) is easy to change. A bare `java` means the PATH decides, so go to step 2.
- **Nothing printed?** The app isn't running, or it isn't a Java process. Start it first.

> Write down: **the user** and **the current java path**.

### 2. Which Java is on the PATH, and what version?

```bash
readlink -f "$(which java)"; java -version
```

Example output:

```
/home/ft/.sdkman/candidates/java/25.0.2-zulu/bin/java
openjdk version "25.0.2" ... OpenJDK Runtime Environment Zulu25.32+17-CA ...
```

This can differ from step 1: the PATH Java is what *you* get in a shell, step 1 is what the *app* uses. Only step 1 matters for the updater, but the PATH tells you where Java was installed from (`/usr/lib/jvm` = apt, `.sdkman` = SDKMAN, `/opt` = manual).

> Write down: **the major version** (e.g. 25) for `JAVA_VERSION`, and **where it came from**, so you can remove it later.

### 3. How is the app started? Find the service

```bash
systemctl list-units --type=service | grep -i <part-of-app-name>     # add --user on hosts without root
systemctl cat <name>.service
```

You should see a unit with an `ExecStart=` line. Two cases:

- `ExecStart` calls `java` directly: this is the line you will change.
- `ExecStart` calls a **wrapper script** (e.g. `start.sh`): open it with `cat`. The Java path is in there, possibly via `JAVA_HOME` or a sourced file such as `sdkman-init.sh`.

Also look for `User=` (none means root), `Environment=JAVA_HOME=...`, and `Restart=` (`always` or `on-failure` means a plain `systemctl restart` is safe).

> Write down: **the exact service name** (for `RESTART_SERVICES`), **the file that contains the Java path** (unit or script), and whether it is a **system or user** unit.

### 4. Check the platform

```bash
uname -m; getconf GNU_LIBC_VERSION
```

You should see `x86_64`, `aarch64` or `armv7l`, and `glibc 2.xx`. The updater supports those three architectures and the Azul **glibc** builds. If you see `musl` (Alpine) it will not work as is.

### Checklist before moving on

| You need | Used for |
|---|---|
| Service name | `RESTART_SERVICES` |
| System or user | `install.sh system`, `user` or `cron`, `SERVICE_MANAGER` |
| Java major version | `JAVA_VERSION` |
| File + line with the Java path | the one edit you make to use `$INSTALL_DIR/current/bin/java` |
| Old Java location | optional cleanup after everything works |

Don't change anything yet. Install the updater first, let it download Java, and only then edit the path and restart the app once (see below).

## Install

```bash
git clone https://github.com/FDelporte/linux-server-java-update-service && cd linux-server-java-update-service
sudo ./install.sh system    # root-managed server (e.g. Raspberry Pi)
./install.sh user           # no root, systemd available (`systemctl --user` works)
./install.sh cron           # no root, no systemd: cron + supervisord (e.g. Uberspace 7)
```

Then edit the config (`/etc/java-updater.conf` or `~/.config/java-updater/java-updater.conf`; see `examples/`) and test:

```bash
sudo systemctl start java-updater.service && journalctl -u java-updater -n 20     # system
systemctl --user start java-updater.service && journalctl --user -u java-updater -n 20   # user
JAVA_UPDATER_CONFIG=~/.config/java-updater/java-updater.conf ~/bin/java-updater.sh        # cron
```

### Switch your app to the managed Java

1. Leave `RESTART_SERVICES` empty in the config for the first run, so it only downloads Java.
2. After the test run, confirm the new Java exists: `<INSTALL_DIR>/current/bin/java -version`.
3. Edit the file you noted in the checklist (unit or wrapper script) so it uses `<INSTALL_DIR>/current/bin/java` (e.g. `/opt/java/current/bin/java -jar ...`), then restart the app by hand once.
4. Confirm with `ps -eo pid,user,args | grep '[j]ava'` that the process uses the new path.
5. Fill in `RESTART_SERVICES` with the service name. From now on a new build means: symlink switch, then restart.
6. Remove the old Java (apt, SDKMAN, manual) only after the app has run fine on the new path for a while.

## Rollback

Every build lives in its own folder, so going back means repointing one symlink and restarting the service:

```bash
ls <INSTALL_DIR>                                            # the builds that are kept
ln -sfn <INSTALL_DIR>/<previous-build> <INSTALL_DIR>/current
sudo systemctl restart <service>                            # or: supervisorctl restart <service>
```

The updater switches back to the newest build on its next run. To stay on the old one while you investigate, disable the timer (`systemctl disable --now java-updater.timer`) or comment out the cron line.

## Check upfront: will the new Java start on an old OS?

The Azul build is self-contained, but it still needs the C library (glibc) of the host. On a very old system (for example glibc 2.17 on CentOS 7) you can check this on any machine, without installing anything: download the tarball for that platform, extract it, and list the glibc symbol versions it references.

```bash
grep -a -o -r 'GLIBC_2\.[0-9]*' --include='*.so' --include=java . | sed 's/.*GLIBC_2\.//' | sort -n -u | tail -3
```

If the highest number is not above what `getconf GNU_LIBC_VERSION` reports on the server, the runtime will start. This does not test your application. Before you edit the service, also try `timeout 60 <INSTALL_DIR>/current/bin/java -jar app.jar`, but only if a second instance cannot do damage (a shared production database, for example).

## Configuration

| Variable | Default | Meaning |
|---|---|---|
| `JAVA_VERSION` | required | Java major version to track |
| `PACKAGE_TYPE` | `jre` | `jre` or `jdk` |
| `INSTALL_DIR` | `$HOME/java` | Where builds and `current` live |
| `RESTART_SERVICES` | empty | systemd units to restart after an update |
| `SERVICE_MANAGER` | `systemd` | `systemd`, `systemd-user` or `supervisord` |
| `SYSTEMCTL_PREFIX` | empty | e.g. `sudo` |
| `KEEP_VERSIONS` | `2` | Builds kept for rollback |

Change the schedule in `systemd/java-updater.timer` (`OnCalendar`), or in `crontab -e` for cron installs.

## Examples

- `examples/raspberry-pi.conf`: Raspberry Pi running a Java web API, system-level systemd.
- `examples/uberspace.conf`: Uberspace 7 account: supervisord services, cron job.
