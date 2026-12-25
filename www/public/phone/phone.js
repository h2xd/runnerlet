// Runs from the Home Screen of an iPhone. It lets Apple bring messages here,
// and hands the user what a Mac needs to send some. It talks to no server.

const memory = 'runnerlet.keys';
const device = /iPhone/.test(navigator.userAgent) ? 'iPhone' : 'iPad';
const find = (id) => document.getElementById(id);
const toText = (bytes) => new Uint8Array(bytes).toBase64({ alphabet: 'base64url', omitPadding: true });
const toBytes = (text) => Uint8Array.fromBase64(text, { alphabet: 'base64url' });

/** The pair that signs the messages for this device. Apple takes no others. */
async function makeKeys() {
  const pair = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
  const { d } = await crypto.subtle.exportKey('jwk', pair.privateKey);
  return { open: toText(await crypto.subtle.exportKey('raw', pair.publicKey)), secret: d };
}

function savedKeys() {
  try {
    return JSON.parse(localStorage.getItem(memory));
  } catch {
    return null;
  }
}

/** The permission to send here, or null when it is not there or belongs to lost keys. */
async function subscription() {
  const found = await window.pushManager.getSubscription();
  const keys = savedKeys();
  return found && keys && toText(found.options.applicationServerKey) === keys.open ? found : null;
}

/** Done before the user taps, because iOS only asks right after a tap. */
async function prepare() {
  await (await window.pushManager.getSubscription())?.unsubscribe();
  if (savedKeys()) return;
  const made = await makeKeys();
  if (!savedKeys()) localStorage.setItem(memory, JSON.stringify(made));
}

/** The message that a tap on a notification brings along. It is behind the #, which no server gets. */
function letter() {
  if (location.hash.length < 2) return null;
  try {
    const { title, body, from, at } = JSON.parse(new TextDecoder().decode(toBytes(location.hash.slice(1))));
    return { title: String(title), body: String(body), from: String(from), at: new Date(Number(at) * 1000) };
  } catch {
    return null;
  }
}

async function place() {
  if (letter()) return 'message';
  // Safari on a Mac knows `standalone` too, but has no touch screen.
  if (!('standalone' in navigator) || navigator.maxTouchPoints === 0) return 'elsewhere';
  if (!navigator.standalone) return 'visit';
  if (!('pushManager' in window) || !('toBase64' in Uint8Array.prototype)) return 'old';
  if (Notification.permission === 'denied') return 'denied';
  return (await subscription()) ? 'ready' : 'off';
}

async function show() {
  const next = await place();
  if (next === 'message') {
    const { title, body, from, at } = letter();
    find('title').textContent = title;
    find('body').textContent = body;
    find('when').textContent = `${from} · ${at.toLocaleString('en-GB', { dateStyle: 'medium', timeStyle: 'short' })}`;
  }
  if (next === 'off') await prepare();
  if (next === 'ready') find('send').hidden = !navigator.canShare?.({ files: [passFile('{}')] });

  const before = document.querySelector('section:not([hidden])');
  for (const section of document.querySelectorAll('section')) section.hidden = section.id !== next;
  if (before && before.id !== next) {
    find('note').textContent = '';
    find(next).querySelector('h1').focus();
  }
}

/** What a Mac needs to know. */
async function pass() {
  const { endpoint, keys } = (await subscription()).toJSON();
  const page = location.origin + location.pathname;
  return JSON.stringify({ name: device, page, endpoint, p256dh: keys.p256dh, auth: keys.auth, key: savedKeys().secret });
}

function passFile(text) {
  return new File([text], `${device}.runnerlet`, { type: 'application/octet-stream' });
}

/** One piece of work at a time. What came of it is said below the buttons. */
let busy = false;
function onTap(id, work) {
  find(id).addEventListener('click', async () => {
    if (busy) return;
    busy = true;
    find('note').textContent = '';
    try {
      find('note').textContent = (await work()) ?? '';
    } catch (error) {
      if (error.name !== 'AbortError') find('note').textContent = `This did not work. ${error.message}`;
    }
    busy = false;
  });
}

onTap('turn-on', async () => {
  try {
    await window.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: toBytes(savedKeys().open) });
  } catch (error) {
    if (error.name !== 'NotAllowedError' || Notification.permission !== 'denied') throw error;
  }
  await show();
});

onTap('send', async () => {
  await navigator.share({ files: [passFile(await pass())] });
  return 'Now open the file on the Mac.';
});

onTap('copy', async () => {
  // Safari wants the write to start with the tap, so the text may come later.
  const text = pass().then((text) => new Blob([text], { type: 'text/plain' }));
  await navigator.clipboard.write([new ClipboardItem({ 'text/plain': text })]);
  return 'Copied. Now press Paste in Runnerlet on the Mac.';
});

onTap('turn-off', async () => {
  await (await subscription())?.unsubscribe();
  localStorage.removeItem(memory);
  await show();
  return 'Messages are off. Your Macs notice it with the next one.';
});

onTap('close', async () => {
  history.replaceState(null, '', location.pathname);
  await show();
});

addEventListener('hashchange', show);
document.addEventListener('visibilitychange', () => { if (!document.hidden) show(); });
await show();
