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

picker.hidden = false;
for (const button of buttons) {
  button.addEventListener('click', () => {
    const [file, detail] = modes[button.dataset.mode];
    preview.src = 'assets/' + file;
    preview.alt = `LidPilot menu bar panel with ${button.textContent} active for one hour and a Turn Off button.`;
    description.textContent = detail;
    for (const other of buttons) other.setAttribute('aria-pressed', String(other === button));
  });
}

const film = document.querySelector('#intro-film');
document.addEventListener('visibilitychange', () => {
  if (document.hidden) film.pause();
});

const copy = document.querySelector('[data-copy-command]');
const command = document.getElementById(copy.dataset.copyCommand);
const feedback = document.getElementById(copy.getAttribute('aria-describedby'));

copy.hidden = false;
copy.addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText(command.textContent.trim());
    feedback.textContent = 'Copied. Paste the command into Terminal.';
  } catch {
    const range = document.createRange();
    range.selectNodeContents(command);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    feedback.textContent = 'Copy the selected command manually.';
  }
});
