package com.daymark.planner;

import android.Manifest;
import android.app.AppOpsManager;
import android.app.usage.UsageEvents;
import android.app.usage.UsageStatsManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Calendar;
import java.util.Collections;
import java.util.Date;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class MainActivity extends FlutterActivity implements SensorEventListener {
    private static final int ACTIVITY_REQUEST = 41;
    private final ExecutorService usageWorker = Executors.newSingleThreadExecutor();
    private SharedPreferences storage;
    private SensorManager sensors;
    private Sensor stepSensor;
    private MethodChannel.Result pendingPermission;
    private String stepDate;
    private int dailySteps;
    private int lastReading = -1;

    @Override
    protected void onCreate(Bundle state) {
        storage = getSharedPreferences("daymark", MODE_PRIVATE);
        sensors = (SensorManager) getSystemService(SENSOR_SERVICE);
        stepSensor = sensors.getDefaultSensor(Sensor.TYPE_STEP_COUNTER);
        super.onCreate(state);
    }

    @Override
    public void configureFlutterEngine(FlutterEngine engine) {
        super.configureFlutterEngine(engine);
        new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "daymark/device")
            .setMethodCallHandler((call, result) -> {
                switch (call.method) {
                    case "load":
                        result.success(storage.getString("data", "{}"));
                        break;
                    case "save":
                        storage.edit().putString("data", (String) call.arguments).apply();
                        result.success(null);
                        break;
                    case "usage":
                        int daysAgo = call.arguments instanceof Number ? ((Number) call.arguments).intValue() : 0;
                        usageWorker.execute(() -> {
                            try {
                                Map<String, Object> snapshot = readUsage(daysAgo);
                                runOnUiThread(() -> result.success(snapshot));
                            } catch (RuntimeException error) {
                                runOnUiThread(() -> result.error("usage", error.getMessage(), null));
                            }
                        });
                        break;
                    case "usageSettings":
                        try {
                            startActivity(new Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS));
                            result.success(null);
                        } catch (RuntimeException error) {
                            result.error("settings", error.getMessage(), null);
                        }
                        break;
                    case "steps":
                        result.success(stepSnapshot());
                        break;
                    case "stepPermission":
                        if (hasStepPermission()) {
                            startSteps();
                            result.success(null);
                        } else if (pendingPermission != null) {
                            result.error("permission", "Request already open", null);
                        } else if (storage.getBoolean("activityRequested", false) &&
                                   !shouldShowRequestPermissionRationale(Manifest.permission.ACTIVITY_RECOGNITION)) {
                            try {
                                Intent intent = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.fromParts("package", getPackageName(), null));
                                startActivity(intent);
                                result.success(null);
                            } catch (RuntimeException error) {
                                result.error("settings", error.getMessage(), null);
                            }
                        } else {
                            pendingPermission = result;
                            requestPermissions(new String[]{Manifest.permission.ACTIVITY_RECOGNITION}, ACTIVITY_REQUEST);
                        }
                        break;
                    default:
                        result.notImplemented();
                }
            });
    }

    private boolean hasStepPermission() {
        return Build.VERSION.SDK_INT < 29 ||
            checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION) == PackageManager.PERMISSION_GRANTED;
    }

    private void startSteps() {
        if (stepSensor != null && hasStepPermission()) {
            sensors.registerListener(this, stepSensor, SensorManager.SENSOR_DELAY_NORMAL);
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        startSteps();
    }

    @Override
    protected void onPause() {
        sensors.unregisterListener(this);
        lastReading = -1;
        super.onPause();
    }

    @Override
    protected void onDestroy() {
        usageWorker.shutdown();
        super.onDestroy();
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(code, permissions, results);
        if (code == ACTIVITY_REQUEST && pendingPermission != null) {
            if (results.length > 0) storage.edit().putBoolean("activityRequested", true).apply();
            startSteps();
            pendingPermission.success(null);
            pendingPermission = null;
        }
    }

    private void loadDailySteps() {
        String today = new SimpleDateFormat("yyyy-MM-dd", Locale.US).format(new Date());
        if (today.equals(stepDate)) return;
        stepDate = today;
        dailySteps = today.equals(storage.getString("stepDate", "")) ? storage.getInt("steps", 0) : 0;
        lastReading = -1;
    }

    @Override
    public void onSensorChanged(SensorEvent event) {
        loadDailySteps();
        int reading = (int) event.values[0];
        if (lastReading >= 0 && reading > lastReading) {
            dailySteps += reading - lastReading;
            storage.edit().putString("stepDate", stepDate).putInt("steps", dailySteps).apply();
        }
        lastReading = reading;
    }

    @Override
    public void onAccuracyChanged(Sensor sensor, int accuracy) {}

    private Map<String, Object> stepSnapshot() {
        loadDailySteps();
        Map<String, Object> snapshot = new HashMap<>();
        snapshot.put("status", stepSensor == null ? "unavailable" : !hasStepPermission() ? "permission" :
            lastReading >= 0 || dailySteps > 0 ? "active" : "waiting");
        snapshot.put("count", dailySteps);
        return snapshot;
    }

    private Map<String, Object> readUsage(int daysAgo) {
        AppOpsManager ops = (AppOpsManager) getSystemService(Context.APP_OPS_SERVICE);
        boolean allowed = ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS,
            android.os.Process.myUid(), getPackageName()) == AppOpsManager.MODE_ALLOWED;
        Map<String, Object> snapshot = new HashMap<>();
        snapshot.put("allowed", allowed);
        if (!allowed) return snapshot;

        Calendar midnight = Calendar.getInstance();
        midnight.set(Calendar.HOUR_OF_DAY, 0);
        midnight.set(Calendar.MINUTE, 0);
        midnight.set(Calendar.SECOND, 0);
        midnight.set(Calendar.MILLISECOND, 0);
        midnight.add(Calendar.DATE, -Math.min(6, Math.max(0, daysAgo)));
        long start = midnight.getTimeInMillis();
        Calendar tomorrow = (Calendar) midnight.clone();
        tomorrow.add(Calendar.DATE, 1);
        long end = Math.min(System.currentTimeMillis(), tomorrow.getTimeInMillis());
        midnight.add(Calendar.DATE, -1);

        UsageStatsManager manager = (UsageStatsManager) getSystemService(USAGE_STATS_SERVICE);
        UsageEvents events = manager.queryEvents(midnight.getTimeInMillis(), end);
        UsageEvents.Event event = new UsageEvents.Event();
        Map<String, Long> foregroundSince = new HashMap<>();
        Map<String, Long> appMillis = new HashMap<>();
        long screenSince = -1;
        long screenMillis = 0;
        boolean hasScreenEvents = false;

        while (events != null && events.getNextEvent(event)) {
            long at = Math.max(start, event.getTimeStamp());
            int type = event.getEventType();
            String pkg = event.getPackageName();
            if (type == UsageEvents.Event.SCREEN_INTERACTIVE) {
                hasScreenEvents = true;
                if (screenSince < 0) screenSince = at;
            } else if (type == UsageEvents.Event.SCREEN_NON_INTERACTIVE ||
                       type == UsageEvents.Event.DEVICE_SHUTDOWN ||
                       type == UsageEvents.Event.DEVICE_STARTUP) {
                if (type == UsageEvents.Event.SCREEN_NON_INTERACTIVE) hasScreenEvents = true;
                if (screenSince >= 0) screenMillis += Math.max(0, at - screenSince);
                screenSince = -1;
                for (Map.Entry<String, Long> active : foregroundSince.entrySet()) {
                    addElapsed(appMillis, active.getKey(), active.getValue(), at);
                }
                foregroundSince.clear();
            } else if (type == UsageEvents.Event.ACTIVITY_RESUMED && pkg != null) {
                foregroundSince.putIfAbsent(pkg, at);
            } else if (type == UsageEvents.Event.ACTIVITY_PAUSED && pkg != null) {
                Long since = foregroundSince.remove(pkg);
                if (since != null) addElapsed(appMillis, pkg, since, at);
            }
        }
        if (screenSince >= 0) screenMillis += end - screenSince;
        for (Map.Entry<String, Long> active : foregroundSince.entrySet()) {
            addElapsed(appMillis, active.getKey(), active.getValue(), end);
        }

        ArrayList<Map<String, Object>> apps = new ArrayList<>();
        ArrayList<Map.Entry<String, Long>> ranked = new ArrayList<>(appMillis.entrySet());
        Collections.sort(ranked, (left, right) -> Long.compare(right.getValue(), left.getValue()));
        for (Map.Entry<String, Long> entry : ranked) {
            String pkg = entry.getKey();
            String label = pkg;
            try {
                PackageManager pm = getPackageManager();
                label = pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString();
            } catch (PackageManager.NameNotFoundException ignored) {}
            Map<String, Object> app = new HashMap<>();
            app.put("label", label);
            app.put("millis", entry.getValue());
            apps.add(app);
        }
        snapshot.put("apps", apps);
        snapshot.put("screenMillis", screenMillis);
        snapshot.put("hasScreenEvents", hasScreenEvents);
        return snapshot;
    }

    private static void addElapsed(Map<String, Long> totals, String pkg, long since, long until) {
        if (until > since) totals.merge(pkg, until - since, Long::sum);
    }
}
