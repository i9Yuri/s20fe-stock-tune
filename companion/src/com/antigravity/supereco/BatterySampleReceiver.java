package com.antigravity.supereco;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.util.Log;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.Executors;
import java.util.concurrent.ExecutorService;

public final class BatterySampleReceiver extends BroadcastReceiver {
    private static final String ACTION = "com.antigravity.supereco.BATTERY_SAMPLE";
    private static final ExecutorService EXECUTOR = Executors.newSingleThreadExecutor();

    @Override public void onReceive(Context context, Intent intent) {
        if (!ACTION.equals(intent.getAction())) return;
        boolean boot = "boot".equals(intent.getStringExtra("cause"));
        String snapshot = intent.getStringExtra("snapshot");
        if (snapshot == null || snapshot.length() > 16384) return;
        Context app = context.getApplicationContext();
        PendingResult pending = goAsync();
        EXECUTOR.execute(() -> {
            try {
                Map<String, String> readings = new LinkedHashMap<>();
                for (String line : snapshot.split("\n")) {
                    int tab = line.indexOf('\t');
                    if (tab <= 0 || tab > 32 || line.length() > 1200) continue;
                    readings.put(line.substring(0, tab), line.substring(tab + 1));
                }
                new BatteryTracker(app).accept(readings);
                if (boot) {
                    TuneStore store = new TuneStore(app);
                    if (store.isConfigured()) store.applyPending(RootBridge::apply);
                    else store.initializeSettings(RootBridge.settings());
                }
            } catch (Exception error) {
                Log.w("StockTune", "Falha ao registrar amostra de bateria", error);
            } finally {
                pending.finish();
            }
        });
    }
}
