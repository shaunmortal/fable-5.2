# Reads what run.sh recorded: when the voice stopped, when the test window saw the text and the Play press, and every request.
import datetime, json, re, sys
out, brains = sys.argv[1], sys.argv[2:]
speech_end = float(open(f'{out}/voice.end').read())
# Input and output dollars per million tokens, and what a cache read costs as a share of input.
PRICE = {('claude-opus-5-5', None): (4, 20, 0.05), ('claude-opus-5-5', 'fast'): (8, 40, 0.05), ('claude-sonnet-5-5', None): (2, 10, 0.05),
         ('claude-haiku-5-5', None): (0.1, 0.5, 0.1)}
for brain in brains:
    log = f'{out}/{brain}'
    try: started = re.search(r'(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+) .*The recording starts', open(f'{log}/jarvis.log').read())
    except OSError: started = None
    if not started: print(f'== {brain}: no run found'); continue
    end = datetime.datetime.strptime(started.group(1), '%Y-%m-%d %H:%M:%S.%f').timestamp() + speech_end
    events = [(float(t) - end, e) for t, e in re.findall(r'^(\d{10}\.\d+) (.*)$', open(f'{log}/events.log').read(), re.M)]
    typed = next((round(t, 2) for t, e in events if e.startswith('text')), None)
    play = next((round(t, 2) for t, e in events if e == 'pressed Play'), None)
    texts = [e for t, e in events if e.startswith('text')]
    print(f'== {brain}: first letter typed {typed} s, Play pressed {play} s after the voice stopped; text box: {texts[-1:]}')
    cost = 0
    for line in open(f'{log}/proxy.log'):
        r = json.loads(line); u = r.get('usage', {})
        inp, outp, read = PRICE.get((r.get('model'), r.get('speed')), (8, 40, 0.1))
        cost += (u.get('input_tokens', 0) * inp + u.get('cache_creation_input_tokens', 0) * inp * 1.25
                 + u.get('cache_read_input_tokens', 0) * inp * read + u.get('output_tokens', 0) * outp) / 1e6
        print(f"  {r['at'] - end:+6.2f} s {r['status']} {r.get('model')} speed={r.get('speed')} max={r.get('max_tokens')}  answer starts "
              f"{r.get('headers_after')} s, first block {r.get('first_block')} s, first tool {r.get('first_tool')} s, done {r.get('total')} s  "
              f"{r.get('stop')} {r.get('blocks')} out={u.get('output_tokens')}" + (f"\n      said: {r['said'][:300]!r}" if r.get('said') else '')
              + (f"  ERROR {r['error'][:300]}" if r['status'] != 200 else ''))
    print(f'  cost about ${cost:.4f}')
