#!/usr/bin/env bash
# s23-us-tweaks installer. Runs on your computer (macOS or Linux) from this checkout, with the phone
# on USB:   ./install.sh
# It asks which tweaks you want, copies device/ to the phone and applies them. Everything it does on
# the phone is undone by a reboot. Run it again after each reboot (it offers your last picks).
#
# Automatic apply on reboot is NOT turned on by default: this port is new on the S23, and a boot-time
# apply should only happen once you have seen a manual apply work.
set -euo pipefail
main() {
  ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  PHONE_DIR=/data/adb/s23us               # state (and the code, when the module isn't installed)
  MODULE_DIR=/data/adb/modules/s23_us_tweaks
  [ -f "$ROOT/device/tweaks.sh" ] || { echo "run this from the repository checkout (device/tweaks.sh missing)" >&2; exit 1; }

  say()  { printf '\033[1m%s\033[0m\n' "$*"; }
  info() { printf '  %s\n' "$*"; }
  die()  { printf '\033[31mError:\033[0m %s\n' "$*" >&2; exit 1; }
  # A closed input (EOF) must not count as Enter, which means "all tweaks" and "yes"
  ask()  { local a; read -r -p "$1" a </dev/tty || die "no answer (input closed)"; printf '%s' "$a"; }

  command -v adb >/dev/null || die "adb not found. Install Android platform-tools: https://developer.android.com/tools/releases/platform-tools"
  [ -r /dev/tty ] || die "needs an interactive terminal (it asks questions)"

  # ---- pick the phone ----
  devs=(); while read -r d; do devs+=("$d"); done < <(adb devices </dev/null | awk 'NR>1 && $2=="device" {print $1}')
  [ ${#devs[@]} -gt 0 ] || die "no phone found. Plug it in over USB, enable USB debugging and accept the prompt on the phone."
  if [ ${#devs[@]} -gt 1 ]; then
    say "Several devices are connected:"; for i in "${!devs[@]}"; do info "$((i+1))) ${devs[$i]}"; done
    n=$(ask "Which one? "); [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] && [ "$n" -le ${#devs[@]} ] || die "no device picked"
    SERIAL=${devs[$((n-1))]}
  else SERIAL=${devs[0]}; fi
  a() { adb -s "$SERIAL" "$@" </dev/null; }
  sh_() { a shell "$@" | tr -d '\r'; }

  model=$(sh_ getprop ro.product.model); build=$(sh_ getprop ro.build.PDA); csc=$(sh_ getprop ro.csc.sales_code)
  kernel=$(sh_ uname -r); android=$(sh_ getprop ro.build.version.release)
  say "Phone: $model, firmware $build ($csc), Android $android"
  case "$model" in SM-S911*) ;; *) die "this port is for the Galaxy S23 (SM-S911*, e.g. SM-S911U1), not $model" ;; esac

  # ---- root ----
  root_ok() { [ "$(sh_ 'su -c id -u' 2>/dev/null)" = 0 ]; }
  if ! root_ok; then
    info "No root for adb yet. Restarting adb on the phone (a shell started before KernelSU never gets root)..."
    a usb >/dev/null 2>&1 || true; sleep 3; a wait-for-device; sleep 2
  fi
  root_ok || die "no root. On the phone: open DFRoot and tap LAUNCH ROOT, then in KernelSU > Superuser allow Shell. Then run this again. See README.md > Before you start."

  # ---- what can this phone take? ----
  gms=$(sh_ 'dumpsys package com.google.android.gms | grep -m1 versionCode' | grep -oE 'versionCode=[0-9]+' | cut -d= -f2)
  gki=$(sed -n 's/^AIRDROP_GKI=\([^ #]*\).*/\1/p' "$ROOT/device/tweaks.sh" | head -n 1)
  can_airdrop=1; can_wifi7=0; why_airdrop=""
  if [ -n "$(sh_ 'ls /vendor_dlkm/lib/modules/qca_cld3_kiwi_v2.ko 2>/dev/null')" ]; then
    # driver-swap path (S918 builds): the S24 kiwi modules must fit this kernel
    can_wifi7=$can_airdrop
    case "$kernel" in "$gki"*) ;; *) can_airdrop=0; why_airdrop="needs the $gki kernel family (this phone runs $kernel)" ;; esac
    [ $can_airdrop = 1 ] && [ -z "$(sh_ 'ls -d /vendor/firmware/kiwi 2>/dev/null')" ] &&
      { can_airdrop=0; why_airdrop="needs /vendor/firmware/kiwi"; }
    [ "${gms:-0}" -ge 261125000 ] || [ $can_airdrop = 0 ] || { can_airdrop=0; why_airdrop="needs Google Play services 26.11 or newer"; }
    [ $can_airdrop = 1 ] || can_wifi7=0
  else
    # Mosey-only path (S23 base, qca6490): Quick Share's AirDrop UI + the Mosey app on the stock stack
    can_wifi7=0
    [ "$(sh_ 'grep -q IMoseyService /system_ext/etc/selinux/system_ext_service_contexts 2>/dev/null && echo yes')" = yes ] ||
      { can_airdrop=0; why_airdrop="this firmware has no Mosey SELinux policy"; }
    [ "${gms:-0}" -ge 261825000 ] || [ $can_airdrop = 0 ] || { can_airdrop=0; why_airdrop="needs Google Play services 26.18.25 or newer"; }
  fi
  can_lc=1; why_lc=""
  free_kb=$(sh_ "df -k /data | tail -n 1" | awk '{print $4}')
  lc_have=$(sh_ "dumpsys package com.samsung.android.offline.languagemodel 2>/dev/null | grep -m1 -oE 'versionCode=4[0-9]{8}'")
  [ -z "$lc_have" ] && [ "${free_kb:-0}" -lt 7340032 ] && { can_lc=0; why_lc="needs about 7 GB free on the phone for its 3.1 GB download"; }

  ids=(airdrop wifi7 hotspot6g
       logvideo camextras camerahdr hdr2023 autoframe tenbit
       display colortone vulkan
       galaxyai audioeraser settingssearch callscreen bargein
       battery features
       callrec india)
  cat=(A A A  B B B B B B  C C C  D D D D D  E E  F F)
  cats=(A B C D E F)
  catname=("Connectivity" "Camera" "Display and graphics" "Galaxy AI and Samsung apps" "Battery and settings" "Carrier (not available in this port yet)")
  desc=("AirDrop: Quick Share > Share with Apple devices (Google's Mosey; on the S23 base it runs on the stock Wi-Fi stack; 20 MB download)"
        "Wi-Fi 7 multi-link (MLO) with Wi-Fi 7 routers: S24 wpa_supplicant + driver MLO settings (adds AirDrop)"
        "6 GHz hotspot: Mobile Hotspot > Band offers 6 GHz (Wi-Fi 6E, 160 MHz)"
        "Log video: Log recording in Camera > Pro video"
        "Camera extras: Director's view (front + back at once) and Super steady horizontal lock"
        "Camera HDR processing: puts back the multi-frame and low-light HDR steps One UI 9 removed (S23 Ultra libraries; untested on the S23)"
        "2023 ArcSoft HDR: the One UI 6 HDR engines instead of today's (S23 Ultra libraries; untested; pick by number)"
        "4K auto framing: the S24's UHD auto framing in video (reported to make the camera fail; pick by number)"
        "Front-camera 10-bit: apps can record 10-bit HDR (HLG10) video with the selfie cameras (patches a copy of the camera driver)"
        "Lock screen wallpaper on Always On Display"
        "Adaptive color tone: needs a patched copy of this build's Settings app; none for an S911 build yet"
        "Vulkan rendering: apps draw with Vulkan instead of OpenGL"
        "Galaxy AI apps: the S24's Now Brief, Creative Studio and Call Assist (219 MB download; untested)"
        "Audio Eraser: remove wind, noise, music or voices from videos in Gallery (34 MB download)"
        "Settings search: the S24's new Settings search bar; natural-language answers stay off (10 MB download)"
        "Call screening: installs Samsung Language Core; screening and voice messages work, the AI summary doesn't (persistent; 3.1 GB download)"
        "Bixby barge-in: talk over Bixby while it answers (untested)"
        "Battery health page: Settings > Battery > Battery information shows health and cycles"
        "Extra settings: Auto power on/off schedule, louder VoIP calls"
        "Call recording: needs carrier files made from this phone's firmware (none bundled)"
        "India carrier config: needs the Indian carrier files (none bundled)")
  avail=($can_airdrop $can_wifi7 1  1 1 1 1 1 1  1 0 1  1 1 1 $can_lc 1  1 1  0 0)
  why=("$why_airdrop" "$why_airdrop" ""  "" "" "" "" "" ""  "" "no S911 build has been patched for this yet" ""  "" "" "" "$why_lc" ""  "" ""  "this port has no carrier files yet" "this port has no carrier files yet")

  # With the KernelSU module installed (and active), drive its copy instead of installing a second one
  TW=$PHONE_DIR/tweaks.sh; use_module=0
  if [ "$(sh_ "su -c '[ -f $MODULE_DIR/tweaks.sh ] && [ ! -e $MODULE_DIR/remove ] && [ ! -e $MODULE_DIR/disable ] && echo yes'")" = yes ]; then
    TW=$MODULE_DIR/tweaks.sh; use_module=1
    info "The S23 US Tweaks KernelSU module is installed; using it (no copy needed)."
  fi
  last=$(sh_ "su -c 'cat $PHONE_DIR/choices 2>/dev/null'" || true)
  picked=""
  if [ -n "$last" ]; then
    r=$(ask "Apply your last picks again ($last)? [Y/n] "); [[ "$r" =~ ^[Nn] ]] || picked=$last
  fi
  if [ -z "$picked" ]; then
    say "Which tweaks do you want?"
    for c in "${!cats[@]}"; do
      say "  ${cats[$c]}) ${catname[$c]}"
      for i in "${!ids[@]}"; do
        [ "${cat[$i]}" = "${cats[$c]}" ] || continue
        if [ "${avail[$i]}" = 1 ]; then info "  $((i+1))) ${desc[$i]}"; else info "  $((i+1))) (unavailable: ${why[$i]}) ${desc[$i]}"; fi
      done
    done
    info "Pick whole categories by letter and single tweaks by number, e.g. \"A B 16\"."
    r=$(ask "Letters/numbers separated by spaces, Enter for all available: ")
    add() { case " $picked " in *" $1 "*) ;; *) picked="$picked $1" ;; esac; }
    if [ -z "$r" ]; then
      for i in "${!ids[@]}"; do [ "${avail[$i]}" = 1 ] && [ "${ids[$i]}" != autoframe ] && [ "${ids[$i]}" != hdr2023 ] && add "${ids[$i]}"; done
    fi
    for n in $r; do
      n=$(printf '%s' "$n" | tr '[:lower:]' '[:upper:]')
      if [[ "$n" =~ ^[A-F]$ ]]; then
        for i in "${!ids[@]}"; do
          [ "${cat[$i]}" = "$n" ] && [ "${avail[$i]}" = 1 ] && [ "${ids[$i]}" != autoframe ] && [ "${ids[$i]}" != hdr2023 ] && add "${ids[$i]}"
        done
        continue
      fi
      [[ "$n" =~ ^[1-9][0-9]?$ ]] && [ "$n" -le ${#ids[@]} ] || die "not an option: $n"
      i=$((n-1)); [ "${avail[$i]}" = 1 ] || die "${ids[$i]} is unavailable on this phone: ${why[$i]}"
      add "${ids[$i]}"
    done
    case " $picked " in *" wifi7 "*) case " $picked " in *" airdrop "*) ;; *) info "wifi7 runs on the AirDrop Wi-Fi driver, so airdrop is added too."; picked="airdrop $picked" ;; esac ;; esac
    picked=$(echo $picked)
  fi
  [ -n "$picked" ] || die "nothing picked"
  say "Applying: $picked"
  if [ -z "$(a shell "su -c 'ls /vendor_dlkm/lib/modules/qca_cld3_kiwi_v2.ko 2>/dev/null'" </dev/null)" ]; then
    case " $picked " in *" airdrop "*) info "AirDrop is Mosey-only on this phone: it uses the stock Wi-Fi stack, so Wi-Fi stays up. The framework restarts once (below)." ;; esac
  else
    case " $picked " in *" airdrop "*) info "Wi-Fi (and the hotspot) drop for ~30 s while the driver is swapped. AirDrop's modules are checked against this kernel first; if they don't match, AirDrop is skipped and the rest still applies." ;; esac
  fi
  case " $picked " in *" callscreen "*) info "Call screening installs Samsung Language Core as a normal app; unlike the rest, a reboot doesn't remove it." ;; esac
  case " $picked " in *" airdrop "*|*" wifi7 "*|*" camerahdr "*|*" hdr2023 "*|*" audioeraser "*|*" colortone "*|*" galaxyai "*|*" settingssearch "*|*" callscreen "*) info "The phone downloads the files of the tweaks that need them from GitHub first (needs internet; Wi-Fi recommended)." ;; esac
  info "The screen goes black for ~30 s while Android restarts its framework. Don't unplug the phone."
  r=$(ask "Continue? [Y/n] "); [[ "$r" =~ ^[Nn] ]] && exit 0
  say "Auto apply on reboot is OFF by default."
  info "At each boot DFRoot brings root back; with auto apply on, the tweaks then re-apply by themselves."
  info "Only turn it on after you have seen this manual apply work."
  r=$(ask "Turn on auto apply on reboot? [y/N] "); [[ "$r" =~ ^[Yy] ]] && auto=on || auto=off

  # ---- push and run ----
  if [ $use_module = 0 ]; then
    say "Copying to the phone..."
    a shell "su -c 'mkdir -p $PHONE_DIR'"
    a push "$ROOT/device/." /data/local/tmp/s23us_new >/dev/null
    a shell "su -c 'cp -r /data/local/tmp/s23us_new/. $PHONE_DIR/ && rm -rf /data/local/tmp/s23us_new && chmod 755 $PHONE_DIR/tweaks.sh $PHONE_DIR/kocrc.sh'"
  fi
  # Development: S23US_PAYLOADS=<folder of release files> pushes local copies instead of downloading
  if [ -n "${S23US_PAYLOADS:-}" ]; then
    a shell "su -c 'mkdir -p $PHONE_DIR/dl'"
    for f in "$S23US_PAYLOADS"/*.tar*; do
      [ -f "$f" ] || continue
      a push "$f" /data/local/tmp/ >/dev/null && a shell "su -c 'mv /data/local/tmp/$(basename "$f") $PHONE_DIR/dl/'"
    done
  fi
  a shell "su -c 'sh $TW start \"$picked\"'" >/dev/null

  say "Applying (2-3 minutes; longer when it downloads)..."
  shown=0; end=$((SECONDS + 420)); case " $picked " in *" galaxyai "*|*" audioeraser "*|*" camerahdr "*|*" hdr2023 "*|*" settingssearch "*|*" airdrop "*) end=$((end + 900)) ;; esac
  case " $picked " in *" callscreen "*) end=$((end + 2700)) ;; esac
  while [ $SECONDS -lt $end ]; do
    sleep 3
    out=$(a shell "su -c 'cat $PHONE_DIR/tweaks.log'" 2>/dev/null | tr -d '\r') || continue
    n=$(printf '%s\n' "$out" | grep -c . || true)
    [ "$n" -gt "$shown" ] && { printf '%s\n' "$out" | tail -n +$((shown+1)) | sed 's/^[0-9.]* /  /'; shown=$n; }
    case "$out" in *DONE*) break ;; *FAILED*) die "see the line above. Rebooting the phone undoes everything." ;; esac
  done
  case "${out:-}" in *DONE*) ;; *) die "timed out; check $PHONE_DIR/tweaks.log on the phone" ;; esac

  say "Done."
  a shell "su -c 'sh $TW autostart $auto'" | tr -d '\r' | sed 's/^/  /'
  case " $picked " in *" airdrop "*)
    info "AirDrop: on the Apple device set AirDrop to 'Everyone for 10 minutes'. On the S23 share something with"
    info "Quick Share and pick 'Share with Apple devices'. If nothing shows up, run:"
    info "  adb shell su -c 'am force-stop com.google.android.gms'   then open Quick Share again." ;; esac
  case " $picked " in *" battery "*) info "Battery: Settings > Battery > Battery information." ;; esac
  case " $picked " in *" wifi7 "*) info "Wi-Fi 7: needs a Wi-Fi 7 router with MLO on. Settings > Wi-Fi > (network) shows Wi-Fi 7." ;; esac
  case " $picked " in *" hotspot6g "*) info "6 GHz hotspot: Settings > Connections > Mobile Hotspot > Band > 6 GHz (security must be WPA3)." ;; esac
  if [ "$auto" = off ]; then
    info "All of this lasts until the next reboot. Run this again after a reboot (it offers your last picks),"
    info "or turn on auto apply on the module page once you are happy with it."
  else
    info "Auto apply is on: after each boot the tweaks re-apply about a minute later (the screen goes black once)."
    info "To stop it: run this again and answer n, or open the module page."
  fi
}
main "$@"
