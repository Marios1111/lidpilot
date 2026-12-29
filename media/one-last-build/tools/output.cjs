'use strict';
const fs = require('node:fs');
const path = require('node:path');

function requireNew(file) {
  if (fs.lstatSync(file, {throwIfNoEntry: false})) {
    throw Error('Output already exists. Select a fresh folder for ' + path.basename(file));
  }
}

// Encode next to the destination and never replace a file another run finished first.
async function exportMovie(file, encode) {
  requireNew(file);
  const dir = fs.mkdtempSync(path.join(path.dirname(file), '.encode-'));
  const temp = path.join(dir, path.basename(file));
  try {
    await encode(temp);
    fs.linkSync(temp, file);
    console.log(file);
  } finally {
    fs.rmSync(temp, {force: true});
    fs.rmdirSync(dir);
  }
}

module.exports = {requireNew, exportMovie};
