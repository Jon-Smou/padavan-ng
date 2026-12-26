ifndef ROOTDIR
ROOTDIR=../..
endif

INSTALLDIR = $(ROOTDIR)/romfs

.PHONY: all clean romfs

all:
	@test -x tg-ws-proxy || { echo "tg-ws-proxy binary missing; run builder pre-build stage"; exit 1; }
	@test -x tg-tunnel-firewall.sh
	@test -x tg-tunnel-control.sh

clean:
	@:

romfs:
	$(ROMFSINST) -p +x tg-ws-proxy /usr/sbin/tg-ws-proxy
	$(ROMFSINST) -p +x tg-tunnel-firewall.sh /usr/sbin/tg-tunnel-firewall.sh
	$(ROMFSINST) -p +x tg-tunnel-control.sh /usr/sbin/tg-tunnel-control.sh
