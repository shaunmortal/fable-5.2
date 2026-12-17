# Makes the spoken request for run.sh: `say -o` writes a file and plays nothing. Prints when the speech ends, in seconds.
import subprocess, sys, tempfile, wave, os
text, out = sys.argv[1], sys.argv[2]
RATE, LOUD, LEAD, TAIL = 16000, 250, 1.0, 40.0
with tempfile.TemporaryDirectory() as tmp:
    aiff, part = os.path.join(tmp, 'v.aiff'), os.path.join(tmp, 'v.wav')
    subprocess.run(['say', '-v', 'Samantha', '-o', aiff, text], check=True)
    subprocess.run(['afconvert', '-f', 'WAVE', '-d', f'LEI16@{RATE}', '-c', '1', aiff, part], check=True)
    with wave.open(part) as w: data, params = w.readframes(w.getnframes()), w.getparams()
loud = [i for i in range(0, len(data) - 1, 2) if abs(int.from_bytes(data[i:i + 2], 'little', signed=True)) > LOUD]
speech = data[loud[0]:loud[-1] + 2]
quiet = lambda seconds: b'\0' * (int(seconds * RATE) * 2)
with wave.open(out, 'wb') as w:
    w.setparams(params); w.writeframes(quiet(LEAD) + speech + quiet(TAIL))
print(f'{LEAD + len(speech) / (RATE * 2):.2f}')
