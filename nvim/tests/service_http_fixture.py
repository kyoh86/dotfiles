"""Local HTTP fixture: dummy credentials only; no request logging."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import time

class Handler(BaseHTTPRequestHandler):
    writes = 0
    def log_message(self, *args):
        pass
    def do_GET(self):
        if self.path == '/delay':
            time.sleep(0.3)
        status = int(self.path[1:]) if self.path[1:].isdigit() else 200
        self.send_response(status)
        if status == 302:
            self.send_header('Location', '/unexpected')
        self.end_headers()
        try:
            self.wfile.write(json.dumps({'path': self.path, 'writes': Handler.writes}).encode())
        except BrokenPipeError:
            pass
    def do_POST(self):
        Handler.writes += 1
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        assert body == {'text': 'line\n"quoted"\\end'}
        assert self.headers['Authorization'] == 'Bearer dummy'
        self.send_response(503)
        self.end_headers()

server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
print(server.server_port, flush=True)
server.serve_forever()
