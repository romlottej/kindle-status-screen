#!/mnt/us/usbnet/bin/busybox ash
# Status screen for a Kindle 4 (no touch). It shows the pages that server.py sends and reports what you choose.
# The screen is a grid of 37 x 50 letters. The outer ring stays empty because the frame hides part of it.
#
#   top side buttons      page back           up / down, OK   select, open, choose
#   bottom side buttons   next page           BACK            close an opened item
#   HOME                  first page          KEYBOARD        fetch new data
#   MENU                  leave, back to the normal Kindle
#
# New data comes only when you ask for it, because fetching it every few minutes drains the battery very quickly.
# Change REFRESH only if the Kindle always stays plugged in. Settings are in "config" next to this file.
export PATH=/mnt/us/usbnet/bin:/usr/sbin:/usr/bin:/sbin:/bin
D=$(cd "$(dirname "$0")" && pwd)
SELF=$D/dash.sh
REFRESH=0; NIGHT_FROM=23; NIGHT_TO=7; WIFI_SAVER=0
. "$D/config"          # SERVER, TOKEN, and changes to the line above
T=/tmp/kindle-status-screen; mkdir -p $T
FIFO=$T/keys
INV=$(printf '\001')
COLS=35; ROWS=48
PAGE=0; SEL=1; OPEN=""; OSEL=1; ASK=""; NIGHT=0; LASTCLOCK=""
DOFF=0; FOLLOW=0   # DOFF = screen of a long view, FOLLOW = keep the selected line visible
WGRACE=120   # with WIFI_SAVER: seconds Wi-Fi stays on after the last use
WOFF=$(( $(date +%s) + 600 ))   # when Wi-Fi goes off; the first 10 minutes are for SSH

log() { echo "$(date '+%F %T') $*" >> $D/dash.log; }
pad() { printf "%-${COLS}.${COLS}s" "$1"; }

charging() { [ "$(lipc-get-prop com.lab126.powerd isCharging 2>/dev/null)" = 1 ]; }

wifi_on() {  # make sure Wi-Fi is connected (up to ~30 s); pushes the off-deadline out
  WOFF=$(( $(date +%s) + WGRACE ))
  [ "$(lipc-get-prop com.lab126.wifid cmState 2>/dev/null)" = CONNECTED ] && return 0
  lipc-set-prop com.lab126.cmd wirelessEnable 1 >/dev/null 2>&1
  i=0
  while [ $i -lt 30 ]; do
    if [ "$(lipc-get-prop com.lab126.wifid cmState 2>/dev/null)" = CONNECTED ] && ifconfig wlan0 2>/dev/null | grep -q 'inet addr'; then
      sleep 1; return 0
    fi
    sleep 1; i=$((i+1))
  done
  log "wifi did not connect"; return 1
}

wifi_idle() {  # every minute: Wi-Fi off once it was not used for a while
  [ "$WIFI_SAVER" = 1 ] || return
  [ $(date +%s) -lt $WOFF ] && return
  charging && return
  [ "$(lipc-get-prop com.lab126.cmd wirelessEnable 2>/dev/null)" = 0 ] && return
  lipc-set-prop com.lab126.cmd wirelessEnable 0 >/dev/null 2>&1; log "wifi off"
}

status() {  # one line on the bottom row while the network is in use
  fbink -q -h -x 1 -y $ROWS -- "$(pad "  $1")"
  [ -f $T/shown ] && sed -i "${ROWS}s/.*/~/" $T/shown      # so that the next drawing replaces it
}

fetch() {
  wifi_on || { echo fail > $T/fstate; return 1; }
  batt=$(lipc-get-prop com.lab126.powerd battLevel 2>/dev/null)
  if curl -s -f -m 10 -H "X-Token: $TOKEN" "$SERVER/data?battery=$batt" -o $T/new.txt && grep -q '^H|' $T/new.txt; then
    mv $T/new.txt $T/data.txt; date +%s > $T/ok; echo ok > $T/fstate
  else echo fail > $T/fstate; fi
  echo "$batt" > $T/batt
}

clock() {  # local HH:MM from the Kindle's UTC clock + server-sent offset ($1 = epoch, default now)
  off=$(awk -F'|' '$1=="H" {print $2}' $T/data.txt 2>/dev/null); off=${off:-0}
  t=$(( ${1:-$(date -u +%s)} + off ))
  printf '%02d:%02d' $(( t / 3600 % 24 )) $(( t / 60 % 60 ))
}

updated() {  # header tag: time of the data on screen, or that the last refresh failed
  if [ "$(cat $T/fstate 2>/dev/null)" = fail ]; then echo "NO WIFI"
  elif [ -f $T/ok ]; then echo "upd $(clock $(cat $T/ok))"
  else echo "no data"; fi
}

npages() { awk -F'|' '$1=="T"' $T/data.txt 2>/dev/null | wc -l; }

# body lines for the current view -> $T/body ; item ids -> $T/ids ; option keys/labels -> $T/opts
body() {
  awk -F'|' -v page=$PAGE -v sel=$SEL -v open="$OPEN" -v osel=$OSEL -v ask="$ASK" -v inv="$INV" \
      -v ids=$T/ids -v opts=$T/opts -v sf=$T/selrow '
    function o(s) { print s; ln++ }
    FNR==NR { hid[$0]=1; next }
    $1=="I" && ($3 in hid) { next }
    open=="" && $1=="L" && $2==page {
      t=$3; if (substr(t,1,1)=="!") o(inv substr(t,2)); else o(t); next }
    open=="" && $1=="I" && $2==page {
      n++; t=$4; iv=(n==sel); if (substr(t,1,1)=="!") { t=substr(t,2); iv=1 }
      if (n==sel) sr=ln+1
      o((iv ? inv : "") "> " t); o(""); print n "|" $3 > ids; next }
    open!="" && $1=="D" && $2==open { o($3); next }
    open!="" && $1=="O" && $2==open { on++; ok[on]=$3; ol[on]=$4; print on "|" $3 "|" $4 > opts; next }
    END {
      if (open=="") { if (n==0) printf "" > ids; print sr+0 > sf; exit }
      o("")
      for (i=1; i<=on; i++) { if (i==osel) sr=ln+1; o((i==osel ? inv : "") "  > " ol[i]); o("") }
      o("")
      if (ask!="") o(inv "Send: " ask " ?  OK=yes")
      else if (on>0) o("OK = choose   BACK = close")
      else o("OK / BACK = close")
      if (on==0) { printf "" > opts; sr=ln }
      print sr+0 > sf
    }' $T/hidden $T/data.txt > $T/body
}

# show one screen of $T/body: lists follow the selection, an opened item turns with the side buttons
window() {
  body
  ni=$(wc -l < $T/ids | tr -d ' ')   # an item vanished (e.g. ticked off): keep the selection on the list
  if [ -z "$OPEN" ] && [ "$ni" -gt 0 ] && [ $SEL -gt "$ni" ]; then SEL=$ni; body; fi
  if [ $PAGE = 0 ] && [ -z "$OPEN" ]; then H=32; else H=44; fi
  tot=$(wc -l < $T/body | tr -d ' ')
  if [ "$tot" -gt $H ] && [ -n "$OPEN" ] && [ -z "$ASK" ]; then   # long item: the page counter replaces the hint line
    sed -i '$d' $T/body; tot=$((tot-1))
  fi
  if [ "$tot" -le $H ]; then cat $T/body; echo 0 > $T/maxp; DOFF=0; return; fi
  C=$((H-1)); maxp=$(( (tot - 1) / C )); echo $maxp > $T/maxp
  sr=$(cat $T/selrow 2>/dev/null); sr=${sr:-1}
  if [ -z "$OPEN" ] || [ $FOLLOW = 1 ]; then DOFF=$(( (sr + 3 - 1) / C )); fi
  [ $DOFF -gt $maxp ] && DOFF=$maxp
  sed -n "$((DOFF*C+1)),$(((DOFF+1)*C))p" $T/body > $T/win
  n=$(wc -l < $T/win | tr -d ' ')
  cat $T/win; while [ $n -lt $C ]; do echo; n=$((n+1)); done
  if [ -n "$OPEN" ]; then echo "  -- $((DOFF+1))/$((maxp+1)) --   side buttons = turn"
  else echo "  -- $((DOFF+1))/$((maxp+1)) --   v = more"; fi
}

build() {
  : > $T/ids; : > $T/opts
  N=$(npages); [ "$N" -gt 0 ] || N=1
  name=$(awk -F'|' -v p=$PAGE '$1=="T" && $2==p {print $3}' $T/data.txt 2>/dev/null)
  st=$(updated)
  b=$(cat $T/batt 2>/dev/null)
  {
    if [ $PAGE = 0 ]; then
      l=$name; r="$st  bat ${b}%"
    else
      l="[$PAGE/$((N-1))] $name"; r="$st"
    fi
    awk -v l="$l" -v r="$r" -v w=$COLS 'BEGIN { if (length(l) + length(r) >= w) l = substr(l, 1, w - length(r) - 1)
      printf "%s%" (w - length(l)) "s\n", l, r }'
    echo "-----------------------------------"
    if [ $PAGE = 0 ] && [ $NIGHT = 1 ] && [ -z "$OPEN" ]; then
      i=0; while [ $i -lt 14 ]; do echo; i=$((i+1)); done
      awk -F'|' '$1=="I" && $2==0 && substr($4,1,1)=="!" {print " " substr($4,2)}' $T/data.txt   # only what is urgent
      echo
      awk -F'|' '$1=="W" {print " " $2}' $T/data.txt
    else
      window
    fi
  } > $T/top
  # fixed frame: 46 body rows, then divider + hint line (bottom grid row stays empty: bezel)
  awk -v n=$((ROWS-2)) 'NR<=n {print} END {for (i = NR; i < n; i++) print ""}' $T/top > $T/screen
  if [ $PAGE = 0 ] && [ $NIGHT = 0 ] && [ -z "$OPEN" ]; then
    # footer lines on rows 35-39, above the big clock
    awk -F'|' '$1=="W" {print $2}' $T/data.txt | head -5 > $T/w
    awk -v wf=$T/w 'BEGIN { while ((getline l < wf) > 0) w[++k]=l }
      { if (NR>=35 && NR<35+k) print w[NR-34]; else print }' $T/screen > $T/s2 && mv $T/s2 $T/screen
  fi
  if [ $PAGE != 0 ] && [ -z "$OPEN" ]; then
    # a picture made of letters at the bottom, only if the text leaves room
    awk -F'|' -v p=$PAGE '$1=="A" && $2==p {print $3}' $T/data.txt > $T/art
    a=$(wc -l < $T/art | tr -d ' '); used=$(awk 'NF {n=NR} END {print n+0}' $T/screen)
    if [ "$a" -gt 0 ] && [ $(( used + a + 1 )) -le $((ROWS-2)) ]; then
      awk -v af=$T/art -v st=$((ROWS-2-a+1)) 'BEGIN { while ((getline l < af) > 0) w[++k]=l }
        { if (NR>=st && NR<st+k) print w[NR-st+1]; else print }' $T/screen > $T/s2 && mv $T/s2 $T/screen
    fi
  fi
  echo "-----------------------------------" >> $T/screen
  if [ $PAGE = 0 ]; then pad "^v OK open MENU exit KBD=new" >> $T/screen
  else pad "<>pg ^vOK KBD=new  $(clock) ${b}%" >> $T/screen; fi
  echo >> $T/screen
  tr '\177' '|' < $T/screen > $T/s2 && mv $T/s2 $T/screen   # '|' travels as DEL in the data
}

bigclock() {  # $1 = force
  c=$(clock)
  [ "$1" != force ] && [ "$c" = "$LASTCLOCK" ] && return
  LASTCLOCK=$c
  if [ $PAGE = 0 ] && [ -z "$OPEN" ]; then
    if [ $NIGHT = 1 ]; then fbink -q -S 10 -m -y 0 -Y 140 -- "$c"
    else fbink -q -S 5 -m -y 0 -Y 670 -- "$c"; fi
  fi
}

draw() {  # $1 = full -> flash
  build
  # the big clock is not part of the grid: repaint those rows when it goes away
  v="$PAGE:$OPEN:$NIGHT"
  case "$LASTVIEW" in 0::*) [ "$v" != "$LASTVIEW" ] && [ -f $T/shown ] && sed -i '8,46s/.*/~/' $T/shown ;; esac
  LASTVIEW=$v
  if [ "$1" = full ] || [ ! -f $T/shown ]; then
    fbink -q -c -f
    : > $T/shown
  fi
  r=0
  while IFS= read -r line; do
    old=$(sed -n "$((r+1))p" $T/shown 2>/dev/null)
    if [ "$line" != "$old" ]; then
      case "$line" in
        "$INV"*) fbink -q -h -x 1 -y $((r+1)) -- "$(pad "${line#?}")" ;;
        *) fbink -q -x 1 -y $((r+1)) -- "$(pad "$line")" ;;
      esac
    fi
    r=$((r+1))
  done < $T/screen
  if ! cmp -s $T/screen $T/shown 2>/dev/null || [ "$1" = full ]; then bigclock force; else bigclock; fi
  cp $T/screen $T/shown
}

act() { curl -s -f -m 10 -H "X-Token: $TOKEN" -d "$1|$2" "$SERVER/act" > /dev/null; }

send() {  # $1 id $2 key $3 label
  echo "$(date '+%F %T')|$1|$2" >> $D/actions.log
  case "$2" in +*) ;; *) echo "$1" >> $T/hidden ;; esac   # a key that starts with + leaves the item in the list
  status "sending ..."
  if wifi_on && act "$1" "$2"; then fetch; else echo "$1|$2" >> $D/actions.pending; fi
}

flush_pending() {
  [ -s $D/actions.pending ] || return
  mv $D/actions.pending $T/p
  while IFS='|' read id a; do act "$id" "$a" || echo "$id|$a" >> $D/actions.pending; done < $T/p
}

nitems() { wc -l < $T/ids | tr -d ' '; }
nopts() { wc -l < $T/opts | tr -d ' '; }

go() { PAGE=$1; SEL=1; OPEN=""; OSEL=1; ASK=""; DOFF=0; FOLLOW=0; }

key() {
  case "$1" in
    KEY_PAGEUP|KEY_F21) k=next ;;     # bottom left, bottom right
    KEY_F23|KEY_PAGEDOWN) k=prev ;;   # top left, top right
    KEY_RIGHT) k=right ;; KEY_LEFT) k=left ;; KEY_UP) k=up ;; KEY_DOWN) k=down ;;
    KEY_ENTER|KEY_SELECT|KEY_KPENTER|KEY_F24) k=ok ;;
    KEY_HOME) k=home ;; KEY_MENU) k=menu ;; KEY_BACK) k=back ;;
    KEY_KEYBOARD) k=refresh ;;
    *) log "unknown key $1"; return ;;
  esac
  if [ $k = refresh ]; then   # works on every page and view, also while a choice waits for OK
    status "refreshing ..."
    fetch; flush_pending; newalerts; draw full; return
  fi
  N=$(npages); [ "$N" -gt 0 ] || N=1
  if [ -n "$ASK" ]; then
    if [ $k = ok ]; then
      kk=$(sed -n "${OSEL}p" $T/opts | cut -d'|' -f2)
      send "$OPEN" "$kk" "$ASK"; OPEN=""; DOFF=0; FOLLOW=0
    fi
    ASK=""; draw; return
  fi
  case $k in
    menu) log "menu -> exit"; quit ;;
    home) go 0 ;;
    next) if [ -n "$OPEN" ] && [ $DOFF -lt $(cat $T/maxp 2>/dev/null || echo 0) ]; then DOFF=$((DOFF+1)); FOLLOW=0
          elif [ -n "$OPEN" ] && [ "$(cat $T/maxp 2>/dev/null)" != 0 ]; then :
          else go $(( (PAGE + 1) % N )); fi ;;
    prev) if [ -n "$OPEN" ] && [ $DOFF -gt 0 ]; then DOFF=$((DOFF-1)); FOLLOW=0
          elif [ -n "$OPEN" ] && [ "$(cat $T/maxp 2>/dev/null)" != 0 ]; then :
          else go $(( (PAGE + N - 1) % N )); fi ;;
    back|left) if [ -n "$OPEN" ]; then OPEN=""; OSEL=1; DOFF=0; FOLLOW=0; elif [ $k = left ]; then go $(( (PAGE + N - 1) % N )); fi ;;
    right) [ -z "$OPEN" ] && go $(( (PAGE + 1) % N )) ;;
    up) if [ -n "$OPEN" ]; then FOLLOW=1; [ $OSEL -gt 1 ] && OSEL=$((OSEL-1)); elif [ $SEL -gt 1 ]; then SEL=$((SEL-1)); fi ;;
    down) if [ -n "$OPEN" ]; then FOLLOW=1; [ $OSEL -lt $(nopts) ] && OSEL=$((OSEL+1)); elif [ $SEL -lt $(nitems) ]; then SEL=$((SEL+1)); fi ;;
    ok)
      if [ -n "$OPEN" ]; then
        if [ $(nopts) -gt 0 ]; then ASK=$(sed -n "${OSEL}p" $T/opts | cut -d'|' -f3); FOLLOW=1; else OPEN=""; DOFF=0; fi
      else
        id=$(sed -n "${SEL}p" $T/ids | cut -d'|' -f2)
        case "$id" in
          go-*) go ${id#go-} ;;
          "") ;;
          *) OPEN=$id; OSEL=1; DOFF=0; FOLLOW=0 ;;
        esac
      fi ;;
  esac
  draw
}

nightcheck() {
  h=$(clock | cut -d: -f1); h=${h#0}
  n=0
  if [ $NIGHT_FROM -gt $NIGHT_TO ]; then { [ ${h:-0} -ge $NIGHT_FROM ] || [ ${h:-0} -lt $NIGHT_TO ]; } && n=1
  else [ ${h:-0} -ge $NIGHT_FROM ] && [ ${h:-0} -lt $NIGHT_TO ] && n=1; fi
  if [ $n != $NIGHT ]; then NIGHT=$n; return 0; fi
  return 1
}

newalerts() {  # is there something urgent that was not shown before?
  f=$(awk -F'|' '$1=="F" {print $2}' $T/data.txt 2>/dev/null)
  new=0
  for i in $(echo "$f" | tr ',' ' '); do grep -q "^$i\$" $T/fseen 2>/dev/null || { new=1; echo "$i" >> $T/fseen; }; done
  [ $new = 1 ]
}

quit() {
  kill $EVPIDS $TICK 2>/dev/null
  rm -f $FIFO $T/shown
  fbink -q -c -f
  lipc-set-prop com.lab126.powerd preventScreenSaver 0 >/dev/null 2>&1
  /etc/init.d/framework start >/dev/null 2>&1
  log "stopped"
  exit 0
}
replaced() { kill $EVPIDS $TICK 2>/dev/null; log "replaced by newer copy"; exit 0; }
trap quit TERM INT
trap replaced USR1

# only one copy may run
others() {
  for p in /proc/[0-9]*; do
    q=${p#/proc/}; [ "$q" = $$ ] && continue
    # the whole command line must match, or this would also stop an SSH session that mentions the script
    case "$(tr '\0' ' ' < $p/cmdline 2>/dev/null)" in "/mnt/us/usbnet/bin/busybox ash $SELF "*) echo $q ;; esac
  done
}
o=$(others); if [ -n "$o" ]; then kill -USR1 $o 2>/dev/null; sleep 3; o=$(others); [ -n "$o" ] && kill -9 $o 2>/dev/null; fi
log "start"
touch $T/hidden $T/fseen
grep -q '^__none__$' $T/hidden || echo __none__ >> $T/hidden   # awk FNR==NR needs a non-empty first file
/etc/init.d/framework stop >/dev/null 2>&1        # the normal Kindle screen; MENU starts it again
lipc-set-prop com.lab126.powerd preventScreenSaver 1 >/dev/null 2>&1
sleep 2
fetch; r=0; while [ "$(cat $T/fstate)" = fail ] && [ $r -lt 10 ]; do sleep 30; fetch; r=$((r+1)); done   # Wi-Fi can be late
nightcheck
newalerts
rm -f $FIFO; mkfifo $FIFO
exec 3<>$FIFO
killall evtest 2>/dev/null; sleep 1   # an older copy's readers would keep the exclusive grab
EVPIDS=""
for e in /dev/input/event0 /dev/input/event1; do
  evtest --grab $e 2>/dev/null | while read -r l; do
    case "$l" in *"(EV_KEY)"*"value 1") l=${l##*(KEY_}; echo "KEY_${l%%)*}" >&3 ;; esac
  done &
  EVPIDS="$EVPIDS $!"
done
( while :; do sleep 60; echo TICK >&3; done ) & TICK=$!
draw full
n=0
while read -r ev <&3; do
  if [ "$ev" = TICK ]; then
    n=$((n+1))
    wifi_idle
    [ $((n % 5)) = 0 ] && lipc-set-prop com.lab126.powerd preventScreenSaver 1 >/dev/null 2>&1
    [ "$REFRESH" -gt 0 ] && [ $((n % REFRESH)) = 0 ] && { fetch; flush_pending; }
    if nightcheck; then draw full
    elif newalerts; then go 0; draw full
    elif [ $((n % 30)) = 0 ] && [ $NIGHT = 0 ]; then draw full
    else draw; fi
  else
    key "$ev"
  fi
done
