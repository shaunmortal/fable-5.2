#!/usr/bin/env python3
"""Lets Jarvis talk to a model on Cerebras: takes its Claude requests, passes them on as chat completions, and streams the answer back
in Claude's form. For measuring (bench.py) and for trying the debug app: JARVIS_BASE_URL=http://127.0.0.1:PORT .../Jarvis

    python3 -I cerebras.py PORT [LOG]

The key comes from CEREBRAS_API_KEY, the project's .env file or the Keychain (service "Jarvis", account "cerebras-api-key"), in that order,
and is never printed or logged.
CEREBRAS_MODEL (inkling-2-small), CEREBRAS_EFFORT (none), CEREBRAS_POINTS (pixels, or thousandths: how the model names places in a
picture) and CEREBRAS_URL (only for a stand-in on this Mac) change the rest.

The owner allows LIMIT dollars on Cerebras in all. What was spent is kept in SPENT, and no request goes out that could pass the limit.
"""
import base64, gzip, http.client, http.server, json, os, re, ssl, subprocess, sys, threading, time
from urllib.parse import urlsplit

MODEL = os.environ.get('CEREBRAS_MODEL', 'inkling-2-small')  # qwen-3.8-27b misses what it clicks
EFFORT = os.environ.get('CEREBRAS_EFFORT', 'none')
URL = urlsplit(os.environ.get('CEREBRAS_URL', 'https://api.cerebras.ai'))
IN_THOUSANDTHS = os.environ.get('CEREBRAS_POINTS', 'pixels') == 'thousandths'
UNIT = 'thousandths of the screenshot, from 0 to 1000' if IN_THOUSANDTHS else 'screenshot pixels'
MAX_OUTPUT = int(os.environ.get('CEREBRAS_MAX', 8_000))  # reserved from the rate limit before the answer starts; a page of HTML needs about 4000
LIMIT = 4.00  # the app has the same limit and counts in the same file, see cerebrasBudget in Controller.swift
SPENT = os.path.expanduser('~/.config/jarvis/cerebras-spent')
PRICES = {'qwen-3.8-27b': (0.99, 1.49), 'inkling-2-small': (0.19, 1.50)}  # dollars per million tokens, in and out
MOST_INPUT = 131_072  # tokens the model can take in
MAX_IMAGES = 2  # the most a trial account may send in one request

POINT = {'type': 'array', 'items': {'type': 'number'}, 'minItems': 2, 'maxItems': 2, 'description': f'x, y in {UNIT}'}
BOX = {'type': 'array', 'items': {'type': 'number'}, 'minItems': 4, 'maxItems': 4, 'description': f'x1, y1, x2, y2 in {UNIT}'}
TEXT, NUMBER = {'type': 'string'}, {'type': 'number'}
HELD = {'type': 'string', 'description': 'Modifier keys to hold, such as cmd or shift'}
# Claude knows these by itself; any other model has to be told.
COMPUTER = {
    'screenshot': ('Takes a new screenshot.', {}, []),
    'zoom': ('Shows a part of the screen larger.', {'region': BOX}, ['region']),
    'left_click': ('Clicks at a place.', {'coordinate': POINT, 'text': HELD}, ['coordinate']),
    'right_click': ('Right-clicks at a place.', {'coordinate': POINT}, ['coordinate']),
    'double_click': ('Double-clicks at a place.', {'coordinate': POINT}, ['coordinate']),
    'triple_click': ('Triple-clicks at a place, which selects a paragraph.', {'coordinate': POINT}, ['coordinate']),
    'left_click_drag': ('Drags from one place to another.', {'start_coordinate': POINT, 'coordinate': POINT}, ['start_coordinate', 'coordinate']),
    'mouse_move': ('Moves the pointer.', {'coordinate': POINT}, ['coordinate']),
    'scroll': ('Scrolls.', {'coordinate': POINT, 'scroll_direction': {'type': 'string', 'enum': ['up', 'down', 'left', 'right']},
                            'scroll_amount': NUMBER}, ['scroll_direction', 'scroll_amount']),
    'type': ('Types text where the cursor is.', {'text': TEXT}, ['text']),
    'key': ('Presses a key or shortcut, such as Return or cmd+s.', {'text': TEXT, 'repeat': NUMBER}, ['text']),
    'hold_key': ('Holds a key down.', {'text': TEXT, 'duration': NUMBER}, ['text', 'duration']),
    'wait': ('Waits some seconds.', {'duration': NUMBER}, ['duration']),
}
# ponytail: the [x,y] marks inside `say` bubbles are text and stay as the model wrote them; convert them too if Jarvis moves over.
LEFT_OUT = {'task'}  # Inkling often only names the work and then waits, which costs a whole round trip
PLACES = ('coordinate', 'start_coordinate', 'region', 'frame')
ENV_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '.env')
IDLE, LOCK = [], threading.Lock()  # open connections, kept because a new one costs most of a second


def saved_in(path, name='CEREBRAS_API_KEY'):
    try: lines = open(path).read()
    except FileNotFoundError: return None
    found = re.search(rf'^[ \t]*(?:export\s+)?{name}[ \t]*=[ \t]*["\']?([^\s"\'#]+)', lines, re.M)
    return found and found[1]


def key():
    found = os.environ.get('CEREBRAS_API_KEY') or saved_in(ENV_FILE)
    if found: return found
    asked = subprocess.run(['/usr/bin/security', 'find-generic-password', '-s', 'Jarvis', '-a', 'cerebras-api-key', '-w'],
                           capture_output=True, text=True)
    return asked.stdout.strip() or sys.exit('No Cerebras key. Put it in .env after CEREBRAS_API_KEY=')


def cost(tokens_in, tokens_out):
    """At most: what the service reads from its cache may be cheaper."""
    return (tokens_in * PRICES[MODEL][0] + tokens_out * PRICES[MODEL][1]) / 1e6


class Budget:
    """Counts a request at the most it can cost before it goes out, and at what it did cost once that is known."""
    def __init__(self, path, limit): self.path, self.limit, self.lock = path, limit, threading.Lock()

    def spent(self):
        try: return float(open(self.path).read())  # a damaged file stops everything, which is the safe side
        except FileNotFoundError: return 0.0

    def add(self, dollars):
        with self.lock:
            total = self.spent() + dollars
            if dollars > 0 and total > self.limit: return False
            os.makedirs(os.path.dirname(self.path), exist_ok=True)
            with open(self.path + '.new', 'w') as file: file.write(f'{total:.6f}')
            os.replace(self.path + '.new', self.path)
            return True


def jpeg_size(data):
    """Width and height from a JPEG's frame header."""
    at = 2
    while at + 9 < len(data):
        marker, length = data[at + 1], int.from_bytes(data[at + 2:at + 4], 'big')
        if 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
            return int.from_bytes(data[at + 7:at + 9], 'big'), int.from_bytes(data[at + 5:at + 7], 'big')
        at += 2 + length
    raise ValueError('not a JPEG')


def rescaled(inputs, size, to_pixels):
    """The same tool input with its places in screenshot pixels, or in thousandths of the screenshot."""
    if not IN_THOUSANDTHS or not size or not isinstance(inputs, dict): return inputs
    def convert(values):
        return [round(v * size[i % 2] / 1000 if to_pixels else v * 1000 / size[i % 2]) for i, v in enumerate(values)]
    return {k: convert(v) if k in PLACES and isinstance(v, list) and all(isinstance(n, (int, float)) for n in v) else v
            for k, v in inputs.items()}


def function(name, description, parameters):
    return {'type': 'function', 'function': {'name': name, 'description': description, 'parameters': parameters}}


def tools(given):
    out = []
    for tool in given:
        if tool.get('name') in LEFT_OUT: continue
        if 'input_schema' in tool:
            schema = json.loads(json.dumps(tool['input_schema']).replace('screenshot pixels', UNIT))
            out.append(function(tool['name'], tool['description'], schema))
        else:
            out += [function(n, d, {'type': 'object', 'properties': p, 'required': r}) for n, (d, p, r) in COMPUTER.items()]
    return out


def messages(request):
    """The conversation as chat messages, and the size of its last screenshot."""
    out = [{'role': 'system', 'content': '\n\n'.join(b['text'] for b in request.get('system', []))}]
    size, pictures = None, []
    for message in request['messages']:
        content = message['content']
        blocks = [{'type': 'text', 'text': content}] if isinstance(content, str) else content
        if message['role'] == 'assistant':
            said = '\n\n'.join(b['text'] for b in blocks if b['type'] == 'text')
            calls = [{'id': b['id'], 'type': 'function', 'function': {'name': b['name'], 'arguments': json.dumps(rescaled(b['input'], size, False))}}
                     for b in blocks if b['type'] == 'tool_use']
            out.append({'role': 'assistant', 'content': said} | ({'tool_calls': calls} if calls else {}))
            continue
        parts = []
        for block in blocks:
            inner = [block]
            if block['type'] == 'tool_result':
                inner = block['content'] if isinstance(block['content'], list) else [{'type': 'text', 'text': block['content']}]
                words = '\n'.join(b['text'] for b in inner if b['type'] == 'text')
                out.append({'role': 'tool', 'tool_call_id': block['tool_use_id'], 'content': words or 'The new screenshot follows.'})
                inner = [b for b in inner if b['type'] == 'image']  # this model takes pictures only from the user
            for b in inner:
                if b['type'] == 'text': parts.append({'type': 'text', 'text': b['text']})
                if b['type'] == 'image':
                    size = jpeg_size(base64.b64decode(b['source']['data']))
                    picture = {'type': 'image_url', 'image_url': {'url': f"data:{b['source']['media_type']};base64,{b['source']['data']}"}}
                    parts.append(picture); pictures.append(picture)
        if parts: out.append({'role': 'user', 'content': parts})
    for old in pictures[:-MAX_IMAGES]:
        old.clear(); old.update(type='text', text='[an older screenshot]')
    return out, size


def translated(request):
    chat, size = messages(request)
    body = {'model': MODEL, 'messages': chat, 'stream': True, 'reasoning_effort': EFFORT, 'stream_options': {'include_usage': True},
            'max_completion_tokens': min(request.get('max_tokens') or 1, MAX_OUTPUT)}
    if request.get('tools'): body['tools'] = tools(request['tools'])
    return body, size


def limits(answer):
    return {k.lower(): v for k, v in answer.getheaders() if 'ratelimit' in k.lower() or k.lower() == 'retry-after'}


def connect():
    with LOCK:
        if IDLE: return IDLE.pop()
    if URL.hostname == '127.0.0.1': return http.client.HTTPConnection(URL.netloc, timeout=60)
    return http.client.HTTPSConnection(URL.netloc, context=ssl.create_default_context(), timeout=60)


def post(body):
    data = json.dumps(body).encode()
    headers = {'content-type': 'application/json', 'authorization': f'Bearer {KEY}', 'user-agent': 'python'}
    if URL.scheme == 'https': data, headers['content-encoding'] = gzip.compress(data, 1), 'gzip'  # measured: 0.55 s there and back becomes 0.39 s
    for isLast in (False, True):
        link = connect()
        try:
            link.request('POST', '/v1/chat/completions', body=data, headers=headers)
            return link, link.getresponse()
        except (http.client.HTTPException, OSError):  # a kept connection may have been closed on the other side
            link.close()
            if isLast: raise


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.0'
    def log_message(self, *a): pass

    def send(self, kind, **fields):
        self.wfile.write(f'data: {json.dumps({"type": kind} | fields)}\n\n'.encode()); self.wfile.flush()

    def fail(self, status, message, code=None):
        data = json.dumps({'type': 'error', 'error': {'type': 'invalid_request_error', 'message': message, 'details': {'error_code': code}}}).encode()
        self.send_response(status); self.send_header('content-length', str(len(data))); self.end_headers(); self.wfile.write(data)

    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers.get('content-length', 0))))
        # Claude can keep the conversation on its side. Nobody does here, so Jarvis is asked to send all of it every time.
        if 'thread' in request: return self.fail(400, 'No threads here.', 'thread_unsupported_request')
        started = time.time()
        body, size = translated(request)
        most = cost(MOST_INPUT, body['max_completion_tokens'])
        if not BUDGET.add(most): return self.fail(402, f'The ${LIMIT:.2f} allowed for Cerebras are used up.')
        try: link, answer = post(body)
        except (http.client.HTTPException, OSError) as problem:  # the most stays counted, because the request may have arrived
            LOG.write(json.dumps({'at': round(started, 3), 'status': None, 'error': repr(problem)}) + '\n')
            return self.fail(503, 'Cerebras cannot be reached.')
        if answer.status != 200:
            BUDGET.add(-most)  # refused requests cost nothing
            problem = answer.read(4000).decode('utf8', 'replace'); link.close()
            LOG.write(json.dumps({'at': round(started, 3), 'status': answer.status, 'error': problem, 'limits': limits(answer)}) + '\n')
            return self.fail(answer.status, problem)
        self.send_response(200); self.send_header('content-type', 'text/event-stream'); self.end_headers()
        info = {'at': round(started, 3), 'status': 200, 'model': MODEL, 'effort': EFFORT, 'blocks': [], 'limits': limits(answer)}
        self.relay(answer, size, info, started)
        if used := info.get('usage'): BUDGET.add(cost(used['prompt_tokens'], used['completion_tokens']) - most)
        if answer.will_close: link.close()
        else:
            with LOCK: IDLE.append(link)
        LOG.write(json.dumps(info | {'total': round(time.time() - started, 3)}) + '\n')

    def relay(self, answer, size, info, started):
        """Passes the answer on block by block. A tool call goes out whole, because its places still have to be turned into pixels."""
        calls, talking, index, reason = {}, False, 0, None
        self.send('message_start', message={'id': f'msg_{time.time_ns()}', 'role': 'assistant'})

        def finish(call):
            nonlocal index
            try: inputs = json.dumps(rescaled(json.loads(call['arguments'] or '{}'), size, True))
            except ValueError: inputs = call['arguments']  # Jarvis answers this by asking for the call again
            block = {'type': 'tool_use', 'id': call['id'], 'name': call['name'], 'input': {}}
            if call['name'] in COMPUTER: block['toolset_name'] = 'computer'
            self.send('content_block_start', index=index, content_block=block)
            self.send('content_block_delta', index=index, delta={'type': 'input_json_delta', 'partial_json': inputs})
            self.send('content_block_stop', index=index)
            info.setdefault('raw', []).append(call['arguments'][:200])
            info['blocks'].append(f"tool_use:{call['name']}"); info.setdefault('first_tool', round(time.time() - started, 3))
            index += 1

        def stop_talking():
            nonlocal index, talking
            if talking: self.send('content_block_stop', index=index); index += 1
            talking = False

        for line in answer:
            if not line.startswith(b'data: ') or line.startswith(b'data: [DONE]'): continue
            event = json.loads(line[6:])
            info |= {k: event[k] for k in ('usage', 'time_info') if event.get(k)}
            for choice in event.get('choices', []):
                delta, reason = choice.get('delta', {}), choice.get('finish_reason') or reason
                if delta.get('content'):
                    info.setdefault('first_text', round(time.time() - started, 3))
                    if not talking:
                        self.send('content_block_start', index=index, content_block={'type': 'text', 'text': ''})
                        info['blocks'].append('text'); talking = True
                    self.send('content_block_delta', index=index, delta={'type': 'text_delta', 'text': delta['content']})
                for piece in delta.get('tool_calls') or []:
                    stop_talking()
                    for earlier in [n for n in calls if n < piece['index']]: finish(calls.pop(earlier))
                    call = calls.setdefault(piece['index'], {'id': '', 'name': '', 'arguments': ''})
                    call['id'] = piece.get('id') or call['id']
                    call['name'] = piece['function'].get('name') or call['name']
                    call['arguments'] += piece['function'].get('arguments') or ''
        stop_talking()
        for n in sorted(calls): finish(calls[n])
        acted = any(b.startswith('tool_use') for b in info['blocks'])
        self.send('message_delta', delta={'stop_reason': 'tool_use' if acted else 'max_tokens' if reason == 'length' else 'end_turn'}, usage={})
        self.send('message_stop')


if __name__ == '__main__':
    if (URL.scheme, URL.hostname) != ('https', 'api.cerebras.ai') and URL.hostname != '127.0.0.1':
        sys.exit('CEREBRAS_URL may only be a stand-in on 127.0.0.1')  # the key goes nowhere else
    if MODEL not in PRICES: sys.exit(f'No price known for {MODEL}, so its cost cannot be limited')
    KEY, BUDGET = key(), Budget(SPENT if URL.scheme == 'https' else SPENT + '-stand-in', LIMIT)
    LOG = open(sys.argv[2], 'a', buffering=1) if len(sys.argv) > 2 else sys.stderr
    http.server.ThreadingHTTPServer(('127.0.0.1', int(sys.argv[1])), Handler).serve_forever()
