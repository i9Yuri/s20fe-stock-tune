# S20 FE Stock Tune — Documento Mestre de Arquitetura e Contexto Integral

Documento mestre de especificação técnica, governança e arquitetura para manutenção autônoma do módulo Magisk de calibração nativa do Samsung Galaxy S20 FE 5G (`r8q`).

---

## 1. Visão Geral e Objetivo do Sistema

O **S20 FE Stock Tune** é um módulo para gerenciadores de root (Magisk, KernelSU, APatch) projetado especificamente para o hardware do **Samsung Galaxy S20 FE 5G (Snapdragon 865 - SM-G780G / r8q, 6GB RAM)** rodando a ROM de fábrica **Stock One UI 5.1 (Android 13)**.

### Problema Central que Resolve
A Stock ROM original da Samsung impõe estrangulamentos severos de latência e alocação de recursos:
1. **Engasgo Inicial na Câmera 4K 60fps:** Ao iniciar gravações em UHD 60, o pipeline Qualcomm CamX exige múltiplos buffers contíguos de 24.57 MB. A fragmentação da RAM do kernel nas ordens 4 a 10 gerava pausas de compactação síncrona de 300ms a 700ms no primeiro segundo de vídeo.
2. **Hesitação na Troca de Lentes:** Modos adaptativos forçavam medições prévias de luz e distância antes de autorizar a lente telefoto física (3x óptica), gerando lentidão e crops digitais indesejados.
3. **Agendador de I/O em UFS 3.1:** Partições de memória flash operavam com `cfq`, agendador concebido para discos magnéticos rotacionais, introduzindo tempos de espera de fila desnecessários.
4. **Encerramento Agressivo de Apps (RAM 8GB):** O SLMK nativo fechava aplicativos úteis em cache para economizar memória, subutilizando os 8GB LPDDR5.
5. **Latência de Toque:** O Input Booster padrão subia a CPU para apenas 1.17 GHz no primeiro milissegundo de contato com a tela a 120Hz.

O objetivo do sistema é fornecer calibração cirúrgica de baixo nível (kernel, sysfs, EAS schedtune, Qualcomm CamX, Adreno GPU, UFS Deadline e prioridades em tempo real) via script de serviço com sentinela ativo em segundo plano de impacto nulo na bateria.

---

## 2. Mapa Estrutural do Repositório

```text
s20fe-stock-tune/
├── .agents/
│   └── rules/               # Regras de governança Spec-First e engenharia
├── META-INF/
│   └── com/
│       └── google/
│           └── android/
│               ├── update-binary     # Script de instalação flashable do módulo
│               └── updater-script    # Gatilho de compatibilidade Magisk (#MAGISK)
├── dist/                    # Saída compilada de pacotes .zip (ignorado no git)
├── .gitignore               # Regras de exclusão do Git
├── action.sh                # Gatilho de toggle no Magisk Manager
├── build.sh                 # Script automatizado de empacotamento do módulo .zip e APK
├── CHANGELOG.md             # Histórico detalhado de alterações por versão
├── companion/               # Código-fonte Java do Quick Settings Tile (SuperEcoTile.apk)
├── customize.sh             # Permissões explícitas na instalação do Magisk
├── install_adb.sh           # Instalador 1-clique via ADB + Magisk
├── module.prop              # Metadados e identificação para o gerenciador Magisk
├── PROJECT_CONTEXT.md       # Este documento mestre de arquitetura
├── README.md                # Documentação técnica pública e guia de instalação
├── service.sh               # Daemon sentinela e orquestrador de calibração em boot
├── super_eco.sh             # Controle do modo Super Economia de Bateria (on/off/toggle)
├── system.prop              # Propriedades early-boot do SurfaceFlinger e ART GC
├── tests/                   # Suíte de testes unitários (service, super_eco, wifi_roam)
├── uninstall.sh             # Limpeza segura do Super Eco e remoção do APK companheiro
└── wifi_roam.sh             # Sentinela automático de troca de Wi-Fi (sala <-> quarto)
```

---

## 3. Ciclo de Vida e Fluxo de Execução do Sentinela

O script principal (`service.sh`) atua em duas etapas complementares:

### Etapa 1 — Calibração Pós-Boot (Executada uma única vez)
1. **Aguardar Boot Completo:** O script aguarda `sys.boot_completed=1` com timeout de segurança de 90 segundos.
2. **CPU & EAS Schedtune:** Ajusta `up_rate_limit_us=500` (0.5ms) e `down_rate_limit_us=10000` (10ms) nos núcleos, eleva `schedtune.prefer_idle=1` e `schedtune.boost=10` no cgroup `top-app`, com reaplicação em tela acesa via `apply_awake_sched_profile` contra resets do HyperHAL ao acordar.
3. **GPU Adreno 650:** Altera `/sys/class/kgsl/kgsl-3d0/idle_timer` para 80ms em repouso e libera `force_bus_on`/`force_rail_on`/`force_clk_on` (`0`) fora da câmera para permitir power collapse, ativando-os apenas em preview ativo.
4. **SurfaceFlinger:** Aplica offsets de renderização e habilita `latch_unsignaled` contra micro-jitter (sem `disable_backpressure`).
5. **Kernel VM & RAM Contígua:** Configura `min_free_kbytes=65536` (64MB), `watermark_scale_factor=50`, `watermark_boost_factor=0`, `vfs_cache_pressure=60`, `swappiness=40`, `dirty_expire=500` (5s), `dirty_writeback=1000` (10s) e ZRAM `page-cluster=0`.
6. **SLMK & Multitarefa:** Calibração para 6GB RAM reais (`dha_cached_max=14`, `dha_empty_max=10`, `use_bg_keeping_policy=false`, `dha_cached_min=8`, `swap_free_low_percentage=25`).
7. **Armazenamento UFS 3.1:** Altera `/sys/block/sd*/queue/scheduler` para `deadline` (`read_expire=100ms`, `write_expire=1000ms`, `rq_affinity=2`, `nr_requests=256`, `iostats=0`).
8. **Input Booster:** Parametriza `/sys/class/input_booster/touch/head` para 1.80GHz imediato nos núcleos Big (`200 1804800 1017 2 5`).
9. **Rede TCP:** Define `tcp_no_metrics_save=1`, `tcp_slow_start_after_idle=0`, `tcp_fastopen=3` e backlog ampliado.
10. **Telemetria:** Desativa daemons `cnss_diag`, `ipacm-diag` e buffers de rastreamento `Perfetto`.
11. **Bateria e Doze:** Otimiza deep sleep e desativa varreduras Wi-Fi agressivas com tela apagada.
12. **Firewall Local:** Isola o aplicativo `dynamicSpot` permitindo tráfego somente em loopback (`127.0.0.1`).
13. **Câmera Stock & Preferências:** Remove `camxoverridesettings.txt` e limpa tags órfãs do CamX (`0x80640001`). Calibra `/data/data/com.sec.android.app.camera/shared_prefs/com.sec.android.app.camera_preferences.xml` desligando `qr_code_detection` (eliminando OCR em preview), `scene_optimizer`, e filtros de embelezamento.
14. **Priorização em Tempo Real & CFS Shares:** Eleva para `nice -20` os daemons da biometria óptica, áudio DSP e Câmera (`com.sec.android.app.camera`, `cameraserver` e `vendor.samsung.hardware.camera.provider@4.0-service_64`); define `cpu.shares: 8192` para `camera-daemon` e `top-app`.
15. **WhatsApp:** Mantém apenas o banco de dados ativo e o último histórico diário, prevenindo acúmulo de múltiplos gigabytes residuais.

### Etapa 2 — Sentinela Nativamente Orientado a Eventos (Futex do Kernel)
* **Sentinela de Câmera (0ms de Latência & Fluidez na Troca de Lentes):**
  * Aguarda mudanças na propriedade `service.camera.running` via futex do kernel (`resetprop -w`), eliminando loops de polling e consumo de CPU em repouso.
  * No exato microsegundo em que o app abre: eleva `top-app/schedtune.boost` para 35, sobe a frequência mínima de Little para 1.61 GHz, Big para 2.25 GHz e Prime para 2.65 GHz, fixa a GPU Adreno 650 em 490 MHz (`idle_timer: 100ms`), e aplica `nice -20`.
  * Ao fechar a câmera: restaura frequências mínimas de repouso (300/710/845 MHz), GPU para 305 MHz (`idle_timer: 80ms`), boost normal e dispara compactação assíncrona.
* **Sentinela de Gravação 4K 60fps:**
  * Escuta `service.camera.rec.running` via futex. Ao gravar em 4K60, sobe Big para 2.42 GHz, Prime para 2.84 GHz e GPU para 587 MHz sustentados.
* **Manutenção Periódica (a cada 60s):**
  * Audita `CmaFree`. Se < 60 MB e câmera inativa, executa desfragmentação preventiva.
  * Durante tela apagada (`mWakefulness=Asleep`): executa `sm fstrim` silenciosamente a cada 24 horas.

---

## 4. Restrições Críticas de Hardware, SO e Ambiente

* **Dispositivo Alvo Estrito:** Samsung Galaxy S20 FE 5G (`SM-G780G` / `r8q`).
* **SoC:** Qualcomm Snapdragon 865 (SM8250 - 1x Prime Kryo 585 @ 2.84GHz, 3x Gold Kryo 585 @ 2.42GHz, 4x Silver Kryo 585 @ 1.80GHz).
* **GPU:** Adreno 650.
* **Memória RAM:** 6GB LPDDR5 (`MemTotal` ~5.5 GB + 512 MB Rbin).
* **Armazenamento:** 128GB UFS 3.1.
* **Sistema Operacional:** Stock One UI 5.1 baseada em Android 13 (`G780GXXSHEYJ1`, CSC `ZTO`). Kernel Linux 4.19.113.
* **Gerenciador de Root Suportado:** Magisk v24+ (testado em v28/v31), KernelSU v0.9+, APatch.
* **Proibição de Alteração de Partição de Sistema:** O módulo opera em espaço de usuário e nós do kernel (`sysfs`/`procfs`), preservando integridade das partições de leitura (`/system`, `/vendor`, `/product`).

---

## 5. Configurações Globais, Kernel e Sysfs

| Subsistema | Caminho / Parâmetro | Valor Calibrado | Justificativa |
| :--- | :--- | :--- | :--- |
| **CPU LITTLE** | `/sys/devices/system/cpu/cpufreq/policy0/schedutil/up_rate_limit_us` | `1000` (1ms) | Resposta tátil imediata |
| **CPU BIG** | `/sys/devices/system/cpu/cpufreq/policy4/schedutil/up_rate_limit_us` | `1000` (1ms) | Prevenção de micro-engasgos |
| **EAS Schedtune**| `/dev/stune/top-app/schedtune.prefer_idle` | `1` | Aloca threads de tela em núcleos ociosos |
| **EAS Schedtune**| `/dev/stune/top-app/schedtune.boost` | `10` (20 em gravação) | Priorização de threads da UI/CamX |
| **GPU Adreno** | `/sys/class/kgsl/kgsl-3d0/idle_timer` | `80` (80ms) | Sustenta 120Hz sem oscilação |
| **RAM VM** | `/proc/sys/vm/min_free_kbytes` | `98304` (96MB) | Reserva ordens 4-10 para buffers de 24.57MB |
| **RAM VM** | `/proc/sys/vm/watermark_scale_factor` | `100` | Ativa kswapd suavemente sem pausas de thread |
| **RAM VM** | `/proc/sys/vm/dirty_expire_centisecs` | `500` (5s) | Descarrega escritas sem congelamento |
| **RAM VM** | `/proc/sys/vm/dirty_writeback_centisecs` | `1000` (10s) | Intervalo de writeback contínuo |
| **UFS 3.1** | `/sys/block/sd*/queue/scheduler` | `deadline` | Elimina latência de espera do `cfq` rotacional |
| **UFS 3.1** | `/sys/block/sd*/queue/iosched/read_expire` | `100` (100ms) | Prioridade de leitura para apps e DBs |
| **Input Booster**| `/sys/class/input_booster/touch/head` | `150 1459200 1017 2 5` | Eleva clock para 1.46GHz no 1º ms do toque |
| **Biometria** | Daemon `vendor.samsung.hardware.biometrics.fingerprint@3.0-service` | `nice -20` | Desbloqueio óptico instantâneo |
| **Áudio DSP** | `audioserver`, `adsprpcd` | `nice -20` | Zero latência e sem engasgos no Viper4Android |
| **CamX Overrides**| `/data/vendor/camera/camxoverridesettings.txt` | `EISV3Enable=FALSE` | Remove VDIS instável; OIS mecânico 100% ativo |

---

## 6. Instruções Críticas para IAs que Modificarem Este Código

* **O QUE NUNCA FAZER:**
  1. **NUNCA desativar o OIS físico magnético:** O estabilizador mecânico das lentes principal e telefoto é essencial. Nunca desative o driver mecânico; a única coisa desativada é o VDIS de software que conflita com o CamX.
  2. **NUNCA reduzir `min_free_kbytes` abaixo de 64MB:** Menos de 64MB recria imediatamente a fragmentação de memória contígua e faz a câmera congelar no primeiro segundo de 4K 60fps.
  3. **NUNCA usar comandos `sleep` curtos (< 1s) em loops com tela apagada:** O sentinela em Deep Sleep DEVE dormir por pelo menos 3 segundos para garantir consumo de bateria rigorosamente zero.
  4. **NUNCA tentar alterar partições de sistema em modo de montagem read-write:** O dispositivo usa segurança EROFS/ext4 em system-as-root. Mantenha as modificações restritas a `/data/` e nós virtuais `/proc/` e `/sys/`.
  5. **NUNCA apagar dados do usuário em scripts de manutenção:** Arquivos de backup do WhatsApp devem preservar estritamente o banco ativo e o último histórico (`msgstore.db` + 1 `.crypt14`).
* **Comandos de Empacotamento:**
  - Para gerar o pacote flashable `.zip`:
    ```bash
    ./build.sh
    ```
  - Para testar e instalar diretamente no celular conectado via ADB:
    ```bash
    adb push dist/s20fe-stock-tune-v4.1.zip /data/local/tmp/mod.zip
    adb shell "su -c 'magisk --install-module /data/local/tmp/mod.zip; rm -f /data/local/tmp/mod.zip'"
    ```

---

## 7. Histórico de Versões e Decisões Críticas Recentes

* **v4.3 (2026-12-03):**
  - GPU Adreno 650 power collapse em repouso/Doze (`force_bus_on/rail_on/clk_on=0` no boot e `restore_idle_clocks`, ligando somente em preview da câmera).
  - Detecção correta de `Dozing` junto a `Asleep` no loop de manutenção (`detect_screen_asleep`), zero `pm` spam e proteção seletiva de RAM/ION na câmera (`trim_apps_if_low_mem`).
  - Boost do controlador UFS 3.1 (`1d84000.ufshc` a 300 MHz) na câmera, `vfs_cache_pressure=60`, defesa de `schedutil/down_rate_limit_us=10000` e `top-app/schedtune.boost=10` contra reset do HyperHAL, e anti-ping-pong com confirmação em 2 leituras + cooldown 60s em `wifi_roam.sh`.

* **v4.2 (2026-11-27):**
  - Adição do modo ativável **Super Economia de Bateria** (`super_eco.sh`, `action.sh`) e do companion app **Quick Settings Tile** (`SuperEcoTile.apk`) para ligar/desligar com 1 toque na barra da One UI.
  - Desligado por padrão no boot (`s20fe.super_eco=0`); reduz tela para 60Hz, desativa AOD e scans de background, contém tetos de CPU/GPU e `force_*_on`, preservando música com tela desligada e liberando hardware ao abrir a câmera.

* **v4.1 (2026-11-17):**
  - Otimização cirúrgica para fluidez máxima na alternância entre lentes (0.5x, 1.0x, 3.0x).
  - Elevação do piso de clock da GPU Adreno 650 para 490 MHz durante preview de câmera com `idle_timer: 100ms`, garantindo crossfade sem descarte de quadros.
  - Sustentação de CPU Little 1.61 GHz, Big 2.25 GHz e Prime 2.65 GHz durante uso da câmera com `schedtune.boost: 35`.
  - Concessão de peso máximo CFS (`cpu.shares: 8192`) para `camera-daemon` e `top-app`.
  - Calibração de Input Booster para 1.80 GHz instantâneo ao toque.
  - Priorização real-time (`nice -20`) para processos de câmera e hardware provider.
  - Gravação 4K60 calibrada com Big 2.42 GHz, Prime 2.84 GHz e GPU 587 MHz.
* **v4.0 (2026-11-17):**
  - Resolução definitiva de engasgos na abertura da câmera pelo desligamento do OCR de QR Code (`qr_code_detection: 0`) nas preferências.
  - Remoção de tags órfãs do CamX (`EISV3Enable` / `0x80640001`) e eliminação de `camxoverridesettings.txt`.
  - Sentinela baseado 100% em futex (`resetprop -w`) para resposta com 0 ms de latência.
  - Ajuste de marcas d'água LMKD (`min_free_kbytes: 64MB`, `watermark_scale_factor: 50`).
* **v3.9 (2026-11-17):**
  - Implementado o agendador solid-state Deadline no UFS 3.1 com expiração de leitura de 100ms.
  - Calibrado Input Booster para 1.46 GHz no primeiro toque.
  - Priorização em tempo real (`nice -20`) para biometria óptica sobre a tela e áudio DSP Hexagon.
  - Sentinela de desfragmentação preventiva de CMA quando `CmaFree < 60MB`.
  - Agendador noturno de auto-trim silencioso via `sm fstrim` a cada 24 horas durante repouso.
* **v3.8 (2026-11-17):**
  - Resolução definitiva do congelamento em 4K 60fps através da proteção de ordens 4 a 10 no alocador de páginas do kernel (`min_free_kbytes: 96MB`).
  - Troca direta de sensores para eliminação da hesitação na lente telefoto 3x óptica.
  - Neutralização de conflito do VDIS de perspectiva com persistência de `EISV3Enable=FALSE` e preservação integral do OIS magnético por hardware.
