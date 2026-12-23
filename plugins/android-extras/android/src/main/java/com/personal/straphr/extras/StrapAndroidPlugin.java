package com.personal.straphr.extras;

import android.Manifest;
import android.annotation.SuppressLint;
import android.content.ClipData;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.PowerManager;
import android.provider.Settings;
import android.util.Base64;
import android.view.View;
import androidx.activity.OnBackPressedCallback;
import androidx.core.content.ContextCompat;
import androidx.core.content.FileProvider;
import com.getcapacitor.JSArray;
import com.getcapacitor.JSObject;
import com.getcapacitor.PermissionState;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import com.getcapacitor.annotation.Permission;
import com.getcapacitor.annotation.PermissionCallback;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.ref.WeakReference;
import java.util.ArrayList;
import org.json.JSONObject;

@CapacitorPlugin(name = "StrapAndroid", permissions = @Permission(alias = "notes", strings = { "android.permission.POST_NOTIFICATIONS" }))
public class StrapAndroidPlugin extends Plugin {
    private static WeakReference<StrapAndroidPlugin> current = new WeakReference<>(null);

    @Override
    public void load() {
        current = new WeakReference<>(this);
        // The back button goes back inside the app; from Home it puts the app in the background
        // (closing it would end the connection to the strap).
        getActivity().getOnBackPressedDispatcher().addCallback(getActivity(), new OnBackPressedCallback(true) {
            @Override
            public void handleOnBackPressed() {
                if (hasListeners("back")) notifyListeners("back", new JSObject());
                else getActivity().moveTaskToBack(true);
            }
        });
    }

    static void tick() {
        StrapAndroidPlugin p = current.get();
        if (p == null) return;
        if (p.away) p.keepPageAwake();
        p.notifyListeners("tick", new JSObject());
    }

    // The web view freezes a page five minutes after its window goes out of sight: its timers and saves stop,
    // even though the app itself is still running. So while the app runs in the background, the web view is
    // told its window is still showing. The page is told the truth with "away" and "here" instead (see
    // src/ble-shim.js), so it still stops drawing.
    private volatile boolean away = false;

    private void keepPageAwake() {
        getActivity().runOnUiThread(() -> {
            if (away && BackgroundService.running) getBridge().getWebView().dispatchWindowVisibilityChanged(View.VISIBLE);
        });
    }

    @Override
    protected void handleOnStop() {
        away = true;
        notifyListeners("away", new JSObject());
        // Android hides the window just after this, so say otherwise once that's done.
        getBridge().getWebView().postDelayed(this::keepPageAwake, 1000);
    }

    @Override
    protected void handleOnStart() {
        away = false;
        notifyListeners("here", new JSObject());
    }

    @PluginMethod
    public void minimize(PluginCall call) {
        getActivity().runOnUiThread(() -> getActivity().moveTaskToBack(true));
        call.resolve();
    }

    // { on, text }: start or stop running in the background. Only works while the app is on screen.
    @PluginMethod
    public void background(PluginCall call) {
        if (!Boolean.TRUE.equals(call.getBoolean("on", false))) {
            getContext().stopService(new Intent(getContext(), BackgroundService.class));
            status(call);
            return;
        }
        if (Build.VERSION.SDK_INT >= 33 && getPermissionState("notes") == PermissionState.PROMPT) requestPermissionForAlias("notes", call, "noteAnswered");
        else begin(call);
    }

    @PermissionCallback
    private void noteAnswered(PluginCall call) {
        begin(call);   // it runs either way; without the permission Android just doesn't show the notification
    }

    private void begin(PluginCall call) {
        Context c = getContext();
        if (Build.VERSION.SDK_INT >= 31 && ContextCompat.checkSelfPermission(c, Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) {
            call.reject("Bluetooth isn't allowed yet");
            return;
        }
        try {
            ContextCompat.startForegroundService(c, new Intent(c, BackgroundService.class).putExtra(BackgroundService.TEXT, call.getString("text", "")));
            JSObject r = new JSObject();
            r.put("running", true);
            r.put("unrestricted", unrestricted());
            call.resolve(r);
        } catch (RuntimeException e) {   // Android 12+ refuses when the app isn't on screen
            call.reject("Android didn't allow it: " + e.getMessage());
        }
    }

    @PluginMethod
    public void status(PluginCall call) {
        JSObject r = new JSObject();
        r.put("running", BackgroundService.running);
        r.put("away", away);
        r.put("unrestricted", unrestricted());
        call.resolve(r);
    }

    private boolean unrestricted() {
        return ((PowerManager) getContext().getSystemService(Context.POWER_SERVICE)).isIgnoringBatteryOptimizations(getContext().getPackageName());
    }

    // Android's own question: may this app keep running without battery limits? Samsung puts apps to sleep otherwise.
    @SuppressLint("BatteryLife")
    @PluginMethod
    public void askUnrestricted(PluginCall call) {
        try {
            getActivity().startActivity(new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:" + getContext().getPackageName())));
            call.resolve();
        } catch (RuntimeException e) {
            call.reject(e.getMessage());
        }
    }

    // { text, files: [{ name, type, data (base64) }] }: Android's share sheet, which the page can't open itself.
    @PluginMethod
    public void share(PluginCall call) {
        try {
            ArrayList<Uri> uris = new ArrayList<>();
            String type = "text/plain";
            JSArray files = call.getArray("files", new JSArray());
            File dir = new File(getContext().getCacheDir(), "shared");
            File[] old = dir.listFiles();
            if (old != null) for (File f : old) f.delete();
            for (int i = 0; i < files.length(); i++) {
                JSONObject f = files.getJSONObject(i);
                dir.mkdirs();
                File out = new File(dir, new File(f.optString("name", "file")).getName());
                try (FileOutputStream os = new FileOutputStream(out)) {
                    os.write(Base64.decode(f.getString("data"), Base64.DEFAULT));
                }
                uris.add(FileProvider.getUriForFile(getContext(), getContext().getPackageName() + ".fileprovider", out));
                type = f.optString("type", "application/octet-stream");
            }
            Intent send = new Intent(uris.size() > 1 ? Intent.ACTION_SEND_MULTIPLE : Intent.ACTION_SEND);
            send.setType(uris.size() > 1 ? "*/*" : type);
            String text = call.getString("text", "");
            if (text != null && !text.isEmpty()) send.putExtra(Intent.EXTRA_TEXT, text);
            if (!uris.isEmpty()) {
                if (uris.size() > 1) send.putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris);
                else send.putExtra(Intent.EXTRA_STREAM, uris.get(0));
                ClipData clip = ClipData.newRawUri("", uris.get(0));
                for (int i = 1; i < uris.size(); i++) clip.addItem(new ClipData.Item(uris.get(i)));
                send.setClipData(clip);
                send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            }
            getActivity().startActivity(Intent.createChooser(send, null));
            call.resolve();
        } catch (Exception e) {
            call.reject("Sharing failed: " + e.getMessage());
        }
    }
}
