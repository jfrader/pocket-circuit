const assert = require("node:assert/strict");
const { test } = require("node:test");
const { chromium } = require("playwright");

async function webPage(t, device = {}) {
  const url = process.env.POCKET_CIRCUIT_WEB_URL;
  assert.ok(url, "Set POCKET_CIRCUIT_WEB_URL to a served Pocket Circuit Web export");
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM_EXECUTABLE,
    args: ["--enable-webgl", "--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader"],
  });
  t.after(() => browser.close());
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, ...device });
  const errors = [];
  page.on("console", message => {
    const text = message.text();
    if (/(^|\s)(SCRIPT ERROR|ERROR):|Assertion failed/i.test(text)) errors.push(text);
    if (/^WebGL:.*(?:bindBuffer|bufferSubData)|^Web:.*WAV fallback/i.test(text)) t.diagnostic(text);
  });
  page.on("pageerror", error => errors.push(String(error)));
  t.after(() => assert.deepEqual(errors, [], "game errors and uncaught exceptions"));
  return { page, url };
}

function startButton(page) {
  return page.getByRole("button", { name: "Start", exact: true });
}

async function pointAtGame(page, x, y) {
  const canvas = await page.locator("#game.is-running").boundingBox();
  const designWidth = 1280;
  const designHeight = 720;
  const scale = Math.min(canvas.width / designWidth, canvas.height / designHeight);
  const left = canvas.x + (canvas.width - designWidth * scale) / 2;
  const top = canvas.y + (canvas.height - designHeight * scale) / 2;
  return [left + x * scale, top + y * scale];
}

async function readProfile(expectedReducedMotion) {
  const database = await new Promise((resolve, reject) => {
    const request = indexedDB.open("pocket-circuit");
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
  const profile = await new Promise((resolve, reject) => {
    const request = database.transaction("saves").objectStore("saves").get("profile");
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
    database.close();
  });
  if (typeof expectedReducedMotion !== "boolean") return profile;
  return profile && JSON.parse(JSON.parse(profile)[""]).reduced_motion === expectedReducedMotion
    && localStorage.getItem("pocket-circuit-pending-settings") === null;
}

function delayProfileWrites() {
  const put = IDBObjectStore.prototype.put;
  window.holdNextProfileWrite = !sessionStorage.getItem("qa-held-boot-save");
  IDBObjectStore.prototype.put = function (value, key) {
    const request = put.call(this, value, key);
    if (!window.holdNextProfileWrite || this.name !== "saves" || key !== "profile") return request;
    window.holdNextProfileWrite = false;
    sessionStorage.setItem("qa-held-boot-save", "1");
    const pending = { since: performance.now(), released: false, aborted: false, committed: false };
    window.heldProfileWrite = pending;
    const store = this;
    function keepOpen() {
      if (!pending.released) store.get(key).onsuccess = keepOpen;
    }
    request.onsuccess = keepOpen;
    store.transaction.addEventListener("abort", () => { pending.aborted = true; });
    store.transaction.addEventListener("complete", () => { pending.committed = true; });
    return request;
  };
}

test("phone rotation, render cap and menu hits work during a delayed save and survive reload", { timeout: 160_000 }, async (t) => {
  const { page, url } = await webPage(t, {
    viewport: { width: 390, height: 844 }, deviceScaleFactor: 3, hasTouch: true, isMobile: true,
  });
  await page.addInitScript(delayProfileWrites);
  await page.goto(url);
  const rotate = page.getByRole("status").filter({ hasText: "Rotate your phone to landscape" });
  await rotate.waitFor({ timeout: 60_000 });
  assert.equal(await startButton(page).isVisible(), false);
  assert.equal(await page.evaluate(() => window.pocketCircuitTouchOnly), true);
  await page.setViewportSize({ width: 844, height: 390 });
  await startButton(page).tap();
  assert.equal(await rotate.isVisible(), false);
  await page.waitForFunction(() => window.heldProfileWrite);
  const status = page.locator("#save-status");
  await status.filter({ hasText: "Saving…" }).waitFor();
  const canvas = page.locator("#game.is-running");
  await canvas.waitFor();
  const backing = await canvas.evaluate(node => ({
    width: node.width, height: node.height, cssWidth: node.clientWidth, cssHeight: node.clientHeight,
  }));
  assert.equal(backing.cssWidth, 844);
  assert.equal(backing.cssHeight, 390);
  assert.ok(backing.width * backing.height <= 1_300_000 && backing.width * backing.height > 1_290_000,
    `phone drawing buffer is capped near 1.3 MP: ${backing.width}x${backing.height}`);
  const statusBox = await status.boundingBox();
  assert.ok(statusBox.y >= 0 && statusBox.y + statusBox.height <= page.viewportSize().height,
    "Saving status is in the game viewport without scrolling");
  // Options on the title screen, then the Reduced motion row.
  await page.mouse.click(...await pointAtGame(page, 124, 524));
  await page.touchscreen.tap(...await pointAtGame(page, 622, 565));
  await page.waitForFunction(() => JSON.parse(localStorage.getItem("pocket-circuit-pending-settings"))?.reduced_motion === true);
  await page.waitForFunction(() => performance.now() - window.heldProfileWrite.since > 6_000);
  await status.filter({ hasText: "Saving…" }).waitFor();
  assert.equal(await page.evaluate(() => window.heldProfileWrite.aborted), false);
  await page.evaluate(() => { window.heldProfileWrite.released = true; });
  await page.waitForFunction(() => window.heldProfileWrite.committed);
  await page.waitForFunction(readProfile, true);
  await status.waitFor({ state: "hidden" });

  await page.setViewportSize({ width: 390, height: 844 });
  await rotate.waitFor();
  assert.equal(await page.locator("#game").isVisible(), false, "portrait must cover the running canvas");
  assert.equal(await page.locator("#game").evaluate(node => node.inert), true);
  assert.deepEqual(await page.locator("#game").evaluate(node => [node.width, node.height]), [backing.width, backing.height],
    "rotation must leave the hidden backing buffer at its landscape size");
  await page.setViewportSize({ width: 844, height: 390 });
  await canvas.waitFor();
  assert.equal(await rotate.isVisible(), false);
  assert.equal(await canvas.evaluate(node => node.inert), false);

  await page.evaluate(() => { window.holdNextProfileWrite = true; });
  await page.mouse.click(...await pointAtGame(page, 622, 565));
  await page.waitForFunction(() =>
    JSON.parse(localStorage.getItem("pocket-circuit-pending-settings"))?.reduced_motion === false
      && !window.heldProfileWrite.committed && !window.heldProfileWrite.released
  );
  await page.reload();
  await startButton(page).tap({ timeout: 60_000 });
  await page.waitForFunction(readProfile, false);
});

test("a portrait hybrid or a phone with a gamepad can start without touch driving", { timeout: 120_000 }, async (t) => {
  const { page, url } = await webPage(t, {
    viewport: { width: 390, height: 844 }, deviceScaleFactor: 3, hasTouch: true, isMobile: true,
  });
  await page.addInitScript(() => {
    const gamepad = {
      id: "Test standard gamepad", index: 0, connected: true, mapping: "standard",
      axes: [0, 0, 0, 0], buttons: Array.from({ length: 17 }, () => ({ pressed: false, touched: false, value: 0 })),
      timestamp: 0,
    };
    Object.defineProperty(navigator, "getGamepads", {
      value: () => window.connectedPad ? [gamepad] : [],
    });
  });
  await page.goto(url);
  const rotate = page.getByRole("status").filter({ hasText: "Rotate your phone to landscape" });
  await rotate.waitFor({ timeout: 60_000 });
  await page.evaluate(() => {
    window.connectedPad = true;
    window.dispatchEvent(new Event("gamepadconnected"));
  });
  await startButton(page).waitFor();
  assert.equal(await page.evaluate(() => window.pocketCircuitTouchOnly), false);
  await page.evaluate(() => {
    window.connectedPad = false;
    window.dispatchEvent(new Event("gamepaddisconnected"));
  });
  await rotate.waitFor();
  assert.equal(await startButton(page).isVisible(), false);
  await page.evaluate(() => {
    window.connectedPad = true;
    window.dispatchEvent(new Event("gamepadconnected"));
  });
  await startButton(page).tap();
  const canvas = page.locator("#game.is-running");
  await canvas.waitFor();
  assert.equal(await page.evaluate(() => window.pocketCircuitTouchOnly), false);
  assert.ok(await canvas.evaluate(node => node.width * node.height > 1_300_000),
    "gamepad mode keeps the desktop render budget");

  await page.addInitScript(() => {
    const match = window.matchMedia.bind(window);
    window.matchMedia = query => match(query === "(any-pointer: fine)" ? "(min-width: 0px)" : query);
  });
  await page.reload();
  await startButton(page).waitFor({ timeout: 60_000 });
  assert.equal(await page.evaluate(() => window.pocketCircuitTouchOnly), false);
  assert.equal(await rotate.isVisible(), false);
});

test("a stalled outcome write times out and preserves the previous save", { timeout: 120_000 }, async (t) => {
  const { page, url } = await webPage(t);
  await page.addInitScript(delayProfileWrites);
  await page.goto(url);
  await startButton(page).click({ timeout: 60_000 });
  await page.waitForFunction(() => window.heldProfileWrite);
  await page.evaluate(() => { window.heldProfileWrite.released = true; });
  await page.waitForFunction(() => window.heldProfileWrite.committed);
  const previous = await page.evaluate(readProfile);
  await page.evaluate((profile) => {
    window.saveAcknowledgements = [];
    window.holdNextProfileWrite = true;
    const files = JSON.parse(profile);
    const candidate = JSON.parse(files[""]);
    candidate.reduced_motion = !candidate.reduced_motion;
    files[""] = JSON.stringify(candidate);
    window.pocketCircuitStorage.commit(JSON.stringify(files), message => window.saveAcknowledgements.push(message));
  }, previous);

  const alert = page.getByRole("alert").filter({ hasText: "Save timed out. Reload the game." });
  await alert.waitFor({ timeout: 30_000 });
  assert.equal(await page.getByRole("button", { name: "Reload", exact: true }).isVisible(), true);
  assert.equal(await page.locator("canvas").isVisible(), false);
  await page.waitForFunction(() => window.heldProfileWrite.aborted);
  assert.equal(await page.evaluate(readProfile), previous);
  assert.deepEqual(await page.evaluate(() => window.saveAcknowledgements), ["Save timed out. Reload the game."]);
});
