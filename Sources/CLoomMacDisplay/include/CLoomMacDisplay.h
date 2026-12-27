#import <QuartzCore/QuartzCore.h>
#import "LoomRustCalls.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(uint32_t, LoomMacDisplayResult) {
    LoomMacDisplayResultIdle, LoomMacDisplayResultChanged, LoomMacDisplayResultFallback
};

typedef NS_ENUM(uint32_t, LoomMacResource) {
    LoomMacResourceText = 9, LoomMacResourcePicture, LoomMacResourceMedia,
    LoomMacResourceVector, LoomMacResourceControl, LoomMacResourceShader = 29, LoomMacResourceGlass = 40
};

@interface LoomMacDisplay : NSObject
+ (void)performFrame:(void (NS_NOESCAPE ^)(void))updates;
- (instancetype)initWithRoot:(CALayer *)root NS_SWIFT_NAME(init(root:));
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, copy, nullable) uint64_t (^decodedPicture)(NSString *name);
@property (nonatomic, copy, nullable) void (^maskImage)(NSString *name, void (NS_NOESCAPE ^use)(CGImageRef image));
@property (nonatomic, copy, nullable) void (^wallpaperImage)(NSString *name, void (NS_NOESCAPE ^use)(CGImageRef image));
@property (nonatomic, copy, nullable) CALayer *_Nullable (^shaderSource)(CALayer *resource);
@property (nonatomic, readonly, nullable) NSString *fallbackReason;
@property (nonatomic) BOOL requiresResolvedPictures;
@property (nonatomic) BOOL providesSearchFields;
@property (nonatomic, copy, nullable) CALayer *_Nullable (^resourceLayer)(LoomMacResource resource, uint64_t identity, uint32_t instance, NSString *name, CGRect frame);
- (BOOL)slidePage:(uint64_t)page scroll:(uint32_t)scroll distance:(double)distance scale:(CGFloat)scale NS_SWIFT_NAME(slide(page:scroll:distance:scale:));
- (LoomMacDisplayResult)presentPage:(uint64_t)page scale:(CGFloat)scale NS_SWIFT_NAME(present(page:scale:));
@end

NS_ASSUME_NONNULL_END
