#!/bin/sh
# Safe PVE host power tuning for Minisforum UM780 XTX (Ryzen 7 7840HS / Radeon 780M).
# Sets EPP=balance_power, keeps amdgpu DPM auto, enables audio power_save, and tunes dirty writeback.
for f in /sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference; do
  [ -w "$f" ] && printf 'balance_power\n' > "$f" 2>/dev/null || true
done
for f in /sys/class/drm/card*/device/power_dpm_force_performance_level; do
  [ -w "$f" ] && printf 'auto\n' > "$f" 2>/dev/null || true
done
[ -w /sys/module/snd_hda_intel/parameters/power_save ] && printf '1\n' > /sys/module/snd_hda_intel/parameters/power_save 2>/dev/null || true
sysctl -q -w vm.dirty_writeback_centisecs=1500 || true
