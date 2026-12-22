// The easter egg: seven quick taps on the version in the footer put the visitor in front of number 43. The door plays
// its scene once by itself; after that every tap knocks, and somebody new has moved in. Esc, Close or a few seconds
// untouched put the page back. No request to other sites, nothing stored, hidden from screen readers.
import { loadFrames, playDoor, still } from './door.js';

const TAPS = 7;
const GAP_MS = 600;
const IDLE_MS = 7000;
const ANSWERS = [
  '"Who is it?" "No, RDAP is it."',
  '"One moment, wrapping it in JSON."',
  '"Sorry, whois moved out in 2025."',
  '"404: not at this address."',
  '"429: please knock less often."',
  '"Registrar or registrant?"',
  '"Delivery? Leave it with the registry."',
];

let taps = 0;
let last = 0;
let root = null;

function el(tag, name, text) {
  const e = document.createElement(tag);
  e.className = name;
  if (text) e.textContent = text;
  return e;
}

async function start() {
  if (root) return;
  const frames = await loadFrames();
  root = el('div', 'egg');
  root.setAttribute('aria-hidden', 'true');
  const door = el('pre', 'egg-door');
  const hint = el('p', 'egg-hint', '');
  const close = el('button', 'egg-close', 'Close');
  close.type = 'button';
  close.tabIndex = -1;
  root.append(door, hint, close);
  document.body.append(root);

  const mine = root;
  let idle;
  let ready = false;
  let next = 0;
  let timers = [];
  const stop = () => {
    if (root !== mine) return;
    root = null;
    clearTimeout(idle);
    timers.forEach(clearTimeout);
    removeEventListener('keydown', onKey);
    mine.classList.add('egg-out');
    setTimeout(() => mine.remove(), still() ? 0 : 400);
  };
  const wait = () => {
    clearTimeout(idle);
    idle = setTimeout(stop, IDLE_MS);
  };
  const onKey = (e) => {
    if (e.key === 'Escape') stop();
  };
  addEventListener('keydown', onKey);
  close.addEventListener('click', (e) => {
    e.stopPropagation();
    stop();
  });

  const closed = frames.at(-1).text.split('\n').slice(0, 11).join('\n');
  const say = (words) => (door.textContent = closed + '\n   ' + words);
  mine.addEventListener('click', () => {
    wait();
    if (!ready) return;
    timers.forEach(clearTimeout);
    say('knock knock');
    timers = [setTimeout(() => say(ANSWERS[next++ % ANSWERS.length]), still() ? 0 : 500)];
  });

  await playDoor(door);
  ready = true;
  hint.textContent = 'Tap to knock';
  wait();
}

document.querySelectorAll('[data-egg]').forEach((e) =>
  e.addEventListener('click', (event) => {
    taps = event.timeStamp - last < GAP_MS ? taps + 1 : 1;
    last = event.timeStamp;
    if (taps === TAPS) {
      taps = 0;
      start();
    }
  }),
);
