#!/bin/sh
# On-demand Fibocom L860-GL (Intel XMM7560) live signal metrics collector
# Runs strictly on HTTP request; NEVER writes to syslog or flash.

LOCK_DIR="/tmp/l860-at.lock"
STATE_FILE="/tmp/l860_wan_state"
METRICS_SCR="/etc_ro/ppp/3g/L860_metrics.scr"
AT_SCR="/etc_ro/ppp/3g/L860_at.scr"
COMGT="/bin/comgt"

parse_at_to_json() {
	local port="$1"
	local ifname="$2"
	awk -v port="$port" -v ifname="$ifname" '
	function jesc(s) {
		gsub(/\\/, "\\\\", s)
		gsub(/"/, "\\\"", s)
		gsub(/[\r\n\t]/, " ", s)
		gsub(/^ +| +$/, "", s)
		return s
	}
	function earfcn_band(e,   n) {
		if (e == "" || e !~ /^[0-9]+$/) return ""
		n = e + 0
		if (n >= 0 && n <= 599) return "B1"
		if (n >= 600 && n <= 1199) return "B2"
		if (n >= 1200 && n <= 1949) return "B3"
		if (n >= 1950 && n <= 2399) return "B4"
		if (n >= 2400 && n <= 2649) return "B5"
		if (n >= 2750 && n <= 3449) return "B7"
		if (n >= 3450 && n <= 3799) return "B8"
		if (n >= 5010 && n <= 5179) return "B12"
		if (n >= 5180 && n <= 5279) return "B13"
		if (n >= 5730 && n <= 5849) return "B17"
		if (n >= 5850 && n <= 5999) return "B18"
		if (n >= 6000 && n <= 6149) return "B19"
		if (n >= 6150 && n <= 6449) return "B20"
		if (n >= 8040 && n <= 8689) return "B25"
		if (n >= 8690 && n <= 9039) return "B26"
		if (n >= 9210 && n <= 9659) return "B28"
		if (n >= 9920 && n <= 10359) return "B32"
		if (n >= 37750 && n <= 38249) return "B38"
		if (n >= 38250 && n <= 38649) return "B39"
		if (n >= 38650 && n <= 39649) return "B40"
		if (n >= 39650 && n <= 41589) return "B41"
		if (n >= 41590 && n <= 43589) return "B42"
		if (n >= 43590 && n <= 45589) return "B43"
		if (n >= 66436 && n <= 67335) return "B66"
		return ""
	}
	function bw_mhz(code,   c) {
		c = code + 0
		if (c == 0) return "1.4"
		if (c == 1) return "3"
		if (c == 2) return "5"
		if (c == 3) return "10"
		if (c == 4) return "15"
		if (c == 5) return "20"
		return ""
	}
	function bw_rb(code,   c) {
		c = code + 0
		if (c == 0) return 6
		if (c == 1) return 15
		if (c == 2) return 25
		if (c == 3) return 50
		if (c == 4) return 75
		if (c == 5) return 100
		return 0
	}
	function hex2dec(h,   i, ch, v, idx) {
		gsub(/[" ]/, "", h)
		gsub(/^0[xX]/, "", h)
		h = toupper(h)
		if (h == "" || h !~ /^[0-9A-F]+$/) return ""
		v = 0
		for (i = 1; i <= length(h); i++) {
			ch = substr(h, i, 1)
			idx = index("0123456789ABCDEF", ch) - 1
			v = v * 16 + idx
		}
		return sprintf("%.0f", v)
	}
	BEGIN {
		manuf = ""; model = ""; fw = ""; oper = ""; rat = -1
		reg = ""; tac = ""; cid = ""; mcc = ""; mnc = ""
		pci = ""; earfcn = ""; rsrp = ""; rsrq = ""; sinr = ""; rssi = ""
		ip = ""; ca_num = 0; n_rsrp = 0; n_rsrq = 0; n_bw = 0
	}
	{
		gsub(/\r/, "", $0)
		line = $0
		if (line ~ /^\+CGMI:/) {
			sub(/^\+CGMI:[ ]*/, "", line); gsub(/"/, "", line); manuf = line
		} else if (line ~ /^Fibocom|^Intel/) {
			if (manuf == "") manuf = line
		} else if (line ~ /^\+CGMM:/) {
			sub(/^\+CGMM:[ ]*/, "", line); gsub(/"/, "", line); model = line
		} else if (line ~ /^L860|^L850/) {
			if (model == "") model = line
		} else if (line ~ /^\+GTPKGVER:/) {
			sub(/^\+GTPKGVER:[ ]*/, "", line); gsub(/"/, "", line); fw = line
		} else if (line ~ /^\+COPS:/) {
			sub(/^\+COPS:[ ]*/, "", line)
			n = split(line, a, ",")
			if (n >= 3) { gsub(/"/, "", a[3]); oper = a[3] }
			if (n >= 4 && a[4] ~ /^[0-9]+$/) rat = a[4] + 0
		} else if (line ~ /^\+CEREG:/) {
			sub(/^\+CEREG:[ ]*/, "", line)
			gsub(/"/, "", line)
			n = split(line, a, ",")
			if (n >= 2) reg = a[2]
			if (n >= 4) { tac = a[3]; cid = a[4] }
			if (n >= 5 && a[5] ~ /^[0-9]+$/ && rat < 0) rat = a[5] + 0
		} else if (line ~ /^\+XMCI: 4/) {
			sub(/^\+XMCI:[ ]*/, "", line)
			gsub(/"/, "", line)
			n = split(line, a, ",")
			if (n >= 13) {
				if (a[2] != "") mcc = a[2]
				if (a[3] != "") mnc = a[3]
				if (a[4] != "" && tac == "") tac = a[4]
				if (a[5] != "" && cid == "") cid = a[5]
				if (a[6] != "") pci = (a[6] ~ /^0[xX]/) ? hex2dec(a[6]) : sprintf("%d", a[6] + 0)
				if (a[7] != "") earfcn = (a[7] ~ /^0[xX]/) ? hex2dec(a[7]) : sprintf("%d", a[7] + 0)
				if (a[10] != "" && a[10] ~ /^-?[0-9]+$/) {
					v = a[10] + 0
					if (v >= 0 && v <= 97) rsrp = sprintf("%.0f", v - 141)
				}
				if (a[11] != "" && a[11] ~ /^-?[0-9]+$/) {
					v = a[11] + 0
					if (v >= 0 && v <= 34) rsrq = sprintf("%.1f", v / 2.0 - 20.0)
				}
				if (a[12] != "" && a[12] ~ /^-?[0-9]+$/) {
					v = a[12] + 0
					sinr = sprintf("%.1f", v / 4.0 + 5.0)
				}
			}
		} else if (line ~ /^\+XLEC:/) {
			sub(/^\+XLEC:[ ]*/, "", line)
			n = split(line, a, ",")
			if (n >= 2 && a[2] ~ /^[0-9]+$/) {
				ca_num = a[2] + 0
				n_bw = 0
				for (i = 3; i <= n; i++) {
					if (a[i] ~ /^[0-5]$/) {
						n_bw++
						bw_codes[n_bw] = a[i] + 0
					}
				}
			}
		} else if (line ~ /^\+RSRP:/) {
			sub(/^\+RSRP:[ ]*/, "", line)
			n = split(line, a, ",")
			idx = 0
			for (i = 1; i + 2 <= n; i += 3) {
				idx++
				c_pci[idx] = a[i] + 0
				c_earfcn[idx] = a[i+1] + 0
				c_rsrp[idx] = sprintf("%.0f", a[i+2] + 0)
			}
			n_rsrp = idx
		} else if (line ~ /^\+RSRQ:/) {
			sub(/^\+RSRQ:[ ]*/, "", line)
			n = split(line, a, ",")
			idx = 0
			for (i = 1; i + 2 <= n; i += 3) {
				idx++
				c_rsrq[idx] = sprintf("%.1f", a[i+2] + 0)
			}
			n_rsrq = idx
		} else if (line ~ /^\+CESQ:/) {
			sub(/^\+CESQ:[ ]*/, "", line)
			n = split(line, a, ",")
			if (n >= 6) {
				if (rsrq == "" && a[5] ~ /^[0-9]+$/ && a[5] + 0 < 99) rsrq = sprintf("%.1f", (a[5] + 0) / 2.0 - 20.0)
				if (rsrp == "" && a[6] ~ /^[0-9]+$/ && a[6] + 0 < 99) rsrp = sprintf("%.0f", (a[6] + 0) - 141)
			}
		} else if (line ~ /^\+CGPADDR:/) {
			n = split(line, a, /[, "]+/)
			for (i = 2; i <= n; i++) {
				if (a[i] ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && a[i] != "0.0.0.0") {
					ip = a[i]; break
				}
			}
		}
	}
	END {
		# Prefer primary carrier from +RSRP/+RSRQ if available
		if (n_rsrp >= 1) {
			if (pci == "") pci = c_pci[1]
			if (earfcn == "") earfcn = c_earfcn[1]
			if (c_rsrp[1] != "") rsrp = c_rsrp[1]
		}
		if (n_rsrq >= 1 && c_rsrq[1] != "") rsrq = c_rsrq[1]

		pcc_bw = (n_bw >= 1) ? bw_mhz(bw_codes[1]) : ""
		pcc_rb = (n_bw >= 1) ? bw_rb(bw_codes[1]) : 0
		pcc_band = earfcn_band(earfcn)

		# Derive RSSI from RSRP + PCC bandwidth when available
		if (rsrp != "" && pcc_rb > 0) {
			rssi = sprintf("%.0f", (rsrp + 0) + 10.0 * log(12.0 * pcc_rb) / log(10.0))
		}

		# Decode hex Cell ID -> eNB ID & Sector ID for LTE
		cid_dec = hex2dec(cid)
		tac_dec = hex2dec(tac)
		enb_id = ""; sector_id = ""
		if (cid_dec != "") {
			enb_id = sprintf("%.0f", int((cid_dec + 0) / 256))
			sector_id = sprintf("%.0f", (cid_dec + 0) % 256)
		}

		# Determine carrier count (CA)
		total_cc = ca_num
		if (total_cc < 1 && n_rsrp >= 1) total_cc = 1
		if (total_cc > n_rsrp && n_rsrp > 0 && n_bw < total_cc) total_cc = n_rsrp
		if (total_cc < 1 && earfcn != "") total_cc = 1

		# Network type label
		net_type = "Unknown"
		if (rat == 7 || earfcn != "") {
			if (total_cc >= 2) net_type = "LTE-A (" total_cc "CA)"
			else net_type = "LTE"
		} else if (rat == 2 || rat == 4 || rat == 5 || rat == 6) {
			net_type = "3G (UMTS/HSPA)"
		} else if (rat == 0 || rat == 3) {
			net_type = "2G (GSM/EDGE)"
		}

		# Build CA summary and carriers array
		ca_label = ""
		total_bw = 0
		carriers_json = "["
		for (i = 1; i <= total_cc; i++) {
			role = (i == 1) ? "PCC" : ("SCC" (i - 1))
			e_i = (i <= n_rsrp) ? c_earfcn[i] : ((i == 1) ? earfcn : "")
			p_i = (i <= n_rsrp) ? c_pci[i] : ((i == 1) ? pci : "")
			b_i = earfcn_band(e_i)
			bw_i = (i <= n_bw) ? bw_mhz(bw_codes[i]) : ""
			rp_i = (i <= n_rsrp) ? c_rsrp[i] : ((i == 1) ? rsrp : "")
			rq_i = (i <= n_rsrq) ? c_rsrq[i] : ((i == 1) ? rsrq : "")
			sn_i = (i == 1) ? sinr : ""
			if (b_i != "") ca_label = (ca_label == "") ? b_i : (ca_label "+" b_i)
			if (bw_i != "") total_bw += (bw_i + 0)
			if (i > 1) carriers_json = carriers_json ","
			carriers_json = carriers_json sprintf("{\"role\":\"%s\",\"band\":\"%s\",\"bw_mhz\":\"%s\",\"earfcn\":\"%s\",\"pci\":\"%s\",\"rsrp\":\"%s\",\"rsrq\":\"%s\",\"sinr\":\"%s\"}", role, jesc(b_i), jesc(bw_i), jesc(e_i), jesc(p_i), jesc(rp_i), jesc(rq_i), jesc(sn_i))
		}
		carriers_json = carriers_json "]"

		total_bw_str = (total_bw > 0) ? sprintf("%.1f", total_bw) : ""
		sub(/\.0$/, "", total_bw_str)

		status = "connected"
		ok = "true"
		if (rsrp == "" && earfcn == "" && oper == "" && model == "") {
			status = "no_signal"
		}

		printf "{\"ok\":%s,\"status\":\"%s\",\"port\":\"%s\",\"ifname\":\"%s\",\"ip\":\"%s\",\"model\":\"%s\",\"firmware\":\"%s\",\"operator\":\"%s\",\"mcc\":\"%s\",\"mnc\":\"%s\",\"network_type\":\"%s\",\"band\":\"%s\",\"bandwidth_mhz\":\"%s\",\"total_bw_mhz\":\"%s\",\"earfcn\":\"%s\",\"pci\":\"%s\",\"tac\":\"%s\",\"cell_id\":\"%s\",\"enb_id\":\"%s\",\"sector_id\":\"%s\",\"rsrp\":\"%s\",\"rsrq\":\"%s\",\"sinr\":\"%s\",\"rssi\":\"%s\",\"ca_count\":%d,\"ca_label\":\"%s\",\"carriers\":%s}\n", 			ok, status, jesc(port), jesc(ifname), jesc(ip), 			jesc((manuf != "" ? manuf " " : "") model), jesc(fw), 			jesc(oper), jesc(mcc), jesc(mnc), jesc(net_type), 			jesc(pcc_band), jesc(pcc_bw), jesc(total_bw_str), 			jesc(earfcn), jesc(pci), jesc(tac_dec != "" ? tac_dec : tac), 			jesc(cid_dec != "" ? cid_dec : cid), jesc(enb_id), jesc(sector_id), 			jesc(rsrp), jesc(rsrq), jesc(sinr), jesc(rssi), 			total_cc, jesc(ca_label), carriers_json
	}'
}

if [ "$1" = "--parse-stdin" ]; then
	parse_at_to_json "${2:-/dev/ttyACM2}" "${3:-weth0}"
	exit 0
fi

[ -x "$COMGT" ] || { echo '{"ok":false,"status":"no_comgt","error":"comgt not installed"}'; exit 0; }

# Non-blocking lock with stale-lock cleanup (never blocks dialer or hangs httpd)
TRIES=0
LOCKED=0
while [ "$TRIES" -lt 4 ]; do
	if mkdir "$LOCK_DIR" 2>/dev/null; then
		LOCKED=1
		break
	fi
	if [ -d "$LOCK_DIR" ]; then
		NOW=$(date +%s 2>/dev/null || echo 0)
		MTIME=$(stat -c %Y "$LOCK_DIR" 2>/dev/null || echo "$NOW")
		if [ $((NOW - MTIME)) -gt 8 ]; then
			rmdir "$LOCK_DIR" 2>/dev/null || rm -rf "$LOCK_DIR" 2>/dev/null
			continue
		fi
	fi
	TRIES=$((TRIES + 1))
	usleep 150000 2>/dev/null || sleep 1
done

if [ "$LOCKED" -ne 1 ]; then
	echo '{"ok":false,"status":"busy","error":"Modem AT port is busy"}'
	exit 0
fi
trap 'rmdir "$LOCK_DIR" 2>/dev/null || rm -rf "$LOCK_DIR" 2>/dev/null' EXIT INT TERM

DIAL_PORT=""
IFNAME=""
if [ -f "$STATE_FILE" ]; then
	DIAL_PORT=$(awk -F= '/^PORT=/{print $2; exit}' "$STATE_FILE")
	IFNAME=$(awk -F= '/^IFNAME=/{print $2; exit}' "$STATE_FILE")
fi
[ -z "$IFNAME" ] && IFNAME=$(nvram get wan0_ifname_t 2>/dev/null)

# Prefer a free ttyACM port different from the active dialer port if available
PORT=""
for p in /dev/ttyACM2 /dev/ttyACM0 /dev/ttyACM1 /dev/ttyACM3 /dev/ttyACM4; do
	[ -c "$p" ] || continue
	[ "$p" = "$DIAL_PORT" ] && continue
	if ATCMD="AT" timeout -t 1 "$COMGT" -d "$p" -s "$AT_SCR" 2>/dev/null | grep -q "OK"; then
		PORT="$p"
		break
	fi
done

if [ -z "$PORT" ] && [ -n "$DIAL_PORT" ] && [ -c "$DIAL_PORT" ]; then
	PORT="$DIAL_PORT"
fi

if [ -z "$PORT" ]; then
	for p in /dev/ttyACM0 /dev/ttyACM1 /dev/ttyACM2 /dev/ttyACM3; do
		if [ -c "$p" ]; then
			PORT="$p"
			break
		fi
	done
fi

if [ -z "$PORT" ]; then
	echo '{"ok":false,"status":"no_modem","error":"No L860-GL AT port (/dev/ttyACM*) detected"}'
	exit 0
fi

RAW=$(timeout -t 4 "$COMGT" -d "$PORT" -s "$METRICS_SCR" 2>/dev/null)
if [ -z "$RAW" ]; then
	echo "{\"ok\":false,\"status\":\"no_response\",\"port\":\"$PORT\",\"ifname\":\"$IFNAME\",\"error\":\"No AT response from $PORT\"}"
	exit 0
fi

printf '%s\n' "$RAW" | parse_at_to_json "$PORT" "$IFNAME"
