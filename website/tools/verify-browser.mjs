// Production-preview checks using the repository's existing Playwright installation.
import { createRequire } from "node:module";
import { spawn } from "node:child_process";
import { readFileSync, mkdirSync } from "node:fs";
import { resolve } from "node:path";

const root = resolve(import.meta.dirname, "../..");
process.env.PLAYWRIGHT_BROWSERS_PATH ||= resolve(
  root,
  "artifacts/web/browsers",
);
const require = createRequire(resolve(root, "web/package.json"));
const { chromium, expect } = require("@playwright/test");
const catalog = JSON.parse(
  readFileSync(resolve(root, "examples/docs/catalog.json"), "utf8"),
);
const artifacts = resolve(root, "artifacts/website/docs-overhaul");
mkdirSync(artifacts, { recursive: true });
const port = 3047;
const server = spawn(
  process.execPath,
  [resolve(root, "website/tools/serve.mjs")],
  {
    env: { ...process.env, PORT: String(port) },
    stdio: ["ignore", "pipe", "pipe"],
  },
);
let browser;
try {
  let ready = false;
  for (let attempt = 0; attempt < 100; attempt++) {
    try {
      ready = (await fetch(`http://127.0.0.1:${port}/`)).ok;
    } catch {}
    if (ready) break;
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  if (!ready) throw new Error("Documentation preview did not start");
  console.log("Preview ready; launching Chromium");
  browser = await chromium.launch();
  const page = await browser.newPage({
    viewport: { width: 1440, height: 1000 },
  });
  // GitHub Pages can serve HTTP while a custom domain certificate is provisioning.
  await page.addInitScript(() => {
    Object.defineProperty(Crypto.prototype, "randomUUID", { value: undefined });
  });
  page.setDefaultTimeout(15000);
  page.setDefaultNavigationTimeout(15000);
  const errors = [];
  page.on("pageerror", (error) => {
    errors.push(error.message);
    console.error(error.message);
  });
  await page.goto(`http://127.0.0.1:${port}/playground?example=hello`);
  console.log("Playground loaded");
  console.log(
    "Catalog options:",
    await page.getByLabel("Choose example").locator("option").count(),
  );
  const choose = async (id) => {
    console.log("Preparing", id);
    await page.getByLabel("Choose example").selectOption(id, { timeout: 5000 });
    console.log("Selected", id);
    await expect(page.locator(".demo-state")).toHaveText("Live preview", {
      timeout: 15000,
    });
    await expect(page.locator(".demo-error")).toHaveCount(0);
    return page.frameLocator('iframe[title$="live preview"]');
  };
  for (const item of catalog) {
    try {
      await choose(item.id);
      console.log(`Mounted ${item.id}`);
    } catch (error) {
      console.error("Failed example", item.id, error.message);
      await page.screenshot({
        path: resolve(artifacts, "failed-" + item.id + ".png"),
      });
      throw error;
    }
  }
  let frame = await choose("press-counter");
  await frame.getByRole("button", { name: "Press me" }).click();
  await expect(
    frame.getByText("You pressed the button", { exact: true }),
  ).toBeVisible();
  frame = await choose("edit-value");
  await frame.getByRole("textbox", { name: "Your name" }).fill("Taylor");
  await expect(frame.getByText("Hello, Taylor", { exact: true })).toBeVisible();
  frame = await choose("visibility-lifetime");
  await frame
    .getByRole("textbox", { name: "Retained with show" })
    .fill("Keep this");
  await frame
    .getByRole("textbox", { name: "Recreated with if" })
    .fill("Discard this");
  await frame.getByRole("button", { name: "Show or hide" }).click();
  await frame.getByRole("button", { name: "Show or hide" }).click();
  await expect(
    frame.getByRole("textbox", { name: "Retained with show" }),
  ).toHaveValue("Keep this");
  await expect(
    frame.getByRole("textbox", { name: "Recreated with if" }),
  ).toHaveValue("");
  frame = await choose("data-retention");
  await frame.getByRole("button", { name: "Save locally" }).click();
  await page.getByRole("tab", { name: "Data.json" }).click();
  await page
    .getByRole("textbox", { name: /JSON data$/ })
    .fill('{"message":"Updated data"}');
  await expect(frame.getByText("Updated data", { exact: true })).toBeVisible();
  await expect(frame.getByText("Saved", { exact: true })).toBeVisible();
  await page.getByRole("tab", { name: "Screen.xml" }).click();
  frame = await choose("save-action");
  await frame.getByRole("button", { name: "Save name" }).click();
  await expect(frame.getByText("Saved Sam", { exact: true })).toBeVisible();
  frame = await choose("save-error");
  const actionSource = page.getByRole("textbox", {name: /XML source$/});
  await actionSource.fill((await actionSource.inputValue()).replace("{name:'Sam'}", "{name:42}"));
  await expect(page.locator(".demo-state")).toHaveText("Live preview");
  await frame.getByRole("button", {name: "Save name"}).click();
  await expect(frame.locator('[data-relo-type="Text"]')).not.toHaveText("Ready");
  await expect(page.locator(".demo-error")).toHaveCount(0);
  frame = await choose("motion-reorder");
  await frame.getByRole("button", { name: "Reverse order" }).click();
  await expect(frame.locator("#surface")).toContainText("Ship");
  frame = await choose("dialog");
  await frame.getByRole("button", { name: "Open dialog" }).click();
  await frame
    .getByRole("textbox", { name: "Draft", exact: true })
    .fill("Retained draft");
  await frame.getByRole("button", { name: "Close", exact: true }).click();
  await frame.getByRole("button", { name: "Open dialog" }).click();
  await expect(
    frame.getByRole("textbox", { name: "Draft", exact: true }),
  ).toHaveValue("Retained draft");
  // Editor error recovery retains the working document.
  frame = await choose("hello");
  const editor = page.getByRole("textbox", { name: /XML source$/ });
  const original = await editor.inputValue();
  await editor.fill("<Column>");
  await expect(page.locator(".demo-error")).toBeVisible();
  await expect(
    frame.getByText("Hello, Relo UI", { exact: true }),
  ).toBeVisible();
  await page.getByRole("button", { name: /Reset/ }).click();
  await expect(page.locator(".demo-state")).toHaveText("Live preview");
  await page
    .getByRole("textbox", { name: /XML source$/ })
    .fill(original.replace("Hello, Relo UI", "Draft handoff"));
  await expect(
    page.frameLocator("iframe").getByText("Draft handoff", { exact: true }),
  ).toBeVisible();
  const download = page.waitForEvent("download");
  await page.getByRole("button", { name: "Download", exact: true }).click();
  await expect((await download).suggestedFilename()).toBe("hello.json");
  frame = await choose("component-props");
  await page.getByRole("tab", { name: "Definitions.xml" }).click();
  const definitions = page.getByRole("textbox", {
    name: /component definitions$/,
  });
  await definitions.fill(
    (await definitions.inputValue()).replace("Hello, ", "Welcome, "),
  );
  await expect(frame.getByText("Welcome, Sam", { exact: true })).toBeVisible();
  await expect(frame.getByText("Welcome, Jo", { exact: true })).toBeVisible();
  frame = await choose("opacity");
  await page.getByText("Environment & events").click();
  await page.getByLabel("Motion policy", { exact: true }).selectOption("off");
  await frame.getByRole("button", { name: "Change target" }).click();
  await expect(frame.locator('[data-relo-type="View"]')).toHaveCSS(
    "opacity",
    "0.25",
  );
  await page
    .getByLabel("Motion policy", { exact: true })
    .selectOption("reduced");
  await frame.getByRole("button", { name: "Change target" }).click();
  await expect(frame.locator('[data-relo-type="View"]')).toHaveCSS(
    "opacity",
    "1",
  );
  // Canonical compatibility destination and reference filtering.
  await page.goto(
    `http://127.0.0.1:${port}/docs/components/reference?component=button`,
  );
  await expect(page).toHaveURL(/\/docs\/reference\/components\/button\/?$/);
  await expect(page.locator("#rcbutton-prop-label")).toBeVisible();
  await page.goto(`http://127.0.0.1:${port}/docs/reference/`);
  await page.getByRole("searchbox", { name: "Find an API" }).fill("model");
  await expect(
    page
      .locator(".reference-index")
      .getByRole("link", { name: "model", exact: true }),
  ).toBeVisible();
  await page.getByRole("searchbox", { name: "Find an API" }).fill("");
  await page.screenshot({ path: resolve(artifacts, "reference-desktop.png") });
  await page.getByRole("button", { name: "Search documentation" }).click();
  await page
    .getByRole("searchbox", { name: "Search query" })
    .fill("duration-300");
  await page.locator(".search-results a").first().click();
  await expect(page).toHaveURL(/\/reference\/motion\/duration/);
  await page.keyboard.press(process.platform === "darwin" ? "Meta+k" : "Control+k");
  await expect(page.getByRole("dialog", {name: "Search Relo UI documentation"})).toBeVisible();
  await page.keyboard.press("Escape");
  // Inline editor drafts survive the handoff to the full playground.
  await page.goto(`http://127.0.0.1:${port}/docs/first-screen/`);
  await expect(page.locator(".demo-state")).toHaveText("Live preview");
  await page
    .getByRole("textbox", { name: /XML source$/ })
    .fill('<Text text="Inline draft" />');
  await expect(
    page.frameLocator("iframe").getByText("Inline draft", { exact: true }),
  ).toBeVisible();
  await page
    .getByRole("button", { name: "Playground ↗", exact: true })
    .click();
  await expect(
    page.frameLocator("iframe").getByText("Inline draft", { exact: true }),
  ).toBeVisible();
  // Narrow layouts, keyboard search, and reduced motion/dark appearance.
  await page.setViewportSize({ width: 390, height: 844 });
  await page.emulateMedia({ colorScheme: "dark", reducedMotion: "reduce" });
  await page.goto(`http://127.0.0.1:${port}/docs/first-screen/`);
  await expect(page.locator(".demo-state")).toHaveText("Live preview");
  await page.locator("iframe").scrollIntoViewIfNeeded();
  await expect(
    page.frameLocator("iframe").getByText("Hello, Relo UI", { exact: true }),
  ).toBeVisible();
  const width = await page.evaluate(() => ({
    content: document.documentElement.scrollWidth,
    viewport: innerWidth,
  }));
  if (width.content > width.viewport + 1)
    throw new Error(`Narrow page overflows: ${JSON.stringify(width)}`);
  await page.evaluate(() => window.scrollTo(0, 0));
  await page.screenshot({
    path: resolve(artifacts, "first-screen-mobile.png"),
    fullPage: true,
  });
  await page.setViewportSize({ width: 1440, height: 1000 });
  await page.goto(`http://127.0.0.1:${port}/docs/motion/`);
  await expect(page.locator(".demo-state")).toHaveText("Live preview");
  await page.screenshot({
    path: resolve(artifacts, "motion-desktop.png"),
    fullPage: true,
  });
  if (errors.length) throw new Error("Browser errors:\n" + errors.join("\n"));
  console.log(
    `Verified ${catalog.length} mounted examples, key interactions, editor recovery, download, search, compatibility, and responsive layouts.`,
  );
} finally {
  await browser?.close();
  server.kill();
}
