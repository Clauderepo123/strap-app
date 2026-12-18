// Builds www/: the app page plus a bridge that gives it Web Bluetooth on iPhone through a native plugin.
const fs = require('fs');
const esbuild = require('esbuild');
fs.mkdirSync('www', { recursive: true });
esbuild.buildSync({ entryPoints: ['src/ble-shim.js'], bundle: true, format: 'iife', outfile: 'www/ble-shim.js' });
let html = fs.readFileSync('app/index.html', 'utf8');
if (!html.includes('<script')) throw new Error('no script tag found in app/index.html');
html = html.replace('<script', '<script src="ble-shim.js"></script>\n<script');
// Stamp which build this is, so it's visible in the app whether the phone has the latest one.
let sha = process.env.GITHUB_SHA || '';
if (!sha) try { sha = require('child_process').execSync('git rev-parse HEAD').toString().trim(); } catch {}
const when = new Date().toISOString().slice(0, 16).replace('T', ' ') + ' UTC';
html = html.replace('__BUILD__', `${sha.slice(0, 7) || 'local'} · ${when}`);
fs.writeFileSync('www/index.html', html);
console.log('www/ ready');
