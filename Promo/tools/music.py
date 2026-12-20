# Soft music-box arpeggio with a pad: C - Am - F - G, 80 bpm. Pure Python, mono 44.1 kHz.
import math, struct, wave, sys, array
out, dur = sys.argv[1], float(sys.argv[2])
SR = 44100; N = int(SR * dur)
buf = array.array('d', [0.0]) * N
def midi(n): return 440 * 2 ** ((n - 69) / 12)
beat = 60 / 80
chords = [[60, 64, 67, 72], [57, 60, 64, 69], [53, 57, 60, 65], [55, 59, 62, 67]]
def pluck(t0, f, amp, decay=2.2, length=2.5):
    s0 = int(t0 * SR); n = min(int(length * SR), N - s0)
    w = 2 * math.pi * f / SR
    for i in range(max(n, 0)):
        t = i / SR
        env = amp * math.exp(-decay * t) * min(1.0, t * 400)
        buf[s0 + i] += env * (math.sin(w * i) + 0.25 * math.sin(2 * w * i) + 0.08 * math.sin(3 * w * i))
def pad(t0, notes, amp, length):
    s0 = int(t0 * SR); n = min(int(length * SR), N - s0)
    ws = [2 * math.pi * midi(m - 12) / SR for m in notes[:3]]
    for i in range(max(n, 0)):
        t = i / SR
        env = amp * min(1.0, t / 0.8) * min(1.0, (length - t) / 0.8)
        buf[s0 + i] += env * sum(math.sin(w * i) for w in ws) / 3
bar = 4 * beat; t = 0.0; k = 0
pattern = [0, 1, 2, 3, 2, 1, 2, 3]
while t < dur:
    ch = chords[k % 4]
    pad(t, ch, 0.10, bar + 0.4)
    for j, p in enumerate(pattern):
        tt = t + j * beat / 2
        if tt < dur - 0.2: pluck(tt, midi(ch[p] + 12), 0.11 if j % 2 == 0 else 0.07)
    if k % 2 == 1 and t + 3 * beat < dur: pluck(t + 3 * beat, midi(ch[3] + 24), 0.05, 1.5)
    t += bar; k += 1
# simple reverb: two feedback combs
for d, g in ((int(0.113 * SR), 0.28), (int(0.167 * SR), 0.22)):
    for i in range(d, N): buf[i] += g * buf[i - d]
peak = max(abs(x) for x in buf) or 1
fi, fo = int(0.6 * SR), int(2.5 * SR)
w = wave.open(out, 'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR)
frames = array.array('h')
for i, x in enumerate(buf):
    g = min(1.0, i / fi) * min(1.0, (N - i) / fo)
    v = int(max(-1, min(1, x / peak * 0.6 * g)) * 32767)
    frames.append(v); frames.append(v)
w.writeframes(frames.tobytes()); w.close()
print("music", out)
