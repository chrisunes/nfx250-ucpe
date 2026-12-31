; nfx-led.asm: front-panel LEDs driven by the switch's LED processor (LEDUP0), T59.
; Assembled at build time with OpenBCM's tools/led/tools/ledasm; loaded by rootfs/opt/bcm/sdk-detach.sh.
;
; The LED chain of the NFX250 LS1 carries 32 bits per refresh. Only the SFP+ ports are on it (found by
; shifting out test patterns, T59): bits 24/26 = xe-0/0/12 left/right LED, bits 28/30 = xe-0/0/13 left/right;
; 1 = on, the odd bits drive nothing. The copper and 1G optical port LEDs are driven by their PHYs.
; Link and RX/TX activity come from the per-port status the chip's LED scan writes into the data RAM by
; itself (2 bytes per port; LINKUP is the real link, LINKEN is set on every port), so the LEDs stay right
; with no SDK running. LED port 26 = xe-0/0/12, 28 = xe-0/0/13.
;
; View (T118), chosen with the front mode button by rootfs/opt/bcm/pled.sh, which writes data RAM bytes
; 0xF0 (view) and 0xF1 / 0xF2 (flags of xe-0/0/12 / 13: bit 0 = 10G, bit 1 = transparent port). Zero (the
; value after load) is the default view.
;   0 default: left = link, right = activity
;   1 SPD:     left = link, right = link at 10G (both on = 10G, left only = 1G)
;   2 DX:      left = link (SFP+ is always full duplex), right off
;   3 EN:      left = port is transparent (R40), right off
start:
    ld a, 24
pad:
    push 0
    pack
    dec a
    jnz pad
    ld b, 0xF1
    ld (PFLAG), b
    ld a, 26
    call port_leds
    ld b, 0xF2
    ld (PFLAG), b
    ld a, 28
    call port_leds
    send 32

port_leds:
    port a
    ld b, (PFLAG)
    ld b, (b)
    ld (FLAGS), b
    ld b, (VIEW)
    cmp b, 1
    jz v_spd
    cmp b, 2
    jz v_dx
    cmp b, 3
    jz v_en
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
v_spd:
    pushst LINKUP
    pack
    push 0
    pack
    pushst LINKUP
    ld b, (FLAGS)
    tst b, 0
    push cy
    tand
    pack
    push 0
    pack
    ret
v_dx:
    pushst LINKUP
    pack
    jmp right_off
v_en:
    ld b, (FLAGS)
    tst b, 1
    push cy
    pack
right_off:
    push 0
    pack
    push 0
    pack
    push 0
    pack
    ret

RX      equ 0x0
TX      equ 0x1
LINKUP  equ 0x7
VIEW    equ 0xF0
PFLAG   equ 0xF8
FLAGS   equ 0xF9
