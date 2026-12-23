const clamp = (index, length) => (index < 0 ? 0 : index >= length ? length - 1 : index);

function blurLines(source, target, length, lines, radius, step, stride) {
    const span = radius * 2 + 1;
    for (let line = 0; line < lines; line++) {
        const start = line * stride;
        for (let channel = 0; channel < 4; channel++) {
            let sum = 0;
            for (let i = -radius; i <= radius; i++) sum += source[start + clamp(i, length) * step + channel];
            for (let i = 0; i < length; i++) {
                target[start + i * step + channel] = sum / span;
                sum += source[start + clamp(i + radius + 1, length) * step + channel] - source[start + clamp(i - radius, length) * step + channel];
            }
        }
    }
}

export default function boxBlur(context, x, y, width, height, radius, iterations) {
    if (!(width > 0 && height > 0 && radius >= 1)) return;
    const image = context.getImageData(x, y, width, height);
    const pixels = image.data;
    const buffer = new Uint8ClampedArray(pixels.length);
    for (let pass = 0; pass < iterations; pass++) {
        blurLines(pixels, buffer, width, height, radius, 4, width * 4);
        blurLines(buffer, pixels, height, width, radius, width * 4, 4);
    }
    context.putImageData(image, x, y);
}
