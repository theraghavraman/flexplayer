#!/usr/bin/env bash
# Installs the built snap under snapd, shows the library on a virtual screen,
# then plays a test video from ~/Videos and checks that mpv decoded it.
# Usage: bash scripts/snap_test.sh path/to/flexplayer_*.snap   (Ubuntu, CI)
set -u
snap_file="$1"
out="$PWD"

report() {
  echo '--- app output'; tail -40 "$out/snap-run.log" 2>/dev/null
  echo '--- sandbox denials'
  sudo journalctl -k --no-pager 2>/dev/null | grep -E 'apparmor="DENIED".*flexplayer' | tail -40 | tee "$out/snap-denials.txt"
  echo "sandbox denials: $(wc -l <"$out/snap-denials.txt")"
}
trap report EXIT

sudo apt-get update -qq
sudo apt-get install -y -qq xvfb x11-utils imagemagick ffmpeg pulseaudio pulseaudio-utils >/dev/null
sudo snap install gnome-46-2404 gtk-common-themes mesa-2404 >/dev/null
sudo snap install --dangerous "$snap_file" || exit 1
snap list flexplayer
snap connections flexplayer | tee "$out/snap-connections.txt"

mkdir -p "$HOME/Videos"
ffmpeg -loglevel error -y -f lavfi -i testsrc2=size=1280x720:rate=30 -f lavfi -i sine=frequency=440 \
  -t 60 -c:v libx264 -pix_fmt yuv420p -c:a aac "$HOME/Videos/flexplayer-test.mp4"

Xvfb :99 -screen 0 1600x1000x24 -ac -noreset >/dev/null 2>&1 &
sleep 2
export DISPLAY=:99
# snap refuses to start outside a login session, which CI machines don't have by default.
sudo loginctl enable-linger "$USER"
sleep 3
export XDG_RUNTIME_DIR="/run/user/$(id -u)"
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
pulseaudio --start --exit-idle-time=-1
pactl load-module module-null-sink >/dev/null

launch() {
  : >"$out/snap-run.log"
  systemd-run --user --unit=flexplayer-test --collect --setenv=DISPLAY=:99 \
    --property=StandardOutput=append:"$out/snap-run.log" --property=StandardError=append:"$out/snap-run.log" \
    /snap/bin/flexplayer "$@"
  for _ in $(seq 1 60); do
    xwininfo -root -tree | grep -q '"FlexPlayer"' && return 0
    sleep 1
  done
  echo '::error::No FlexPlayer window after 60 seconds'
  return 1
}
running() { systemctl --user is-active --quiet flexplayer-test; }
stop() { systemctl --user stop flexplayer-test 2>/dev/null; sleep 3; }

launch || exit 1
sleep 15
import -window root "$out/snap-library.png"
running || { echo '::error::FlexPlayer quit while showing the library'; exit 1; }
cp "$out/snap-run.log" "$out/snap-library.log"
stop

launch "$HOME/Videos/flexplayer-test.mp4" || exit 1
sleep 20
import -window root "$out/snap-playing.png"
running || { echo '::error::FlexPlayer quit while playing'; exit 1; }
cp "$out/snap-run.log" "$out/snap-playing.log"
stop
# media_kit reports the video size once mpv has decoded frames.
grep -q 'width: 1280, height: 720' "$out/snap-playing.log" || { echo '::error::The test video did not play'; exit 1; }
# Its own settings live in the snap's folder; the library reads the real ~/Videos.
ls -a "$HOME/snap/flexplayer/current" || true
echo 'FlexPlayer showed the library and played the test video inside the snap.'
