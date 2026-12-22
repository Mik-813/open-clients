const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const source = fs
  .readFileSync(new URL("../lib/TaskbarMode.js", `file://${__dirname}/`), "utf8")
  .replace(/^\.pragma library\s*/, "");
const M = {};
vm.runInNewContext(source, M);
const plain = (value) => JSON.parse(JSON.stringify(value));

test("SUPER+B swaps Full and Overlay, and leaves Hidden for Full", () => {
  assert.equal(M.toggled("full"), "overlay");
  assert.equal(M.toggled("overlay"), "full");
  assert.equal(M.toggled("hidden"), "full");
});

test("Hidden only allows the toggle, closing windows and closing a tray menu", () => {
  for (const action of ["toggleSidebar", "closeActive", "trayMenuClose"])
    assert.equal(M.allows("hidden", action), true, action);
  for (const action of ["cycleSlot", "focusSlot", "trayNext", "openTrayMenu", "openSettings", "moveActiveToSlot"]) {
    assert.equal(M.allows("hidden", action), false, action);
    assert.equal(M.allows("overlay", action), true, action);
    assert.equal(M.allows("full", action), true, action);
  }
});

test("only stepping shortcuts show a segment, and only in Overlay", () => {
  for (const action of ["cycleSlot", "taskbarNext", "taskbarPrev", "moveActiveBy"])
    assert.equal(M.segmentFor("overlay", action), "slots", action);
  for (const action of ["trayPrev", "trayNext", "openTrayMenu"])
    assert.equal(M.segmentFor("overlay", action), "tray", action);
  for (const action of ["focusSlot", "moveActiveToSlot", "closeActive", "focusHistoryBack"])
    assert.equal(M.segmentFor("overlay", action), "", action);
  assert.equal(M.segmentFor("full", "cycleSlot"), "");
  assert.equal(M.segmentFor("hidden", "trayNext"), "");
});

test("settings survive a round trip and bad files fall back to defaults", () => {
  assert.deepEqual(plain(M.parse(M.serialize("overlay", 2500))), { mode: "overlay", overlayTimeout: 2500 });
  const defaults = { mode: "full", overlayTimeout: 1000 };
  for (const raw of ["", "{", "null", "[]", '{"mode":"nope","overlayTimeout":"x"}'])
    assert.deepEqual(plain(M.parse(raw)), defaults, raw);
  assert.equal(M.parse('{"overlayTimeout":1}').overlayTimeout, 300);
  assert.equal(M.parse('{"overlayTimeout":99999}').overlayTimeout, 5000);
});
