// Fits the Android project that "npx cap add android" makes to this app: permissions, icon, colours, version.
const fs = require('fs'), path = require('path');
const app = 'android/app', res = app + '/src/main/res', BG = '#0b0f12';
const edit = (f, pairs) => {
  let s = fs.readFileSync(f, 'utf8');
  for (const [a, b] of pairs) { if (!s.includes(a)) throw new Error(`${f}: "${a}" not found; the template changed`); s = s.replace(a, b); }
  fs.writeFileSync(f, s);
};
// Bluetooth is only used to find the strap, never to work out where the phone is, so Android 12+ doesn't
// have to ask for location. Older versions can't scan without that permission.
edit(app + '/src/main/AndroidManifest.xml', [
  ['<manifest xmlns:android="http://schemas.android.com/apk/res/android">', '<manifest xmlns:android="http://schemas.android.com/apk/res/android" xmlns:tools="http://schemas.android.com/tools">'],
  ['android:allowBackup="true"', 'android:allowBackup="false"'],   // health data stays on the phone; the app has its own backup
  ['<uses-permission android:name="android.permission.INTERNET" />', `<uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation" tools:targetApi="s" />
    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" android:maxSdkVersion="30" />`],
]);
// The same icon as on iPhone (foreground.png is it with the margin Android cuts away), and a plain start
// screen. One large picture each, which Android scales down itself.
for (const d of fs.readdirSync(res)) for (const f of fs.readdirSync(path.join(res, d)))
  if (/^(ic_launcher.*|splash)\.png$/.test(f)) fs.rmSync(path.join(res, d, f));
for (const n of ['ic_launcher', 'ic_launcher_round']) fs.copyFileSync('assets/icon.png', `${res}/mipmap-xxxhdpi/${n}.png`);
fs.copyFileSync('assets/android/foreground.png', `${res}/mipmap-xxxhdpi/ic_launcher_foreground.png`);
edit(res + '/values/ic_launcher_background.xml', [['#FFFFFF', '#000000']]);
fs.writeFileSync(res + '/drawable/splash.xml', `<shape xmlns:android="http://schemas.android.com/apk/res/android"><solid android:color="${BG}" /></shape>\n`);
// The app is dark whatever the phone is set to.
fs.writeFileSync(res + '/values/styles.xml', `<?xml version="1.0" encoding="utf-8"?>
<resources>
    <style name="AppTheme" parent="Theme.AppCompat">
        <item name="colorPrimary">${BG}</item>
        <item name="colorPrimaryDark">${BG}</item>
        <item name="colorAccent">#0093e7</item>
    </style>
    <style name="AppTheme.NoActionBar" parent="Theme.AppCompat.NoActionBar">
        <item name="colorAccent">#0093e7</item>
        <item name="android:windowBackground">@drawable/splash</item>
        <item name="android:statusBarColor">${BG}</item>
        <item name="android:navigationBarColor">${BG}</item>
    </style>
    <style name="AppTheme.NoActionBarLaunch" parent="Theme.SplashScreen">
        <item name="windowSplashScreenBackground">${BG}</item>
        <item name="android:background">@drawable/splash</item>
    </style>
</resources>
`);
const n = +(process.env.GITHUB_RUN_NUMBER || 1);
edit(app + '/build.gradle', [
  ['versionCode 1\n', `versionCode ${n}\n`], ['versionName "1.0"', `versionName "1.${n}"`],
  // Signed here only when the repository has the key; otherwise the file comes out unsigned.
  ['    buildTypes {\n        release {\n', `    signingConfigs {
        release {
            if (System.getenv("STRAP_KEYSTORE")) {
                storeFile file(System.getenv("STRAP_KEYSTORE"))
                storePassword System.getenv("STRAP_KEY_PASSWORD")
                keyAlias "straphr"
                keyPassword System.getenv("STRAP_KEY_PASSWORD")
            }
        }
    }
    buildTypes {
        release {
            if (System.getenv("STRAP_KEYSTORE")) signingConfig signingConfigs.release\n`],
]);
console.log('Android project ready, version 1.' + n);
