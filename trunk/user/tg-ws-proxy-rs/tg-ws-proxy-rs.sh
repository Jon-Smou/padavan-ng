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
# The daemon writes stdout/stderr to DAEMON_LOG (tmpfs); a follower copies new
# lines into syslog. BusyBox on this target has no mkfifo, so a regular file is
# used instead of a pipe: the daemon never blocks or dies if the follower stops.
DAEMON_LOG=/tmp/tg-ws-proxy-rs.log
LOG_FOLLOW_PID=/var/run/tg-ws-proxy-rs.logfollow.pid
DAEMON_LOG_MAX=262144
START_WAIT="${START_WAIT:-3}"
WATCHDOG_POLL="${WATCHDOG_POLL:-5}"
WATCHDOG_STABLE_TICKS="${WATCHDOG_STABLE_TICKS:-12}"
WATCHDOG_BACKOFFS="${WATCHDOG_BACKOFFS:-3 5 10}"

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
            # Initialize the persistent setting on first boot; safe default is OFF.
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
            # TLS remains enabled unless the user explicitly opts into plaintext WS.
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
            # Direct access is the default when the proxy is unavailable.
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

log_follower_alive() {
    [ -s "$LOG_FOLLOW_PID" ] || return 1
    f="$(cat "$LOG_FOLLOW_PID" 2>/dev/null || true)"
    case "$f" in ''|*[!0-9]*) return 1 ;; esac
    kill -0 "$f" 2>/dev/null || return 1
    [ -r "/proc/$f/cmdline" ] || return 1
    tr '\000' ' ' < "/proc/$f/cmdline" 2>/dev/null | grep -q 'tg-ws-proxy-rs.sh logfollow'
}

stop_log_follower() {
    if log_follower_alive; then
        f="$(cat "$LOG_FOLLOW_PID" 2>/dev/null)"
        kill -TERM "$f" 2>/dev/null || true
        n=0
        while kill -0 "$f" 2>/dev/null && [ "$n" -lt 2 ]; do
            sleep 1
            n=$((n + 1))
        done
        if kill -0 "$f" 2>/dev/null; then
            kill -KILL "$f" 2>/dev/null || true
        fi
    fi
    rm -f "$LOG_FOLLOW_PID"
}

# Runs detached. Polls the daemon log instead of a pipe, so the daemon's own
# PID stays the background job PID and a stopped follower cannot block it.
# Only complete lines are forwarded; an unfinished line waits for its newline.
log_follow_loop() {
    trap 'exit 0' TERM INT
    seen=0
    [ -f "$DAEMON_LOG" ] || : > "$DAEMON_LOG"
    while :; do
        if [ -f "$DAEMON_LOG" ]; then
            total="$(wc -l < "$DAEMON_LOG" 2>/dev/null || echo 0)"
            case "$total" in ''|*[!0-9]*) total=0 ;; esac
            if [ "$total" -lt "$seen" ]; then
                # File was truncated; start over from the beginning.
                seen=0
            fi
            if [ "$total" -gt "$seen" ]; then
                tail -n +"$((seen + 1))" "$DAEMON_LOG" 2>/dev/null | head -n "$((total - seen))" | while IFS= read -r line; do
                    logger -t tg-ws-proxy-rs "$line"
                done
                seen="$total"
            fi
            size="$(wc -c < "$DAEMON_LOG" 2>/dev/null || echo 0)"
            case "$size" in ''|*[!0-9]*) size=0 ;; esac
            if [ "$size" -gt "$DAEMON_LOG_MAX" ]; then
                : > "$DAEMON_LOG"
                seen=0
            fi
        fi
        sleep 2
    done
}

start_log_follower() {
    if [ -x /usr/bin/logger ] || [ -x /sbin/logger ]; then
        :
    else
        return 0
    fi
    command -v tail >/dev/null 2>&1 || return 0
    log_follower_alive && return 0
    rm -f "$LOG_FOLLOW_PID"
    "$0" logfollow </dev/null >/dev/null 2>&1 &
    echo "$!" > "$LOG_FOLLOW_PID"
    return 0
}

start_proxy() {
    [ -x "$BIN" ] || { log "binary is missing"; return 1; }
    if pid_alive; then
        start_log_follower
        return 0
    fi
    rm -f "$PID"
    : > "$DAEMON_LOG"
    CF_TLS_ARGS=""
    if cf_disable_tls_enabled; then
        CF_TLS_ARGS="--cf-disable-tls"
    fi
    # Intentional word splitting: CF_TLS_ARGS is either empty or one fixed CLI flag.
    # Pin only cfproxy: direct Telegram DC TCP/WS is blocked on this network.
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
        </dev/null >>"$DAEMON_LOG" 2>&1 &
    # No pipe here: $! is the daemon itself, so PID tracking stays exact.
    p=$!
    echo "$p" > "$PID"
    start_log_follower
    sleep "$START_WAIT"
    if ! pid_alive; then
        rm -f "$PID"
        stop_log_follower
        log "Rust proxy failed to start"
        if [ -s "$DAEMON_LOG" ]; then
            log "Rust proxy output: $(tail -n 5 "$DAEMON_LOG" 2>/dev/null | tr '\n' ' ')"
        fi
        return 1
    fi
    if cf_disable_tls_enabled; then
        echo 1 > "$CF_TLS_STATE"
    else
        echo 0 > "$CF_TLS_STATE"
    fi
    return 0
}

stop_proxy() {
    if pid_alive; then
        p="$(cat "$PID" 2>/dev/null)"
        kill -TERM "$p" 2>/dev/null || true
        n=0
        while pid_alive && [ "$n" -lt 2 ]; do
            sleep 1
            n=$((n + 1))
        done
        if pid_alive; then
            log "Rust proxy (PID $p) ignored SIGTERM; sending SIGKILL"
            kill -KILL "$p" 2>/dev/null || true
            n=0
            while pid_alive && [ "$n" -lt 2 ]; do
                sleep 1
                n=$((n + 1))
            done
        fi
    fi
    # Recover from a stale or missing PID file without leaving a wildcard
    # transparent listener running after its firewall guard is removed.
    if killall -TERM tg-ws-proxy-rs 2>/dev/null; then
        sleep 1
        killall -KILL tg-ws-proxy-rs 2>/dev/null || true
    fi
    rm -f "$PID"
    stop_log_follower
}

create_sets() {
    [ -x /sbin/ipset ] || return 1
    ipset create "$SET4" hash:net family inet -exist || return 1
    ipset create "$SET6" hash:net family inet6 -exist || return 1
    for net in $V4_NETS $V4_EXACT; do
        ipset add "$SET4" "$net" -exist || return 1
    done
    for net in $V6_NETS $V6_EXACT; do
        ipset add "$SET6" "$net" -exist || return 1
    done
    return 0
}

install_static_drop4() {
    iptables -N TG_WSPROXY_RS_DROP_STATIC 2>/dev/null || true
    for net in $V4_NETS $V4_EXACT; do
        iptables -C TG_WSPROXY_RS_DROP_STATIC -p tcp -d "$net" -j DROP 2>/dev/null || iptables -A TG_WSPROXY_RS_DROP_STATIC -p tcp -d "$net" -j DROP || return 1
    done
    iptables -C FORWARD -i "$LAN_IF" -j TG_WSPROXY_RS_DROP_STATIC 2>/dev/null || iptables -I FORWARD 1 -i "$LAN_IF" -j TG_WSPROXY_RS_DROP_STATIC || return 1
}

install_static_drop6() {
    ip6tables -N TG_WSPROXY_RS_DROP_STATIC 2>/dev/null || true
    for net in $V6_NETS $V6_EXACT; do
        ip6tables -C TG_WSPROXY_RS_DROP_STATIC -p tcp -d "$net" -j DROP 2>/dev/null || ip6tables -A TG_WSPROXY_RS_DROP_STATIC -p tcp -d "$net" -j DROP || return 1
    done
    ip6tables -C FORWARD -i "$LAN_IF" -j TG_WSPROXY_RS_DROP_STATIC 2>/dev/null || ip6tables -I FORWARD 1 -i "$LAN_IF" -j TG_WSPROXY_RS_DROP_STATIC || return 1
}

remove_static_drop4() {
    while iptables -C FORWARD -i "$LAN_IF" -j TG_WSPROXY_RS_DROP_STATIC 2>/dev/null; do
        iptables -D FORWARD -i "$LAN_IF" -j TG_WSPROXY_RS_DROP_STATIC || break
    done
    iptables -F TG_WSPROXY_RS_DROP_STATIC 2>/dev/null || true
    iptables -X TG_WSPROXY_RS_DROP_STATIC 2>/dev/null || true
}

remove_static_drop6() {
    while ip6tables -C FORWARD -i "$LAN_IF" -j TG_WSPROXY_RS_DROP_STATIC 2>/dev/null; do
        ip6tables -D FORWARD -i "$LAN_IF" -j TG_WSPROXY_RS_DROP_STATIC || break
    done
    ip6tables -F TG_WSPROXY_RS_DROP_STATIC 2>/dev/null || true
    ip6tables -X TG_WSPROXY_RS_DROP_STATIC 2>/dev/null || true
}

install_drop4() {
    iptables -N TG_WSPROXY_RS_DROP 2>/dev/null || true
    iptables -C TG_WSPROXY_RS_DROP -p tcp -m set --match-set "$SET4" dst -j DROP 2>/dev/null || iptables -A TG_WSPROXY_RS_DROP -p tcp -m set --match-set "$SET4" dst -j DROP || return 1
    iptables -C FORWARD -i "$LAN_IF" -j TG_WSPROXY_RS_DROP 2>/dev/null || iptables -I FORWARD 1 -i "$LAN_IF" -j TG_WSPROXY_RS_DROP || return 1
}

install_drop6() {
    ip6tables -N TG_WSPROXY_RS_DROP 2>/dev/null || true
    ip6tables -C TG_WSPROXY_RS_DROP -p tcp -m set --match-set "$SET6" dst -j DROP 2>/dev/null || ip6tables -A TG_WSPROXY_RS_DROP -p tcp -m set --match-set "$SET6" dst -j DROP || return 1
    ip6tables -C FORWARD -i "$LAN_IF" -j TG_WSPROXY_RS_DROP 2>/dev/null || ip6tables -I FORWARD 1 -i "$LAN_IF" -j TG_WSPROXY_RS_DROP || return 1
}

setup_route4() {
    rule="$(ip rule show 2>/dev/null | grep "^$PRIO:" || true)"
    routes="$(ip route show table "$TABLE" 2>/dev/null)"
    if [ -f "$ROUTE4_STATE" ]; then
        if [ -n "$rule" ]; then
            echo "$rule" | grep -q "fwmark 0x1000000/0x1000000.*lookup $TABLE" || return 1
        else
            ip rule add priority "$PRIO" fwmark "$MARK/$MARK" table "$TABLE" || return 1
        fi
        if [ -z "$routes" ]; then
            ip route add local 0.0.0.0/0 dev lo table "$TABLE" || return 1
        else
            echo "$routes" | grep -Eq '^local (default|0\.0\.0\.0/0) dev lo' || return 1
        fi
    else
        [ -z "$rule" ] && [ -z "$routes" ] || return 1
        ip rule add priority "$PRIO" fwmark "$MARK/$MARK" table "$TABLE" || return 1
        if ! ip route add local 0.0.0.0/0 dev lo table "$TABLE"; then
            ip rule del priority "$PRIO" fwmark "$MARK/$MARK" table "$TABLE" 2>/dev/null || true
            return 1
        fi
        : > "$ROUTE4_STATE"
    fi
    return 0
}

setup_route6() {
    rule="$(ip -6 rule show 2>/dev/null | grep "^$PRIO:" || true)"
    routes="$(ip -6 route show table "$TABLE" 2>/dev/null)"
    if [ -f "$ROUTE6_STATE" ]; then
        if [ -n "$rule" ]; then
            echo "$rule" | grep -q "fwmark 0x1000000/0x1000000.*lookup $TABLE" || return 1
        else
            ip -6 rule add priority "$PRIO" fwmark "$MARK/$MARK" table "$TABLE" || return 1
        fi
        if [ -z "$routes" ]; then
            ip -6 route add local ::/0 dev lo table "$TABLE" || return 1
        else
            echo "$routes" | grep -Eq '^local (default|::/0) dev lo' || return 1
        fi
    else
        [ -z "$rule" ] && [ -z "$routes" ] || return 1
        ip -6 rule add priority "$PRIO" fwmark "$MARK/$MARK" table "$TABLE" || return 1
        if ! ip -6 route add local ::/0 dev lo table "$TABLE"; then
            ip -6 rule del priority "$PRIO" fwmark "$MARK/$MARK" table "$TABLE" 2>/dev/null || true
            return 1
        fi
        : > "$ROUTE6_STATE"
    fi
    return 0
}

install_listener_guard4() {
    iptables -N TG_WSPROXY_RS_INPUT 2>/dev/null || true
    iptables -C TG_WSPROXY_RS_INPUT -i "$LAN_IF" -p tcp -m mark --mark "$MARK/$MARK" -j ACCEPT 2>/dev/null || iptables -A TG_WSPROXY_RS_INPUT -i "$LAN_IF" -p tcp -m mark --mark "$MARK/$MARK" -j ACCEPT || return 1
    iptables -C TG_WSPROXY_RS_INPUT -p tcp --dport "$PORT" -j DROP 2>/dev/null || iptables -A TG_WSPROXY_RS_INPUT -p tcp --dport "$PORT" -j DROP || return 1
    iptables -C TG_WSPROXY_RS_INPUT -j RETURN 2>/dev/null || iptables -A TG_WSPROXY_RS_INPUT -j RETURN || return 1
    iptables -C INPUT -j TG_WSPROXY_RS_INPUT 2>/dev/null || iptables -I INPUT 1 -j TG_WSPROXY_RS_INPUT
}

install_listener_guard6() {
    ip6tables -N TG_WSPROXY_RS_INPUT 2>/dev/null || true
    ip6tables -C TG_WSPROXY_RS_INPUT -i "$LAN_IF" -p tcp -m mark --mark "$MARK/$MARK" -j ACCEPT 2>/dev/null || ip6tables -A TG_WSPROXY_RS_INPUT -i "$LAN_IF" -p tcp -m mark --mark "$MARK/$MARK" -j ACCEPT || return 1
    ip6tables -C TG_WSPROXY_RS_INPUT -p tcp --dport "$PORT" -j DROP 2>/dev/null || ip6tables -A TG_WSPROXY_RS_INPUT -p tcp --dport "$PORT" -j DROP || return 1
    ip6tables -C TG_WSPROXY_RS_INPUT -j RETURN 2>/dev/null || ip6tables -A TG_WSPROXY_RS_INPUT -j RETURN || return 1
    ip6tables -C INPUT -j TG_WSPROXY_RS_INPUT 2>/dev/null || ip6tables -I INPUT 1 -j TG_WSPROXY_RS_INPUT
}

install_tproxy4() {
    iptables -t mangle -N TG_WSPROXY_RS 2>/dev/null || true
    iptables -t mangle -F TG_WSPROXY_RS || return 1
    iptables -t mangle -A TG_WSPROXY_RS -p tcp --dport 53 -j RETURN || return 1
    iptables -t mangle -A TG_WSPROXY_RS -p tcp --dport 853 -j RETURN || return 1
    iptables -t mangle -A TG_WSPROXY_RS -p tcp -m connmark --mark "$MARK/$MARK" -j TPROXY --on-ip 0.0.0.0 --on-port "$PORT" --tproxy-mark "$MARK/$MARK" || return 1
    iptables -t mangle -A TG_WSPROXY_RS -p tcp -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN || return 1
    iptables -t mangle -A TG_WSPROXY_RS -p tcp -m set --match-set "$SET4" dst -m conntrack --ctstate NEW --tcp-flags SYN,ACK SYN -j CONNMARK --set-xmark "$MARK/$MARK" || return 1
    iptables -t mangle -A TG_WSPROXY_RS -p tcp -m connmark --mark "$MARK/$MARK" -j TPROXY --on-ip 0.0.0.0 --on-port "$PORT" --tproxy-mark "$MARK/$MARK" || return 1
    while iptables -t mangle -C PREROUTING -i "$LAN_IF" -j TG_WSPROXY_RS 2>/dev/null; do
        iptables -t mangle -D PREROUTING -i "$LAN_IF" -j TG_WSPROXY_RS || break
    done
    iptables -t mangle -I PREROUTING 1 -i "$LAN_IF" -j TG_WSPROXY_RS || return 1
    return 0
}

install_tproxy6() {
    ip6tables -t mangle -N TG_WSPROXY_RS 2>/dev/null || true
    ip6tables -t mangle -F TG_WSPROXY_RS || return 1
    ip6tables -t mangle -A TG_WSPROXY_RS -p tcp --dport 53 -j RETURN || return 1
    ip6tables -t mangle -A TG_WSPROXY_RS -p tcp --dport 853 -j RETURN || return 1
    ip6tables -t mangle -A TG_WSPROXY_RS -p tcp -m connmark --mark "$MARK/$MARK" -j TPROXY --on-ip :: --on-port "$PORT" --tproxy-mark "$MARK/$MARK" || return 1
    ip6tables -t mangle -A TG_WSPROXY_RS -p tcp -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN || return 1
    ip6tables -t mangle -A TG_WSPROXY_RS -p tcp -m set --match-set "$SET6" dst -m conntrack --ctstate NEW --tcp-flags SYN,ACK SYN -j CONNMARK --set-xmark "$MARK/$MARK" || return 1
    ip6tables -t mangle -A TG_WSPROXY_RS -p tcp -m connmark --mark "$MARK/$MARK" -j TPROXY --on-ip :: --on-port "$PORT" --tproxy-mark "$MARK/$MARK" || return 1
    while ip6tables -t mangle -C PREROUTING -i "$LAN_IF" -j TG_WSPROXY_RS 2>/dev/null; do
        ip6tables -t mangle -D PREROUTING -i "$LAN_IF" -j TG_WSPROXY_RS || break
    done
    ip6tables -t mangle -I PREROUTING 1 -i "$LAN_IF" -j TG_WSPROXY_RS || return 1
    return 0
}

remove_tproxy4() {
    while iptables -t mangle -C PREROUTING -i "$LAN_IF" -j TG_WSPROXY_RS 2>/dev/null; do
        iptables -t mangle -D PREROUTING -i "$LAN_IF" -j TG_WSPROXY_RS || break
    done
    iptables -t mangle -F TG_WSPROXY_RS 2>/dev/null || true
    iptables -t mangle -X TG_WSPROXY_RS 2>/dev/null || true
}

remove_tproxy6() {
    while ip6tables -t mangle -C PREROUTING -i "$LAN_IF" -j TG_WSPROXY_RS 2>/dev/null; do
        ip6tables -t mangle -D PREROUTING -i "$LAN_IF" -j TG_WSPROXY_RS || break
    done
    ip6tables -t mangle -F TG_WSPROXY_RS 2>/dev/null || true
    ip6tables -t mangle -X TG_WSPROXY_RS 2>/dev/null || true
}

remove_drop4() {
    for chain in TG_WSPROXY_RS_DROP TG_WSPROXY_RS_DROP_STATIC; do
        while iptables -C FORWARD -i "$LAN_IF" -j "$chain" 2>/dev/null; do
            iptables -D FORWARD -i "$LAN_IF" -j "$chain" || break
        done
        iptables -F "$chain" 2>/dev/null || true
        iptables -X "$chain" 2>/dev/null || true
    done
}

remove_drop6() {
    for chain in TG_WSPROXY_RS_DROP TG_WSPROXY_RS_DROP_STATIC; do
        while ip6tables -C FORWARD -i "$LAN_IF" -j "$chain" 2>/dev/null; do
            ip6tables -D FORWARD -i "$LAN_IF" -j "$chain" || break
        done
        ip6tables -F "$chain" 2>/dev/null || true
        ip6tables -X "$chain" 2>/dev/null || true
    done
}

remove_listener_guard() {
    while iptables -C INPUT -j TG_WSPROXY_RS_INPUT 2>/dev/null; do
        iptables -D INPUT -j TG_WSPROXY_RS_INPUT || break
    done
    iptables -F TG_WSPROXY_RS_INPUT 2>/dev/null || true
    iptables -X TG_WSPROXY_RS_INPUT 2>/dev/null || true
    while ip6tables -C INPUT -j TG_WSPROXY_RS_INPUT 2>/dev/null; do
        ip6tables -D INPUT -j TG_WSPROXY_RS_INPUT || break
    done
    ip6tables -F TG_WSPROXY_RS_INPUT 2>/dev/null || true
    ip6tables -X TG_WSPROXY_RS_INPUT 2>/dev/null || true
}

remove_route4() {
    if [ -f "$ROUTE4_STATE" ]; then
        ip rule del priority "$PRIO" fwmark "$MARK/$MARK" table "$TABLE" 2>/dev/null || true
        ip route del local 0.0.0.0/0 dev lo table "$TABLE" 2>/dev/null || true
        rm -f "$ROUTE4_STATE"
    fi
}

remove_route6() {
    if [ -f "$ROUTE6_STATE" ]; then
        ip -6 rule del priority "$PRIO" fwmark "$MARK/$MARK" table "$TABLE" 2>/dev/null || true
        ip -6 route del local ::/0 dev lo table "$TABLE" 2>/dev/null || true
        rm -f "$ROUTE6_STATE"
    fi
}

remove_routes() {
    remove_route4
    remove_route6
}

hwnat_offload_disabled() {
    [ -d /sys/module/hw_nat ] || return 0
    for param in wifi_offload udp_offload; do
        file="/sys/module/hw_nat/parameters/$param"
        [ -r "$file" ] || { log "HW-NAT parameter $param is unreadable; refusing TPROXY"; return 1; }
        value="$(cat "$file" 2>/dev/null)" || return 1
        case "$value" in
            0|N|n|false|False|FALSE) ;;
            *) log "HW-NAT $param is active or unknown ($value); refusing TPROXY"; return 1 ;;
        esac
    done
    file=/sys/module/hw_nat/parameters/ipv6_offload
    if [ -e "$file" ]; then
        [ -r "$file" ] || { log "HW-NAT ipv6_offload is unreadable; refusing TPROXY"; return 1; }
        value="$(cat "$file" 2>/dev/null)" || return 1
        case "$value" in
            0|N|n|false|False|FALSE) ;;
            *) log "HW-NAT ipv6_offload is active or unknown ($value); refusing TPROXY"; return 1 ;;
        esac
    fi
    return 0
}

stop_watchdog() {
    if watchdog_alive; then
        w="$(cat "$WATCHDOG_PID" 2>/dev/null)"
        kill -TERM "$w" 2>/dev/null || true
        n=0
        while kill -0 "$w" 2>/dev/null && [ "$n" -lt 2 ]; do
            sleep 1
            n=$((n + 1))
        done
        if kill -0 "$w" 2>/dev/null; then
            kill -KILL "$w" 2>/dev/null || true
        fi
    fi
    rm -f "$WATCHDOG_PID"
}

start_watchdog() {
    if watchdog_alive; then return 0; fi
    rm -f "$WATCHDOG_PID"
    "$0" watchdog </dev/null >/dev/null 2>&1 &
    w=$!
    echo "$w" > "$WATCHDOG_PID"
    sleep 1
    if ! watchdog_alive; then
        rm -f "$WATCHDOG_PID"
        log "failed to start proxy watchdog"
        return 1
    fi
    return 0
}

watchdog_max_restarts() {
    c=0
    for _d in $WATCHDOG_BACKOFFS; do
        c=$((c + 1))
    done
    echo "$c"
}

watchdog_backoff_for() {
    target="$1"
    c=0
    for _d in $WATCHDOG_BACKOFFS; do
        c=$((c + 1))
        if [ "$c" -eq "$target" ]; then
            echo "$_d"
            return 0
        fi
    done
    return 1
}

watchdog_loop() {
    trap 'exit 0' TERM INT
    max_restarts="$(watchdog_max_restarts)"
    restarts=0
    while :; do
        ticks=0
        while pid_alive; do
            sleep "$WATCHDOG_POLL"
            ticks=$((ticks + 1))
            if [ "$restarts" -gt 0 ] && [ "$ticks" -ge "$WATCHDOG_STABLE_TICKS" ]; then
                restarts=0
            fi
        done
        if ! enabled; then
            rm -f "$WATCHDOG_PID"
            exit 0
        fi
        next=$((restarts + 1))
        delay="$(watchdog_backoff_for "$next" || true)"
        if [ -n "$delay" ]; then
            restarts="$next"
            log "Rust proxy process exited; restart attempt $restarts/$max_restarts in ${delay}s"
            sleep "$delay"
            if ! enabled; then
                rm -f "$WATCHDOG_PID"
                exit 0
            fi
            if start_proxy; then
                log "Rust proxy restarted (PID $(cat "$PID" 2>/dev/null))"
                continue
            fi
            log "Rust proxy restart attempt $restarts/$max_restarts failed"
            continue
        fi
        log "Rust proxy failed after $max_restarts restart attempts; removing transparent interception"
        stop_log_follower
        remove_tproxy4
        remove_tproxy6
        remove_route4
        remove_route6
        remove_listener_guard
        if fail_closed_enabled; then
            log "fail-closed enabled; Telegram drop guards remain active"
        else
            remove_drop4
            remove_drop6
            remove_sets
            log "fail-open: Telegram traffic restored to direct WAN"
        fi
        rm -f "$WATCHDOG_PID"
        exit 0
    done
}

remove_sets() {
    ipset destroy "$SET4" 2>/dev/null || true
    ipset destroy "$SET6" 2>/dev/null || true
}

stop_all() {
    # Prevent watchdog cleanup racing with an intentional service shutdown.
    stop_watchdog
    # Stop interception first, but keep both the fail-closed drops and listener
    # guard until the daemon has exited. Only then restore direct routing.
    remove_tproxy4
    remove_tproxy6
    stop_proxy
    remove_listener_guard
    remove_drop4
    remove_drop6
    remove_routes
    remove_sets
    rm -f "$CF_TLS_STATE"
}

# Tear down transparent interception after a failed apply. Fail-closed mode
# keeps its drop guards so Telegram stays blocked instead of leaking direct.
abort_interception() {
    stop_watchdog
    remove_tproxy4
    remove_tproxy6
    remove_routes
    remove_listener_guard
    stop_proxy
    if ! fail_closed_enabled; then
        remove_drop4
        remove_drop6
        remove_static_drop4
        remove_static_drop6
        remove_sets
    fi
}

apply_all() {
    apply_status=0
    log "apply: tg_rust_enable=$(nvram get tg_rust_enable 2>/dev/null) fail_closed=$(nvram get tg_rust_fail_closed 2>/dev/null) cf_disable_tls=$(nvram get tg_rust_cf_disable_tls 2>/dev/null)"
    if ! enabled; then
        log "apply: proxy disabled, stopping"
        stop_all
        return 0
    fi
    log "apply: enabling transparent Telegram proxy"

    # A TLS-mode change requires a daemon restart. Stop the watchdog first so
    # it cannot mistake the intentional restart for a crash and remove TPROXY.
    if pid_alive; then
        desired_tls=0
        if cf_disable_tls_enabled; then desired_tls=1; fi
        running_tls="$(cat "$CF_TLS_STATE" 2>/dev/null || echo unknown)"
        if [ "$running_tls" != "$desired_tls" ]; then
            stop_watchdog
            stop_proxy
            log "restarting Rust proxy for Cloudflare WebSocket TLS mode change (cf_disable_tls=$desired_tls)"
        fi
    fi

    # Load the kernel TPROXY target explicitly; this legacy kernel does not
    # reliably autoload xt_TPROXY from the iptables extension.
    if ! modprobe xt_TPROXY 2>/dev/null; then
        log "xt_TPROXY module could not be loaded; interception will remain inactive"
    fi

    if fail_closed_enabled; then
        # Install temporary static guards before IPSet/TPROXY setup so that
        # enabling explicit fail-closed mode never creates a direct-WAN gap.
        if ! install_static_drop4 || ! install_static_drop6; then
            log "FATAL: cannot install fail-closed Telegram guards"
            abort_interception
            return 1
        fi
    else
        # Direct access is the default. Remove any guards left by a previous
        # fail-closed setting before attempting to start the proxy.
        remove_drop4
        remove_drop6
        remove_static_drop4
        remove_static_drop6
    fi

    if ! install_listener_guard4 || ! install_listener_guard6; then
        log "listener firewall guard unavailable; refusing to start a listening proxy"
        abort_interception
        return 1
    fi

    if ! create_sets; then
        log "IPSet setup failed; Telegram remains on direct WAN access"
        abort_interception
        if fail_closed_enabled; then
            # Sets are unusable, but the static guards installed above still block Telegram.
            remove_sets
        fi
        return 1
    fi

    if fail_closed_enabled; then
        # Keep static drops until the corresponding IPSet guard is installed.
        if install_drop4; then
            remove_static_drop4
        else
            log "IPv4 IPSet drop rule unavailable; static fail-closed guard remains"
        fi
        if install_drop6; then
            remove_static_drop6
        else
            log "IPv6 IPSet drop rule unavailable; static fail-closed guard remains"
        fi
    fi

    # Padavan should disable HW-NAT before TPROXY. Verify the actual module
    # parameters instead of trusting module presence or a successful reload.
    if ! hwnat_offload_disabled; then
        abort_interception
        if ! fail_closed_enabled; then
            log "HW-NAT state unsafe; Telegram remains on direct WAN"
        else
            log "HW-NAT state unsafe; Telegram remains blocked by fail-closed option"
        fi
        return 1
    fi

    if ! start_proxy; then
        abort_interception
        if ! fail_closed_enabled; then
            log "Rust proxy unavailable; Telegram uses direct WAN access"
        else
            log "Rust proxy unavailable; Telegram TCP remains blocked by fail-closed option"
        fi
        return 1
    fi

    if setup_route4 && install_tproxy4; then
        log "IPv4 Telegram TCP interception active"
    else
        remove_tproxy4
        remove_route4
        apply_status=1
        if fail_closed_enabled; then
            log "IPv4 TPROXY unavailable; Telegram TCP remains blocked by fail-closed option"
        else
            remove_drop4
            remove_static_drop4
            log "IPv4 TPROXY unavailable; Telegram uses direct WAN access"
        fi
    fi

    if setup_route6 && install_tproxy6; then
        log "IPv6 Telegram TCP interception active"
    else
        remove_tproxy6
        remove_route6
        apply_status=1
        if fail_closed_enabled; then
            log "IPv6 TPROXY unavailable; IPv6 Telegram TCP remains blocked by fail-closed option"
        else
            remove_drop6
            remove_static_drop6
            log "IPv6 TPROXY unavailable; IPv6 Telegram uses direct WAN access"
        fi
    fi
    if ! start_watchdog; then
        abort_interception
        log "watchdog unavailable; transparent proxy stopped safely"
        return 1
    fi
    return "$apply_status"
}

enable_service() {
    nvram set tg_rust_enable=1
    nvram commit
    /sbin/restart_nat_modules
}

disable_service() {
    nvram set tg_rust_enable=0
    nvram commit
    /sbin/restart_nat_modules
}

check_upstream() {
    [ -x "$BIN" ] || { echo "Rust binary is missing"; return 1; }
    CF_TLS_ARGS=""
    if cf_disable_tls_enabled; then
        CF_TLS_ARGS="--cf-disable-tls"
    fi
    # Use the same pinned upstream selection as start_proxy so the diagnostic
    # checks the path the running service actually uses.
    "$BIN" --transparent --port "$PORT" \
        --transparent-interface "$LAN_IF" --transparent-mark "$MARK" \
        --transparent-external-firewall --default-domains \
        --pinned-upstream cfproxy --pinned-media-upstream cfproxy \
        --dc-ip 2:149.154.167.220 --dc-ip 4:149.154.167.220 \
        --outbound-mark "$OUT_MARK" --no-outbound-proxy $CF_TLS_ARGS --check
}

status() {
    echo "tg_rust_enable=$(nvram get tg_rust_enable 2>/dev/null)"
    echo "tg_rust_fail_closed=$(nvram get tg_rust_fail_closed 2>/dev/null)"
    echo "tg_rust_cf_disable_tls=$(nvram get tg_rust_cf_disable_tls 2>/dev/null)"
    if pid_alive; then
        echo "Cloudflare WebSocket TLS disabled: $(cat "$CF_TLS_STATE" 2>/dev/null || echo unknown)"
        echo "Rust proxy: running (PID $(cat "$PID"))"
    else
        echo "Rust proxy: stopped"
    fi
    echo "--- IPv4 policy rules ---"
    ip rule show 2>/dev/null | grep "$TABLE" || true
    echo "--- IPv6 policy rules ---"
    ip -6 rule show 2>/dev/null | grep "$TABLE" || true
    echo "--- free memory ---"
    free 2>/dev/null || true
}

case "${1:-apply}" in
    apply) apply_all ;;
    stop) stop_all ;;
    watchdog) watchdog_loop ;;
    logfollow) log_follow_loop ;;
    enable) enable_service ;;
    disable) disable_service ;;
    check) check_upstream ;;
    status) status ;;
    *)
        echo "Usage: $0 {apply|stop|enable|disable|check|status}"
        exit 2
        ;;
esac
