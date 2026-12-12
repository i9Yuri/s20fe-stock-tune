#!/system/bin/sh
# Modo Super Economia de Bateria (S20 FE 5G / Snapdragon 865 / One UI 5.1)
# Mantem o aparelho usavel e preserva reproducao de musica com tela desligada.

MODDIR=${MODDIR:-${0%/*}}
SYS_ROOT=${SYS_ROOT:-}
STATE_FILE="$MODDIR/super_eco.state"
BACKUP_FILE="$MODDIR/super_eco.backup"
LOGFILE="$MODDIR/optimizer.log"

log_eco() {
    echo "[$(date "+%Y-%m-%d %H:%M:%S")] [SUPER-ECO] $1" >> "$LOGFILE"
}

get_status() {
    if [ -f "$STATE_FILE" ]; then
        cat "$STATE_FILE" 2>/dev/null
    else
        echo "0"
    fi
}

save_backup() {
    # Nao sobrescreve backup se ja estiver ativo
    [ -f "$BACKUP_FILE" ] && return 0

    cat << EOF > "$BACKUP_FILE"
PREV_MAX_P0=$(cat "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq" 2>/dev/null || echo "1804800")
PREV_MAX_P4=$(cat "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq" 2>/dev/null || echo "2419200")
PREV_MAX_P7=$(cat "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq" 2>/dev/null || echo "2841600")
PREV_GPU_MAX=$(cat "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/max_gpuclk" 2>/dev/null || echo "587000000")
PREV_MIN_RR=$(settings get system min_refresh_rate 2>/dev/null || echo "null")
PREV_PEAK_RR=$(settings get system peak_refresh_rate 2>/dev/null || echo "null")
PREV_RR_MODE=$(settings get secure refresh_rate_mode 2>/dev/null || echo "2")
PREV_AOD=$(settings get secure aod_mode 2>/dev/null || echo "null")
EOF
}

apply_hw_limits() {
    # CPU: Contem pico do Prime (cpu7) e limita Big/Little mantendo fluidez a 60Hz
    echo 1516800 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq" 2>/dev/null
    echo 1478400 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq" 2>/dev/null
    echo 1382400 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq" 2>/dev/null

    # Schedutil: sobe devagar (10ms), desce rapido (1ms)
    for cpu in 0 1 2 3 4 5 6 7; do
        echo 10000 > "$SYS_ROOT/sys/devices/system/cpu/cpu$cpu/cpufreq/schedutil/up_rate_limit_us" 2>/dev/null
        echo 1000 > "$SYS_ROOT/sys/devices/system/cpu/cpu$cpu/cpufreq/schedutil/down_rate_limit_us" 2>/dev/null
    done

    echo 0 > "$SYS_ROOT/dev/stune/top-app/schedtune.boost" 2>/dev/null
    echo 0 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/schedutil/rtg_boost_freq" 2>/dev/null
    echo 0 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/schedutil/rtg_boost_freq" 2>/dev/null
    echo 0-5 > "$SYS_ROOT/dev/cpuset/foreground/cpus" 2>/dev/null
    echo 0-2 > "$SYS_ROOT/dev/cpuset/background/cpus" 2>/dev/null

    # GPU Adreno 650: teto 400MHz e libera barramento/clock para dormir entre quadros
    echo 400000000 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/max_gpuclk" 2>/dev/null
    echo 50 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/idle_timer" 2>/dev/null
    echo 0 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_bus_on" 2>/dev/null
    echo 0 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_rail_on" 2>/dev/null
    echo 0 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_clk_on" 2>/dev/null

    # Input Booster suave
    if [ -d "$SYS_ROOT/sys/class/input_booster/touch" ]; then
        echo "100 1056000 0 0 0" > "$SYS_ROOT/sys/class/input_booster/touch/head" 2>/dev/null
        echo "200 710400 0 0 0" > "$SYS_ROOT/sys/class/input_booster/touch/tail" 2>/dev/null
    fi

    # Kernel VM / Scheduler overhead
    echo 1500 > "$SYS_ROOT/proc/sys/vm/dirty_writeback_centisecs" 2>/dev/null
    echo 0 > "$SYS_ROOT/proc/sys/kernel/sched_schedstats" 2>/dev/null
}

set_eco_dim() {
    local tile_uid
    tile_uid=$(cmd package list packages -U --user 0 com.antigravity.supereco |
        awk '$1 == "package:com.antigravity.supereco" { sub(/^uid:/, "", $2); print $2 }')
    case "$tile_uid" in
        ''|*[!0-9]*) return ;;
    esac
    cmd wallpaper dim-with-uid "$tile_uid" "$1" >/dev/null 2>&1 ||
        log_eco "Falha ao ajustar o escurecimento do wallpaper."
}

enable_super_eco() {
    save_backup
    apply_hw_limits

    # Tela 60Hz & AOD desligado (One UI 5.1 usa refresh_rate_mode=0 para 60Hz, 2 para 120Hz)
    settings put secure refresh_rate_mode 0 2>/dev/null
    settings put system min_refresh_rate 60.0 2>/dev/null
    settings put system peak_refresh_rate 60.0 2>/dev/null
    settings put secure aod_mode 0 2>/dev/null

    set_eco_dim 0.85

    echo "1" > "$STATE_FILE"
    resetprop s20fe.super_eco 1 2>/dev/null
    log_eco "ATIVADO (60Hz, CPU/GPU contidas, AOD/scans background off, audio preservado)."
}

disable_super_eco() {
    if [ -f "$BACKUP_FILE" ]; then
        . "$BACKUP_FILE"
    fi

    # Restaura CPU & Schedutil v4.1
    echo "${PREV_MAX_P0:-1804800}" > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq" 2>/dev/null
    echo "${PREV_MAX_P4:-2419200}" > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq" 2>/dev/null
    echo "${PREV_MAX_P7:-2841600}" > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq" 2>/dev/null

    for cpu in 0 1 2 3 4 5 6 7; do
        echo 500 > "$SYS_ROOT/sys/devices/system/cpu/cpu$cpu/cpufreq/schedutil/up_rate_limit_us" 2>/dev/null
        echo 10000 > "$SYS_ROOT/sys/devices/system/cpu/cpu$cpu/cpufreq/schedutil/down_rate_limit_us" 2>/dev/null
    done

    echo 10 > "$SYS_ROOT/dev/stune/top-app/schedtune.boost" 2>/dev/null
    echo 1478400 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/schedutil/rtg_boost_freq" 2>/dev/null
    echo 1555200 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/schedutil/rtg_boost_freq" 2>/dev/null
    echo 0-6 > "$SYS_ROOT/dev/cpuset/foreground/cpus" 2>/dev/null
    echo 0-3 > "$SYS_ROOT/dev/cpuset/background/cpus" 2>/dev/null

    # Restaura GPU Adreno 650 (libera rail/bus/clock em repouso, mantem idle_timer=80ms)
    echo "${PREV_GPU_MAX:-587000000}" > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/max_gpuclk" 2>/dev/null
    echo 80 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/idle_timer" 2>/dev/null
    echo 0 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_bus_on" 2>/dev/null
    echo 0 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_rail_on" 2>/dev/null
    echo 0 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_clk_on" 2>/dev/null

    # Restaura Input Booster v4.1
    if [ -d "$SYS_ROOT/sys/class/input_booster/touch" ]; then
        echo "200 1804800 1017 2 5" > "$SYS_ROOT/sys/class/input_booster/touch/head" 2>/dev/null
        echo "500 1459200 1017 2 5" > "$SYS_ROOT/sys/class/input_booster/touch/tail" 2>/dev/null
    fi

    # Restaura VM & Tela & Radios
    echo 1000 > "$SYS_ROOT/proc/sys/vm/dirty_writeback_centisecs" 2>/dev/null
    echo 1 > "$SYS_ROOT/proc/sys/kernel/sched_schedstats" 2>/dev/null

    restore_setting() {
        local ns="$1" key="$2" val="$3"
        if [ "$val" = "null" ] || [ -z "$val" ]; then
            settings delete "$ns" "$key" 2>/dev/null
        else
            settings put "$ns" "$key" "$val" 2>/dev/null
        fi
    }

    restore_setting system min_refresh_rate "$PREV_MIN_RR"
    restore_setting system peak_refresh_rate "$PREV_PEAK_RR"
    [ -n "$PREV_RR_MODE" ] && [ "$PREV_RR_MODE" != "null" ] && settings put secure refresh_rate_mode "$PREV_RR_MODE" 2>/dev/null
    restore_setting secure aod_mode "$PREV_AOD"
    # Compatibilidade com sessoes iniciadas pelo perfil anterior.
    if [ "${PREV_FREEZER+x}" = "x" ]; then
        restore_setting global cached_apps_freezer "$PREV_FREEZER"
    fi
    set_eco_dim 0

    rm -f "$BACKUP_FILE"
    echo "0" > "$STATE_FILE"
    resetprop s20fe.super_eco 0 2>/dev/null
    log_eco "DESATIVADO (Perfil padrao v4.2 restaurado)."
}

case "$1" in
    on)
        enable_super_eco
        ;;
    off)
        disable_super_eco
        ;;
    toggle)
        if [ "$(get_status)" = "1" ]; then
            disable_super_eco
            echo "0"
        else
            enable_super_eco
            echo "1"
        fi
        ;;
    apply_limits)
        if [ "$(get_status)" = "1" ]; then
            apply_hw_limits
        fi
        ;;
    status|*)
        get_status
        ;;
esac
