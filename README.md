# AwakeBar

Small macOS menu bar app with two switches:

- **Keep screen on**: runs `caffeinate -dimsu` for the chosen time, so the Mac doesn't sleep or lock.
- **Stay awake with lid closed**: runs `pmset -a disablesleep 1` and turns it back off when the time is up. Asks for your password.

Pick 1 to 24 hours (default 3). Opens at login.

## Build and install

```sh
./build.sh install
```

Needs the Xcode command line tools. Installs to `~/Applications/AwakeBar.app`.

## Skip the password prompt

Add a sudo rule that only allows `pmset -a disablesleep 0` and `1`. Run once:

```sh
echo "$(whoami) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1" | sudo tee /etc/sudoers.d/awakebar && sudo chmod 440 /etc/sudoers.d/awakebar && sudo visudo -c
```

Without it the app asks for your password each time. Remove with `sudo rm /etc/sudoers.d/awakebar`.
