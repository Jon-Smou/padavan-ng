#!/bin/sh
# Padavan TPROXY adapter for tg-ws-proxy-rs. The service is opt-in:
# nvram tg_rust_enable=1 enables it; an unset key leaves Telegram untouched.

PATH=/sbin:/bin:/usr/sbin:/usr/bin
export PATH

BIN=/usr/sbin/tg-ws-proxy-rs
PID=/var/run/tg-ws-proxy-rs.pid
WATCHDOG_PID=/var/run/tg-ws-proxy-rs.watchdog.pid
CF_TLS_STATE=/var/run/tg-ws-proxy-rs.cf-disable-tls
PORT=15000
LAN_IF=br0
MARK=0x01000000
OUT_MARK=0x02000000
TABLE=10443
PRIO=10443
SET4=tg_ws_proxy_rs_v4
SET6=tg_ws_proxy_rs_v6
ROUTE4_STATE=/var/run/tg-ws-proxy-rs.route4
ROUTE6_STATE=/var/run/tg-ws-proxy-rs.route6

V4_NETS="91.108.56.0/22 91.108.4.0/22 91.108.8.0/22 91.108.16.0/22 91.108.12.0/22 149.154.160.0/20 91.105.192.0/23 91.108.20.0/22 185.76.151.0/24"
V6_NETS="2001:0b28:f23d::/48 2001:0b28:f23f::/48 2001:067c:04e8::/48 2001:0b28:f23c::/48 2a0a:f280::/32"
V4_EXACT="149.154.175.50 149.154.175.51 149.154.175.53 149.154.175.54 149.154.175.52 149.154.167.41 149.154.167.50 149.154.167.51 149.154.167.220 95.161.76.100 149.154.167.151 149.154.167.222 149.154.167.223 149.154.162.123 149.154.175.100 149.154.175.101 149.154.175.102 149.154.167.91 149.154.167.92 149.154.164.250 149.154.166.120 149.154.166.121 149.154.167.118 149.154.165.111 149.154.165.136 91.108.56.100 91.108.56.101 91.108.56.116 91.108.56.126 149.154.171.5 91.108.56.102 91.108.56.128 91.108.56.147 91.108.56.151 91.105.192.100"
V6_EXACT="2001:0b28:f23d:f001::a 2001:067c:04e8:f002::a 2001:0b28:f23d:f003::a 2001:067c:04e8:f004::a 2001:0b28:f23f:f005::a"

log() {
    if [ -x /usr/bin/logger ] || [ -x /sbin/logger ]; then
        logger -t tg-ws-proxy-rs "$*"
    else
        echo "tg-ws-proxy-rs: $*"
    fi
}

enabled() {
    value="$(nvram get tg_rust_enable 2>/dev/null)"
    case "$value" in
        1) return 0 ;;
        0) return 1 ;;
        *)
            nvram set tg_rust_enable=0
            nvram commit
            return 1
            ;;
    esac
}

cf_disable_tls_enabled() {
    value="$(nvram get tg_rust_cf_disable_tls 2>/dev/null)"
    case "$value" in
        1) return 0 ;;
        0) return 1 ;;
        *)
            nvram set tg_rust_cf_disable_tls=0
            nvram commit
            return 1
            ;;
    esac
}

fail_closed_enabled() {
    value="$(nvram get tg_rust_fail_closed 2>/dev/null)"
    case "$value" in
        1) return 0 ;;
        0) return 1 ;;
        *)
            nvram set tg_rust_fail_closed=0
            nvram commit
            return 1
            ;;
    esac
}

pid_alive() {
    [ -s "$PID" ] || return 1
    p="$(cat "$PID" 2>/dev/null || true)"
    case "$p" in
        ''|*[!0-9]*) return 1 ;;
    esac
    kill -0 "$p" 2>/dev/null || return 1
    [ -r "/proc/$p/cmdline" ] || return 1
    tr '\000' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q 'tg-ws-proxy-rs'
}

watchdog_alive() {
    [ -s "$WATCHDOG_PID" ] || return 1
    w="$(cat "$WATCHDOG_PID" 2>/dev/null || true)"
    case "$w" in ''|*[!0-9]*) return 1 ;; esac
    kill -0 "$w" 2>/dev/null || return 1
    [ -r "/proc/$w/cmdline" ] || return 1
    tr '\000' ' ' < "/proc/$w/cmdline" 2>/dev/null | grep -q 'tg-ws-proxy-rs.sh watchdog'
}

start_proxy() {
    [ -x "$BIN" ] || { log "binary is missing"; return 1; }
    if pid_alive; then
        return 0
    fi
    rm -f "$PID"
    CF_TLS_ARGS=""
    if cf_disable_tls_enabled; then
        CF_TLS_ARGS="--cf-disable-tls"
    fi
    if cf_disable_tls_enabled; then
        log "starting Rust proxy (cf_disable_tls=1, pinned cfproxy only)"
    else
        log "starting Rust proxy (cf_disable_tls=0, pinned cfproxy only)"
    fi
    "$BIN" --transparent --port "$PORT" \
        --transparent-interface "$LAN_IF" --transparent-mark "$MARK" \
        --transparent-external-firewall --default-domains \
        --pinned-upstream cfproxy --pinned-media-upstream cfproxy \
        --dc-ip 2:149.154.167.220 --dc-ip 4:149.154.167.220 \
        --outbound-mark "$OUT_MARK" --no-outbound-proxy \
        $CF_TLS_ARGS --max-connections 64 \
        </dev/null >/dev/null 2>&1 &
    p=$!
    echo "$p" > "$PID"
    sleep 3
    if ! pid_alive; then
        rm -f "$PID"
        log "Rust proxy failed to start"
        return 1
    fi
    if cf_disable_tls_enabled; then
        echo 1 > "$CF_TLS_STATE"
    else
        echo 0 > "$CF_TLS_STATE"
    fi
    return 0
}
