package com.s23.nantest;

import android.app.Activity;
import android.content.Context;
import android.net.wifi.aware.AttachCallback;
import android.net.wifi.aware.DiscoverySession;
import android.net.wifi.aware.DiscoverySessionCallback;
import android.net.wifi.aware.PublishConfig;
import android.net.wifi.aware.PublishDiscoverySession;
import android.net.wifi.aware.WifiAwareManager;
import android.net.wifi.aware.WifiAwareSession;
import android.os.Bundle;
import android.util.Log;

/** Attach to Wi-Fi Aware and publish a service, which creates a NAN cluster and an NDI. */
public class MainActivity extends Activity {
    private static final String TAG = "NANTest";
    private WifiAwareSession session;

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        try {
            WifiAwareManager m = (WifiAwareManager) getSystemService(Context.WIFI_AWARE_SERVICE);
            if (m == null) { Log.e(TAG, "no WifiAwareManager"); return; }
            Log.i(TAG, "available=" + m.isAvailable() + " characteristics=" + m.getCharacteristics());
            m.attach(new AttachCallback() {
                @Override public void onAttached(WifiAwareSession s) {
                    session = s;
                    Log.i(TAG, "attached");
                    try {
                        s.publish(new PublishConfig.Builder()
                                        .setServiceName("s23-nan-test").build(),
                                new DiscoverySessionCallback() {
                                    @Override public void onPublishStarted(PublishDiscoverySession d) {
                                        Log.i(TAG, "publish started");
                                    }
                                    @Override public void onSessionConfigFailed() { Log.e(TAG, "config failed"); }
                                    @Override public void onSessionTerminated() {
                                        Log.i(TAG, "session terminated");
                                    }
                                }, null);
                    } catch (Throwable t) { Log.e(TAG, "publish failed", t); }
                }
                @Override public void onAttachFailed() { Log.e(TAG, "attach failed"); }
            }, null);
        } catch (Throwable t) { Log.e(TAG, "attach threw", t); }
    }
}
