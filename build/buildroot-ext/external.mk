include $(sort $(wildcard $(BR2_EXTERNAL_NFX250_PATH)/package/*/*.mk))

# flashrom: only the internal programmer (the board's own SPI flash, docs/secure-boot-unlock.md), not the ~20
# external programmers Buildroot builds by default. FLASHROM_CONF_OPTS expands this when the package configures.
FLASHROM_PROGRAMMERS = internal