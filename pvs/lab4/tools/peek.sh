#!/bin/sh
# Чтение памяти работающего стенда без остановки ядра.
#
#   sh tools/peek.sh <адрес 0x... | имя глобальной переменной> <число 32-битных слов>
#
# Печатает строку "MEM: слово слово ...". Имя переменной ищется в fw/build/lab4.elf
# (nm), поэтому прошивка на стенде должна совпадать с собранной.
# OpenOCD подключается с connect_deassert_srst - сброс не выдаётся, программа идёт дальше.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

TC="/c/Program Files (x86)/Arm GNU Toolchain arm-none-eabi/14.2 rel1/bin"
OOCD="/c/Users/verdi/AppData/Local/Microsoft/WinGet/Packages/xpack-dev-tools.openocd-xpack_Microsoft.Winget.Source_8wekyb3d8bbwe/xpack-openocd-0.12.0-7"

ADDR=$1
case "$ADDR" in
    0x*|0X*) ;;
    *) ADDR=0x$("$TC/arm-none-eabi-nm.exe" fw/build/lab4.elf | awk -v s="$1" '$3 == s { print $1 }')
       [ "$ADDR" != "0x" ] || { echo "символ $1 не найден" >&2; exit 1; } ;;
esac

"$OOCD/bin/openocd.exe" -s fw/openocd -s "$OOCD/openocd/scripts" -f "SDK1_1_M FTDBG.cfg" \
    -c "reset_config srst_only srst_nogate connect_deassert_srst" -c "init" \
    -c "echo \"MEM: [read_memory $ADDR 32 $2]\"" -c "shutdown" 2>&1 | grep "^MEM:"
