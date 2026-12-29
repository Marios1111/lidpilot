"""Make the 27-second stereo mix, edit list and English captions from one take.

No voice service runs here. Supply the original recording and the picture export's
events.json. The cuts are at quiet points measured on this recording only.
"""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import subprocess

import numpy as np


RATE = 48000
LENGTH = 27
SAMPLES = RATE * LENGTH
VOICE_SHA = '3166e707b32d84aad063eac47a96ad673cad0c71544e4e2c2ce648e44bf50393'

# Event, placement relative to that event, input start and input end (seconds).
# The source is neither sped up nor stretched. Leave room for the changes of view.
CUTS = [
    ('Opening on the coast', 0.435, 0, 1.93),
    ('Manual timer', 0.00, 1.93, 5.64),
    ('Agent Tasks', 0.29, 5.64, 9.41),
    ('Active local task', -0.27, 9.41, 10.98),
    ('Active local task', 1.62, 10.98, 13.24),
    ('At the hinge', 0.00, 13.24, 14.30),
    ('At the hinge', 1.80, 14.30, 16.04),
    ('The evening coast', 0.00, 16.04, 19.12),
]

# Caption offsets are relative to the cut that carries each spoken phrase.
TITLES = [
    (0, -0.075, 1.965, 'Still waiting on that last build?'),
    (1, 0.10, 2.52, 'In LidPilot, choose Keep Mac Running'),
    (1, 2.52, 3.97, 'and set a timer.'),
    (2, 0.07, 1.98, 'Or, once you’ve connected Codex,'),
    (2, 1.98, 4.11, 'switch on Agent Tasks.'),
    (3, 0.09, 1.76, 'Start a local task.'),
    (4, 0.02, 2.38, 'Look for “keeping Mac awake.”'),
    (5, 0.10, 1.46, 'Close the lid.'),
    (6, 0.03, 1.78, 'Let the build keep running.'),
    (7, 0.09, 3.28, 'Get LidPilot free at lidpilot.app.'),
]


def samples(seconds):
    return round(RATE * seconds)


def gain(db):
    return 10 ** (db / 20)


def ffmpeg(*args, data=None):
    command = ['ffmpeg', '-v', 'error', '-nostdin', '-n', '-threads', '1',
               '-filter_threads', '1', *args]
    return subprocess.run(command, input=data, stdout=subprocess.PIPE, check=True).stdout


def write_wav(path, values, filters='anull'):
    channels = 1 if values.ndim == 1 else values.shape[1]
    if len(values) != SAMPLES or not np.isfinite(values).all():
        raise ValueError('Invalid audio shape or samples')
    ffmpeg('-f', 'f32le', '-ar', str(RATE), '-ac', str(channels), '-i', 'pipe:0',
           '-af', filters, '-ar', str(RATE), '-c:a', 'pcm_s24le', path,
           data=values.astype('<f4').tobytes())


def narration(voice, events):
    if sha256(voice.read_bytes()).hexdigest() != VOICE_SHA:
        raise ValueError('The edit needs the approved 19.12-second Will take.')
    pcm = ffmpeg('-i', voice, '-vn', '-ac', '1', '-ar', str(RATE), '-f', 'f32le', 'pipe:1')
    source = np.frombuffer(pcm, dtype='<f4')
    if abs(len(source) - samples(CUTS[-1][3])) > 2:
        raise ValueError('Unexpected length of decoded take')
    output = np.zeros(SAMPLES, dtype=np.float32)
    starts = []
    end = 0
    for event, offset, first, last in CUTS:
        at = events[event] + offset
        start = samples(at)
        part = source[samples(first):samples(last)].copy()
        if start < end or start + len(part) > len(output):
            raise ValueError('Voice cuts overlap or exceed the picture')
        # Preserve the initial consonant. Every later splice is in a natural pause.
        fade = samples(.001 if first == 0 else .006)
        ramp = np.sin(np.linspace(0, np.pi / 2, fade)) ** 2
        part[:fade] *= ramp
        part[-fade:] *= ramp[::-1]
        end = start + len(part)
        output[start:end] = part
        starts.append(at)
    return output, starts


def captions(dest, starts):
    vtt = ['WEBVTT']
    transcript = ['One last build · LidPilot']
    end = 0
    for cut, first, last, words in TITLES:
        a, b = [round(1000 * (starts[cut] + t)) for t in (first, last)]
        if not end <= a < b <= LENGTH * 1000:
            raise ValueError('Captions overlap or exceed the picture')
        end = b
        begin, finish = [f'00:00:{ms / 1000:06.3f}' for ms in (a, b)]
        # Keep the words in the open sky above the panel, helper note and URL.
        position = ' line:1%' if cut else ''
        vtt.append(f'{begin} --> {finish}{position}\n{words}')
        transcript.append(f'{begin}–{finish}\n{words}')
    transcript.append('On screen\nClosed-lid use requires helper approval. The manual timer and '
                      'Agent Tasks are separate examples. Agent Tasks is experimental. Monitoring '
                      'alone does not keep the Mac awake. The example shows a local Codex task '
                      'changing from waiting to “1 task keeping Mac awake” before the lid closes.')
    for file, paragraphs in [('lidpilot-intro.vtt', vtt), ('lidpilot-intro-transcript.txt', transcript)]:
        (dest / file).write_text('\n\n'.join(paragraphs) + '\n', encoding='utf-8')


def effects(events):
    """Layer original filtered surf, mechanical closures and short resonances."""
    rng = np.random.default_rng(25122026)
    track = np.zeros((SAMPLES, 2), dtype=np.float32)
    cues = []

    def breeze(count, low, high):
        # A soft band of noise with no field recordings or loop point.
        f = np.fft.rfftfreq(count, 1 / RATE)
        band = (1 - np.exp(-(f / low) ** 2)) * np.exp(-(f / high) ** 2)
        data = np.fft.irfft(np.fft.rfft(rng.standard_normal(count)) * band, n=count)
        return data / np.std(data)

    def smooth(x):
        x = np.clip(x, 0, 1)
        return x * x * (3 - 2 * x)

    # Uneven shoreline, leaving the center open for the voice. The first wash
    # follows the push through the screen and the last draws back with the light.
    ocean = np.arange(SAMPLES) / RATE
    fade = smooth(ocean / .80) * smooth((LENGTH - ocean) / 1.65)
    swell = .58 + .17 * np.cos(ocean * 1.57 + 1.15) + .12 * np.cos(ocean * 2.45 + .22)
    for channel in (0, 1):
        wash = breeze(SAMPLES, 160, 760)
        air = breeze(SAMPLES, 900, 3620)
        drift = .49 + .29 * np.sin(.88 * ocean + .78 * channel) + .18 * np.sin(2.2 * ocean)
        track[:, channel] = fade * (gain(-46) * swell * wash + gain(-54) * drift * air)
    del ocean, fade, wash, air, drift, swell

    def place(label, event, offset, mono, peak_db, pan=0, align_peak=True):
        target = samples(events[event] + offset)
        peak = int(np.argmax(np.abs(mono)))
        start = target - peak if align_peak else target
        if start < 0 or start + len(mono) > SAMPLES:
            raise ValueError(f'Sound outside movie: {label}')
        level = gain(peak_db) / abs(mono[peak])
        field = np.sqrt([1 - pan, 1 + pan])
        track[start:start+len(mono)] += (mono * level)[:, None] * field
        cues.append(dict(sound=label, event=event, offset=offset,
                         anchor='peak' if align_peak else 'start',
                         anchorSample=target, at=target/RATE, peakDB=peak_db))

    def air_move(label, event, offset, length, low, high, db, pan):
        t = np.arange(samples(length)) / RATE / length
        # The lower band arrives just ahead of the fine trailing edge.
        shape = np.sin(np.pi * t) ** 2
        sound = shape * (breeze(len(t), low, high) * (1.3 - t)
                         + .32 * breeze(len(t), high, 3 * high) * t)
        place(label, event, offset, sound, db, pan, align_peak=False)

    def contact(label, event, offset, frequency, duration, level, pan=0, texture=.23):
        t = np.arange(samples(duration)) / RATE
        attack = 1 - np.exp(-t * 950)
        body = np.sin(2 * np.pi * frequency * (t + .002 * (1 - np.exp(-t * 155))))
        edge = np.sin(2 * np.pi * frequency * 2.43 * t + .5)
        scrape = breeze(len(t), 540, 4300)
        sound = attack * (body * np.exp(-7 * t / duration)
                          + .22 * edge * np.exp(-15 * t / duration)
                          + texture * scrape * np.exp(-t * 167))
        sound *= smooth((duration - t) / .012)
        place(label, event, offset, sound, level, pan)

    air_move('Through the bezel', 'Through the notebook', -.02, 1.30, 115, 800, -27, -.12)
    contact('Timer selection', 'Manual timer', .40, 267, .26, -24, -.05)
    air_move('Panel moving right', 'Agent Tasks', -.53, 1.08, 230, 1340, -31, .26)
    contact('Switch travel', 'Monitoring on', .07, 452, .092, -28, .36, .51)
    contact('Switch settles', 'Monitoring on', .35, 285, .145, -22, .38, .36)
    contact('Task confirmed', 'Active local task', .20, 343, .31, -23.5, -.21)
    air_move('Turn to the side', 'At the hinge', -1.03, 1.56, 95, 770, -27, .08)
    air_move('Displaced air', 'Lid meets the base', -1.82, 1.86, 83, 480, -30, -.10)
    # The gasket cushions several short, differently damped enclosure modes.
    t = np.arange(samples(.42)) / RATE
    modes = [(102, .065, .66), (176, .049, .65), (305, .032, .47),
             (509, .035, .28), (824, .019, .19), (1643, .011, .12)]
    shell = sum(weight * np.exp(-t / decay) * np.sin(2 * np.pi * freq * t)
                for freq, decay, weight in modes)
    close = shell + .48 * breeze(len(t), 280, 4500) * np.exp(-t / .011)
    close *= (1 - np.exp(-t / .00085)) * smooth((.42 - t) / .04)
    place('Gasket meets deck', 'Lid meets the base', 0, close, -17.5, .03)
    catch = breeze(len(t), 1100, 5800) * np.exp(-t / .005)
    catch *= 1 - np.exp(-t / .0003)
    place('Catch', 'Lid meets the base', .014, catch, -23.5, .18)
    air_move('Light across the seam', 'The evening coast', -.48, 1.38, 182, 1490, -31, 0)
    contact('Icon lands', 'The evening coast', .47, 181, .66, -26, -.02, .04)
    return track, cues


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--voice', type=Path, required=True)
    parser.add_argument('--events', type=Path, required=True)
    parser.add_argument('--out', type=Path, required=True, help='An unused output directory')
    args = parser.parse_args()
    times = {row['name']: row['t'] for row in json.loads(args.events.read_text(encoding='utf-8'))}
    voice, starts = narration(args.voice, times)
    args.out.mkdir(parents=True, exist_ok=False)
    captions(args.out, starts)
    sound, cues = effects(times)
    write_wav(args.out / 'Voice.wav', voice)
    write_wav(args.out / 'Coast.wav', sound)
    mix = voice[:, None] * gain(3.9) + sound
    write_wav(args.out / 'Mix.wav', mix, 'aresample=96000,alimiter=limit=0.76:attack=4:'
              'release=65:level=0:latency=1,aresample=48000')
    edit = {'rate': RATE, 'duration': LENGTH, 'sourceSHA256': VOICE_SHA, 'effects': cues,
            'voice': [{'event': cut[0], 'start': round(at, 3), 'source': list(cut[2:])}
                      for at, cut in zip(starts, CUTS)]}
    (args.out / 'edit.json').write_text(json.dumps(edit, indent=2) + '\n', encoding='utf-8')
    print(f'{len(starts)} voice cuts, {len(cues)} sound cues, {len(TITLES)} English captions')


if __name__ == '__main__':
    main()
