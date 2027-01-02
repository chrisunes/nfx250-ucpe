#!/bin/bash
# What does a guest's ixgbevf make of `state disable` on its VF (T141, kernel patch 0004)? The drivers' own message code,
# cut out of a patched kernel tree at run time, run against each other over a model of the VF mailbox:
#   PF: ixgbe_sriov.c (reset, requests, acks, pings, link state), with and without patch 0004
#   VF: ixgbevf/vf.c (reset, API negotiation, MAC, MTU, promisc, link check). "old" never asks for the link state, as
#       ixgbevf of Linux 5.6; "new" asks when it comes up, as 6.12
# The part of ixgbevf_main.c around it (open, 2 s watchdog, reset at most every 10 s) is written out below after both
# versions. No hardware: registers, interrupts and timing are not tested.
#   vf-link-sim.sh <kernel tree with the patches applied>
set -euo pipefail
K=$1/drivers/net/ethernet/intel; HERE=$(cd "$(dirname "$0")" && pwd)
PATCH=$HERE/../../buildroot-ext/board/nfx250/patches/linux/0004-ixgbe-vf-link-disabled.patch
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cp "$K/ixgbe/ixgbe_sriov.c" "$W/with.c"; cp "$W/with.c" "$W/without.c"; patch -s -R "$W/without.c" < "$PATCH"
fn() { awk -v n="$2" '!p && $0 ~ "^[a-z].*[ *]" n "\\(" {buf = ""; p = 1} p {buf = buf $0 "\n"; if ($0 ~ /^}/) {printf "%s\n", buf; exit} if ($0 ~ /;$/ && buf !~ /\{/) p = 0}' "$1"; }
defs() { grep -hE '^#define[[:space:]]+(IXGBE_VT_MSG|IXGBE_VF_|IXGBE_PF_CONTROL|IXGBE_VFMAILBOX_SIZE|IXGBEVF_XCAST)' "$@" | sed 's#/\*.*##'; }
cat > "$W/shim.h" <<'C'
#include <stdio.h>
#include <string.h>
#include <stdbool.h>
#include <stdlib.h>
#include <errno.h>
typedef unsigned u32; typedef int s32; typedef unsigned short u16; typedef unsigned char u8;
#define BIT(n) (1u << (n))
#define ETH_ALEN 6
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define fallthrough ((void)0)
#define FIELD_GET(m, v) (((v) & (m)) / ((m) & -(m)))
#define ether_addr_copy(d, s) memcpy(d, s, 6)
#define is_zero_ether_addr(a) (!memcmp(a, "\0\0\0\0\0\0", 6))
#define udelay(x) ((void)0)
#define mdelay(x) ((void)0)
#define GENMASK(h, l) (((~0u) << (l)) & (~0u >> (31 - (h))))
enum ixgbe_pfvf_api_rev { ixgbe_mbox_api_10, ixgbe_mbox_api_20, ixgbe_mbox_api_11, ixgbe_mbox_api_12, ixgbe_mbox_api_13, ixgbe_mbox_api_14, ixgbe_mbox_api_15, ixgbe_mbox_api_16, ixgbe_mbox_api_17, ixgbe_mbox_api_unknown };
/* the mailbox: one buffer shared by both sides */
extern u32 mem[16]; extern int to_vf, to_pf, ack_pf, vf_irq, pf_writes, pf_resets, logs;
void pf_msg_task(void); void pf_link(int on); void pf_ping_all(void); extern int pf_mtu, pf_promisc, pf_mac_ok, pf_nack_mtu;
C
{ cat <<'C'
#include "shim.h"
C
  defs "$K/ixgbe/ixgbe_mbx.h"; cat <<'C'
struct ixgbe_hw { struct { int mc_filter_type, type; } mac; }; struct ixgbe_ring_feature { u32 mask; };
struct vfi { bool clear_to_send, pf_set_mac; int link_enable, link_state, trusted; u16 pf_vlan; unsigned vf_api; u8 vf_mac_addresses[6]; };
struct ixgbe_adapter { struct ixgbe_ring_feature ring_feature[1]; struct ixgbe_hw hw; struct vfi *vfinfo; int num_vfs; unsigned long state; };
enum { RING_F_VMDQ, __IXGBE_DOWN = 2, IFLA_VF_LINK_STATE_AUTO = 0, IFLA_VF_LINK_STATE_ENABLE, IFLA_VF_LINK_STATE_DISABLE };
#define __ALIGN_MASK(x, m) 1
#define IXGBE_QDE_ENABLE 1
#define IXGBE_QDE_HIDE_VLAN 2
#define IXGBE_VMECM(i) 0
#define IXGBE_PVFTDWBAHn(a, b, c) 0
#define IXGBE_PVFTDWBALn(a, b, c) 0
#define IXGBE_READ_REG(h, r) 0
#define IXGBE_WRITE_REG(h, r, v) ((void)(v))
#define IXGBE_WRITE_FLUSH(h) ((void)0)
#define e_info(...) (logs++)
#define e_err(...) (logs++)
#define e_dbg(...) ((void)0)
#define pr_err(...) (logs++)
#define test_bit(b, s) 0
#define A struct ixgbe_adapter *a
static int ixgbe_read_mbx(struct ixgbe_hw *h, u32 *m, u16 n, u16 vf) { memcpy(m, mem, 4 * n); return 0; }
static int ixgbe_write_mbx(struct ixgbe_hw *h, u32 *m, u16 n, u16 vf) { memcpy(mem, m, 4 * n); to_vf = 1; vf_irq = 1; pf_writes++; return 0; }
static void ixgbe_vf_reset_event(A, u32 vf) { a->vfinfo[vf].vf_api = ixgbe_mbox_api_10; pf_mtu = 1500; pf_promisc = 0; }
static void ixgbe_vf_clear_mbx(A, u32 vf) {} static int ixgbe_set_vf_mac(A, int vf, u8 *m) { return 0; }
static void ixgbe_write_qde(A, u32 vf, u32 q) {} static void ixgbe_set_vf_rx_tx(A, int vf) {}
static int ixgbe_set_vf_mac_addr(A, u32 *m, u32 vf) { pf_mac_ok = !memcmp(&m[1], a->vfinfo[vf].vf_mac_addresses, 6); return 0; }
static int ixgbe_set_vf_lpe(A, u32 f, u32 vf) { if (pf_nack_mtu) return -1; pf_mtu = f; return 0; }
static int ixgbe_update_vf_xcast_mode(A, u32 *m, u32 vf) { pf_promisc = m[1]; return 0; }
#define OK(n) static int n(A, u32 *m, u32 vf) { return 0; }
OK(ixgbe_set_vf_multicasts) OK(ixgbe_set_vf_vlan_msg) OK(ixgbe_set_vf_macvlan_msg) OK(ixgbe_get_vf_queues) OK(ixgbe_get_vf_reta) OK(ixgbe_get_vf_rss_key) OK(ixgbe_ipsec_vf_add_sa) OK(ixgbe_ipsec_vf_del_sa)
C
  echo '#include PFFNS'
  cat <<'C'
static struct vfi v[1] = {{ .pf_set_mac = 1, .link_enable = 1, .vf_mac_addresses = {2, 0, 0, 0, 0, 9} }}; static struct ixgbe_adapter ad = { .vfinfo = v, .num_vfs = 1 };
void pf_msg_task(void) { if (to_pf) { to_pf = 0; ixgbe_rcv_msg_from_vf(&ad, 0); } if (ack_pf) { ack_pf = 0; ixgbe_rcv_ack_from_vf(&ad, 0); } }
void pf_link(int on) { ixgbe_set_vf_link_state(&ad, 0, on ? IFLA_VF_LINK_STATE_AUTO : IFLA_VF_LINK_STATE_DISABLE); }
void pf_ping_all(void) { ixgbe_ping_all_vfs(&ad); }
C
} > "$W/pf.in"
{ cat <<'C'
#include "shim.h"
C
  defs "$K/ixgbevf/mbx.h" "$K/ixgbevf/defines.h" "$K/ixgbevf/vf.h"; cat <<'C'
enum { IXGBEVF_XCAST_MODE_NONE, IXGBEVF_XCAST_MODE_MULTI, IXGBEVF_XCAST_MODE_ALLMULTI, IXGBEVF_XCAST_MODE_PROMISC, ixgbe_mac_X550_vf = 1, ixgbe_mac_e610_vf };
typedef u32 ixgbe_link_speed; struct ixgbevf_adapter { int pf_features; };
#define IXGBEVF_PF_SUP_ESX_MBX 1
#define IXGBE_ERR_MBX -100
#define IXGBE_ERR_INVALID_MAC_ADDR -1
#define IXGBE_ERR_RESET_FAILED -2
#define IXGBE_ERR_INVALID_ARGUMENT -32
#define IXGBE_VFCTRL 0
#define IXGBE_CTRL_RST 0
#ifndef IXGBE_VF_INIT_TIMEOUT
#define IXGBE_VF_INIT_TIMEOUT 200
#endif
#define IXGBE_WRITE_REG(h, r, v) ((void)(v))
#define IXGBE_WRITE_FLUSH(h) ((void)0)
struct ixgbe_hw;
struct ixgbe_mbx_operations { void (*init_params)(struct ixgbe_hw *); s32 (*read)(struct ixgbe_hw *, u32 *, u16); s32 (*check_for_rst)(struct ixgbe_hw *); };
struct ixgbe_hw { void *back; int api_version; struct { struct { void (*stop_adapter)(struct ixgbe_hw *); } ops; u8 addr[6], perm_addr[6]; bool get_link_status; int type, mc_filter_type; } mac; struct ixgbe_mbx_info { struct ixgbe_mbx_operations ops; u32 timeout; } mbx; };
#define ixgbe_mac_info
static int rst;
static void stop_(struct ixgbe_hw *h) {} static void params_(struct ixgbe_hw *h) { h->mbx.timeout = 0; }
static s32 rst_(struct ixgbe_hw *h) { return -1; }
/* any read of the buffer acknowledges it, whether the message is new or not (ixgbevf_read_mbx_vf) */
static s32 read_(struct ixgbe_hw *h, u32 *m, u16 n) { memcpy(m, mem, 4 * n); to_vf = 0; ack_pf = 1; pf_msg_task(); return 0; }
static const struct ixgbe_mbx_operations ixgbevf_mbx_ops_legacy = { params_, read_, rst_ };
static s32 ixgbevf_write_mbx(struct ixgbe_hw *h, u32 *m, u16 n) { if (!h->mbx.timeout) return -3; memcpy(mem, m, 4 * n); to_vf = 0; to_pf = 1; pf_msg_task(); return 0; }
static s32 ixgbevf_poll_mbx(struct ixgbe_hw *h, u32 *m, u16 n) { return to_vf ? read_(h, m, n) : -4; }
static void ixgbe_read_vflinks(struct ixgbe_hw *h, ixgbe_link_speed *s, bool *up) { *s = 10000; *up = true; }   /* the uplink is up */
static s32 ixgbevf_get_pf_link_state(struct ixgbe_hw *h, ixgbe_link_speed *s, bool *up) { return 0; }
static s32 ixgbevf_get_mac_addr_vf(struct ixgbe_hw *h, u8 *a) { memcpy(a, h->mac.perm_addr, 6); return 0; }
C
  for f in ixgbevf_write_msg_read_ack ixgbevf_reset_hw_vf ixgbevf_set_rar_vf ixgbevf_update_xcast_mode ixgbevf_get_link_state_vf ixgbevf_check_mac_link_vf ixgbevf_set_rlpml_vf ixgbevf_negotiate_api_version_vf; do
    o=$(fn "$K/ixgbevf/vf.c" $f); [ -n "$o" ] || { echo "$f not found" >&2; exit 1; }; echo "$o"; done | sed 's/struct ixgbe_mac_info \*mac/__typeof__(hw->mac) *mac/'
  cat <<'C'
u32 mem[16]; int to_vf, to_pf, ack_pf, vf_irq, pf_writes, pf_resets, logs, pf_mtu, pf_promisc, pf_mac_ok, pf_nack_mtu;
static struct ixgbevf_adapter vad; static struct ixgbe_hw hw = { .back = &vad, .mac.type = ixgbe_mac_X550_vf, .mac.ops.stop_adapter = stop_, .mbx.ops = { params_, read_, rst_ } };
static int now, last_reset = -100, resets, newdrv, carrier, changes; static bool link_state = true;
static void reset(void) { bool nope; if (ixgbevf_reset_hw_vf(&hw)) printf("RESET FAILED "); else { memcpy(hw.mac.addr, hw.mac.perm_addr, 6);
  for (int a = ixgbe_mbox_api_14; a >= ixgbe_mbox_api_11; a--) if (!ixgbevf_negotiate_api_version_vf(&hw, a)) break; } last_reset = now; resets++; }
static void up(void) { ixgbevf_update_xcast_mode(&hw, IXGBEVF_XCAST_MODE_PROMISC); ixgbevf_set_rlpml_vf(&hw, 9018); ixgbevf_set_rar_vf(&hw, 0, hw.mac.addr, 0);
  if (newdrv) { link_state = true; ixgbevf_get_link_state_vf(&hw, &link_state); } hw.mac.get_link_status = true; vf_irq = 0; }
static void watchdog(void) { u32 sp; bool l = false; s32 e;
  if (vf_irq) { vf_irq = 0; hw.mac.get_link_status = true; }
  e = ixgbevf_check_mac_link_vf(&hw, &sp, &l, false); int want = l && (!newdrv || link_state), rq = e && now > last_reset + 10; if (rq) want = 0;
  if (want != carrier) { carrier = want; changes++; } if (rq) { reset(); up(); } }
static void run(int s) { for (int i = 0; i < s; i += 2) { now += 2; watchdog(); if (vf_irq) watchdog(); } }
static int bad; static void say(const char *t, int want) { int good = carrier == want && pf_mac_ok && pf_mtu == (pf_nack_mtu ? 1500 : 9018) && pf_promisc == IXGBEVF_XCAST_MODE_PROMISC;
  printf("  %-46s link %-4s resets %d changes %d mtu %d promisc %d mac %s%s\n", t, carrier ? "up" : "down", resets, changes, pf_mtu, pf_promisc == 3, pf_mac_ok ? "ok" : "WRONG", good ? "" : "   <-- not as wanted"); bad += !good; resets = changes = 0; }
int main(int c, char **v) { newdrv = c > 1 && v[1][0] == 'n'; int w0;
  pf_link(0); reset(); up(); run(60); say("guest boots on a port without cable, 60 s", 0);
  w0 = pf_writes; run(600); say("600 s later", 0); printf("  messages from the PF in those 600 s: %d\n", pf_writes - w0);
  pf_ping_all(); run(60); say("the 10G uplink's link flaps", 0);
  pf_link(1); run(60); say("cable in", 1);
  pf_link(0); run(60); say("cable out", 0);
  pf_link(1); run(4); pf_link(0); run(4); pf_link(1); run(60); say("cable in, out, in within 8 s", 1);
  pf_link(0); run(60); resets = changes = 0; pf_nack_mtu = 1; ixgbevf_set_rlpml_vf(&hw, 9018); pf_mtu = 1500; hw.mac.get_link_status = true; run(120); printf("  a refused request on a disabled port: link %s, resets in 120 s: %d\n", carrier ? "up" : "down", resets); bad += resets > 1;
  return bad != 0; }
C
} > "$W/vf.c"
for v in without with; do
  for f in ixgbe_negotiate_vf_api ixgbe_vf_reset_msg ixgbe_get_vf_link_state ixgbe_ping_vf ixgbe_rcv_msg_from_vf ixgbe_rcv_ack_from_vf ixgbe_ping_all_vfs ixgbe_set_vf_link_state; do
    o=$(fn "$W/$v.c" $f); [ -n "$o" ] || { echo "$f not found"; exit 1; }; echo "$o"; done > "$W/fns"
  sed -e "/^#include PFFNS/{r $W/fns
d}" "$W/pf.in" > "$W/pf-$v.c"
  gcc -w -O1 -I"$W" -o "$W/sim-$v" "$W/pf-$v.c" "$W/vf.c"
done
r=0
for d in old new; do for v in without with; do echo "$d guest driver, $v patch 0004"; "$W/sim-$v" $d && x=0 || x=1; [ $v = with ] && r=$((r + x)); done; done
[ $r = 0 ] && echo PASS || { echo FAIL; exit 1; }
