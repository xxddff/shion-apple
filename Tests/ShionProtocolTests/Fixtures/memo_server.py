"""Loopback-only TUS and download fixture for UploadStorageTests."""
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from base64 import b64decode
import sys
import uuid


class Memo(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, status, headers=None, body=b""):
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Tus-Resumable", "1.0.0")
        for key, value in (headers or {}).items():
            self.send_header(key, str(value))
        self.end_headers()
        if body:
            self.wfile.write(body)

    def do_POST(self):
        if self.path.rstrip("/") != "/api/v1/uploads":
            return self.reply(404)
        metadata = {}
        for pair in self.headers["Upload-Metadata"].split(","):
            key, value = pair.strip().split(" ", 1)
            metadata[key] = b64decode(value).decode()
        if metadata.get("sourceHint") != "voice_memo" or metadata.get("mimeType") != "audio/mp4":
            return self.reply(400)
        self.server.length = int(self.headers["Upload-Length"])
        self.server.data = bytearray()
        self.server.chunks = 0
        self.reply(201, {"Location": location})

    def do_HEAD(self):
        if self.path != location:
            return self.reply(404)
        self.reply(200, {"Upload-Length": self.server.length, "Upload-Offset": len(self.server.data)})

    def do_PATCH(self):
        if self.path != location or int(self.headers["Upload-Offset"]) != len(self.server.data):
            return self.reply(409)
        self.server.data.extend(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.chunks += 1
        headers = {"Upload-Offset": len(self.server.data)}
        if len(self.server.data) == self.server.length:
            headers["X-Shion-File-Id"] = file_id
        self.reply(204, headers)

    def do_GET(self):
        if self.path != "/api/v1/library/files/" + file_id + "/content":
            return self.reply(404)
        if len(self.server.data) != self.server.length or self.server.chunks < 2:
            return self.reply(409)
        self.reply(200, {"Content-Type": "audio/mp4"}, self.server.data)


file_id = "lib_" + uuid.uuid4().hex
location = "/api/v1/uploads/" + file_id
with HTTPServer(("127.0.0.1", 0), Memo) as server:
    Path(sys.argv[1]).write_text(f"http://127.0.0.1:{server.server_port}")
    server.serve_forever()
