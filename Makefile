PREFIX ?= $(HOME)/.local

.PHONY: install uninstall

install:
	PREFIX=$(PREFIX) bash ./install.sh

uninstall:
	PREFIX=$(PREFIX) bash ./install.sh --kaldır
