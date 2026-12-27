#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 LPZ (NexoVR) and the authors credited below and in CREDITS.md. Additional terms: see NOTICE.md
# Compila o app de teste. Git Bash no Windows; o conversor roda no Ubuntu (WSL).
# So gera arquivos em fantasma/build: nao fala com o console.
# Receita do link: PS5VR app/scripts/build.sh (GPL-3.0).
set -euo pipefail
cd "$(dirname "$0")"
S="${PS5_PAYLOAD_SDK:-D:/LPZ/toolchain/ps5-payload-sdk}"
LLVM="${LLVM_BIN:-/c/Program Files/LLVM/bin}"
W() { MSYS_NO_PATHCONV=1 wsl -d Ubuntu-24.04 -- "$@"; }
B=build; mkdir -p $B/obj $B/stubs
COMUM=(-fvisibility-nodllstorageclass=default --sysroot="$S" -target x86_64-sie-ps5 -isysroot "$S" -isystem "$S/target/include"
       -fno-stack-protector -fno-plt -femulated-tls -ffunction-sections -fdata-sections -O2)
DEFS=(-DPS5VR_DEV_TOOLS=0 -DAPP_APP=1 -DENG_APP_MODULE=1 -DENG_AGC_DEVICE=1 -DENG_AGC_HAVE_VIDEO_PIPES=1 -DENG_TARGET_PS5=1
      -DPP_4K_PRODUCT_STAGE=4 -DAPP_VR=1)
INC=(-Isrc -Iengine/include -Iengine/media/include -Iengine/shaders/agc)
cc()  { "$LLVM/clang" "${COMUM[@]}" "$@"; }

echo "== compilando"
OBJS=()
for f in src/*.c engine/media/src/*.c; do
    o=$B/obj/$(basename "${f%.c}").o
    AV=(-w); case $f in src/app_vr.c|engine/*) ;; *) AV=(-Wall -Wextra -Wno-unreachable-code-generic-assoc) ;; esac
    cc -std=gnu11 "${AV[@]}" "${DEFS[@]}" "${INC[@]}" -c "$f" -o "$o"
    OBJS+=("$o")
done
for f in malloc_shim:nativo/runtime libc_ext:nativo/stubs; do
    cc -std=gnu11 -w -c "${f#*:}/${f%%:*}.c" -o "$B/obj/${f%%:*}.o"
done
"$LLVM/clang" -isystem "$S/target/include/c++/v1" "${COMUM[@]}" -x c++ -std=c++20 -fno-exceptions -fno-rtti -w \
    -c nativo/app_crt.cpp -o $B/obj/app_crt.o
RT=($B/obj/malloc_shim.o $B/obj/app_crt.o $B/obj/libc_ext.o)

echo "== ligando"
SO=("$S/target/lib/libkernel.so")
while IFS= read -r x; do [[ "$x" == */libkernel.so ]] || SO+=("$x"); done < <(LC_ALL=C ls -1 "$S"/target/lib/*.so | LC_ALL=C sort)
ligar() {
    "$LLVM/ld.lld" -m elf_x86_64 -pie -z max-page-size=0x4000 -mllvm -emulated-tls --hash-style=gnu -T nativo/ps5-pie.ld --eh-frame-hdr --wrap=socket --gc-sections \
        --version-script nativo/app-symbols.map --exclude-libs=ALL --error-limit=0 -e _start \
        -o $B/llvm-pie.elf "${RT[@]}" "${OBJS[@]}" "$@" --as-needed "${SO[@]}" \
        --start-group "$S/target/lib/libc.a" --end-group
}
echo 'int app_import_count(void){return 0;} const char *app_import_null(int i){(void)i;return 0;}' > $B/imp0.c
cc -w -c $B/imp0.c -o $B/obj/imp0.o
ligar $B/obj/imp0.o
# Tabela de tudo que o app importa: no console, o que faltar vira linha no log.
"$LLVM/llvm-nm" $B/llvm-pie.elf | awk '$1=="U"{print $2}' | sort -u > $B/importadas.txt
{ while read -r n; do echo "extern void $n(void);"; done < $B/importadas.txt
  echo 'static const void *const a[] = {'; sed 's/.*/(const void *)\&&,/' $B/importadas.txt; echo '};'
  echo 'static const char *const s[] = {'; sed 's/.*/"&",/' $B/importadas.txt; echo '};'
  echo 'int app_import_count(void){return sizeof s / sizeof *s;} const char *app_import_null(int i){const void *const volatile *v=a;return v[i]?0:s[i];}'
} > $B/imp1.c
cc -fno-builtin -fPIC -w -c $B/imp1.c -o $B/obj/imp1.o
ligar $B/obj/imp1.o

echo "== convertendo e assinando"
cat > $B/converter.sh <<'EOS'
set -e
S="$1"; T=build/ps5-native-tool
[ -x $T ] || g++ -std=c++20 -O2 nativo/native_app_builder.cpp nativo/self_container.cpp nativo/elf_object.cpp nativo/sce_module_writer.cpp -lz -o $T
$T link --in build/llvm-pie.elf --out build/eboot.elf --stub-dir "$S/target/lib" --module-sdk 0x02000009 --companion-sdk 0x08050001 --file-name eboot.elf
! grep -qa libkernel_web build/eboot.elf || { echo "ERRO: importa libkernel_web"; exit 1; }
$T self --sign --in build/eboot.elf --out build/eboot.bin --magic 0x1D3D154F
$T self --inspect --file build/eboot.bin
EOS
if command -v wsl >/dev/null 2>&1; then
    W sh -c "cd '$(W wslpath -a "$(pwd -W)")' && sh build/converter.sh '$(W wslpath -a "$S")'"
else
    sh $B/converter.sh "$S"
fi
APP=$B/app/PPSA97360; rm -rf "$B/app"; mkdir -p $APP/sce_sys $APP/sce_module
cp $B/eboot.bin $APP/; cp sce_sys/* $APP/sce_sys/; cp nativo/runtime/libc.prx $APP/sce_module/
echo "== pronto"; find $APP -type f -exec ls -l {} +
