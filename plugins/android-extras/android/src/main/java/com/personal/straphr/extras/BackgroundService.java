package com.personal.straphr.extras;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.util.Log;
import androidx.core.app.NotificationCompat;
import androidx.core.app.ServiceCompat;

// Keeps Strap HR running while the screen is off, so the page itself stays connected to the strap and
// syncs as usual. Android asks for a notification while an app does this. Unlike on iPhone, the page
// isn't paused, so nothing here talks to the strap: it only keeps the app awake and taps the page on
// the shoulder once a minute, in case Android slows the page's own timers down.
// Swiping the app away closes the page, so this stops too.
public class BackgroundService extends Service {
    static final String TEXT = "text";
    private static final String TAG = "StrapHR";
    private static final String CHANNEL = "background";
    private static final int ID = 1;
    static volatile boolean running = false;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private PowerManager.WakeLock wake;
    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            StrapAndroidPlugin.tick();
            handler.postDelayed(this, 60_000);
        }
    };

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String text = intent == null ? null : intent.getStringExtra(TEXT);
        try {
            ServiceCompat.startForeground(this, ID, note(this, text),
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.R ? ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE : 0);
        } catch (RuntimeException e) {   // Bluetooth permission taken away, or not allowed to start right now
            Log.w(TAG, "Can't run in the background: " + e.getMessage());
            stopSelf();
            return START_NOT_STICKY;
        }
        if (wake == null) {
            wake = ((PowerManager) getSystemService(Context.POWER_SERVICE)).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "StrapHR:sync");
            wake.setReferenceCounted(false);
            wake.acquire();
            handler.postDelayed(tick, 60_000);
        }
        running = true;
        return START_NOT_STICKY;   // without the page there is nothing to keep running
    }

    static Notification note(Context c, String text) {
        NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && nm.getNotificationChannel(CHANNEL) == null) {
            NotificationChannel ch = new NotificationChannel(CHANNEL, "Syncing in the background", NotificationManager.IMPORTANCE_LOW);
            ch.setShowBadge(false);
            nm.createNotificationChannel(ch);
        }
        Intent open = c.getPackageManager().getLaunchIntentForPackage(c.getPackageName());
        return new NotificationCompat.Builder(c, CHANNEL)
            .setSmallIcon(R.drawable.ic_strap_note)
            .setContentTitle("Strap HR")
            .setContentText(text == null || text.isEmpty() ? "Syncing with your strap by itself" : text)
            .setContentIntent(open == null ? null : PendingIntent.getActivity(c, 0, open, PendingIntent.FLAG_IMMUTABLE))
            .setOngoing(true)
            .setSilent(true)
            .setShowWhen(false)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build();
    }

    @Override
    public void onTaskRemoved(Intent rootIntent) {
        stopSelf();
    }

    @Override
    public void onDestroy() {
        running = false;
        handler.removeCallbacks(tick);
        if (wake != null && wake.isHeld()) wake.release();
        wake = null;
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
