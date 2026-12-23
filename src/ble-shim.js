// Makes navigator.bluetooth work inside the native app by forwarding to the Capacitor Bluetooth LE plugin.
// Only the calls the app uses are implemented.
import { BleClient } from '@capacitor-community/bluetooth-le';
import { Capacitor, registerPlugin } from '@capacitor/core';

if (Capacitor.isNativePlatform()) {
  let ready = null;
  const android = Capacitor.getPlatform() === 'android';
  // Android 12+ asks for location too unless the app says it only looks for a device.
  const init = () => (ready ||= BleClient.initialize({ androidNeverForLocation: true }).catch(e => { ready = null; throw e; }));   // a refused permission can be asked again
  const view = d => (d instanceof DataView ? d : new DataView(d.buffer ? d.buffer.slice(d.byteOffset, d.byteOffset + d.byteLength) : d));

  class Characteristic extends EventTarget {
    constructor(device, service, uuid) { super(); this.device = device; this.service = service; this.uuid = uuid; this.value = null; this.gen = 0; }
    async writeValueWithResponse(data) { await BleClient.write(this.device.id, this.service, this.uuid, view(data)); }
    async writeValueWithoutResponse(data) { await BleClient.writeWithoutResponse(this.device.id, this.service, this.uuid, view(data)); }
    async startNotifications() {
      // The strap's channels need a paired link. iOS starts pairing by itself; on Android the app asks. The
      // first refusal lets the page show how to put the strap in pairing mode, and the next tries pair it.
      if (android && this.service.startsWith('fd4b') && !(await BleClient.isBonded(this.device.id))) {
        if (!this.device.askedToPair) { this.device.askedToPair = true; throw new Error('Encryption is insufficient: not paired yet'); }
        try { await BleClient.createBond(this.device.id, { timeout: 25000 }); } catch (e) { throw new Error('Not paired yet: ' + e.message); }
      }
      const gen = ++this.gen;   // a reconnect starts again; only the newest listener counts, so no frame arrives twice
      await BleClient.startNotifications(this.device.id, this.service, this.uuid, v => {
        if (gen !== this.gen) return;
        this.value = v;
        this.dispatchEvent(new Event('characteristicvaluechanged'));
      });
      return this;
    }
    async stopNotifications() { this.gen++; try { await BleClient.stopNotifications(this.device.id, this.service, this.uuid); } catch (e) {} return this; }
  }

  class Gatt {
    constructor(device) { this.device = device; this.connected = false; this.cache = new Map(); }
    async connect() {
      await init();
      await BleClient.connect(this.device.id, () => {
        this.connected = false;
        this.device.dispatchEvent(new Event('gattserverdisconnected'));
      }, { timeout: 15000 });
      this.connected = true;
      return this;
    }
    async getPrimaryService(service) {
      return {
        getCharacteristic: async uuid => {
          const key = service + uuid;
          if (!this.cache.has(key)) this.cache.set(key, new Characteristic(this.device, service, uuid));
          return this.cache.get(key);
        },
      };
    }
    disconnect() { this.connected = false; BleClient.disconnect(this.device.id).catch(() => {}); }
  }

  class Device extends EventTarget {
    constructor(d) { super(); this.id = d.deviceId; this.name = d.name || ''; this.gatt = new Gatt(this); }
  }

  const bluetooth = {
    async requestDevice(opts = {}) {
      await init();
      const filter = opts.acceptAllDevices ? {} : { namePrefix: 'WHOOP' };
      const d = await BleClient.requestDevice({ ...filter, optionalServices: (opts.optionalServices || []).map(String) });
      return new Device(d);
    },
    // The last strap that connected and sent heart rate (the page saves it), so the app can reconnect
    // without showing the device list.
    async getDevices() {
      await init();
      const id = localStorage.getItem('bleDeviceId');
      if (!id) return [];
      const ds = await BleClient.getDevices([id]);
      return ds.map(d => new Device({ ...d, name: d.name || localStorage.getItem('bleDeviceName') || '' }));
    },
  };
  if (android && Capacitor.isPluginAvailable('StrapAndroid')) {
    const extras = window.StrapAndroid = registerPlugin('StrapAndroid');
    // While the app runs in the background the web view believes it's still on screen, or it would freeze the
    // page after five minutes. The page goes by what the app says instead.
    let away = false;
    const seen = v => { if (v === away) return; away = v; document.dispatchEvent(new Event('visibilitychange')); };
    Object.defineProperty(document, 'hidden', { get: () => away, configurable: true });
    Object.defineProperty(document, 'visibilityState', { get: () => (away ? 'hidden' : 'visible'), configurable: true });
    document.addEventListener('visibilitychange', e => { if (e.isTrusted) e.stopImmediatePropagation(); }, true);
    extras.addListener('away', () => seen(true));
    extras.addListener('here', () => seen(false));
    extras.status().then(s => seen(!!s.away)).catch(() => {});
    // Android's web view has no share sheet of its own.
    const b64 = f => new Promise((ok, no) => { const r = new FileReader(); r.onload = () => ok(String(r.result).split(',')[1] || ''); r.onerror = () => no(r.error); r.readAsDataURL(f); });
    const share = async ({ text = '', url = '', files = [] } = {}) => extras.share({ text: [text, url].filter(Boolean).join(' '),
      files: await Promise.all([...files].map(async f => ({ name: f.name, type: f.type, data: await b64(f) }))) });
    Object.defineProperty(navigator, 'share', { value: share, configurable: true });
    Object.defineProperty(navigator, 'canShare', { value: () => true, configurable: true });
  }
  Object.defineProperty(navigator, 'bluetooth', { value: bluetooth, configurable: true });
  // Overnight sync: only in app builds that include it (plugins/night-sync).
  if (Capacitor.isPluginAvailable('NightSync')) window.StrapNightSync = registerPlugin('NightSync');
}
