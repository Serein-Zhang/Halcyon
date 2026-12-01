#!/usr/bin/env python3
import http.server
import pathlib
import sys


root = pathlib.Path(sys.argv[1]).resolve()
port_file = pathlib.Path(sys.argv[2])


class LoopbackServer(http.server.ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True


class Handler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, format_string: str, *args: object) -> None:
        print(format_string % args, flush=True)


with LoopbackServer(("127.0.0.1", 0), lambda *args, **kwargs: Handler(*args, directory=str(root), **kwargs)) as server:
    port_file.write_text(str(server.server_address[1]), encoding="ascii")
    print(f"serving {root} on 127.0.0.1:{server.server_address[1]}", flush=True)
    server.serve_forever()
