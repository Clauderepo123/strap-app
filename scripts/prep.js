// Builds www/: the app page plus a bridge that gives it Web Bluetooth on iPhone through a native plugin.
const fs = require('fs');
const esbuild = require('esbuild');
fs.mkdirSync('www', { recursive: true });
esbuild.buildSync({ entryPoints: ['src/ble-shim.js'], bundle: true, format: 'iife', outfile: 'www/ble-shim.js' });
// Signatures and shared keys for Friends (WebCrypto doesn't have the curve Nostr uses).
esbuild.buildSync({ entryPoints: ['src/relay-crypto.js'], bundle: true, minify: true, format: 'iife', globalName: 'RelayCrypto', outfile: 'www/relay-crypto.js' });
let html = fs.readFileSync('app/index.html', 'utf8');
if (!html.includes('<script')) throw new Error('no script tag found in app/index.html');
// The build id on the bridge script too, so a new version never runs with an old cached copy of it.
let sha0 = process.env.GITHUB_SHA || '';
if (!sha0) try { sha0 = require('child_process').execSync('git rev-parse HEAD').toString().trim(); } catch {}
html = html.replace('<script', ['ble-shim.js', 'relay-crypto.js'].map(f => `<script src="${f}?v=${sha0.slice(0, 7) || 'local'}"></script>\n`).join('') + '<script');
// Stamp which build this is, so it's visible in the app whether the phone has the latest one.
let sha = process.env.GITHUB_SHA || '';
if (!sha) try { sha = require('child_process').execSync('git rev-parse HEAD').toString().trim(); } catch {}
const when = new Date().toISOString().slice(0, 16).replace('T', ' ') + ' UTC';
html = html.replace('__BUILD__', `${sha.slice(0, 7) || 'local'} · ${when}`);
html = html.split('__BUILD_ID__').join(sha.slice(0, 7) || 'local');
fs.writeFileSync('www/index.html', html);
for (const f of ['sw.js', 'offline.html']) fs.copyFileSync('app/' + f, 'www/' + f);
console.log('www/ ready');
