#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "XZLog.h"

// Fixes invisible Comment & Share buttons on the feed right rail (verified in MusicallyCore 48.3.0):
//   - AWEPlayInteractionCommentElement._commentButton -> AWEFeedVideoButton
//   - AWEPlayInteractionShareElement._shareButton     -> AWEFeedVideoButton
// Unlike Like/Favorite (which render via Lottie), Comment & Share render via AWEFeedVideoButton's
// _TtC8TUXSwift14HDRUIImageView (_aweImageView) and _TtC8TUXSwift10HDRUILabel (_label).
// On sideloaded IPAs / iOS 26 EDR, HDR mode or missing localized bundle icon assets can leave
// _aweImageView & _label invisible even though the button still receives taps.

static BOOL gLoggedCommentRepair;
static BOOL gLoggedShareRepair;

static id xzGetIvarObj(id owner, NSString *name) {
    if (!owner || !name) return nil;
    @try {
        return [owner valueForKey:name];
    } @catch (__unused NSException *ex) {
        return nil;
    }
}

static BOOL xzImageHasInk(UIImage *image) {
    if (!image || image.size.width < 2.0 || image.size.height < 2.0) return NO;
    CGImageRef cg = image.CGImage;
    if (!cg) return YES; // Symbol/CIImage-backed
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

static void xzDisableHDROnObject(id obj) {
    if (!obj) return;
    SEL setHdr = NSSelectorFromString(@"setEnableHDR:");
    if ([obj respondsToSelector:setHdr]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(obj, setHdr, NO);
    }
    SEL endHdr = NSSelectorFromString(@"endHDR");
    if ([obj respondsToSelector:endHdr]) {
        ((void (*)(id, SEL))objc_msgSend)(obj, endHdr);
    }
    SEL endHdrArg = NSSelectorFromString(@"_endHDR:");
    if ([obj respondsToSelector:endHdrArg]) {
        ((void (*)(id, SEL, id))objc_msgSend)(obj, endHdrArg, nil);
    }
}

static void xzRepairFeedVideoButton(UIView *btn, NSString *fallbackSymbol, BOOL isShare) {
    if (!btn) return;
    xzDisableHDROnObject(btn);

    UIView *container = [xzGetIvarObj(btn, @"_containerView") isKindOfClass:UIView.class]
        ? (UIView *)xzGetIvarObj(btn, @"_containerView") : nil;
    if (container) {
        container.hidden = NO;
        if (container.alpha < 0.95) container.alpha = 1.0;
    }

    UIImageView *imgView = nil;
    id ivObj = xzGetIvarObj(btn, @"_aweImageView");
    if ([ivObj isKindOfClass:UIImageView.class]) imgView = (UIImageView *)ivObj;
    SEL btnImgSel = NSSelectorFromString(@"buttonImageView");
    if (!imgView && [btn respondsToSelector:btnImgSel]) {
        id v = ((id (*)(id, SEL))objc_msgSend)(btn, btnImgSel);
        if ([v isKindOfClass:UIImageView.class]) imgView = (UIImageView *)v;
    }

    BOOL usedFallback = NO;
    if (imgView) {
        xzDisableHDROnObject(imgView);
        imgView.hidden = NO;
        imgView.alpha = 1.0;
        imgView.tintColor = UIColor.whiteColor;
        if (!xzImageHasInk(imgView.image) && fallbackSymbol.length > 0) {
            UIImage *fallback = xzFallbackSymbol(fallbackSymbol);
            if (fallback) {
                imgView.image = fallback;
                usedFallback = YES;
            }
        } else if (imgView.image && imgView.image.renderingMode == UIImageRenderingModeAlwaysTemplate) {
            imgView.tintColor = UIColor.whiteColor;
        }
        // Subtle TikTok drop shadow so white icon stays legible over bright videos
        imgView.layer.shadowColor = UIColor.blackColor.CGColor;
        imgView.layer.shadowOpacity = 0.30f;
        imgView.layer.shadowRadius = 3.0f;
        imgView.layer.shadowOffset = CGSizeMake(0, 1.0);
    }

    id lblObj = xzGetIvarObj(btn, @"_label");
    if ([lblObj isKindOfClass:UILabel.class]) {
        UILabel *lbl = (UILabel *)lblObj;
        xzDisableHDROnObject(lbl);
        if (lbl.text.length > 0) {
            lbl.hidden = NO;
            lbl.alpha = 1.0;
        }
        lbl.textColor = [UIColor colorWithWhite:1.0 alpha:0.92];
    }

    if (!isShare && !gLoggedCommentRepair && imgView) {
        gLoggedCommentRepair = YES;
        XZLog(@"repaired commentBtn (fallback=%d size=%.0fx%.0f)", usedFallback, btn.bounds.size.width, btn.bounds.size.height);
    } else if (isShare && !gLoggedShareRepair && imgView) {
        gLoggedShareRepair = YES;
        XZLog(@"repaired shareBtn (fallback=%d size=%.0fx%.0f)", usedFallback, btn.bounds.size.width, btn.bounds.size.height);
    }
}

// Globally prevent HDRUI views from swapping colors/images into broken EDR modes on sideloaded builds.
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
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    xzDisableHDROnObject(v);
    id ivObj = xzGetIvarObj(v, @"_aweImageView");
    if ([ivObj isKindOfClass:UIImageView.class]) {
        UIImageView *iv = (UIImageView *)ivObj;
        xzDisableHDROnObject(iv);
        if (iv.alpha < 0.95) iv.alpha = 1.0;
        iv.hidden = NO;
    }
}
%end
%end

%group XZCommentRightElement
%hook AWEPlayInteractionCommentElement
- (void)componentViewDidLoad {
    %orig;
    UIView *btn = [xzGetIvarObj(self, @"_commentButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, @"_commentButton") : nil;
    xzRepairFeedVideoButton(btn, @"ellipsis.bubble.fill", NO);
}
- (void)resetCommentIcon {
    %orig;
    UIView *btn = [xzGetIvarObj(self, @"_commentButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, @"_commentButton") : nil;
    xzRepairFeedVideoButton(btn, @"ellipsis.bubble.fill", NO);
}
- (void)updateWithModel:(id)model {
    %orig;
    UIView *btn = [xzGetIvarObj(self, @"_commentButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, @"_commentButton") : nil;
    xzRepairFeedVideoButton(btn, @"ellipsis.bubble.fill", NO);
}
- (void)containerWillDisplay {
    %orig;
    UIView *btn = [xzGetIvarObj(self, @"_commentButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, @"_commentButton") : nil;
    xzRepairFeedVideoButton(btn, @"ellipsis.bubble.fill", NO);
}
%end
%end

%group XZShareRightElement
%hook AWEPlayInteractionShareElement
- (void)componentViewDidLoad {
    %orig;
    UIView *btn = [xzGetIvarObj(self, @"_shareButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, @"_shareButton") : nil;
    xzRepairFeedVideoButton(btn, @"arrowshape.turn.up.right.fill", YES);
}
- (void)updateShareButton {
    %orig;
    UIView *btn = [xzGetIvarObj(self, @"_shareButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, @"_shareButton") : nil;
    xzRepairFeedVideoButton(btn, @"arrowshape.turn.up.right.fill", YES);
}
- (void)updateWithModel:(id)model {
    %orig;
    UIView *btn = [xzGetIvarObj(self, @"_shareButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, @"_shareButton") : nil;
    xzRepairFeedVideoButton(btn, @"arrowshape.turn.up.right.fill", YES);
}
- (void)containerWillDisplay {
    %orig;
    UIView *btn = [xzGetIvarObj(self, @"_shareButton") isKindOfClass:UIView.class] ? xzGetIvarObj(self, @"_shareButton") : nil;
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
