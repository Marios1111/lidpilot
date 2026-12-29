"""Package the verified silent exports and finished mix. Requires FFmpeg and ffprobe."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess


def streams(path):
    result = subprocess.check_output([
        'ffprobe', '-v', 'error', '-of', 'json', '-show_streams', path.resolve(strict=True)
    ])
    return json.loads(result)['streams']


def check_picture(stream, width):
    if (stream['codec_name'] != 'h264' or stream['width'] != width
            or stream['height'] != width * 9 // 16 or stream['pix_fmt'] != 'yuv420p'
            or stream['r_frame_rate'] != '25/1' or stream['nb_frames'] != '675'
            or float(stream['start_time']) != 0 or float(stream['duration']) != 27):
        raise ValueError(f'Expected the 27-second, {width}-pixel wide master at 25 fps')


def check_sound(stream, codec):
    if (stream['codec_name'] != codec or stream['sample_rate'] != '48000'
            or stream['channels'] != 2 or float(stream['duration']) != 27):
        raise ValueError(f'Expected 27 seconds of stereo {codec} at 48 kHz')


def ffmpeg(*args):
    subprocess.run(['ffmpeg', '-v', 'error', '-xerror', '-nostdin', '-n',
                    '-filter_threads', '1', *args], check=True)


def movie(silent, mix, output, width):
    # Reuse the master video packets for both large copies. Only the web film
    # needs new video compression. Keep stream selection explicit for all three.
    web = width == 1280
    video = [
        '-vf', 'scale=1280:-2:in_color_matrix=bt709:out_color_matrix=bt709:'
               'flags=lanczos+accurate_rnd,setsar=1,format=yuv420p',
        '-c:v', 'libx264', '-preset', 'veryslow', '-tune', 'animation', '-threads:v', '2',
        '-crf', '26', '-level:v', '3.1', '-refs', '4', '-bf', '4', '-g', '75',
        '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709',
        '-color_range', 'tv',
    ] if web else ['-c:v', 'copy']
    ffmpeg('-threads', '2', '-i', silent, '-i', mix, '-map', '0:v:0', '-map', '1:a:0',
           '-map_metadata', '-1', '-map_chapters', '-1', *video, '-c:a', 'aac',
           '-b:a', '96k' if web else '256k', '-ar', '48000', '-ac', '2',
           '-metadata', 'title=LidPilot · One last build', '-movflags', '+faststart', output)
    picture, audio = streams(output)
    check_picture(picture, width)
    check_sound(audio, 'aac')
    print(f'{output.name} · {output.stat().st_size:,} bytes', flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--picture', required=True, type=Path, help='Directory with both silent exports')
    parser.add_argument('--mix', required=True, type=Path, help='Output directory from sound.py')
    parser.add_argument('--out', required=True, type=Path, help='Unused delivery directory')
    args = parser.parse_args()
    mix = args.mix.resolve(strict=True)
    wav = mix / 'Mix.wav'
    audio, = streams(wav)
    check_sound(audio, 'pcm_s24le')
    captions = mix / 'lidpilot-intro.vtt'
    transcript = mix / 'lidpilot-intro-transcript.txt'
    for text in captions, transcript:
        if not text.read_text(encoding='utf-8').strip():
            raise ValueError(f'Empty text asset: {text}')
    masters = {'4K': 3840, '1080p': 1920}
    pictures = {}
    for name, width in masters.items():
        pictures[name] = (args.picture / f'LidPilot-{name}-silent.mp4').resolve(strict=True)
        video, = streams(pictures[name])
        check_picture(video, width)

    args.out.mkdir(parents=True, exist_ok=False)
    dest = args.out.resolve(strict=True)
    web = dest / 'website'
    web.mkdir()
    for name, width in masters.items():
        path = dest / f'LidPilot-One-Last-Build-{name}.mp4'
        movie(pictures[name], wav, path, width)
        ffmpeg('-i', captions, '-c:s', 'srt', path.with_suffix('.srt'))
    movie(pictures['4K'], wav, web / 'lidpilot-intro-web.mp4', 1280)
    ffmpeg('-ss', '20.04', '-threads', '1', '-i', pictures['4K'],
           '-vf', 'scale=1280:720:in_color_matrix=bt709:out_color_matrix=bt601:'
                  'out_range=full:flags=lanczos',
           '-frames:v', '1', '-threads:v', '1', '-huffman', 'optimal',
           '-q:v', '4', '-pix_fmt', 'yuvj420p', web / 'film-poster.jpg')
    for text in captions, transcript:
        with (web / text.name).open('xb') as handle, text.open('rb') as source:
            shutil.copyfileobj(source, handle)


if __name__ == '__main__':
    main()
