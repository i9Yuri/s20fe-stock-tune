package com.antigravity.supereco;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.res.ColorStateList;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.graphics.drawable.StateListDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.view.Gravity;
import android.view.HapticFeedbackConstants;
import android.view.View;
import android.view.WindowManager;
import android.widget.ArrayAdapter;
import android.widget.Button;
import android.widget.ListView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.Switch;
import android.widget.TextView;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.text.DateFormat;
import java.util.Collections;
import java.util.Date;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class MainActivity extends Activity {
    private static final String[] HEADINGS = {
        "Painel Vivo", "Bateria & Saúde", "Controles", "Manutenção & Backup"
    };
    private static final String[] TABS = {"Painel", "Bateria", "Controles", "Manutenção"};
    private static final String SQLITE_MIME = "application/vnd.sqlite3";
    private static final int EXPORT = 41;
    private static final int RESTORE = 42;
    private int refreshSeconds = DisplayOptions.DEFAULT_SECONDS;
    private static final Locale PT_BR = new Locale("pt", "BR");

    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Button[] tabs = new Button[TABS.length];
    private final int[] scrollOffsets = new int[TABS.length];
    private final Map<String, TextView> liveFields = new HashMap<>();
    private final Runnable liveRefresh = () -> refresh(false);
    private final Runnable retryRefresh = () -> refresh(true);
    private TuneStore store;
    private PowerManager powerManager;
    private LinearLayout body;
    private TextView title;
    private TextView banner;
    private ScrollView scroll;
    private Switch ecoSwitch;
    private int tab;
    private int revision;
    private boolean foreground;
    private boolean busy;
    private boolean refreshing;
    private boolean bindingEco;
    private String notification;
    private boolean notificationError;

    @Override
    protected void onCreate(Bundle savedState) {
        setTheme(R.style.TuneTheme);
        super.onCreate(savedState);
        tab = savedState == null ? 0 : savedState.getInt("tab", 0);
        powerManager = getSystemService(PowerManager.class);
        store = new TuneStore(getApplicationContext());

        LinearLayout root = column();
        root.setBackgroundColor(color(R.color.tune_canvas));
        title = text(29, R.color.tune_text, true);
        if (Build.VERSION.SDK_INT >= 28) title.setAccessibilityHeading(true);
        title.setPadding(dp(20), dp(16), dp(20), dp(12));
        root.addView(title);

        banner = text(14, R.color.tune_muted, false);
        banner.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        banner.setPadding(dp(20), 0, dp(20), dp(8));
        root.addView(banner);

        scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        body = column();
        body.setPadding(dp(20), dp(4), dp(20), dp(24));
        scroll.addView(body);
        root.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));

        LinearLayout navigation = new LinearLayout(this);
        navigation.setPadding(dp(8), dp(8), dp(8), dp(8));
        navigation.setBackgroundColor(color(R.color.tune_surface));
        for (int i = 0; i < tabs.length; i++) {
            final int destination = i;
            Button item = button(TABS[i], () -> {
                if (tab == destination) return;
                selectTab(destination);
                worker.execute(() -> {
                    try {
                        store.setUiTab(destination);
                    } catch (RuntimeException e) {
                        main.post(() -> {
                            if (!isDestroyed()) fail("Não foi possível salvar a aba: " + detail(e));
                        });
                    }
                });
            });
            item.setGravity(Gravity.CENTER);
            item.setTextAlignment(View.TEXT_ALIGNMENT_CENTER);
            item.setTextSize(12);
            item.setPadding(dp(3), 0, dp(3), 0);
            tabs[i] = item;
            navigation.addView(item, new LinearLayout.LayoutParams(0, -2, 1));
        }
        root.addView(navigation);
        setContentView(root);
        selectTab(tab);
        if (savedState == null) {
            final int generation = revision;
            worker.execute(() -> {
                try {
                    int savedTab = store.getUiTab();
                    main.post(() -> {
                        if (!isDestroyed() && revision == generation && tab != savedTab) selectTab(savedTab);
                    });
                } catch (RuntimeException e) {
                    main.post(() -> {
                        if (!isDestroyed()) fail("Não foi possível ler a aba salva: " + detail(e));
                    });
                }
            });
        }
    }

    @Override
    protected void onStart() {
        super.onStart();
        foreground = true;
        refresh(true);
    }

    @Override
    protected void onStop() {
        foreground = false;
        main.removeCallbacks(liveRefresh);
        main.removeCallbacks(retryRefresh);
        super.onStop();
    }

    @Override
    protected void onDestroy() {
        main.removeCallbacksAndMessages(null);
        worker.shutdown();
        super.onDestroy();
    }

    @Override
    protected void onSaveInstanceState(Bundle state) {
        state.putInt("tab", tab);
        super.onSaveInstanceState(state);
    }

    private void selectTab(int destination) {
        scrollOffsets[tab] = scroll.getScrollY();
        tab = destination;
        revision++;
        main.removeCallbacks(liveRefresh);
        main.removeCallbacks(retryRefresh);
        title.setText(HEADINGS[tab]);
        for (int i = 0; i < tabs.length; i++) {
            tabs[i].setSelected(i == tab);
            tabs[i].setBackground(interactiveSurface(i == tab ? R.color.tune_selected : R.color.tune_surface));
        }
        body.removeAllViews();
        message(body, "Carregando dados…");
        updateBanner();
        if (foreground) {
            refresh(true);
        }
    }

    private void refresh(boolean rebuild) {
        if (!foreground || worker.isShutdown()) return;
        if (!powerManager.isInteractive() || refreshing || busy) {
            scheduleRefresh();
            return;
        }
        refreshing = true;
        final int requestedTab = tab;
        final int generation = revision;
        worker.execute(() -> {
            Screen screen = new Screen();
            try {
                screen.values = RootBridge.snapshot();
            } catch (Exception e) {
                screen.rootError = "Não foi possível consultar o módulo: " + detail(e);
            }
            if (rebuild || requestedTab != 0) {
                try {
                    screen.settings = store.getSettings();
                    screen.refreshSeconds = store.getRefreshSeconds();
                    if (requestedTab == 1) {
                        screen.summary = store.summary();
                        screen.history = store.history();
                        screen.samples = store.samples();
                    } else if (requestedTab == 3) {
                        screen.events = store.events();
                    }
                } catch (Exception e) {
                    screen.storageError = "Não foi possível ler o histórico: " + detail(e);
                }
            }
            main.post(() -> {
                refreshing = false;
                if (!foreground || isDestroyed()) return;
                if (generation != revision) {
                    refresh(true);
                    return;
                }
                if (rebuild) {
                    refreshSeconds = screen.refreshSeconds;
                    render(screen);
                } else {
                    updateLive(screen);
                }
                scheduleRefresh();
            });
        });
    }

    private void scheduleRefresh() {
        main.removeCallbacks(liveRefresh);
        main.removeCallbacks(retryRefresh);
        if (foreground && powerManager.isInteractive()) {
            if (tab == 0) main.postDelayed(liveRefresh, refreshSeconds * 1000L);
            else if (busy || refreshing) main.postDelayed(retryRefresh, 1000L);
        }
    }

    private void render(Screen data) {
        body.removeAllViews();
        liveFields.clear();
        ecoSwitch = null;
        if (data.rootError != null) error(body, data.rootError);
        if (data.storageError != null) error(body, data.storageError);
        switch (tab) {
            case 0: renderLive(data); break;
            case 1: renderBattery(data); break;
            case 2: renderControls(data); break;
            default: renderMaintenance(data);
        }
        scroll.post(() -> scroll.scrollTo(0, scrollOffsets[tab]));
    }

    private void renderLive(Screen data) {
        LinearLayout overview = card();
        liveField(overview, "Perfil em execução", "profile", true);
        liveField(overview, "Versão instalada", "module_version", false);
        ecoSwitch = switchControl(overview, "Super Eco", data.setting("eco"),
                enabled -> apply("eco", enabled ? "1" : "0", "Super Eco"));
        ecoSwitch.setEnabled(data.available("eco") && !busy);
        body.addView(overview);
        section("Bateria");
        LinearLayout gauges = card();
        LinearLayout row = new LinearLayout(this);
        LinearLayout power = column();
        LinearLayout temperature = column();
        row.addView(power, new LinearLayout.LayoutParams(0, -2, 6));
        row.addView(temperature, new LinearLayout.LayoutParams(0, -2, 5));
        liveField(power, "Potência na bateria", "watts", true);
        liveField(temperature, "Temperatura", "temperature", true);
        gauges.addView(row);
        liveField(gauges, "Carga", "battery_line", false);
        body.addView(gauges);
        section("Frequências e rede");
        LinearLayout system = card();
        liveField(system, "CPU Little / Big / Prime", "cpu", false);
        liveField(system, "GPU", "gpu", false);
        liveField(system, "Rede ativa", "network", false);
        liveField(system, "Sinal Wi-Fi", "wifi_rssi", false);
        liveField(system, "Última consulta", "updated", false);
        body.addView(system);
        updateLive(data);
    }

    private void updateLive(Screen data) {
        Map<String, String> values = data.values;
        liveValue("profile", profile(value(values, "profile")));
        liveValue("module_version", value(values, "module_version"));
        Double current = number(values.get("current_ua"));
        Double voltage = number(values.get("voltage_uv"));
        liveValue("watts", current == null || voltage == null ? "Indisponível"
                : decimal(current * voltage / 1_000_000_000_000d, "%+.2f W"));
        liveValue("temperature", scaled(values, "temp_deci", 10, "%.1f °C"));
        liveValue("battery_line", withUnit(values, "level", "%") + "  "
                + chargeStatus(value(values, "charge_status")));
        liveValue("cpu", scaled(values, "cpu_little_khz", 1000, "%.0f") + " / "
                + scaled(values, "cpu_big_khz", 1000, "%.0f") + " / "
                + scaled(values, "cpu_prime_khz", 1000, "%.0f MHz"));
        liveValue("gpu", scaled(values, "gpu_hz", 1_000_000, "%.0f MHz"));
        liveValue("network", value(values, "network"));
        liveValue("wifi_rssi", withUnit(values, "wifi_rssi", " dBm"));
        liveValue("updated", data.rootError == null
                ? DateFormat.getTimeInstance(DateFormat.MEDIUM, PT_BR).format(new Date())
                : "Falha na consulta");
        if (ecoSwitch != null) {
            bindingEco = true;
            ecoSwitch.setEnabled(data.available("eco") && !busy);
            ecoSwitch.setChecked("1".equals(data.setting("eco")));
            bindingEco = false;
        }
        updateDisplayPreference(data.setting("eco"));
        if (data.rootError != null && notification == null) {
            banner.setText(data.rootError);
            banner.setTextColor(color(R.color.tune_error));
            banner.setVisibility(View.VISIBLE);
        } else {
            updateBanner();
        }
    }

    private void renderBattery(Screen data) {
        LinearLayout health = card();
        metric(health, "Saúde estimada", scaled(data.summary, "health_pct", 1, "%.1f%%"), true);
        metric(health, "Capacidade estimada", scaled(data.summary, "capacity_mah", 1, "%.0f mAh")
                + " / " + withUnit(data.summary, "design_mah", " mAh de projeto"), false);
        metric(health, "Ciclos de bateria (sistema)", value(data.values, "battery_cycle"), false);
        metric(health, "Resistência interna estimada", scaled(data.summary, "resistance_mohm", 1, "%.0f mΩ"), false);
        metric(health, "Sessões usadas na estimativa", value(data.summary, "calibration_sessions"), false);
        body.addView(health);
        section("Limite de carga");
        LinearLayout charging = card();
        metric(charging, "Carga agora", withUnit(data.values, "level", "%") + "  "
                + chargeStatus(value(data.values, "charge_status")), false);
        if ("1".equals(data.values.get("charge_limit_supported"))) {
            metric(charging, "Limite no kernel", withUnit(data.values, "charge_limit_actual", "%"), false);
            slider(charging, "Limite de carga", "charge_limit", data.setting("charge_limit"),
                    20, 100, " %", "A carga pausa ao atingir o limite.", true);
        } else {
            message(charging, "Controle de carga indisponível no kernel ou sem acesso root.");
        }
        body.addView(charging);

        section("Temperatura e corrente");
        LinearLayout trends = card();
        graph(trends, "Temperatura", data.samples, "temp_deci", 10, "°C", R.color.tune_temperature);
        graph(trends, "Corrente", data.samples, "current_ua", 1000, "mA", R.color.tune_accent);
        body.addView(trends);
        section("Carga e consumo");
        LinearLayout rates = card();
        metric(rates, "Carga média", scaled(data.summary, "charge_pct_hour", 1, "%.1f %%/h"), false);
        metric(rates, "Dreno com tela ligada", scaled(data.summary, "active_drain_pct_hour", 1, "%.1f %%/h"), false);
        metric(rates, "Dreno com tela apagada", scaled(data.summary, "idle_drain_pct_hour", 1, "%.1f %%/h"), false);
        String wakes = data.summary.getOrDefault("wake_sources", data.values.get("wake_sources"));
        metric(rates, "Fontes de despertar registradas", display(wakes).replace(";", "\n"), false);
        if (wakes != null) message(rates, "Contagens do kernel. Veja as sessões para comparar o consumo em repouso.");
        body.addView(rates);
        section("Sessões recentes");
        rows(data.history, "Nenhuma sessão concluída ainda.", true);
        updateDisplayPreference(data.setting("eco"));
    }

    private void renderControls(Screen data) {
        section("Painel Vivo");
        LinearLayout refresh = card();
        refresh.addView(button("Intervalo de atualização  ·  " + refreshSeconds + " s", this::chooseRefreshInterval));
        message(refresh, "Aplica às consultas do Painel Vivo enquanto a tela estiver ativa.");
        body.addView(refresh);

        section("Botão lateral");
        LinearLayout side = card();
        slider(side, "Duração da pressão", "side_ms", data.setting("side_ms"), 200, 500, " ms",
                "Toques curtos continuam apagando a tela.", data.available("side_ms"));
        toggle(side, data, "Ignorar com a tela apagada", "side_screen");
        if (value(data.values, "side_apply_status").contains("reboot_required")) {
            message(side, "Reinicie o aparelho para que a Samsung carregue o novo tempo.");
        }
        Button test = button("Ver teste do botão", () -> run(() ->
                RootBridge.testSide(), "Consultando teste…"));
        test.setEnabled(data.rootError == null && !busy);
        message(side, "Faça um toque no botão lateral e abra o teste para ver a última medição disponível.");
        side.addView(test);
        body.addView(side);

        section("Câmera");
        LinearLayout camera = card();
        toggle(camera, data, "Perfil da câmera", "camera_boost");
        toggle(camera, data, "Perfil de gravação 4K60", "record_boost");
        if ("1".equals(data.values.get("qr_scan_supported"))) {
            toggle(camera, data, "Leitura nativa de QR Code", "qr_scan");
        } else {
            message(camera, "Preferência de QR Code da Câmera Samsung indisponível.");
        }
        body.addView(camera);

        section("Wi-Fi e dados móveis");
        LinearLayout network = card();
        toggle(network, data, "Troca automática entre redes", "wifi_roam");
        networkChoice(network, "Primeira rede", "wifi_first", data);
        networkChoice(network, "Segunda rede", "wifi_second", data);
        slider(network, "Margem para troca", "wifi_gain", data.setting("wifi_gain"),
                8, 30, " dB", "Vantagem mínima de sinal exigida para alternar.", data.available("wifi_gain"));
        Button restart = button("Reiniciar dados móveis", () -> new AlertDialog.Builder(this)
                .setTitle("Reiniciar dados móveis?")
                .setMessage("A conexão móvel poderá ser interrompida por alguns segundos.")
                .setNegativeButton("Cancelar", null)
                .setPositiveButton("Reiniciar", (dialog, which) -> run(() -> {
                    RootBridge.restartMobile();
                    store.recordEvent("rede", "Pilha de dados móveis reiniciada.");
                    return "Reinício da pilha de dados móveis enviado.";
                }, "Reiniciando dados móveis…")).show());
        restart.setEnabled(data.rootError == null && !busy);
        network.addView(restart);
        body.addView(network);

        section("Áudio Bluetooth");
        LinearLayout audio = card();
        toggle(audio, data, "Compatibilidade com ViPER4Android", "viper");
        message(audio, "A alteração pode exigir reinício para entrar em vigor.");
        body.addView(audio);
    }

    private void chooseRefreshInterval() {
        android.widget.EditText field = new android.widget.EditText(this);
        field.setInputType(android.text.InputType.TYPE_CLASS_NUMBER);
        field.setText(Integer.toString(refreshSeconds));
        field.setSelectAllOnFocus(true);
        field.setContentDescription("Intervalo em segundos");
        LinearLayout content = column();
        content.setPadding(dp(24), dp(4), dp(24), 0);
        content.addView(field);
        AlertDialog dialog = new AlertDialog.Builder(this)
                .setTitle("Intervalo de atualização")
                .setMessage("Escolha de 2 a 300 segundos.")
                .setView(content).setNegativeButton("Cancelar", null)
                .setPositiveButton("Salvar", null).create();
        dialog.show();
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            int seconds;
            try {
                seconds = Integer.parseInt(field.getText().toString());
            } catch (NumberFormatException ignored) {
                field.setError("Digite um número de 2 a 300.");
                return;
            }
            if (!DisplayOptions.valid(seconds)) {
                field.setError("Digite um número de 2 a 300.");
                return;
            }
            dialog.dismiss();
            run(() -> {
                store.setRefreshSeconds(seconds);
                return "Intervalo salvo em " + seconds + " s.";
            }, "Salvando intervalo…");
        });
    }

    private void renderMaintenance(Screen data) {
        section("Rotinas automáticas");
        LinearLayout policies = card();
        toggle(policies, data, "Limpar backups redundantes do WhatsApp", "whatsapp_cleanup");
        metric(policies, "Espaço liberado registrado", space(data.values.get("cleanup_bytes")), false);
        for (Map<String, String> action : data.events) {
            if ("whatsapp".equals(action.get("kind"))) {
                metric(policies, "Última limpeza", moment(action.get("time_ms")), false);
                break;
            }
        }
        toggle(policies, data, "Bloquear rede do dynamicSpot", "dynamicspot_block");
        toggle(policies, data, "Bloquear telemetria", "telemetry_block");
        body.addView(policies);

        section("Arquivo único");
        LinearLayout backup = card();
        message(backup, "Configurações e histórico de bateria em um arquivo SQLite.");
        Button export = button("Exportar backup", () -> pickBackup(EXPORT));
        Button restore = button("Restaurar backup", () -> pickBackup(RESTORE));
        export.setEnabled(!busy);
        restore.setEnabled(!busy && data.rootError == null);
        backup.addView(export);
        backup.addView(restore);
        body.addView(backup);

        section("Registro de atividades");
        rows(data.events, "Nenhuma ação registrada ainda.", false);
        String moduleLog = data.values.get("module_log");
        if (moduleLog != null && !moduleLog.isEmpty()) {
            section("Atividade do módulo");
            LinearLayout activity = card();
            for (String entry : moduleLog.split("\n")) {
                if (!entry.trim().isEmpty()) message(activity, entry);
            }
            body.addView(activity);
        }
    }

    private void toggle(LinearLayout parent, Screen data, String label, String key) {
        Switch control = switchControl(parent, label, data.setting(key),
                enabled -> apply(key, enabled ? "1" : "0", label));
        control.setEnabled(data.available(key) && !busy);
    }

    private void networkChoice(LinearLayout parent, String label, String key, Screen data) {
        String current = data.setting(key);
        Button select = button(label + " — " + display(current), () -> {
            final int generation = revision;
            notification = "Consultando redes salvas…";
            notificationError = false;
            updateBanner();
            worker.execute(() -> {
                try {
                    List<String> networks = RootBridge.savedNetworks();
                    main.post(() -> {
                        if (!foreground || isDestroyed()) return;
                        notification = null;
                        updateBanner();
                        if (generation != revision) return;
                        if (networks.isEmpty()) {
                            notification = "Nenhuma rede Wi-Fi salva foi encontrada.";
                            updateBanner();
                            return;
                        }
                        String[] names = networks.toArray(new String[0]);
                        new AlertDialog.Builder(this).setTitle(label)
                                .setSingleChoiceItems(names, networks.indexOf(current), (dialog, index) -> {
                                    dialog.dismiss();
                                    apply(key, names[index], label);
                                }).setNegativeButton("Cancelar", null).show();
                    });
                } catch (Exception e) {
                    main.post(() -> fail("Redes salvas indisponíveis: " + detail(e)));
                }
            });
        });
        select.setEnabled(data.available(key) && !busy);
        parent.addView(select);
    }

    private void pickBackup(int request) {
        Intent intent = new Intent(request == EXPORT
                ? Intent.ACTION_CREATE_DOCUMENT : Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType(request == EXPORT ? SQLITE_MIME : "*/*");
        if (request == EXPORT) intent.putExtra(Intent.EXTRA_TITLE, "stock_tune_state.db");
        try {
            startActivityForResult(intent, request);
        } catch (android.content.ActivityNotFoundException e) {
            fail("Nenhum seletor de arquivos disponível.");
        }
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (result != RESULT_OK || data == null || data.getData() == null) return;
        Uri uri = data.getData();
        if (request == EXPORT) {
            run(() -> {
                try (OutputStream out = getContentResolver().openOutputStream(uri, "wt")) {
                    if (out == null) throw new IOException("Arquivo indisponível");
                    store.exportTo(out);
                }
                return "Backup exportado.";
            }, "Exportando backup…");
        } else if (request == RESTORE) {
            new AlertDialog.Builder(this).setTitle("Restaurar este backup?")
                    .setMessage("O histórico e as configurações deste aparelho serão substituídos após a validação do arquivo.")
                    .setNegativeButton("Cancelar", null)
                    .setPositiveButton("Restaurar", (dialog, which) -> run(() -> {
                        try (InputStream in = getContentResolver().openInputStream(uri)) {
                            if (in == null) throw new IOException("Arquivo indisponível");
                            store.restoreFrom(in, RootBridge::apply);
                        }
                        return "Backup restaurado e configurações aplicadas.";
                    }, "Validando e restaurando…")).show();
        }
    }

    private void apply(String key, String value, String label) {
        run(() -> {
            store.applySettings(Collections.singletonMap(key, value), RootBridge::apply);
            store.recordEvent("controle", label + " atualizado.");
            return label + " atualizado.";
        }, "Aplicando " + label + "…");
    }

    private void run(Operation operation, String progress) {
        if (busy || worker.isShutdown()) return;
        busy = true;
        notification = progress;
        notificationError = false;
        setControlsEnabled(body, false);
        updateBanner();
        worker.execute(() -> {
            String result;
            boolean failed = false;
            try {
                result = operation.execute();
            } catch (Exception e) {
                result = "Falha: " + detail(e);
                failed = true;
            }
            String text = result;
            boolean error = failed;
            main.post(() -> {
                if (isDestroyed()) return;
                busy = false;
                notification = text;
                notificationError = error;
                updateBanner();
                scrollOffsets[tab] = scroll.getScrollY();
                revision++;
                refresh(true);
            });
        });
    }

    private void fail(String error) {
        notification = error;
        notificationError = true;
        updateBanner();
    }

    private void setControlsEnabled(View view, boolean enabled) {
        if (view instanceof Button || view instanceof Switch || view instanceof SeekBar) {
            view.setEnabled(enabled);
        }
        if (view instanceof LinearLayout) {
            LinearLayout group = (LinearLayout) view;
            for (int i = 0; i < group.getChildCount(); i++) {
                setControlsEnabled(group.getChildAt(i), enabled);
            }
        }
    }

    private void updateBanner() {
        banner.setVisibility(notification == null ? View.GONE : View.VISIBLE);
        banner.setText(notification);
        banner.setTextColor(color(notificationError ? R.color.tune_error : R.color.tune_muted));
    }

    private void updateDisplayPreference(String eco) {
        WindowManager.LayoutParams window = getWindow().getAttributes();
        float request = 0;
        if ("0".equals(eco) && !powerManager.isPowerSaveMode()) {
            for (android.view.Display.Mode mode : getWindowManager().getDefaultDisplay().getSupportedModes()) {
                if (Math.abs(mode.getRefreshRate() - 120f) < .15f) {
                    request = mode.getRefreshRate();
                    break;
                }
            }
        }
        if (window.preferredRefreshRate != request) {
            window.preferredRefreshRate = request;
            getWindow().setAttributes(window);
        }
    }

    private void slider(LinearLayout parent, String label, String key, String current,
                        int min, int max, String suffix, String hint, boolean available) {
        Double measured = number(current);
        final int initial = measured == null ? min : Math.min(max, Math.max(min, measured.intValue()));
        TextView title = text(15, R.color.tune_text, true);
        title.setText(label + " — " + (available ? initial + suffix : "Indisponível"));
        parent.addView(title);
        SeekBar seek = new SeekBar(this);
        seek.setMax(max - min);
        seek.setProgress(initial - min);
        seek.setContentDescription(label);
        seek.setMinimumHeight(dp(48));
        seek.setEnabled(available && !busy);
        parent.addView(seek);
        Button commit = button("Aplicar " + label.toLowerCase(PT_BR),
                () -> apply(key, String.valueOf(min + seek.getProgress()), label));
        commit.setEnabled(false);
        seek.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override public void onStartTrackingTouch(SeekBar bar) { }
            @Override public void onStopTrackingTouch(SeekBar bar) { }
            @Override public void onProgressChanged(SeekBar bar, int value, boolean fromUser) {
                int requested = value + min;
                title.setText(label + " — " + requested + suffix);
                commit.setEnabled(available && !busy && requested != initial);
            }
        });
        message(parent, hint);
        parent.addView(commit);
    }

    private Switch switchControl(LinearLayout parent, String label, String current, Toggle toggle) {
        Switch control = new Switch(this);
        control.setMinHeight(dp(52));
        control.setText(label);
        control.setTextSize(15);
        control.setTextColor(color(R.color.tune_text));
        control.setSwitchPadding(dp(12));
        control.setPadding(dp(4), dp(6), dp(4), dp(6));
        control.setBackground(interactiveSurface(R.color.tune_surface));
        control.setChecked("1".equals(current));
        control.setOnCheckedChangeListener((button, checked) -> {
            if (bindingEco || busy) return;
            button.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK);
            toggle.changed(checked);
        });
        parent.addView(control);
        return control;
    }

    private void rows(List<Map<String, String>> records, String empty, boolean history) {
        LinearLayout container = card();
        if (records.isEmpty()) {
            message(container, empty);
        } else {
            int shown = Math.min(records.size(), 12);
            for (int i = 0; i < shown; i++) {
                Map<String, String> row = records.get(i);
                if (i != 0) {
                    View divider = new View(this);
                    divider.setBackgroundColor(color(R.color.tune_border));
                    container.addView(divider, new LinearLayout.LayoutParams(-1, dp(1)));
                }
                if (history) {
                    metric(container, sessionType(value(row, "mode")),
                            sessionDetails(row), false);
                } else {
                    metric(container, moment(row.get("time_ms")), display(row.get("detail")), false);
                }
            }
        }
        if (records.size() > 12) {
            String label = history ? "Ver todas as sessões recentes" : "Ver registro completo";
            container.addView(button(label, () -> openRecords(label, records, history)));
        }
        body.addView(container);
    }

    private void openRecords(String title, List<Map<String, String>> records, boolean history) {
        java.util.ArrayList<String> entries = new java.util.ArrayList<>();
        for (Map<String, String> record : records) {
            entries.add(history ? sessionType(value(record, "mode")) + "\n" + sessionDetails(record)
                    : moment(record.get("time_ms")) + "\n" + display(record.get("detail")));
        }
        ListView list = new ListView(this);
        list.setAdapter(new ArrayAdapter<>(this, android.R.layout.simple_list_item_1, entries));
        new AlertDialog.Builder(this).setTitle(title).setView(list)
                .setPositiveButton("Fechar", null).show();
    }

    private void graph(LinearLayout parent, String name, List<Map<String, String>> records,
                       String key, int scale, String unit, int colorResource) {
        TextView label = text(15, R.color.tune_text, true);
        label.setText(name + " (" + unit + ")");
        parent.addView(label);
        List<TrendView.Sample> points = new java.util.ArrayList<>();
        for (Map<String, String> record : records) {
            Double value = number(record.get(key));
            Double timestamp = number(record.get("time_ms"));
            if (value != null && timestamp != null) {
                points.add(new TrendView.Sample(timestamp.longValue(), value / scale));
            }
        }
        if (points.isEmpty()) {
            message(parent, "Aguardando amostras.");
            return;
        }
        TextView detail = text(14, R.color.tune_text, false);
        detail.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        TrendView trend = new TrendView(this, points, color(colorResource),
                color(R.color.tune_border), color(R.color.tune_muted), unit);
        trend.setContentDescription(name + ". Eixo horizontal: data e horário. Toque para selecionar uma amostra.");
        parent.addView(trend, new LinearLayout.LayoutParams(-1, dp(154)));
        parent.addView(detail);
        LinearLayout actions = new LinearLayout(this);
        Button previous = button("Anterior", () -> trend.step(-1));
        Button next = button("Próximo", () -> trend.step(1));
        actions.addView(previous, new LinearLayout.LayoutParams(0, -2, 1));
        actions.addView(next, new LinearLayout.LayoutParams(0, -2, 1));
        parent.addView(actions);
        java.text.DateFormat exactTime = new java.text.SimpleDateFormat("dd/MM/yyyy HH:mm:ss", PT_BR);
        trend.setSelectionListener((point, index) -> {
            detail.setText(exactTime.format(new Date(point.at)) + "  ·  "
                    + decimal(point.value, scale == 1000 ? "%.3f" : "%.1f") + " " + unit
                    + "  (" + (index + 1) + "/" + points.size() + ")");
            previous.setEnabled(index > 0);
            next.setEnabled(index + 1 < points.size());
        });
    }

    private void section(String label) {
        TextView header = text(19, R.color.tune_text, true);
        header.setText(label);
        if (Build.VERSION.SDK_INT >= 28) header.setAccessibilityHeading(true);
        header.setPadding(0, dp(20), 0, dp(8));
        body.addView(header);
    }

    private void liveField(LinearLayout container, String label, String key, boolean highlight) {
        liveFields.put(key, metric(container, label, "—", highlight));
    }

    private void liveValue(String key, String value) {
        TextView field = liveFields.get(key);
        if (field != null && !value.contentEquals(field.getText())) field.setText(value);
    }

    private TextView metric(LinearLayout container, String label, String value, boolean highlight) {
        TextView name = text(13, R.color.tune_muted, false);
        name.setText(label);
        name.setPadding(0, dp(7), 0, dp(3));
        container.addView(name);
        TextView result = text(highlight ? 25 : 16, highlight ? R.color.tune_accent : R.color.tune_text, highlight);
        result.setFontFeatureSettings("tnum");
        result.setText(value);
        result.setPadding(0, 0, 0, dp(6));
        container.addView(result);
        return result;
    }

    private void message(LinearLayout container, String message) {
        TextView description = text(14, R.color.tune_muted, false);
        description.setText(message);
        description.setPadding(0, dp(4), 0, dp(6));
        container.addView(description);
    }

    private void error(LinearLayout container, String message) {
        TextView description = text(14, R.color.tune_error, false);
        description.setText(message);
        description.setPadding(0, dp(4), 0, dp(10));
        container.addView(description);
    }

    private Button button(String label, Runnable action) {
        Button button = new Button(this);
        button.setAllCaps(false);
        button.setText(label);
        button.setTextSize(15);
        button.setTextColor(new ColorStateList(new int[][] {
                {-android.R.attr.state_enabled}, {android.R.attr.state_selected}, {}
        }, new int[] { color(R.color.tune_muted), color(R.color.tune_accent), color(R.color.tune_text) }));
        button.setMinHeight(dp(48));
        button.setMinimumHeight(dp(48));
        button.setMinimumWidth(0);
        button.setPadding(dp(12), dp(6), dp(12), dp(6));
        button.setGravity(Gravity.CENTER_VERTICAL);
        button.setBackground(interactiveSurface(R.color.tune_surface));
        button.setOnClickListener(view -> action.run());
        return button;
    }

    private LinearLayout card() {
        LinearLayout card = column();
        card.setPadding(dp(16), dp(10), dp(16), dp(14));
        card.setBackground(shape(R.color.tune_surface, false));
        return card;
    }

    private LinearLayout column() {
        LinearLayout result = new LinearLayout(this);
        result.setOrientation(LinearLayout.VERTICAL);
        return result;
    }

    private TextView text(int size, int tone, boolean strong) {
        TextView result = new TextView(this);
        result.setTextSize(size);
        result.setTextColor(color(tone));
        result.setTypeface(Typeface.create(strong ? "sans-serif-medium" : "sans-serif", Typeface.NORMAL));
        return result;
    }

    private RippleDrawable interactiveSurface(int fill) {
        StateListDrawable states = new StateListDrawable();
        states.addState(new int[] {android.R.attr.state_focused}, shape(fill, true));
        states.addState(new int[] {android.R.attr.state_hovered}, shape(R.color.tune_selected, false));
        states.addState(new int[0], shape(fill, false));
        return new RippleDrawable(ColorStateList.valueOf(color(R.color.tune_pressed)), states, null);
    }

    private GradientDrawable shape(int fill, boolean focused) {
        GradientDrawable shape = new GradientDrawable();
        shape.setCornerRadius(dp(12));
        shape.setColor(color(fill));
        if (focused) shape.setStroke(dp(2), color(R.color.tune_accent));
        return shape;
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    private int color(int id) {
        return getColor(id);
    }

    private static String value(Map<String, String> values, String key) {
        return display(values.get(key));
    }

    private static String display(String value) {
        return value == null || value.trim().isEmpty() ? "Indisponível" : value;
    }

    private static Double number(String value) {
        if (value == null || value.isEmpty()) return null;
        try {
            double parsed = Double.parseDouble(value);
            return Double.isFinite(parsed) ? parsed : null;
        } catch (NumberFormatException ignored) {
            return null;
        }
    }

    private static String decimal(double value, String format) {
        return String.format(PT_BR, format, value);
    }

    private static String withUnit(Map<String, String> values, String key, String suffix) {
        String value = values.get(key);
        return number(value) == null ? "Indisponível" : value.replace('.', ',') + suffix;
    }

    private static String scaled(Map<String, String> values, String key, int scale, String format) {
        Double parsed = number(values.get(key));
        return parsed == null ? "—" : decimal(parsed / scale, format);
    }

    private static String chargeStatus(String raw) {
        switch (raw) {
            case "Charging": return "Carregando";
            case "Discharging": return "Descarregando";
            case "Not charging": return "Carga pausada";
            case "Full": return "Carga completa";
            default: return raw;
        }
    }

    private static String profile(String raw) {
        switch (raw) {
            case "eco": return "Super Eco";
            case "camera_4k": return "Câmera 4K60";
            case "camera": return "Câmera";
            case "deep_sleep": return "Deep Sleep";
            case "stock": return "Stock Calibrado";
            default: return raw;
        }
    }

    private static String sessionType(String value) {
        switch (value) {
            case "charge": return "Carregamento";
            case "active": return "Descarga ativa";
            case "idle": return "Descarga em repouso";
            default: return value;
        }
    }

    private static String sessionDetails(Map<String, String> row) {
        StringBuilder label = new StringBuilder(moment(row.get("start_ms")));
        if (number(row.get("end_ms")) != null) label.append(" até ").append(moment(row.get("end_ms")));
        if (number(row.get("start_level")) != null && number(row.get("end_level")) != null) {
            label.append("\n").append(row.get("start_level")).append("% a ").append(row.get("end_level")).append("%");
        }
        return label.toString();
    }

    private static String space(String value) {
        Double bytes = number(value);
        if (bytes == null) return "Indisponível";
        if (bytes < 1024) return decimal(bytes, "%.0f B");
        if (bytes < 1024 * 1024) return decimal(bytes / 1024, "%.1f KiB");
        return decimal(bytes / (1024 * 1024), "%.1f MiB");
    }

    private static String moment(String value) {
        Double timestamp = number(value);
        return timestamp == null ? "Data indisponível" : moment(timestamp.longValue());
    }

    private static String moment(long value) {
        return DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT, PT_BR)
                .format(new Date(value));
    }

    private static String detail(Exception failure) {
        return failure.getMessage() == null ? failure.getClass().getSimpleName() : failure.getMessage();
    }

    private interface Toggle { void changed(boolean value); }
    private interface Operation { String execute() throws Exception; }

    private static final class Screen {
        int refreshSeconds = DisplayOptions.DEFAULT_SECONDS;
        Map<String, String> values = Collections.emptyMap();
        Map<String, String> settings = Collections.emptyMap();
        Map<String, String> summary = Collections.emptyMap();
        List<Map<String, String>> history = Collections.emptyList();
        List<Map<String, String>> events = Collections.emptyList();
        List<Map<String, String>> samples = Collections.emptyList();
        String rootError;
        String storageError;

        String setting(String key) {
            return values.containsKey(key) ? values.get(key) : settings.get(key);
        }

        boolean available(String key) {
            return rootError == null && setting(key) != null;
        }
    }
}
