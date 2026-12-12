package com.antigravity.supereco;

import android.os.Build;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;
import java.util.Collections;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class SuperEcoTileService extends TileService {
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final android.os.Handler ui = new android.os.Handler(android.os.Looper.getMainLooper());
    private boolean busy;

    @Override
    public void onStartListening() {
        super.onStartListening();
        update(false);
    }

    @Override
    public void onClick() {
        super.onClick();
        update(true);
    }

    private void update(boolean toggle) {
        if (busy) return;
        busy = true;
        if (toggle) render(null, "Aplicando…");
        worker.execute(() -> {
            boolean active;
            try {
                active = "1".equals(RootBridge.settings().get("eco"));
                if (toggle) {
                    new TuneStore(this).applySettings(Collections.singletonMap("eco", active ? "0" : "1"),
                            RootBridge::apply);
                    active = !active;
                }
            } catch (Exception e) {
                ui.post(() -> {
                    busy = false;
                    render(null, "Consulte o app");
                });
                return;
            }
            final boolean enabled = active;
            ui.post(() -> {
                busy = false;
                render(enabled, enabled ? "60 Hz" : "Pausado");
            });
        });
    }

    private void render(Boolean active, String subtitle) {
        Tile tile = getQsTile();
        if (tile == null) return;
        if (active != null) tile.setState(active ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) tile.setSubtitle(subtitle);
        tile.updateTile();
    }

    @Override
    public void onDestroy() {
        worker.shutdown();
        super.onDestroy();
    }
}
