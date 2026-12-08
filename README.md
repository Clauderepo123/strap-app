# Strap app

Personal heart-rate strap recorder. The app page is `app/index.html`. A small bridge (`src/ble-shim.js`) gives it Bluetooth inside the iPhone app.

## Get the app on an iPhone
1. On GitHub open **Actions**, then **Build iPhone app**, then the newest run, and download the `StrapHR-ipa` file at the bottom.
2. Unzip it to get `StrapHR.ipa`.
3. On a Windows PC install Sideloadly, plug in the iPhone, drag the .ipa in, sign in with an Apple ID and press Start.
4. On the iPhone: Settings, General, VPN & Device Management, trust the Apple ID. Turn on Developer Mode if asked.

A free Apple ID makes the app expire after 7 days. Re-install the same way.
