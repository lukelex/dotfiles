# Device notifications

`systemctl --user restart dotfiles-notifications.target` restarts the enabled
USB and Bluetooth watchers together. Each watcher can still be managed alone.
Use `systemctl --user list-dependencies dotfiles-notifications.target` to
check membership.

On desktops installed before this target existed, sync the desktop resources
first. For each previously enabled watcher, refresh its enablement links once
so it no longer starts directly from `default.target`. Omit disabled watchers:

```sh
systemctl --user reenable bluetooth-notify.service usb-notify.service
systemctl --user start dotfiles-notifications.target
```
