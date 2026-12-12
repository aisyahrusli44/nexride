package com.example.nexride;

import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.os.Build;

import androidx.annotation.NonNull;

import java.security.MessageDigest;
import java.util.HashMap;
import java.util.Map;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

public class MainActivity extends FlutterActivity {
    private static final String CHANNEL = "nexride/google_key";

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
