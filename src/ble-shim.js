// Makes navigator.bluetooth work inside the native app by forwarding to the Capacitor Bluetooth LE plugin.
// Only the calls the app uses are implemented.
import { BleClient } from '@capacitor-community/bluetooth-le';
import { Capacitor, registerPlugin } from '@capacitor/core';

if (Capacitor.isNativePlatform()) {
  let ready = null;
  const init = () => (ready ||= BleClient.initialize());
  const view = d => (d instanceof DataView ? d : new DataView(d.buffer ? d.buffer.slice(d.byteOffset, d.byteOffset + d.byteLength) : d));

  class Characteristic extends EventTarget {
    constructor(device, service, uuid) { super(); this.device = device; this.service = service; this.uuid = uuid; this.value = null; this.gen = 0; }
    async writeValueWithResponse(data) { await BleClient.write(this.device.id, this.service, this.uuid, view(data)); }
    async writeValueWithoutResponse(data) { await BleClient.writeWithoutResponse(this.device.id, this.service, this.uuid, view(data)); }
    async startNotifications() {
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
      try { localStorage.setItem('bleDeviceId', d.deviceId); localStorage.setItem('bleDeviceName', d.name || ''); } catch (e) {}
      return new Device(d);
    },
    // The strap picked last time, so the app can reconnect without showing the device list.
    async getDevices() {
      await init();
      const id = localStorage.getItem('bleDeviceId');
      if (!id) return [];
      const ds = await BleClient.getDevices([id]);
      return ds.map(d => new Device({ ...d, name: d.name || localStorage.getItem('bleDeviceName') || '' }));
    },
  };
  Object.defineProperty(navigator, 'bluetooth', { value: bluetooth, configurable: true });
  // Overnight sync: only in app builds that include it (plugins/night-sync).
  if (Capacitor.isPluginAvailable('NightSync')) window.StrapNightSync = registerPlugin('NightSync');
}
