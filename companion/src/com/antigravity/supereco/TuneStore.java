package com.antigravity.supereco;

import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.DatabaseUtils;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteOpenHelper;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class TuneStore {
    static final String NAME = "stock_tune_state.db";
    private static final int APPLICATION_ID = 0x53323054;
    private static final int VERSION = 1;
    private static final long MAX_FILE = 16 * 1024 * 1024;
    static final long DAY = 86_400_000L;
    static final Object LOCK = new Object();
    private static Helper instance;
    private static final Map<String, String> DEFAULTS;
    private static final Map<String, String> SCHEMA;
    private static final String[] TABLES = {
        "settings", "meta", "calibration", "samples", "sessions", "daily", "events"
    };

    static {
        Map<String, String> defaults = new LinkedHashMap<>();
        defaults.put("eco", "0");
        defaults.put("side_ms", "230");
        defaults.put("side_screen", "1");
        defaults.put("camera_boost", "1");
        defaults.put("record_boost", "1");
        defaults.put("qr_scan", "1");
        defaults.put("wifi_roam", "1");
        defaults.put("wifi_first", "");
        defaults.put("wifi_second", "");
        defaults.put("wifi_gain", "12");
        defaults.put("viper", "1");
        defaults.put("charge_limit", "100");
        defaults.put("dynamicspot_block", "1");
        defaults.put("telemetry_block", "1");
        defaults.put("whatsapp_cleanup", "0");
        DEFAULTS = Collections.unmodifiableMap(defaults);
        Map<String, String> schema = new LinkedHashMap<>();
        schema.put("settings", "CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)");
        schema.put("meta", "CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)");
        schema.put("calibration", "CREATE TABLE calibration (key TEXT PRIMARY KEY, value REAL NOT NULL, count INTEGER NOT NULL)");
        schema.put("samples", "CREATE TABLE samples (id INTEGER PRIMARY KEY, time_ms INTEGER NOT NULL, " +
                "elapsed_ms INTEGER NOT NULL, mode TEXT NOT NULL, level INTEGER NOT NULL, temperature_band INTEGER NOT NULL, " +
                "current_ua INTEGER, voltage_uv INTEGER, temp_deci INTEGER, charge_uah INTEGER, design_uah INTEGER, " +
                "fg_fullcapnom INTEGER, fg_asoc INTEGER, battery_cycle INTEGER, fg_cycle INTEGER, status TEXT, wake_sources TEXT)");
        schema.put("sessions", "CREATE TABLE sessions (id INTEGER PRIMARY KEY, mode TEXT NOT NULL, start_ms INTEGER NOT NULL, " +
                "end_ms INTEGER, start_elapsed_ms INTEGER NOT NULL, last_elapsed_ms INTEGER NOT NULL, last_time_ms INTEGER NOT NULL, " +
                "start_level INTEGER NOT NULL, end_level INTEGER NOT NULL, start_counter INTEGER, end_counter INTEGER, " +
                "min_temp_deci INTEGER, max_temp_deci INTEGER, integrated_uah REAL NOT NULL, eligible INTEGER NOT NULL, " +
                "capacity_mah REAL, pct_hour REAL, wake_sources TEXT)");
        schema.put("daily", "CREATE TABLE daily (day INTEGER NOT NULL, mode TEXT NOT NULL, count INTEGER NOT NULL, " +
                "min_temp_deci INTEGER, max_temp_deci INTEGER, sum_temp_deci INTEGER NOT NULL, temp_count INTEGER NOT NULL, " +
                "elapsed_ms INTEGER NOT NULL, delta_level INTEGER NOT NULL, PRIMARY KEY(day, mode))");
        schema.put("events", "CREATE TABLE events (id INTEGER PRIMARY KEY, time_ms INTEGER NOT NULL, kind TEXT NOT NULL, detail TEXT NOT NULL)");
        SCHEMA = Collections.unmodifiableMap(schema);
    }

    public interface SettingsApplier {
        void apply(Map<String, String> settings) throws Exception;
    }

    private final Context context;
    private final Helper helper;

    public TuneStore(Context context) {
        this.context = context.getApplicationContext();
        synchronized (LOCK) {
            if (instance == null) instance = new Helper(this.context);
            helper = instance;
        }
    }

    SQLiteDatabase db() {
        return helper.getWritableDatabase();
    }

    public Map<String, String> getSettings() {
        synchronized (LOCK) {
            return settings(db());
        }
    }

    public int getUiTab() {
        synchronized (LOCK) {
            return tab(db());
        }
    }

    public void setUiTab(int tab) {
        if (tab < 0 || tab > 3) throw new IllegalArgumentException("Aba inválida");
        synchronized (LOCK) {
            db().execSQL("INSERT OR REPLACE INTO meta(key,value) VALUES('ui_tab',?)",
                    new Object[]{Integer.toString(tab)});
        }
    }

    private static int tab(SQLiteDatabase db) {
        String value = row(db, "SELECT value FROM meta WHERE key='ui_tab'").getOrDefault("value", "0");
        if (!value.matches("[0-3]")) throw new IllegalArgumentException("Aba do backup inválida");
        return Integer.parseInt(value);
    }

    public int getRefreshSeconds() {
        synchronized (LOCK) {
            return refreshSeconds(db());
        }
    }

    public void setRefreshSeconds(int seconds) {
        if (!DisplayOptions.valid(seconds)) throw new IllegalArgumentException("Intervalo inválido");
        synchronized (LOCK) {
            db().execSQL("INSERT OR REPLACE INTO meta(key,value) VALUES('refresh_seconds',?)",
                    new Object[]{Integer.toString(seconds)});
        }
    }

    private static int refreshSeconds(SQLiteDatabase db) {
        return DisplayOptions.interval(row(db, "SELECT value FROM meta WHERE key='refresh_seconds'").get("value"));
    }

    public boolean isConfigured() {
        synchronized (LOCK) {
            return DatabaseUtils.queryNumEntries(db(), "settings") != 0;
        }
    }

    public void initializeSettings(Map<String, String> current) {
        synchronized (LOCK) {
            if (isConfigured()) return;
            Map<String, String> effective = new LinkedHashMap<>(DEFAULTS);
            for (String key : DEFAULTS.keySet()) {
                if (current.containsKey(key)) effective.put(key, current.get(key));
            }
            validateSettings(effective);
            db().beginTransaction();
            try {
                writeSettings(db(), effective);
                pending(false);
                db().setTransactionSuccessful();
            } finally {
                db().endTransaction();
            }
        }
    }

    public void setSettings(Map<String, String> updates) {
        synchronized (LOCK) {
            Map<String, String> all = settings(db());
            all.putAll(updates);
            validateSettings(all);
            db().beginTransaction();
            try {
                writeSettings(db(), all);
                pending(true);
                db().setTransactionSuccessful();
            } finally {
                db().endTransaction();
            }
        }
    }

    public void applyPending(SettingsApplier applier) throws Exception {
        synchronized (LOCK) {
            applier.apply(Collections.unmodifiableMap(settings(db())));
            pending(false);
        }
    }

    public void applySettings(Map<String, String> updates, SettingsApplier applier) throws Exception {
        synchronized (LOCK) {
            Map<String, String> old = settings(db());
            Map<String, String> next = new LinkedHashMap<>(old);
            next.putAll(updates);
            validateSettings(next);
            applyWithRollback(old, next, applier, () -> writeSettings(db(), next));
        }
    }

    public void exportTo(OutputStream target) throws IOException {
        File copy = File.createTempFile("tune-export-", ".db", context.getCacheDir());
        try {
            synchronized (LOCK) {
                db();
                helper.close();
                try (InputStream input = new FileInputStream(context.getDatabasePath(NAME));
                     FileOutputStream output = new FileOutputStream(copy)) {
                    transfer(input, output);
                    output.getFD().sync();
                }
            }
            try (InputStream input = new FileInputStream(copy)) {
                transfer(input, target);
                target.flush();
            }
        } finally {
            copy.delete();
        }
    }

    public void restoreFrom(InputStream input, SettingsApplier applier) throws Exception {
        File incoming = File.createTempFile("tune-import-", ".db", context.getCacheDir());
        try {
            try (FileOutputStream output = new FileOutputStream(incoming)) {
                transfer(input, output);
                output.getFD().sync();
            }
            try (SQLiteDatabase backup = SQLiteDatabase.openDatabase(incoming.getPath(), null,
                    SQLiteDatabase.OPEN_READONLY | SQLiteDatabase.NO_LOCALIZED_COLLATORS)) {
                validateBackup(backup);
                Map<String, String> restored = settings(backup);
                validateSettings(restored);
                int restoredTab = tab(backup);
                int restoredRefresh = refreshSeconds(backup);
                synchronized (LOCK) {
                    applyWithRollback(settings(db()), restored, applier, () -> {
                        for (String table : TABLES) {
                            if (table.equals("meta") || table.equals("settings")) continue;
                            db().delete(table, null, null);
                            copyTable(backup, db(), table);
                        }
                        // A restored running session belongs to another boot or device.
                        db().delete("sessions", "end_ms IS NULL", null);
                        // Restored samples remain visible in the chart and are excluded from integration.
                        db().execSQL("UPDATE samples SET elapsed_ms=-1 WHERE elapsed_ms>=0");
                        writeSettings(db(), restored);
                        setUiTab(restoredTab);
                        setRefreshSeconds(restoredRefresh);
                        insertEvent(db(), "backup_restore", "Histórico e preferências restaurados");
                    });
                }
            }
        } finally {
            incoming.delete();
        }
    }

    private void applyWithRollback(Map<String, String> old, Map<String, String> next,
            SettingsApplier applier, Runnable write) throws Exception {
        pending(true);
        SQLiteDatabase db = db();
        try {
            db.beginTransaction();
            try {
                write.run();
                applier.apply(Collections.unmodifiableMap(next));
                pending(false);
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
        } catch (Exception error) {
            try {
                applier.apply(Collections.unmodifiableMap(old));
                pending(false);
            } catch (Exception rollback) {
                error.addSuppressed(rollback);
            }
            throw error;
        }
    }

    public void recordEvent(String kind, String detail) {
        synchronized (LOCK) {
            insertEvent(db(), kind, detail);
        }
    }

    public List<Map<String, String>> history() {
        synchronized (LOCK) {
            return rows(db(), "SELECT * FROM sessions WHERE end_ms IS NOT NULL ORDER BY id DESC LIMIT 60");
        }
    }

    public List<Map<String, String>> events() {
        synchronized (LOCK) {
            return rows(db(), "SELECT * FROM events ORDER BY id DESC LIMIT 100");
        }
    }

    public List<Map<String, String>> samples() {
        synchronized (LOCK) {
            return rows(db(), "SELECT * FROM (SELECT * FROM samples ORDER BY id DESC LIMIT 120) ORDER BY id");
        }
    }

    public Map<String, String> summary() {
        synchronized (LOCK) {
            SQLiteDatabase db = db();
            Map<String, String> summary = new LinkedHashMap<>(row(db, "SELECT * FROM samples ORDER BY id DESC LIMIT 1"));
            int design = 4500;
            if (summary.get("design_uah") != null) design = Integer.parseInt(summary.get("design_uah")) / 1000;
            summary.put("design_mah", Integer.toString(design));
            Map<String, String> capacity = row(db, "SELECT value,count FROM calibration WHERE key='capacity_mah'");
            Map<String, String> resistance = row(db, "SELECT value,count FROM calibration WHERE key='resistance_mohm'");
            summary.put("calibration_sessions", capacity.getOrDefault("count", "0"));
            if (capacity.get("value") != null && Integer.parseInt(capacity.get("count")) >= 2) {
                String estimate = capacity.get("value");
                summary.put("capacity_mah", estimate);
                summary.put("health_pct", Double.toString(Double.parseDouble(estimate) * 100 / design));
            }
            if (resistance.get("value") != null && Integer.parseInt(resistance.get("count")) >= 3) {
                summary.put("resistance_mohm", resistance.get("value"));
            }
            rate(db, summary, "charge", "charge_pct_hour");
            rate(db, summary, "active", "active_drain_pct_hour");
            rate(db, summary, "idle", "idle_drain_pct_hour");
            for (String key : new String[]{"wake_sources", "fg_fullcapnom", "fg_asoc", "battery_cycle", "fg_cycle"}) {
                if (summary.get(key) != null) continue;
                summary.putAll(row(db, "SELECT " + key + " FROM samples WHERE " + key + " IS NOT NULL ORDER BY id DESC LIMIT 1"));
            }
            String voltage = summary.get("voltage_uv");
            String current = summary.get("current_ua");
            if (voltage != null && current != null) {
                summary.put("power_w", Double.toString(Double.parseDouble(voltage) * Double.parseDouble(current) / 1e12));
            }
            return summary;
        }
    }

    private static void rate(SQLiteDatabase db, Map<String, String> into, String mode, String name) {
        try (Cursor c = db.rawQuery(
                "SELECT SUM(ABS(end_level-start_level))*3600000.0/SUM(last_elapsed_ms-start_elapsed_ms) " +
                "FROM (SELECT * FROM sessions WHERE mode=? AND pct_hour IS NOT NULL ORDER BY id DESC LIMIT 20)",
                new String[]{mode})) {
            if (c.moveToFirst() && !c.isNull(0)) into.put(name, c.getString(0));
        }
    }

    static Map<String, String> row(SQLiteDatabase db, String query) {
        List<Map<String, String>> all = rows(db, query);
        return all.isEmpty() ? Collections.emptyMap() : all.get(0);
    }

    private static List<Map<String, String>> rows(SQLiteDatabase db, String query) {
        ArrayList<Map<String, String>> result = new ArrayList<>();
        try (Cursor c = db.rawQuery(query, null)) {
            while (c.moveToNext()) {
                Map<String, String> item = new LinkedHashMap<>();
                for (int i = 0; i < c.getColumnCount(); i++) item.put(c.getColumnName(i), c.getString(i));
                result.add(item);
            }
        }
        return result;
    }

    private static void insertEvent(SQLiteDatabase db, String kind, String detail) {
        db.execSQL("INSERT INTO events(time_ms,kind,detail) VALUES(?,?,?)",
                new Object[]{System.currentTimeMillis(), clip(kind, 64), clip(detail, 500)});
        db.execSQL("DELETE FROM events WHERE id < (SELECT id FROM events ORDER BY id DESC LIMIT 1 OFFSET 999)");
    }

    static String clip(String text, int limit) {
        if (text == null) return "";
        return text.length() > limit ? text.substring(0, limit) : text;
    }

    private void pending(boolean value) {
        db().execSQL("INSERT OR REPLACE INTO meta(key,value) VALUES('apply_pending',?)",
                new Object[]{value ? "1" : "0"});
    }

    private static Map<String, String> settings(SQLiteDatabase db) {
        Map<String, String> settings = new LinkedHashMap<>(DEFAULTS);
        try (Cursor c = db.rawQuery("SELECT key,value FROM settings", null)) {
            while (c.moveToNext()) settings.put(c.getString(0), c.getString(1));
        }
        return settings;
    }

    private static void writeSettings(SQLiteDatabase db, Map<String, String> values) {
        db.delete("settings", null, null);
        for (Map.Entry<String, String> entry : values.entrySet()) {
            db.execSQL("INSERT INTO settings(key,value) VALUES(?,?)", new Object[]{entry.getKey(), entry.getValue()});
        }
    }

    static void validateSettings(Map<String, String> values) {
        for (Map.Entry<String, String> entry : values.entrySet()) {
            String key = entry.getKey();
            String val = entry.getValue();
            if (!DEFAULTS.containsKey(key) || val == null) throw new IllegalArgumentException("Preferência inválida: " + key);
            switch (key) {
                case "side_ms": range(key, val, 200, 500); break;
                case "wifi_gain": range(key, val, 8, 30); break;
                case "charge_limit": range(key, val, 20, 100); break;
                case "wifi_first":
                case "wifi_second":
                    if (val.getBytes(StandardCharsets.UTF_8).length > 32 ||
                            val.codePoints().anyMatch(Character::isISOControl)) {
                        throw new IllegalArgumentException("SSID inválido");
                    }
                    break;
                default:
                    if (!val.equals("0") && !val.equals("1")) throw new IllegalArgumentException("Preferência inválida: " + key);
            }
        }
    }

    private static void range(String key, String val, int low, int high) {
        if (!val.matches("[0-9]{1,3}")) throw new IllegalArgumentException("Preferência inválida: " + key);
        int number = Integer.parseInt(val);
        if (number < low || number > high) throw new IllegalArgumentException("Preferência fora da faixa: " + key);
    }

    private static void validateBackup(SQLiteDatabase backup) throws IOException {
        if (backup.getVersion() != VERSION || pragma(backup, "PRAGMA application_id") != APPLICATION_ID) {
            throw new IOException("Formato de backup incompatível");
        }
        Map<String, String> schema = new LinkedHashMap<>();
        try (Cursor c = backup.rawQuery("SELECT name,type,sql FROM sqlite_master WHERE sql IS NOT NULL", null)) {
            while (c.moveToNext()) {
                if (!c.getString(1).equals("table")) throw new IOException("Esquema de backup incompatível");
                if ("android_metadata".equals(c.getString(0))
                        && "CREATE TABLE android_metadata (locale TEXT)".equals(c.getString(2))) continue;
                schema.put(c.getString(0), c.getString(2));
            }
        }
        if (!SCHEMA.equals(schema)) throw new IOException("Esquema de backup incompatível");
        try (Cursor c = backup.rawQuery("PRAGMA integrity_check(1)", null)) {
            if (!c.moveToFirst() || !"ok".equals(c.getString(0))) throw new IOException("Banco de backup corrompido");
        }
        long[] limits = {DEFAULTS.size(), 32, 16, 24000, 10000, 2000, 1000};
        for (int i = 0; i < TABLES.length; i++) {
            if (DatabaseUtils.queryNumEntries(backup, TABLES[i]) > limits[i]) {
                throw new IOException("Backup excede o número de registros permitido");
            }
        }
    }

    private static long pragma(SQLiteDatabase db, String query) {
        return DatabaseUtils.longForQuery(db, query, null);
    }

    private static void copyTable(SQLiteDatabase source, SQLiteDatabase dest, String table) {
        try (Cursor c = source.query(table, null, null, null, null, null, null)) {
            while (c.moveToNext()) {
                ContentValues values = new ContentValues();
                for (int i = 0; i < c.getColumnCount(); i++) {
                    String col = c.getColumnName(i);
                    switch (c.getType(i)) {
                        case Cursor.FIELD_TYPE_NULL: values.putNull(col); break;
                        case Cursor.FIELD_TYPE_INTEGER: values.put(col, c.getLong(i)); break;
                        case Cursor.FIELD_TYPE_FLOAT:
                            double real = c.getDouble(i);
                            if (!Double.isFinite(real)) throw new IllegalArgumentException("Métrica inválida");
                            values.put(col, real);
                            break;
                        case Cursor.FIELD_TYPE_STRING:
                            String value = c.getString(i);
                            if (value.length() > 600) throw new IllegalArgumentException("Texto do backup excede o limite");
                            values.put(col, value);
                            break;
                        default: throw new IllegalArgumentException("Tipo de dado inválido");
                    }
                }
                dest.insertOrThrow(table, null, values);
            }
        }
    }

    private static void transfer(InputStream input, OutputStream output) throws IOException {
        long total = 0;
        byte[] bytes = new byte[32768];
        int count;
        while ((count = input.read(bytes)) != -1) {
            total += count;
            if (total > MAX_FILE) throw new IOException("O backup excede 16 MiB");
            output.write(bytes, 0, count);
        }
    }

    private static final class Helper extends SQLiteOpenHelper {
        Helper(Context context) {
            super(context, NAME, null, VERSION);
            setWriteAheadLoggingEnabled(false);
        }
        @Override public void onConfigure(SQLiteDatabase db) {
            if (db.getVersion() == 0) db.execSQL("PRAGMA auto_vacuum=INCREMENTAL");
        }
        @Override public void onCreate(SQLiteDatabase db) {
            db.execSQL("PRAGMA application_id=" + APPLICATION_ID);
            for (String sql : SCHEMA.values()) db.execSQL(sql);
        }
        @Override public void onUpgrade(SQLiteDatabase db, int from, int to) {
            throw new IllegalStateException("Versão de banco incompatível");
        }
    }
}
