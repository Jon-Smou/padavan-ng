all:
	@test -x tg-ws-proxy-rs || { echo "tg-ws-proxy-rs binary missing; run the pinned Rust build first"; exit 1; }
	@sh -n tg-ws-proxy-rs.sh

clean:
	@:

romfs:
	$(ROMFSINST) -p +x tg-ws-proxy-rs /usr/sbin/tg-ws-proxy-rs
	$(ROMFSINST) -p +x tg-ws-proxy-rs.sh /usr/sbin/tg-ws-proxy-rs.sh
	$(ROMFSINST) buildinfo /etc/tg-ws-proxy-rs.buildinfo
