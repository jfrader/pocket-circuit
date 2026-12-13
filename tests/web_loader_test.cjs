const assert = require("node:assert/strict");
const { readFileSync, createReadStream } = require("node:fs");
const { createServer } = require("node:http");
const { join } = require("node:path");
const { test } = require("node:test");
const { chromium } = require("playwright");

const SLOW_3G = {
  offline: false,
  latency: 400,
  downloadThroughput: 50_000,
  uploadThroughput: 50_000,
  connectionType: "cellular3g",
};
const FIRST_CHUNK_BYTES = 128_000;

async function serveExport(t, { stalled = false, unknownSize = false } = {}) {
  const directory = process.env.POCKET_CIRCUIT_WEB_DIR;
  assert.ok(directory, "Set POCKET_CIRCUIT_WEB_DIR to a Web export directory");
  const html = readFileSync(join(directory, "index.html"), "utf8");
  const pages = {
    "/": ["text/html", null],
    "/index.js": ["text/javascript", "index.js"],
    "/index.wasm": ["application/wasm", "index.wasm"],
    "/index.pck": ["application/octet-stream", "index.pck"],
  };
  let pageRequests = 0;

  const server = createServer((request, response) => {
    response.setHeader("Cross-Origin-Opener-Policy", "same-origin");
    response.setHeader("Cross-Origin-Embedder-Policy", "require-corp");
    const asset = pages[request.url];
    if (!asset) {
      response.writeHead(404).end();
      return;
    }
    const [type, filename] = asset;
    response.setHeader("Content-Type", type);
    if (!filename) {
      pageRequests++;
      response.end(unknownSize ? html.replace(/"fileSizes":\{[^}]*\}/, '"fileSizes":{}') : html);
      return;
    }
    if (filename === "index.pck" && pageRequests === 1 && stalled) {
      const chunk = createReadStream(join(directory, filename), { end: FIRST_CHUNK_BYTES - 1 });
      response.on("close", () => chunk.destroy());
      chunk.pipe(response, { end: false });
      return;
    }
    if (filename === "index.wasm" && pageRequests === 1 && stalled) {
      // Let the pack send the only bytes before the simulated outage.
      return;
    }
    createReadStream(join(directory, filename)).pipe(response);
  });
  await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
  t.after(() => {
    server.closeAllConnections();
    server.close();
  });
  return `http://127.0.0.1:${server.address().port}/`;
}

async function browserFor(t) {
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM_EXECUTABLE,
    args: ["--enable-webgl", "--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader"],
  });
  t.after(() => browser.close());
  return browser;
}

test("unknown download size shows bytes, offers Reload after a stall, and can recover by reloading", { timeout: 90_000 }, async t => {
  const url = await serveExport(t, { stalled: true, unknownSize: true });
  const browser = await browserFor(t);
  const page = await browser.newPage();
  const client = await page.context().newCDPSession(page);
  await client.send("Network.emulateNetworkConditions", SLOW_3G);
  await page.goto(url);
  const progress = page.getByRole("progressbar");
  const reload = page.getByRole("button", { name: "Reload", exact: true });
  await page.getByText("0.13 MB", { exact: true }).waitFor({ timeout: 20_000 });
  assert.equal(await progress.getAttribute("value"), null);
  assert.equal(await reload.isVisible(), false);

  const lastBytesSeen = performance.now();
  await reload.waitFor({ timeout: 20_000 });
  assert.ok(performance.now() - lastBytesSeen >= 14_000, "Reload waits 15 seconds since the last bytes");
  assert.ok(await page.getByText("Download stalled.", { exact: true }).isVisible());
  assert.ok(await page.getByText("0.13 MB", { exact: true }).isVisible());

  await client.send("Network.emulateNetworkConditions", {
    offline: false,
    latency: 0,
    downloadThroughput: -1,
    uploadThroughput: -1,
  });
  await reload.click();
  await page.getByRole("button", { name: "Start", exact: true }).waitFor({ timeout: 45_000 });
  assert.equal(await reload.isVisible(), false);
});

test("known download size preserves measured progress during a slow connection", { timeout: 45_000 }, async t => {
  const url = await serveExport(t, { stalled: true });
  const browser = await browserFor(t);
  const page = await browser.newPage();
  const client = await page.context().newCDPSession(page);
  await client.send("Network.emulateNetworkConditions", SLOW_3G);
  await page.goto(url);
  await page.waitForFunction(() => {
    const progress = document.querySelector("progress");
    return progress.value > 0 && progress.value < progress.max;
  }, undefined, { timeout: 20_000 });
  assert.ok(await page.getByText(/^\d+(?:\.\d+)?%$/).isVisible());
  assert.equal(await page.getByRole("button", { name: "Reload", exact: true }).isVisible(), false);
});

test("the running canvas matches device pixels at each supported viewport", { timeout: 120_000 }, async t => {
  const url = await serveExport(t);
  const browser = await browserFor(t);
  for (const [width, height, deviceScaleFactor] of [[1280, 720, 1], [1920, 1080, 1], [2560, 1440, 1], [1280, 800, 2]]) {
    const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor });
    try {
      await page.goto(url);
      await page.getByRole("button", { name: "Start", exact: true }).click({ timeout: 45_000 });
      const canvas = page.locator("canvas");
      await canvas.waitFor();
      const size = await canvas.evaluate(element => ({
        backing: [element.width, element.height],
        css: [element.getBoundingClientRect().width, element.getBoundingClientRect().height],
      }));
      assert.deepEqual(size.css, [width, height], `CSS size at ${width}×${height} DPR ${deviceScaleFactor}`);
      assert.deepEqual(size.backing, size.css.map(value => value * deviceScaleFactor), `backing store at DPR ${deviceScaleFactor}`);
    } finally {
      await page.close();
    }
  }
});
