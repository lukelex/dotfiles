# Stage only the public login UI. Keep activation separate.
dest := $(DESTDIR)/usr/share/dotfiles/greeter

.PHONY: stage native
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

native: stage
	install -Dm755 "$(HOME)/.local/bin/dayridge" "$(dest)/dayridge"
	set -eu; for scene in fuji alpine-lake bora-bora; do \
		"$(dest)/dayridge" render "$$scene" "$(DESTDIR)/fallback.png" --size 1600x900 --location 35,0 --at 2026-03-20T17:50:00Z; \
		magick "$(DESTDIR)/fallback.png" -strip "$(dest)/$$scene.jpg"; \
		magick "$(dest)/$$scene.jpg" -resize '960x540>' -blur 0x12 "$(dest)/$$scene-blur.jpg"; \
	done
	cargo build --quiet --locked --release --manifest-path ../backend/Cargo.toml --bin qs-greeter
	install -Dm755 ../backend/target/release/qs-greeter "$(dest)/qs-greeter"
	$(shell pkg-config --variable=libexecdir Qt6Core)/moc $$(pkg-config --cflags Qt6Qml Qt6Gui) native/keyboard.cpp -o "$(DESTDIR)/keyboard.moc"
	$(CXX) -std=c++17 -O2 -fPIC -shared -I"$(DESTDIR)" native/keyboard.cpp \
		-o "$(dest)/greeter/native/libkeyboard.so" $$(pkg-config --libs --cflags Qt6Qml Qt6Gui wayland-client xkbcommon)
