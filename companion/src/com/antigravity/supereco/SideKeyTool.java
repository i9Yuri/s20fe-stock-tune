package com.antigravity.supereco;

import android.content.ComponentName;
import android.content.Intent;
import android.os.Process;
import android.view.KeyEvent;
import java.lang.reflect.Method;
import java.util.Collections;
import java.util.List;

/** Uses the Samsung side-key policy, which starts and cancels its own asynchronous gesture timer. */
public final class SideKeyTool {
    private static final int LONG_PRESS = 4;
    private static final int SIDE_KEY_SETTINGS_ID = 1104;
    private static final int START_SERVICE = 3;
    private static final int SEND_BROADCAST = 2;
    static final String ACTION = "com.antigravity.supereco.SHOW_ASSISTANT";
    static final String SCREEN_GUARD = "com.antigravity.supereco.IGNORE_SCREEN_OFF";

    public static void main(String[] args) throws Exception {
        if (Process.myUid() != 0) throw new SecurityException("Root required");
        Class<?> managerClass = Class.forName("com.samsung.android.view.SemWindowManager");
        Class<?> info = Class.forName(managerClass.getName() + "$KeyCustomizationInfo");
        Object manager = managerClass.getMethod("getInstance").invoke(null);
        Method active = managerClass.getMethod("getLastKeyCustomizationInfo", int.class, int.class);
        Object current = active.invoke(manager, LONG_PRESS, KeyEvent.KEYCODE_POWER);
        Intent existing = current == null ? null : (Intent) info.getField("intent").get(current);
        if ("status".equals(args[0])) {
            if (existing == null || !ACTION.equals(existing.getAction())) {
                System.out.println("side_ms=unavailable");
                return;
            }
            System.out.println("side_ms=" + info.getField("longPressTimeoutMs").getLong(current));
            return;
        }

        if (current != null && info.getField("id").getInt(current) != SIDE_KEY_SETTINGS_ID) {
            throw new IllegalStateException("Outra política controla a tecla lateral");
        }
        boolean restore = "restore".equals(args[0]);
        if (restore && (existing == null || !ACTION.equals(existing.getAction()))) return;
        Intent intent = restore
                ? new Intent(Intent.ACTION_MAIN).setComponent(new ComponentName("wakeBixby", "wakeBixby"))
                : new Intent(ACTION).setComponent(new ComponentName("com.antigravity.supereco",
                    "com.antigravity.supereco.AssistantOverlayReceiver"))
                    .addFlags(Intent.FLAG_RECEIVER_FOREGROUND).putExtra(SCREEN_GUARD, "1".equals(args[2]));
        long millis = restore ? 0 : Long.parseLong(args[1]);
        if (!restore && (millis < 200 || millis > 500)) throw new IllegalArgumentException("200–500 ms");
        Object update = info.getConstructor(int.class, int.class, int.class, int.class,
                Intent.class, int.class).newInstance(LONG_PRESS, SIDE_KEY_SETTINGS_ID,
                KeyEvent.KEYCODE_POWER, restore ? START_SERVICE : SEND_BROADCAST, intent, -1);
        if (restore) {
            managerClass.getMethod("putKeyCustomizationInfo", info).invoke(manager, update);
            return;
        }
        info.getMethod("setLongPressTimeoutMs", long.class).invoke(update, millis);
        Object window = Class.forName("android.view.WindowManagerGlobal")
                .getMethod("getWindowManagerService").invoke(null);
        Class.forName("android.view.IWindowManager").getMethod("restoreKeyCustomizationInfo", List.class)
                .invoke(window, Collections.singletonList(update));
        Object installed = active.invoke(manager, LONG_PRESS, KeyEvent.KEYCODE_POWER);
        Intent readBack = (Intent) info.getField("intent").get(installed);
        if (!intent.filterEquals(readBack) || info.getField("longPressTimeoutMs").getLong(installed) != millis
                || readBack.getBooleanExtra(SCREEN_GUARD, false) != "1".equals(args[2])) {
            throw new IllegalStateException("A leitura da política diverge da configuração aplicada");
        }
        System.out.println("side_apply_status=reboot_required");
    }
}
