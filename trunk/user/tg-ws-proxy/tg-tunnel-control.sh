#!/bin/sh
set -eu

case "\${1:-status}" in
    enable)
        nvram set tg_tunnel_enable=1
        nvram commit
        /sbin/restart_firewall
        ;;
    disable)
        nvram set tg_tunnel_enable=0
        nvram commit
        /sbin/restart_firewall
        ;;
    status)
        if [ "$(nvram get tg_tunnel_enable 2>/dev/null || echo 0)" = "1" ]; then
            echo "Telegram Rust tunnel: enabled"
        else
            echo "Telegram Rust tunnel: disabled"
        fi
        ;;
    *)
        echo "Usage: $0 {enable|disable|status}" >&2
        exit 2
        ;;
esac
