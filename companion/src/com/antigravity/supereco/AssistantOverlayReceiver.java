package com.antigravity.supereco;

import android.app.KeyguardManager;
import android.app.SearchManager;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.os.PowerManager;
import android.os.SystemClock;
import android.util.Log;

public final class AssistantOverlayReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (!SideKeyTool.ACTION.equals(intent.getAction())) return;
        PowerManager power = context.getSystemService(PowerManager.class);
        KeyguardManager guard = context.getSystemService(KeyguardManager.class);
        if (intent.getBooleanExtra(SideKeyTool.SCREEN_GUARD, true)
                && (power == null || !power.isInteractive() || guard == null || guard.isKeyguardLocked())) {
            Log.i("AssistantOverlay", "Ignored while locked or non-interactive");
            return;
        }
        try {
            Bundle args = new Bundle();
            args.putInt("invocation_type", 6);
            args.putLong(Intent.EXTRA_TIME, SystemClock.uptimeMillis());
            SearchManager search = context.getSystemService(SearchManager.class);
            SearchManager.class.getMethod("launchAssist", Bundle.class).invoke(search, args);
            Log.i("AssistantOverlay", "System assist requested");
        } catch (ReflectiveOperationException | RuntimeException e) {
            Log.w("AssistantOverlay", "Direct assist unavailable", e);
        }
    }
}
