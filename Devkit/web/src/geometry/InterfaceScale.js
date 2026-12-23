export function floorToScreenPixels(scaleFactor, value) {
    return Math.floor(value * scaleFactor) / scaleFactor;
}
