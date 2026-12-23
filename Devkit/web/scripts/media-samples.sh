#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
LOOM=../..
OUT=test/media/media
mkdir -p "$OUT"
F="ffmpeg -v error -y"
$F -f lavfi -i "mandelbrot=s=800x600:start_scale=1.5" -frames:v 1 -q:v 3 "$OUT/photo.jpg"
$F -f lavfi -i "testsrc2=s=240x180:r=15:d=2" -vf "split[a][b];[a]palettegen=max_colors=64[p];[b][p]paletteuse" "$OUT/animation.gif"
$F -f lavfi -i "testsrc2=s=256x256:r=30:d=2" \
    -vf "format=rgba,geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='if(lt(hypot(X-128,Y-128),70+50*abs(sin(T*3.14159))),255,0)'" \
    -c:v libvpx-vp9 -pix_fmt yuva420p -auto-alt-ref 0 -b:v 300k "$OUT/sticker.webm"
$F -f lavfi -i "testsrc2=s=480x270:r=30:d=4" -f lavfi -i "sine=f=440:d=4" -c:v libx264 -pix_fmt yuv420p -profile:v main -bf 2 \
    -c:a aac -b:a 64k -movflags +faststart -shortest "$OUT/video.mp4"
$F -f lavfi -i "testsrc2=s=320x180:r=30:d=24" -c:v libx264 -pix_fmt yuv420p -b:v 150k -movflags +faststart "$OUT/long.mp4"
$F -f lavfi -i "aevalsrc='0.4*sin(2*PI*(300+80*sin(2*PI*3*t))*t)*(0.6+0.4*sin(2*PI*1.3*t))':s=48000:d=3" -ac 1 -c:a libopus -b:a 24k "$OUT/voice.ogg"
cp "$LOOM/Devkit/media/fixtures/plane.tgs" "$OUT/plane.tgs"
cp "$LOOM/Devkit/media/fixtures/tone.mp3" "$OUT/tone.mp3"
ls -la "$OUT"
