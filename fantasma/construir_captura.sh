#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 LPZ (NexoVR). Additional terms under GPL section 7: see NOTICE.md
# Compila o payload de gravacao: build/nexovr-capture.elf. Nao fala com o console.
set -euo pipefail
cd "$(dirname "$0")"

S="${PS5_PAYLOAD_SDK:-/opt/ps5-payload-sdk}"
if [ -n "${LLVM_BIN:-}" ]; then
    LLVM="$LLVM_BIN"
elif [ -x "/usr/lib/llvm-18/bin/clang" ]; then
    LLVM="/usr/lib/llvm-18/bin"
else
    LLVM="/c/Program Files/LLVM/bin"
fi

B=build/captura
mkdir -p "$B"

for f in main gv_capture_server gv_avcap; do
    "$LLVM/clang" --sysroot="$S" -target x86_64-sie-ps5 -fvisibility-nodllstorageclass=default -isysroot "$S" \
        -isystem "$S/target/include" -fno-stack-protector -fno-plt -femulated-tls -std=gnu11 -O2 -Wall \
        -Wno-unused-function -DGV_AVCAP_KERNEL_FW -c "captura/$f.c" -o "$B/$f.o"
done

# -lc antes do kernel: o dlopen tem de ser o do SDK; o do sistema nao acha as bibliotecas daqui
"$LLVM/ld.lld" -m elf_x86_64 -pie -T "$S/ldscripts/elf_x86_64.x" --eh-frame-hdr -z max-page-size=0x4000 \
    -mllvm -emulated-tls -L "$S/target/lib" -o build/nexovr-capture.elf "$S/target/lib/crt1.o" "$B"/*.o -lc \
    -lkernel_sys -lpthread -lSceLibcInternal -lSceNet --hash-style=gnu

"$LLVM/llvm-nm" -D -u build/nexovr-capture.elf | awk '{print $2}' | tr '\n' ' '; echo
ls -l build/nexovr-capture.elf