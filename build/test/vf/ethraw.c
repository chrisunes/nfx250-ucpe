// ethraw: send or capture raw Ethernet frames (test tool for T30/T27; not part of release images).
//   ethraw send <ifname> <hexfile>            send the frame in <hexfile> (hex bytes, whitespace ignored)
//   ethraw recv <ifname> <seconds> <outfile>  write every frame received in <seconds> as one hex line
// Frames are sent and received exactly as given: no VLAN offload, no padding beyond what the NIC adds.
// SPDX-License-Identifier: GPL-2.0-only
#include <arpa/inet.h>
#include <errno.h>
#include <linux/if_packet.h>
#include <net/ethernet.h>
#include <net/if.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define MAXF 16384

static int open_if(const char *ifn, int *idx) {
  int s = socket(AF_PACKET, SOCK_RAW, htons(ETH_P_ALL));
  if (s < 0) { perror("socket"); exit(1); }
  *idx = if_nametoindex(ifn);
  if (!*idx) { fprintf(stderr, "no interface %s\n", ifn); exit(1); }
  struct sockaddr_ll sa = { .sll_family = AF_PACKET, .sll_protocol = htons(ETH_P_ALL), .sll_ifindex = *idx };
  if (bind(s, (struct sockaddr *)&sa, sizeof sa) < 0) { perror("bind"); exit(1); }
  // keep VLAN tags in the data instead of the auxdata
  int one = 1; setsockopt(s, SOL_PACKET, PACKET_AUXDATA, &one, sizeof one);
  return s;
}

static int read_hex(const char *fn, unsigned char *b) {
  FILE *f = fopen(fn, "r"); if (!f) { perror(fn); exit(1); }
  int n = 0, c, hi = -1;
  while ((c = fgetc(f)) != EOF && n < MAXF) {
    int v = (c >= '0' && c <= '9') ? c - '0' : (c >= 'a' && c <= 'f') ? c - 'a' + 10 : (c >= 'A' && c <= 'F') ? c - 'A' + 10 : -1;
    if (v < 0) continue;
    if (hi < 0) hi = v; else { b[n++] = (unsigned char)(hi << 4 | v); hi = -1; }
  }
  fclose(f); return n;
}

int main(int argc, char **argv) {
  static unsigned char b[MAXF];
  int idx;
  if (argc == 4 && !strcmp(argv[1], "send")) {
    int s = open_if(argv[2], &idx), n = read_hex(argv[3], b);
    struct sockaddr_ll to = { .sll_family = AF_PACKET, .sll_ifindex = idx, .sll_halen = 6 };
    memcpy(to.sll_addr, b, 6);
    if (sendto(s, b, n, 0, (struct sockaddr *)&to, sizeof to) != n) { perror("sendto"); return 1; }
    printf("sent %d bytes on %s\n", n, argv[2]);
    return 0;
  }
  if (argc == 5 && !strcmp(argv[1], "recv")) {
    int s = open_if(argv[2], &idx), secs = atoi(argv[3]), cnt = 0;
    // promiscuous while capturing (a VF needs "trust on" for this to reach the hardware)
    struct packet_mreq mr = { .mr_ifindex = idx, .mr_type = PACKET_MR_PROMISC };
    if (setsockopt(s, SOL_PACKET, PACKET_ADD_MEMBERSHIP, &mr, sizeof mr) < 0) perror("promisc");
    struct packet_mreq ma = { .mr_ifindex = idx, .mr_type = PACKET_MR_ALLMULTI };
    setsockopt(s, SOL_PACKET, PACKET_ADD_MEMBERSHIP, &ma, sizeof ma);
    FILE *o = fopen(argv[4], "w"); if (!o) { perror(argv[4]); return 1; }
    time_t end = time(NULL) + secs;
    while (time(NULL) < end) {
      struct pollfd p = { .fd = s, .events = POLLIN };
      if (poll(&p, 1, 200) <= 0) continue;
      struct sockaddr_ll from; char cbuf[CMSG_SPACE(sizeof(struct tpacket_auxdata))];
      struct iovec iov = { .iov_base = b + 4, .iov_len = sizeof b - 4 };
      struct msghdr m = { .msg_name = &from, .msg_namelen = sizeof from, .msg_iov = &iov, .msg_iovlen = 1,
                          .msg_control = cbuf, .msg_controllen = sizeof cbuf };
      int n = recvmsg(s, &m, 0);
      if (n <= 0 || from.sll_pkttype == PACKET_OUTGOING) continue;
      unsigned char *f = b + 4;
      // the kernel/NIC may have taken the outermost VLAN tag out of the data: put it back
      for (struct cmsghdr *c = CMSG_FIRSTHDR(&m); c; c = CMSG_NXTHDR(&m, c)) {
        if (c->cmsg_level != SOL_PACKET || c->cmsg_type != PACKET_AUXDATA) continue;
        struct tpacket_auxdata *a = (struct tpacket_auxdata *)CMSG_DATA(c);
        if ((a->tp_status & TP_STATUS_VLAN_VALID) && n >= 12) {
          unsigned short tpid = (a->tp_status & TP_STATUS_VLAN_TPID_VALID) ? a->tp_vlan_tpid : ETH_P_8021Q;
          memmove(b, f, 12); f = b;
          f[12] = tpid >> 8; f[13] = tpid & 0xff; f[14] = a->tp_vlan_tci >> 8; f[15] = a->tp_vlan_tci & 0xff;
          n += 4;
        }
      }
      if (f != b) memmove(b, f, n);   // received into b+4; with a restored tag the frame already starts at b
      for (int i = 0; i < n; i++) fprintf(o, "%02x", b[i]);
      fputc('\n', o); cnt++;
    }
    fclose(o); printf("received %d frames on %s\n", cnt, argv[2]);
    return 0;
  }
  fprintf(stderr, "usage: ethraw send <if> <hexfile> | ethraw recv <if> <seconds> <outfile>\n");
  return 2;
}
