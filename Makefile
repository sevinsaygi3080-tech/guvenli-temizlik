PREFIX ?= $(HOME)/.local
BINDIR = $(PREFIX)/bin

.PHONY: install uninstall

install:
	install -d $(BINDIR)
	install -m 0755 guvenli-temizlik.sh $(BINDIR)/guvenli-temizlik
	install -m 0755 guvenli-temizlik-safe-delete.py $(BINDIR)/guvenli-temizlik-safe-delete.py
	install -m 0755 guvenli-temizlik-envanter.py $(BINDIR)/guvenli-temizlik-envanter.py

uninstall:
	rm -f $(BINDIR)/guvenli-temizlik $(BINDIR)/guvenli-temizlik-safe-delete.py $(BINDIR)/guvenli-temizlik-envanter.py
