"""Verify live frame delivery without a later picture or EOF, using receiver CLI options."""
import argparse
import re
import subprocess
import tempfile
import threading
from pathlib import Path


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('ffmpeg')
    parser.add_argument('--receiver-source', required=True)
    args = parser.parse_args()
    source = Path(args.receiver_source).read_text(encoding='utf-8-sig')
    options = re.search(r'foreach \(string arg in new\[\] \{ (.*?) \}\)', source).group(1)
    options = re.findall(r'\$?"([^"\n]*)"', options)
    options = [value.replace('{width}', '64').replace('{height}', '64') for value in options]
    assert options[-1] == 'pipe:1' and 'low_delay' in options
    colors = [(255, 0, 0), (0, 255, 0), (0, 0, 255)]
    with tempfile.TemporaryDirectory(prefix='tds-frame-latency-') as temporary:
        fixture = Path(temporary) / 'colors.h264'
        pixels = b''.join(bytes(color) * (64 * 64) for color in colors)
        subprocess.run([args.ffmpeg, '-hide_banner', '-loglevel', 'error', '-f', 'rawvideo',
                        '-pixel_format', 'rgb24', '-video_size', '64x64', '-framerate', '1',
                        '-i', 'pipe:0', '-frames:v', '3', '-c:v', 'libx264', '-tune', 'zerolatency',
                        '-bf', '0', '-g', '30', '-x264-params', 'aud=1:repeat-headers=1',
                        '-f', 'h264', '-y', str(fixture)], input=pixels, check=True)
        encoded = fixture.read_bytes()
        starts = [match.start() for match in re.finditer(b'\x00\x00\x00\x01\x09', encoded)]
        assert len(starts) == 3
        units = [encoded[start + 6:starts[index + 1] if index + 1 < len(starts) else len(encoded)]
                 for index, start in enumerate(starts)]
        process = subprocess.Popen([args.ffmpeg, *options], stdin=subprocess.PIPE,
                                   stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, bufsize=0)
        frames = []
        changed = threading.Condition()

        def read_frames():
            while True:
                frame = bytearray()
                while len(frame) < 64 * 64 * 3:
                    part = process.stdout.read(64 * 64 * 3 - len(frame))
                    if not part:
                        return
                    frame.extend(part)
                with changed:
                    frames.append(frame)
                    changed.notify_all()

        reader = threading.Thread(target=read_frames, daemon=True)
        reader.start()
        try:
            for index, unit in enumerate(units):
                # Match EasyConnSender.annexB's trailing access-unit delimiter.
                process.stdin.write(unit + bytes.fromhex('0000000109f0'))
                process.stdin.flush()
                with changed:
                    assert changed.wait_for(lambda: len(frames) >= index + 1, timeout=3), (
                        f'Frame {index + 1} waited for another picture or EOF; received {len(frames)}')
                    pixel = frames[index][(32 * 64 + 32) * 3:(32 * 64 + 32) * 3 + 3]
                    expected_channel = [2, 1, 0][index]  # BGR output
                    assert max(range(3), key=lambda channel: pixel[channel]) == expected_channel
                    assert pixel[expected_channel] > 200
                print(f'PASS: live frame {index + 1} displayed its own color before the next frame or EOF')
        finally:
            process.kill()
            process.wait(timeout=5)
            reader.join(timeout=5)
            process.stdin.close()
            process.stdout.close()


if __name__ == '__main__':
    main()
