#!/bin/sh
set -eu

# Best-effort self-healing Wi-Fi watchdog for experimental AX210 (iwlmvm) AWDL coexistence.
# Prerequisites: iputils-ping (ping), iproute2 (ip), network-manager (nmcli), iw, systemd, kmod (modprobe).
# Configure overrides in /etc/default/um780-wifi-watchdog:
#   WATCHDOG_GATEWAY="192.0.2.1"
#   WATCHDOG_WIFI_DEV="wlp4s0"
#   WATCHDOG_WIFI_CONNECTION="MyWiFi_5G"
#   WATCHDOG_NMCLI_WAIT="15"
# Never deletes /var/lib/reims-vgpu-awdl-radio/cards or /sys/class/devcoredump/*.

FAIL_FILE="/run/um780-wifi-watchdog.fail_since"
RELOAD_FILE="/run/um780-wifi-watchdog.last_reload"
STATE_FILE="/run/um780-wifi-watchdog.target"

is_safe_uint() {
    case "$1" in
        0) return 0 ;;
        ''|0*|*[!0-9]*) return 1 ;;
    esac
    [ "${#1}" -le 18 ]
}

read_uint() {
    val=""
    if [ -f "$1" ]; then
        val="$(cat "$1" 2>/dev/null || true)"
    fi
    if is_safe_uint "$val"; then
        printf '%s\n' "$val"
    else
        printf '%s\n' "$2"
    fi
}

log_msg() {
    if command -v logger >/dev/null 2>&1; then
        logger -t um780-wifi-watchdog "$1" >/dev/null 2>&1 || true
    fi
}

for cmd in ping nmcli ip; do
    cmd_path="$(command -v "$cmd" 2>/dev/null || true)"
    if [ -z "$cmd_path" ] || [ ! -x "$cmd_path" ]; then
        log_msg "required executable '$cmd' missing or not executable; skipping check"
        exit 0
    fi
done

NMCLI_WAIT="${WATCHDOG_NMCLI_WAIT:-15}"
if ! is_safe_uint "$NMCLI_WAIT" || [ "$NMCLI_WAIT" -lt 1 ] || [ "$NMCLI_WAIT" -gt 60 ]; then
    NMCLI_WAIT=15
fi

REQ_GW="${WATCHDOG_GATEWAY:-}"
REQ_DEV="${WATCHDOG_WIFI_DEV:-}"
REQ_CON="${WATCHDOG_WIFI_CONNECTION:-}"
REQ_CON_KEY=""
if [ -n "$REQ_CON" ]; then
    REQ_CON_KEY="name:$REQ_CON"
fi

C_DEV=""
C_CON_KEY=""
C_GW=""
C_DRV=""

load_cache() {
    [ -f "$STATE_FILE" ] || return 0
    while IFS='=' read -r k v; do
        case "$k" in
            DEV) C_DEV="$v" ;;
            CON_KEY) C_CON_KEY="$v" ;;
            GW) C_GW="$v" ;;
            DRV) C_DRV="$v" ;;
        esac
    done < "$STATE_FILE"
}

save_cache() {
    tmp="${STATE_FILE}.tmp.$$"
    if {
        printf 'DEV=%s\n' "$DEV"
        printf 'CON_KEY=%s\n' "$CON_KEY"
        printf 'GW=%s\n' "$GW"
        printf 'DRV=%s\n' "$DRV"
    } > "$tmp"; then
        mv -f "$tmp" "$STATE_FILE"
    else
        rm -f "$tmp"
    fi
}

clear_cache_and_timer() {
    C_DEV=""
    C_CON_KEY=""
    C_GW=""
    C_DRV=""
    rm -f "$FAIL_FILE" "$STATE_FILE"
}

read_driver() {
    d="$1"
    if [ -n "$d" ] && [ -L "/sys/class/net/$d/device/driver" ]; then
        target="$(readlink -f "/sys/class/net/$d/device/driver" 2>/dev/null || true)"
        if [ -n "$target" ]; then
            basename "$target"
        fi
    fi
}

DEV=""
CON_KEY=""
GW=""
DRV=""
CONFLICT_ACTIVE=0

discover_target() {
    CONFLICT_ACTIVE=0
    LIVE_ACTIVE_MATCH=0

    # Invalidate cached state if explicit overrides conflict with it.
    if [ -n "$REQ_DEV" ] && [ -n "$C_DEV" ] && [ "$REQ_DEV" != "$C_DEV" ]; then
        clear_cache_and_timer
    fi
    if [ -n "$REQ_CON_KEY" ] && [ -n "$C_CON_KEY" ] && [ "$REQ_CON_KEY" != "$C_CON_KEY" ]; then
        clear_cache_and_timer
    fi
    if [ -z "$REQ_CON_KEY" ] && [ -n "$C_CON_KEY" ]; then
        case "$C_CON_KEY" in
            uuid:*) ;;
            *) clear_cache_and_timer ;;
        esac
    fi
    if [ -n "$REQ_GW" ] && [ -n "$C_GW" ] && [ "$REQ_GW" != "$C_GW" ]; then
        C_GW=""
        rm -f "$FAIL_FILE"
    fi

    LIVE_DEV=""
    LIVE_CON_KEY=""
    LIVE_GW=""
    LIVE_DRV=""

    if [ -z "$REQ_CON" ]; then
        ACTIVE_WIFI="$(nmcli -t -f UUID,TYPE,DEVICE connection show --active 2>/dev/null | awk -F: -v want="$REQ_DEV" '$2=="802-11-wireless" && ((want=="" && $3!="") || (want!="" && $3==want)) {print $1 "\t" $3; exit}' || true)"
        if [ -n "$ACTIVE_WIFI" ]; then
            live_uuid="$(printf '%s\n' "$ACTIVE_WIFI" | cut -f1)"
            live_dev="$(printf '%s\n' "$ACTIVE_WIFI" | cut -f2)"
            if [ -n "$live_uuid" ] && [ -n "$live_dev" ]; then
                LIVE_CON_KEY="uuid:$live_uuid"
                LIVE_DEV="$live_dev"
                LIVE_ACTIVE_MATCH=1
            fi
        fi
    else
        LIVE_CON_KEY="$REQ_CON_KEY"
        ACTIVE_REQ_DEV="$(nmcli -g GENERAL.DEVICES connection show "$REQ_CON" 2>/dev/null | awk 'NF && $1!="--" {print $1; exit}' || true)"
        if [ -n "$ACTIVE_REQ_DEV" ] && { [ -z "$REQ_DEV" ] || [ "$ACTIVE_REQ_DEV" = "$REQ_DEV" ]; }; then
            LIVE_DEV="$ACTIVE_REQ_DEV"
            LIVE_ACTIVE_MATCH=1
        fi
    fi

    if [ -n "$LIVE_DEV" ] && [ -n "$C_DEV" ] && [ "$LIVE_DEV" != "$C_DEV" ]; then
        clear_cache_and_timer
    fi
    if [ -n "$LIVE_CON_KEY" ] && [ -n "$C_CON_KEY" ] && [ "$LIVE_CON_KEY" != "$C_CON_KEY" ]; then
        clear_cache_and_timer
    fi

    if [ -n "$REQ_DEV" ]; then
        DEV="$REQ_DEV"
    else
        DEV="${LIVE_DEV:-$C_DEV}"
    fi

    if [ -n "$REQ_CON_KEY" ]; then
        CON_KEY="$REQ_CON_KEY"
    else
        CON_KEY="${LIVE_CON_KEY:-$C_CON_KEY}"
    fi

    # Do not combine an inactive named profile with another active profile on the same interface.
    if [ -n "$REQ_CON" ] && [ "$LIVE_ACTIVE_MATCH" -eq 0 ] && [ -n "$DEV" ]; then
        OTHER_UUID="$(nmcli -t -f UUID,TYPE,DEVICE connection show --active 2>/dev/null | awk -F: -v d="$DEV" '$3==d && $1!="" {print $1; exit}' || true)"
        if [ -n "$OTHER_UUID" ] && [ "$OTHER_UUID" != "$REQ_CON" ]; then
            CONFLICT_ACTIVE=1
            GW=""
            rm -f "$FAIL_FILE"
            return 0
        fi
    fi

    LIVE_DRV="$(read_driver "$DEV")"
    if [ -n "$LIVE_DRV" ]; then
        DRV="$LIVE_DRV"
    elif [ -n "$DEV" ] && [ "$DEV" = "$C_DEV" ]; then
        DRV="$C_DRV"
    else
        DRV=""
    fi

    if [ -n "$REQ_GW" ]; then
        GW="$REQ_GW"
    else
        if [ -n "$DEV" ] && [ "$LIVE_ACTIVE_MATCH" -eq 1 ]; then
            LIVE_GW="$(ip -4 route show default dev "$DEV" 2>/dev/null | awk '/via / {print $3; exit}' || true)"
        fi
        if [ -n "$LIVE_GW" ]; then
            if [ -n "$C_GW" ] && [ "$LIVE_GW" != "$C_GW" ]; then
                rm -f "$FAIL_FILE"
            fi
            GW="$LIVE_GW"
        elif [ -n "$DEV" ] && [ "$DEV" = "$C_DEV" ] && [ -n "$CON_KEY" ] && [ "$CON_KEY" = "$C_CON_KEY" ]; then
            GW="$C_GW"
        else
            GW=""
        fi
    fi

    C_DEV="$DEV"
    C_CON_KEY="$CON_KEY"
    C_GW="$GW"
    C_DRV="$DRV"
    if [ -n "$DEV$CON_KEY$GW" ]; then
        save_cache
    fi
}

probe_gateway() {
    rc=0
    if [ -n "$DEV" ]; then
        ping -I "$DEV" -c 1 -W 2 "$GW" >/dev/null 2>&1 || rc=$?
    else
        ping -c 1 -W 2 "$GW" >/dev/null 2>&1 || rc=$?
    fi
    if [ "$rc" -eq 126 ] || [ "$rc" -eq 127 ]; then
        log_msg "ping execution failed (exit $rc); skipping outage handling"
        exit 0
    fi
    return "$rc"
}

reconnect_wifi() {
    case "$CON_KEY" in
        name:*)
            prof="${CON_KEY#name:}"
            if [ -n "$DEV" ]; then
                nmcli --wait "$NMCLI_WAIT" con up "$prof" ifname "$DEV" >/dev/null 2>&1 || true
            else
                nmcli --wait "$NMCLI_WAIT" con up "$prof" >/dev/null 2>&1 || true
            fi
            ;;
        uuid:*)
            prof="${CON_KEY#uuid:}"
            if [ -n "$DEV" ]; then
                nmcli --wait "$NMCLI_WAIT" con up uuid "$prof" ifname "$DEV" >/dev/null 2>&1 || true
            else
                nmcli --wait "$NMCLI_WAIT" con up uuid "$prof" >/dev/null 2>&1 || true
            fi
            ;;
    esac
}

is_iwlwifi_eligible() {
    grep -q '^iwlmvm ' /proc/modules 2>/dev/null || return 1
    if [ -n "$DEV" ] && [ -L "/sys/class/net/$DEV/device/driver" ]; then
        case "$(read_driver "$DEV")" in
            iwlwifi) return 0 ;;
            *) return 1 ;;
        esac
    fi
    # Only allow disappearance fallback when this exact interface was previously verified as iwlwifi.
    [ "$DRV" = "iwlwifi" ]
}

load_cache
discover_target
if [ "$CONFLICT_ACTIVE" -eq 1 ]; then
    log_msg "interface $DEV is active on a different connection than $REQ_CON; skipping outage action"
    exit 0
fi

# Require a known gateway and Wi-Fi target before stopping AWDL or reloading modules.
if [ -z "$GW" ] || [ -z "$CON_KEY" ]; then
    rm -f "$FAIL_FILE"
    exit 0
fi

if probe_gateway; then
    rm -f "$FAIL_FILE"
    exit 0
fi

NOW="$(date +%s)"
if ! is_safe_uint "$NOW"; then
    log_msg "invalid clock reading; skipping outage check"
    exit 0
fi

if [ ! -f "$FAIL_FILE" ]; then
    printf '%s\n' "$NOW" > "$FAIL_FILE"
    exit 0
fi

SINCE="$(read_uint "$FAIL_FILE" "")"
if [ -z "$SINCE" ] || [ "$NOW" -lt "$SINCE" ]; then
    printf '%s\n' "$NOW" > "$FAIL_FILE"
    exit 0
fi

ELAPSED=$((NOW - SINCE))

if [ "$ELAPSED" -ge 30 ]; then
    log_msg "gateway $GW on ${DEV:-<auto>} unreachable for ${ELAPSED}s; stopping awdl-radio and reconnecting Wi-Fi"
    systemctl stop reims-vgpu-awdl-radio.socket reims-vgpu-awdl-radio.service >/dev/null 2>&1 || true
    if command -v iw >/dev/null 2>&1; then
        for iface in $(iw dev 2>/dev/null | awk '/Interface rvg-awdl/ {print $2}'); do
            iw dev "$iface" del >/dev/null 2>&1 || true
        done
    fi
    reconnect_wifi
    discover_target
    if [ "$CONFLICT_ACTIVE" -eq 1 ]; then
        log_msg "interface $DEV is active on a different connection than $REQ_CON; skipping outage action"
        exit 0
    fi
    if [ -n "$GW" ] && probe_gateway; then
        log_msg "gateway $GW on ${DEV:-<auto>} recovered after reconnecting Wi-Fi"
        rm -f "$FAIL_FILE"
        exit 0
    fi
    if [ ! -f "$FAIL_FILE" ]; then
        if [ -n "$GW" ] && [ -n "$CON_KEY" ]; then
            printf '%s\n' "$NOW" > "$FAIL_FILE"
        fi
        exit 0
    fi
    if [ -z "$GW" ] || [ -z "$CON_KEY" ]; then
        exit 0
    fi
fi

if [ "$ELAPSED" -ge 60 ]; then
    LAST_RELOAD="$(read_uint "$RELOAD_FILE" 0)"
    if [ "$NOW" -lt "$LAST_RELOAD" ]; then
        LAST_RELOAD=0
    fi
    if [ $((NOW - LAST_RELOAD)) -ge 60 ] && is_iwlwifi_eligible; then
        printf '%s\n' "$NOW" > "$RELOAD_FILE"
        log_msg "gateway $GW on ${DEV:-<auto>} still unreachable for ${ELAPSED}s; reloading iwlmvm"
        modprobe -r iwlmvm >/dev/null 2>&1 || true
        modprobe iwlmvm >/dev/null 2>&1 || true
        sleep 3
        reconnect_wifi
        discover_target
        if [ "$CONFLICT_ACTIVE" -eq 1 ]; then
            log_msg "interface $DEV is active on a different connection than $REQ_CON; skipping outage action"
            exit 0
        fi
        if [ -n "$GW" ] && probe_gateway; then
            log_msg "gateway $GW on ${DEV:-<auto>} recovered after reloading iwlmvm"
            rm -f "$FAIL_FILE"
            exit 0
        fi
    fi
fi
