'use strict';

const modes = {
  follow: ['follow-lid.png', 'Closing the lid dims the display and keeps your Mac awake.'],
  screen: ['keep-screen-on.png', 'Keep the display awake without the helper.'],
  running: ['keep-mac-running.png', 'Your Mac stays awake and the display can sleep.']
};
const preview = document.querySelector('#product-image');
const description = document.querySelector('#mode-description');
const picker = document.querySelector('.mode-picker');
const buttons = picker.querySelectorAll('button');
const panel = preview.parentElement;
let displayed = picker.querySelector('[aria-pressed="true"]');
let requested = displayed;
let nextImage;
let loadNotice;

picker.hidden = false;
function alignSelection() {
  picker.style.setProperty('--mode-x', requested.offsetLeft + 'px');
  picker.style.setProperty('--mode-width', requested.offsetWidth + 'px');
}
if ('ResizeObserver' in window) {
  const observer = new ResizeObserver(alignSelection);
  for (const button of buttons) observer.observe(button);
  alignSelection();
  picker.classList.add('sliding');
}

function selectMode(button) {
  requested = button;
  for (const other of buttons) other.setAttribute('aria-pressed', String(other === button));
  alignSelection();
}

async function showMode(button) {
  const [file, detail] = modes[button.dataset.mode];
  clearTimeout(loadNotice);
  selectMode(button);
  description.textContent = detail;
  if (button === displayed && (preview.naturalWidth || !preview.complete)) {
    nextImage = null;
    panel.removeAttribute('aria-busy');
    return;
  }

  // Keep the last complete screen in place. Only the latest request may replace it.
  const image = new Image();
  nextImage = image;
  panel.setAttribute('aria-busy', 'true');
  loadNotice = setTimeout(() => {
    description.textContent = `Loading the ${button.textContent} preview…`;
  }, 200);
  image.src = 'assets/' + file;
  try {
    await image.decode();
    if (image !== nextImage) return;
    preview.src = image.src;
    preview.alt = `LidPilot menu bar panel with ${button.textContent} active for one hour and a Turn Off button.`;
    displayed = button;
    if (description.textContent !== detail) description.textContent = detail;
  } catch {
    if (image !== nextImage) return;
    selectMode(displayed);
    description.textContent = `Couldn’t load ${button.textContent}. Select it to retry.`;
  } finally {
    if (image === nextImage) {
      clearTimeout(loadNotice);
      panel.removeAttribute('aria-busy');
      nextImage = null;
    }
  }
}
for (const button of buttons) button.addEventListener('click', () => showMode(button));

const film = document.querySelector('#intro-film');
const playFilm = document.querySelector('.film-play');
if (film.paused && !film.currentTime && !film.error && document.activeElement !== film) {
  function useNativePlayer() {
    film.inert = false;
    film.controls = true;
    if (document.activeElement === playFilm) film.focus({ preventScroll: true });
    playFilm.hidden = true;
  }
  // Hand off on the play request, even while buffering or if the browser blocks it.
  film.addEventListener('play', useNativePlayer, { once: true });
  playFilm.addEventListener('click', () => film.play().catch(useNativePlayer));
  film.controls = false;
  film.inert = true;
  playFilm.hidden = false;
}
document.addEventListener('visibilitychange', () => {
  if (document.hidden) film.pause();
});

const copy = document.querySelector('[data-copy-command]');
const command = document.getElementById(copy.dataset.copyCommand);
const feedback = document.getElementById(copy.getAttribute('aria-describedby'));
let copyAttempt = 0;
let copyTimer;

copy.hidden = false;
copy.addEventListener('click', async () => {
  const attempt = ++copyAttempt;
  clearTimeout(copyTimer);
  copy.removeAttribute('data-state');
  feedback.textContent = '';
  copyTimer = setTimeout(() => {
    copy.dataset.state = 'pending';
    feedback.textContent = 'Copying the command…';
  }, 200);
  try {
    await navigator.clipboard.writeText(command.textContent.trim());
    if (attempt !== copyAttempt) return;
    clearTimeout(copyTimer);
    copy.dataset.state = 'copied';
    feedback.textContent = 'Copied. Paste in Terminal.';
    copyTimer = setTimeout(() => {
      copy.removeAttribute('data-state');
      feedback.textContent = '';
    }, 2400);
  } catch {
    if (attempt !== copyAttempt) return;
    clearTimeout(copyTimer);
    copy.removeAttribute('data-state');
    const selection = window.getSelection();
    if (selection?.isCollapsed) selection.selectAllChildren(command);
    feedback.textContent = selection?.toString() === command.textContent
      ? 'Copy the selected command manually.'
      : 'Select the command and copy it manually.';
  }
});
