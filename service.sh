#!/system/bin/sh
MODDIR=${MODDIR:-${0%/*}}
SYS_ROOT=${SYS_ROOT:-}
LOGFILE=${LOGFILE:-"$MODDIR/optimizer.log"}
DSPOT_UID=""

enabled() {
    if [ -f "$MODDIR/tune_control.sh" ]; then
        [ "$(sh "$MODDIR/tune_control.sh" get "$1")" = "1" ]
    else
        [ "${2:-1}" = "1" ]
    fi
}


log() {
    echo "[$(date "+%Y-%m-%d %H:%M:%S")] $1" >> "$LOGFILE"
}

rotate_log() {
    if [ -f "$LOGFILE" ]; then
        local sz
        sz=$(wc -c < "$LOGFILE" 2>/dev/null || echo 0)
        if [ "$sz" -gt 204800 ]; then
            tail -n 200 "$LOGFILE" > "${LOGFILE}.tmp" 2>/dev/null && mv "${LOGFILE}.tmp" "$LOGFILE"
        fi
    fi
}

apply_dynamicspot_firewall() {
    if [ -z "$DSPOT_UID" ]; then
        DSPOT_UID=$(pm list packages -U 2>/dev/null | grep com.jamworks.dynamicspot | awk -F"uid:" '{print $2}' | cut -d" " -f1)
    fi
    if [ -n "$DSPOT_UID" ]; then
        iptables -C OUTPUT -m owner --uid-owner "$DSPOT_UID" -j DROP 2>/dev/null || iptables -I OUTPUT -m owner --uid-owner "$DSPOT_UID" -j DROP
        ip6tables -C OUTPUT -m owner --uid-owner "$DSPOT_UID" -j DROP 2>/dev/null || ip6tables -I OUTPUT -m owner --uid-owner "$DSPOT_UID" -j DROP
    fi
}

boost_pid_tree() {
    local p="$1"
    [ -z "$p" ] && return 0
    /system/bin/renice -n -20 -p "$p" >/dev/null 2>&1 || renice -n "-20" "$p" 2>/dev/null
    for tid in "$SYS_ROOT"/proc/"$p"/task/*; do
        [ -e "$tid" ] || continue
        /system/bin/renice -n -20 -p "${tid##*/}" >/dev/null 2>&1 || renice -n "-20" "${tid##*/}" 2>/dev/null
    done
}

boost_critical_daemons() {
    for fpid in $(/system/bin/pidof vendor.samsung.hardware.biometrics.fingerprint@3.0-service 2>/dev/null); do
        boost_pid_tree "$fpid"
    done
    for apid in $(/system/bin/pidof audioserver vendor.audio-hal adsprpcd cdsprpcd dspservice android.hardware.bluetooth@1.0-service-qti com.android.bluetooth 2>/dev/null); do
        boost_pid_tree "$apid"
    done
    for cpid in $(/system/bin/pidof com.sec.android.app.camera vendor.samsung.hardware.camera.provider@4.0-service_64 cameraserver media.codec media.swcodec 2>/dev/null); do
        boost_pid_tree "$cpid"
    done
}

clean_whatsapp_backups() {
    enabled whatsapp_cleanup 0 || return 0
    local wa_dir="/storage/emulated/0/Android/media/com.whatsapp/WhatsApp/Databases"
    local newest backup bytes
    [ -d "$wa_dir" ] || return 0

    newest=$(find "$wa_dir" -maxdepth 1 -type f \( -name 'msgstore-*.1.db.crypt14' -o -name 'msgstore-*.1.db.crypt15' \) | sort | tail -n 1)
    [ -n "$newest" ] || return 0

    find "$wa_dir" -maxdepth 1 -type f \( -name 'msgstore-*.1.db.crypt14' -o -name 'msgstore-*.1.db.crypt15' \) -mtime +1 |
        while IFS= read -r backup; do
            [ "$backup" = "$newest" ] && continue
            bytes=$(stat -c %s "$backup" 2>/dev/null) || continue
            rm -f "$backup" && log "[WHATSAPP] Backup antigo removido, bytes=$bytes"
        done
}

apply_awake_sched_profile() {
    for cpu in 0 1 2 3 4 5 6 7; do
        echo "schedutil" > "$SYS_ROOT/sys/devices/system/cpu/cpu$cpu/cpufreq/scaling_governor" 2>/dev/null
        echo 500 > "$SYS_ROOT/sys/devices/system/cpu/cpu$cpu/cpufreq/schedutil/up_rate_limit_us" 2>/dev/null
        echo 10000 > "$SYS_ROOT/sys/devices/system/cpu/cpu$cpu/cpufreq/schedutil/down_rate_limit_us" 2>/dev/null
    done
    echo 1 > "$SYS_ROOT/dev/stune/top-app/schedtune.prefer_idle" 2>/dev/null
    echo 10 > "$SYS_ROOT/dev/stune/top-app/schedtune.boost" 2>/dev/null
    echo 1 > "$SYS_ROOT/dev/stune/foreground/schedtune.prefer_idle" 2>/dev/null
    if [ -d "$SYS_ROOT/sys/class/input_booster/touch" ]; then
        echo "200 1804800 1017 2 5" > "$SYS_ROOT/sys/class/input_booster/touch/head" 2>/dev/null
        echo "500 1459200 1017 2 5" > "$SYS_ROOT/sys/class/input_booster/touch/tail" 2>/dev/null
    fi
}

boost_camera_preview() {
    echo 1804800 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq" 2>/dev/null
    echo 2419200 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq" 2>/dev/null
    echo 2841600 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq" 2>/dev/null
    echo 587000000 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/max_gpuclk" 2>/dev/null
    echo 1612800 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy0/scaling_min_freq" 2>/dev/null
    echo 2246400 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/scaling_min_freq" 2>/dev/null
    echo 2649600 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/scaling_min_freq" 2>/dev/null
    echo 1 > "$SYS_ROOT/dev/stune/top-app/schedtune.sched_boost_no_override" 2>/dev/null
    echo 35 > "$SYS_ROOT/dev/stune/top-app/schedtune.boost" 2>/dev/null
    echo 15 > "$SYS_ROOT/dev/stune/foreground/schedtune.boost" 2>/dev/null
    echo 490000000 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/devfreq/min_freq" 2>/dev/null
    echo 100 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/idle_timer" 2>/dev/null
    echo 1 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_bus_on" 2>/dev/null
    echo 1 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_rail_on" 2>/dev/null
    echo 1 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_clk_on" 2>/dev/null
    echo 1612800000 > "$SYS_ROOT/sys/class/devfreq/18590000.qcom,devfreq-l3:qcom,cdsp-cdsp-l3-lat/min_freq" 2>/dev/null
    echo 1612800000 > "$SYS_ROOT/sys/class/devfreq/18590000.qcom,devfreq-l3:qcom,cpu7-cpu-l3-lat/min_freq" 2>/dev/null
    echo 5931 > "$SYS_ROOT/sys/class/devfreq/soc:qcom,gpubw/min_freq" 2>/dev/null
    echo 300000000 > "$SYS_ROOT/sys/class/devfreq/1d84000.ufshc/min_freq" 2>/dev/null
}

restore_idle_clocks() {
    echo 1804800 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq" 2>/dev/null
    echo 2419200 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq" 2>/dev/null
    echo 2841600 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq" 2>/dev/null
    echo 300000 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy0/scaling_min_freq" 2>/dev/null
    echo 710400 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy4/scaling_min_freq" 2>/dev/null
    echo 844800 > "$SYS_ROOT/sys/devices/system/cpu/cpufreq/policy7/scaling_min_freq" 2>/dev/null
    echo 0 > "$SYS_ROOT/dev/stune/top-app/schedtune.sched_boost_no_override" 2>/dev/null
    echo 0 > "$SYS_ROOT/dev/stune/foreground/schedtune.boost" 2>/dev/null
    apply_awake_sched_profile
    echo 305000000 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/devfreq/min_freq" 2>/dev/null
    echo 80 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/idle_timer" 2>/dev/null
    echo 0 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_bus_on" 2>/dev/null
    echo 0 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_rail_on" 2>/dev/null
    echo 0 > "$SYS_ROOT/sys/class/kgsl/kgsl-3d0/force_clk_on" 2>/dev/null
    echo 300000000 > "$SYS_ROOT/sys/class/devfreq/18590000.qcom,devfreq-l3:qcom,cdsp-cdsp-l3-lat/min_freq" 2>/dev/null
    echo 300000000 > "$SYS_ROOT/sys/class/devfreq/18590000.qcom,devfreq-l3:qcom,cpu7-cpu-l3-lat/min_freq" 2>/dev/null
    echo 0 > "$SYS_ROOT/sys/class/devfreq/soc:qcom,gpubw/min_freq" 2>/dev/null
    echo 37500000 > "$SYS_ROOT/sys/class/devfreq/1d84000.ufshc/min_freq" 2>/dev/null
    if [ "$(cat "$MODDIR/super_eco.state" 2>/dev/null)" = "1" ] && [ -x "$MODDIR/super_eco.sh" ]; then
        "$MODDIR/super_eco.sh" apply_limits
    fi
}

detect_screen_asleep() {
    if dumpsys power 2>/dev/null | grep -q "mWakefulness=Awake"; then
        echo 0
    else
        echo 1
    fi
}

trim_apps_if_low_mem() {
    local mem_avail rbin_free cma_free ion_headroom
    mem_avail=$(awk '/MemAvailable:/ {print $2}' "$SYS_ROOT/proc/meminfo" 2>/dev/null || echo 9999999)
    rbin_free=$(awk '/RbinFree:/ {print $2}' "$SYS_ROOT/proc/meminfo" 2>/dev/null || echo 0)
    cma_free=$(awk '/CmaFree:/ {print $2}' "$SYS_ROOT/proc/meminfo" 2>/dev/null || echo 99999)
    ion_headroom=$((rbin_free + cma_free))
    if [ "$mem_avail" -lt 700000 ] || [ "$ion_headroom" -lt 120000 ]; then
        am kill-all >/dev/null 2>&1
    elif [ "$cma_free" -lt 20000 ]; then
        echo 1 > "$SYS_ROOT/proc/sys/vm/compact_memory" 2>/dev/null
    fi
}

periodic_maintenance_step() {
    local cycle_count="$1"
    local screen_asleep="$2"
    local curr_swappiness curr_cma_free cam_active

    curr_swappiness=$(cat "$SYS_ROOT/proc/sys/vm/swappiness" 2>/dev/null)
    if [ -n "$curr_swappiness" ] && [ "$curr_swappiness" -gt 40 ]; then
        echo 40 > "$SYS_ROOT/proc/sys/vm/swappiness" 2>/dev/null
    fi

    # Checagens leves apenas quando tela esta ligada (zero acordadas em Deep Sleep)
    if [ "$screen_asleep" -eq 0 ]; then
        if enabled telemetry_block; then
        [ "$(getprop init.svc.vendor.cnss_diag 2>/dev/null)" = "running" ] && stop vendor.cnss_diag 2>/dev/null
        [ "$(getprop init.svc.vendor.ipacm-diag 2>/dev/null)" = "running" ] && stop vendor.ipacm-diag 2>/dev/null
        fi
        boost_critical_daemons

        cam_active=$(resetprop service.camera.running 2>/dev/null)
        if [ "$(cat "$MODDIR/super_eco.state" 2>/dev/null)" != "1" ] && [ "$cam_active" != "1" ]; then
            apply_awake_sched_profile
        fi

        # Desfragmentacao preventiva de CMA sem limpar pagecache (a cada 5 min se CmaFree < 40MB)
        if [ "$cam_active" != "1" ] && [ $((cycle_count % 5)) -eq 0 ]; then
            curr_cma_free=$(awk '/CmaFree:/ {print $2}' "$SYS_ROOT/proc/meminfo" 2>/dev/null)
            if [ -n "$curr_cma_free" ] && [ "$curr_cma_free" -lt 40000 ]; then
                (echo 1 > "$SYS_ROOT/proc/sys/vm/compact_memory") &
            fi
        fi
    fi

    # Chamadas Java/Binder (pm / firewall) apenas 1x por hora (60 x 60s), nunca a cada 60s
    if [ $((cycle_count % 60)) -eq 0 ] && [ "$cycle_count" -gt 0 ]; then
        pm disable com.samsung.android.game.gos >/dev/null 2>&1
        enabled dynamicspot_block && apply_dynamicspot_firewall
    fi

    # Doze inteligente ciente de musica quando Super Eco esta ativo e tela apagada
    if [ "$screen_asleep" -eq 1 ] && [ "$(cat "$MODDIR/super_eco.state" 2>/dev/null)" = "1" ]; then
        if ! dumpsys audio 2>/dev/null | grep -q "state:started"; then
            dumpsys deviceidle step deep >/dev/null 2>&1
        fi
    fi
}

if [ "${SERVICE_LIB_ONLY:-0}" = "1" ]; then
    return 0 2>/dev/null || exit 0
fi

rotate_log
log "=== Iniciando S20 FE One UI 5.1 Ultimate Stock Optimizer v5.0 ==="

# Aguarda boot completo e desbloqueio inicial
until [ "$(getprop sys.boot_completed)" = "1" ]; do
    sleep 3
done
sleep 5

# Estado inicial do modo Super Eco: sempre desligado no boot (modo ativavel sob demanda)
chmod 755 "$MODDIR/super_eco.sh" "$MODDIR/action.sh" "$MODDIR/wifi_roam.sh" 2>/dev/null
if [ "$(cat "$MODDIR/super_eco.state" 2>/dev/null)" = "1" ] && [ -f "$MODDIR/super_eco.backup" ]; then
    sh "$MODDIR/super_eco.sh" off
fi
echo "0" > "$MODDIR/super_eco.state"
rm -f "$MODDIR/super_eco.backup"
resetprop s20fe.super_eco 0 2>/dev/null

# Instala ou atualiza o companion APK do Quick Settings Tile se necessario
if [ -f "$MODDIR/SuperEcoTile.apk" ] && [ ! -f "$MODDIR/.tile_v50" ]; then
    if pm install -r -d "$MODDIR/SuperEcoTile.apk" >/dev/null 2>&1; then
        touch "$MODDIR/.tile_v50"
        log "Quick Settings Tile (SuperEcoTile.apk) instalado/atualizado."
    fi
fi


# Aguardar o armazenamento protegido por credencial antes de reler preferências do app.
while ! dumpsys user | grep -q 'RUNNING_UNLOCKED'; do sleep 5; done
sh "$MODDIR/tune_control.sh" reapply >> "$LOGFILE" 2>&1 ||
    log "[CONFIG] Alguns ajustes ainda precisam ser aplicados pelo app."
sh "$MODDIR/battery_track.sh" watch &

log "Sistema estabilizado. Aplicando calibrações v5.0..."

# 1. CPU Governors, EAS Schedtune & Agendador (Snapdragon 865)
apply_awake_sched_profile

echo 1478400 > /sys/devices/system/cpu/cpufreq/policy4/schedutil/rtg_boost_freq 2>/dev/null
echo 1555200 > /sys/devices/system/cpu/cpufreq/policy7/schedutil/rtg_boost_freq 2>/dev/null

echo 0-7 > /dev/cpuset/top-app/cpus 2>/dev/null
echo 0-6 > /dev/cpuset/foreground/cpus 2>/dev/null
echo 0-3 > /dev/cpuset/background/cpus 2>/dev/null
echo 0-3 > /dev/cpuset/system-background/cpus 2>/dev/null
echo 0-7 > /dev/cpuset/camera-daemon/cpus 2>/dev/null

echo 8192 > /dev/cpuctl/camera-daemon/cpu.shares 2>/dev/null
echo 8192 > /dev/cpuctl/top-app/cpu.shares 2>/dev/null
log "CPU & Cpuset: Particionamento, CFS shares 8192, Schedutil 0.5ms/10ms, Schedtune EAS e RTG Boost configurados."

# 2. GPU Adreno 650 (Estabilidade 120Hz sem travar rail/clock em repouso)
echo 80 > /sys/class/kgsl/kgsl-3d0/idle_timer 2>/dev/null
echo 0 > /sys/class/kgsl/kgsl-3d0/throttling 2>/dev/null
echo 0 > /sys/class/kgsl/kgsl-3d0/force_bus_on 2>/dev/null
echo 0 > /sys/class/kgsl/kgsl-3d0/force_rail_on 2>/dev/null
echo 0 > /sys/class/kgsl/kgsl-3d0/force_clk_on 2>/dev/null
log "GPU: Adreno 650 calibrada para 120Hz estável com power collapse em repouso."

# 3. SurfaceFlinger & 120Hz Fluidity (reforço runtime do system.prop)
setprop debug.sf.early_phase_offset_ns 500000 2>/dev/null
setprop debug.sf.early_app_phase_offset_ns 500000 2>/dev/null
setprop debug.sf.early_gl_phase_offset_ns 3000000 2>/dev/null
setprop debug.sf.early_gl_app_phase_offset_ns 15000000 2>/dev/null
setprop debug.sf.high_fps_early_phase_offset_ns 500000 2>/dev/null
setprop debug.sf.high_fps_early_gl_phase_offset_ns 3000000 2>/dev/null
setprop debug.sf.high_fps_late_app_phase_offset_ns 1000000 2>/dev/null
setprop debug.sf.latch_unsignaled 1 2>/dev/null
log "SurfaceFlinger: Offsets de 120Hz e latch_unsignaled aplicados."

# 4. Gerenciamento de Memória RAM & Prevenção de Fragmentação Contígua (Snapdragon 865 - 6GB LPDDR5)
echo 0 > /proc/sys/vm/page-cluster 2>/dev/null
echo 20 > /proc/sys/vm/dirty_ratio 2>/dev/null
echo 10 > /proc/sys/vm/dirty_background_ratio 2>/dev/null
echo 60 > /proc/sys/vm/vfs_cache_pressure 2>/dev/null
echo 65536 > /proc/sys/vm/min_free_kbytes 2>/dev/null
echo 0 > /proc/sys/vm/extra_free_kbytes 2>/dev/null
echo 50 > /proc/sys/vm/watermark_scale_factor 2>/dev/null
echo 0 > /proc/sys/vm/watermark_boost_factor 2>/dev/null
echo 750 > /proc/sys/vm/extfrag_threshold 2>/dev/null
echo 40 > /proc/sys/vm/swappiness 2>/dev/null

echo 500 > /proc/sys/vm/dirty_expire_centisecs 2>/dev/null
echo 1000 > /proc/sys/vm/dirty_writeback_centisecs 2>/dev/null

(echo 1 > /proc/sys/vm/compact_memory) &
log "RAM: Gerenciamento calibrado (min_free=64MB, watermark=50, swappiness=40, dirty writeback 5s/10s)."

# 5. Multitarefa Samsung SLMK & ART Dalvik (Calibrado para 6GB RAM sem sufocar CMA do CamX)
setprop ro.config.dha_cached_max 14 2>/dev/null
setprop ro.config.dha_empty_max 10 2>/dev/null
setprop persist.device_config.slmkd_native.use_bg_keeping_policy false 2>/dev/null
setprop persist.device_config.slmkd_native.enable_preferred_apps true 2>/dev/null
setprop persist.device_config.slmkd_native.dha_cached_min 8 2>/dev/null
setprop persist.device_config.slmkd_native.swap_free_low_percentage 25 2>/dev/null

setprop dalvik.vm.heapminfree 4m 2>/dev/null
setprop dalvik.vm.heapmaxfree 16m 2>/dev/null
log "Multitarefa & ART: SLMK calibrado para 6GB RAM (DHA 14 apps, swap_free_low=25%) e margens de GC ampliadas."

# 6. Armazenamento UFS 3.1 & MicroSD (Solid-State Deadline Engine)
for d in sda sdb sdc sdd; do
    echo "deadline" > "/sys/block/$d/queue/scheduler" 2>/dev/null
    echo 100 > "/sys/block/$d/queue/iosched/read_expire" 2>/dev/null
    echo 1000 > "/sys/block/$d/queue/iosched/write_expire" 2>/dev/null
    echo 2 > "/sys/block/$d/queue/iosched/writes_starved" 2>/dev/null
    echo 16 > "/sys/block/$d/queue/iosched/fifo_batch" 2>/dev/null
    echo 0 > "/sys/block/$d/queue/iostats" 2>/dev/null
    echo 0 > "/sys/block/$d/queue/add_random" 2>/dev/null
    echo 2 > "/sys/block/$d/queue/rq_affinity" 2>/dev/null
    echo 256 > "/sys/block/$d/queue/nr_requests" 2>/dev/null
done
log "UFS 3.1: Agendador Deadline ativo (read_expire=100ms, write_expire=1000ms, rq_affinity=2)."

# 7. Samsung Input Booster (Latência de Toque e Rolagem Instantânea já aplicado no perfil base)
log "Touch: Input Booster calibrado para 1.80GHz instantâneo ao primeiro toque."

# 8. Otimizações de Rede & TCP (Cubic + SACK + Fresh Handshake)
echo "cubic" > /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null
echo 1 > /proc/sys/net/ipv4/tcp_sack 2>/dev/null
echo 0 > /proc/sys/net/ipv4/tcp_ecn 2>/dev/null
echo 3 > /proc/sys/net/ipv4/tcp_fastopen 2>/dev/null
echo 1 > /proc/sys/net/ipv4/tcp_tw_reuse 2>/dev/null
echo 1 > /proc/sys/net/ipv4/tcp_no_metrics_save 2>/dev/null
echo 0 > /proc/sys/net/ipv4/tcp_slow_start_after_idle 2>/dev/null
echo 10000 > /proc/sys/net/core/netdev_max_backlog 2>/dev/null
log "Rede: TCP Cubic, SACK, FastOpen, no_metrics_save e velocidade sustentada sem idle drop."

# 9. Redução de Bloatware e Telemetria da Samsung & Qualcomm
if enabled telemetry_block; then
    setprop persist.sys.assert.enable false
    setprop log.tag.stats_log OFF
    setprop profiler.force_disable_err_rpt 1
    setprop profiler.force_disable_ulog 1
    setprop log.tag.APM_AudioPolicyManager OFF

    stop vendor.cnss_diag 2>/dev/null
    stop vendor.ipacm-diag 2>/dev/null
    setprop persist.vendor.sys.cnss.diag_enable 0 2>/dev/null

    pm disable com.samsung.android.game.gos 2>/dev/null
    am force-stop com.samsung.android.game.gos 2>/dev/null

    pm disable-user --user 0 com.sec.automation 2>/dev/null
    pm disable-user --user 0 com.android.egg 2>/dev/null

    setprop persist.traced.enable 0 2>/dev/null
    stop traced 2>/dev/null
    stop traced_probes 2>/dev/null
    log "Telemetria: cnss_diag, ipacm-diag, GOS, sec.automation e Perfetto desativados."
fi

# 10. Bateria & Standby (Doze Deep Sleep no Android 13)
device_idle_constants="inactive_to=180000,sensing_to=0,locating_to=0,location_accuracy=20.0,motion_inactive_to=0,idle_after_inactive_to=0,idle_pending_to=60000,max_idle_pending_to=120000,idle_pending_factor=2.0,idle_to=3600000,max_idle_to=21600000,idle_factor=2.0,min_time_to_alarm=3600000,max_temp_app_allowlist_duration_ms=60000,mms_temp_app_allowlist_duration_ms=60000,sms_temp_app_allowlist_duration_ms=60000,notification_allowlist_duration_ms=60000"
settings put global device_idle_constants "$device_idle_constants" 2>/dev/null
settings put global wifi_scan_throttle_enabled 1 2>/dev/null
settings put global adaptive_battery_management_enabled 1 2>/dev/null
settings put global wifi_networks_available_notification_on 0 2>/dev/null

dumpsys deviceidle whitelist -com.samsung.android.game.gos 2>/dev/null
dumpsys deviceidle whitelist -com.sec.android.app.safetyassurance 2>/dev/null
dumpsys deviceidle whitelist -com.samsung.android.kgclient 2>/dev/null
dumpsys deviceidle whitelist +com.llsl.viper4android >/dev/null 2>&1
dumpsys deviceidle whitelist +com.google.android.apps.youtube.music >/dev/null 2>&1
if enabled viper; then
    setprop persist.bluetooth.a2dp_offload.disabled true 2>/dev/null
fi
log "Bateria: Doze Deep Sleep acelerado, spam de Wi-Fi desativado, áudio BT/V4A protegido e limpeza de whitelist."

# 11. Firewall Zero-Network para dynamicSpot
if enabled dynamicspot_block; then
    apply_dynamicspot_firewall
    log "Firewall de rede ativo para dynamicSpot."
fi

# 12. Calibração de Preferências da Câmera (IA de Cena e Embelezamento em Preview)
CAMX_DIR="/data/vendor/camera"
rm -f "$CAMX_DIR/camxoverridesettings.txt" 2>/dev/null
resetprop -p -d persist.vendor.camera.eisv3enable 2>/dev/null || resetprop -d persist.vendor.camera.eisv3enable 2>/dev/null || true
resetprop -p -d persist.vendor.camera.EISV3Enable 2>/dev/null || resetprop -d persist.vendor.camera.EISV3Enable 2>/dev/null || true

CAM_PREFS="/data/data/com.sec.android.app.camera/shared_prefs/com.sec.android.app.camera_preferences.xml"
if [ -f "$CAM_PREFS" ]; then
    for key in scene_optimizer additional_scene_document_scan front_photo_beauty_type back_photo_beauty_type front_beauty_smoothness_level back_beauty_smoothness_level adaptive_lens_mode video_adaptive_lens_mode video_stabilisation; do
        if grep -q "name=\"$key\"" "$CAM_PREFS"; then
            sed -i "s|<string name=\"$key\">.*</string>|<string name=\"$key\">0</string>|g" "$CAM_PREFS" 2>/dev/null
        else
            sed -i "s|</map>|    <string name=\"$key\">0</string>\n</map>|" "$CAM_PREFS" 2>/dev/null
        fi
    done
fi
log "Câmera: Preferências calibradas (Scene AI desligado, Beauty desligado, OIS 100% ativo)."

# 13. Priorização de Daemons Críticos
boost_critical_daemons
log "Priorização: Biometria óptica (-20), Áudio/CDSP (-20) e Câmera (-20) configurados em tempo real."

# 14. Limpeza Autônoma de Backups Redundantes do WhatsApp
clean_whatsapp_backups
log "WhatsApp: Rotina de retenção de backups ativada."

# 15. Sentinela de Câmera Nativamente Orientado a Eventos (Zero Polling / Futex)
log "Sentinela adaptativo operacional..."

if enabled camera_boost && [ "$(resetprop service.camera.running 2>/dev/null)" = "1" ]; then
    boost_camera_preview
    boost_critical_daemons
else
    restore_idle_clocks
fi

# Sentinela de Abertura e Fechamento da Câmera (0ms de latência via futex)
(
    while true; do
        resetprop -w service.camera.running 0 >/dev/null 2>&1

        if enabled camera_boost; then
            boost_camera_preview
            boost_critical_daemons
            (trim_apps_if_low_mem) &
            (sleep 1.2; enabled camera_boost && [ "$(resetprop service.camera.running 2>/dev/null)" = "1" ] && boost_camera_preview && boost_critical_daemons) &
        fi

        resetprop -w service.camera.running 1 >/dev/null 2>&1

        restore_idle_clocks
        (echo 1 > /proc/sys/vm/compact_memory) &
    done
) &

# Sentinela de Gravação 4K 60fps (Zero Polling / Futex)
(
    while true; do
        resetprop -w service.camera.rec.running 0 >/dev/null 2>&1

        if enabled record_boost; then
            echo 2419200 > /sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq 2>/dev/null
            echo 2841600 > /sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq 2>/dev/null
            echo 587000000 > /sys/class/kgsl/kgsl-3d0/max_gpuclk 2>/dev/null
            echo 2419200 > /sys/devices/system/cpu/cpufreq/policy4/scaling_min_freq 2>/dev/null
            echo 2841600 > /sys/devices/system/cpu/cpufreq/policy7/scaling_min_freq 2>/dev/null
            echo 587000000 > /sys/class/kgsl/kgsl-3d0/devfreq/min_freq 2>/dev/null
            boost_critical_daemons
        fi

        resetprop -w service.camera.rec.running 1 >/dev/null 2>&1

        if enabled camera_boost && [ "$(resetprop service.camera.running 2>/dev/null)" = "1" ]; then
            boost_camera_preview
        fi
    done
) &

# Sentinela de Manutenção Periódica e Sono Profundo
(
    cycle_count=0
    trim_day=0
    while true; do
        sleep 60

        screen_asleep=$(detect_screen_asleep)

        cycle_count=$((cycle_count + 1))
        periodic_maintenance_step "$cycle_count" "$screen_asleep"
        if [ "$screen_asleep" -eq 0 ] && [ $((cycle_count % 3)) -eq 0 ]; then
            sh "$MODDIR/battery_track.sh" sample
        fi

        # Retenção de backups do WhatsApp a cada 6 horas (360 x 60s)
        if [ $((cycle_count % 360)) -eq 0 ]; then
            clean_whatsapp_backups
        fi

        # Fstrim e guarda de compilacao AOT 'speed' da camera a cada 24 horas durante sono profundo
        if [ "$screen_asleep" -eq 1 ]; then
            trim_day=$((trim_day + 1))
            if [ "$trim_day" -ge 1440 ]; then
                trim_day=0
                cycle_count=0
                sm fstrim 2>/dev/null
                for cpkg in com.sec.android.app.camera com.sec.android.gallery3d com.samsung.android.visionintelligence com.samsung.android.scs; do
                    if ! dumpsys package "$cpkg" 2>/dev/null | grep -q "status=speed\]"; then
                        cmd package compile -m speed "$cpkg" >/dev/null 2>&1 &
                    fi
                done
            fi
        fi
    done
) &

# Sentinela de Wi-Fi Inteligente com controle exato de PID (evita duplicatas e auto-kill)
if [ -f "$MODDIR/wifi_roam.sh" ]; then
    if [ -f "$MODDIR/wifi_roam.pid" ]; then
        OLD_WPID=$(cat "$MODDIR/wifi_roam.pid" 2>/dev/null)
        [ -n "$OLD_WPID" ] && kill "$OLD_WPID" 2>/dev/null || true
    fi
    sh "$MODDIR/wifi_roam.sh" &
    echo "$!" > "$MODDIR/wifi_roam.pid"
fi

log "=== Otimizações v5.0 concluídas com sucesso. Sentinela operacional. ==="
