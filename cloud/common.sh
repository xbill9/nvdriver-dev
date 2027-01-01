# shellcheck shell=bash
# Sourced by the other scripts. They run through a rig's `scripts` link, so the parent directory is the rig, not the repository:
# cd keeps the link in the path (-L), and every value that differs between cards comes from that rig's rig.env.
ROOT=$(cd -L "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -L)
[ -f "$ROOT/rig.env" ] || { echo "error: run this from a rig directory, as scripts/<name>.sh" >&2; exit 1; }
# shellcheck source=/dev/null
. "$ROOT/rig.env"
export PATH="$PATH:/usr/sbin:/sbin"     # modinfo, rmmod and shutdown on Debian
# shellcheck disable=SC2034  # used by the scripts that source this file
SRC=$WORK/nvdriver; LIBDIR=$WORK/lib-$NV_LIBS; RUNDIR=$WORK/$NV_LIBS
die() { echo "error: $*" >&2; exit 1; }
gpu() {  # full PCI address of the rig's card
  local a; a=$(lspci -Dn -d "$GPU_PCI_ID" | awk '{print $1}')
  [ "$(wc -w <<<"$a")" = 1 ] || die "expected one $GPU_NAME ($GPU_PCI_ID), found: ${a:-none}"
  echo "$a"
}
bound() { basename "$(readlink "/sys/bus/pci/devices/$(gpu)/driver" 2>/dev/null)" 2>/dev/null; }
rs_env() { export PATH="$RUNDIR:$PATH" LD_LIBRARY_PATH="$LIBDIR"; }   # NVIDIA's 580 tools and libraries
