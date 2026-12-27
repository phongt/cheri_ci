SDK="$CHERI_ROOT/output/morello-sdk/bin"
CHERI_ALLIANCE_SDK="$CHERI_ROOT/output/cheri-alliance-sdk/bin"
SYSROOT="$CHERI_ROOT/output/cheri-alliance-sdk/linux/linux-morello-purecap"
TRIPLE=aarch64-linux-musl
ARCH_FLAGS="-mcpu=rainier -march=morello -mabi=purecap"
PATH="$SDK:$CHERI_ALLIANCE_SDK:$PATH"
