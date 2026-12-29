; nfx-led.asm: front-panel LEDs driven by the switch's LED processor (LEDUP0), T59.
; Assembled at build time with OpenBCM's tools/led/tools/ledasm; loaded by rootfs/opt/bcm/sdk-detach.sh.
;
; The LED chain of the NFX250 LS1 carries 32 bits per refresh. Only the SFP+ ports are on it (found by
; shifting out test patterns, T59): bits 24/26 = xe-0/0/12 left/right LED, bits 28/30 = xe-0/0/13 left/right;
; 1 = on, the odd bits drive nothing. The copper and 1G optical port LEDs are driven by their PHYs.
; Left LED = link, right LED = RX/TX activity. Both come from the per-port status the chip's LED scan writes
; into the data RAM by itself (2 bytes per port; LINKUP is the real link, LINKEN is set on every port),
; so the LEDs stay right with no SDK running. LED port 26 = xe-0/0/12, 28 = xe-0/0/13.
start:
    ld a, 24
pad:
    push 0
    pack
    dec a
    jnz pad
    ld a, 26
    call port_leds
    ld a, 28
    call port_leds
    send 32

port_leds:
    port a
    pushst LINKUP
    pack
    push 0
    pack
    pushst RX
    pushst TX
    tor
    pack
    push 0
    pack
    ret

RX      equ 0x0
TX      equ 0x1
LINKUP  equ 0x7
