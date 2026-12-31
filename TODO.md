# TODO

## Lock screen

- [x] Add a private mode that hides notification titles.
- [x] Add optional OLED protection with a black idle background and subtle clock movement between locks.
- [x] Require password authentication and confirmation for restart and shutdown while locked.
- [x] Add high contrast, a larger password prompt and keyboard-only power controls.

## Plymouth boot splash

- [ ] Create a lightweight `#111820` slate theme with a small original emblem, subtle progress animation, and greeter typography and accents. Support HiDPI and multiple resolutions.
- [ ] Keep the slate background through the handoff to Cage, then fade in the login wallpaper and controls. Check for console flashes and black frames.
- [ ] Preserve disk encryption prompts, boot failure and recovery messages, and Escape for diagnostics. Match the shutdown and restart animations.
- [ ] Manage the theme in dotfiles and add an opt-in Arch installer for `mkinitcpio` and systemd-boot with backups and rollback. Test boot and rollback in a VM before hardware activation.
