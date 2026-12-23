# Evaluating the AI Safety Inspector

Measures how accurately the AI Safety Inspector finds and locates hazards,
by comparing its findings with hazards you labelled by hand, and compares
the AI models (Gemini 3.8 Flash, 3.6 Flash, 3.5 Flash-Lite, and Claude if
you have a key).

## 1. Collect photos

Put 20–30 room photos in `eval/images/` (JPEG or PNG). Use a mix of rooms
(kitchen, bedroom, living room, bathroom) and of tidy and cluttered
scenes. Use photos the app has not been tuned on, and keep them out of
any demo you show, so the results are honest.

## 2. Label them

Open `eval/annotate.html` in Chrome (double-click the file).

1. **Add photos…** and pick the photos from `eval/images/`.
2. For each photo, set the **room type**.
3. **Drag** on the photo to draw a box around each hazard, then choose its
   **category** and **severity**. Click a box to select it.
4. Use **+ Missing equipment** for things that should be in the room but
   aren't visible (no smoke alarm / no fire extinguisher); these have no box.
5. **Export labels.json** and save it as `eval/labels.json`.

Your labels stay in the browser between sessions; **Open labels.json…**
loads an exported file to continue.

### Labelling rules (keep them consistent)

- Label every hazard a careful home-safety inspector would report from
  this photo, including minor ones (severity `low`). Don't label things
  you can't see.
- One label per distinct hazard. Two knives on one rack = one
  `sharp_objects` label; a fridge beside the oven *and* a socket next to the
  sink = two labels.
- Box the object that causes the risk, tightly (e.g. for "blinds near the
  hob" box the blinds and the hob together).
- Severity: `low` = minor risk / good practice; `moderate` = could
  plausibly injure or start a small fire; `high` = likely injury, fire or
  shock; `critical` = immediate danger.
- Label without running the app on the photo first, so its answers don't
  influence yours. Ideally, have a second person check the labels.

Category ids and their meaning are listed in the tool (hover a category)
and in `lib/services/hazard_categories.dart`.

## 3. Run the evaluation

From the `homeguard_ai` folder:

```
dart run tool/evaluate_hazards.dart
```

Options:

| Option | Meaning |
|---|---|
| `--models gemini-3.8-flash,gemini-3.6-flash` | models to compare (default: all three Gemini models, plus `claude-opus-5-5` when `CLAUDE_API_KEY` is set) |
| `--runs 3` | analyse each photo 3 times — AI answers vary, so averages are steadier |
| `--delay 5` | seconds between API calls (raise it if you hit free-tier rate limits) |
| `--fresh` | ignore cached answers and ask the AI again |

Answers are cached in `eval/results/cache/`, so if the run stops (rate
limit, closed terminal) just run the same command again; it continues
where it left off. Failed photos (e.g. "model busy") are retried on the
next run.

## 4. Read the results

- `eval/results/report.md` — summary table, recall per hazard category,
  and the method description, ready to paste into the report.
- `eval/results/summary.csv` — the same numbers for a spreadsheet/chart.
- `eval/results/report.html` — every photo with your boxes (green dashed)
  next to each model's boxes (blue = correct, red = false positive) and
  the hazards it missed — useful for figures and the discussion section.

| Metric | Meaning |
|---|---|
| Precision | of the hazards the AI reported, the share that are real (same category as a label) |
| Recall | of the labelled hazards, the share the AI found |
| F1 | balance of precision and recall |
| Box accuracy | matched hazards whose box overlaps yours (IoU ≥ 0.3, or its centre inside your box) |
| Mean IoU | average overlap of matched boxes (1 = identical) |
| Severity exact / ±1 | matched hazards with the same severity / at most one level apart |
| Score MAE | average difference between the Safety Score from your labels and from the AI |

---

# Evaluating Sound Guardian

Sound Guardian recognises danger sounds from the microphone: glass
breaking, sirens, screaming and baby crying. YAMNet scores 0.975 s audio
windows every 0.5 s. It runs on TensorFlow Lite on phones and on
MediaPipe WebAssembly in the browser. This measures it on real
recordings from the public
[ESC-50](https://github.com/karolpiczak/ESC-50) dataset.

```
pip install ai-edge-litert numpy
python tool/sound_eval_scores.py sound_eval_work          # downloads ~280 MB, scores clips
dart run tool/evaluate_sound.dart sound_eval_work/scores.json 1.0 45
```

The thresholds in `lib/services/sound/sound_event_detector.dart` were tuned
on folds 1–3 only, so report the **held-out folds 4–5** (`45`). Those are
48 positive clips (16 each of glass breaking, siren and crying baby) and
376 negative clips (8 from each of the other 47 ESC-50 categories).

Results (YAMNet `lite-model_yamnet_classification_tflite_1`, Nov 2026):

| Sensitivity | Recall (held-out) | False-alarm rate (held-out) |
|---|---|---|
| Low (0.75)    | 72.9 % (35/48) | 0.8 % (3/376) |
| Normal (1.0)  | 79.2 % (38/48) | 1.1 % (4/376) |
| High (1.4)    | 83.3 % (40/48) | 2.9 % (11/376) |

Caveat: one setting was changed after looking at held-out results. The
"Glass" class threshold was raised from 0.5 to 0.7 because two held-out
clips of water poured into a glass raised "Glass breaking". Before that
change, held-out results at Normal were 79.2 % recall with 1.6 % false
alarms (6/376). The false-alarm figures above are therefore slightly
optimistic. A fresh set of recordings would give an unbiased number.

Per event at Normal: siren 15/16, baby crying 12/16, glass breaking 11/16.
Remaining false alarms: a cat meow and a creaking door → "Baby crying"; laughter →
"Screaming"; an alarm-clock bell → "Glass breaking".

ESC-50 clips are only 5 s long. Sirens and crying need the sound in 2 of 3
consecutive windows, so the short clips understate how well a real,
continuing siren or cry is caught.

Live check in the browser: headless Chrome was given a fake microphone
playing ESC-50 recordings, and the real Sound Guardian service ran in it.
Breaking glass was detected in the first analysed window. The siren was
detected 4.6 s after it started and the crying baby 1 s after.
