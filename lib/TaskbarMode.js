.pragma library

var FULL = "full";
var OVERLAY = "overlay";
var HIDDEN = "hidden";

var MIN_TIMEOUT = 300;
var MAX_TIMEOUT = 5000;
var DEFAULT_TIMEOUT = 1000;

// Shortcuts that step through choices show the segment they act on.
// Everything else acts right away and shows nothing.
var SEGMENTS = {
  cycleSlot: "slots",
  taskbarNext: "slots",
  taskbarPrev: "slots",
  moveActiveBy: "slots",
  trayPrev: "tray",
  trayNext: "tray",
  openTrayMenu: "tray"
};

// Shortcuts that keep working in Hidden.
var ALWAYS_ALLOWED = { toggleSidebar: true, closeActive: true, trayMenuClose: true };

function isMode(value) {
  return value === FULL || value === OVERLAY || value === HIDDEN;
}

function toggled(mode) {
  return mode === FULL ? OVERLAY : FULL;
}

function allows(mode, action) {
  return mode !== HIDDEN || ALWAYS_ALLOWED[action] === true;
}

function segmentFor(mode, action) {
  return mode === OVERLAY ? (SEGMENTS[action] || "") : "";
}

function clampTimeout(value) {
  var ms = typeof value === "number" ? value : NaN;
  if (!isFinite(ms)) return DEFAULT_TIMEOUT;
  return Math.round(Math.max(MIN_TIMEOUT, Math.min(MAX_TIMEOUT, ms)));
}

function parse(raw) {
  var data = null;
  try {
    data = JSON.parse(raw);
  } catch (e) {}
  if (!data || typeof data !== "object") data = {};
  return {
    mode: isMode(data.mode) ? data.mode : FULL,
    overlayTimeout: clampTimeout(data.overlayTimeout)
  };
}

function serialize(mode, overlayTimeout) {
  return JSON.stringify({ mode: mode, overlayTimeout: clampTimeout(overlayTimeout) }) + "\n";
}
