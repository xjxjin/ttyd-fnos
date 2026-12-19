#!/usr/bin/env python3
"""飞牛 fnOS 统一网关前置守卫。

网关把请求（含 WebSocket）转发到 app.sock，本脚本在这一层做两件事：
1. 校验 X-Trim-Isadmin，非管理员直接返回 403（ttyd 自己不认 Header）；
2. 把 HTTP / WebSocket 原样透传到 ttyd 自己监听的 ttyd.sock。

参数里的地址支持两种写法：
  /var/apps/ttyd/target/app.sock      Unix Socket（飞牛上就用这个）
  tcp:127.0.0.1:7681                  TCP，便于在开发机上本地联调

只依赖 Python 标准库。
"""

import argparse
import os
import socket
import threading

MAX_HEAD = 64 * 1024
FORBIDDEN = (
    '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">'
    "<title>403</title></head>"
    '<body style="font-family:system-ui,sans-serif;padding:40px;color:#333">'
    "<h2>无权限访问</h2>"
    "<p>ttyd 终端仅对管理员开放，请使用管理员账号登录。</p>"
    "</body></html>"
).encode("utf-8")


def parse_endpoint(value):
    """返回 (kind, target)：kind 为 'unix' 或 'tcp'。"""
    if value.startswith("tcp:"):
        host, _, port = value[4:].rpartition(":")
        return "tcp", (host or "127.0.0.1", int(port))
    return "unix", value


def bind_endpoint(value):
    kind, target = parse_endpoint(value)
    server = socket.socket(
        socket.AF_UNIX if kind == "unix" else socket.AF_INET, socket.SOCK_STREAM
    )
    if kind == "unix":
        if os.path.exists(target):
            os.unlink(target)
        server.bind(target)
        os.chmod(target, 0o666)
    else:
        server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        server.bind(target)
    server.listen(64)
    return server


def connect_upstream(value):
    kind, target = parse_endpoint(value)
    up = socket.socket(
        socket.AF_UNIX if kind == "unix" else socket.AF_INET, socket.SOCK_STREAM
    )
    up.settimeout(10)
    up.connect(target)
    up.settimeout(None)
    return up


def recv_head(conn):
    """读到 HTTP 头结束符，返回 (头部字节, 剩余字节)。"""
    buf = b""
    while b"\r\n\r\n" not in buf:
        chunk = conn.recv(16384)
        if not chunk:
            return None, b""
        buf += chunk
        if len(buf) > MAX_HEAD:
            return None, b""
    head, _, rest = buf.partition(b"\r\n\r\n")
    return head, rest


def parse(head):
    lines = head.split(b"\r\n")
    request_line = lines[0].decode("latin-1", "replace")
    headers = {}
    for line in lines[1:]:
        if b":" not in line:
            continue
        key, _, value = line.partition(b":")
        headers[key.decode("latin-1").strip().lower()] = value.decode("latin-1").strip()
    return request_line, headers


def pipe(src, dst):
    """单向搬运，直到对端关闭。"""
    try:
        while True:
            data = src.recv(65536)
            if not data:
                break
            dst.sendall(data)
    except OSError:
        pass
    finally:
        try:
            dst.shutdown(socket.SHUT_WR)
        except OSError:
            pass


def simple_reply(conn, status, body=b""):
    head = (
        "HTTP/1.1 {status}\r\n"
        "Content-Type: text/html; charset=utf-8\r\n"
        "Content-Length: {length}\r\n"
        "Connection: close\r\n\r\n"
    ).format(status=status, length=len(body)).encode("latin-1")
    try:
        conn.sendall(head + body)
    except OSError:
        pass


def handle(conn, upstream, require_admin):
    up = None
    try:
        head, rest = recv_head(conn)
        if head is None:
            return
        _, headers = parse(head)

        if require_admin and headers.get("x-trim-isadmin", "").lower() != "true":
            simple_reply(conn, "403 Forbidden", FORBIDDEN)
            return

        up = connect_upstream(upstream)

        # 普通请求强制短连接；WebSocket 升级请求必须保留 Connection: Upgrade
        if "upgrade" not in headers.get("connection", "").lower():
            lines = head.split(b"\r\n")
            kept = [lines[0]]
            for line in lines[1:]:
                if line.split(b":")[0].strip().lower() == b"connection":
                    continue
                kept.append(line)
            kept.append(b"Connection: close")
            head = b"\r\n".join(kept)

        up.sendall(head + b"\r\n\r\n" + rest)

        pump = threading.Thread(target=pipe, args=(conn, up), daemon=True)
        pump.start()
        pipe(up, conn)
        pump.join(timeout=5)
    except OSError:
        simple_reply(conn, "502 Bad Gateway")
    finally:
        for sock in (up, conn):
            if sock is not None:
                try:
                    sock.close()
                except OSError:
                    pass


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--listen", required=True, help="网关暴露的地址：socket 路径或 tcp:host:port")
    ap.add_argument("--upstream", required=True, help="ttyd 监听的地址：socket 路径或 tcp:host:port")
    ap.add_argument("--prefix", default="/app/ttyd-fnos", help="网关前缀，仅用于日志")
    ap.add_argument("--require-admin", default="1", help="1=仅管理员，0=所有登录用户")
    args = ap.parse_args()

    require_admin = str(args.require_admin).strip() != "0"
    server = bind_endpoint(args.listen)
    print(
        "guard listening on {} -> {} (require_admin={}, prefix={})".format(
            args.listen, args.upstream, require_admin, args.prefix
        ),
        flush=True,
    )

    while True:
        try:
            conn, _ = server.accept()
        except OSError:
            continue
        threading.Thread(
            target=handle, args=(conn, args.upstream, require_admin), daemon=True
        ).start()


if __name__ == "__main__":
    main()
