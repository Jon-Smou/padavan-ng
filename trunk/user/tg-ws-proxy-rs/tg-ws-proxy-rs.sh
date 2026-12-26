#!/bin/sh
# Padavan TPROXY adapter for tg-ws-proxy-rs. The service is opt-in:
# nvram tg_rust_enable=1 enables it; an unset key leaves Telegram untouched.

PATH=/sbin:/bin:/usr/sbin:/usr/bin
export PATH

BIN=/usr/sbin/tg-ws-proxy-rs
PID=/var/run/tg-ws-proxy-rs.pid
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
    if command -v logger >/dev/null 2>&1; then
        logger -t tg-ws-proxy-rs "$*"
    else
        echo "tg-ws-proxy-rs: $*"
    fi
}

enabled() {
    [ "$(nvram get tg_rust_enable 2>/dev/null)" = "1" ]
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

start_proxy() {
    [ -x "$BIN" ] || { log "binary is missing"; return 1; }
    if pid_alive; then
        return 0
    fi
    rm -f "$PID"
    "$BIN" --transparent --port "$PORT" \
        --transparent-interface "$LAN_IF" --transparent-mark "$MARK" \
        --transparent-external-firewall --default-domains \
        --pinned-upstream cfproxy --pinned-media-upstream cfproxy \
        --outbound-mark "$OUT_MARK" --no-outbound-proxy \
        --max-connections 64 --quiet \
        </dev/null >/dev/null 2>&1 &
    p=$!
    echo "$p" > "$PID"
    sleep 3
    if ! pid_alive; then
        rm -f "$PID"
        log "Rust proxy failed to start; Telegram TCP remains fail-closed"
        return 1
    fi
    return 0
}

stop_proxy() {
    if pid_alive; then
        p="$(cat "$PID" 2>/dev/null)"
        kill -TERM "$p" 2>/dev/null || true
        n=0
        while pid_alive && [ "$n" -lt 5 ]; do
            sleep 1
            n=$((n + 1))
        done
        if pid_alive; then
            kill -KILL "$p" 2>/dev/null || true
        fi
    fi
    # Recover from a stale or missing PID file without leaving a wildcard
    # transparent listener running after its firewall guard is removed.
    if killall -TERM tg-ws-proxy-rs 2>/dev/null; then
        sleep 1
        killall -KILL tg-ws-proxy-rs 2>/dev/null || true
    fi
    rm -f "$PID"
}

create_sets() {
    command -v ipset >/dev/null 2>&1 || return 1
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
    iptables -C TG_WSPROXY_RS_DROP_STATIC -p tcp --dport 53 -j RETURN 2>/dev/null || iptables -A TG_WSPROXY_RS_DROP_STATIC -p tcp --dport 53 -j RETURN || return 1
    iptables -C TG_WSPROXY_RS_DROP_STATIC -p tcp --dport 853 -j RETURN 2>/dev/null || iptables -A TG_WSPROXY_RS_DROP_STATIC -p tcp --dport 853 -j RETURN || return 1
    for net in $V4_NETS $V4_EXACT; do
        iptables -C TG_WSPROXY_RS_DROP_STATIC -p tcp -d "$net" -j DROP 2>/dev/null || iptables -A TG_WSPROXY_RS_DROP_STATIC -p tcp -d "$net" -j DROP || return 1
    done
    iptables -C FORWARD -i "$LAN_IF" -j TG_WSPROXY_RS_DROP_STATIC 2>/dev/null || iptables -I FORWARD 1 -i "$LAN_IF" -j TG_WSPROXY_RS_DROP_STATIC
}

install_static_drop6() {
    ip6tables -N TG_WSPROXY_RS_DROP_STATIC 2>/dev/null || true
    ip6tables -C TG_WSPROXY_RS_DROP_STATIC -p tcp --dport 53 -j RETURN 2>/dev/null || ip6tables -A TG_WSPROXY_RS_DROP_STATIC -p tcp --dport 53 -j RETURN || return 1
    ip6tables -C TG_WSPROXY_RS_DROP_STATIC -p tcp --dport 853 -j RETURN 2>/dev/null || ip6tables -A TG_WSPROXY_RS_DROP_STATIC -p tcp --dport 853 -j RETURN || return 1
    for net in $V6_NETS $V6_EXACT; do
        ip6tables -C TG_WSPROXY_RS_DROP_STATIC -p tcp -d "$net" -j DROP 2>/dev/null || ip6tables -A TG_WSPROXY_RS_DROP_STATIC -p tcp -d "$net" -j DROP || return 1
    done
    ip6tables -C FORWARD -i "$LAN_IF" -j TG_WSPROXY_RS_DROP_STATIC 2>/dev/null || ip6tables -I FORWARD 1 -i "$LAN_IF" -j TG_WSPROXY_RS_DROP_STATIC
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
    iptables -C TG_WSPROXY_RS_DROP -p tcp --dport 53 -j RETURN 2>/dev/null || iptables -A TG_WSPROXY_RS_DROP -p tcp --dport 53 -j RETURN || return 1
    iptables -C TG_WSPROXY_RS_DROP -p tcp --dport 853 -j RETURN 2>/dev/null || iptables -A TG_WSPROXY_RS_DROP -p tcp --dport 853 -j RETURN || return 1
    iptables -C TG_WSPROXY_RS_DROP -p tcp -m set --match-set "$SET4" dst -j DROP 2>/dev/null || iptables -A TG_WSPROXY_RS_DROP -p tcp -m set --match-set "$SET4" dst -j DROP || return 1
    iptables -C FORWARD -i "$LAN_IF" -j TG_WSPROXY_RS_DROP 2>/dev/null || iptables -I FORWARD 1 -i "$LAN_IF" -j TG_WSPROXY_RS_DROP
}

install_drop6() {
    ip6tables -N TG_WSPROXY_RS_DROP 2>/dev/null || true
    ip6tables -C TG_WSPROXY_RS_DROP -p tcp --dport 53 -j RETURN 2>/dev/null || ip6tables -A TG_WSPROXY_RS_DROP -p tcp --dport 53 -j RETURN || return 1
    ip6tables -C TG_WSPROXY_RS_DROP -p tcp --dport 853 -j RETURN 2>/dev/null || ip6tables -A TG_WSPROXY_RS_DROP -p tcp --dport 853 -j RETURN || return 1
    ip6tables -C TG_WSPROXY_RS_DROP -p tcp -m set --match-set "$SET6" dst -j DROP 2>/dev/null || ip6tables -A TG_WSPROXY_RS_DROP -p tcp -m set --match-set "$SET6" dst -j DROP || return 1
    ip6tables -C FORWARD -i "$LAN_IF" -j TG_WSPROXY_RS_DROP 2>/dev/null || ip6tables -I FORWARD 1 -i "$LAN_IF" -j TG_WSPROXY_RS_DROP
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

remove_routes() {
    if [ -f "$ROUTE4_STATE" ]; then
        ip rule del priority "$PRIO" fwmark "$MARK/$MARK" table "$TABLE" 2>/dev/null || true
        ip route del local 0.0.0.0/0 dev lo table "$TABLE" 2>/dev/null || true
        rm -f "$ROUTE4_STATE"
    fi
    if [ -f "$ROUTE6_STATE" ]; then
        ip -6 rule del priority "$PRIO" fwmark "$MARK/$MARK" table "$TABLE" 2>/dev/null || true
        ip -6 route del local ::/0 dev lo table "$TABLE" 2>/dev/null || true
        rm -f "$ROUTE6_STATE"
    fi
}

remove_sets() {
    ipset destroy "$SET4" 2>/dev/null || true
    ipset destroy "$SET6" 2>/dev/null || true
}

stop_all() {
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
}

apply_all() {
    if ! enabled; then
        stop_all
        return 0
    fi

    # Put static fail-closed drops in FORWARD before touching IPSet or TPROXY.
    # This prevents a direct-WAN gap during first enable and firewall rebuilds.
    if ! install_static_drop4; then
        log "FATAL: cannot install IPv4 Telegram fail-closed rules"
        stop_proxy
        return 0
    fi
    if ! install_static_drop6; then
        log "FATAL: cannot install IPv6 Telegram fail-closed rules"
        stop_proxy
        return 0
    fi

    if ! install_listener_guard4 || ! install_listener_guard6; then
        log "listener firewall guard unavailable; refusing to start a listening proxy"
        stop_proxy
        return 0
    fi

    if ! create_sets; then
        log "IPSet setup failed; static Telegram TCP drops remain active"
        stop_proxy
        return 0
    fi

    # Install the compact IPSet guards before removing the temporary static
    # chains. If either IPSet rule fails, its static fail-closed chain remains.
    if install_drop4; then
        remove_static_drop4
    else
        log "IPv4 IPSet drop rule unavailable; static drop remains active"
    fi
    if install_drop6; then
        remove_static_drop6
    else
        log "IPv6 IPSet drop rule unavailable; static drop remains active"
    fi

    # Do not activate TPROXY if the hardware-offload module resisted unload.
    # The static/IPSet FORWARD drops above remain active in this failure case.
    if grep -q '^hw_nat ' /proc/modules 2>/dev/null; then
        log "HW-NAT module remains loaded; refusing to start Rust TPROXY; Telegram TCP stays blocked"
        remove_tproxy4
        remove_tproxy6
        remove_routes
        stop_proxy
        return 0
    fi

    if ! start_proxy; then
        remove_tproxy4
        remove_tproxy6
        remove_routes
        return 0
    fi

    if setup_route4 && install_tproxy4; then
        log "IPv4 Telegram TCP interception active"
    else
        remove_tproxy4
        log "IPv4 TPROXY unavailable; Telegram TCP is blocked fail-closed"
    fi

    if setup_route6 && install_tproxy6; then
        log "IPv6 Telegram TCP interception active"
    else
        remove_tproxy6
        log "IPv6 TPROXY unavailable; IPv6 Telegram TCP is blocked fail-closed"
    fi
    return 0
}

enable_service() {
    nvram set tg_rust_enable=1
    nvram commit
    /sbin/restart_firewall
}

disable_service() {
    nvram set tg_rust_enable=0
    nvram commit
    /sbin/restart_firewall
}

check_upstream() {
    [ -x "$BIN" ] || { echo "Rust binary is missing"; return 1; }
    "$BIN" --transparent --port "$PORT" \
        --transparent-interface "$LAN_IF" --transparent-mark "$MARK" \
        --transparent-external-firewall --default-domains \
        --pinned-upstream cfproxy --pinned-media-upstream cfproxy \
        --outbound-mark "$OUT_MARK" --no-outbound-proxy --check
}

status() {
    echo "tg_rust_enable=$(nvram get tg_rust_enable 2>/dev/null)"
    if pid_alive; then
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
    enable) enable_service ;;
    disable) disable_service ;;
    check) check_upstream ;;
    status) status ;;
    *)
        echo "Usage: $0 {apply|stop|enable|disable|check|status}"
        exit 2
        ;;
esac
