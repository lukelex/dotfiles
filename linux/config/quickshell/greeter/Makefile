# Stage only the public login UI. Keep activation separate.
dest := $(DESTDIR)/usr/share/dotfiles/greeter
SCENE ?= fuji

.PHONY: stage native daylight
stage:
	@test -n "$(DESTDIR)" || { echo "Set DESTDIR to an empty staging directory"; exit 1; }
	install -Dm644 ../greeter.qml ../DesignTokens.js ../StatusProbe.qml ../LucideIcon.qml -t "$(dest)"
	install -Dm644 $(addprefix ../../lucide/svg/,battery.svg battery-warning.svg battery-charging.svg network.svg wifi.svg wifi-off.svg) -t "$(dest)/icons"
	install -Dm644 ../../hypr/lock-quotes.txt "$(dest)/quotes.txt"
	install -Dm755 i3-session "$(dest)/i3-session"
	install -Dm644 Login.qml Keyboard.qml widgets.json -t "$(dest)/greeter"
	install -Dm644 Sessions.js "$(dest)/greeter/Sessions.js"
	install -Dm644 native/qmldir native/keyboard.qmltypes -t "$(dest)/greeter/native"
	install -Dm644 ../lock/LockScreen.qml ../lock/LockBackdrop.qml -t "$(dest)/lock"
	install -Dm644 config.toml "$(DESTDIR)/etc/greetd/config.toml"
ifneq ($(WALLPAPER),)
	magick "$(WALLPAPER)" -auto-orient -resize '3840x2160>' -strip "$(dest)/sharp.jpg"
	magick "$(dest)/sharp.jpg" -resize '960x540>' -blur 0x12 "$(dest)/blur.jpg"
	sed -i 's|/usr/bin/env |&GREETER_WALLPAPER=1 |' "$(DESTDIR)/etc/greetd/config.toml"
endif

native: stage
	install -Dm755 "$(HOME)/.local/bin/dayridge" "$(dest)/dayridge"
	cargo build --quiet --locked --release --manifest-path ../backend/Cargo.toml --bin qs-greeter
	install -Dm755 ../backend/target/release/qs-greeter "$(dest)/qs-greeter"
	$(shell pkg-config --variable=libexecdir Qt6Core)/moc $$(pkg-config --cflags Qt6Qml Qt6Gui) native/keyboard.cpp -o "$(DESTDIR)/keyboard.moc"
	$(CXX) -std=c++17 -O2 -fPIC -shared -I"$(DESTDIR)" native/keyboard.cpp \
		-o "$(dest)/greeter/native/libkeyboard.so" $$(pkg-config --libs --cflags Qt6Qml Qt6Gui wayland-client xkbcommon)

# Public fallback frames while the runtime landscape is rendering.
daylight: stage
	cargo build --quiet --locked --release --manifest-path ../backend/Cargo.toml --bin qs-wallpaper
	set -eu; for phase in dawn:06:30 day:12:00 dusk:17:50 night:23:00; do \
		stamp=$$(date -u -d "2026-03-20 $${phase#*:}" +%s000); \
		XDG_CACHE_HOME="$(DESTDIR)/cache" ../backend/target/release/qs-wallpaper daylight \
		  "{\"source\":\"scene:$(SCENE)\",\"time\":$$stamp,\"preview\":false,\"latitude\":35,\"longitude\":0}" >/dev/null; \
		magick "$(DESTDIR)/cache/qs-daylight/frame.png" -strip "$(dest)/$${phase%%:*}-sharp.jpg"; \
		magick "$(dest)/$${phase%%:*}-sharp.jpg" -resize '960x540>' -blur 0x12 "$(dest)/$${phase%%:*}-blur.jpg"; \
	done
	sed -i 's|/usr/bin/env |&GREETER_WALLPAPER=daylight GREETER_SCENE=$(SCENE) |' "$(DESTDIR)/etc/greetd/config.toml"
