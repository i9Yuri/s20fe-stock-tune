# Super Eco Mode + Quick Settings Tile Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Implementar o modo ativável Super Economia de Bateria (`super_eco.sh` + integração no `service.sh` + `action.sh` + `SuperEcoTile.apk`) no módulo `s20fe-stock-tune` v4.2, pronto para instalar no Galaxy S20 FE (`SM-G780G`).

**Architecture:** Um script `super_eco.sh` gerencia o estado (`on`/`off`/`toggle`/`status`), salva valores originais em `super_eco.backup` antes de aplicar o perfil econômico (60Hz, AOD off, tetos CPU/GPU, `force_bus/rail/clk_on=0`, rádios background off, Input Booster reduzido, `cached_apps_freezer`, `dirty_writeback=1500`) e restaura tudo no `off`. O `service.sh` inicia em modo normal (`s20fe.super_eco=0`), instala o companion `SuperEcoTile.apk` se necessário, pausa temporariamente o teto durante câmera aberta e aplica Doze ciente de áudio em standby. O `SuperEcoTile.apk` (Java puro via Android SDK 34) expõe um `TileService` nativo nos Ajustes Rápidos da One UI.

**Tech Stack:** POSIX Shell (`/system/bin/sh`), Magisk (`resetprop`, `action.sh`), Java + Android SDK 34 (`aapt2`, `javac`, `d8`, `zipalign`, `apksigner`), Bash test suite.

**Spec:** `docs/superpowers/specs/2026-11-27-super-eco-mode-design.md`

---

### Task 1: `super_eco.sh` + `action.sh` (com testes em ambiente simulado)

**Files:**
- Create: `tests/test_super_eco.sh`
- Create: `super_eco.sh`
- Create: `action.sh`

- [ ] **Step 1: Escrever teste automatizado (`tests/test_super_eco.sh`)** cobrindo:
  - `status` inicial retorna `0`
  - `on` salva valores originais em `super_eco.backup`, aplica `60.0` Hz, `aod_mode=0`, tetos CPU/GPU, `force_*_on=0`, `mobile_data_always_on=0`, `wifi_scan_always_enabled=0`, `ble_scan_always_enabled=0`, `dirty_writeback_centisecs=1500`, `cached_apps_freezer=enabled`, e seta estado `1`.
  - `off` restaura os valores exatos do backup (`120.0` Hz, `aod_mode=1`, tetos originais, `force_*_on=1`, `schedutil` 1ms/10ms, `schedtune.boost=10`, `dirty_writeback_centisecs=1000`, Input Booster `1.80GHz`), e seta estado `0`.
  - `toggle` alterna corretamente `0 -> 1 -> 0`.
- [ ] **Step 2: Rodar `bash tests/test_super_eco.sh` e confirmar que falha (arquivo não existe ainda).**
- [ ] **Step 3: Implementar `super_eco.sh` e `action.sh`**.
- [ ] **Step 4: Rodar `bash tests/test_super_eco.sh` e confirmar que todos os casos passam.**

### Task 2: Integração no `service.sh` (Boot, Câmera, Standby Ciente de Música, Auto-Install APK)

**Files:**
- Modify: `service.sh`
- Modify: `tests/test_super_eco.sh` (adicionar verificação de sintaxe `sh -n service.sh` e funções de câmera/áudio)

- [ ] **Step 1: Atualizar `service.sh`** para:
  - Inicializar `s20fe.super_eco=0` e `super_eco.state=0` no boot.
  - Instalar `$MODDIR/SuperEcoTile.apk` silenciosamente se `com.antigravity.supereco` não estiver instalado (ou se a versão do módulo tiver atualizado).
  - No sentinela de câmera (`service.camera.running`): ao fechar a câmera, se `s20fe.super_eco=1`, reaplicar `$MODDIR/super_eco.sh apply_limits` para não perder o perfil econômico.
  - No sentinela de 60s (`mWakefulness=Asleep`): se `s20fe.super_eco=1` e NÃO houver áudio ativo (`dumpsys audio` sem `state:started`), rodar `dumpsys deviceidle step deep`; se houver áudio tocando, preservar reprodução sem forçar idle profundo.

### Task 3: Companion App `SuperEcoTile.apk` (Android Quick Settings Tile)

**Files:**
- Create: `companion/AndroidManifest.xml`
- Create: `companion/res/drawable/ic_super_eco.xml`
- Create: `companion/res/values/strings.xml`
- Create: `companion/src/com/antigravity/supereco/SuperEcoTileService.java`
- Create: `companion/build_apk.sh`

- [ ] **Step 1: Criar manifest, ícone vetorial, strings e `SuperEcoTileService.java`** (lê `s20fe.super_eco` via `SystemProperties` / `getprop` e executa `su -c /data/adb/modules/s20fe_stock_tune/super_eco.sh toggle` no clique).
- [ ] **Step 2: Criar `companion/build_apk.sh`** usando `/home/yuri/Android/Sdk/build-tools/34.0.0` (`aapt2`, `javac --release 8`, `d8`, `zipalign`, `apksigner` com keystore debug/dev gerado localmente em `companion/.keystore` ignorado no git).
- [ ] **Step 3: Compilar `SuperEcoTile.apk` e verificar com `apksigner verify`**.

### Task 4: Empacotamento v4.2 (`build.sh`, `module.prop`, `CHANGELOG.md`, `PROJECT_CONTEXT.md`) e Verificação Final

**Files:**
- Modify: `module.prop` (version `v4.2`, `versionCode=42`)
- Modify: `build.sh` (compilar APK e incluir `super_eco.sh`, `action.sh`, `SuperEcoTile.apk` no `.zip`, além de copiar `SuperEcoTile.apk` para `dist/`)
- Modify: `CHANGELOG.md` e `PROJECT_CONTEXT.md`
- Create: `install_adb.sh` (script opcional 1-clique para plugar via USB e instalar módulo + APK via ADB)

- [ ] **Step 1: Atualizar `module.prop`, `build.sh`, `CHANGELOG.md`, `PROJECT_CONTEXT.md`**.
- [ ] **Step 2: Rodar `./build.sh` e `bash tests/test_super_eco.sh`**.
- [ ] **Step 3: Verificar conteúdo do `.zip` com `unzip -l dist/s20fe-stock-tune-v4.2.zip` e `apksigner verify dist/SuperEcoTile.apk`**.
