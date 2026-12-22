// The door at number 43. The frames are the module's own (Data/Farewell.txt, copied here by scripts/site-build.mjs).
export const still = () => matchMedia('(prefers-reduced-motion: reduce)').matches;

let frames;
export async function loadFrames() {
  if (!frames) {
    const text = await (await fetch(new URL('farewell.txt', import.meta.url))).text();
    frames = text
      .split(/^@ /m)
      .slice(1)
      .map((block) => {
        const end = block.indexOf('\n');
        return { ms: Number(block.slice(0, end)), text: block.slice(end + 1).replace(/\n$/, '') };
      });
  }
  return frames;
}

// Plays once; any key skips to the end, and with reduced motion only the last frame is shown
export async function playDoor(element) {
  const all = await loadFrames();
  let skip = still();
  let wake = () => {};
  const key = () => {
    skip = true;
    wake();
  };
  addEventListener('keydown', key);
  try {
    for (const frame of all) {
      if (skip) break;
      element.textContent = frame.text;
      await new Promise((done) => {
        wake = done;
        setTimeout(done, frame.ms);
      });
    }
    element.textContent = all.at(-1).text;
    if (skip) await new Promise((done) => setTimeout(done, 600));
  } finally {
    removeEventListener('keydown', key);
  }
}
