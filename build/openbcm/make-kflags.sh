#!/bin/bash
# make-kflags.sh <kernel tree>: print the compiler flags the kernel used for an in-tree driver,
# turned into flags for an out-of-tree module (used as KFLAGS by the OpenBCM build).
set -euo pipefail
K=$1
cmd=$(ls "$K"/drivers/net/ethernet/intel/igb/.igb_main.o.cmd)
line=$(sed -n 's/^savedcmd_[^:]*:= *//p' "$cmd")
# drop the compiler name, output/input files and per-object defines
echo "$line" | tr ' ' '\n' | sed '1d' | grep -v -E '^(-c|-o|.*\.o|.*\.c|-Wp,-MMD.*|-DKBUILD_BASENAME=.*|-DKBUILD_MODFILE=.*|-DKBUILD_MODNAME=.*|-D__KBUILD_MODNAME=.*)$' \
  | sed "s#^\./#$K/#; s#^-I\./#-I$K/#; s#^-include \./#-include $K/#" | tr '\n' ' '
# relative include paths in the saved command are relative to the kernel tree
# strip the build host's paths from __FILE__ in the modules
echo "-fmacro-prefix-map=$(dirname "$K")/= -I$K/include -DMODULE -Wno-error -Wno-missing-prototypes -Wno-missing-declarations -Wno-unused-function -Wno-unused-variable"
