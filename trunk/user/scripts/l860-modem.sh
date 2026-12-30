#!/bin/sh
# Fibocom L860-GL (Intel XMM7560) NCM dialer for Padavan
# Uses OpenWrt xmm-modem AT sequence (no Huawei AT^NDISDUP)

ACTION="$1"
IFNAME="$2"
UNIT="${3:-0}"

LOCK_DIR="/tmp/l860-at.lock"
STATE_FILE="/tmp/l860_wan_state"
AT_SCR="/etc_ro/ppp/3g/L860_at.scr"
COMGT="/bin/comgt"
LOG_TAG="l860-modem"

acquire_lock() {
	local tries=0
	local now mtime age
	while ! mkdir "$LOCK_DIR" 2>/dev/null; do
		if [ -d "$LOCK_DIR" ]; then
			now=$(date +%s 2>/dev/null || echo 0)
			mtime=$(stat -c %Y "$LOCK_DIR" 2>/dev/null || echo "$now")
			age=$((now - mtime))
			if [ "$age" -gt 12 ]; then
				rmdir "$LOCK_DIR" 2>/dev/null || rm -rf "$LOCK_DIR" 2>/dev/null
				continue
			fi
		fi
		tries=$((tries + 1))
		[ "$tries" -ge 30 ] && return 1
		usleep 200000 2>/dev/null || sleep 1
	done
	return 0
}

release_lock() {
	rmdir "$LOCK_DIR" 2>/dev/null || rm -rf "$LOCK_DIR" 2>/dev/null
}

run_at() {
	local port="$1"
	local cmd="$2"
	local tmo="${3:-5}"
	ATCMD="$cmd" timeout -t "$tmo" "$COMGT" -d "$port" -s "$AT_SCR" 2>/dev/null | tr -d '\r'
}

probe_port() {
	local p="$1"
	[ -c "$p" ] || return 1
	run_at "$p" "AT" 2 | grep -q "OK"
}

find_at_port() {
	local node p
	node=$(nvram get modem_node 2>/dev/null)
	if [ -n "$node" ] && [ "$node" != "0" ]; then
		case "$node" in
			/dev/*) p="$node" ;;
			*) p="/dev/$node" ;;
		esac
		if probe_port "$p"; then
			echo "$p"
			return 0
		fi
	fi
	for p in /dev/ttyACM0 /dev/ttyACM2 /dev/ttyACM1 /dev/ttyACM3 /dev/ttyACM4; do
		if probe_port "$p"; then
			echo "$p"
			return 0
		fi
	done
	return 1
}

get_usbcdc_path() {
	local port="$1"
	local base idx
	base=$(basename "$port")
	case "$base" in
		ttyACM*)
			idx=$(echo "$base" | sed 's/^ttyACM//')
			case "$idx" in
				[0-9]*) echo "/USBCDC/$idx"; return 0 ;;
			esac
			;;
	esac
	echo "/USBCDC/0"
}

do_connect() {
	local port usbcdc apn user pass pin ucmd resp ip dns1 dns2
	local cgpaddr xdns cgcontrdp

	[ -x "$COMGT" ] || { logger -t "$LOG_TAG" "comgt not found"; return 1; }
	acquire_lock || { logger -t "$LOG_TAG" "AT lock timeout"; return 1; }
	trap 'release_lock' EXIT INT TERM

	port=$(find_at_port)
	if [ -z "$port" ]; then
		logger -t "$LOG_TAG" "No responding /dev/ttyACM* port found for L860-GL"
		return 1
	fi

	usbcdc=$(get_usbcdc_path "$port")
	apn=$(nvram get modem_apn 2>/dev/null)
	[ -z "$apn" ] && apn="internet"
	user=$(nvram get modem_user 2>/dev/null)
	pass=$(nvram get modem_pass 2>/dev/null)
	pin=$(nvram get modem_pin 2>/dev/null)
	ucmd=$(nvram get modem_cmd 2>/dev/null)

	logger -t "$LOG_TAG" "Connecting L860-GL on $port ($usbcdc -> /USBHS/NCM/0), if=$IFNAME, apn=$apn"

	run_at "$port" "ATE0" 3 >/dev/null

	if [ -n "$pin" ]; then
		resp=$(run_at "$port" "AT+CPIN?" 3)
		if echo "$resp" | grep -q "SIM PIN"; then
			run_at "$port" "AT+CPIN=\"$pin\"" 5 >/dev/null
			sleep 2
		fi
	fi

	if [ -n "$ucmd" ]; then
		run_at "$port" "$ucmd" 5 >/dev/null
	fi

	if [ -n "$user" ] && [ -n "$pass" ]; then
		run_at "$port" "AT+XGAUTH=1,1,\"$user\",\"$pass\"" 4 >/dev/null
	fi

	run_at "$port" "AT+CGACT=0,1" 4 >/dev/null
	run_at "$port" "AT+CGDCONT=1,\"IP\",\"$apn\"" 4 >/dev/null
	run_at "$port" "AT+XDNS=1,1" 4 >/dev/null

	resp=$(run_at "$port" "AT+CGACT=1,1" 10)
	if echo "$resp" | grep -q "ERROR"; then
		logger -t "$LOG_TAG" "AT+CGACT=1,1 failed, retrying after CFUN check"
		run_at "$port" "AT+CFUN=1" 5 >/dev/null
		sleep 2
		resp=$(run_at "$port" "AT+CGACT=1,1" 10)
	fi

	run_at "$port" "AT+XDATACHANNEL=1,1,\"$usbcdc\",\"/USBHS/NCM/0\",2,1" 5 >/dev/null
	resp=$(run_at "$port" "AT+CGDATA=\"M-RAW_IP\",1" 8)
	if echo "$resp" | grep -q "ERROR"; then
		logger -t "$LOG_TAG" "AT+CGDATA=M-RAW_IP failed on $port"
	fi

	# Query IPv4 address via AT+CGPADDR=1
	cgpaddr=$(run_at "$port" "AT+CGPADDR=1" 4)
	ip=$(echo "$cgpaddr" | awk -F'[, "]+' '
		/\+CGPADDR:/ {
			for (i = 2; i <= NF; i++) {
				if ($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && $i != "0.0.0.0") {
					print $i; exit
				}
			}
		}')

	# Query DNS via AT+XDNS?
	xdns=$(run_at "$port" "AT+XDNS?" 4)
	dns1=$(echo "$xdns" | awk -F'[, "]+' '
		/\+XDNS:/ {
			cnt = 0
			for (i = 2; i <= NF; i++) {
				if ($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && $i != "0.0.0.0") {
					cnt++
					if (cnt == 1) { print $i; exit }
				}
			}
		}')
	dns2=$(echo "$xdns" | awk -F'[, "]+' '
		/\+XDNS:/ {
			cnt = 0
			for (i = 2; i <= NF; i++) {
				if ($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && $i != "0.0.0.0") {
					cnt++
					if (cnt == 2) { print $i; exit }
				}
			}
		}')

	# Fallback to AT+CGCONTRDP=1 if IP or DNS missing
	if [ -z "$ip" ] || [ -z "$dns1" ]; then
		cgcontrdp=$(run_at "$port" "AT+CGCONTRDP=1" 4)
		if [ -z "$ip" ]; then
			ip=$(echo "$cgcontrdp" | awk -F'[, "]+' '
				/\+CGCONTRDP:/ {
					for (i = 2; i <= NF; i++) {
						if ($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && $i != "0.0.0.0") {
							print $i; exit
						}
					}
				}')
		fi
		if [ -z "$dns1" ]; then
			dns1=$(echo "$cgcontrdp" | awk -F'[, "]+' '
				/\+CGCONTRDP:/ {
					if ($6 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && $6 != "0.0.0.0") print $6
					exit
				}')
			dns2=$(echo "$cgcontrdp" | awk -F'[, "]+' '
				/\+CGCONTRDP:/ {
					if ($7 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && $7 != "0.0.0.0") print $7
					exit
				}')
		fi
	fi

	if [ -z "$ip" ]; then
		logger -t "$LOG_TAG" "Failed to obtain IPv4 address from L860-GL"
		rm -f "$STATE_FILE"
		return 1
	fi

	if [ -n "$IFNAME" ]; then
		ifconfig "$IFNAME" -arp 2>/dev/null
	fi

	cat > "$STATE_FILE" <<EOF
IP=$ip
DNS1=$dns1
DNS2=$dns2
PORT=$port
IFNAME=$IFNAME
EOF

	logger -t "$LOG_TAG" "L860-GL up: if=$IFNAME ip=$ip dns=$dns1 $dns2 port=$port"
	return 0
}

do_disconnect() {
	local port=""
	if [ -f "$STATE_FILE" ]; then
		port=$(awk -F= '/^PORT=/{print $2; exit}' "$STATE_FILE")
	fi
	if acquire_lock; then
		trap 'release_lock' EXIT INT TERM
		[ -z "$port" ] && port=$(find_at_port)
		if [ -n "$port" ] && [ -c "$port" ]; then
			run_at "$port" "AT+CGACT=0,1" 3 >/dev/null
			run_at "$port" "AT+XDATACHANNEL=0" 3 >/dev/null
		fi
	fi
	rm -f "$STATE_FILE"
	return 0
}

case "$ACTION" in
	connect)
		do_connect
		exit $?
		;;
	disconnect)
		do_disconnect
		exit $?
		;;
	*)
		echo "Usage: $0 {connect|disconnect} <ifname> [unit]" >&2
		exit 1
		;;
esac
