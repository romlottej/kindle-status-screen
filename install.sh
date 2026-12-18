#!/bin/sh
# ./install.sh root@KINDLE http://THIS-COMPUTER:8571      copies the screen to the Kindle, or updates it
set -e
[ $# -eq 2 ] || { sed -n 2p "$0"; exit 2; }
cd "$(dirname "$0")"
[ -s token ] || { echo "Start server.py once first, it makes the token."; exit 1; }
DIR=/mnt/us/status-screen
ssh "$1" "mkdir -p $DIR /mnt/us/extensions/status-screen"
put() { ssh "$1" "cat > $3.new && mv $3.new $3" < "$2"; }
put "$1" kindle/dash.sh $DIR/dash.sh
put "$1" kindle/start.sh $DIR/start.sh
put "$1" kindle/kual/config.xml /mnt/us/extensions/status-screen/config.xml
put "$1" kindle/kual/menu.json /mnt/us/extensions/status-screen/menu.json
printf 'SERVER=%s\nTOKEN=%s\n# 0 = new data only when you press KEYBOARD. Automatic updates drain the battery very quickly.\n# Change it (minutes, for example 5) only if the Kindle always stays plugged in.\nREFRESH=0\nNIGHT_FROM=23    # at night the first page is only a big clock. The same number twice = never\nNIGHT_TO=7\nWIFI_SAVER=0     # 1 = Wi-Fi only while it is needed. SSH does not work then\n' "$2" "$(cat token)" |
  ssh "$1" "[ -f $DIR/config ] || cat > $DIR/config; chmod +x $DIR/*.sh"
echo "Done. Start it on the Kindle from KUAL, or with: ssh $1 $DIR/start.sh"
