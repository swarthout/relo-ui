import { readFileSync, readdirSync, mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { gzipSync, brotliCompressSync } from 'node:zlib';
const root = resolve(import.meta.dirname, '../..');
function totals(directory, predicate) {
  const paths = readdirSync(directory, { recursive: true }).filter((name) =>
    predicate(String(name)),
  );
  return paths.reduce(
    (sum, name) => {
      const bytes = readFileSync(resolve(directory, name));
      return {
        files: sum.files + 1,
        raw: sum.raw + bytes.length,
        gzip: sum.gzip + gzipSync(bytes, { level: 9 }).length,
        brotli: sum.brotli + brotliCompressSync(bytes).length,
      };
    },
    { files: 0, raw: 0, gzip: 0, brotli: 0 },
  );
}
const report = {
  note: 'ESM gzip sums compress each module separately; playground JS includes SDK, and is not an incremental editor download estimate.',
  wasm: totals(resolve(root, 'web/packages/web/dist/wasm'), (name) => name.endsWith('.wasm')),
  sdkEsm: totals(resolve(root, 'web/packages/web/dist'), (name) => name.endsWith('.js')),
  reactEsm: totals(resolve(root, 'web/packages/react/dist'), (name) => name.endsWith('.js')),
  componentsEsm: totals(resolve(root, 'web/packages/components/dist'), (name) =>
    name.endsWith('.js'),
  ),
  playgroundJsIncludesSdk: totals(resolve(root, 'web/playground/dist/assets'), (name) =>
    name.endsWith('.js'),
  ),
  playgroundCss: totals(resolve(root, 'web/playground/dist/assets'), (name) =>
    name.endsWith('.css'),
  ),
  editorEntry: totals(resolve(root, 'web/playground/dist/assets'), (name) =>
    /^index-.*\.js$/.test(name),
  ),
};
mkdirSync(resolve(root, 'artifacts/web/metrics'), { recursive: true });
writeFileSync(
  resolve(root, 'artifacts/web/metrics/sizes.json'),
  JSON.stringify(report, null, 2) + '\n',
);
console.log(JSON.stringify(report, null, 2));
// Desktop CI regression ceilings; mobile release budgets require device measurements.
if (
  report.wasm.raw > 1_400_000 ||
  report.wasm.gzip > 550_000 ||
  report.wasm.brotli > 450_000 ||
  report.sdkEsm.gzip > 150_000 ||
  report.playgroundJsIncludesSdk.gzip > 200_000
)
  throw new Error('Download regression ceiling exceeded');
