package net.s23tweaks.bledrop;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.os.PowerManager;
import android.view.WindowManager;
import android.widget.TextView;

/**
 * Trivial launcher: starts the experiment, keeps the process alive while the test runs.
 *
 *   adb shell am start -n net.s23tweaks.bledrop/.MainActivity --es mode ble+mdns+http
 *
 * Deliberately *not* a foreground service: Android 12+ refuses FGS starts from the adb shell's
 * background context ("Background started FGS: Disallowed"), and this test only needs the process
 * to stay alive for a minute with the screen on.
 */
public final class MainActivity extends Activity {

    private Bridge bridge;
    private PowerManager.WakeLock wake;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        Intent in = getIntent();
        String mode = in != null ? in.getStringExtra("mode") : null;
        String payload = in != null ? in.getStringExtra("payload") : null;
        String name = in != null ? in.getStringExtra("name") : null;
        if (mode == null) {
            mode = "ble+mdns+http";
        }
        if (name == null) {
            name = "bledrop";
        }

        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        wake = getSystemService(PowerManager.class)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "bledrop:test");
        wake.acquire(10 * 60 * 1000L);

        int ownAddr = -1;
        String oa = in != null ? in.getStringExtra("ownaddr") : null;
        if (oa != null) {
            ownAddr = Integer.parseInt(oa);
        }

        bridge = new Bridge(this);
        bridge.start(mode, payload, name, ownAddr);

        TextView tv = new TextView(this);
        tv.setText("bledrop running\nmode=" + mode
                + "\npayload=" + (payload == null ? "(mosey default)" : payload)
                + "\nname=" + name
                + "\n\nadb shell logcat -s bledrop");
        setContentView(tv);
    }

    @Override
    protected void onDestroy() {
        if (bridge != null) {
            bridge.stopAll();
        }
        if (wake != null && wake.isHeld()) {
            wake.release();
        }
        super.onDestroy();
    }
}
