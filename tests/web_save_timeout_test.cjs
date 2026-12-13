const assert = require("node:assert/strict");
const { test } = require("node:test");
const { chromium } = require("playwright");

test("a stalled browser write times out and preserves the previous save", { timeout: 90_000 }, async (t) => {
  const url = process.env.POCKET_CIRCUIT_WEB_URL;
  assert.ok(url, "Set POCKET_CIRCUIT_WEB_URL to a served Pocket Circuit Web export");
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM_EXECUTABLE,
    args: ["--use-angle=swiftshader", "--enable-unsafe-swiftshader"],
  });
  t.after(() => browser.close());
  const page = await browser.newPage();
  await page.goto(url);
  await page.getByRole("button", { name: "Start", exact: true }).click({ timeout: 60_000 });
  await page.waitForFunction(async () => {
    const database = await new Promise((resolve, reject) => {
      const request = indexedDB.open("pocket-circuit");
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    window.readProfile = () => new Promise((resolve, reject) => {
      const request = database.transaction("saves").objectStore("saves").get("profile");
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    const profile = await window.readProfile();
    if (!profile) database.close();
    return Boolean(profile);
  });

  const previous = await page.evaluate(() => window.readProfile());
  await page.evaluate((profile) => {
    window.saveAcknowledgements = [];
    const put = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function (value, key) {
      IDBObjectStore.prototype.put = put;
      const request = put.call(this, value, key);
      const store = this;
      // Keep queuing reads after the put succeeds, so the transaction cannot
      // auto-commit. The timeout must abort a real pending IndexedDB write.
      function keepOpen() {
        store.get(key).onsuccess = keepOpen;
      }
      request.onsuccess = keepOpen;
      this.transaction.addEventListener("abort", () => { window.saveAborted = true; });
      return request;
    };
    const files = JSON.parse(profile);
    const candidate = JSON.parse(files[""]);
    candidate.reduced_motion = !candidate.reduced_motion;
    files[""] = JSON.stringify(candidate);
    window.pocketCircuitStorage.commit(JSON.stringify(files), message => window.saveAcknowledgements.push(message));
  }, previous);

  const alert = page.getByRole("alert").filter({ hasText: "Save timed out. Reload the game." });
  await alert.waitFor({ timeout: 10_000 });
  assert.equal(await page.getByRole("button", { name: "Reload", exact: true }).isVisible(), true);
  assert.equal(await page.locator("canvas").isVisible(), false);
  await page.waitForFunction(() => window.saveAborted);
  assert.equal(await page.evaluate(() => window.readProfile()), previous);
  assert.deepEqual(await page.evaluate(() => window.saveAcknowledgements), ["Save timed out. Reload the game."]);
});
