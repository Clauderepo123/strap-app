// Runs the built app on an Android emulator and checks what the page can't check by itself.
const { execFileSync } = require('child_process'), fs = require('fs');
const PKG = 'com.personal.straphr', APK = process.argv[2] || 'test.apk';
const adb = (...a) => { try { return execFileSync('adb', a, { maxBuffer: 1 << 26, timeout: 90e3 }).toString(); } catch (e) { if (e.code === 'ETIMEDOUT') console.log('gave up waiting for: adb', a.join(' ').slice(0, 80)); return (e.stdout || '') + (e.stderr || ''); } };
const sh = c => adb('shell', c), wait = ms => new Promise(r => setTimeout(r, ms));
let bad = 0; const ok = (n, v, x) => { if (!v) bad++; console.log(v ? 'PASS' : 'FAIL', n, x === undefined ? '' : JSON.stringify(x)); };
fs.mkdirSync('check', { recursive: true });
const shot = n => fs.writeFileSync(`check/${n}.png`, execFileSync('adb', ['exec-out', 'screencap', '-p'], { maxBuffer: 1 << 26, timeout: 60e3 }));
let ws, id = 0; const open = new Map();
const net = async on => { sh(`svc wifi ${on ? 'enable' : 'disable'}`); sh(`svc data ${on ? 'enable' : 'disable'}`);
  for (let i = 0; i < 20; i++, await wait(1500)) if (/Active default network: none/.test(sh('dumpsys connectivity')) !== on) return; console.log('note: the internet never went', on ? 'on' : 'off'); };
// The emulator can take a good minute to load the page.
async function ready(name) { const t = Date.now(); let r = false; while (!r && Date.now() - t < 180e3) { try { await attach(); r = await js(`return document.readyState === 'complete' && typeof Keep !== 'undefined' && !!Keep.plugin && document.querySelectorAll('#homeActs > *').length > 0`); } catch (e) {} await wait(1500); } if (!r) throw new Error(name + ': could not reach the page'); ok(name, r, `${Math.round((Date.now() - t) / 1000)} s`); if (r) await js('Update.check = async () => {}'); await wait(2000); }
async function attach() {
  adb('forward', '--remove-all'); ws?.close();
  for (let i = 0; i < 60; i++, await wait(2000)) {
    const pid = sh(`pidof ${PKG}`).trim(), s = pid && 'webview_devtools_remote_' + pid; if (!s || !sh('cat /proc/net/unix').includes(s)) continue;   // other apps have web views too
    adb('forward', 'tcp:9222', 'localabstract:' + s);
    const page = await fetch('http://127.0.0.1:9222/json', { signal: AbortSignal.timeout(8000) }).then(r => r.json()).then(l => l.find(p => /strap-app/.test(p.url))).catch(() => null); if (!page) continue;
    ws = new WebSocket(page.webSocketDebuggerUrl); await new Promise((r, x) => { ws.onopen = r; ws.onerror = x; setTimeout(() => x(new Error('the page did not answer')), 10000); });
    ws.onmessage = m => { const d = JSON.parse(m.data); if (open.has(d.id)) { open.get(d.id)(d); open.delete(d.id); } };
    return page.url;
  }
  throw new Error('the app page never opened');
}
const js = async code => { const n = ++id; ws.send(JSON.stringify({ id: n, method: 'Runtime.evaluate', params: { expression: `(async()=>{${code}})()`, awaitPromise: true, returnByValue: true } }));
  const d = await Promise.race([new Promise(r => open.set(n, r)), wait(60000).then(() => ({ result: { exceptionDetails: 'no answer in 60 s: ' + code.slice(0, 60) } }))]);
  if (d.result?.exceptionDetails) throw new Error(JSON.stringify(d.result.exceptionDetails).slice(0, 400)); return d.result?.result?.value; };
const launch = () => { for (let i = 0; i < 3; i++) { const out = sh(`am start -W -n ${PKG}/.MainActivity`).trim().replace(/\s+/g, ' '), pid = sh(`pidof ${PKG}`).trim(); if (pid) return; console.log('note: did not start:', out.slice(0, 200)); } };
const top = () => /(?:mResumedActivity|topResumedActivity|ResumedActivity)[^\n]*/.exec(sh('dumpsys activity activities'))?.[0] || '';
const giveUp = why => { console.log('CRASH', why); try { shot('crash'); fs.writeFileSync('check/log.txt', adb('logcat', '-d')); const c = adb('logcat', '-d', '-b', 'crash'); fs.writeFileSync('check/crash.txt', c); console.log(c.includes(PKG) ? 'the app is in the crash list: ' + c.slice(c.indexOf(PKG) - 200, c.indexOf(PKG) + 800) : 'the app is not in the crash list'); } catch {} process.exit(1); };
setTimeout(() => giveUp('the whole check took over 22 minutes'), 22 * 60e3).unref();
(async () => {
  // A phone that has just started is busy, and its own apps can hang: let it settle, and keep their pop-ups away.
  sh('settings put global hide_error_dialogs 1'); for (let i = 0; i < 24; i++, await wait(5000)) { const load = +sh('cat /proc/loadavg').split(' ')[0]; if (load < 4) break; console.log('settling, load', load); }
  sh('am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS');
  console.log(adb('install', '-r', '-g', APK).trim());
  // The very first open, without internet: a clear message, and it carries on by itself once there is some.
  await net(false); launch(); await wait(20000); shot('0-no-internet');
  await net(true); await ready('first open without internet recovers by itself');
  if (process.env.PROBE) {   // which part of the Health page's drawing upsets the emulator?
    const css = { hidecanvas: '#bageBlob{display:none!important}', noanim: '*{animation:none!important;transition:none!important}', noconic: '.pdot{background:none!important}', noglass: '*{backdrop-filter:none!important;-webkit-backdrop-filter:none!important;filter:none!important}' };
    css.plain = Object.values(css).join('');
    await js(`$('obSkip')?.click(); showTab('home'); const st = document.createElement('style'); st.textContent = ${JSON.stringify(css[process.env.PROBE] || '')}; document.head.append(st);
      if (${JSON.stringify(process.env.PROBE)} === 'soft') { const C = HTMLCanvasElement.prototype, get = C.getContext; C.getContext = function (k, o) { return get.call(this, k, { ...o, willReadFrequently: true }); }; }`); await wait(3000);
    await js(`showTab(${JSON.stringify(process.env.PROBE === 'friends' ? 'friends' : 'health')})`); let up = 0; for (; up < 60; up += 3) { await wait(3000); if (!/mResumed|Resumed/.test(top())) break; }
    const frames = await js(`let n = 0; const t = performance.now(); await new Promise(r => { const f = () => { n++; performance.now() - t < 3000 ? requestAnimationFrame(f) : r(); }; f(); }); return Math.round(n / 3)`).catch(e => e.message.slice(0, 80));
    console.log('PROBE', process.env.PROBE, up >= 60 ? 'SURVIVED' : 'WENT DOWN after ' + up + ' s', 'frames per second:', frames); try { shot('health'); } catch {} process.exit(0);
  }
  ok('page runs with Bluetooth and the Android part', await js(`return !!navigator.bluetooth && !!window.StrapAndroid && !!Keep.plugin && ANDROID`), await js('return [Update.BUILD, navigator.userAgent, innerWidth, innerHeight]'));
  shot('1-first-open'); await js(`$('obSkip')?.click(); showTab('home')`); await wait(1500); shot('2-home');
  await js(`showTab('more')`); await wait(800); shot('3-more'); await js(`$('nightRow').scrollIntoView({ block: 'center' })`); await wait(500); shot('4-overnight-setting');
  // Pretend a strap was used before, so running in the background is wanted.
  await js(`prefs.set('historyOk', true); prefs.set('askedBattery', true); localStorage.setItem('bleDeviceId', '00:11:22:33:44:55'); localStorage.setItem('bleDeviceName', 'WHOOP test'); await Keep.update()`); await wait(1500);
  const st = await js('return StrapAndroid.status()'); ok('running in the background is on', st.running, [st, await js(`return S.logLines.filter(l => /background/.test(l)).slice(-3)`)]);
  const svc = sh(`dumpsys activity services ${PKG}`); ok('as a proper foreground service', /isForeground=true/.test(svc), /isForeground=[^\n]*/.exec(svc)?.[0]);
  sh('cmd statusbar expand-notifications'); await wait(1500); shot('5-notification'); sh('cmd statusbar collapse'); await wait(500);
  // Once a minute, do what a sync does: save batches one after another and send commands, and time both.
  await js(`window.T = []; window.K = []; window.W = 0; window.D = []; setInterval(() => T.push(Date.now()), 1000); window.F = 0; const f = () => { F++; requestAnimationFrame(f); }; f(); const o = Keep.tick;
    Keep.tick = function () { K.push(Date.now()); (async () => { const a = performance.now(); for (let b = 0; b < 10; b++) await Store.putMany({ raw: Array.from({ length: 100 }, () => ({ t: Date.now(), ch: 'check', ok: true, hex: '00'.repeat(96) })) });
      const c = performance.now(); for (let b = 0; b < 10; b++) await StrapAndroid.status(); D.push([Math.round(c - a), Math.round(performance.now() - c)]); W++; })(); return o.call(this); }`);
  await js(`showTab('home'); Detail.recovery()`); await wait(800); sh('input keyevent KEYCODE_BACK'); await wait(1200); ok('back closes a page', await js(`return $('detail').classList.contains('hidden')`));
  console.log('step: Health'); await js(`showTab('health')`); await wait(4000); shot('3b-health'); sh('input keyevent KEYCODE_BACK'); await wait(1000); ok('back returns to Home', await js(`return !document.querySelector('section[data-page=home]').classList.contains('hidden')`));
  sh('input keyevent KEYCODE_BACK'); await wait(2000); ok('back on Home leaves without closing', !top().includes(PKG) && (await js('return T.length')) > 0, top()); sh(`am start -n ${PKG}/.MainActivity`); await wait(2000);
  await js(`navigator.share({ files: [new File(['a,b'], 'test.csv', { type: 'text/csv' })] }); return 1`); await wait(3500); shot('6-share'); ok('the share sheet opens', /resolver|chooser/i.test(top()), top()); sh('input keyevent KEYCODE_BACK'); await wait(1000);
  // Screen off, unplugged, and pushed into Android's deepest sleep: the hardest a night gets.
  sh('input keyevent KEYCODE_HOME'); await wait(1000); sh('dumpsys battery unplug'); sh('input keyevent KEYCODE_SLEEP'); await wait(3000); console.log('sleep:', sh('dumpsys deviceidle force-idle').trim());
  const t0 = Date.now(), f0 = await js('return F').catch(() => null), cpu = () => { const pid = sh(`pidof ${PKG}`).trim(), s = sh(`cat /proc/${pid}/stat`).trim().split(' '); return (+s[13] + +s[14]) / 100; }, c0 = cpu(); await wait(9 * 60000);
  const slept = Date.now(), asleep = await js('return { timers: T.length, nudges: K.length, done: W, hidden: document.hidden, frames: F }').catch(e => e.message), cpuPercent = +((cpu() - c0) / (slept - t0) * 1e5).toFixed(1), deep = sh('dumpsys deviceidle get deep').trim(), proc = /curProcState=[^\n]*|procstate[^\n]*/i.exec(sh(`dumpsys activity processes ${PKG}`))?.[0], idleLocks = sh('dumpsys power').split('\n').filter(l => /StrapHR/.test(l)).map(l => l.trim());
  console.log('asked while asleep:', JSON.stringify({ asleep, framesBefore: f0, cpuPercent, deep, proc, idleLocks }));
  // Then wake it and read what the page noted down by itself while it was asleep.
  sh('dumpsys deviceidle unforce'); sh('dumpsys battery reset'); sh('input keyevent KEYCODE_WAKEUP'); sh('wm dismiss-keyguard'); await wait(3000);
  const read = () => js('return { t: T, k: K, w: W, d: D, hidden: document.hidden }'), all = await read().catch(async () => { sh(`am start -n ${PKG}/.MainActivity`); await wait(6000); return read(); });
  const during = a => a.filter(t => t >= t0 && t <= slept), r = { ...all, t: during(all.t), k: during(all.k), now: slept }, gaps = a => a.slice(1).map((v, i) => v - a[i]), min = (r.now - t0) / 60000;
  ok('page kept running with the screen off', r.k.length >= Math.floor(min) - 1 && r.w >= r.k.length - 1 && r.d.every(x => x[0] < 10e3 && x[1] < 5e3) && r.t.length > min * 50 && r.hidden, { minutes: +min.toFixed(1), nudges: r.k.length, done: r.w, msFor10SavesAnd10Commands: r.d, timerRuns: r.t.length, longestTimerGapS: Math.max(0, ...gaps(r.t)) / 1000, nudgeGapsS: gaps(r.k).map(v => Math.round(v / 1000)) });
  sh(`am start -n ${PKG}/.MainActivity`); await wait(2500);
  ok('opening it again returns to the same page', (await js('return T.length')) > 0);
  await js(`$('nightToggle').checked = false; $('nightToggle').onchange()`); await wait(1500); ok('turning it off stops it', !(await js('return StrapAndroid.status()')).running);
  await js(`$('nightToggle').checked = true; $('nightToggle').onchange()`); await wait(1500);
  console.log('step: closing it and opening it again without internet');
  await net(false); sh(`am force-stop ${PKG}`); await wait(1000); launch(); await ready('opens without internet from its saved copy'); ok('really offline, with its data', await js(`return (await fetch('?check=1', { cache: 'no-store' }).then(() => false, () => true)) && localStorage.getItem('bleDeviceId') === '00:11:22:33:44:55'`)); shot('7-offline'); await net(true);
  const crash = adb('logcat', '-d', '-b', 'crash'); ok('no crashes', !crash.includes(PKG), crash.slice(0, 600));
  fs.writeFileSync('check/log.txt', adb('logcat', '-d', '-t', '3000')); console.log(bad ? bad + ' FAILED' : 'ALL PASSED'); process.exit(bad ? 1 : 0);
})().catch(e => giveUp(e.message));
