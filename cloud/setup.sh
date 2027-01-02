#!/bin/bash
# Build and download everything on the VM. Safe to rerun; finished parts are skipped.
#   setup.sh [deps] [stock] [cuda] [driver] [libs] [llama] [models]     (default: all)
# An NVIDIA driver that is already installed is left as it is; `stock` installs one only on a VM that has none.
# Firmware is added under /lib/firmware: the GSP image, and on Ada cards the four boot files nvdriver asks for.
set -euo pipefail
. "$(dirname "$0")/common.sh"
mkdir -p "$WORK" "$MODELS"
deps() {
  sudo apt-get update -q
  sudo apt-get -o DPkg::Lock::Timeout=900 install -y -q --no-upgrade build-essential git curl python3 binutils kmod zstd mokutil pciutils psmisc cmake "linux-headers-$(uname -r)"
}
repo() {   # NVIDIA's apt repository, for the comparison driver and the compiler
  apt-cache show "cuda-nvcc-$CUDA_PKG" >/dev/null 2>&1 && return 0
  # shellcheck source=/dev/null
  [ "$(. /etc/os-release; echo "$ID$VERSION_ID")" = debian13 ] || die "add NVIDIA's CUDA apt repository first: the rig only knows Debian 13's"
  curl -fsSL --retry 3 -o "$WORK/cuda-keyring.deb" https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/cuda-keyring_1.1-1_all.deb
  echo "d0d4ef986a44400f9db33c600ef33a985175e7cc63d805a10e1839c7a1e78f5f  $WORK/cuda-keyring.deb" | sha256sum -c -
  sudo dpkg -i "$WORK/cuda-keyring.deb"; sudo apt-get update -q
}
stock() {
  ! modinfo nvidia >/dev/null 2>&1 || { echo "already installed: $(modinfo -F version nvidia)"; return 0; }
  repo
  sudo apt-get -o DPkg::Lock::Timeout=900 install -y -q "nvidia-driver-pinning-$STOCK_DRIVER"
  sudo apt-get -o DPkg::Lock::Timeout=900 install -y -q --no-install-recommends nvidia-kernel-open-dkms nvidia-driver-cuda   # the second one carries nvidia-smi
  modinfo nvidia >/dev/null 2>&1 || die "no nvidia module for $(uname -r): see dkms status"
}
cuda() {   # compiler, runtime and BLAS only; the installed driver is not touched
  [ -x "$CUDA_HOME/bin/nvcc" ] && return 0
  repo
  sudo apt-get -o DPkg::Lock::Timeout=900 install -y -q --no-upgrade --no-install-recommends "cuda-nvcc-$CUDA_PKG" "cuda-cudart-dev-$CUDA_PKG" "libcublas-dev-$CUDA_PKG"
}
driver() {
  # A Rust of the rig's own: nothing in ~/.cargo or ~/.rustup is used or changed.
  export RUSTUP_HOME=$WORK/rustup CARGO_HOME=$WORK/cargo PATH="$WORK/cargo/bin:$PATH"
  [ -x "$CARGO_HOME/bin/rustup" ] || curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --default-toolchain none --profile minimal
  [ -d "$SRC" ] || git clone -q https://github.com/nvdriver/nvdriver.git "$SRC"
  cd "$SRC"
  git cat-file -e "$NVDRIVER_REF^{commit}" 2>/dev/null || git fetch -q origin "$NVDRIVER_REF"
  git checkout -q "$NVDRIVER_REF"
  # A rig may need one fix on top of the tag; a tree that already has it is left alone.
  if [ -n "${NVDRIVER_PATCH:-}" ] && ! git apply --reverse --check "$ROOT/scripts/patches/$NVDRIVER_PATCH" 2>/dev/null; then
    git apply "$ROOT/scripts/patches/$NVDRIVER_PATCH"
  fi
  rustup toolchain install
  make -j"$JOBS" modules
  [ "$(modinfo -F vermagic kernel-open/nvidia_rs.ko | cut -d' ' -f1)" = "$(uname -r)" ] || die "nvidia_rs.ko was built for another kernel"
}
libs() {
  local f=NVIDIA-Linux-x86_64-$NV_LIBS.run l
  if [ ! -d "$RUNDIR" ]; then
    curl -fL --retry 3 -o "$WORK/$f" "https://download.nvidia.com/XFree86/Linux-x86_64/$NV_LIBS/$f"
    echo "$NV_RUN_SHA256  $WORK/$f" | sha256sum -c -
    sh "$WORK/$f" --extract-only --target "$RUNDIR"
  fi
  mkdir -p "$LIBDIR"
  for l in libcuda libnvidia-ml libnvidia-ptxjitcompiler libnvidia-nvvm libnvidia-gpucomp; do
    [ -e "$RUNDIR/$l.so.$NV_LIBS" ] || die "$l is missing from $RUNDIR"
    ln -sf "$RUNDIR/$l.so.$NV_LIBS" "$LIBDIR/$l.so.1"
  done
  ln -sf libcuda.so.1 "$LIBDIR/libcuda.so"; ln -sf libnvidia-ml.so.1 "$LIBDIR/libnvidia-ml.so"
  sudo install -D -m 644 "$RUNDIR/firmware/$GSP_FW" "/lib/firmware/nvidia/$NV_LIBS/$GSP_FW"
  [ "$ADA_BOOT_FILES" = 0 ] || ada
}
ada() {    # nvdriver's own installer step: bootloader, booter_load, booter_unload, scrubber; files already there are kept
  local o=$RUNDIR/kernel-open/nvidia/nv-kernel.o_binary g; g=$(gpu)
  [ -r "$o" ] || die "missing: $o"
  cd "$SRC"
  # shellcheck source=/dev/null
  . tools/stage_ad102_firmware.sh
  GSP_RM_OBJECT=$o stage_ad102_firmware /sys/bus/pci/devices /usr/src /lib/firmware "pci_target=$g runtime_engines=1 ga10x_gsp=1"
  ls -l /lib/firmware/nvidia/ad102/gsp/
}
llama() {
  if [ ! -x "$LLAMA_DIR/build/bin/llama-server" ] || [ ! -x "$LLAMA_DIR/build/bin/llama-bench" ]; then
    [ -x "$CUDA_HOME/bin/nvcc" ] || die "no CUDA toolkit at $CUDA_HOME; install one, or set CUDA_HOME"
    [ -d "$LLAMA_DIR" ] || git clone -q https://github.com/ggml-org/llama.cpp "$LLAMA_DIR"
    cd "$LLAMA_DIR"; git checkout -q "$LLAMA_REF"
    cmake -S . -B build -DGGML_CUDA=ON -DCMAKE_CUDA_COMPILER="$CUDA_HOME/bin/nvcc" -DCMAKE_CUDA_ARCHITECTURES="$CUDA_ARCH" -DGGML_NATIVE=ON -DCMAKE_BUILD_TYPE=Release
    cmake --build build -j"$JOBS" --target llama-server llama-bench     # never a bare -j: it is unlimited
  fi
  "$LLAMA_DIR/build/bin/llama-server" --version
}
fetch() { [ -f "$MODELS/$1" ] || curl -fL --retry 3 -C - -o "$MODELS/$1.part" "$2"; [ -f "$MODELS/$1" ] || mv "$MODELS/$1.part" "$MODELS/$1"; echo "$3  $MODELS/$1" | sha256sum -c -; }
models() { fetch "$MODEL_FILE" "$MODEL_URL" "$MODEL_SHA256"; fetch "$DRAFT_FILE" "$DRAFT_URL" "$DRAFT_SHA256"; }
[ $# -gt 0 ] || set -- deps stock cuda driver libs llama models
for s in "$@"; do case $s in deps|stock|cuda|driver|libs|llama|models) echo "== $s"; ( "$s" ) ;; *) die "unknown part: $s" ;; esac; done
