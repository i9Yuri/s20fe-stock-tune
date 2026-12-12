package com.antigravity.supereco;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;

final class RootBridge {
    private static final String CONTROL = "/data/adb/modules/s20fe_stock_tune/tune_control.sh";

    private RootBridge() { }

    static Map<String, String> snapshot() throws Exception {
        return decode(run("snapshot", ""));
    }

    static Map<String, String> settings() throws Exception {
        return decode(run("settings", ""));
    }

    static void apply(Map<String, String> settings) throws Exception {
        StringBuilder data = new StringBuilder();
        for (Map.Entry<String, String> entry : settings.entrySet()) {
            String key = entry.getKey();
            String value = entry.getValue();
            if (key == null || !key.matches("[a-z_0-9]+") || value == null
                    || value.matches("(?s).*[\\p{Cntrl}].*")) {
                throw new IOException("Configuração inválida");
            }
            data.append(key).append('\t').append(value).append('\n');
        }
        run("apply", data.toString());
    }

    static void restartMobile() throws Exception {
        run("restart-mobile", "");
    }

    static String testSide() throws Exception {
        return String.join("\n", run("test-side", ""));
    }

    static List<String> savedNetworks() throws Exception {
        List<String> networks = run("saved-networks", "");
        networks.removeAll(Collections.singleton(""));
        return networks;
    }

    private static Map<String, String> decode(List<String> lines) {
        Map<String, String> values = new LinkedHashMap<>();
        for (String line : lines) {
            int separator = line.indexOf('\t');
            if (separator <= 0) continue;
            String key = line.substring(0, separator);
            String value = line.substring(separator + 1);
            if (key.equals("module_log") && values.containsKey(key)) {
                value = values.get(key) + "\n" + value;
            }
            values.put(key, value);
        }
        return values;
    }

    private static List<String> run(String operation, String input) throws Exception {
        // The operation comes only from fixed call sites. User data travels over stdin.
        byte[] bytes = input.getBytes(StandardCharsets.UTF_8);
        if (bytes.length > 4096) throw new IOException("Configuração grande demais");
        Process process = new ProcessBuilder("/system/bin/timeout", "17", "su", "-c",
                "timeout 12 /system/bin/sh " + CONTROL + " " + operation)
                .redirectErrorStream(true).start();
        try {
            try (OutputStream output = process.getOutputStream()) {
                output.write(bytes);
            }
            List<String> lines = new ArrayList<>();
            try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                    process.getInputStream(), StandardCharsets.UTF_8))) {
                String line;
                int count = 0;
                while ((line = reader.readLine()) != null) {
                    count += line.length() + 1;
                    if (count > 32768) throw new IOException("Resposta do módulo muito grande");
                    lines.add(line);
                }
            }
            if (!process.waitFor(2, TimeUnit.SECONDS)) throw new IOException("Tempo limite do módulo");
            if (process.exitValue() != 0) {
                throw new IOException(lines.isEmpty()
                        ? "Módulo sem acesso root ou operação indisponível"
                        : lines.get(lines.size() - 1));
            }
            return lines;
        } finally {
            process.destroy();
        }
    }
}
