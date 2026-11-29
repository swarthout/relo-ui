import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, existsSync } from "node:fs";
import { resolve } from "node:path";
import { rankEntries } from "../src/utils/search.ts";

const root = resolve(import.meta.dirname, "../..");
const json = (path) => JSON.parse(readFileSync(resolve(root, path), "utf8"));
const entries = json("website/static/demos/search-index.json");
const html = (route) =>
  readFileSync(
    resolve(root, "website/build", route.replace(/^\//, ""), "index.html"),
    "utf8",
  );

test("API lookup reaches the intended reference within the top three results", () => {
  for (const [query, route] of Object.entries({
    model: "/docs/reference/attributes/model",
    show: "/docs/reference/attributes/show",
    if: "/docs/reference/attributes/if",
    key: "/docs/reference/attributes/key",
    "ui:Button": "/docs/reference/components/button",
    "transition-opacity": "/docs/reference/motion/transition",
    "duration-300": "/docs/reference/motion/duration",
    "spring-response": "/docs/reference/motion/spring",
    "motion-none": "/docs/reference/motion/policy",
    "animation speed": "/docs/reference/motion/spring",
    hide: "/docs/reference/attributes/show",
    padding: "/docs/reference/styles/spacing",
  })) {
    const hits = rankEntries(entries, query, 3);
    assert(
      hits.some((hit) => hit.url.split("#")[0] === route),
      `${query}: ${hits.map((hit) => hit.url)}`,
    );
  }
});

test("search entries link to built pages and real section anchors", () => {
  for (const entry of entries.filter((entry) =>
    entry.url.startsWith("/docs/"),
  )) {
    const [route, anchor] = entry.url.split("#");
    const body = html(route);
    if (anchor) assert(body.includes(`id="${anchor}"`), entry.url);
  }
});

test("all previous document routes and heading anchors remain reachable", () => {
  const legacy = json("website/tools/legacy-routes.json");
  // Same slugging as GitHub/Docusaurus for the headings recorded in this inventory.
  const slug = (text) =>
    text
      .toLowerCase()
      .replace(/[^\p{L}\p{N}_\- ]/gu, "")
      .replaceAll(" ", "-");
  for (const entry of legacy) {
    const body = html(entry.route);
    for (const title of entry.headings)
      assert(
        body.includes(`id="${slug(title)}"`),
        `${entry.route}#${slug(title)}`,
      );
  }
});

test("every registry export and native contract is rendered as static reference", () => {
  const registry = json("components/registry/index.json");
  for (const name of registry.builtins) {
    const body = html("/docs/reference/native/" + name.toLowerCase());
    assert(body.includes("Defaults, values, and validation"), name);
  }
  for (const [family, item] of Object.entries(registry.items)) {
    const body = html("/docs/reference/components/" + family);
    for (const name of item.exports)
      assert(body.includes(`id="${name.toLowerCase()}"`), name);
  }
  assert(html("/docs/reference").includes("/docs/reference/attributes/model"));
  assert(
    html("/docs/components/reference").includes(
      "/docs/reference/components/button",
    ),
  );
});

test("focused demos have exported source, valid guide/API destinations, and static lesson snippets", () => {
  const catalog = json("examples/docs/catalog.json");
  const exported = json("website/static/demos/index.json");
  assert.equal(new Set(exported.map((item) => item.id)).size, exported.length);
  for (const item of catalog) {
    const document = json("website/static/demos/" + item.id + ".json");
    assert(document.source && document.editorSource, item.id);
    assert(
      exported.some((demo) => demo.id === item.id && demo.topic === item.topic),
      item.id,
    );
    assert(
      existsSync(
        resolve(root, "website/build", item.guide.slice(1), "index.html"),
      ),
      item.guide,
    );
    assert(
      existsSync(
        resolve(root, "website/build", item.reference.slice(1), "index.html"),
      ),
      item.reference,
    );
  }
  assert(html("/docs/first-screen").includes("Hello, Relo UI"));
});
