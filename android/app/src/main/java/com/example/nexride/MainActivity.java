package com.example.nexride;

import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.Manifest;
import android.os.Build;
import android.telephony.SmsManager;
import android.telephony.SubscriptionManager;
import android.app.Activity;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Handler;
import android.os.Looper;
import java.util.concurrent.atomic.AtomicBoolean;

import androidx.annotation.NonNull;

import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Map;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

public class MainActivity extends FlutterActivity {
    private static final String CHANNEL = "nexride/google_key";
    private static final String SMS_CHANNEL = "nexride/sms";

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);
        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), CHANNEL)
                .setMethodCallHandler((call, result) -> {
                    if (!"info".equals(call.method)) {
                        result.notImplemented();
                        return;
                    }
                    try {
                        result.success(keyInfo());
                    } catch (Exception e) {
                        result.error("unavailable", e.getMessage(), null);
                    }
                });

        // SOS: send an SMS straight from the phone (no SMS app step).
        // Returns {ok:false, error:"permission"} when SEND_SMS is not allowed,
        // so the app can open the SMS app pre-filled instead.
        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), SMS_CHANNEL)
                .setMethodCallHandler((call, result) -> {
                    if (!"send".equals(call.method)) {
                        result.notImplemented();
                        return;
                    }
                    String phone = call.argument("phone");
                    String text = call.argument("text");
                    if (phone == null || phone.isEmpty() || text == null) {
                        result.success(fail("No phone number or message"));
                        return;
                    }
                    if (checkSelfPermission(Manifest.permission.SEND_SMS)
                            != PackageManager.PERMISSION_GRANTED) {
                        result.success(fail("permission"));
                        return;
                    }
                    sendSms(phone, text, result);
                });
    }

    /// Sends the SMS and waits for Android's real "sent" result (up to 25 s),
    /// so the app only says "Sent" when the phone actually sent it.
    /// Result: {"ok": bool, "error": String}.
    private void sendSms(String phone, String text, MethodChannel.Result result) {
        final Handler main = new Handler(Looper.getMainLooper());
        final AtomicBoolean done = new AtomicBoolean(false);
        final String action = "com.example.nexride.SMS_SENT." + System.nanoTime();
        final BroadcastReceiver[] holder = new BroadcastReceiver[1];

        final java.util.function.BiConsumer<Boolean, String> finish = (ok, err) -> {
            if (!done.compareAndSet(false, true)) return;
            try { if (holder[0] != null) unregisterReceiver(holder[0]); } catch (Exception ignored) { }
            Map<String, Object> out = new HashMap<>();
            out.put("ok", ok);
            out.put("error", err == null ? "" : err);
            main.post(() -> result.success(out));
        };

        try {
            SmsManager sms = smsManager();
            final ArrayList<String> parts = sms.divideMessage(text);
            final int total = parts.size();
            final int[] okCount = {0};

            holder[0] = new BroadcastReceiver() {
                @Override
                public void onReceive(Context c, Intent i) {
                    int code = getResultCode();
                    if (code == Activity.RESULT_OK) {
                        okCount[0]++;
                        if (okCount[0] >= total) finish.accept(true, null);
                    } else {
                        finish.accept(false, smsError(code));
                    }
                }
            };
            IntentFilter filter = new IntentFilter(action);
            if (Build.VERSION.SDK_INT >= 33) {
                registerReceiver(holder[0], filter, Context.RECEIVER_NOT_EXPORTED);
            } else {
                registerReceiver(holder[0], filter);
            }

            ArrayList<PendingIntent> sent = new ArrayList<>();
            for (int k = 0; k < total; k++) {
                Intent it = new Intent(action).setPackage(getPackageName());
                sent.add(PendingIntent.getBroadcast(this, k, it,
                        PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));
            }
            if (total == 1) {
                sms.sendTextMessage(phone, null, parts.get(0), sent.get(0), null);
            } else {
                sms.sendMultipartTextMessage(phone, null, parts, sent, null);
            }
            main.postDelayed(() -> finish.accept(false, "No reply from the phone network (timeout)"), 25000);
        } catch (Exception e) {
            finish.accept(false, e.getClass().getSimpleName() + ": " + e.getMessage());
        }
    }

    /// The SIM chosen for SMS (dual-SIM phones), else the phone's default.
    private SmsManager smsManager() {
        int sub = SubscriptionManager.getDefaultSmsSubscriptionId();
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            SmsManager base = getSystemService(SmsManager.class);
            return sub != SubscriptionManager.INVALID_SUBSCRIPTION_ID
                    ? base.createForSubscriptionId(sub) : base;
        }
        return sub != SubscriptionManager.INVALID_SUBSCRIPTION_ID
                ? SmsManager.getSmsManagerForSubscriptionId(sub)
                : SmsManager.getDefault();
    }

    private static Map<String, Object> fail(String err) {
        Map<String, Object> out = new HashMap<>();
        out.put("ok", false);
        out.put("error", err);
        return out;
    }

    private static String smsError(int code) {
        switch (code) {
            case SmsManager.RESULT_ERROR_NO_SERVICE: return "No mobile signal";
            case SmsManager.RESULT_ERROR_RADIO_OFF: return "Airplane mode or SIM off";
            case SmsManager.RESULT_ERROR_NULL_PDU: return "Message could not be built";
            case SmsManager.RESULT_ERROR_GENERIC_FAILURE: return "SIM or credit problem";
            default: return "Error code " + code;
        }
    }

    /// The Maps key already in the manifest (from local.properties), plus the
    /// package name and signing SHA-1 Google needs for Android-restricted keys.
    private Map<String, String> keyInfo() throws Exception {
        PackageManager pm = getPackageManager();
        String pkg = getPackageName();
        ApplicationInfo ai = pm.getApplicationInfo(pkg, PackageManager.GET_META_DATA);
        String key = ai.metaData != null
                ? ai.metaData.getString("com.google.android.geo.API_KEY")
                : null;

        Signature[] sigs;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageInfo pi = pm.getPackageInfo(pkg, PackageManager.GET_SIGNING_CERTIFICATES);
            sigs = pi.signingInfo.hasMultipleSigners()
                    ? pi.signingInfo.getApkContentsSigners()
                    : pi.signingInfo.getSigningCertificateHistory();
        } else {
            @SuppressWarnings("deprecation")
            PackageInfo pi = pm.getPackageInfo(pkg, PackageManager.GET_SIGNATURES);
            sigs = pi.signatures;
        }
        String sha1 = "";
        if (sigs != null && sigs.length > 0) {
            byte[] d = MessageDigest.getInstance("SHA-1").digest(sigs[0].toByteArray());
            StringBuilder sb = new StringBuilder();
            for (byte b : d) sb.append(String.format("%02X", b));
            sha1 = sb.toString();
        }

        Map<String, String> out = new HashMap<>();
        out.put("key", key == null ? "" : key);
        out.put("package", pkg);
        out.put("sha1", sha1);
        return out;
    }
}
