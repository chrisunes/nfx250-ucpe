################################################################################
#
# openbcm: the switch SDK, Greyhound only (T08, T09, T110)
#
################################################################################

# Source: the pinned commit (build/versions.env OPENBCM_COMMIT) of the OpenBCM repository, checked out sparse
# (only this SDK tree; the full repository holds many SDK releases) by build/buildroot.sh next to the external
# tree. Git verifies the objects of that commit, so no tarball hash.
OPENBCM_VERSION = sdk-6.5.27
OPENBCM_SITE = $(BR2_EXTERNAL_NFX250_PATH)/../OpenBCM/sdk-6.5.27
OPENBCM_SITE_METHOD = local
# kernel BDE modules GPL-2.0; the rest under Broadcom's OpenBCM license (see the SDK's LICENSE files)
OPENBCM_LICENSE = GPL-2.0 (kernel BDE), Broadcom OpenBCM license
OPENBCM_DEPENDENCIES = linux

# Buildroot applies no patches to a package of site method "local": apply ours after the copy
define OPENBCM_APPLY_PATCHES
	$(APPLY_PATCHES) $(@D) $(OPENBCM_PKGDIR) \*.patch
endef
OPENBCM_POST_RSYNC_HOOKS += OPENBCM_APPLY_PATCHES

OPENBCM_O = $(@D)/build/linux/user/x86-smp_generic_64-2_6
# modules and bcm.user with the target toolchain; kernel module flags are the ones our kernel used
# (make-kflags.sh, patch 0003: the SDK's own guesses do not work on 6.12); neutral identity (patch 0002)
OPENBCM_MAKE_ENV = $(TARGET_MAKE_ENV) SDK=$(@D) KERNDIR=$(LINUX_DIR) LINUX_UAPI_SPLIT=1 \
	CROSS_COMPILE=$(TARGET_CROSS) NFX_KFLAGS=$(@D)/nfx-kflags.txt \
	NFX_BUILD_USER=nfx250-ucpe NFX_BUILD_HOST=build NFX_BUILD_TREE=sdk-6.5.27 BUILD_KNET=

define OPENBCM_CONFIGURE_CMDS
	$(OPENBCM_PKGDIR)/make-kflags.sh $(LINUX_DIR) > $(@D)/nfx-kflags.txt
	cat $(OPENBCM_PKGDIR)/Make.local $(OPENBCM_PKGDIR)/Make.local.greyhound > $(@D)/make/Make.local
	echo "BCM_CFLAGS += -ffile-prefix-map=$(@D)/=" >> $(@D)/make/Make.local
endef

# KNET (bcm-knet.ko) is not built: it does not compile against 6.12 and is not needed
define OPENBCM_BUILD_CMDS
	$(OPENBCM_MAKE_ENV) $(MAKE) -C $(@D)/systems/linux/user/x86-smp_generic_64-2_6
	$(HOST_MAKE_ENV) $(MAKE) -C $(@D)/tools/led/tools CC="$(HOSTCC)" ledasm
	mkdir -p $(@D)/nfx-led; cp $(OPENBCM_PKGDIR)/nfx-led.asm $(@D)/nfx-led/
	cd $(@D)/nfx-led && $(@D)/tools/led/tools/ledasm nfx-led | grep -q ' 0 errors'
endef

define OPENBCM_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(OPENBCM_O)/bcm.user $(TARGET_DIR)/opt/bcm/bcm.user
	$(INSTALL) -D -m 0644 $(OPENBCM_O)/linux-kernel-bde.ko $(TARGET_DIR)/opt/bcm/linux-kernel-bde.ko
	$(INSTALL) -D -m 0644 $(OPENBCM_O)/linux-user-bde.ko $(TARGET_DIR)/opt/bcm/linux-user-bde.ko
	$(INSTALL) -D -m 0644 $(@D)/nfx-led/nfx-led.hex $(TARGET_DIR)/opt/bcm/nfx-led.hex
endef

$(eval $(generic-package))
