/* nicreg: read/write a 32-bit register in BAR0 of a PCI device (test tool, T34).
 *   nicreg <pci-addr> <offset>            read
 *   nicreg <pci-addr> <offset> <value>    write, then read back
 * Uses /sys/bus/pci/devices/<addr>/resource0. RAM state only: a driver reset or reboot restores the NIC.
 * SPDX-License-Identifier: GPL-2.0-only */
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

int main(int argc, char **argv)
{
	char path[128];
	struct stat st;
	if (argc < 3) {
		fprintf(stderr, "usage: nicreg <pci-addr> <offset> [value]\n");
		return 2;
	}
	snprintf(path, sizeof(path), "/sys/bus/pci/devices/%s/resource0", argv[1]);
	unsigned long off = strtoul(argv[2], NULL, 0);
	int fd = open(path, argc > 3 ? O_RDWR : O_RDONLY);
	if (fd < 0 || fstat(fd, &st) < 0) {
		perror(path);
		return 1;
	}
	if (off & 3 || off + 4 > (unsigned long)st.st_size) {
		fprintf(stderr, "offset 0x%lx outside BAR0 (size 0x%lx) or unaligned\n", off, (unsigned long)st.st_size);
		return 1;
	}
	volatile uint32_t *m = mmap(NULL, st.st_size, argc > 3 ? PROT_READ | PROT_WRITE : PROT_READ, MAP_SHARED, fd, 0);
	if (m == MAP_FAILED) {
		perror("mmap");
		return 1;
	}
	if (argc > 3)
		m[off / 4] = (uint32_t)strtoul(argv[3], NULL, 0);
	printf("0x%05lx = 0x%08x\n", off, m[off / 4]);
	return 0;
}
