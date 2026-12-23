"""Step 1 of the Sound Guardian accuracy evaluation (see eval/README.md).

Downloads a subset of the public ESC-50 dataset (environmental sound
clips, CC BY-NC) and runs the app's YAMNet model over each clip exactly as
the app does -- 0.975 s windows every 0.5 s at 16 kHz -- saving the scores
and the 16 kHz audio for tool/evaluate_sound.dart.

    pip install ai-edge-litert numpy
    python tool/sound_eval_scores.py <work-dir>

Positives: every glass_breaking, siren and crying_baby clip (40 each).
Negatives: 8 clips of each of the other 47 categories from folds 4-5,
plus 10 clips of 16 household categories from folds 1-3.
"""
import base64
import concurrent.futures
import csv
import json
import os
import sys
import urllib.request
import wave

import numpy as np
from ai_edge_litert.interpreter import Interpreter

ESC50 = 'https://raw.githubusercontent.com/karolpiczak/ESC-50/master/'
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TARGETS = {'glass_breaking', 'siren', 'crying_baby'}
HOUSEHOLD = ['door_wood_knock', 'footsteps', 'vacuum_cleaner', 'clock_alarm', 'keyboard_typing',
             'laughing', 'dog', 'rain', 'washing_machine', 'can_opening', 'coughing', 'toilet_flush',
             'water_drops', 'car_horn', 'church_bells', 'door_wood_creaks']


def pick(meta):
    chosen, count = [], {}
    for r in meta:
        c, fold = r['category'], r['fold']
        if c in TARGETS:
            limit, key = 40, c
        elif fold in '45':
            limit, key = 8, (c, 'test')
        elif c in HOUSEHOLD:
            limit, key = 10, (c, 'tune')
        else:
            continue
        if count.get(key, 0) < limit:
            count[key] = count.get(key, 0) + 1
            chosen.append(r)
    return chosen


def load16k(path):
    with wave.open(path) as w:
        sr, ch, n = w.getframerate(), w.getnchannels(), w.getnframes()
        x = np.frombuffer(w.readframes(n), dtype=np.int16).astype(np.float32) / 32768
    if ch > 1:
        x = x.reshape(-1, ch).mean(axis=1)
    k = max(1, round(sr / 16000))
    if k > 1:  # crude anti-aliasing before downsampling
        x = np.convolve(x, np.ones(k) / k, mode='same')
    m = int(len(x) * 16000 / sr)
    return np.interp(np.arange(m) * sr / 16000, np.arange(len(x)), x).astype(np.float32)


def main(work):
    os.makedirs(os.path.join(work, 'audio'), exist_ok=True)
    meta_path = os.path.join(work, 'esc50.csv')
    if not os.path.exists(meta_path):
        urllib.request.urlretrieve(ESC50 + 'meta/esc50.csv', meta_path)
    clips = pick(list(csv.DictReader(open(meta_path))))

    def fetch(r):
        p = os.path.join(work, 'audio', r['filename'])
        if not os.path.exists(p):
            urllib.request.urlretrieve(ESC50 + 'audio/' + r['filename'], p)

    with concurrent.futures.ThreadPoolExecutor(16) as ex:
        list(ex.map(fetch, clips))

    it = Interpreter(model_path=os.path.join(ROOT, 'assets', 'sound', 'yamnet.tflite'))
    it.allocate_tensors()
    inp, out = it.get_input_details()[0]['index'], it.get_output_details()[0]['index']
    result = []
    for r in clips:
        x = load16k(os.path.join(work, 'audio', r['filename']))
        windows = []
        for start in range(0, len(x) - 15600 + 1, 8000):
            it.set_tensor(inp, x[start:start + 15600])
            it.invoke()
            windows.append([round(float(v), 4) for v in it.get_tensor(out).reshape(-1)])
        pcm = (np.clip(x, -1, 1) * 32767).astype('<i2').tobytes()
        result.append({'file': r['filename'], 'category': r['category'], 'windows': windows,
                       'pcm16k': base64.b64encode(pcm).decode()})
    out_path = os.path.join(work, 'scores.json')
    json.dump(result, open(out_path, 'w'))
    print(f'{len(result)} clips scored -> {out_path}')


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else 'sound_eval_work')
