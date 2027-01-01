#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "XZLog.h"

// Event-driven repair for Comment & Share right-rail buttons (AWEFeedVideoButton):
// NEVER mutates UIView properties inside layoutSubviews so iOS 26+ ObservationTracking
// never triggers a layout loop!

static BOOL gLoggedCommentRepair;
static BOOL gLoggedShareRepair;

static id xzGetIvarObj(id owner, const char *name) {
    if (!owner || !name) return nil;
    Ivar iv = class_getInstanceVariable(object_getClass(owner), name);
    if (!iv) return nil;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || enc[0] != '@') return nil;
    return object_getIvar(owner, iv);
}

static BOOL xzImageHasInk(UIImage *image) {
    if (!image || image.size.width < 2.0 || image.size.height < 2.0) return NO;
    CGImageRef cg = image.CGImage;
    if (!cg) return YES;
    size_t w = CGImageGetWidth(cg);
    size_t h = CGImageGetHeight(cg);
    if (w == 0 || h == 0) return NO;
    uint8_t buf[16 * 16] = {0};
    CGContextRef ctx = CGBitmapContextCreate(buf, 16, 16, 8, 16, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!ctx) return YES;
    CGContextDrawImage(ctx, CGRectMake(0, 0, 16, 16), cg);
    CGContextRelease(ctx);
    for (size_t i = 0; i < sizeof(buf); i++) {
        if (buf[i] > 12) return YES;
    }
    return NO;
}

static UIImage *xzFallbackSymbol(NSString *symbolName) {
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:25.0
                                                                                      weight:UIImageSymbolWeightSemibold];
    UIImage *sym = [UIImage systemImageNamed:symbolName withConfiguration:cfg];
    return [sym imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
}

static void xzRepairFeedVideoButton(UIView *btn, NSString *fallbackSymbol, BOOL isShare) {
    if (!btn) return;
    UIView *container = [xzGetIvarObj(btn, "_containerView") isKindOfClass:UIView.class]
        ? (UIView *)xzGetIvarObj(btn, "_containerView") : nil;
    if (container) {
        if (container.hidden) container.hidden = NO;
        if (container.alpha < 0.95) container.alpha = 1.0;
    }

    UIImageView *imgView = nil;
    id ivObj = xzGetIvarObj(btn, "_aweImageView");
    if ([ivObj isKindOfClass:UIImageView.class]) imgView = (UIImageView *)ivObj;
    SEL btnImgSel = NSSelectorFromString(@"buttonImageView");
    if (!imgView && [btn respondsToSelector:btnImgSel]) {
        id v = ((id (*)(id, SEL))objc_msgSend)(btn, btnImgSel);
        if ([v isKindOfClass:UIImageView.class]) imgView = (UIImageView *)v;
    }

    BOOL usedFallback = NO;
    if (imgView) {
        if (imgView.hidden) imgView.hidden = NO;
        if (imgView.alpha < 0.95) imgView.alpha = 1.0;
        if (![imgView.tintColor isEqual:UIColor.whiteColor]) imgView.tintColor = UIColor.whiteColor;
        if (!xzImageHasInk(imgView.image) && fallbackSymbol.length > 0) {
            UIImage *fallback = xzFallbackSymbol(fallbackSymbol);
            if (fallback) {
                imgView.image = fallback;
                usedFallback = YES;
            }
        }
    }

    id lblObj = xzGetIvarObj(btn, "_label");
    if ([lblObj isKindOfClass:UILabel.class]) {
        UILabel *lbl = (UILabel *)lblObj;
        if (lbl.text.length > 0) {
            if (lbl.hidden) lbl.hidden = NO;
            if (lbl.alpha < 0.95) lbl.alpha = 1.0;
        }
    }

    if (!isShare && !gLoggedCommentRepair && imgView) {
        gLoggedCommentRepair = YES;
        XZLog(@"repaired commentBtn (fallback=%d)", usedFallback);
    } else if (isShare && !gLoggedShareRepair && imgView) {
        gLoggedShareRepair = YES;
        XZLog(@"repaired shareBtn (fallback=%d)", usedFallback);
    }
}

%group XZHDRImageView
%hook _TtC8TUXSwift14HDRUIImageView
- (void)startHDR {}
- (void)setEnableHDR:(BOOL)enable { %orig(NO); }
%end
%end

%group XZHDRLabel
%hook _TtC8TUXSwift10HDRUILabel
- (void)startHDR {}
- (void)setEnableHDR:(BOOL)enable { %orig(NO); }
%end
%end

%group XZFeedVideoBtn
%hook AWEFeedVideoButton
- (BOOL)canEnableHDR { return NO; }
- (void)setEnableHDR:(BOOL)enable { %orig(NO); }
- (void)_startHDR:(id)note {}
%end
%end

%group XZCommentRightElement
%hook AWEPlayInteractionCommentElement
- (void)componentViewDidLoad {
    %orig;
    UIView *btn = [xzGetIvarObj(self, "_commentButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, "_commentButton") : nil;
    xzRepairFeedVideoButton(btn, @"ellipsis.bubble.fill", NO);
}
- (void)resetCommentIcon {
    %orig;
    UIView *btn = [xzGetIvarObj(self, "_commentButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, "_commentButton") : nil;
    xzRepairFeedVideoButton(btn, @"ellipsis.bubble.fill", NO);
}
- (void)updateWithModel:(id)model {
    %orig;
    UIView *btn = [xzGetIvarObj(self, "_commentButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, "_commentButton") : nil;
    xzRepairFeedVideoButton(btn, @"ellipsis.bubble.fill", NO);
}
- (void)containerWillDisplay {
    %orig;
    UIView *btn = [xzGetIvarObj(self, "_commentButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, "_commentButton") : nil;
    xzRepairFeedVideoButton(btn, @"ellipsis.bubble.fill", NO);
}
%end
%end

%group XZShareRightElement
%hook AWEPlayInteractionShareElement
- (void)componentViewDidLoad {
    %orig;
    UIView *btn = [xzGetIvarObj(self, "_shareButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, "_shareButton") : nil;
    xzRepairFeedVideoButton(btn, @"arrowshape.turn.up.right.fill", YES);
}
- (void)updateShareButton {
    %orig;
    UIView *btn = [xzGetIvarObj(self, "_shareButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, "_shareButton") : nil;
    xzRepairFeedVideoButton(btn, @"arrowshape.turn.up.right.fill", YES);
}
- (void)updateWithModel:(id)model {
    %orig;
    UIView *btn = [xzGetIvarObj(self, "_shareButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, "_shareButton") : nil;
    xzRepairFeedVideoButton(btn, @"arrowshape.turn.up.right.fill", YES);
}
- (void)containerWillDisplay {
    %orig;
    UIView *btn = [xzGetIvarObj(self, "_shareButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, "_shareButton") : nil;
    xzRepairFeedVideoButton(btn, @"arrowshape.turn.up.right.fill", YES);
}
%end
%end

%ctor {
    if (objc_getClass("_TtC8TUXSwift14HDRUIImageView")) %init(XZHDRImageView);
    if (objc_getClass("_TtC8TUXSwift10HDRUILabel")) %init(XZHDRLabel);
    if (NSClassFromString(@"AWEFeedVideoButton")) %init(XZFeedVideoBtn);
    if (NSClassFromString(@"AWEPlayInteractionCommentElement")) %init(XZCommentRightElement);
    if (NSClassFromString(@"AWEPlayInteractionShareElement")) %init(XZShareRightElement);
}
