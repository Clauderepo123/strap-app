# Strap app

Personal heart-rate strap recorder. The app page is `app/index.html`. A small bridge (`src/ble-shim.js`) gives it Bluetooth inside the iPhone app.

## Get the app on an iPhone
1. On GitHub open **Actions**, then **Build iPhone app**, then the newest run, and download the `Wake-ipa` file at the bottom.
2. Unzip it to get `Wake.ipa`.
3. On a Windows PC install Sideloadly, plug in the iPhone, drag the .ipa in, sign in with an Apple ID and press Start.
4. On the iPhone: Settings, General, VPN & Device Management, trust the Apple ID. Turn on Developer Mode if asked.

A free Apple ID makes the app expire after 7 days. Re-install the same way.

## Get the app on an Android phone
1. Send the signed `Wake.apk` to the phone and open it there.
2. Android asks to allow installing from that app (Files, Drive, Chrome…): allow it, then tap Install.
3. Open Wake and allow nearby devices and notifications.

It doesn't expire. **Actions**, **Build Android app** makes the file and tries the app on an emulator (`scripts/android-check.js`). Android only installs an update signed with the same key as the version already there. The key isn't in this repository: the build signs with the repository secrets `ANDROID_KEYSTORE` (the key file in base64) and `ANDROID_KEY_PASSWORD`, and leaves the file unsigned without them.

## Overnight sync
While the phone is locked, iOS pauses the app page, so the iPhone app has a small native part (`plugins/night-sync`) that downloads the strap's history in the background every 30 minutes. It saves each batch to a file on the phone before telling the strap it can delete it, and the page saves that file's contents the next time the app is opened. Turn it on or off in More > Sync overnight (shown only in app builds that include it).

On Android the page isn't paused as long as the app shows a notification (`plugins/android-extras`), so the page itself stays connected and syncs, and there is no second downloader.

It needs the app to stay open in the background: it stops if the app is swiped away or the phone restarts, until the app is opened again.

## Friends
There is no server. An account is a random recovery code on the phone; a private key is made from it, and the friend code is a fingerprint of the public key. Requests, daily summary numbers, workouts of the last 30 days, photos and chat messages go through several free public Nostr relays (listed in `Relay.URLS` in `app/index.html`), encrypted on the phone for one friend at a time. Nothing is shared until a request is accepted. Chat (`Chat` in the same file) keeps one encrypted outbox per friend on the relays, holding what they haven't received yet, for up to 30 days. There are no notifications while the app is closed. To change relays, edit that list; phones need at least one relay in common.

## Learning
`Learn` in `app/index.html` recognises activities from the ones you name, start or add: it compares heart rate, wrist movement, length and time of day with your own examples and stays quiet when unsure. It also sets the strain target and bedtime from your own history. Everything stays on the phone. More > What it's learned shows it and lets you undo it.
