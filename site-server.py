# -*- coding: utf-8 -*-
"""favorites 本地预览服务器

在 Python 标准库 http.server 基础上做了四件事：
1. 强制 no-store 响应头 —— 浏览器不再缓存 CSS / chunk / JSON，
   改完代码直接刷新就能看到效果，不用再按 Ctrl+F5 强刷，也不用换端口绕缓存；
2. 换成多线程服务器 —— 站点现在一次会并发请求 20 多个 JSON 文件，
   原来单线程的 TCPServer 会把它们排队，偶发出现「Failed to fetch」；
3. 加 --open 参数：端口真正就绪之后再打开浏览器，
   避免浏览器比服务器先跑、抢不到连接；
4. 端口被占用时先判断占用者是不是本站，是就直接开浏览器；
5. 端口独占（Windows 用 SO_EXCLUSIVEADDRUSE）—— 防止出现两个服务抢同一个端口。

用法：
    python site-server.py [端口] [--open]   默认 8000
    双击 启动站点.bat 即可（会自动调起本脚本并打开浏览器）
"""
import http.server
import os
import socket
import socketserver
import sys
import threading
import time
import urllib.request
import webbrowser

ROOT = os.path.dirname(os.path.abspath(__file__))


class NoCacheHandler(http.server.SimpleHTTPRequestHandler):
    """只比标准库多两件事：强制 no-store、静默访问日志。"""

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=ROOT, **kwargs)

    def end_headers(self):
        self.send_header("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0")
        self.send_header("Pragma", "no-cache")
        self.send_header("Expires", "0")
        super().end_headers()

    def log_message(self, fmt, *args):
        pass


class ThreadedServer(socketserver.ThreadingTCPServer):
    """每个请求一个线程：站点一次会并发拉 20 多个 JSON。

    request_queue_size 调大到 128：默认的 5 太小，连接一多内核会直接丢 SYN，
    客户端要等 500ms 才重传（实测并发 22 个请求，最慢的那个正好 517ms）。
    """

    daemon_threads = True
    allow_reuse_address = False
    request_queue_size = 128

    def server_bind(self):
        """绑定端口时保证「独占」，避免 Windows 上出现两个服务抢同一端口。

        ★ Windows 的 SO_REUSEADDR 语义和 Unix 不一样：它允许第二个进程直接
          抢绑一个正在使用的端口（实测 bind 照样成功），两个服务于是互相抢连接，
          表现为时好时坏的「Failed to fetch」，而且「端口已被占用」那段提示
          永远不会打印出来。所以 Windows 上改用 SO_EXCLUSIVEADDRUSE：
          端口被别人占着就 bind 失败（WinError 10048），
          端口释放后可以立刻重开（实测无延迟）。
          Unix 上继续用 SO_REUSEADDR，保证 TIME_WAIT 之后能快速重绑。
        """
        if os.name == "nt" and hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
            self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
        else:
            self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        socketserver.ThreadingTCPServer.server_bind(self)


def port_ready(port, timeout=10.0):
    """轮询端口，直到真的能连上（比固定 sleep 可靠）。"""
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.5):
                return True
        except OSError:
            time.sleep(0.05)
    return False


def open_when_ready(url, port, timeout=10.0):
    """等端口真正能连上了再开浏览器。"""
    if not port_ready(port, timeout):
        print("等待端口 %d 超时，仍然尝试打开浏览器。" % port)
    try:
        webbrowser.open(url)
    except Exception:
        pass


def already_ours(port):
    """端口占用者是不是本站（是的话直接开浏览器就行）。"""
    try:
        with urllib.request.urlopen(
            "http://127.0.0.1:%d/data/nav.json" % port, timeout=2
        ) as r:
            body = r.read()
        return b"categories" in body
    except Exception:
        return False


def main():
    args = [a for a in sys.argv[1:] if a != "--open"]
    open_browser = "--open" in sys.argv[1:]
    port = int(args[0]) if args else 8000
    url = "http://127.0.0.1:%d/" % port

    try:
        httpd = ThreadedServer(("127.0.0.1", port), NoCacheHandler)
    except OSError as exc:
        print("端口 %d 已被占用（%s）。" % (port, exc))
        if already_ours(port):
            print("占用者就是本站的服务，直接打开浏览器。")
            if open_browser:
                open_when_ready(url, port, timeout=2)
            # 退出码 2 = 「本站已经在跑，服务没停」—— 启动脚本据此给出准确提示
            sys.exit(2)
        print("请先关掉占用该端口的程序，或换一个端口启动。")
        # 退出码 3 = 端口被别的程序占着
        sys.exit(3)

    print("favorites 已启动: %s" % url)
    print("关闭本窗口即停止服务。")
    if open_browser:
        threading.Thread(target=open_when_ready, args=(url, port), daemon=True).start()
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        httpd.server_close()
    # 退出码 0 = 本次启动的服务已正常停止
    sys.exit(0)


if __name__ == "__main__":
    main()
