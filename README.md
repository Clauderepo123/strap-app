# Strap app

Personal heart-rate strap recorder. The app page is `app/index.html`. A small bridge (`src/ble-shim.js`) gives it Bluetooth inside the iPhone app.

## Get the app on an iPhone
1. On GitHub open **Actions**, then **Build iPhone app**, then the newest run, and download the `StrapHR-ipa` file at the bottom.
2. Unzip it to get `StrapHR.ipa`.
3. On a Windows PC install Sideloadly, plug in the iPhone, drag the .ipa in, sign in with an Apple ID and press Start.
4. On the iPhone: Settings, General, VPN & Device Management, trust the Apple ID. Turn on Developer Mode if asked.

A free Apple ID makes the app expire after 7 days. Re-install the same way.

## Overnight sync
While the phone is locked, iOS pauses the app page, so the iPhone app has a small native part (`plugins/night-sync`) that downloads the strap's history in the background every 30 minutes. It saves each batch to a file on the phone before telling the strap it can delete it, and the page saves that file's contents the next time the app is opened. Turn it on or off in More > Sync overnight (shown only in app builds that include it).

It needs the app to stay open in the background: it stops if the app is swiped away or the phone restarts, until the app is opened again.
