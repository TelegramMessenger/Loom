#import <QuartzCore/QuartzCore.h>

static bool displayScenePicture(CALayer *layer, const uint8_t *bytes, size_t length, double w, double h) {
    if (!(w >= 1 && w <= 2048 && h >= 1 && h <= 2048)) return false;
    size_t width = (size_t)w, height = (size_t)h;
    if (width != w || height != h || length != width * height * 4) return false;
    NSData *pixels = [NSData dataWithBytes:bytes length:length];
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    if (!provider) return false;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!space) { CGDataProviderRelease(provider); return false; }
    CGImageRef image = CGImageCreate(width, height, 8, 32, width * 4, space,
        kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast, provider, NULL, false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    if (!image) return false;
    layer.contents = (__bridge id)image;
    CGImageRelease(image);
    return true;
}
