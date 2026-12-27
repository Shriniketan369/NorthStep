// Copies the web app (../index.html and friends) into www/ for the Android build.
// The only change made to index.html: a one-line script that tells the app its public web address,
// so confirmation, password-reset and share links open the real website instead of the app's internal address.
import { cpSync, mkdirSync, readFileSync, rmSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, '..', '..');          // repo root (where index.html lives)
const www = join(here, '..', 'www');

const site = (process.env.NS_SITE_URL || '').trim();
if (!/^https:\/\/[^\s"'<>]+$/.test(site)) {
  console.error('NS_SITE_URL is missing or not an https:// address.\n' +
    'Set it to the live web address of NorthStep, for example:\n' +
    '  NS_SITE_URL=https://your-name.github.io/northstep/ npm run apk\n' +
    'On GitHub: Settings > Secrets and variables > Actions > Variables > NS_SITE_URL.');
  process.exit(1);
}

rmSync(www, { recursive: true, force: true });
mkdirSync(www, { recursive: true });
for (const f of ['manifest.webmanifest', 'sw.js', '404.html']) {
  if (existsSync(join(root, f))) cpSync(join(root, f), join(www, f));
}
cpSync(join(root, 'icons'), join(www, 'icons'), { recursive: true });
cpSync(join(root, 'data'), join(www, 'data'), { recursive: true });   // college lists for the Academics tab

let html = readFileSync(join(root, 'index.html'), 'utf8');
const tag = `<script>window.NS_SITE=${JSON.stringify(site.endsWith('/') ? site : site + '/')};</script>\n`;
if (!html.includes('<script src="https://cdn.jsdelivr.net')) throw new Error('Could not find the first script tag in index.html');
html = html.replace('<script src="https://cdn.jsdelivr.net', tag + '<script src="https://cdn.jsdelivr.net');
writeFileSync(join(www, 'index.html'), html);

// The service worker is for the browser install. Inside the app the files are already on the phone.
writeFileSync(join(www, 'sw.js'), '/* not used inside the Android app */\nself.addEventListener("install",()=>self.skipWaiting());\nself.addEventListener("activate",e=>e.waitUntil(self.registration.unregister()));\n');

console.log('www/ ready. Public address set to', site);
