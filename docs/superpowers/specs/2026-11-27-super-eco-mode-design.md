# Design Spec: Modo Super Economia de Bateria + Quick Settings Tile (`s20fe-stock-tune` v4.2)

**Data:** 2026-11-27
**Alvo:** Samsung Galaxy S20 FE 5G (`SM-G780G` / `r8q`, Snapdragon 865, Stock One UI 5.1 / Android 13, Magisk v31.1)

---

## 1. Intenção e Escopo

Adicionar ao módulo `s20fe-stock-tune` um modo **Super Economia de Bateria** ativável sob demanda (desligado por padrão no boot), controlado por um botão nativo nos **Ajustes Rápidos (Quick Settings)** da One UI.

Diferente do modo de economia extremo da Samsung, o Super Eco reduz agressivamente o consumo de hardware e tela mantendo o aparelho 100% usável, sem bloquear aplicativos e garantindo **reprodução contínua de música com a tela desligada** (áudio DSP, `audioserver`, ViPER4Android e players em foreground intactos).

### Não-Objetivos / Anti-Objetivos
- Não ativar `low_power 1` nativo da Samsung (evita bloqueios de apps e cortes de áudio em standby).
- Não matar processos de mídia ou reduzir `min_free_kbytes` abaixo de 64 MB (preserva alocação contígua do CamX).
- Não deixar o modo Super Eco como padrão no boot.

---

## 2. Arquitetura e Abordagens Consideradas

| Abordagem | Prós | Contras | Decisão |
| :--- | :--- | :--- | :--- |
| **1. Módulo integrado + Companion APK (`TileService`)** | Controle com 1 toque na barra de status da One UI; zero conflito com `service.sh`; câmera protegida. | Requer compilar e instalar um mini APK (automatizado pelo próprio módulo). | **Escolhida** |
| 2. Botão `action.sh` / WebUI no Magisk | Tudo em 1 `.zip` sem APK. | Exige abrir o Magisk/MMRL toda vez que quiser ligar/desligar. | Descartada (pode existir como fallback) |
| 3. Módulo Magisk separado | Isolado do `s20fe-stock-tune`. | Conflita nos mesmos nós de `sysfs` (CPU, GPU, Input Booster, refresh rate). | Descartada |

---

## 3. Componentes

### 3.1. Script de Controle (`super_eco.sh`)
Localizado em `/data/adb/modules/s20fe_stock_tune/super_eco.sh`:
- Comandos: `on`, `off`, `toggle`, `status`.
- Estado salvo em `s20fe.super_eco` (`resetprop` = `0` ou `1`) e `/data/adb/modules/s20fe_stock_tune/super_eco.state`.
- Antes de aplicar `on`, salva os valores atuais (`scaling_max_freq` de `policy0/4/7`, `kgsl-3d0/max_gpuclk`, `min_refresh_rate`, `peak_refresh_rate`, `aod_mode`, `mobile_data_always_on`, `wifi_scan_always_enabled`, `ble_scan_always_enabled`) em `super_eco.backup` para restauração exata ao executar `off`.
- **Perfil `on` (Super Eco):**
  - **Tela:** fixa taxa de atualização em `60.0 Hz` (`min_refresh_rate` e `peak_refresh_rate`).
  - **AOD:** desativa Always On Display (`aod_mode=0`).
  - **CPU (Snapdragon 865):** limita `scaling_max_freq` (`policy0` ~1.51 GHz, `policy4` ~1.48 GHz, `policy7` ~1.38 GHz); restringe `foreground/cpus` para `0-5` e `background/cpus` para `0-2`; ajusta `schedutil` (`up_rate_limit_us=10000`, `down_rate_limit_us=1000`); zera `schedtune.boost` e `rtg_boost_freq`; desliga `sched_schedstats`.
  - **GPU (Adreno 650):** limita `max_gpuclk` para ~400 MHz (`400000000`), desativa `force_bus_on`, `force_rail_on`, `force_clk_on` (`0`) e ajusta `idle_timer=50`.
  - **Rádios em Background:** desativa `mobile_data_always_on=0`, `wifi_scan_always_enabled=0` e `ble_scan_always_enabled=0` (mantendo Wi-Fi, dados móveis e áudio Bluetooth ativos 100% funcionais).
  - **Disco & Input Booster:** espaça `dirty_writeback_centisecs` para `1500` (15s) e reduz Input Booster para `100 1056000 0 0 0`.
  - **Apps ociosos:** habilita `cached_apps_freezer` (congela apenas processos em cache, preservando serviços ativos de música/áudio).
- **Perfil `off` (Restauração Normal v4.1):**
  - Restaura imediatamente `refresh_rate`, `aod_mode`, rádios (`mobile_data_always_on`, `wifi_scan_always_enabled`, `ble_scan_always_enabled`), tetos de CPU/GPU, `force_bus_on/rail_on/clk_on=1`, `cpusets`, `schedutil` (1ms/10ms), `schedtune.boost=10`, `rtg_boost_freq`, `dirty_writeback_centisecs=1000` e `input_booster` (`1.80GHz`).

### 3.2. Coordenação com `service.sh` e `action.sh`
- No boot, `service.sh` inicializa `s20fe.super_eco` em `0` (modo padrão normal).
- Se `SuperEcoTile.apk` ainda não estiver instalado (ou estiver desatualizado), `service.sh` instala silenciosamente via `pm install -r` após o boot completo.
- **Sentinela de Câmera:** Ao abrir a câmera com Super Eco ativo, libera temporariamente os tetos de CPU/GPU para o perfil de câmera; ao fechar a câmera, reaplica o perfil Super Eco caso `s20fe.super_eco=1`.
- **Sentinela de Standby (60s):** Em Super Eco com tela apagada (`mWakefulness=Asleep`), mantém `audioserver`/`adsprpcd` em `nice -20` e acelera entrada em Doze (`dumpsys deviceidle step deep`) sem matar players em foreground.
- `action.sh` chama `super_eco.sh toggle` como fallback no Magisk Manager.

### 3.3. Companion APK (`SuperEcoTile.apk`)
- Pacote mínimo Java puro (`com.antigravity.supereco`, `minSdk 26`, `targetSdk 34`), sem dependências externas, compilado via Android SDK (`aapt2`, `javac`, `d8`, `zipalign`, `apksigner`).
- `SuperEcoTileService` (`android.service.quicksettings.TileService`):
  - `onStartListening()`: lê `s20fe.super_eco` via `android.os.SystemProperties` (ou fallback `getprop`) para atualizar estado visual do tile (`Ativo` / `Pausado`) sem custo de root.
  - `onClick()`: executa `su -c /data/adb/modules/s20fe_stock_tune/super_eco.sh toggle` e atualiza o tile imediatamente.

### 3.4. Empacotamento (`build.sh`)
- Compila `SuperEcoTile.apk`, inclui no `.zip` `dist/s20fe-stock-tune-v4.2.zip` junto com `super_eco.sh` e `action.sh`.
- Tudo pronto para flashar no Magisk ou instalar via ADB com 1 comando.
