# Keyboard shortcuts

Hold Right Alt and tap the key below. For accents, release both keys
before typing the vowel. Shift the vowel for uppercase.

| Key | Result |
| --- | --- |
| Backtick | ã õ |
| `6` | â ê ô |
| `'` | á é í ó ú |
| `G` | à |
| `C` | ç (Shift for Ç) |
| `A`, `E`, `O` | å æ ø |
| `T` | `(╯°益°)╯彡┻━┻` |
| `M` | `¯\_(ツ)_/¯` |
| `H` | `HuEhUeHuE` |

The table flip and shrug require an application that accepts `Ctrl+Shift+U`
followed by a hexadecimal code point and Space. Neither macro presses Enter.

Both profiles emit AltGr combinations for XKB `us(mac)`. i3 and Hyprland
select that layout at login. Xorg also applies it when keyboards connect
via `linux/devices/pointers.conf` (linked as `30-pointers.conf`).
Ordinary quotes and backticks stay literal.

On a new desktop or after updating the checkout, run `./linux/install/sync`
from the repo root (add `--host NAME` if using a host overlay), then log
out and back in. Check `kmonad-device-manager ps` for a healthy process
for each connected keyboard. A disconnected keyboard should show `waiting`.

On an existing i3 session with the profiles already linked, the manager
reloads edits automatically. Run `setxkbmap -layout us -variant mac` to
apply the layout immediately or restore it after an X11 input reset.
