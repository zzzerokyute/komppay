#!/usr/bin/env python3
"""Forward JSON-RPC from a local port to an HTTPS RPC host at pinned addresses.

Use when the local resolver returns a wrong address for the RPC host. The
caller resolves the host some other way (fork.sh uses DNS over HTTPS) and
passes the addresses here. TLS is still verified against the real host name.

usage: forwarder.py <listen-host> <listen-port> <rpc-host> <ip> [<ip> ...]
"""

import http.client
import http.server
import socket
import ssl
import sys
import threading

LISTEN_HOST, LISTEN_PORT, RPC_HOST = sys.argv[1], int(sys.argv[2]), sys.argv[3]
IPS = sys.argv[4:]
if not IPS:
    sys.exit("forwarder: need at least one address for " + RPC_HOST)

CONTEXT = ssl.create_default_context()
LOCAL = threading.local()
NEXT_IP = [0]
NEXT_LOCK = threading.Lock()


class PinnedHTTPSConnection(http.client.HTTPSConnection):
    """HTTPS to a fixed address, with SNI and certificate checks for RPC_HOST."""

    def __init__(self, ip):
        super().__init__(RPC_HOST, 443, timeout=60, context=CONTEXT)
        self.ip = ip

    def connect(self):
        sock = socket.create_connection((self.ip, 443), self.timeout)
        self.sock = CONTEXT.wrap_socket(sock, server_hostname=RPC_HOST)


def connection():
    conn = getattr(LOCAL, "conn", None)
    if conn is None:
        with NEXT_LOCK:
            ip = IPS[NEXT_IP[0] % len(IPS)]
            NEXT_IP[0] += 1
        conn = PinnedHTTPSConnection(ip)
        LOCAL.conn = conn
    return conn


def drop_connection():
    conn = getattr(LOCAL, "conn", None)
    if conn is not None:
        conn.close()
    LOCAL.conn = None


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        last_error = None
        for _ in range(3):
            try:
                conn = connection()
                conn.request(
                    "POST",
                    "/",
                    body=body,
                    headers={"Content-Type": "application/json", "Host": RPC_HOST},
                )
                resp = conn.getresponse()
                data = resp.read()
                self.send_response(resp.status)
                self.send_header("Content-Type", resp.getheader("Content-Type", "application/json"))
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return
            except ssl.SSLCertVerificationError as err:
                # Never retry or bypass a bad certificate. That is the hijack this file exists to avoid.
                last_error = err
                drop_connection()
                break
            except (OSError, http.client.HTTPException) as err:
                last_error = err
                drop_connection()
        msg = ('{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"forwarder: %s"}}' % last_error).encode()
        self.send_response(502)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(msg)))
        self.end_headers()
        self.wfile.write(msg)

    def log_message(self, fmt, *args):
        pass


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True


if __name__ == "__main__":
    print("forwarder: %s:%d -> https://%s via %s" % (LISTEN_HOST, LISTEN_PORT, RPC_HOST, ",".join(IPS)), flush=True)
    Server((LISTEN_HOST, LISTEN_PORT), Handler).serve_forever()
