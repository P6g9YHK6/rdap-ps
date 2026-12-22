// Chrome or Chromium for the pictures and the website test: CHROME, else the usual places (GitHub's ubuntu runners
// have google-chrome).
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import puppeteer from 'puppeteer-core';

export const root = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');

export async function launch() {
  const candidates = [process.env.CHROME, '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser'];
  const executablePath = candidates.find((c) => c && fs.existsSync(c));
  if (!executablePath) throw new Error('no Chrome found, set CHROME');
  return puppeteer.launch({ executablePath, headless: true, args: ['--no-sandbox', '--font-render-hinting=none'] });
}
