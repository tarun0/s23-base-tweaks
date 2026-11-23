# Building the kernel modules

These are the upstream project's build scripts. They build `kiwi_v2.ko`, `wonder.ko`, `mhifix.ko` and
`bwfix.ko` against a **Samsung kernel tree** and a set of symbol CRCs. For the S23 Ultra port they
were run against `S918WVLU8GZIF`; `Module.symvers.base` and `extra.symvers` in this folder are that
build's CRCs.

**For an S911 build you must regenerate the CRCs from your own phone's modules** before the result can
load; otherwise modpost records the S918 CRCs and `insmod` refuses every imported symbol. See
`AGENTS.md` → “Building S911-native modules” for the exact steps. Short version:

```sh
# on a computer, with the phone connected and rooted
mkdir -p mods && adb pull /vendor_dlkm/lib/modules mods/v && adb pull /system_dlkm/lib/modules mods/s
python3 -I ../tools/symvers.py Module.symvers.stock mods/v/*.ko mods/s/*/*.ko
awk -F'\t' 'NR==FNR{w[$2]=1; next} !($2 in w)' extra.symvers Module.symvers.stock > Module.symvers.base
# then build, and verify the result on the phone with: tweaks.sh airdrop-check
```

Relevant files:

| File | What it does |
|---|---|
| `Dockerfile`, `Dockerfile.cc16` | build images (Debian tools; clang-16 for the CFI type check) |
| `prep-vendor-tree.sh` | merges Samsung's vendor-module config and runs `modules_prepare`; sets `UTS_RELEASE` |
| `build-kiwi.sh`, `build-wonder.sh` | the S24 driver and Google's virtual Wi-Fi driver |
| `build-mhifix.sh`, `build-bwfix.sh` | the two cnss2/MHI fix-ups |
| `cc16wrap.sh` | CFI function-type checker across the cnss2 boundary; **a mismatch panics the phone** |
| `s23.config` | the reference phone's kernel config, kept for diffing |
