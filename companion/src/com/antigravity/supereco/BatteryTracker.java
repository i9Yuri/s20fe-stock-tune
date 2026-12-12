package com.antigravity.supereco;

import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.os.SystemClock;

import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;

public final class BatteryTracker {
    private static final long SAMPLE_MS = 120_000L;
    private static final long HOUR = 3_600_000L;
    private static final String[] METRICS = {
        "current_ua", "voltage_uv", "temp_deci", "charge_uah", "design_uah",
        "fg_fullcapnom", "fg_asoc", "battery_cycle", "fg_cycle"
    };
    private final TuneStore store;

    public BatteryTracker(Context context) {
        store = new TuneStore(context);
    }

    public void accept(Map<String, String> readings) {
        long level = measurement(readings, "level", -1);
        if (level < 0 || level > 100) return;
        long now = System.currentTimeMillis();
        long elapsed = SystemClock.elapsedRealtime();
        synchronized (TuneStore.LOCK) {
            SQLiteDatabase db = store.db();
            db.beginTransaction();
            try {
                if (accept(db, readings, now, elapsed, (int) level)) {
                    db.setTransactionSuccessful();
                }
            } finally {
                db.endTransaction();
            }
        }
    }

    private boolean accept(SQLiteDatabase db, Map<String, String> readings, long now,
            long elapsed, int level) {
        Map<String, String> last = TuneStore.row(db, "SELECT * FROM samples ORDER BY id DESC LIMIT 1");
        Map<String, String> session = TuneStore.row(db, "SELECT * FROM sessions WHERE end_ms IS NULL ORDER BY id DESC LIMIT 1");
        boolean active = "1".equals(readings.get("screen"));
        boolean powered = "1".equals(readings.get("powered"));
        String status = readings.getOrDefault("status", readings.getOrDefault("charge_status", ""));
        String selection = powered ? ("Charging".equalsIgnoreCase(status) ? "charge" : "powered") :
                active ? "active" : "idle";
        long temp = measurement(readings, "temp_deci", Long.MIN_VALUE);
        int band = temp == Long.MIN_VALUE ? -1 : temp >= 420 ? 1 : 0;
        long previous = measurement(last, "elapsed_ms", -1);
        long gap = elapsed - previous;
        long wallGap = now - measurement(last, "time_ms", -1);
        boolean interrupted = previous < 0 || gap < 0 || Math.abs(wallGap - gap) > 120_000L;
        boolean changing = !selection.equals(last.get("mode"));
        boolean thermal = band != measurement(last, "temperature_band", -1);
        String currentScreen = TuneStore.row(db, "SELECT value FROM meta WHERE key='screen'").get("value");
        boolean screenTransition = !String.valueOf(active ? 1 : 0).equals(currentScreen);
        boolean wakes = readings.get("wake_sources") != null && !readings.get("wake_sources").isEmpty()
                && (screenTransition || changing || interrupted);
        if (!active && !interrupted && !changing && !thermal && !screenTransition && !wakes) return false;
        if (active && !interrupted && !changing && !thermal && !screenTransition && !wakes &&
                gap < SAMPLE_MS) return false;
        boolean newSession = session.isEmpty() || interrupted || !selection.equals(session.get("mode"));
        String wakeDelta = "";
        if (newSession && !session.isEmpty()) {
            if (!interrupted) {
                session = updateSession(db, session, last, readings, now, elapsed, (int) level, temp,
                        "0".equals(currentScreen), true);
            }
            if (!interrupted && "idle".equals(session.get("mode"))) {
                wakeDelta = describeWakeDelta(session.get("wake_sources"), readings.get("wake_sources"));
            }
            finish(db, session, interrupted, measurement(readings, "design_uah", 4500000L), wakeDelta);
        }
        if (newSession) {
            start(db, readings, now, elapsed, (int) level, selection, temp);
        } else {
            updateSession(db, session, last, readings, now, elapsed, (int) level, temp, "0".equals(currentScreen), false);
        }

        if (!powered && active && !interrupted && !changing) {
            long t0 = measurement(last, "temp_deci", Long.MIN_VALUE);
            double resistance = estimateResistanceMohm(measurement(last, "current_ua", 0),
                    measurement(last, "voltage_uv", 0), measurement(readings, "current_ua", 0),
                    measurement(readings, "voltage_uv", 0), gap,
                    t0 == Long.MIN_VALUE || temp == Long.MIN_VALUE ? Long.MAX_VALUE : temp - t0,
                    level - (int) measurement(last, "level", level), false);
            if (Double.isFinite(resistance)) calibrate(db, "resistance_mohm", resistance);
        }

        ContentValues point = new ContentValues();
        point.put("time_ms", now);
        point.put("elapsed_ms", elapsed);
        point.put("mode", selection);
        point.put("level", level);
        point.put("temperature_band", band);
        for (String name : METRICS) optional(point, name, measurement(readings, name, Long.MIN_VALUE));
        point.put("status", TuneStore.clip(status, 32));
        if (!wakeDelta.isEmpty()) point.put("wake_sources", wakeDelta);
        db.insertOrThrow("samples", null, point);
        db.execSQL("INSERT OR REPLACE INTO meta(key,value) VALUES('screen',?)",
                new Object[]{active ? "1" : "0"});
        if (screenTransition) store.recordEvent("tela", active ? "Tela acesa" : "Tela apagada");
        if (changing && !interrupted && powered != ("charge".equals(last.get("mode")) || "powered".equals(last.get("mode")))) {
            store.recordEvent("carga", powered ? "Alimentação conectada" : "Alimentação desligada");
        }
        if (thermal && band == 1) {
            store.recordEvent("temperatura", String.format(Locale.ROOT, "%.1f °C", temp / 10.0));
        }
        if (active) retain(db, now);
        return true;
    }

    private static void start(SQLiteDatabase db, Map<String, String> readings, long now,
            long elapsed, int level, String mode, long temp) {
        ContentValues value = new ContentValues();
        value.put("mode", mode);
        value.put("start_ms", now);
        value.put("last_time_ms", now);
        value.put("start_elapsed_ms", elapsed);
        value.put("last_elapsed_ms", elapsed);
        value.put("start_level", level);
        value.put("end_level", level);
        long counter = measurement(readings, "charge_uah", Long.MIN_VALUE);
        optional(value, "start_counter", counter);
        optional(value, "end_counter", counter);
        optional(value, "min_temp_deci", temp);
        optional(value, "max_temp_deci", temp);
        value.put("integrated_uah", 0.0);
        value.put("eligible", temp == Long.MIN_VALUE ? 0 : 1);
        if ("idle".equals(mode) && readings.containsKey("wake_sources")) {
            value.put("wake_sources", TuneStore.clip(readings.get("wake_sources"), 600));
        }
        db.insertOrThrow("sessions", null, value);
    }

    private static Map<String, String> updateSession(SQLiteDatabase db, Map<String, String> session,
            Map<String, String> previous, Map<String, String> readings, long now,
            long elapsed, int level, long temp, boolean previouslyOff, boolean closing) {
        long gap = elapsed - measurement(session, "last_elapsed_ms", elapsed);
        double integrated = decimal(session, "integrated_uah", 0);
        long previousCurrent = measurement(previous, "current_ua", Long.MIN_VALUE);
        long current = measurement(readings, "current_ua", Long.MIN_VALUE);
        long lower = Math.min(measurement(session, "min_temp_deci", Long.MAX_VALUE),
                temp == Long.MIN_VALUE ? Long.MAX_VALUE : temp);
        long upper = Math.max(measurement(session, "max_temp_deci", Long.MIN_VALUE), temp);
        boolean completeGap = gap > 0 && gap <= SAMPLE_MS * 3 && previousCurrent != Long.MIN_VALUE &&
                current != Long.MIN_VALUE;
        if (completeGap && !"charge".equals(session.get("mode"))) {
            integrated += (previousCurrent + current) / 2.0 * gap / HOUR;
        } else if (completeGap && previousCurrent >= 0 && (current >= 0 || closing)) {
            integrated += (previousCurrent + Math.max(0, current)) / 2.0 * gap / HOUR;
        }
        long counter = measurement(readings, "charge_uah", Long.MIN_VALUE);
        ContentValues value = new ContentValues();
        value.put("last_time_ms", now);
        value.put("last_elapsed_ms", elapsed);
        value.put("end_level", level);
        optional(value, "end_counter", counter);
        optional(value, "min_temp_deci", lower == Long.MAX_VALUE ? Long.MIN_VALUE : lower);
        optional(value, "max_temp_deci", upper);
        value.put("integrated_uah", integrated);
        boolean gaugeInterval = previouslyOff && gap <= 7 * HOUR &&
                measurement(session, "end_counter", -1) >= 0 &&
                counter >= measurement(session, "end_counter", 0);
        if (!completeGap && gaugeInterval) {
            // The gauge already integrates charge while Android is suspended.
            integrated += counter - measurement(session, "end_counter", counter);
            value.put("integrated_uah", integrated);
        }
        boolean validCharge = (gaugeInterval || (completeGap && (current >= 0 || closing)
                && Math.abs(current) <= 3_500_000))
                && temp != Long.MIN_VALUE && measurement(session, "eligible", 0) == 1;
        value.put("eligible", validCharge ? 1 : 0);
        String id = session.get("id");
        db.update("sessions", value, "id=?", new String[]{id});
        for (Map.Entry<String, Object> entry : value.valueSet()) {
            session.put(entry.getKey(), entry.getValue() == null ? null : entry.getValue().toString());
        }
        return session;
    }

    private static void finish(SQLiteDatabase db, Map<String, String> session,
            boolean interrupted, long design, String wakeSources) {
        int start = (int) measurement(session, "start_level", 0);
        int end = (int) measurement(session, "end_level", 0);
        long duration = measurement(session, "last_elapsed_ms", 0) - measurement(session, "start_elapsed_ms", 0);
        String mode = session.get("mode");
        ContentValues result = new ContentValues();
        result.put("end_ms", measurement(session, "last_time_ms", 0));
        if (!interrupted && duration >= 600_000L && !"powered".equals(mode)) {
            double rate = (end - start) * (double) HOUR / duration;
            result.put("pct_hour", "charge".equals(mode) ? Math.max(0, rate) : Math.max(0, -rate));
        }
        if ("idle".equals(mode)) {
            if (wakeSources.isEmpty()) result.putNull("wake_sources");
            else result.put("wake_sources", wakeSources);
        }
        if (!interrupted && "charge".equals(mode)) {
            double capacity = estimateCapacityMah(start, end,
                    measurement(session, "start_counter", -1), measurement(session, "end_counter", -1),
                    decimal(session, "integrated_uah", 0), duration,
                    measurement(session, "min_temp_deci", -100), measurement(session, "max_temp_deci", 1000),
                    measurement(session, "eligible", 0) == 1);
            if (Double.isFinite(capacity) && capacity >= design / 2000.0 && capacity <= design * .00115) {
                result.put("capacity_mah", capacity);
            }
        }
        db.update("sessions", result, "id=?", new String[]{session.get("id")});
        if (result.containsKey("capacity_mah")) {
            calibrate(db, "capacity_mah", temperatureAdjustedCapacity(db, result.getAsDouble("capacity_mah"),
                    (measurement(session, "min_temp_deci", 250) + measurement(session, "max_temp_deci", 250)) / 20.0));
        }
    }

    private static double temperatureAdjustedCapacity(SQLiteDatabase db, double estimate, double temperature) {
        // Learn the local charger/battery relation from completed sessions, referenced to 25 °C.
        Map<String, String> stats = TuneStore.row(db, "SELECT COUNT(*) n,MIN(t) min,MAX(t) max,AVG(t) avg, " +
                "AVG(t*t)-AVG(t)*AVG(t) variance,AVG(t*c)-AVG(t)*AVG(c) covariance FROM " +
                "(SELECT (min_temp_deci+max_temp_deci)/20.0 t,capacity_mah c FROM sessions " +
                "WHERE capacity_mah IS NOT NULL ORDER BY id DESC LIMIT 20)");
        double spread = decimal(stats, "max", 0) - decimal(stats, "min", 0);
        double variance = decimal(stats, "variance", 0);
        if (measurement(stats, "n", 0) < 5 || spread < 5 || variance < 3 ||
                Math.abs(decimal(stats, "avg", 25) - 25) > 6) return estimate;
        double slope = decimal(stats, "covariance", 0) / variance;
        double correction = slope * (25 - temperature);
        if (Math.abs(correction) > estimate * .12) return estimate;
        return estimate + correction;
    }

    static double estimateCapacityMah(int from, int to, long counterFrom, long counterTo,
            double integrated, long duration, long minTemp, long maxTemp, boolean valid) {
        if (!valid || to - from < 20 || duration < 1_800_000L || minTemp < 180 || maxTemp > 400 ||
                maxTemp - minTemp > 130 || counterFrom < 0 || counterTo <= counterFrom || integrated <= 0) {
            return Double.NaN;
        }
        double counterDelta = counterTo - counterFrom;
        if (Math.abs(counterDelta - integrated) > counterDelta * .30) return Double.NaN;
        // Constrain temperature instead of claiming a chemistry-specific correction curve.
        return (counterDelta * .8 + integrated * .2) / (10.0 * (to - from));
    }

    static double estimateResistanceMohm(long i0, long v0, long i1, long v1,
            long elapsed, long deltaTemp, int deltaLevel, boolean powered) {
        long step = i1 - i0;
        if (powered || i0 > 0 || i1 > 0 || v0 < 3_000_000 || v1 < 3_000_000 ||
                elapsed < 2_000L || elapsed > 150_000L || Math.abs(step) < 200_000 ||
                deltaTemp < -10 || deltaTemp > 10 || Math.abs(deltaLevel) > 1) return Double.NaN;
        double resistance = 1000.0 * (v1 - v0) / step;
        return resistance >= 15 && resistance <= 450 ? resistance : Double.NaN;
    }

    private static String describeWakeDelta(String from, String to) {
        Map<String, Long> initial = parseWakeSources(from);
        Map<String, Long> last = parseWakeSources(to);
        if (initial.isEmpty() || last.isEmpty()) return "";
        Map<String, Long> delta = new LinkedHashMap<>();
        last.forEach((name, value) -> {
            Long start = initial.get(name);
            if (start != null && value > start) delta.put(name, value - start);
        });
        StringBuilder text = new StringBuilder();
        delta.entrySet().stream().sorted((a, b) -> Long.compare(b.getValue(), a.getValue())).limit(5)
                .forEach(item -> {
                    if (text.length() != 0) text.append("; ");
                    text.append(item.getKey()).append("=").append(item.getValue()).append(" ms");
                });
        return TuneStore.clip(text.toString(), 500);
    }

    private static Map<String, Long> parseWakeSources(String text) {
        Map<String, Long> items = new LinkedHashMap<>();
        if (text == null) return items;
        for (String field : text.split(";")) {
            int equal = field.lastIndexOf('=');
            if (equal < 0) equal = field.lastIndexOf(':');
            if (equal <= 0 || equal > 110) continue;
            try {
                long time = Long.parseLong(field.substring(equal + 1).trim());
                if (time >= 0) items.put(field.substring(0, equal).trim(), time);
            } catch (NumberFormatException ignored) { }
        }
        return items;
    }

    private static void calibrate(SQLiteDatabase db, String key, double estimate) {
        Map<String, String> previous = TuneStore.row(db,
                "SELECT value,count FROM calibration WHERE key='" + key + "'");
        long count = measurement(previous, "count", 0);
        double old = decimal(previous, "value", estimate);
        if (count >= 3 && Math.abs(estimate - old) > old * .45) return;
        double alpha = 1.0 / Math.min(6, count + 1);
        db.execSQL("INSERT OR REPLACE INTO calibration(key,value,count) VALUES(?,?,?)",
                new Object[]{key, old + alpha * (estimate - old), count + 1});
    }

    private static void retain(SQLiteDatabase db, long now) {
        long day = now / TuneStore.DAY;
        if (measurement(TuneStore.row(db, "SELECT value FROM meta WHERE key='retention_day'"),
                "value", 0) >= day) return;
        long sampleLimit = (day - 14) * TuneStore.DAY;
        long sessionLimit = (day - 60) * TuneStore.DAY;
        db.execSQL("INSERT INTO daily(day,mode,count,min_temp_deci,max_temp_deci,sum_temp_deci,temp_count,elapsed_ms,delta_level) " +
                "SELECT time_ms/86400000,mode,COUNT(*),MIN(temp_deci),MAX(temp_deci),COALESCE(SUM(temp_deci),0),COUNT(temp_deci),0,0 " +
                "FROM samples WHERE time_ms<? GROUP BY 1,2 " +
                "ON CONFLICT(day,mode) DO UPDATE SET count=count+excluded.count, " +
                "min_temp_deci=COALESCE(MIN(min_temp_deci,excluded.min_temp_deci),min_temp_deci,excluded.min_temp_deci), " +
                "max_temp_deci=COALESCE(MAX(max_temp_deci,excluded.max_temp_deci),max_temp_deci,excluded.max_temp_deci), " +
                "sum_temp_deci=sum_temp_deci+excluded.sum_temp_deci,temp_count=temp_count+excluded.temp_count",
                new Object[]{sampleLimit});
        db.execSQL("INSERT INTO daily(day,mode,count,min_temp_deci,max_temp_deci,sum_temp_deci,temp_count,elapsed_ms,delta_level) " +
                "SELECT start_ms/86400000,mode,0,NULL,NULL,0,0,SUM(last_elapsed_ms-start_elapsed_ms),SUM(end_level-start_level) " +
                "FROM sessions WHERE end_ms<? GROUP BY 1,2 " +
                "ON CONFLICT(day,mode) DO UPDATE SET elapsed_ms=elapsed_ms+excluded.elapsed_ms,delta_level=delta_level+excluded.delta_level",
                new Object[]{sessionLimit});
        db.execSQL("DELETE FROM samples WHERE time_ms<?", new Object[]{sampleLimit});
        db.execSQL("DELETE FROM sessions WHERE end_ms<?", new Object[]{sessionLimit});
        db.execSQL("DELETE FROM daily WHERE day<?", new Object[]{day - 365});
        db.execSQL("DELETE FROM events WHERE time_ms<?", new Object[]{(day - 60) * TuneStore.DAY});
        db.execSQL("INSERT OR REPLACE INTO meta(key,value) VALUES('retention_day',?)", new Object[]{day});
        try (Cursor vacuum = db.rawQuery("PRAGMA incremental_vacuum(16)", null)) {
            vacuum.moveToLast();
        }
    }

    private static void optional(ContentValues value, String key, long reading) {
        if (reading != Long.MIN_VALUE) value.put(key, reading);
    }

    private static long measurement(Map<String, String> data, String key, long fallback) {
        String value = data.get(key);
        if (value == null) return fallback;
        try { return Long.parseLong(value.trim()); }
        catch (NumberFormatException ignored) { return fallback; }
    }

    private static double decimal(Map<String, String> data, String key, double fallback) {
        String value = data.get(key);
        return value == null ? fallback : Double.parseDouble(value);
    }
}
