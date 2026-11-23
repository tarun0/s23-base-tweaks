package net.s23tweaks.bledrop;

import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothManager;
import android.bluetooth.le.AdvertiseCallback;
import android.bluetooth.le.AdvertiseData;
import android.bluetooth.le.AdvertiseSettings;
import android.bluetooth.le.BluetoothLeAdvertiser;
import android.bluetooth.le.BluetoothLeScanner;
import android.bluetooth.le.ScanCallback;
import android.bluetooth.le.ScanRecord;
import android.bluetooth.le.ScanResult;
import android.bluetooth.le.ScanSettings;
import android.content.Context;
import android.content.Intent;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.os.Build;
import android.content.Context;
import android.os.ParcelUuid;
import android.util.Log;

import java.io.InputStream;
import java.io.OutputStream;
import java.io.IOException;
import java.lang.reflect.Method;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Locale;
import java.util.Random;
import java.util.UUID;

/**
 * The whole experiment in one service.
 *
 * Modes (--es mode):
 *   ble            Apple-format BLE advertisement only (manufacturer 0x004C, service UUID FCF1)
 *   mdns           mDNS "_airdrop._tcp" registration only (NsdManager, TXT flags=489)
 *   http           HTTP listener only (logs whatever the Mac sends)
 *   ble+mdns       BLE advertisement + mDNS
 *   ble+mdns+http  the lot (default)
 *   scan           no advertisement; log every BLE advertisement seen (Apple ground truth)
 *   off            stop everything
 *
 * Payload (--es payload, hex): overrides the 20-byte manufacturer data body, e.g.
 *   0512000000000000000001aabbccdd1122334400
 */
public final class Bridge {

    public static final String TAG = "bledrop";

    /** Apple Company ID; Android prepends 4C 00 to the manufacturer-data body. */
    private static final int APPLE_COMPANY_ID = 0x004C;
    /** AirDrop service UUID Mosey uses (btn.java / brl.java). */
    private static final UUID AIRDROP_UUID = UUID.fromString("0000fcf1-0000-1000-8000-00805f9b34fb");
    /** Mosey's aconfig default for the mDNS TXT "flags" attribute (cys.s(), flag 45732860). */
    private static final String MDNS_FLAGS = "489";

    private BluetoothLeAdvertiser advertiser;
    private AdvertiseCallback advertiseCallback;
    private BluetoothLeScanner scanner;
    private ScanCallback scanCallback;
    private NsdManager.RegistrationListener registration;
    private ServerSocket server;
    private volatile boolean running;

    private final Context ctx;

    Bridge(Context ctx) {
        this.ctx = ctx.getApplicationContext();
    }

    /** Runs one mode; see the mode list in the class comment. */
    void start(String mode, String payloadHex, String name, int ownAddr) {
        Log.i(TAG, "START mode=" + mode + " payload=" + payloadHex + " name=" + name
                + " sdk=" + Build.VERSION.SDK_INT + " device=" + Build.DEVICE);
        stopAll();
        running = true;
        switch (mode) {
            case "off":
                break;
            case "scan":
                startScan();
                break;
            default:
                if (mode.contains("ble")) {
                    startAdvertising(payloadHex, ownAddr);
                }
                if (mode.contains("mdns") || mode.contains("http")) {
                    // The Mac can only reach us on the mDNS-advertised port, so http implies mdns.
                    startHttpAndMdns(name, true);
                }
                break;
        }
    }

    // ---------------------------------------------------------------- BLE adv

    /**
     * Mosey's payload, byte for byte (btn.v(), the SendProvider startDiscovery path):
     *
     *   byte  0       0x05      Apple manufacturer-data type: AirDrop
     *   byte  1       0x12      length of the body that follows (18)
     *   bytes 2..9    0x00      unused in this build
     *   byte 10       0x01      constant (AirDrop "version"/flags byte as Mosey sends it)
     *   bytes 11..14  random    int32 LE from the app RNG
     *   bytes 15..18  random    int32 LE from the app RNG
     *   byte 19       0x00      unused
     */
    private static byte[] moseyPayload() {
        byte[] b = new byte[20];
        b[0] = 0x05;
        b[1] = 0x12;
        b[10] = 0x01;
        Random r = new Random();
        for (int n = 0; n < 2; n++) {
            int v = r.nextInt();
            int o = 11 + n * 4;
            b[o] = (byte) v;
            b[o + 1] = (byte) (v >>> 8);
            b[o + 2] = (byte) (v >>> 16);
            b[o + 3] = (byte) (v >>> 24);
        }
        return b;
    }

    private static byte[] hex(String s) {
        String h = s.replace(" ", "").replace(":", "");
        byte[] out = new byte[h.length() / 2];
        for (int i = 0; i < out.length; i++) {
            out[i] = (byte) Integer.parseInt(h.substring(i * 2, i * 2 + 2), 16);
        }
        return out;
    }

    private static String hexOf(byte[] b) {
        StringBuilder sb = new StringBuilder(b.length * 2);
        for (byte v : b) {
            sb.append(String.format(Locale.US, "%02x", v));
        }
        return sb.toString();
    }

    private void startAdvertising(String payloadHex, int ownAddr) {
        BluetoothManager bm = ctx.getSystemService(BluetoothManager.class);
        BluetoothAdapter adapter = bm == null ? null : bm.getAdapter();
        if (adapter == null || !adapter.isEnabled()) {
            Log.e(TAG, "BLE adv: adapter " + (adapter == null ? "missing" : "disabled"));
            return;
        }
        Log.i(TAG, "BLE adapter name=" + adapter.getName() + " addr=" + adapter.getAddress()
                + " state=" + adapter.getState() + " multipleAdv=" + adapter.isMultipleAdvertisementSupported());
        advertiser = adapter.getBluetoothLeAdvertiser();
        if (advertiser == null) {
            Log.e(TAG, "BLE adv: no BluetoothLeAdvertiser");
            return;
        }

        AdvertiseSettings.Builder sb = new AdvertiseSettings.Builder()
                .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
                .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
                .setConnectable(false)
                .setTimeout(0);
        // Mosey sets AdvertiseSettings.Builder.setOwnAddressType(2) (random address) because it is a
        // privileged system app. A normal app gets SecurityException(BLUETOOTH_PRIVILEGED) from
        // startAdvertising() if it does that, so it is opt-in via --es ownaddr 2.
        if (ownAddr >= 0) {
            try {
                Method m = AdvertiseSettings.Builder.class.getMethod("setOwnAddressType", int.class);
                m.invoke(sb, ownAddr);
                Log.i(TAG, "BLE adv: ownAddressType=" + ownAddr + " applied");
            } catch (Throwable t) {
                Log.w(TAG, "BLE adv: setOwnAddressType failed: " + t);
            }
        }

        byte[] body = payloadHex != null && !payloadHex.isEmpty() ? hex(payloadHex) : moseyPayload();
        Log.i(TAG, "BLE adv: manufacturer id=0x" + String.format(Locale.US, "%04X", APPLE_COMPANY_ID)
                + " body(" + body.length + ")=" + hexOf(body)
                + " uuid=" + AIRDROP_UUID);

        AdvertiseData data = new AdvertiseData.Builder()
                .addManufacturerData(APPLE_COMPANY_ID, body)
                .addServiceUuid(new ParcelUuid(AIRDROP_UUID))
                .build();
        Log.i(TAG, "BLE adv: full ad record (flags 020106 + 0xFF + 0x03): 020106"
                + String.format(Locale.US, "%02x", 2 + 2 + body.length) + "ff4c00" + hexOf(body)
                + String.format(Locale.US, "03%02xf1fc", 3));

        advertiseCallback = new AdvertiseCallback() {
            @Override
            public void onStartSuccess(AdvertiseSettings settings) {
                Log.i(TAG, "BLE adv: onStartSuccess mode=" + settings.getMode()
                        + " tx=" + settings.getTxPowerLevel() + " timeout=" + settings.getTimeout());
            }

            @Override
            public void onStartFailure(int errorCode) {
                Log.e(TAG, "BLE adv: onStartFailure errorCode=" + errorCode
                        + " (" + advertiseError(errorCode) + ")");
            }
        };
        try {
            advertiser.startAdvertising(sb.build(), data, advertiseCallback);
            Log.i(TAG, "BLE adv: startAdvertising() called");
        } catch (Throwable t) {
            Log.e(TAG, "BLE adv: startAdvertising threw " + t);
        }
    }

    private static String advertiseError(int code) {
        switch (code) {
            case AdvertiseCallback.ADVERTISE_FAILED_DATA_TOO_LARGE: return "DATA_TOO_LARGE";
            case AdvertiseCallback.ADVERTISE_FAILED_TOO_MANY_ADVERTISERS: return "TOO_MANY_ADVERTISERS";
            case AdvertiseCallback.ADVERTISE_FAILED_ALREADY_STARTED: return "ALREADY_STARTED";
            case AdvertiseCallback.ADVERTISE_FAILED_INTERNAL_ERROR: return "INTERNAL_ERROR";
            case AdvertiseCallback.ADVERTISE_FAILED_FEATURE_UNSUPPORTED: return "FEATURE_UNSUPPORTED";
            default: return "?";
        }
    }

    // ------------------------------------------------------------------- scan

    private void startScan() {
        BluetoothManager bm = ctx.getSystemService(BluetoothManager.class);
        BluetoothAdapter adapter = bm == null ? null : bm.getAdapter();
        if (adapter == null || !adapter.isEnabled()) {
            Log.e(TAG, "BLE scan: adapter " + (adapter == null ? "missing" : "disabled"));
            return;
        }
        scanner = adapter.getBluetoothLeScanner();
        if (scanner == null) {
            Log.e(TAG, "BLE scan: no scanner");
            return;
        }
        ScanSettings ss = new ScanSettings.Builder()
                .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
                .setReportDelay(0)
                .build();
        ScanCallback cb = new ScanCallback() {
            @Override
            public void onScanResult(int type, ScanResult r) {
                ScanRecord sr = r.getScanRecord();
                byte[] raw = sr != null ? sr.getBytes() : null;
                List<ParcelUuid> uuids = sr != null ? sr.getServiceUuids() : null;
                StringBuilder sb = new StringBuilder();
                sb.append("BLE scan: addr=").append(r.getDevice().getAddress())
                        .append(" rssi=").append(r.getRssi())
                        .append(" name=").append(r.getDevice().getName());
                if (sr != null) {
                    for (ParcelUuid u : uuids == null ? new java.util.ArrayList<ParcelUuid>() : uuids) {
                        sb.append(" uuid=").append(u.getUuid());
                    }
                    for (ParcelUuid u : sr.getServiceData().keySet()) {
                        sb.append(" sdata[").append(u.getUuid()).append("]=0x")
                                .append(hexOf(sr.getServiceData().get(u)));
                    }
                    android.util.SparseArray<byte[]> msd = sr.getManufacturerSpecificData();
                    if (msd != null) {
                        for (int i = 0; i < msd.size(); i++) {
                            sb.append(String.format(Locale.US, " mfr[0x%04X]=0x", msd.keyAt(i)))
                                    .append(hexOf(msd.valueAt(i)));
                        }
                    }
                }
                if (raw != null) {
                    sb.append(" raw=0x").append(hexOf(raw));
                }
                Log.i(TAG, sb.toString());
            }

            @Override
            public void onScanFailed(int errorCode) {
                Log.e(TAG, "BLE scan: onScanFailed errorCode=" + errorCode);
            }
        };
        scanCallback = cb;
        try {
            scanner.startScan(null, ss, cb);
            Log.i(TAG, "BLE scan: started");
        } catch (Throwable t) {
            Log.e(TAG, "BLE scan: startScan threw " + t);
        }
    }

    // ------------------------------------------------------------- mDNS + HTTP

    private void startHttpAndMdns(String serviceName, boolean registerMdns) {
        int port = 0;
        // AirDrop's own port is 8770; the SRV record carries the port, but using 8770 removes one
        // reason for the Mac to ignore us. Fall back to an ephemeral port if it is taken.
        for (int want : new int[]{8770, 0}) {
            try {
                server = new ServerSocket();
                server.setReuseAddress(true);
                server.bind(new InetSocketAddress("0.0.0.0", want));
                port = server.getLocalPort();
                break;
            } catch (IOException e) {
                Log.w(TAG, "HTTP: bind to " + want + " failed: " + e);
                server = null;
            }
        }
        if (server == null) {
            return;
        }
        Log.i(TAG, "HTTP: listening on 0.0.0.0:" + port);
        Thread http = new Thread(this::httpLoop, "bledrop-http");
        http.setDaemon(true);
        http.start();
        if (!registerMdns) {
            return;
        }
        NsdManager nsd = ctx.getSystemService(NsdManager.class);
        if (nsd == null) {
            Log.e(TAG, "mDNS: no NsdManager");
            return;
        }
        NsdServiceInfo info = new NsdServiceInfo();
        info.setServiceName(serviceName);
        info.setServiceType("_airdrop._tcp");
        info.setPort(port);
        info.setAttribute("flags", MDNS_FLAGS);
        Log.i(TAG, "mDNS: register name='" + serviceName + "' type=_airdrop._tcp port=" + port
                + " TXT flags=" + MDNS_FLAGS);
        registration = new NsdManager.RegistrationListener() {
            @Override
            public void onServiceRegistered(NsdServiceInfo i) {
                Log.i(TAG, "mDNS: registered as '" + i.getServiceName() + "' port=" + i.getPort());
            }

            @Override
            public void onRegistrationFailed(NsdServiceInfo i, int errorCode) {
                Log.e(TAG, "mDNS: registration failed errorCode=" + errorCode);
            }

            @Override
            public void onServiceUnregistered(NsdServiceInfo i) {
                Log.i(TAG, "mDNS: unregistered");
            }

            @Override
            public void onUnregistrationFailed(NsdServiceInfo i, int errorCode) {
                Log.e(TAG, "mDNS: unregistration failed errorCode=" + errorCode);
            }
        };
        try {
            nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, registration);
        } catch (Throwable t) {
            Log.e(TAG, "mDNS: registerService threw " + t);
        }
    }

    private void httpLoop() {
        while (running && server != null && !server.isClosed()) {
            try (Socket s = server.accept()) {
                s.setSoTimeout(3000);
                InputStream is = s.getInputStream();
                StringBuilder head = new StringBuilder();
                int c;
                while ((c = is.read()) >= 0) {
                    head.append((char) c);
                    if (head.length() >= 4 && head.substring(head.length() - 4).equals("\r\n\r\n")) {
                        break;
                    }
                    if (head.length() > 8192) {
                        break;
                    }
                }
                Log.i(TAG, "HTTP: from " + s.getInetAddress().getHostAddress() + ":" + s.getPort()
                        + " request=<<<" + head.toString().replace("\r\n", "\\n") + ">>>");
                byte[] body = "{}".getBytes(StandardCharsets.UTF_8);
                OutputStream os = s.getOutputStream();
                os.write(("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                        + body.length + "\r\nConnection: close\r\n\r\n").getBytes(StandardCharsets.UTF_8));
                os.write(body);
                os.flush();
            } catch (Throwable t) {
                if (running) {
                    Log.w(TAG, "HTTP: " + t);
                }
            }
        }
    }

    // ------------------------------------------------------------------- stop

    void stopAll() {
        running = false;
        if (advertiser != null && advertiseCallback != null) {
            try {
                advertiser.stopAdvertising(advertiseCallback);
                Log.i(TAG, "BLE adv: stopped");
            } catch (Throwable t) {
                Log.w(TAG, "BLE adv: stop threw " + t);
            }
        }
        advertiser = null;
        advertiseCallback = null;
        if (scanner != null && scanCallback != null) {
            try {
                scanner.stopScan(scanCallback);
            } catch (Throwable t) {
                Log.w(TAG, "BLE scan: stop threw " + t);
            }
        }
        scanner = null;
        scanCallback = null;
        if (registration != null) {
            try {
                ctx.getSystemService(NsdManager.class).unregisterService(registration);
            } catch (Throwable t) {
                Log.w(TAG, "mDNS: unregister threw " + t);
            }
            registration = null;
        }
        if (server != null) {
            try {
                server.close();
            } catch (IOException ignored) {
                // closing anyway
            }
            server = null;
        }
    }

}
