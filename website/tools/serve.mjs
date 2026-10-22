// Production preview with the same sandbox asset policies required by hosting.
import { createServer } from "node:http";
import { createReadStream, existsSync, statSync } from "node:fs";
import { resolve, extname, sep } from "node:path";

const root = resolve(import.meta.dirname, "../build");
const port = Number(process.env.PORT || 3000);
const types = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript",
  ".css": "text/css",
  ".json": "application/json",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".mp4": "video/mp4",
  ".wasm": "application/wasm",
};
createServer((req, res) => {
  let path;
  try {
    path = decodeURIComponent(new URL(req.url, "http://localhost").pathname);
  } catch {
    res.writeHead(400).end();
    return;
  }
  let file = resolve(root, "." + path);
  if (file !== root && !file.startsWith(root + sep)) {
    res.writeHead(403).end();
    return;
  }
  if (existsSync(file) && statSync(file).isDirectory())
    file = resolve(file, "index.html");
  if (!existsSync(file) || !statSync(file).isFile()) {
    file = resolve(root, "404.html");
    res.statusCode = 404;
    if (!existsSync(file)) {
      res.end("Not found");
      return;
    }
  }
  const extension = extname(file);
  res.setHeader("Content-Type", types[extension] || "application/octet-stream");
  res.setHeader("X-Content-Type-Options", "nosniff");
  res.setHeader("Access-Control-Allow-Origin", "*");
  if (path.startsWith("/demo-runtime/")) {
    res.setHeader(
      "Content-Security-Policy",
      `default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; connect-src http://127.0.0.1:${port} http://localhost:${port}; img-src https: http: blob:; object-src 'none'; base-uri 'self'; frame-src 'self'`,
    );
  }
  if (
    extension === ".wasm" &&
    /\bbr\b/.test(req.headers["accept-encoding"] || "") &&
    existsSync(file + ".br")
  ) {
    file += ".br";
    res.setHeader("Content-Encoding", "br");
    res.setHeader("Vary", "Accept-Encoding");
  }
  const size = statSync(file).size;
  const range = req.headers.range?.match(/^bytes=(\d+)-(\d*)$/);
  if (range) {
    const start = Number(range[1]),
      end = range[2] ? Math.min(Number(range[2]), size - 1) : size - 1;
    if (start > end || start >= size) {
      res.writeHead(416, { "Content-Range": `bytes */${size}` }).end();
      return;
    }
    res.writeHead(206, {
      "Content-Range": `bytes ${start}-${end}/${size}`,
      "Accept-Ranges": "bytes",
      "Content-Length": end - start + 1,
    });
    if (req.method === "HEAD") res.end();
    else createReadStream(file, { start, end }).pipe(res);
  } else {
    res.setHeader("Content-Length", size);
    if (req.method === "HEAD") res.end();
    else createReadStream(file).pipe(res);
  }
}).listen(port, "127.0.0.1", () =>
  console.log(`Relo UI documentation: http://127.0.0.1:${port}/`),
);
