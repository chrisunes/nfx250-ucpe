################################################################################
#
# seabios: QEMU's PC BIOS from source (T10)
#
################################################################################

SEABIOS_VERSION = 1.17.0
SEABIOS_SITE = https://www.seabios.org/downloads
SEABIOS_LICENSE = LGPL-3.0
SEABIOS_LICENSE_FILES = COPYING.LESSER
SEABIOS_INSTALL_STAGING = NO

# the config QEMU uses for bios-256k.bin (qemu roms/config.seabios-256k); built with the host
# compiler, which emits the 16/32-bit code SeaBIOS needs (freestanding, no libraries)
define SEABIOS_CONFIGURE_CMDS
	printf 'CONFIG_QEMU=y\nCONFIG_ROM_SIZE=256\n# CONFIG_XEN is not set\n' > $(@D)/.config
	$(HOST_MAKE_ENV) $(MAKE) -C $(@D) CC="$(HOSTCC)" HOSTCC="$(HOSTCC)" olddefconfig
endef

define SEABIOS_BUILD_CMDS
	$(HOST_MAKE_ENV) $(MAKE) -C $(@D) CC="$(HOSTCC)" HOSTCC="$(HOSTCC)" \
		LD="$(HOSTLD)" OBJCOPY="$(HOSTOBJCOPY)" EXTRAVERSION=-nfx250 PYTHON=$(HOST_DIR)/bin/python3
endef

define SEABIOS_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0644 $(@D)/out/bios.bin $(TARGET_DIR)/usr/share/qemu/bios-256k.bin
endef

SEABIOS_DEPENDENCIES = host-python3

$(eval $(generic-package))