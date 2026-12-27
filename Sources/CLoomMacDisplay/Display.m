#import "CLoomMacDisplay.h"
#import "ScenePicture.h"
#import <AppKit/AppKit.h>
#import <CoreImage/CoreImage.h>

typedef struct { uint64_t id; size_t length; uint32_t state; } Answer;
typedef struct { uint32_t kind, flags; double frame[4], color[4], radii[4], args[6]; } LayerStyle;
typedef bool (*Sink)(uintptr_t,uint32_t,uint64_t,uint64_t,uint32_t,const LayerStyle *,const uint8_t *,size_t,const uint64_t *,size_t);
extern Answer loom_ca_open(void) __attribute__((weak_import));
extern uint32_t loom_ca_present(uint64_t,uint64_t,double,uintptr_t,Sink) __attribute__((weak_import));
extern bool loom_bridge_free(uint64_t) __attribute__((weak_import));

typedef struct { double scale, x, y; } Placement;
extern Placement loom_ca_path_fit(double,double,double,double,double,double) __attribute__((weak_import));

typedef struct { size_t width, height; double center[4]; uint32_t sliced; } BitmapInfo;
extern BitmapInfo loom_ca_bitmap_info(uint64_t,uint64_t,uint32_t,size_t,size_t) __attribute__((weak_import));
extern bool loom_picture_read(uint64_t,uint8_t *,size_t) __attribute__((weak_import));

static CGImageRef bgraImage(NSData *data, size_t width, size_t height) {
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate(width,height,8,32,width*4,space,kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst,provider,NULL,false,kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    return image;
}

static CALayer *imageLayer(CGImageRef image, BitmapInfo b, CGFloat assetScale) {
    CALayer *layer = CALayer.layer;
    layer.contents = (__bridge id)image;
    if (b.sliced) layer.contentsScale = assetScale;
    layer.contentsGravity = b.sliced ? kCAGravityResize : kCAGravityResizeAspect;
    layer.contentsCenter = CGRectMake(b.center[0],b.center[1],b.center[2],b.center[3]);
    return layer;
}

static CALayer *decodedLayer(uint64_t handle, uint64_t page, uint32_t element, CGFloat assetScale) {
    if (!handle || !loom_ca_bitmap_info || !loom_picture_read) return nil;
    BitmapInfo b = loom_ca_bitmap_info(handle,page,element,0,0);
    if (!b.width || !b.height || b.width > SIZE_MAX / 4 / b.height) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:b.width * b.height * 4];
    if (!loom_picture_read(handle,data.mutableBytes,data.length)) return nil;
    CGImageRef image = bgraImage(data,b.width,b.height);
    if (!image) return nil;
    CALayer *layer = imageLayer(image,b,assetScale);
    CGImageRelease(image);
    return layer;
}

static CGPathRef shape(CGRect box, const double corners[4], CGFloat inset) {
    box = CGRectInset(box, inset, inset);
    CGFloat x = CGRectGetMinX(box), y = CGRectGetMinY(box), r = CGRectGetMaxX(box), b = CGRectGetMaxY(box);
    CGMutablePathRef path = CGPathCreateMutable();
    if (CGRectIsEmpty(box)) return path;
    CGPathMoveToPoint(path, NULL, x + MAX(0,corners[0]-inset), y);
    CGPathAddArcToPoint(path,NULL,r,y,r,b,MAX(0,corners[1]-inset));
    CGPathAddArcToPoint(path,NULL,r,b,x,b,MAX(0,corners[2]-inset));
    CGPathAddArcToPoint(path,NULL,x,b,x,y,MAX(0,corners[3]-inset));
    CGPathAddArcToPoint(path,NULL,x,y,r,y,MAX(0,corners[0]-inset));
    CGPathCloseSubpath(path);
    return path;
}

static void clipSurface(CALayer *layer, CGRect bounds, const LayerStyle *s) {
    if (s->radii[0] == s->radii[1] && s->radii[0] == s->radii[2] && s->radii[0] == s->radii[3]) {
        layer.mask = nil;
        layer.cornerRadius = s->radii[0];
        layer.masksToBounds = s->radii[0] > 0;
    } else {
        CAShapeLayer *mask = CAShapeLayer.layer;
        CGPathRef path = shape(bounds,s->radii,0);
        mask.frame = bounds;
        mask.path = path;
        CGPathRelease(path);
        layer.cornerRadius = 0;
        layer.mask = mask;
    }
}

static const uint32_t shaderGroup = 41;
static const uint32_t wallpaperPattern = 42;
static NSUInteger frameDepth;
static BOOL beganFrame;

@implementation LoomMacDisplay {
    uint64_t _handle, _presentingPage;
    BOOL _enabled;
    CALayer *_root;
    NSMutableDictionary<NSNumber *,CALayer *> *_layers;
    NSMutableDictionary<NSNumber *,CALayer *> *_prepared;
    NSMutableDictionary<NSNumber *,CALayer *> *_preparedSources;
    NSMutableDictionary<NSNumber *,CALayer *> *_inputs;
    NSString *_fallbackReason;
    NSMutableSet<NSString *> *_missingPictures;
}

+ (void)performFrame:(void (NS_NOESCAPE ^)(void))updates {
    if (!NSThread.isMainThread) { updates(); return; }
    frameDepth++;
    @try { updates(); }
    @finally {
        frameDepth--;
        if (!frameDepth && beganFrame) {
            [CATransaction commit];
            beganFrame = NO;
        }
    }
}

- (instancetype)initWithRoot:(CALayer *)root {
    if ((self = [super init])) {
        NSDictionary *env = NSProcessInfo.processInfo.environment;
        _enabled = [env[@"TG_RUST_UI"] isEqual:@"1"] && [env[@"TG_ISOLATED_PROFILE"] length];
        _root = root;
        _layers = [NSMutableDictionary new];
        _prepared = [NSMutableDictionary new];
        _missingPictures = [NSMutableSet new];
    }
    return self;
}

- (void)dealloc {
    if (_handle) loom_bridge_free(_handle);
}

- (NSString *)fallbackReason { return _fallbackReason; }

static bool missingPicture(LoomMacDisplay *display, NSNumber *key, NSString *name, BOOL mask) {
    NSString *reason = [NSString stringWithFormat:@"Missing %@ %@", mask ? @"picture mask" : @"picture", name];
    if (display.requiresResolvedPictures) {
        display->_fallbackReason = reason;
        return false;
    }
    if (![display->_missingPictures containsObject:reason]) {
        [display->_missingPictures addObject:reason];
        NSLog(@"%@", reason);
    }
    display->_prepared[key] = CALayer.layer;
    return true;
}

static bool apply(uintptr_t context, uint32_t event, uint64_t identifier, uint64_t identity, uint32_t instance,
                  const LayerStyle *s, const uint8_t *bytes, size_t length, const uint64_t *children, size_t count) {
    LoomMacDisplay *display = (__bridge LoomMacDisplay *)(void *)context;
    NSNumber *key = @(identifier);
    CGRect frame = CGRectMake(s->frame[0],s->frame[1],s->frame[2],s->frame[3]);
    switch (event) {
        case 0: {
            if (s->kind == wallpaperPattern) {
                NSString *name = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
                if (name && display.wallpaperImage && loom_ca_bitmap_info) {
                    uint64_t page = display->_presentingPage;
                    uint32_t element = (uint32_t)s->args[2];
                    display.wallpaperImage(name, ^(CGImageRef image) {
                        BitmapInfo info = loom_ca_bitmap_info(0,page,element,CGImageGetWidth(image),CGImageGetHeight(image));
                        if (info.width && info.height) {
                            CALayer *tile = CALayer.layer;
                            tile.contents = (__bridge id)image;
                            display->_prepared[key] = tile;
                        }
                    });
                }
                if (display->_prepared[key]) return true;
                display->_fallbackReason = [NSString stringWithFormat:@"Missing wallpaper image for instance %u",instance];
                return false;
            }
            BOOL mask = s->kind == 18;
            if (!mask && s->kind != shaderGroup && s->kind != LoomMacResourceShader && s->kind != LoomMacResourceGlass && (s->kind < LoomMacResourceText || s->kind > LoomMacResourceControl)) return true;
            NSString *name = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
            CALayer *content = !mask && display.resourceLayer ? display.resourceLayer(s->kind == shaderGroup ? LoomMacResourceShader : s->kind,identity,instance,name,frame) : nil;
            if (!content && (mask || s->kind == LoomMacResourcePicture) && display.decodedPicture) {
                content = decodedLayer(display.decodedPicture(name),mask ? display->_presentingPage : 0,(uint32_t)s->args[0],s->args[1]);
            }
            if (!content && mask && display.maskImage && loom_ca_bitmap_info) {
                __block CALayer *prepared = nil;
                uint64_t page = display->_presentingPage;
                uint32_t element = (uint32_t)s->args[0];
                CGFloat scale = s->args[1];
                display.maskImage(name, ^(CGImageRef image) {
                    BitmapInfo b = loom_ca_bitmap_info(0,page,element,CGImageGetWidth(image),CGImageGetHeight(image));
                    if (b.width && b.height) prepared = imageLayer(image,b,scale);
                });
                content = prepared;
            }
            if (!content && mask) return missingPicture(display,key,name,YES);
            if (!content && s->kind == LoomMacResourcePicture) {
                if (length) return missingPicture(display,key,name,NO);
                content = CALayer.layer;
            }
            if (content && s->kind == shaderGroup) {
                CALayer *source = display.shaderSource ? display.shaderSource(content) : nil;
                if (!source || source == content) {
                    display->_fallbackReason = [NSString stringWithFormat:@"Missing shader input for %@",name];
                    return false;
                }
                if (!display->_preparedSources) display->_preparedSources = NSMutableDictionary.dictionary;
                display->_preparedSources[key] = source;
            }
            if (content) display->_prepared[key] = content;
            if (!content && s->kind != LoomMacResourceText) {
                display->_fallbackReason = [NSString stringWithFormat:@"Missing Mac resource %u for instance %u (%@)",s->kind,instance,name];
                return false;
            }
            return true;
        }
        case 1:
            if (!beganFrame) {
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                beganFrame = YES;
            }
            return true;
        case 3: {
            NSMutableArray *order = [NSMutableArray arrayWithCapacity:count];
            for (size_t i=0;i<count;i++) [order addObject:display->_layers[@(children[i])]];
            CALayer *parent = identifier ? display->_layers[key] : display->_root;
            if (s->kind == shaderGroup) parent = display->_inputs[key];
            if (s->kind == 19) {
                NSUInteger split = (NSUInteger)s->args[0];
                parent.sublayers = [order subarrayWithRange:NSMakeRange(0,split)];
                parent.mask.sublayers = [order subarrayWithRange:NSMakeRange(split,count-split)];
            } else {
                parent.sublayers = order;
            }
            return true;
        }
        case 4: [display->_inputs removeObjectForKey:key]; [display->_layers[key] removeFromSuperlayer]; [display->_layers removeObjectForKey:key]; return true;
        case 5: if (!frameDepth) { [CATransaction commit]; beganFrame = NO; } [display->_prepared removeAllObjects]; [display->_preparedSources removeAllObjects]; return true;
        case 6: [display->_prepared removeAllObjects]; [display->_preparedSources removeAllObjects]; return true;
        case 7:
            display->_fallbackReason = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
            return true;
    }
    CALayer *layer = display->_layers[key];
    if (!layer) {
        layer = (s->kind == 1 || s->kind == 2 || s->kind == 20) ? CAShapeLayer.layer : CALayer.layer;
        if (s->kind >= 15 && s->kind <= 17) layer = CAGradientLayer.layer;
        if (s->kind == 25) layer = CAReplicatorLayer.layer;
        layer.anchorPoint = CGPointZero;
        display->_layers[key] = layer;
    }
    BOOL group = (s->kind >= 4 && s->kind <= 8) || s->kind == 14 || s->kind == 18 || s->kind == 19 || s->kind == 21 || s->kind == 33 || (s->kind >= 25 && s->kind <= 27);
    CGRect bounds = (CGRect){group ? frame.origin : CGPointZero,frame.size};
    layer.bounds = bounds;
    layer.position = frame.origin;
    CGColorRef color = [NSColor colorWithSRGBRed:s->color[0] green:s->color[1] blue:s->color[2] alpha:s->color[3]].CGColor;
    switch (s->kind) {
        case 28: case 31:
            layer.edgeAntialiasingMask = s->flags & 2 ? 0 : kCALayerLeftEdge | kCALayerRightEdge | kCALayerBottomEdge | kCALayerTopEdge;
            if (s->kind == 31) {
                layer.borderColor = color;
                layer.borderWidth = s->args[0];
            } else {
                layer.backgroundColor = (s->flags & 4) && display.providesSearchFields ? nil : color;
            }
            layer.cornerRadius = s->radii[0];
            if (@available(macOS 10.15, *)) {
                layer.cornerCurve = s->flags & 1 ? kCACornerCurveContinuous : kCACornerCurveCircular;
            }
            break;
        case 1: case 2: {
            CAShapeLayer *ink = (CAShapeLayer *)layer;
            CGPathRef path = shape(bounds,s->radii,s->kind == 2 ? s->args[0]/2 : 0);
            ink.path = path; CGPathRelease(path);
            ink.fillColor = s->kind == 1 ? color : NULL;
            ink.strokeColor = s->kind == 2 ? color : NULL;
            ink.lineWidth = s->args[0];
            break;
        }
        case 30:
            layer.backgroundColor = color;
            layer.cornerRadius = s->radii[0];
            layer.shadowColor = NSColor.blackColor.CGColor;
            layer.shadowOffset = CGSizeMake(s->args[0],s->args[1]);
            layer.shadowRadius = s->args[2];
            layer.shadowOpacity = s->args[3];
            break;
        case 3: case 7:
            layer.shadowColor = color;
            layer.shadowOpacity = 1;
            layer.shadowOffset = CGSizeMake(s->args[0],s->args[1]);
            layer.shadowRadius = s->args[2];
            if (s->kind == 3) {
                CGPathRef path = shape(bounds,s->radii,0);
                layer.shadowPath = path; CGPathRelease(path);
            }
            break;
        case 4: {
            if (@available(macOS 10.15, *)) {
                layer.cornerCurve = s->flags & 1 ? kCACornerCurveContinuous : kCACornerCurveCircular;
            }
            layer.edgeAntialiasingMask = s->flags & 4 ? 0 : kCALayerLeftEdge | kCALayerRightEdge | kCALayerTopEdge | kCALayerBottomEdge;
            layer.backgroundColor = s->flags & 2 ? color : NULL;
            layer.borderWidth = s->args[0];
            layer.borderColor = s->args[0] > 0 ? [NSColor colorWithSRGBRed:s->args[1] green:s->args[2] blue:s->args[3] alpha:s->args[4]].CGColor : NULL;
            layer.masksToBounds = YES;
            if (s->radii[0]==s->radii[1] && s->radii[0]==s->radii[2] && s->radii[0]==s->radii[3]) {
                layer.mask = nil;
                layer.cornerRadius = s->radii[0];
            } else {
                CAShapeLayer *mask = CAShapeLayer.layer;
                mask.frame = bounds;
                CGPathRef path = shape((CGRect){CGPointZero,bounds.size},s->radii,0);
                mask.path = path; CGPathRelease(path);
                layer.cornerRadius = 0;
                layer.mask = mask;
            }
            break;
        }
        case 15: case 16: case 17: {
            CAGradientLayer *gradient = (CAGradientLayer *)layer;
            const double (*stops)[5] = (const double (*)[5])bytes;
            size_t total = length / sizeof(*stops);
            NSMutableArray *colors = [NSMutableArray arrayWithCapacity:total];
            NSMutableArray *locations = [NSMutableArray arrayWithCapacity:total];
            for (size_t i = 0; i < total; ++i) {
                const double *v = stops[i];
                [colors addObject:(__bridge id)[NSColor colorWithSRGBRed:v[1] green:v[2] blue:v[3] alpha:v[4]].CGColor];
                [locations addObject:@(v[0])];
            }
            if (s->args[4] > 1 && total == 2) {
                CGColorSpaceRef device = CGColorSpaceCreateDeviceRGB();
                CGColorRef a = CGColorCreateCopyByMatchingToColorSpace(device,kCGRenderingIntentDefault,(__bridge CGColorRef)colors[0],NULL);
                CGColorRef b = CGColorCreateCopyByMatchingToColorSpace(device,kCGRenderingIntentDefault,(__bridge CGColorRef)colors[1],NULL);
                if (a && b && CGColorGetNumberOfComponents(a) == 4 && CGColorGetNumberOfComponents(b) == 4) {
                    const CGFloat *from = CGColorGetComponents(a), *to = CGColorGetComponents(b);
                    [colors removeAllObjects];
                    [locations removeAllObjects];
                    for (NSUInteger i = 0; i < (NSUInteger)s->args[4]; ++i) {
                        CGFloat f = i / (s->args[4]-1), components[4];
                        for (NSUInteger k = 0; k < 4; ++k) components[k] = from[k] + (to[k]-from[k])*f;
                        CGColorRef sample = CGColorCreate(device,components);
                        [colors addObject:CFBridgingRelease(sample)];
                        [locations addObject:@(stops[0][0]+(stops[1][0]-stops[0][0])*f)];
                    }
                }
                if (a) CGColorRelease(a);
                if (b) CGColorRelease(b);
                CGColorSpaceRelease(device);
            }
            gradient.colors = colors;
            gradient.locations = locations;
            gradient.startPoint = CGPointMake(s->args[0],s->args[1]);
            gradient.endPoint = CGPointMake(s->args[2],s->args[3]);
            if (s->kind == 16) gradient.type = kCAGradientLayerRadial;
            if (s->kind == 17) {
                if (@available(macOS 10.14, *)) gradient.type = kCAGradientLayerConic;
            }
            clipSurface(layer,bounds,s);
            break;
        }
        case 26: {
            const double (*stages)[6] = (const double (*)[6])bytes;
            NSMutableArray *filters = [NSMutableArray array];
            CIVector *zero = [CIVector vectorWithX:0 Y:0 Z:0 W:0];
            for (size_t i = 0; i < length / sizeof(*stages); ++i) {
                const double *v = stages[i];
                CIFilter *filter;
                switch ((int)v[0]) {
                    case 1:
                        filter = [CIFilter filterWithName:v[1] < 0 ? @"CIMorphologyMinimum" : @"CIMorphologyMaximum"];
                        [filter setValue:@(fabs(v[1])) forKey:kCIInputRadiusKey];
                        break;
                    case 2:
                        filter = [CIFilter filterWithName:@"CIGaussianBlur"];
                        [filter setValue:@(v[1]) forKey:kCIInputRadiusKey];
                        break;
                    case 3:
                        filter = [CIFilter filterWithName:@"CIColorMatrix"];
                        [filter setValue:zero forKey:@"inputRVector"];
                        [filter setValue:zero forKey:@"inputGVector"];
                        [filter setValue:zero forKey:@"inputBVector"];
                        [filter setValue:[CIVector vectorWithX:0 Y:0 Z:0 W:v[1]] forKey:@"inputAVector"];
                        [filter setValue:[CIVector vectorWithX:v[3] Y:v[4] Z:v[5] W:v[2]] forKey:@"inputBiasVector"];
                        break;
                    case 4: filter = [CIFilter filterWithName:@"CIColorClamp"]; break;
                    default: return false;
                }
                if (filter) [filters addObject:filter];
            }
            layer.filters = filters;
            break;
        }
        case 27: {
            NSString *name = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
            layer.compositingFilter = s->flags ? (id)[CIFilter filterWithName:name] : name;
            break;
        }
        case 24: {
            if (length != 16 * sizeof(double)) return false;
            const double *m = (const double *)bytes;
            CGPoint pivot = CGPointMake(s->args[0],s->args[1]);
            layer.bounds = (CGRect){pivot,bounds.size};
            layer.position = pivot;
            layer.transform = (CATransform3D){
                m[0],m[1],m[2],m[3], m[4],m[5],m[6],m[7],
                m[8],m[9],m[10],m[11], m[12],m[13],m[14],m[15]
            };
            break;
        }
        case 25: {
            CAReplicatorLayer *copies = (CAReplicatorLayer *)layer;
            copies.anchorPoint = CGPointMake(0.5,0.5);
            copies.position = CGPointMake(CGRectGetMidX(frame),CGRectGetMidY(frame));
            copies.instanceCount = s->flags;
            CATransform3D transform = CATransform3DMakeTranslation(s->args[0],s->args[1],0);
            transform = CATransform3DRotate(transform,s->args[2],0,0,1);
            copies.instanceTransform = CATransform3DScale(transform,s->args[3],s->args[3],1);
            copies.instanceDelay = s->args[4];
            copies.instanceAlphaOffset = s->args[5];
            break;
        }
        case 23: {
            clipSurface(layer,bounds,s);
            layer.masksToBounds = YES;
            NSMutableArray *filters = [NSMutableArray array];
            if (s->args[0] > 0) {
                CIFilter *blur = [CIFilter filterWithName:@"CIGaussianBlur"];
                [blur setValue:@(s->args[0]) forKey:kCIInputRadiusKey];
                [filters addObject:blur];
            }
            if (s->args[1] != 1 || s->args[2] != 0) {
                CIFilter *color = [CIFilter filterWithName:@"CIColorControls"];
                [color setValue:@(s->args[1]) forKey:kCIInputSaturationKey];
                [color setValue:@(s->args[2]) forKey:kCIInputBrightnessKey];
                [filters addObject:color];
            }
            CALayer *backdrop = CALayer.layer;
            backdrop.frame = bounds;
            backdrop.backgroundFilters = filters;
            if (s->args[3] != 0 && bounds.size.height > 0) {
                CAGradientLayer *fade = CAGradientLayer.layer;
                fade.frame = bounds;
                CGFloat edge = fabs(s->args[3]) / bounds.size.height;
                fade.startPoint = CGPointMake(0.5,s->args[3] < 0 ? 1 : 0);
                fade.endPoint = CGPointMake(0.5,s->args[3] < 0 ? 1-edge : edge);
                fade.colors = @[(__bridge id)NSColor.blackColor.CGColor,(__bridge id)NSColor.clearColor.CGColor];
                backdrop.mask = fade;
            }
            NSMutableArray *surfaces = [NSMutableArray arrayWithObject:backdrop];
            const double (*overlays)[4] = (const double (*)[4])bytes;
            for (size_t i = 0; i < length / sizeof(*overlays); ++i) {
                const double *v = overlays[i];
                if (v[3] <= 0) continue;
                CALayer *surface = CALayer.layer;
                surface.frame = bounds;
                surface.backgroundColor = [NSColor colorWithSRGBRed:v[0] green:v[1] blue:v[2] alpha:v[3]].CGColor;
                if (i == 1) surface.compositingFilter = @"darkenBlendMode";
                [surfaces addObject:surface];
            }
            layer.sublayers = surfaces;
            break;
        }
        case wallpaperPattern: {
            clipSurface(layer,bounds,s);
            layer.masksToBounds = YES;
            CALayer *image = display->_prepared[key];
            NSUInteger count = length / (4 * sizeof(double));
            NSMutableArray<CALayer *> *tiles = [NSMutableArray arrayWithCapacity:count];
            for (NSUInteger i = 0; i < count; i++) {
                double rect[4];
                memcpy(rect,bytes + i * sizeof(rect),sizeof(rect));
                CALayer *tile = i == 0 ? image : CALayer.layer;
                tile.frame = CGRectMake(rect[0],rect[1],rect[2],rect[3]);
                tile.contents = image.contents;
                tile.opacity = (float)s->args[0];
                tile.compositingFilter = s->args[1] ? @"softLightBlendMode" : nil;
                [tiles addObject:tile];
            }
            layer.sublayers = tiles;
            break;
        }
        case 22: {
            if (!(s->args[0] >= 1 && s->args[0] <= UINT32_MAX && s->args[1] >= 1 && s->args[1] <= UINT32_MAX)) return false;
            size_t width = (size_t)s->args[0], height = (size_t)s->args[1];
            if (width != s->args[0] || height != s->args[1] || width > SIZE_MAX / 4 / height || length != width * height * 4) return false;
            CGImageRef image = bgraImage([NSData dataWithBytes:bytes length:length],width,height);
            if (!image) return false;
            CALayer *picture = layer.sublayers.firstObject ?: CALayer.layer;
            picture.frame = CGRectMake(s->args[2],s->args[3],s->args[4],s->args[5]);
            picture.contents = (__bridge id)image;
            CGImageRelease(image);
            if (!picture.superlayer) [layer addSublayer:picture];
            CAShapeLayer *mask = (CAShapeLayer *)layer.mask ?: CAShapeLayer.layer;
            mask.frame = bounds;
            CGPathRef path = shape(bounds,s->radii,0);
            mask.path = path;
            CGPathRelease(path);
            layer.mask = mask;
            break;
        }
        case 20: case 21: {
            const double (*rows)[7] = (const double (*)[7])bytes;
            CGMutablePathRef path = CGPathCreateMutable();
            CGMutablePathRef outline = NULL;
            NSMutableArray *dash = nil;
            for (size_t i = 0; i < length / sizeof(*rows); ++i) {
                const double *p = rows[i];
                switch ((unsigned)p[0]) {
                    case 0: CGPathMoveToPoint(path,NULL,p[1],p[2]); break;
                    case 1: CGPathAddLineToPoint(path,NULL,p[1],p[2]); break;
                    case 2: CGPathAddQuadCurveToPoint(path,NULL,p[1],p[2],p[3],p[4]); break;
                    case 3: CGPathAddCurveToPoint(path,NULL,p[1],p[2],p[3],p[4],p[5],p[6]); break;
                    case 4: CGPathCloseSubpath(path); break;
                    case 5: if (!dash) dash = [NSMutableArray new]; [dash addObject:@(p[1])]; break;
                    case 6: {
                        if (!outline) outline = CGPathCreateMutable();
                        CGPathRef edge = CGPathCreateCopyByStrokingPath(path,NULL,p[1],(CGLineCap)((s->flags >> 4) & 3),(CGLineJoin)((s->flags >> 6) & 3),10);
                        if (edge) {
                            CGPathAddPath(outline,NULL,edge);
                            CGPathRelease(edge);
                        }
                        break;
                    }
                }
            }
            if (outline) {
                CGPathRelease(path);
                path = outline;
            }
            CAShapeLayer *shape = (CAShapeLayer *)layer;
            if (s->kind == 21) {
                shape = (CAShapeLayer *)layer.mask ?: CAShapeLayer.layer;
                shape.frame = bounds;
                layer.mask = shape;
            }
            if ((s->flags & 1) && !CGPathIsEmpty(path)) {
                CGRect box = CGPathGetPathBoundingBox(path);
                Placement p = loom_ca_path_fit(box.origin.x,box.origin.y,box.size.width,box.size.height,bounds.size.width,bounds.size.height);
                CGAffineTransform fit = CGAffineTransformMake(p.scale,0,0,p.scale,p.x,p.y);
                CGPathRef fitted = CGPathCreateCopyByTransformingPath(path,&fit);
                shape.path = fitted;
                CGPathRelease(fitted);
            } else shape.path = path;
            CGPathRelease(path);
            shape.fillRule = s->flags & 2 ? kCAFillRuleEvenOdd : kCAFillRuleNonZero;
            shape.fillColor = s->flags & 4 ? color : NULL;
            shape.strokeColor = s->flags & 8 ? [NSColor colorWithSRGBRed:s->radii[0] green:s->radii[1] blue:s->radii[2] alpha:s->radii[3]].CGColor : NULL;
            shape.lineWidth = s->args[0];
            shape.strokeStart = s->args[1];
            shape.strokeEnd = s->args[2];
            shape.lineDashPhase = s->args[3];
            shape.lineDashPattern = dash;
            shape.lineCap = @[kCALineCapButt,kCALineCapRound,kCALineCapSquare][(s->flags >> 4) & 3];
            shape.lineJoin = @[kCALineJoinMiter,kCALineJoinRound,kCALineJoinBevel][(s->flags >> 6) & 3];
            break;
        }
        case 33: {
            CAGradientLayer *mask = (CAGradientLayer *)layer.mask ?: CAGradientLayer.layer;
            mask.startPoint = CGPointMake(0, 0.5);
            mask.endPoint = CGPointMake(1, 0.5);
            mask.colors = @[(__bridge id)[NSColor colorWithWhite:0 alpha:s->color[0]].CGColor,
                            (__bridge id)[NSColor colorWithWhite:0 alpha:s->color[1]].CGColor,
                            (__bridge id)[NSColor colorWithWhite:0 alpha:s->color[2]].CGColor];
            mask.locations = @[@(s->radii[0]), @(s->radii[1]), @(s->radii[2])];
            CABasicAnimation *motion;
            if (s->flags == 2) {
                mask.frame = bounds;
                motion = [CABasicAnimation animationWithKeyPath:@"locations"];
                motion.fromValue = @[@(s->args[0]), @(s->args[1]), @(s->args[2])];
                motion.toValue = @[@(s->args[3]), @(s->args[4]), @(s->args[5])];
            } else {
                mask.bounds = CGRectMake(0,0,s->args[2],s->args[3]);
                mask.position = CGPointMake(s->args[0],s->args[1]);
                motion = [CABasicAnimation animationWithKeyPath:@"position.x"];
                motion.additive = YES;
                motion.fromValue = @0;
                motion.toValue = @(s->args[4]);
            }
            motion.duration = s->radii[3];
            motion.timingFunction = [CAMediaTimingFunction functionWithName:s->flags ? kCAMediaTimingFunctionEaseInEaseOut : kCAMediaTimingFunctionEaseOut];
            motion.repeatCount = INFINITY;
            motion.removedOnCompletion = NO;
            [mask addAnimation:motion forKey:@"sweep"];
            layer.mask = mask;
            break;
        }
        case 19: {
            CALayer *mask = layer.mask ?: CALayer.layer;
            mask.anchorPoint = CGPointZero;
            mask.bounds = bounds;
            mask.position = bounds.origin;
            layer.mask = mask;
            break;
        }
        case 32: return displayScenePicture(layer,bytes,length,s->args[0],s->args[1]);
        case 18: {
            CALayer *mask = display->_prepared[key];
            mask.frame = bounds;
            layer.mask = mask;
            break;
        }
        case 14: {
            CAShapeLayer *mask = (CAShapeLayer *)layer.mask ?: CAShapeLayer.layer;
            mask.frame = bounds;
            CGPathRef path = CGPathCreateWithRoundedRect((CGRect){CGPointZero,bounds.size},s->radii[0],s->radii[0],NULL);
            mask.path = path;
            CGPathRelease(path);
            layer.mask = mask;
            break;
        }
        case 5: layer.opacity = s->args[0]; break;
        case 6: layer.affineTransform = CGAffineTransformMake(s->args[0],s->args[1],s->args[2],s->args[3],s->args[4],s->args[5]); break;
        case 8: {
            CIFilter *filter = [CIFilter filterWithName:@"CIGaussianBlur"];
            [filter setValue:@(s->args[0]) forKey:kCIInputRadiusKey];
            layer.filters = @[filter]; break;
        }
        default: {
            CALayer *content = display->_prepared[key];
            if (!content) {
                CATextLayer *text = CATextLayer.layer;
                text.contentsScale = s->args[5];
                text.allowsFontSubpixelQuantization = YES;
                text.font = (__bridge CFTypeRef)[NSFont systemFontOfSize:s->args[0] weight:s->args[1]];
                text.fontSize = s->args[0];
                text.foregroundColor = color;
                text.string = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
                text.alignmentMode = s->flags == 2 ? kCAAlignmentRight : s->flags == 1 ? kCAAlignmentCenter : kCAAlignmentLeft;
                text.wrapped = !s->args[2];
                if (s->args[2]) text.truncationMode = kCATruncationEnd;
                content = text;
            }
            if (s->kind == shaderGroup) {
                if (!display->_inputs) display->_inputs = NSMutableDictionary.dictionary;
                CALayer *input = display->_inputs[key] ?: CALayer.layer;
                input.anchorPoint = CGPointZero;
                input.bounds = frame;
                input.position = CGPointZero;
                CALayer *source = display->_preparedSources[key];
                if (input.superlayer != source) [source addSublayer:input];
                display->_inputs[key] = input;
            }
            content.frame = bounds;
            layer.sublayers = @[content];
            layer.cornerRadius = s->radii[0]; layer.masksToBounds = s->radii[0] > 0;
            break;
        }
    }
    return true;
}

- (LoomMacDisplayResult)presentPage:(uint64_t)page scale:(CGFloat)scale {
    _fallbackReason = nil;
#if DEBUG
    if (!_enabled) _fallbackReason = @"Rust UI requires an isolated Debug profile";
    else if (!NSThread.isMainThread) _fallbackReason = @"Core Animation requires the main thread";
    else if (!loom_ca_open || !loom_ca_present || !loom_bridge_free) _fallbackReason = @"Mac display bridge is unavailable";
    else {
        if (!_handle) _handle = loom_ca_open().id;
        _presentingPage = page;
        uint32_t result = loom_ca_present(_handle,page,scale,(uintptr_t)(__bridge void *)self,apply);
        if (result < 2) return result;
        if (!_fallbackReason) _fallbackReason = @"Unsupported drawing command or unavailable page handle";
    }
#else
    _fallbackReason = @"Rust UI requires a Debug build";
#endif
    return LoomMacDisplayResultFallback;
}
@end
