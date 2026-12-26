#!/bin/sh
# Padavan-owned TPROXY rules for tg-ws-proxy-rs.
# The FORWARD fail-closed chains remain while enabled: a packet that misses
# local TPROXY routing is dropped instead of escaping directly to the WAN.

set -eu
PATH=/sbin:/bin:/usr/sbin:/usr/bin
export PATH

BIN=/usr/sbin/tg-ws-proxy
PIDFILE=/var/run/tg-ws-proxy.pid
LOGFILE=/tmp/tg-ws-proxy.log
LAN_IF="$(nvram get lan_ifname 2>/dev/null || true)"
[ -n "$LAN_IF" ] || LAN_IF=br0

PORT=15000
MARK=0x20000000
TABLE=100
PREF=10010

log() {
    logger -t tg-tunnel "$*" 2>/dev/null || true
}

remove_jump() {
    while "$@" 2>/dev/null; do :; done
}

stop_proxy() {
    if [ -r "$PIDFILE" ]; then
        pid="$(cat "$PIDFILE" 2>/dev/null || true)"
        case "$pid" in
            ''|*[!0-9]*) ;;
            *) kill "$pid" 2>/dev/null || true ;;
        esac
    fi
    rm -f "$PIDFILE"
}

remove_rules() {
    remove_jump iptables -t mangle -D PREROUTING -i "$LAN_IF" -p tcp -m socket --transparent -j TG_DIVERT
    remove_jump iptables -t mangle -D PREROUTING -i "$LAN_IF" -p tcp -j TG_TPROXY
    remove_jump ip6tables -t mangle -D PREROUTING -i "$LAN_IF" -p tcp -m socket --transparent -j TG6_DIVERT
    remove_jump ip6tables -t mangle -D PREROUTING -i "$LAN_IF" -p tcp -j TG6_TPROXY

    remove_jump iptables -t filter -D FORWARD -i "$LAN_IF" -j TG_FAILCLOSED
    remove_jump ip6tables -t filter -D FORWARD -i "$LAN_IF" -j TG6_FAILCLOSED
    remove_jump iptables -t filter -D INPUT -p tcp --dport "$PORT" -j TG_LISTENER_DENY
    remove_jump ip6tables -t filter -D INPUT -p tcp --dport "$PORT" -j TG6_LISTENER_DENY

    iptables -t mangle -F TG_DIVERT 2>/dev/null || true
    iptables -t mangle -X TG_DIVERT 2>/dev/null || true
    iptables -t mangle -F TG_TPROXY 2>/dev/null || true
    iptables -t mangle -X TG_TPROXY 2>/dev/null || true
    ip6tables -t mangle -F TG6_DIVERT 2>/dev/null || true
    ip6tables -t mangle -X TG6_DIVERT 2>/dev/null || true
    ip6tables -t mangle -F TG6_TPROXY 2>/dev/null || true
    ip6tables -t mangle -X TG6_TPROXY 2>/dev/null || true

    iptables -t filter -F TG_FAILCLOSED 2>/dev/null || true
    iptables -t filter -X TG_FAILCLOSED 2>/dev/null || true
    ip6tables -t filter -F TG6_FAILCLOSED 2>/dev/null || true
    ip6tables -t filter -X TG6_FAILCLOSED 2>/dev/null || true
    iptables -t filter -F TG_LISTENER_DENY 2>/dev/null || true
    iptables -t filter -X TG_LISTENER_DENY 2>/dev/null || true
    ip6tables -t filter -F TG6_LISTENER_DENY 2>/dev/null || true
    ip6tables -t filter -X TG6_LISTENER_DENY 2>/dev/null || true

    ip rule del fwmark "$MARK/$MARK" table "$TABLE" 2>/dev/null || true
    ip -6 rule del fwmark "$MARK/$MARK" table "$TABLE" 2>/dev/null || true
    ip route del local 0.0.0.0/0 dev lo table "$TABLE" 2>/dev/null || true
    ip -6 route del local ::/0 dev lo table "$TABLE" 2>/dev/null || true

    ipset destroy tg_telegram4 2>/dev/null || true
    ipset destroy tg_telegram6 2>/dev/null || true
}

refresh_set() {
    name="$1"
    family="$2"
    shift 2
    tmp="\${name}_next"
    ipset destroy "$tmp" 2>/dev/null || true
    ipset create "$tmp" hash:net family "$family"
    for network in "$@"; do
        ipset add "$tmp" "$network"
    done
    ipset create "$name" hash:net family "$family" -exist
    ipset swap "$tmp" "$name"
    ipset destroy "$tmp"
}

install_failclosed() {
    # Install drops before TPROXY. Successfully intercepted packets route to
    # INPUT; packets that fail to acquire the local route reach FORWARD and drop.
    iptables -t filter -N TG_FAILCLOSED 2>/dev/null || true
    iptables -t filter -F TG_FAILCLOSED
    iptables -t filter -A TG_FAILCLOSED -p tcp --dport 53 -j RETURN
    iptables -t filter -A TG_FAILCLOSED -p tcp --dport 853 -j RETURN
    iptables -t filter -A TG_FAILCLOSED -p tcp -m set --match-set tg_telegram4 dst -j DROP
    iptables -t filter -A TG_FAILCLOSED -j RETURN
    iptables -t filter -C FORWARD -i "$LAN_IF" -j TG_FAILCLOSED 2>/dev/null ||
        iptables -t filter -I FORWARD 1 -i "$LAN_IF" -j TG_FAILCLOSED

    ip6tables -t filter -N TG6_FAILCLOSED 2>/dev/null || true
    ip6tables -t filter -F TG6_FAILCLOSED
    ip6tables -t filter -A TG6_FAILCLOSED -p tcp --dport 53 -j RETURN
    ip6tables -t filter -A TG6_FAILCLOSED -p tcp --dport 853 -j RETURN
    ip6tables -t filter -A TG6_FAILCLOSED -p tcp -m set --match-set tg_telegram6 dst -j DROP
    ip6tables -t filter -A TG6_FAILCLOSED -j RETURN
    ip6tables -t filter -C FORWARD -i "$LAN_IF" -j TG6_FAILCLOSED 2>/dev/null ||
        ip6tables -t filter -I FORWARD 1 -i "$LAN_IF" -j TG6_FAILCLOSED

    # Transparent sockets bind wildcard addresses; deny direct access to the
    # listener port on every interface. TPROXY packets retain the original DC port.
    iptables -t filter -N TG_LISTENER_DENY 2>/dev/null || true
    iptables -t filter -F TG_LISTENER_DENY
    iptables -t filter -A TG_LISTENER_DENY -j DROP
    iptables -t filter -C INPUT -p tcp --dport "$PORT" -j TG_LISTENER_DENY 2>/dev/null ||
        iptables -t filter -I INPUT 1 -p tcp --dport "$PORT" -j TG_LISTENER_DENY

    ip6tables -t filter -N TG6_LISTENER_DENY 2>/dev/null || true
    ip6tables -t filter -F TG6_LISTENER_DENY
    ip6tables -t filter -A TG6_LISTENER_DENY -j DROP
    ip6tables -t filter -C INPUT -p tcp --dport "$PORT" -j TG6_LISTENER_DENY 2>/dev/null ||
        ip6tables -t filter -I INPUT 1 -p tcp --dport "$PORT" -j TG6_LISTENER_DENY
}

start_proxy() {
    if [ -r "$PIDFILE" ]; then
        pid="$(cat "$PIDFILE" 2>/dev/null || true)"
        case "$pid" in
            ''|*[!0-9]*) ;;
            *) if kill -0 "$pid" 2>/dev/null; then return 0; fi ;;
        esac
    fi
    rm -f "$PIDFILE"
    [ -x "$BIN" ] || { log "binary missing: $BIN"; return 1; }

    RUST_LOG=warn "$BIN" \
        --transparent \
        --port "$PORT" \
        --transparent-interface "$LAN_IF" \
        --transparent-mark "$MARK" \
        --transparent-external-firewall \
        --default-domains \
        --pinned-upstream cfproxy \
        --pinned-media-upstream cfproxy \
        --max-connections 24 \
        >"$LOGFILE" 2>&1 &
    echo $! > "$PIDFILE"
    sleep 2
    pid="$(cat "$PIDFILE" 2>/dev/null || true)"
    case "$pid" in
        ''|*[!0-9]*) log "invalid proxy pid"; return 1 ;;
    esac
    if ! kill -0 "$pid" 2>/dev/null; then
        log "proxy exited during startup; see $LOGFILE"
        rm -f "$PIDFILE"
        return 1
    fi
    return 0
}

ENABLE="$(nvram get tg_tunnel_enable 2>/dev/null || echo 0)"
if [ "$ENABLE" != "1" ]; then
    remove_rules
    stop_proxy
    exit 0
fi

# Refresh sets atomically so a firewall rebuild never exposes an empty set.
if ! refresh_set tg_telegram4 inet \
    91.108.56.0/22 91.108.4.0/22 91.108.8.0/22 91.108.16.0/22 \
    91.108.12.0/22 149.154.160.0/20 91.105.192.0/23 91.108.20.0/22 \
    185.76.151.0/24; then
    log "cannot prepare IPv4 Telegram ipset; refusing to enable tunnel"
    exit 1
fi

if ! refresh_set tg_telegram6 inet6 \
    2001:b28:f23d::/48 2001:b28:f23f::/48 2001:67c:4e8::/48 \
    2001:b28:f23c::/48 2a0a:f280::/32; then
    log "cannot prepare IPv6 Telegram ipset; refusing to enable tunnel"
    exit 1
fi

# From here on, every failed interception path is blocked rather than forwarded.
install_failclosed || {
    log "cannot install fail-closed firewall guards"
    exit 1
}

# Install policy routes before any TPROXY rule can set the packet mark.
if ! ip rule add fwmark "$MARK/$MARK" table "$TABLE" priority "$PREF" 2>/dev/null &&
   ! ip rule show | grep -q "fwmark $MARK/$MARK.*lookup $TABLE"; then
    log "cannot install IPv4 policy rule; Telegram TCP remains blocked"
    exit 1
fi
if ! ip route replace local 0.0.0.0/0 dev lo table "$TABLE"; then
    log "cannot install IPv4 local route; Telegram TCP remains blocked"
    exit 1
fi

if ! ip -6 rule add fwmark "$MARK/$MARK" table "$TABLE" priority "$PREF" 2>/dev/null &&
   ! ip -6 rule show | grep -q "fwmark $MARK/$MARK.*lookup $TABLE"; then
    log "cannot install IPv6 policy rule; IPv6 Telegram TCP remains blocked"
    exit 1
fi
if ! ip -6 route replace local ::/0 dev lo table "$TABLE"; then
    log "cannot install IPv6 local route; IPv6 Telegram TCP remains blocked"
    exit 1
fi

if ! start_proxy; then
    log "proxy unavailable; Telegram TCP remains blocked"
    exit 1
fi

# TPROXY/socket modules and extensions are checked by the commands below.
iptables -t mangle -N TG_DIVERT 2>/dev/null || true
iptables -t mangle -F TG_DIVERT
iptables -t mangle -A TG_DIVERT -j MARK --set-xmark "$MARK/$MARK"
iptables -t mangle -A TG_DIVERT -j ACCEPT

iptables -t mangle -N TG_TPROXY 2>/dev/null || true
iptables -t mangle -F TG_TPROXY
iptables -t mangle -A TG_TPROXY -p tcp --dport 53 -j RETURN
iptables -t mangle -A TG_TPROXY -p tcp --dport 853 -j RETURN
IPV4_OK=1
if ! iptables -t mangle -A TG_TPROXY -p tcp -m set --match-set tg_telegram4 dst \
    -j TPROXY --on-port "$PORT" --tproxy-mark "$MARK/$MARK"; then
    IPV4_OK=0
    log "IPv4 TPROXY extension unavailable; IPv4 Telegram TCP remains blocked"
fi

ip6tables -t mangle -N TG6_DIVERT 2>/dev/null || true
ip6tables -t mangle -F TG6_DIVERT
ip6tables -t mangle -A TG6_DIVERT -j MARK --set-xmark "$MARK/$MARK"
ip6tables -t mangle -A TG6_DIVERT -j ACCEPT

ip6tables -t mangle -N TG6_TPROXY 2>/dev/null || true
ip6tables -t mangle -F TG6_TPROXY
ip6tables -t mangle -A TG6_TPROXY -p tcp --dport 53 -j RETURN
ip6tables -t mangle -A TG6_TPROXY -p tcp --dport 853 -j RETURN
IPV6_OK=1
if ! ip6tables -t mangle -A TG6_TPROXY -p tcp -m set --match-set tg_telegram6 dst \
    -j TPROXY --on-port "$PORT" --tproxy-mark "$MARK/$MARK"; then
    IPV6_OK=0
    log "IPv6 TPROXY extension unavailable; IPv6 Telegram TCP remains blocked"
fi

# Reinstall jumps at the top after Padavan/opt firewall rebuilds.
remove_jump iptables -t mangle -D PREROUTING -i "$LAN_IF" -p tcp -m socket --transparent -j TG_DIVERT
remove_jump iptables -t mangle -D PREROUTING -i "$LAN_IF" -p tcp -j TG_TPROXY
remove_jump ip6tables -t mangle -D PREROUTING -i "$LAN_IF" -p tcp -m socket --transparent -j TG6_DIVERT
remove_jump ip6tables -t mangle -D PREROUTING -i "$LAN_IF" -p tcp -j TG6_TPROXY

iptables -t mangle -I PREROUTING 1 -i "$LAN_IF" -p tcp -m socket --transparent -j TG_DIVERT
iptables -t mangle -I PREROUTING 2 -i "$LAN_IF" -p tcp -j TG_TPROXY
ip6tables -t mangle -I PREROUTING 1 -i "$LAN_IF" -p tcp -m socket --transparent -j TG6_DIVERT
ip6tables -t mangle -I PREROUTING 2 -i "$LAN_IF" -p tcp -j TG6_TPROXY

if [ "$IPV4_OK" != "1" ] || [ "$IPV6_OK" != "1" ]; then
    log "partial TPROXY support: failed IP families remain fail-closed"
    exit 1
fi

log "Telegram-only Rust TPROXY active on $LAN_IF, listener port $PORT"
exit 0
