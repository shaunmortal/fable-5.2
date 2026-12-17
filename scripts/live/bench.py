#!/usr/bin/env python3
"""Which model gets Jarvis to the right action soonest? Sends Jarvis's own requests, about a drawn screen, to Claude and to Cerebras.

    python3 -I bench.py [--rounds N] [--only claude|cerebras] [--cases play,green]

Both are billed to the owner's accounts (a few cents each): run it only with their yes. Nothing is clicked and the real screen is not sent.
The time that counts is when the first action is complete, because that is when Jarvis carries it out.
--url http://127.0.0.1:PORT sends Claude's half to a stand-in, and CEREBRAS_URL does the same for the other half.
"""
import argparse, http.client, json, os, re, shutil, ssl, statistics, subprocess, sys, tempfile, time
BUSY, PATIENCE = 12, 8  # seconds to wait when a rate limit is reached, and how often
from urllib.parse import urlsplit

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
sys.dont_write_bytecode = True; sys.path.insert(0, HERE)
from cerebras import ENV_FILE, saved_in
PRODUCTS = f'{ROOT}/.build/out/Products/Debug'
ANT = next((p for p in ('/opt/homebrew/bin/ant', '/usr/local/bin/ant', os.path.expanduser('~/go/bin/ant')) if os.path.exists(p)), None)


def inside(act, x, y, width, height):
    at = act['input'].get('coordinate') if act['name'] == 'left_click' else None
    return isinstance(at, list) and len(at) == 2 and x <= at[0] <= x + width and y <= at[1] <= y + height

def opens(*words):
    return lambda acts, text: any(a['name'] == 'open' and all(re.search(w, a['input'].get('target', ''), re.I) for w in words) for a in acts[:1])

# name: (what the user says, is the answer right?)  The places are the ones drawn in bench.swift.
CASES = {
    'open': ('Open YouTube and search for lofi music', opens('youtube', 'lofi')),
    'hinglish': ('YouTube pe Arijit Singh ke gaane laga do', opens('youtube', 'arijit')),
    'play': ('Play button dabao', lambda a, t: bool(a) and (a[0]['name'] == 'press' and a[0]['input'].get('label') == 'Play' or inside(a[0], 370, 270, 120, 40))),
    'green': ('Click the green circle', lambda a, t: bool(a) and inside(a[0], 870, 430, 36, 36)),
    'red': ('Laal wale square pe click karo', lambda a, t: bool(a) and inside(a[0], 300, 520, 36, 36)),
    'answer': ('What is the capital of France?', lambda a, t: 'paris' in (t + json.dumps(a)).lower()),
    'not for it': ('Haan mummy, main abhi khana kha ke aata hoon', lambda a, t: not a and t.strip() == '-'),
    'game': ('Make me a stone paper scissors game', lambda a, t: any(x['name'] == 'page' and '<script' in x['input'].get('html', '') for x in a)),
}


def requests():
    """Jarvis's request for every case, from its own code."""
    subprocess.run(['swift', 'build', '--package-path', ROOT, '--target', 'JarvisCore'], check=True, stdout=subprocess.DEVNULL)
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(['swiftc', '-I', PRODUCTS, f'{HERE}/bench.swift', f'{PRODUCTS}/JarvisCore.o', '-o', f'{tmp}/bench'], check=True)
        lines = subprocess.run([f'{tmp}/bench', f'{tmp}/screen.jpg'], input=''.join(f'{n}\t{w}\n' for n, (w, _) in CASES.items()),
                               capture_output=True, text=True, check=True).stdout.splitlines()
        if os.environ.get('BENCH_PICTURE'): shutil.copy(f'{tmp}/screen.jpg', os.environ['BENCH_PICTURE'])
    return {r['name']: {k: v for k, v in r['body'].items() if k != 'thread'} for r in map(json.loads, lines)}


class Service:
    def __init__(self, name, url, headers):
        self.name, self.url, self.headers, self.link = name, urlsplit(url), headers, None

    def connect(self):
        if self.url.scheme == 'https': return http.client.HTTPSConnection(self.url.netloc, context=ssl.create_default_context(), timeout=90)
        return http.client.HTTPConnection(self.url.netloc, timeout=90)

    def send(self, body):
        for isLast in (False, True):
            self.link = self.link or self.connect()
            start = time.perf_counter()
            try:
                self.link.request('POST', '/v1/messages', body=json.dumps(body).encode(), headers={'content-type': 'application/json'} | self.headers)
                return start, self.link.getresponse()
            except (http.client.HTTPException, OSError):  # a kept connection may have been closed on the other side
                self.link.close(); self.link = None
                if isLast: raise

    def ask(self, body):
        """Seconds to the first words, to the first complete action and to the end, with what was said and done."""
        for _ in range(PATIENCE):
            start, answer = self.send(body)
            if answer.status not in (429, 503): break
            answer.read(); time.sleep(BUSY)
        if answer.status != 200: raise SystemExit(f'{self.name}: HTTP {answer.status} {answer.read(600).decode("utf8", "replace")}')
        took, text, acts, block, raw = {}, '', [], None, ''
        now = lambda: time.perf_counter() - start
        for line in answer:
            if not line.startswith(b'data:'): continue
            event = json.loads(line[5:]); kind = event['type']
            if kind == 'error': raise SystemExit(f'{self.name}: {event}')
            if kind == 'content_block_start': block, raw = event['content_block'], ''
            elif kind == 'content_block_delta':
                raw += event['delta'].get('partial_json') or ''
                if event['delta'].get('text'): text += event['delta']['text']; took.setdefault('words', now())
            elif kind == 'content_block_stop' and block and block['type'] == 'tool_use':
                try: inputs = json.loads(raw or '{}')
                except ValueError: inputs = {}
                if block['name'] != 'task':  # only names the work in the pill
                    acts.append({'name': block['name'], 'input': inputs}); took.setdefault('action', now())
        took['end'] = now()
        if answer.will_close: self.link.close(); self.link = None
        return took, text, acts


def shown(text, acts):
    return ('; '.join(f"{a['name']} {json.dumps(a['input'], ensure_ascii=False)[:90]}" for a in acts) or text.replace('\n', ' '))[:130]


def report(results):
    print(f"{'case':<11}{'service':<10}{'right':<7}{'ready':>7}{'slowest':>9}{'end':>7}   last answer")
    for (name, service), runs in results.items():
        ready = [t.get('action', t.get('words', t['end'])) for t, _, _ in runs]
        print(f"{name:<11}{service:<10}{sum(ok for _, ok, _ in runs)}/{len(runs):<5}{statistics.median(ready):>6.2f}s{max(ready):>8.2f}s"
              f"{statistics.median(t['end'] for t, _, _ in runs):>6.2f}s   {runs[-1][2]}")
        for _, ok, last in runs[:-1]:
            if not ok: print(f"{'':<52}wrong: {last}")


def main():
    given = argparse.ArgumentParser()
    given.add_argument('--rounds', type=int, default=3); given.add_argument('--only', choices=['claude', 'cerebras'])
    given.add_argument('--url', default='https://api.anthropic.com'); given.add_argument('--port', type=int, default=8797)
    given.add_argument('--cases', default=','.join(CASES), help='names, separated by commas')
    args = given.parse_args(); chosen = {n: CASES[n] for n in args.cases.split(',')}
    if args.url != 'https://api.anthropic.com' and urlsplit(args.url).hostname != '127.0.0.1': sys.exit('--url may only be a stand-in on 127.0.0.1')
    bodies, services, translator, results = requests(), [], None, {}
    try:
        if args.only != 'cerebras':
            headers = {'anthropic-version': '2026-10-21'}
            own = saved_in(ENV_FILE, 'ANTHROPIC_API_KEY')  # billed to the same account as Jarvis
            if args.url.startswith('https') and own: headers['x-api-key'] = own
            elif args.url.startswith('https'):
                token = subprocess.run([ANT, 'auth', 'print-credentials', '--access-token'], capture_output=True, text=True, check=True).stdout.strip()
                headers['authorization'] = f'Bearer {token}'
            services.append(Service('claude', args.url, headers))
        if args.only != 'claude':
            translator = subprocess.Popen([sys.executable, '-I', f'{HERE}/cerebras.py', str(args.port), f'{ROOT}/.build/cerebras.log'])
            time.sleep(1)
            if translator.poll() is not None: sys.exit(1)
            services.append(Service('cerebras', f'http://127.0.0.1:{args.port}', {}))
        for service in services: service.ask(bodies['answer'])  # opens the connection and fills the prompt cache, as Jarvis does when it starts
        for _ in range(args.rounds):
            for name, (_, is_right) in chosen.items():
                for service in services:
                    took, text, acts = service.ask(bodies[name])
                    results.setdefault((name, service.name), []).append((took, bool(is_right(acts, text)), shown(text, acts)))
    finally:
        if translator: translator.terminate()
        report(results)


if __name__ == '__main__': main()
