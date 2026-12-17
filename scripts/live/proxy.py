# Passes Jarvis's requests on to the Anthropic API unchanged and streams the answers back, for run.sh.
# Logs status, timings, model settings, usage, block kinds and the first words of the answer. Never the authorization header.
import http.client, http.server, json, ssl, sys, time
LOG = open(sys.argv[2], 'a', buffering=1)
HOP = {'host', 'connection', 'content-length', 'transfer-encoding', 'accept-encoding', 'keep-alive'}
SAID = 700

class Pass(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.0'
    def log_message(self, *a): pass

    def do_POST(self):
        t0 = time.time()
        body = self.rfile.read(int(self.headers.get('content-length', 0)))
        headers = {k: v for k, v in self.headers.items() if k.lower() not in HOP}
        headers['accept-encoding'] = 'identity'
        up = http.client.HTTPSConnection('api.anthropic.com', context=ssl.create_default_context(), timeout=120)
        up.request('POST', self.path, body=body, headers=headers)
        r = up.getresponse()
        info = {'at': round(t0, 3), 'status': r.status, 'headers_after': round(time.time() - t0, 3)}
        self.send_response(r.status)
        for k, v in r.getheaders():
            if k.lower() not in HOP: self.send_header(k, v)
        self.send_header('connection', 'close'); self.end_headers()
        usage, kinds, pending, raw = {}, [], b'', b''
        while chunk := r.read1(65536):
            self.wfile.write(chunk); self.wfile.flush()
            now = round(time.time() - t0, 3)
            raw += chunk if r.status != 200 else b''
            pending += chunk
            *lines, pending = pending.split(b'\n')
            for line in lines: self.event(line, now, info, usage, kinds)
        try: req = json.loads(body)
        except ValueError: req = {}
        info.update(total=round(time.time() - t0, 3), betas=self.headers.get('anthropic-beta'), model=req.get('model'),
                    effort=(req.get('output_config') or {}).get('effort'), speed=req.get('speed'), thinking=req.get('thinking'),
                    max_tokens=req.get('max_tokens'), messages=len(req.get('messages', [])), usage=usage, blocks=kinds)
        if r.status != 200: info['error'] = raw[:2000].decode('utf8', 'replace')
        LOG.write(json.dumps(info) + '\n')

    @staticmethod
    def event(line, now, info, usage, kinds):
        if not line.startswith(b'data: '): return
        try: e = json.loads(line[6:])
        except ValueError: return
        kind = e.get('type')
        if kind == 'message_start': usage.update({k: v for k, v in e['message'].get('usage', {}).items() if isinstance(v, int)})
        if kind == 'message_delta':
            usage.update({k: v for k, v in e.get('usage', {}).items() if isinstance(v, int)})
            info['stop'] = e.get('delta', {}).get('stop_reason')
        if kind == 'content_block_start':
            block = e['content_block']
            kinds.append(block.get('type') + (':' + block['name'] if block.get('name') else ''))
            info.setdefault('first_block', now)
            if block.get('type') == 'tool_use': info.setdefault('first_tool', now)
        if kind == 'content_block_delta':
            piece = e['delta'].get('text') or e['delta'].get('partial_json') or ''
            if piece: info['said'] = (info.get('said', '') + piece)[:SAID]

http.server.ThreadingHTTPServer(('127.0.0.1', int(sys.argv[1])), Pass).serve_forever()
