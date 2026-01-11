#!/bin/bash
# Live Unraid poster (no external deps).
# Keys: q=quit, +=faster refresh, -=slower refresh

set +u

# ---------- colours (ANSI 256) ----------
C_RESET=$'\033[0m'
C_BOLD=$'\033[1m'
C_DIM=$'\033[2m'

C_ORANGE=$'\033[38;5;214m'
C_TEAL=$'\033[38;5;37m'
C_CYAN=$'\033[38;5;51m'
C_MAG=$'\033[38;5;201m'
C_GRAY=$'\033[38;5;245m'
C_DARK=$'\033[38;5;238m'

# Gradient palette (green -> yellow -> orange -> red)
GRAD=(46 82 118 154 190 226 220 214 208 202 196)

col() { printf "\033[38;5;%sm" "$1"; }

# ---------- helpers ----------
cols() { tput cols 2>/dev/null || echo 100; }
rows() { tput lines 2>/dev/null || echo 40; }

hide_cursor() { printf "\033[?25l"; }
show_cursor() { printf "\033[?25h"; }
clear_screen() { printf "\033[2J\033[H"; }

# move+print at row/col (1-indexed)
put_at() {
  local r="$1" c="$2"; shift 2
  printf "\033[%s;%sH%s" "$r" "$c" "$*"
}

# safe trim/pad to width
fit() {
  local s="$1" w="$2"
  if ((${#s} > w)); then
    printf "%s" "${s:0:w}"
  else
    printf "%-${w}s" "$s"
  fi
}

# gradient bar for percent 0-100
bar_pct() {
  local pct="$1" width="$2"
  ((pct<0)) && pct=0
  ((pct>100)) && pct=100
  local filled=$(( pct*width/100 ))
  local out=""
  local i
  for ((i=1;i<=width;i++)); do
    if (( i<=filled )); then
      # pick gradient colour by relative fill
      local idx=$(( (i-1)*(${#GRAD[@]}-1) / (width>1?width-1:1) ))
      out+="$(col ${GRAD[$idx]})█"
    else
      out+="$C_DARK·"
    fi
  done
  printf "%b%s%b" "$C_RESET" "$out" "$C_RESET"
}

# bar for a rate (bytes/sec) vs a max scale
bar_rate() {
  local v="$1" max="$2" width="$3"
  ((max<=0)) && max=1
  local pct=$(( v*100/max ))
  ((pct>100)) && pct=100
  bar_pct "$pct" "$width"
}

human_bytes() {
  local b="$1"
  local units=(B KB MB GB TB)
  local u=0
  local n=$b
  while (( n >= 1024 && u < ${#units[@]}-1 )); do
    n=$(( n/1024 ))
    ((u++))
  done
  printf "%s%s" "$n" "${units[$u]}"
}

human_rate() {
  local bps="$1"
  if (( bps < 1024 )); then printf "%dB/s" "$bps"; return; fi
  local kb=$(( (bps + 512)/1024 ))
  if (( kb < 1024 )); then printf "%dKB/s" "$kb"; return; fi
  local mb=$(( (kb + 512)/1024 ))
  if (( mb < 1024 )); then printf "%dMB/s" "$mb"; return; fi
  local gb=$(( (mb + 512)/1024 ))
  printf "%dGB/s" "$gb"
}

# 256-color Amiga-style rainbow text
rainbow_text() {
  local text="$1"
  local -a pal=(196 202 208 214 220 226 190 154 118 82 46 47 48 49 51 45 39 33 27 21 57 93 129 165 201 200)
  local n=${#pal[@]}
  local len=${#text}
  local out=""
  local i c color
  for ((i=0; i<len; i++)); do
    c="${text:i:1}"
    color=${pal[$((i % n))]}
    out+="\e[38;5;${color}m${c}"
  done
  out+="\e[0m"
  printf "%b" "$out"
}

# 256-color Amiga-style rainbow text
rainbow_text() {
  local text="$1"
  local -a pal=(196 202 208 214 220 226 190 154 118 82 46 47 48 49 51 45 39 33 27 21 57 93 129 165 201 200)
  local n=${#pal[@]}
  local len=${#text}
  local out=""
  local i c color
  for ((i=0; i<len; i++)); do
    c="${text:i:1}"
    color=${pal[$((i % n))]}
    out+="\e[38;5;${color}m${c}"
  done
  out+="\e[0m"
  printf "%b" "$out"
}

# 256-color Amiga-style rainbow text
rainbow_text() {
  local text="$1"
  local -a pal=(196 202 208 214 220 226 190 154 118 82 46 47 48 49 51 45 39 33 27 21 57 93 129 165 201 200)
  local n=${#pal[@]}
  local len=${#text}
  local out=""
  local i c color
  for ((i=0;i<len;i++)); do
    c="${text:i:1}"
    color=${pal[$((i % n))]}
    out+="\e[38;5;${color}m${c}"
  done
  out+="\e[0m"
  printf "%b" "$out"
}


# ---------- data sources ----------
get_uptime() {
  awk -F. '{print $1}' /proc/uptime 2>/dev/null | awk '{
    s=$1
    d=int(s/86400); s%=86400
    h=int(s/3600); s%=3600
    m=int(s/60)
    if (d>0) printf "%dd %dh %dm", d,h,m; else printf "%dh %dm", h,m
  }'
}

get_load() { awk '{printf "%s %s %s", $1,$2,$3}' /proc/loadavg; }

get_cpu_pct() {
  # total cpu usage over ~150ms
  local a b
  read -r _ u n s i io ir so st g gn < /proc/stat
  a=$((u+n+s+i+io+ir+so+st))
  sleep 0.15
  read -r _ u2 n2 s2 i2 io2 ir2 so2 st2 g2 gn2 < /proc/stat
  b=$((u2+n2+s2+i2+io2+ir2+so2+st2))
  local idle=$((i2-i))
  local total=$((b-a))
  ((total<=0)) && total=1
  local used=$(( (total-idle)*100/total ))
  printf "%d" "$used"
}

get_mem() {
  # used/total MiB + percent
  local mt ma mb
  mt=$(awk '/MemTotal:/ {print $2}' /proc/meminfo)
  ma=$(awk '/MemAvailable:/ {print $2}' /proc/meminfo)
  ((mt<=0)) && mt=1
  mb=$((mt-ma))
  local used_mib=$((mb/1024))
  local tot_mib=$((mt/1024))
  local pct=$(( mb*100/mt ))
  printf "%s %s %s" "$used_mib" "$tot_mib" "$pct"
}

get_cpu_temp_c() {
  # prefer k10temp/hwmon, fall back to thermal_zone
  local t=""
  for f in /sys/class/hwmon/hwmon*/temp1_input; do
    [[ -r "$f" ]] || continue
    local val
    val=$(cat "$f" 2>/dev/null)
    [[ "$val" =~ ^[0-9]+$ ]] || continue
    # accept sane range
    if (( val>10000 && val<120000 )); then
      t=$(awk -v v="$val" 'BEGIN{printf "%.1f", v/1000}')
      break
    fi
  done
  if [[ -z "$t" ]]; then
    for f in /sys/class/thermal/thermal_zone*/temp; do
      [[ -r "$f" ]] || continue
      local val
      val=$(cat "$f" 2>/dev/null)
      [[ "$val" =~ ^[0-9]+$ ]] || continue
      if (( val>10000 && val<120000 )); then
        t=$(awk -v v="$val" 'BEGIN{printf "%.1f", v/1000}')
        break
      fi
    done
  fi
  [[ -n "$t" ]] && printf "%s" "$t" || printf "?"
}

# Network rates for interfaces: outputs "iface rxBps txBps" per line
get_net_rates() {
  local ifaces=($*)
  local i
  declare -A rx1 tx1 rx2 tx2

  for i in "${ifaces[@]}"; do
    rx1[$i]=$(cat "/sys/class/net/$i/statistics/rx_bytes" 2>/dev/null || echo 0)
    tx1[$i]=$(cat "/sys/class/net/$i/statistics/tx_bytes" 2>/dev/null || echo 0)
  done

  sleep 0.25

  for i in "${ifaces[@]}"; do
    rx2[$i]=$(cat "/sys/class/net/$i/statistics/rx_bytes" 2>/dev/null || echo 0)
    tx2[$i]=$(cat "/sys/class/net/$i/statistics/tx_bytes" 2>/dev/null || echo 0)
    local drx=$(( rx2[$i]-rx1[$i] ))
    local dtx=$(( tx2[$i]-tx1[$i] ))
    ((drx<0)) && drx=0
    ((dtx<0)) && dtx=0
    printf "%s %s %s\n" "$i" "$drx" "$dtx"
  done
}

# Disk aggregate read+write rate per device from /proc/diskstats
get_disk_rates() {
  local devs=($*)
  local i
  declare -A r1 w1 r2 w2

  for i in "${devs[@]}"; do
    read -r _ _ _ _ _ _ _ _ _ _ _ _ _ < <(grep -w " $i" /proc/diskstats 2>/dev/null | head -n1)
    # fields: ... sectors_read ... sectors_written ...
    local line
    line=$(grep -w " $i" /proc/diskstats 2>/dev/null | head -n1)
    if [[ -z "$line" ]]; then
      r1[$i]=0; w1[$i]=0
    else
      # sector sizes assumed 512
      r1[$i]=$(echo "$line" | awk '{print $6}')
      w1[$i]=$(echo "$line" | awk '{print $10}')
    fi
  done

  sleep 0.25

  for i in "${devs[@]}"; do
    local line
    line=$(grep -w " $i" /proc/diskstats 2>/dev/null | head -n1)
    if [[ -z "$line" ]]; then
      r2[$i]=0; w2[$i]=0
    else
      r2[$i]=$(echo "$line" | awk '{print $6}')
      w2[$i]=$(echo "$line" | awk '{print $10}')
    fi
    local dr=$(( r2[$i]-r1[$i] ))
    local dw=$(( w2[$i]-w1[$i] ))
    ((dr<0)) && dr=0
    ((dw<0)) && dw=0
    # sectors -> bytes
    local rb=$(( dr*512 ))
    local wb=$(( dw*512 ))
    printf "%s %s %s\n" "$i" "$rb" "$wb"
  done
}

# top processes: prints lines "pid comm cpu mem"
get_top_procs() {
  local sortkey="$1" n="$2"
  # args to ps: pid comm pcpu pmem
  # exclude our own helpers (ps/awk/sleep/unraid_poster)
  ps -eo pid=,comm=,pcpu=,pmem= --sort="-$sortkey" 2>/dev/null | \
    awk 'NF==4 && $2!="ps" && $2!="awk" && $2!="sleep" && $2!~"unraid_poster" {print $1" "$2" "$3" "$4}' | head -n "$n"
}

# ---------- UI layout ----------
REFRESH=0.25
REFRESH_MIN=0.10
REFRESH_MAX=2.00

logo_lines() {
  cat <<'LOGO'
${ORANGE}  __  __ _   _ ____      _    ___ ____
 |  \/  | | | |  _ \    / \  |_ _|  _ \
 | |\/| | | | | |_) |  / _ \  | || | | |
 | |  | | |_| |  _ <  / ___ \ | || |_| |
 |_|  |_|\___/|_| \_\/_/   \_\___|____/${RESET}
LOGO
}

# draw static header once
render_static() {
  clear_screen
  local W
  W=$(cols)
  local title="UNRAID • HARMONY • PACE — calm power, predictable work"
  put_at 1 1 "${C_ORANGE}$(fit "$title" "$W")${C_RESET}"

  # Big logo (ASCII) - keep your previous style (UNRAID block) using embedded art instead of figlet
  # (5 lines)
  put_at 3 1 "${C_ORANGE}██╗   ██╗███╗   ██╗██████╗  █████╗ ██╗██████╗ ${C_RESET}"
  put_at 4 1 "${C_ORANGE}██║   ██║████╗  ██║██╔══██╗██╔══██╗██║██╔══██╗${C_RESET}"
  put_at 5 1 "${C_ORANGE}██║   ██║██╔██╗ ██║██████╔╝███████║██║██║  ██║${C_RESET}"
  put_at 6 1 "${C_ORANGE}██║   ██║██║╚██╗██║██╔══██╗██╔══██║██║██║  ██║${C_RESET}"
  put_at 7 1 "${C_ORANGE}╚██████╔╝██║ ╚████║██║  ██║██║  ██║██║██████╔╝${C_RESET}"
  put_at 8 1 "${C_ORANGE} ╚═════╝ ╚═╝  ╚═══╝╚═╝  ╚═╝╚═╝  ╚═╝╚═╝╚═════╝ ${C_RESET}"

  # section labels (fixed rows)
  put_at 9  1 "${C_CYAN}SYSTEM${C_RESET}"
  put_at 11 1 "${C_TEAL}COMPUTE${C_RESET}"
  put_at 13 1 "${C_MAG}MEMORY${C_RESET}"
  put_at 15 1 "${C_ORANGE}STORAGE${C_RESET} ${C_GRAY}(read/write rates)${C_RESET}"
  put_at 19 1 "${C_CYAN}NETWORK${C_RESET} ${C_GRAY}(rates)${C_RESET}"
  put_at 23 1 "${C_ORANGE}TOP CPU${C_RESET} ${C_GRAY}(per-process; 100% = full)${C_RESET}"
  put_at 30 1 "${C_MAG}TOP RAM${C_RESET} ${C_GRAY}(per-process; 100% = full)${C_RESET}"

  put_at 38 1 "${C_DIM}Press q to quit, +/- to change refresh${C_RESET}"

  # footer (rainbow)
  local footer="Built by Bart & ChatGPT"
  local r frow fcol
  r=$(rows)
  frow=$(( r - 1 ))
  fcol=$(( (W - ${#footer})/2 + 1 ))
  put_at "$frow" "$fcol" "$(rainbow_text "$footer")"

}

# update a single line: wipe + print
upd_line() {
  local r="$1" c="$2" w="$3" text="$4"
  put_at "$r" "$c" "$(printf '%*s' "$w" '')"
  put_at "$r" "$c" "$text"
}

render_dynamic() {
  local W
  W=$(cols)
  local barW=24
  local leftW=$((W-2))

  # SYSTEM line content
  local up load cpu
  up=$(get_uptime)
  load=$(get_load)
  cpu=$(get_cpu_pct)

  local refresh_pct
  refresh_pct=$(awk -v v="$REFRESH" -v mn="$REFRESH_MIN" -v mx="$REFRESH_MAX" 'BEGIN{ if(mx<=mn) print 0; else print int((v-mn)*100/(mx-mn)+0.5) }')

  upd_line 9 10 "$leftW" "Uptime: ${up}   Load: ${load}   CPU: ${cpu}%  [$(bar_pct "$cpu" "$barW")]"
  upd_line 10 10 "$leftW" "Refresh: ${REFRESH}s [$(bar_pct "$refresh_pct" 18)]"

  # COMPUTE (temp)
  local t
  t=$(get_cpu_temp_c)
  upd_line 11 10 "$leftW" "CPU Temp: ${t}°C"

  # MEMORY
  local mu mt mp
  read -r mu mt mp < <(get_mem)
  upd_line 13 10 "$leftW" "Used: ${mu}/${mt} MiB (${mp}%) [$(bar_pct "$mp" "$barW")]"

  # STORAGE (rows 16-18) dynamic start next line after label
  # list physical disks sda/sdb/sdc... excluding loop, zram
  local DISKS
  DISKS=$(lsblk -dn -o NAME,TYPE 2>/dev/null | awk '$2=="disk" {print $1}' | head -n 3)
  local disk_arr=($DISKS)
  local drates
  drates=$(get_disk_rates "${disk_arr[@]}")

  # compute totals and a scale (max among disks or 50MB/s min)
  local totalB=0
  local maxB=0
  while read -r d rb wb; do
    local sum=$((rb+wb))
    totalB=$((totalB+sum))
    ((sum>maxB)) && maxB=$sum
  done <<< "$drates"
  ((maxB<52428800)) && maxB=52428800

  upd_line 16 3 "$leftW" "total: $(human_rate "$totalB") [$(bar_rate "$totalB" "$maxB" 18)]"

  local r=17
  while read -r d rb wb; do
    local sum=$((rb+wb))
    upd_line "$r" 5 "$leftW" "${C_GRAY}$d${C_RESET}  r$(human_rate "$rb") w$(human_rate "$wb")  [$(bar_rate "$sum" "$maxB" 18)]"
    ((r++))
  done <<< "$drates"
  # clear any leftover disk rows up to 18
  while ((r<=18)); do
    upd_line "$r" 1 "$leftW" ""
    ((r++))
  done

  # NETWORK (rows 20-22) - br0 and br1 if exist
  local ifs=()
  [[ -d /sys/class/net/br0 ]] && ifs+=(br0)
  [[ -d /sys/class/net/br1 ]] && ifs+=(br1)
  [[ ${#ifs[@]} -eq 0 ]] && ifs+=(eth0)

  local n
  n=$(get_net_rates "${ifs[@]}")

  # scale max as max rx/tx among ifs or 10MB/s
  local nmax=0
  while read -r i rx tx; do
    ((rx>nmax)) && nmax=$rx
    ((tx>nmax)) && nmax=$tx
  done <<< "$n"
  ((nmax<10485760)) && nmax=10485760

  local nr=20
  while read -r i rx tx; do
    upd_line "$nr" 3 "$leftW" "${C_GRAY}$i${C_RESET}  RX $(human_rate "$rx")  TX $(human_rate "$tx")  [$(bar_rate "$((rx>tx?rx:tx))" "$nmax" 18)]"
    ((nr++))
  done <<< "$n"
  while ((nr<=22)); do
    upd_line "$nr" 1 "$leftW" ""
    ((nr++))
  done

  # TOP CPU (5 rows)
  local topc
  topc=$(get_top_procs pcpu 5)
  local tr=24
  while read -r pid comm pcpu pmem; do
    [[ -z "$pid" ]] && break
    # bar uses 0-100
    local p=${pcpu%.*}
    ((p>100)) && p=100
    upd_line "$tr" 3 "$leftW" "${C_GRAY}$(printf '%6s' "$pid")${C_RESET} ${C_ORANGE}$(fit "$comm" 16)${C_RESET} $(printf '%5s' "${pcpu}%") [$(bar_pct "$p" 18)]"
    ((tr++))
  done <<< "$topc"
  while ((tr<=28)); do
    upd_line "$tr" 1 "$leftW" ""
    ((tr++))
  done

  # TOP RAM (5 rows)
  local topr
  topr=$(get_top_procs pmem 5)
  local rr=31
  while read -r pid comm pcpu pmem; do
    [[ -z "$pid" ]] && break
    local p=${pmem%.*}
    ((p>100)) && p=100
    upd_line "$rr" 3 "$leftW" "${C_GRAY}$(printf '%6s' "$pid")${C_RESET} ${C_MAG}$(fit "$comm" 16)${C_RESET} $(printf '%5s' "${pmem}%") [$(bar_pct "$p" 18)]"
    ((rr++))
  done <<< "$topr"
  while ((rr<=35)); do
    upd_line "$rr" 1 "$leftW" ""
    ((rr++))
  done
}

# ---------- key handling ----------
set_raw() { stty -echo -icanon time 0 min 0 2>/dev/null; }
set_cooked() { stty sane 2>/dev/null; }

cleanup() {
  set_cooked
  show_cursor
  printf "%b" "$C_RESET"
}
trap cleanup EXIT

main() {
  hide_cursor
  set_raw
  render_static

  while :; do
    render_dynamic

    # wait REFRESH, while watching keys
    local t0
    t0=$(date +%s%N 2>/dev/null || echo 0)
    while :; do
      # read one byte if available
      local k
      k=$(dd bs=1 count=1 2>/dev/null)
      if [[ -n "$k" ]]; then
        case "$k" in
          q|Q) return 0;;
          +)
            REFRESH=$(awk -v r="$REFRESH" 'BEGIN{printf "%.2f", (r*0.8)}')
            ;; 
          -)
            REFRESH=$(awk -v r="$REFRESH" 'BEGIN{printf "%.2f", (r*1.25)}')
            ;;
        esac
        # clamp
        REFRESH=$(awk -v r="$REFRESH" -v mn="$REFRESH_MIN" -v mx="$REFRESH_MAX" 'BEGIN{ if(r<mn) r=mn; if(r>mx) r=mx; printf "%.2f", r }')
        # update refresh line immediately
        render_dynamic
      fi

      # time check
      local tnow
      tnow=$(date +%s%N 2>/dev/null || echo 0)
      if [[ "$t0" != 0 && "$tnow" != 0 ]]; then
        local dt
        dt=$(( (tnow-t0)/1000000 ))
        local target
        target=$(awk -v r="$REFRESH" 'BEGIN{printf "%d", r*1000}')
        ((dt>=target)) && break
      else
        # fallback sleep
        sleep "$REFRESH"
        break
      fi
      sleep 0.05
    done
  done
}

main
