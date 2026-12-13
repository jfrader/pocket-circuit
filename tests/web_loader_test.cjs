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
    "/index.audio.worklet.js": ["text/javascript", "index.audio.worklet.js"],
    "/index.audio.position.worklet.js": ["text/javascript", "index.audio.position.worklet.js"],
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
    if (filename === `index.${stalled}` && pageRequests === 1) {
      const chunk = createReadStream(join(directory, filename), { end: FIRST_CHUNK_BYTES - 1 });
      response.on("close", () => chunk.destroy());
      chunk.pipe(response, { end: false });
      return;
    }
    if (filename === "index.wasm" && pageRequests === 1 && stalled === "pck") {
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
  const url = await serveExport(t, { stalled: "pck", unknownSize: true });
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

test("a known-size WASM body stall preserves measured progress and offers Reload", { timeout: 45_000 }, async t => {
  const url = await serveExport(t, { stalled: "wasm" });
  const browser = await browserFor(t);
  const page = await browser.newPage();
  const pack = page.waitForEvent("requestfinished", request => request.url().endsWith("/index.pck"));
  await page.goto(url);
  await pack;
  await page.waitForFunction(() => {
    const progress = document.querySelector("progress");
    return progress.value > 0 && progress.value < progress.max;
  }, undefined, { timeout: 20_000 });
  const percentage = page.getByText(/^\d+(?:\.\d+)?%$/);
  const reload = page.getByRole("button", { name: "Reload", exact: true });
  assert.ok(await percentage.isVisible());
  assert.equal(await reload.isVisible(), false);
  const progressSeen = performance.now();
  await reload.waitFor({ timeout: 20_000 });
  assert.ok(performance.now() - progressSeen >= 14_000);
  assert.ok(await percentage.isVisible());
  assert.ok(await page.getByText("Download stalled.", { exact: true }).isVisible());
});

test("finished unknown-size downloads never stall during long WASM initialization", { timeout: 60_000 }, async t => {
  const url = await serveExport(t, { unknownSize: true });
  const browser = await browserFor(t);
  const page = await browser.newPage();
  await page.addInitScript(() => {
    const instantiate = WebAssembly.instantiateStreaming;
    WebAssembly.instantiateStreaming = async (...args) => {
      const result = await instantiate(...args);
      await new Promise(resolve => { window.releaseWasmInitialization = resolve; });
      return result;
    };
  });
  const pack = page.waitForEvent("requestfinished", request => request.url().endsWith("/index.pck"));
  await page.goto(url);
  await pack;
  await page.waitForFunction(() => typeof window.releaseWasmInitialization === "function");
  await page.waitForTimeout(16_000);
  assert.equal(await page.getByRole("button", { name: "Reload", exact: true }).isVisible(), false);
  assert.ok(await page.getByRole("progressbar", { name: "Preparing" }).isVisible());
  await page.evaluate(() => window.releaseWasmInitialization());
  await page.getByRole("button", { name: "Start", exact: true }).waitFor();
});

async function assertCanvasSize(page, css, backing) {
  await page.waitForFunction(({ css, backing }) => {
    const canvas = document.querySelector("canvas");
    const rect = canvas.getBoundingClientRect();
    return rect.width === css[0] && rect.height === css[1]
      && canvas.width === backing[0] && canvas.height === backing[1];
  }, { css, backing }, { timeout: 5_000 });
  const pixels = await page.locator("#game").evaluate(canvas => canvas.width * canvas.height);
  assert.ok(pixels <= 2560 * 1440, `${pixels} backing pixels exceed the desktop render cap`);
}

test("the canvas matches device pixels up to the render cap and stays sized across fullscreen", { timeout: 150_000 }, async t => {
  const url = await serveExport(t);
  const browser = await browserFor(t);
  const viewportsByDpr = [
    [1, [
      { width: 1280, height: 720, backing: [1280, 720] },
      { width: 2560, height: 1440, backing: [2560, 1440] },
      { width: 3840, height: 2160, backing: [2560, 1440] },
    ]],
    [2, [
      { width: 1280, height: 720, backing: [2560, 1440] },
      { width: 1280, height: 800, backing: [2428, 1517] },
    ]],
    [3, [
      { width: 1280, height: 800, backing: [2428, 1517] },
    ]],
  ];
  for (const [deviceScaleFactor, viewports] of viewportsByDpr) {
    const [{ width, height }] = viewports;
    const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor });
    try {
      await page.goto(url);
      await page.getByRole("button", { name: "Start", exact: true }).click({ timeout: 45_000 });
      await page.locator("#game.is-running").waitFor({ timeout: 45_000 });
      for (const { width, height, backing } of viewports) {
        await page.setViewportSize({ width, height });
        await assertCanvasSize(page, [width, height], backing);
        if (deviceScaleFactor === 2) {
          await page.getByRole("button", { name: "Fullscreen", exact: true }).click();
          await page.waitForFunction(() => document.fullscreenElement?.id === "shell");
          await assertCanvasSize(page, [width, height], backing);
          await page.getByRole("button", { name: "Exit fullscreen", exact: true }).click();
          await page.waitForFunction(() => !document.fullscreenElement && document.activeElement?.id === "game");
          await page.setViewportSize({ width: 960, height: 540 });
          await assertCanvasSize(page, [960, 540], [1920, 1080]);
        }
      }
    } finally {
      await page.close();
    }
  }
});
