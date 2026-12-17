#!/usr/bin/env python3
"""A stand-in for the Claude API on this Mac, for trying the whole app without a key and without cost.

    python3 mock_claude.py script.json [port]

The script is a list of replies. Each reply is a list of content blocks: {"say": "text"} for words, or
{"tool": "open", "input": {...}} and {"computer": "left_click", "input": {...}} for actions. Warm-up requests get an empty answer.
With background helpers the script is {"main": [replies], "helper": [replies]}.
What the app sent is printed, one line per request. With MOCK_SAVE=folder, the screenshots it sent are saved there.
"""
import base64
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

FIRST_TOKEN = 0.7  # seconds, about what the real service needs
TOKEN_GAP = 0.02

script = json.load(open(sys.argv[1]))
port = int(sys.argv[2]) if len(sys.argv) > 2 else 8765
started = time.time()


def events(number, blocks):
    uses_tools = any("say" not in block for block in blocks)
    yield {"type": "message_start", "message": {"id": f"msg_{number}", "role": "assistant"}}
    for index, block in enumerate(blocks):
        if "say" in block:
            yield {"type": "content_block_start", "index": index, "content_block": {"type": "text", "text": ""}}
            text = block["say"]
            for start in range(0, len(text), 5):
                yield {"type": "content_block_delta", "index": index, "delta": {"type": "text_delta", "text": text[start:start + 5]}}
        else:
            use = {"type": "tool_use", "id": f"toolu_{number}_{index}", "name": block.get("tool") or block["computer"], "input": {}}
            if "computer" in block:
                use["toolset_name"] = "computer"
            yield {"type": "content_block_start", "index": index, "content_block": use}
            yield {"type": "content_block_delta", "index": index,
                   "delta": {"type": "input_json_delta", "partial_json": json.dumps(block.get("input", {}))}}
        yield {"type": "content_block_stop", "index": index}
    yield {"type": "message_delta", "delta": {"stop_reason": "tool_use" if uses_tools else "end_turn"}, "usage": {"output_tokens": 1}}
    yield {"type": "message_stop"}


def save(images):
    folder = os.environ.get("MOCK_SAVE")
    for image in images if folder else []:
        kind = image["source"]["media_type"].split("/")[-1]
        with open(f"{folder}/{time.time():.3f}.{kind}", "wb") as file:
            file.write(base64.b64decode(image["source"]["data"]))


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    roles = script if isinstance(script, dict) else {"main": script, "helper": []}
    replies = {role: iter(enumerate(blocks, 100 * index + 1)) for index, (role, blocks) in enumerate(roles.items())}

    def log_message(self, *_):
        pass

    def chunk(self, data):
        self.wfile.write(f"{len(data):x}\r\n".encode() + data + b"\r\n")
        self.wfile.flush()

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["content-length"])))
        if body.get("max_tokens") == 0:
            answer = b'{"content":[]}'
            self.send_response(200)
            self.send_header("content-length", str(len(answer)))
            self.end_headers()
            self.wfile.write(answer)
            print(f"{time.time():.3f} warm-up", flush=True)
            return
        content = body["messages"][-1]["content"]
        said = [block["text"].split("\n")[-1] for block in content if block["type"] == "text"]
        results = [block for block in content if block["type"] == "tool_result"]
        save([block for block in content if block["type"] == "image"])
        failed = [block["content"] for block in results if block.get("is_error")]
        # A request that continues a thread names the last reply instead of repeating the system prompt. Helper replies count from 101.
        last = body.get("thread", {}).get("previous_message_id")
        is_helper = int(last.split("_")[1]) > 100 if last else "You are a helper" in json.dumps(body["system"])
        role = "helper" if is_helper else "main"
        print(f"{time.time():.3f} {role}: said={said} results={len(results)} failed={failed}", flush=True)
        number, blocks = next(self.replies[role], (0, [{"say": "-"}]))
        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.send_header("transfer-encoding", "chunked")
        self.end_headers()
        time.sleep(FIRST_TOKEN)
        for event in events(number, blocks):
            self.chunk(f"event: {event['type']}\ndata: {json.dumps(event)}\n\n".encode())
            time.sleep(TOKEN_GAP)
        self.chunk(b"")


ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
