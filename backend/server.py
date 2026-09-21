#!/usr/bin/env python3
"""Run the standalone example backend with `python3 backend/server.py`."""

import argparse
from http.server import ThreadingHTTPServer
from app.http import handler
from app.store import DemoStore


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8080)
    args = parser.parse_args()
    server = ThreadingHTTPServer((args.host, args.port), handler(DemoStore()))
    print(f"Relo demo backend listening on http://{args.host}:{args.port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
