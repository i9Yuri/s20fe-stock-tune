## v5.0 · 2026-12-12

App companheiro 5.0.1 com quatro abas, backup SQLite via seletor do Android, intervalo do Painel Vivo de 2 a 300 segundos e gráficos interativos de temperatura e corrente. O firmware Samsung usa um limiar de 230 ms no botão lateral. O Super Eco escurece os wallpapers de forma reversível. O QR Code continua ativo e as redes de roaming são escolhidas no app.

# Changelog

Todas as alterações notáveis deste projeto serão documentadas neste arquivo.

## [4.4] - 2026-12-03

### Corrigido
- **Estabilidade de Áudio Bluetooth (Zero Cortes / Underruns):**
  - Desativado A2DP Hardware Offload (`persist.bluetooth.a2dp_offload.disabled=true` em `system.prop` e `service.sh`), eliminando conflitos de buffer/handoff entre offload Qualcomm e `ViPER4Android-RE`.
  - Incluídos `android.hardware.bluetooth@1.0-service-qti` e `com.android.bluetooth` em `boost_critical_daemons()` (`nice -20`).
  - Adicionados `com.llsl.viper4android` e `com.google.android.apps.youtube.music` à whitelist do Doze (`dumpsys deviceidle whitelist`), impedindo congelamento/throttling com a tela desligada.
  - `wifi_roam.sh` agora evita varreduras Wi-Fi não críticas (`> -74 dBm`) enquanto há reprodução ativa via Bluetooth A2DP, evitando interferência no rádio compartilhado de 2.4 GHz.

## [4.3] - 2026-12-03

### Corrigido & Otimizado
- **GPU Adreno 650 Power Collapse em Repouso & Deep Sleep:** `force_bus_on`, `force_rail_on` e `force_clk_on` agora permanecem em `0` no boot e ao sair da câmera (`restore_idle_clocks`), ativando `=1` exclusivamente durante o preview ativo da câmera (`boost_camera_preview`). Mantém `idle_timer=80ms` para rolagem suave a 120Hz sem travar barramento e tensão de GPU 24/7.
- **Detecção Real de Sono Profundo (`mWakefulness=Dozing`):** Correção do sentinela periódico para tratar tanto `Asleep` quanto `Dozing` como tela desligada (`! grep -q "mWakefulness=Awake"`), zerando atividade em AOD/Doze.
- **Proteção de Apps em Cache + Câmera Cold Start (`trim_apps_if_low_mem`):** Em vez de disparar `am kill-all` sempre que `CmaFree < 30MB`, a liberação de processos em cache ocorre somente quando `MemAvailable < 700MB` ou `(RbinFree + CmaFree) < 120MB`; removido também o `drop_caches=3` do pós-boot e calibrado `vfs_cache_pressure=60`.
- **Controlador UFS 3.1 a 300 MHz na Câmera:** `boost_camera_preview` eleva `1d84000.ufshc/min_freq` para `300000000` (300 MHz) ao abrir a câmera/gravar, retornando a `37500000` ao fechar.
- **Defesa contra Reset do HyperHAL no Wake (`apply_awake_sched_profile`):** Reaplicação de `schedutil` (`up=500us`, `down=10000us`), `top-app/schedtune.boost=10` e `input_booster` ao sair da câmera e no ciclo com tela acesa; `super_eco.sh off` alinhado para restaurar os mesmos patamares (`up=500us`, `rtg_boost_freq=1478400/1555200`, `force_*_on=0`).
- **Wi-Fi Roam Anti Ping-Pong (`wifi_roam.sh`):** Exige 2 leituras fracas seguidas (`streak`) para `WEAK_RSSI < -65 dBm` ou link lento (`< -60 dBm` com `<= 30 Mbps`), troca imediata apenas em sinal crítico (`<= -74 dBm`), ganho mínimo de `14 dBm` (`10 dBm` em crítico) e cooldown pós-troca ampliado para `60s`.

## [4.2] - 2026-11-27

### Adicionado
- **Modo Super Economia de Bateria Ativável (`super_eco.sh` + `action.sh` + `SuperEcoTile.apk`):**
  - Modo sob demanda (desligado por padrão no boot) com acionamento por botão nativo **Super Eco** nos Ajustes Rápidos da One UI (`SuperEcoTile.apk`, instalado automaticamente no boot pelo `service.sh`) ou via botão *Action* do Magisk.
  - **Tela & AOD:** Fixa taxa de atualização em `60Hz` e desativa Always On Display (`aod_mode=0`), restaurando os valores anteriores ao pausar.
  - **Hardware Snapdragon 865 / Adreno 650:** Limita tetos de CPU (`policy0` 1.51GHz, `policy4` 1.48GHz, `policy7` 1.38GHz), contém `foreground/cpus` em `0-5`, reduz teto da GPU para 400MHz, desliga `force_bus_on`/`force_rail_on`/`force_clk_on` com `idle_timer=50ms`, ajusta `schedutil` (`10ms`/`1ms`) e reduz Input Booster.
  - **Rádios & Disco:** Desativa `mobile_data_always_on`, `wifi_scan_always_enabled` e `ble_scan_always_enabled` (mantendo Wi-Fi, dados e áudio Bluetooth funcionais), habilita `cached_apps_freezer` e espaça `dirty_writeback_centisecs` para `1500` (15s).
  - **Proteção Total de Música e Câmera:** Não utiliza o `low_power` restritivo da Samsung; em standby (`mWakefulness=Asleep`), o sentinela verifica se há áudio tocando (`dumpsys audio`) antes de acelerar o Doze, garantindo música contínua com a tela desligada. Ao abrir a câmera, libera temporariamente os tetos de CPU/GPU e reaplica o Super Eco ao fechar.

## [4.1] - 2026-11-17

### Corrigido & Otimizado
- **Fluidez Extrema na Alternância entre Lentes (0.5x Ultra-Wide, 1.0x Principal, 3.0x Telefoto):**
  - **Elevação do Piso de Clock da GPU Adreno 650 (490 MHz em Preview):** Fixação do `devfreq/min_freq` em 490 MHz e `idle_timer` em 100 ms durante o ciclo de câmera ativa. Elimina o micro-engasgo gráfico no crossfade de animação entre sensores provocado pelo repouso da GPU a 305 MHz.
  - **Sustentação de Núcleos Big & Prime em Preview de Câmera:** Frequência mínima elevada de 1.80 GHz para **2.25 GHz** nos núcleos Cortex-A77 Big (`policy4`) e de 2.17 GHz para **2.65 GHz** no núcleo Prime Cortex-A77 (`policy7`), com `schedtune.boost=35`. Acelera a curva de transição de zoom do UniHal (`samsung.android.control.zoomJumpTargetRatio`) e o cálculo de distorção de lente ArcSoft (`swuwdc.arcsoft.v1`).
  - **Priorização Total CFS (`cpu.shares: 8192`):** Concessão de peso máximo de agendamento CFS (8192 vs 1024 padrão) aos cgroups `camera-daemon` e `top-app`, isolando threads críticas de sincronização de streaming (`ZoomController` e `ZoomCurveHandlerThread`) de qualquer contenção com processos em segundo plano.
  - **Input Booster a 1.80 GHz no Toque:** Resposta ao toque inicial elevada para **1.80 GHz** nos núcleos Big (`200 1804800 1017 2 5` em `/sys/class/input_booster/touch/head`), conferindo resposta tátil imediata ao tocar nos botões circulares de troca de lente (0.5, 1, 3).
  - **Priorização Real-Time (`nice -20`) nos Daemons de Câmera:** Elevação dos processos `com.sec.android.app.camera`, `cameraserver` e `vendor.samsung.hardware.camera.provider@4.0-service_64` de `nice -15` para `nice -20`.
  - **Patamar Aprimorado em Gravação 4K 60fps:** Big a 2.42 GHz, Prime a 2.84 GHz e GPU a 587 MHz durante gravação ativa.
  - **Evidência em Benchmark de Runtime:** Em teste intensivo de comutação contínua entre as três lentes, a taxa de quadros fora da meta de 16.6ms despencou para apenas 1.69% (118 quadros renderizados com apenas 2 janks), 95º percentil em 10ms e 99º percentil em 16ms.

---

## [4.0] - 2026-11-17

### Corrigido & Otimizado
- **Resolução Definitiva dos Engasgos na Abertura da Câmera (Modo Foto e Vídeo):**
  - **Eliminação do OCR de Código QR em Tempo Real (`SaivQRCodeNode` / `QURAM_OCR`):** Desativação determinística de `qr_code_detection=0` nas preferências (`com.sec.android.app.camera_preferences.xml`), eliminando o processo de decodificação neural a cada quadro no preview que consumia de 50ms a 65ms por frame.
  - **Remoção de Conflito de Metadados CamX (`EISV3Enable` & Tag `0x80640001`):** Exclusão de `camxoverridesettings.txt` e limpeza das propriedades de persistência, sanando centenas de exceções de metadados por segundo e desafogando o daemon `vendor.samsung.hardware.camera.provider@4.0-service_64`.
  - **Sentinela 100% Orientado a Eventos (Futex do Kernel com `resetprop -w`):** Substituição do ciclo de polling por gatilhos nativos de futex do kernel nos eventos `service.camera.running` e `service.camera.rec.running`. O ramp de CPU (Little 1.46GHz, Big 1.80GHz, Prime 2.17GHz e `schedtune.boost=25`) agora ocorre em exatos 0 ms, antes mesmo da inflação da primeira view.
  - **Calibração de Memória e Marca d'Água do LMKD:** Redução de `min_free_kbytes` de 96 MB para 64 MB (`65536`), `watermark_scale_factor=50` e eliminação de `watermark_boost_factor=0`, erradicando os disparos espúrios do LMKD e matanças em lote de apps durante o cold start da câmera.
  - **Remoção de Limpeza de Cache no Gatilho de Câmera:** Remoção do `drop_caches=3` no momento exato de inicialização, preservando código DEX compilado e buffers de layout na pagecache do kernel.
  - **Priorização dos Daemons de Câmera e DSP:** Ajuste de prioridade em tempo real (`nice -15`) para `com.sec.android.app.camera`, `cameraserver`, codecs e drivers do sensor.

---

## [3.9] - 2026-11-17

### Adicionado
- **Armazenamento UFS 3.1 com agendador Deadline:** Migração das partições solid-state (`/sys/block/sd*`) de `cfq` para `deadline`, com `read_expire=100ms`, `write_expire=1000ms`, `rq_affinity=2` e fila de 256 requisições.
- **Input Booster a 1.46 GHz:** Elevação da resposta inicial ao toque (`/sys/class/input_booster/touch/head`) de 1.17 GHz para 1.46 GHz nos núcleos Big Cortex-A77.
- **Priorização em Tempo Real (Nice Clamping):**
  - Biometria óptica (`vendor.samsung.hardware.biometrics.fingerprint@3.0-service` e threads de captura) fixada em `nice -20`.
  - Subsistema de áudio (`audioserver`, `vendor.audio-hal`) e DSP Hexagon (`adsprpcd`) fixados em `nice -20`.
  - Câmera Qualcomm CamX e `cameraserver` priorizados em `nice -10`.
- **Manutenção Preventiva de Memória Contígua (CMA):** Verificação a cada 60s do pool `CmaFree`. Se inferior a 60 MB e câmera inativa, executa limpeza de pagecache limpo e compactação assíncrona em background.
- **Pilha TCP Otimizada:** Ativado `tcp_no_metrics_save=1`, `tcp_slow_start_after_idle=0`, `tcp_fastopen=3` e backlog de 10.000 buffers.
- **Standby & Sentinela Noturno:** Detecção de `mWakefulness=Asleep` com redução do ciclo de polling para 3s e agendamento de auto-trim silencioso (`sm fstrim`) a cada 24 horas.

### Modificado
- Suavização de dirty page writeback para 5s (`dirty_expire_centisecs: 500`) e 10s (`dirty_writeback_centisecs: 1000`).
- Expansão das margens de heap do ART Garbage Collector (`heapminfree=4m`, `heapmaxfree=16m`).
- Readahead do MicroSD (`mmcblk0`) calibrado para 1024 KB.

---

## [3.8] - 2026-11-17

### Corrigido
- **Eliminação do congelamento no 1º segundo em 4K 60fps (UHD 60):**
  - Proteção de ordens 4 a 10 no alocador do kernel via `min_free_kbytes: 98304` (96 MB) e `watermark_scale_factor: 100`, eliminando as pausas de compactação síncrona do CamX na alocação de buffers de 24.57 MB.
- **Fluidez na alternância de lentes:**
  - Forçado `adaptive_lens_mode=0` e `video_adaptive_lens_mode=0` em `camera_preferences.xml` para comutação direta sem hesitação de sensor.
- **Conflito de hardware OIS vs VDIS:**
  - Desativado o perspective grid do EIS via `EISV3Enable=FALSE` em `/data/vendor/camera/camxoverridesettings.txt`. O estabilizador óptico mecânico por hardware (**OIS magnético nos sensores principal e telefoto**) permanece 100% ativo.

---

## [3.0] - 2026-11-10

### Adicionado
- Escalonamento schedutil para resposta tátil de 1 ms (`up_rate_limit_us: 1000`) em `cpu0` e `cpu4`.
- Timer ocioso da Adreno 650 estendido para 80 ms (`idle_timer: 80ms`), sustentando os 120 Hz da tela sem micro-quedas.
- Alinhamento de renderização no SurfaceFlinger (`latch_unsignaled`).
- Política de retenção de processos em segundo plano no SLMK (`use_bg_keeping_policy=true` com suporte a 32 apps em cache).
- Bloqueio de rede no firewall local (`iptables`) para isolamento do dynamicSpot em loopback.
- Sentinela autônomo de retenção de backups do WhatsApp.
