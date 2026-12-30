# Stage only the public login UI. Keep activation separate.
dest := $(DESTDIR)/usr/share/dotfiles/greeter

.PHONY: stage
stage:
	@test -n "$(DESTDIR)" || { echo "Set DESTDIR to an empty staging directory"; exit 1; }
	install -Dm644 ../greeter.qml ../DesignTokens.js -t "$(dest)"
	install -Dm755 i3-session "$(dest)/i3-session"
	install -Dm644 Login.qml -t "$(dest)/greeter"
	install -Dm644 ../lock/LockScreen.qml ../lock/LockBackdrop.qml -t "$(dest)/lock"
	install -Dm644 config.toml "$(DESTDIR)/etc/greetd/config.toml"
ifneq ($(WALLPAPER),)
	magick "$(WALLPAPER)" -auto-orient -resize '3840x2160>' -strip "$(dest)/sharp.jpg"
	magick "$(dest)/sharp.jpg" -resize '960x540>' -blur 0x12 "$(dest)/blur.jpg"
	sed -i 's|command = "|command = "/usr/bin/env GREETER_WALLPAPER=1 |' "$(DESTDIR)/etc/greetd/config.toml"
endif
