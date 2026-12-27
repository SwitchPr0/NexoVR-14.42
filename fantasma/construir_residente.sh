#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 LPZ (NexoVR). Additional terms under GPL section 7: see NOTICE.md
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

run_py() {
    if command -v wsl >/dev/null 2>&1 && wsl -d Ubuntu-24.04 true >/dev/null 2>&1; then
        local win_pwd wsl_pwd
        win_pwd="$(pwd -W)"
        wsl_pwd="$(MSYS_NO_PATHCONV=1 wsl -d Ubuntu-24.04 -- wslpath -a "$win_pwd")"
        MSYS_NO_PATHCONV=1 wsl -d Ubuntu-24.04 -- sh -c "cd '$wsl_pwd' && python3 -I '$1'"
    else
        python3 -I "$1"
    fi
}

B=build/modulo
mkdir -p "$B"
COMUM=(--sysroot="$S" -target x86_64-sie-ps5 -isysroot "$S" -isystem "$S/target/include" -std=gnu11 -O2 -DFAN_FRAME_US_PADRAO=11111u
       -fno-stack-protector -fno-plt -Wall -Wextra -Wno-unreachable-code-generic-assoc)

python3 -I modulo/gerar_nids.py
run_py modulo/gerar_espelho.py
run_py modulo/gerar_espelho_tv.py

OBJ=()
for f in modulo/mini modulo/modulo modulo/espelho src/fantasma src/cabeca src/cabeca_rede; do
    o="$B/$(basename "$f").o"
    OBJ+=("$o")
    "$LLVM/clang" "${COMUM[@]}" -fPIC -ffreestanding -fno-builtin -mno-red-zone -fvisibility=hidden \
        -fvisibility-nodllstorageclass=hidden -DCAB_SEM_ARQUIVO ${MEDIR_COD:+-DFAN_MEDIR_CODIFICADOR} ${TV120:+-DFAN_TV120} ${LOUSA2:+-DFAN_LOUSA2} -c "$f.c" -o "$o"
done

if [ -n "${MEDIR_COD:-}" ]; then
    "$LLVM/clang" "${COMUM[@]}" -fPIC -ffreestanding -fno-builtin -mno-red-zone -fvisibility=hidden \
        -fvisibility-nodllstorageclass=hidden -msse2 -DNDEBUG -DH264E_MAX_THREADS=4 -DH264E_SVC_API=0 \
        -D__BYTE_ORDER=1234 -D__BIG_ENDIAN=4321 -w \
        -c modulo/codificar.c -o "$B/codificar.o"
    OBJ+=("$B/codificar.o")
    "$LLVM/clang" "${COMUM[@]}" -fPIC -ffreestanding -fno-builtin -mno-red-zone -fvisibility=hidden \
        -fvisibility-nodllstorageclass=hidden -msse2 -c modulo/chip.c -o "$B/chip.o"
    OBJ+=("$B/chip.o")
fi

"$LLVM/ld.lld" -m elf_x86_64 -pie --no-dynamic-linker -z max-page-size=0x4000 -z separate-code -z norelro \
    -z noexecstack -e 0 -o "$B/modulo.elf" "${OBJ[@]}"
! "$LLVM/llvm-nm" -u "$B/modulo.elf" | grep . || { echo "ERRO: sobrou simbolo de fora"; exit 1; }
:

[ -f residente/main.c ] || exit 0
bash construir_captura.sh > /dev/null
bash construir_vr1.sh > /dev/null
for f in main pt vr1 biblioteca cabo cabo_chave cabo_ps5; do
    "$LLVM/clang" "${COMUM[@]}" -fvisibility-nodllstorageclass=default -femulated-tls ${TV120:+-DFAN_TV120} -c "residente/$f.c" -o "$B/res_$f.o"
done
"$LLVM/ld.lld" -m elf_x86_64 -pie -T "$S/ldscripts/elf_x86_64.x" --eh-frame-hdr -z max-page-size=0x4000 \
    -mllvm -emulated-tls -L "$S/target/lib" -o build/NexoVR-PS5.elf "$S/target/lib/crt1.o" "$B"/res_main.o "$B"/res_pt.o "$B"/res_vr1.o "$B"/res_biblioteca.o "$B"/res_cabo.o "$B"/res_cabo_chave.o "$B"/res_cabo_ps5.o \
    -lc -lkernel_sys -lSceLibcInternal -lSceNet --hash-style=gnu
"$LLVM/llvm-nm" -D -u build/NexoVR-PS5.elf | awk '{print $2}' | tr '\n' ' '; echo
ls -l "$B/modulo.elf" build/NexoVR-PS5.elf