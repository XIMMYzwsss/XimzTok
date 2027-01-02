#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import "XZPrefs.h"
#import "XZLog.h"

// Zero-Hang, Thread-Safe Vertical-Only Full-Screen Video & Photo Layout (TikTok 48.3.0):
//   - ZERO `layoutSubviews` or `viewDidLayoutSubviews` hooks anywhere in this file.
//   - ZERO UIKit / ObjC calls inside `-[TTPlayerView scaledRectFrom:ratio:scaleType:]` (called on
//     TTPlayer's background C++ decoder thread — 100% lock-free pure C arithmetic & pointer table).
//   - ONLY resizes genuinely VERTICAL videos & photos that fit the screen without heavy zoom
//     (`effectiveAspect >= 1.72` and `screenAspect / effectiveAspect <= 1.28`):
//       * Plain black letterbox/pillarbox borders baked around an image or video are stripped via
//         a fast 48x48 stack-allocated luminance scan (cached once per UIImage) + AWEVideoModel's
//         `_fakeLandscapeVideoInfo` / `_pillarBoxVideoInfo`.
//       * Horizontal, square, 4:5, 3:4, 2:3, short, or black-bordered "fake vertical" media are left
//         100% UNRESIZED & UNZOOMED in TikTok's original normal viewport (`gNormalFeedH`).

static const CGFloat kXZFullscreenMinPortraitAspect = 1.72;
static const CGFloat kXZMaxAllowedZoomRatio = 1.28;
static const void *kXZImageVertVerdictKey = &kXZImageVertVerdictKey;
static const void *kXZCalcBlackBorderedKey = &kXZCalcBlackBorderedKey;
static const void *kXZPhotoCellRecalcDoneKey = &kXZPhotoCellRecalcDoneKey;

static BOOL gCachedFullBleedOn;
static CGFloat gMainWinW;
static CGFloat gMainWinH;
static CGFloat gNormalFeedH;
static BOOL gLoggedVideoExpand;
static BOOL gLoggedPhotoExpand;

// Lock-free 32-slot pointer table of TTPlayerView instances whose current video is black-bordered
// ("fake vertical") so `scaledRectFrom:ratio:scaleType:` on the C++ decoder thread can check in O(1)
// with zero locks and zero ObjC messaging.
#define XZ_PLAYER_SLOTS 32
static volatile uintptr_t gNonVerticalPlayers[XZ_PLAYER_SLOTS];
static unsigned int gNonVerticalWriteCursor = 0;

static BOOL xzIsPlayerMarkedNonVertical(uintptr_t ptr) {
    if (!ptr) return NO;
    for (int i = 0; i < XZ_PLAYER_SLOTS; i++) {
        if (gNonVerticalPlayers[i] == ptr) return YES;
    }
    return NO;
}

static void xzSetPlayerMarkedNonVertical(UIView *playerView, BOOL nonVertical) {
    if (!playerView) return;
    uintptr_t ptr = (uintptr_t)(__bridge void *)playerView;
    if (nonVertical) {
        if (xzIsPlayerMarkedNonVertical(ptr)) return;
        for (int i = 0; i < XZ_PLAYER_SLOTS; i++) {
            if (gNonVerticalPlayers[i] == 0) {
                gNonVerticalPlayers[i] = ptr;
                return;
            }
        }
        unsigned int slot = (gNonVerticalWriteCursor++) % XZ_PLAYER_SLOTS;
        gNonVerticalPlayers[slot] = ptr;
    } else {
        for (int i = 0; i < XZ_PLAYER_SLOTS; i++) {
            if (gNonVerticalPlayers[i] == ptr) {
                gNonVerticalPlayers[i] = 0;
            }
        }
    }
}

static CGFloat xzEffectiveNormalFeedHeight(void) {
    if (gNormalFeedH >= 400.0 && gMainWinH >= 500.0 && gNormalFeedH < gMainWinH - 10.0) {
        return gNormalFeedH;
    }
    return (gMainWinH >= 500.0) ? (gMainWinH - 83.0) : 0.0;
}

// Fast 48x48 stack-allocated plain-black-border detector (main thread only, cached per UIImage).
// Returns:
//   1  = Genuinely vertical content WITHOUT top+bottom plain black letterbox borders -> RESIZE!
//   0  = Non-vertical OR has top+bottom plain black borders around shorter content -> DO NOT RESIZE!
//  -1  = Inconclusive (e.g. solid-black fade-in frame at t=0 or nil CGImage).
static int xzAnalyzeImageVerticalVerdict(UIImage *img) {
    if (!img) return -1;
    NSNumber *cached = objc_getAssociatedObject(img, kXZImageVertVerdictKey);
    if (cached) return cached.intValue;

    CGSize sz = img.size;
    if (sz.width < 2.0 || sz.height < 2.0) return -1;
    if ((sz.height / sz.width) < kXZFullscreenMinPortraitAspect) {
        objc_setAssociatedObject(img, kXZImageVertVerdictKey, @(0), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return 0;
    }

    CGImageRef cg = img.CGImage;
    if (!cg || CGImageGetWidth(cg) < 8 || CGImageGetHeight(cg) < 8) return -1;

    enum { N = 48 };
    uint8_t px[N * N * 4];
    memset(px, 0, sizeof(px));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, N, N, 8, N * 4, cs,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return -1;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
    CGContextDrawImage(ctx, CGRectMake(0, 0, N, N), cg);
    CGContextRelease(ctx);

    // Count contiguous plain-black rows from top & bottom, and plain-black columns from left & right.
    int topBlack = 0;
    for (int y = 0; y < N / 2; y++) {
        int darkCnt = 0;
        int sumMax = 0;
        for (int x = 1; x < N - 1; x++) {
            const uint8_t *p = &px[(y * N + x) * 4];
            uint8_t m = p[0] > p[1] ? (p[0] > p[2] ? p[0] : p[2]) : (p[1] > p[2] ? p[1] : p[2]);
            sumMax += m;
            if (m <= 24) darkCnt++;
        }
        if (darkCnt >= 43 && (sumMax / (N - 2)) <= 13) topBlack++;
        else break;
    }

    int bottomBlack = 0;
    for (int y = N - 1; y >= N / 2; y--) {
        int darkCnt = 0;
        int sumMax = 0;
        for (int x = 1; x < N - 1; x++) {
            const uint8_t *p = &px[(y * N + x) * 4];
            uint8_t m = p[0] > p[1] ? (p[0] > p[2] ? p[0] : p[2]) : (p[1] > p[2] ? p[1] : p[2]);
            sumMax += m;
            if (m <= 24) darkCnt++;
        }
        if (darkCnt >= 43 && (sumMax / (N - 2)) <= 13) bottomBlack++;
        else break;
    }

    int leftBlack = 0;
    for (int x = 0; x < N / 2; x++) {
        int darkCnt = 0;
        int sumMax = 0;
        for (int y = 1; y < N - 1; y++) {
            const uint8_t *p = &px[(y * N + x) * 4];
            uint8_t m = p[0] > p[1] ? (p[0] > p[2] ? p[0] : p[2]) : (p[1] > p[2] ? p[1] : p[2]);
            sumMax += m;
            if (m <= 24) darkCnt++;
        }
        if (darkCnt >= 43 && (sumMax / (N - 2)) <= 13) leftBlack++;
        else break;
    }

    int rightBlack = 0;
    for (int x = N - 1; x >= N / 2; x--) {
        int darkCnt = 0;
        int sumMax = 0;
        for (int y = 1; y < N - 1; y++) {
            const uint8_t *p = &px[(y * N + x) * 4];
            uint8_t m = p[0] > p[1] ? (p[0] > p[2] ? p[0] : p[2]) : (p[1] > p[2] ? p[1] : p[2]);
            sumMax += m;
            if (m <= 24) darkCnt++;
        }
        if (darkCnt >= 43 && (sumMax / (N - 2)) <= 13) rightBlack++;
        else break;
    }

    // Solid-black frame (e.g., t=0 fade-in from black) -> inconclusive so we don't misclassify real vertical videos.
    if (topBlack + bottomBlack >= 40 || leftBlack + rightBlack >= 40) {
        objc_setAssociatedObject(img, kXZImageVertVerdictKey, @(-1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return -1;
    }

    CGFloat activeW = sz.width * ((CGFloat)(N - leftBlack - rightBlack) / (CGFloat)N);
    CGFloat activeH = sz.height * ((CGFloat)(N - topBlack - bottomBlack) / (CGFloat)N);
    CGFloat realAspect = activeH / MAX(1.0, activeW);

    // Exclude plain black letterbox bars (>= 2/48 = ~4.1% solid black on BOTH top and bottom)
    // AND require the stripped non-black media content itself to fit the screen vertically without heavy zoom.
    BOOL hasTopAndBottomBlackBars = (topBlack >= 2 && bottomBlack >= 2);
    BOOL fitsScreen = (realAspect >= kXZFullscreenMinPortraitAspect);
    if (fitsScreen && gMainWinW >= 250.0 && gMainWinH >= 500.0) {
        CGFloat screenAspect = gMainWinH / gMainWinW;
        if (realAspect < screenAspect && (screenAspect / realAspect) > kXZMaxAllowedZoomRatio) {
            fitsScreen = NO;
        }
    }
    int verdict = (!hasTopAndBottomBlackBars && fitsScreen) ? 1 : 0;
    objc_setAssociatedObject(img, kXZImageVertVerdictKey, @(verdict), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return verdict;
}

static void xzRefreshCachedPrefsOnMain(UIWindow *win) {
    if (![NSThread isMainThread]) return;
    gCachedFullBleedOn = XZPref(XZKeyFullBleedVideo);
    if (win) {
        CGSize ws = win.bounds.size;
        if (ws.width >= 250.0 && ws.height >= 500.0) {
            gMainWinW = ws.width;
            gMainWinH = ws.height;
        }
    }
}

static id xzFastIvar(id obj, const char *name) {
    if (!obj || !name) return nil;
    Ivar iv = class_getInstanceVariable(object_getClass(obj), name);
    if (!iv) return nil;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || enc[0] != '@') return nil;
    return object_getIvar(obj, iv);
}

static double xzFastDoubleIvar(id obj, const char *name) {
    if (!obj || !name) return 0.0;
    Ivar iv = class_getInstanceVariable(object_getClass(obj), name);
    if (!iv) return 0.0;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || enc[0] != 'd') return 0.0;
    return *(double *)((uint8_t *)(__bridge void *)obj + ivar_getOffset(iv));
}

static UIView *xzIvarView(id obj, const char *name) {
    id v = xzFastIvar(obj, name);
    return [v isKindOfClass:UIView.class] ? (UIView *)v : nil;
}

static CALayer *xzIvarLayer(id obj, const char *name) {
    id v = xzFastIvar(obj, name);
    return [v isKindOfClass:CALayer.class] ? (CALayer *)v : nil;
}

static void xzHideViewIfNeeded(UIView *v) {
    if (!v) return;
    if (!v.hidden) v.hidden = YES;
    if (v.alpha > 0.001) v.alpha = 0.0;
}

static void xzHideLayerIfNeeded(CALayer *ly) {
    if (!ly) return;
    if (!ly.hidden) ly.hidden = YES;
    if (ly.opacity > 0.001f) ly.opacity = 0.0f;
}

// Pure C math for genuinely vertical media — NO ObjC calls, 100% safe on any thread!
static CGRect xzVerticalExpandedFrame(CGFloat aspect, CGSize screenSize) {
    CGFloat W = screenSize.width;
    CGFloat H = screenSize.height;
    if (!isfinite(aspect) || aspect <= 0.05 || W < 100.0 || H < 100.0) {
        return CGRectMake(0.0, 0.0, W, H);
    }
    CGFloat baseW = W;
    CGFloat baseH = W * aspect;
    CGFloat scale = MAX(W / baseW, H / baseH);
    CGFloat newW = ceil(baseW * scale);
    CGFloat newH = ceil(baseH * scale);
    return CGRectMake(floor((W - newW) * 0.5),
                      floor((H - newH) * 0.5),
                      newW,
                      newH);
}

// Main-thread only: check if `view` is inside a main feed, search video feed, or profile detail cell.
static UIView *xzFindFeedCellRootOnMain(UIView *view, CGSize *outScreenSize) {
    if (![NSThread isMainThread] || !view || !view.window) return nil;
    UIWindow *win = view.window;
    xzRefreshCachedPrefsOnMain(win);
    CGSize ws = win.bounds.size;
    if (ws.height < 500.0 || ws.width < 250.0) return nil;

    UIView *feedCell = nil;
    UIView *cellHeightHost = nil;
    for (UIView *w = view.superview; w && w != win; w = w.superview) {
        if ([w isKindOfClass:UITableViewCell.class] || [w isKindOfClass:UICollectionViewCell.class]) {
            CGSize ts = w.bounds.size;
            if (ts.width >= ws.width * 0.90 && ts.height >= ws.height - 210.0 && ts.height <= ws.height + 2.0) {
                feedCell = w;
                if (ts.height < ws.height - 20.0) {
                    gNormalFeedH = ts.height;
                }
                break;
            }
            return nil;
        }
        CGSize bs = w.bounds.size;
        if (!cellHeightHost && bs.width >= ws.width * 0.90 && bs.height >= ws.height - 210.0 && bs.height < ws.height - 10.0) {
            cellHeightHost = w;
            gNormalFeedH = bs.height;
        }
    }
    if (!feedCell) return nil;
    if (outScreenSize) *outScreenSize = CGSizeMake(feedCell.bounds.size.width, ws.height);
    return cellHeightHost ?: feedCell;
}

static int xzUnclipAncestorsOnceOnMain(UIView *startView, UIWindow *win) {
    if (![NSThread isMainThread] || !startView || !win) return 0;
    int unclipped = 0;
    for (UIView *w = startView; w && w != win; w = w.superview) {
        if ([w isKindOfClass:UITabBar.class]) continue;
        const char *wn = class_getName(object_getClass(w));
        if (wn && strstr(wn, "TabBar") != NULL) continue;
        if ([w isKindOfClass:UITableViewCell.class]) {
            if (w.clipsToBounds) { w.clipsToBounds = NO; w.layer.masksToBounds = NO; unclipped++; }
            UIView *cv = ((UITableViewCell *)w).contentView;
            if (cv && cv.clipsToBounds) { cv.clipsToBounds = NO; cv.layer.masksToBounds = NO; }
            continue;
        }
        if ([w isKindOfClass:UICollectionViewCell.class]) {
            if (w.clipsToBounds) { w.clipsToBounds = NO; w.layer.masksToBounds = NO; unclipped++; }
            UIView *cv = ((UICollectionViewCell *)w).contentView;
            if (cv && cv.clipsToBounds) { cv.clipsToBounds = NO; cv.layer.masksToBounds = NO; }
            continue;
        }
        if (w.clipsToBounds) {
            w.clipsToBounds = NO;
            w.layer.masksToBounds = NO;
            unclipped++;
        }
    }
    return unclipped;
}

@interface NSObject (XZPlayerRelayoutSel)
- (void)_updateVideoFrame;
- (void)refreshCell;
@end

static UIView *xzFindTTPlayerViewInSubtree(UIView *root, NSInteger depth) {
    if (!root || depth > 5) return nil;
    if ([NSStringFromClass(root.class) isEqualToString:@"TTPlayerView"]) return root;
    for (UIView *sub in root.subviews) {
        UIView *found = xzFindTTPlayerViewInSubtree(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

static BOOL xzVideoModelIsFakeOrBlackBordered(id awemeModel) {
    if (!awemeModel) return NO;
    id video = xzFastIvar(awemeModel, "_video");
    if (!video) return NO;
    NSNumber *wNum = xzFastIvar(video, "_width");
    NSNumber *hNum = xzFastIvar(video, "_height");
    double w = [wNum isKindOfClass:NSNumber.class] ? wNum.doubleValue : 0.0;
    double h = [hNum isKindOfClass:NSNumber.class] ? hNum.doubleValue : 0.0;
    if (w > 1.0 && h > 1.0 && (h / w) < kXZFullscreenMinPortraitAspect) {
        return YES;
    }
    id fakeLand = xzFastIvar(video, "_fakeLandscapeVideoInfo");
    if (fakeLand) {
        double top = xzFastDoubleIvar(fakeLand, "_top");
        double bot = xzFastDoubleIvar(fakeLand, "_bottom");
        // In TikTok's FakeLandscapeVideoInfo, presence or non-trivial top/bottom inset indicates black bars
        if (top > 0.02 || bot > 0.02 || (top == 0.0 && bot == 0.0)) return YES;
    }
    id pillar = xzFastIvar(video, "_pillarBoxVideoInfo");
    if (pillar && w > 1.0 && h > 1.0) {
        double top = xzFastDoubleIvar(pillar, "_top");
        double bot = xzFastDoubleIvar(pillar, "_bottom");
        double left = xzFastDoubleIvar(pillar, "_left");
        double right = xzFastDoubleIvar(pillar, "_right");
        // Values can be percentages (0..100) or normalized (0..1)
        double scale = (top > 1.0 || bot > 1.0 || left > 1.0 || right > 1.0) ? 0.01 : 1.0;
        double tf = top * scale, bf = bot * scale, lf = left * scale, rf = right * scale;
        if (tf >= 0.04 && bf >= 0.04) return YES;
        double activeW = w * MAX(0.05, 1.0 - lf - rf);
        double activeH = h * MAX(0.05, 1.0 - tf - bf);
        if ((activeH / activeW) < kXZFullscreenMinPortraitAspect) return YES;
    }
    return NO;
}

static void xzConfigureCoverImageOnMain(UIImageView *cover, CGSize screenSize) {
    if (![NSThread isMainThread] || ![cover isKindOfClass:UIImageView.class]) return;
    UIImage *img = cover.image;
    BOOL shouldExpand = YES;
    if (img && img.size.width > 1.0 && img.size.height > 1.0) {
        int verdict = xzAnalyzeImageVerticalVerdict(img);
        if (verdict == 0) {
            shouldExpand = NO;
        } else if (verdict == -1) {
            shouldExpand = ((img.size.height / img.size.width) >= kXZFullscreenMinPortraitAspect);
        }

        UIView *host = cover.superview;
        UIView *ttPlayer = host ? xzFindTTPlayerViewInSubtree(host, 0) : nil;
        if (ttPlayer && verdict != -1) {
            BOOL wasNonVert = xzIsPlayerMarkedNonVertical((uintptr_t)(__bridge void *)ttPlayer);
            BOOL nowNonVert = (verdict == 0);
            if (wasNonVert != nowNonVert) {
                xzSetPlayerMarkedNonVertical(ttPlayer, nowNonVert);
                if ([ttPlayer respondsToSelector:@selector(_updateVideoFrame)]) {
                    [ttPlayer _updateVideoFrame];
                }
            }
        }
    }

    UIViewContentMode wantMode = shouldExpand ? UIViewContentModeScaleAspectFill : UIViewContentModeScaleAspectFit;
    if (cover.contentMode != wantMode) cover.contentMode = wantMode;
    if (!cover.clipsToBounds) cover.clipsToBounds = YES;

    CGFloat targetH = shouldExpand ? screenSize.height : xzEffectiveNormalFeedHeight();
    if (targetH < 400.0) targetH = screenSize.height;
    CGRect target = CGRectMake(0.0, 0.0, screenSize.width, targetH);
    if (fabs(cover.frame.size.height - target.size.height) > 0.5
        || fabs(cover.frame.size.width - target.size.width) > 0.5
        || fabs(cover.frame.origin.y) > 0.5) {
        cover.frame = target;
    }
}

static void xzExpandPlayerTreeOnAttach(UIView *root, CGSize screenSize, NSInteger depth) {
    if (![NSThread isMainThread] || !root || depth > 5) return;
    CGRect full = CGRectMake(0.0, 0.0, screenSize.width, screenSize.height);
    for (UIView *sub in root.subviews) {
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls isEqualToString:@"IESVideoPlayerHostView"]
            || [cls isEqualToString:@"TTKMediaPlayerContainerView"]
            || [cls isEqualToString:@"TTKFeedPlayerContainerView"]
            || [cls isEqualToString:@"TTVideoEnginePlayerViewWrapper"]
            || [cls isEqualToString:@"TTPlayerView"]) {
            if (fabs(sub.frame.size.height - full.size.height) > 0.5
                || fabs(sub.frame.size.width - full.size.width) > 0.5
                || fabs(sub.frame.origin.y) > 0.5
                || fabs(sub.frame.origin.x) > 0.5) {
                sub.frame = full;
            }
            UIView *cover = xzIvarView(sub, "_coverImageView");
            if ([cover isKindOfClass:UIImageView.class]) {
                xzConfigureCoverImageOnMain((UIImageView *)cover, screenSize);
            }
            if (![cls isEqualToString:@"TTPlayerView"]) {
                xzExpandPlayerTreeOnAttach(sub, screenSize, depth + 1);
            }
        }
    }
}

static void xzOnFeedPlayerContainerAttached(UIView *containerView) {
    if (![NSThread isMainThread] || !containerView || !containerView.window) return;
    xzRefreshCachedPrefsOnMain(containerView.window);
    if (!gCachedFullBleedOn) return;

    CGSize screenSize = CGSizeZero;
    UIView *cellRoot = xzFindFeedCellRootOnMain(containerView, &screenSize);
    if (!cellRoot || screenSize.height < 500.0) return;

    int unclipped = xzUnclipAncestorsOnceOnMain(containerView.superview, containerView.window);
    CGRect full = CGRectMake(0.0, 0.0, screenSize.width, screenSize.height);
    if (fabs(containerView.frame.size.height - full.size.height) > 0.5 || fabs(containerView.frame.origin.y) > 0.5) {
        containerView.frame = full;
    }
    if (!containerView.clipsToBounds) containerView.clipsToBounds = YES;
    xzExpandPlayerTreeOnAttach(containerView, screenSize, 0);

    if (!gLoggedVideoExpand) {
        CGFloat gap = screenSize.height - cellRoot.bounds.size.height;
        if (gap > 10.0) {
            gLoggedVideoExpand = YES;
            XZLog(@"full-bleed attached %@ -> %.0fx%.0f (normH=%.0f gap=+%.0f unclipped=%d)",
                  NSStringFromClass(containerView.class), full.size.width, full.size.height,
                  gNormalFeedH, gap, unclipped);
        }
    }
}

static CGRect xzRewriteChildPlayerFrameIfFullBleed(UIView *v, CGRect frame) {
    if (![NSThread isMainThread] || !gCachedFullBleedOn || gMainWinH < 500.0 || !v) return frame;
    UIView *sup = v.superview;
    if (!sup) return frame;
    CGSize ss = sup.bounds.size;
    if (fabs(ss.width - gMainWinW) < 4.0
        && fabs(ss.height - gMainWinH) < 4.0
        && fabs(frame.size.width - gMainWinW) < 4.0
        && frame.size.height >= gMainWinH - 195.0
        && frame.size.height < gMainWinH - 4.0) {
        if (gNormalFeedH < 400.0) gNormalFeedH = frame.size.height;
        frame.origin.x = 0.0;
        frame.origin.y = 0.0;
        frame.size.width = ss.width;
        frame.size.height = ss.height;
    }
    return frame;
}

// ============================================================================
// 1. Hide Bottom Dark Shading Gradient in Full-Screen Mode (Event-Driven Only)
// ============================================================================
static void xzSuppressInteractionBgBottomGradient(id bgObj) {
    if (![NSThread isMainThread] || !bgObj || !XZPref(XZKeyFullBleedVideo)) return;
    xzHideLayerIfNeeded(xzIvarLayer(bgObj, "_bottomLayer"));
    xzHideLayerIfNeeded(xzIvarLayer(bgObj, "_midLayer"));
    xzHideLayerIfNeeded(xzIvarLayer(bgObj, "_fullScreenLayer"));
    xzHideLayerIfNeeded(xzIvarLayer(bgObj, "_clearModeBottomLayer"));
    xzHideLayerIfNeeded(xzIvarLayer(bgObj, "_fullScreenNewViewLayer"));
    xzHideViewIfNeeded(xzIvarView(bgObj, "_fullscreenNewView"));
}

%group XZPlayInteractionBg
%hook TTKPlayInteractionBackgroundView
- (BOOL)disablesBottomGradient {
    return XZPref(XZKeyFullBleedVideo) ? YES : %orig;
}
- (void)setDisablesBottomGradient:(BOOL)disable {
    %orig(XZPref(XZKeyFullBleedVideo) ? YES : disable);
}
- (void)setBottomLayerHidden:(BOOL)hidden {
    %orig(XZPref(XZKeyFullBleedVideo) ? YES : hidden);
}
- (void)setNewDescMaskViewHidden:(BOOL)hidden {
    %orig(XZPref(XZKeyFullBleedVideo) ? YES : hidden);
}
- (void)didMoveToWindow {
    %orig;
    xzSuppressInteractionBgBottomGradient(self);
}
- (void)addGradientLayerIfneeded {
    %orig;
    xzSuppressInteractionBgBottomGradient(self);
}
- (void)updateGradientLayerIfneeded:(BOOL)arg {
    %orig;
    xzSuppressInteractionBgBottomGradient(self);
}
%end
%end

%group XZPhotoFoldBottomBlur
%hook _TtC19TikTokPhotoModeImpl35PhotoModeFoldVerticalBottomBlurView
- (void)didMoveToWindow {
    %orig;
    if (XZPref(XZKeyFullBleedVideo)) xzHideViewIfNeeded((UIView *)self);
}
- (void)setHidden:(BOOL)hidden {
    %orig(XZPref(XZKeyFullBleedVideo) ? YES : hidden);
}
%end
%end

// ============================================================================
// 2. Feed Table & Small-Device Bottom Space Overrides + Model Metadata Check
// ============================================================================
%group XZFeedTableUnclip
%hook AWENewFeedTableView
- (void)didMoveToWindow {
    %orig;
    UITableView *tv = (UITableView *)self;
    if (tv.window) {
        xzRefreshCachedPrefsOnMain(tv.window);
        if (gCachedFullBleedOn && tv.clipsToBounds) {
            tv.clipsToBounds = NO;
            tv.layer.masksToBounds = NO;
        }
    }
}
- (void)setClipsToBounds:(BOOL)clips {
    if ([NSThread isMainThread] && XZPref(XZKeyFullBleedVideo)) {
        %orig(NO);
        ((UIView *)self).layer.masksToBounds = NO;
        return;
    }
    %orig(clips);
}
%end
%end

static BOOL gCommentPanelActive;
static __weak id gActivePlayerElement;

static void xzRestorePlayerAfterCommentExit(id elem) {
    if (![NSThread isMainThread] || !gCachedFullBleedOn || gMainWinW < 250.0 || gMainWinH < 500.0) return;
    if (!elem) elem = gActivePlayerElement;
    if (!elem) return;

    UIView *container = xzIvarView(elem, "_playerContainerView");
    UIView *host = xzIvarView(elem, "_playerContainerHostView");
    if (container) {
        if (!CGAffineTransformIsIdentity(container.transform)) {
            container.transform = CGAffineTransformIdentity;
        }
        CGRect full = CGRectMake(0.0, 0.0, gMainWinW, gMainWinH);
        if (fabs(container.frame.size.height - full.size.height) > 1.0
            || fabs(container.frame.origin.y) > 1.0
            || fabs(container.frame.origin.x) > 1.0) {
            container.frame = full;
        }
        xzExpandPlayerTreeOnAttach(container, full.size, 0);
    }
    if (host) {
        if (!CGAffineTransformIsIdentity(host.transform)) {
            host.transform = CGAffineTransformIdentity;
        }
        CGRect full = CGRectMake(0.0, 0.0, gMainWinW, gMainWinH);
        if (fabs(host.frame.size.height - full.size.height) > 1.0
            || fabs(host.frame.origin.y) > 1.0) {
            host.frame = full;
        }
        UIView *ttPlayer = xzFindTTPlayerViewInSubtree(host, 0);
        if (ttPlayer && [ttPlayer respondsToSelector:@selector(_updateVideoFrame)]) {
            [ttPlayer _updateVideoFrame];
        }
    }
}

%group XZFeedPlayerBottom
%hook TTKFeedInteractionPlayerContainerElement
- (void)p_updateSmallDeviceBottomSpacePlacementForModel:(id)model {
    %orig(model);
    gActivePlayerElement = self;
    if ([NSThread isMainThread] && gCachedFullBleedOn) {
        UIView *host = xzIvarView(self, "_playerContainerHostView") ?: xzIvarView(self, "_playerContainerView");
        UIView *ttPlayer = host ? xzFindTTPlayerViewInSubtree(host, 0) : nil;
        if (ttPlayer) {
            BOOL nonVert = xzVideoModelIsFakeOrBlackBordered(model);
            xzSetPlayerMarkedNonVertical(ttPlayer, nonVert);
            if ([ttPlayer respondsToSelector:@selector(_updateVideoFrame)]) {
                [ttPlayer _updateVideoFrame];
            }
        }
    }
}
- (void)transformCurrentVideoWithConfig:(id)cfg {
    gActivePlayerElement = self;
    %orig(cfg);
    if ([NSThread isMainThread] && gCachedFullBleedOn && !gCommentPanelActive) {
        __weak id weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.32 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!gCommentPanelActive) {
                xzRestorePlayerAfterCommentExit(weakSelf);
            }
        });
    }
}
- (void)p_reset {
    gActivePlayerElement = self;
    %orig;
    if ([NSThread isMainThread] && gCachedFullBleedOn) {
        xzRestorePlayerAfterCommentExit(self);
    }
}
- (BOOL)p_shouldReserveSmallDeviceBottomSpaceForViewportSize:(CGSize)size {
    return XZPref(XZKeyFullBleedVideo) ? NO : %orig;
}
- (double)p_smallDeviceBottomSpaceHeightForViewportSize:(CGSize)size {
    return XZPref(XZKeyFullBleedVideo) ? 0.0 : %orig;
}
- (BOOL)p_shouldHideSmallDeviceBottomSpace {
    return XZPref(XZKeyFullBleedVideo) ? YES : %orig;
}
- (void)addStaticGuassianBlurIfNeed:(id)a bottomCropImage:(id)b verticalHeight:(double)c topHeight:(double)d bottomHeight:(double)e {
    if (XZPref(XZKeyFullBleedVideo)) return;
    %orig;
}
- (void)p_applySmallDeviceBottomBlurInHostView:(id)host bottomSpaceHeight:(double)h site:(id)site {
    if (XZPref(XZKeyFullBleedVideo)) return;
    %orig;
}
- (void)p_updateSmallDeviceBottomSpaceWithStyle:(NSUInteger)style hostView:(id)host height:(double)h site:(id)site {
    if (XZPref(XZKeyFullBleedVideo)) {
        xzHideViewIfNeeded(xzIvarView(self, "_smallDeviceBottomBlurView"));
        xzHideViewIfNeeded(xzIvarView(self, "_smallDeviceBottomSolidView"));
        xzHideViewIfNeeded(xzIvarView(self, "_smallDeviceBottomMirrorView"));
        xzHideViewIfNeeded(xzIvarView(self, "_smallDeviceBottomAdMaskView"));
        xzHideViewIfNeeded(xzIvarView(self, "_bottomImageGaussianBlurView"));
        return;
    }
    %orig;
}
- (CGRect)p_playerContainerFrameByApplyingSmallDeviceBottomSpaceToBaseFrame:(CGRect)base
                                                                   hostView:(UIView *)host
                                                                      style:(NSUInteger)style {
    if (XZPref(XZKeyFullBleedVideo) && host && base.size.height < host.bounds.size.height - 20.0) {
        CGRect full = base;
        full.origin.y = 0.0;
        full.size.height = host.bounds.size.height;
        return full;
    }
    return %orig;
}
%end
%end

// ============================================================================
// 3. Video Player Containers & Lock-Free Vertical-Only TTPlayerView Math
// ============================================================================
%group XZPlayerBgView
%hook AWEPlayVideoPlayerControllerBackgroundView
- (void)didMoveToWindow {
    %orig;
    xzOnFeedPlayerContainerAttached((UIView *)self);
}
- (void)setFrame:(CGRect)frame {
    if ([NSThread isMainThread] && XZPref(XZKeyFullBleedVideo)) {
        UIView *v = (UIView *)self;
        CGSize screenSize = CGSizeZero;
        UIView *cellRoot = xzFindFeedCellRootOnMain(v, &screenSize);
        if (cellRoot && fabs(frame.size.width - screenSize.width) < 4.0
            && frame.size.height >= screenSize.height - 195.0
            && frame.size.height < screenSize.height - 4.0) {
            gNormalFeedH = frame.size.height;
            frame.origin.x = 0.0;
            frame.origin.y = 0.0;
            frame.size.height = screenSize.height;
        }
    }
    %orig(frame);
}
%end
%end

%group XZFeedPlayerContainer
%hook TTKFeedPlayerContainerView
- (void)didMoveToWindow {
    %orig;
    xzOnFeedPlayerContainerAttached((UIView *)self);
}
- (void)setFrame:(CGRect)frame {
    if ([NSThread isMainThread] && XZPref(XZKeyFullBleedVideo)) {
        UIView *v = (UIView *)self;
        CGSize screenSize = CGSizeZero;
        UIView *cellRoot = xzFindFeedCellRootOnMain(v, &screenSize);
        if (cellRoot && fabs(frame.size.width - screenSize.width) < 4.0
            && frame.size.height >= screenSize.height - 195.0
            && frame.size.height < screenSize.height - 4.0) {
            gNormalFeedH = frame.size.height;
            frame.origin.x = 0.0;
            frame.origin.y = 0.0;
            frame.size.height = screenSize.height;
        }
    }
    %orig(frame);
}
%end
%end

%group XZIESHostView
%hook IESVideoPlayerHostView
- (void)setPlayerView:(UIView *)pv {
    %orig(pv);
    if ([NSThread isMainThread] && gCachedFullBleedOn && pv) {
        UIView *cover = xzIvarView(self, "_coverImageView");
        if ([cover isKindOfClass:UIImageView.class] && ((UIImageView *)cover).image) {
            int verdict = xzAnalyzeImageVerticalVerdict(((UIImageView *)cover).image);
            if (verdict != -1) {
                xzSetPlayerMarkedNonVertical(pv, verdict == 0);
                if ([pv respondsToSelector:@selector(_updateVideoFrame)]) {
                    [pv _updateVideoFrame];
                }
            }
        }
    }
}
- (void)didMoveToSuperview {
    %orig;
    if ([NSThread isMainThread] && gCachedFullBleedOn) {
        UIView *v = (UIView *)self;
        CGRect f = xzRewriteChildPlayerFrameIfFullBleed(v, v.frame);
        if (!CGRectEqualToRect(f, v.frame)) v.frame = f;
    }
}
- (void)didMoveToWindow {
    %orig;
    if ([NSThread isMainThread] && gCachedFullBleedOn) {
        UIView *v = (UIView *)self;
        CGRect f = xzRewriteChildPlayerFrameIfFullBleed(v, v.frame);
        if (!CGRectEqualToRect(f, v.frame)) v.frame = f;
        UIView *cover = xzIvarView(v, "_coverImageView");
        if ([cover isKindOfClass:UIImageView.class] && fabs(v.bounds.size.height - gMainWinH) < 4.0) {
            xzConfigureCoverImageOnMain((UIImageView *)cover, v.bounds.size);
        }
    }
}
- (void)setFrame:(CGRect)frame {
    %orig(xzRewriteChildPlayerFrameIfFullBleed((UIView *)self, frame));
}
%end
%end

%group XZMediaContainerView
%hook TTKMediaPlayerContainerView
- (void)didMoveToSuperview {
    %orig;
    if ([NSThread isMainThread] && gCachedFullBleedOn) {
        UIView *v = (UIView *)self;
        CGRect f = xzRewriteChildPlayerFrameIfFullBleed(v, v.frame);
        if (!CGRectEqualToRect(f, v.frame)) v.frame = f;
    }
}
- (void)didMoveToWindow {
    %orig;
    if ([NSThread isMainThread] && gCachedFullBleedOn) {
        UIView *v = (UIView *)self;
        CGRect f = xzRewriteChildPlayerFrameIfFullBleed(v, v.frame);
        if (!CGRectEqualToRect(f, v.frame)) v.frame = f;
    }
}
- (void)setFrame:(CGRect)frame {
    %orig(xzRewriteChildPlayerFrameIfFullBleed((UIView *)self, frame));
}
%end
%end

%group XZEngineWrapperView
%hook TTVideoEnginePlayerViewWrapper
- (void)didMoveToSuperview {
    %orig;
    if ([NSThread isMainThread] && gCachedFullBleedOn) {
        UIView *v = (UIView *)self;
        CGRect f = xzRewriteChildPlayerFrameIfFullBleed(v, v.frame);
        if (!CGRectEqualToRect(f, v.frame)) v.frame = f;
    }
}
- (void)didMoveToWindow {
    %orig;
    if ([NSThread isMainThread] && gCachedFullBleedOn) {
        UIView *v = (UIView *)self;
        CGRect f = xzRewriteChildPlayerFrameIfFullBleed(v, v.frame);
        if (!CGRectEqualToRect(f, v.frame)) v.frame = f;
    }
}
- (void)setFrame:(CGRect)frame {
    %orig(xzRewriteChildPlayerFrameIfFullBleed((UIView *)self, frame));
}
%end
%end

%group XZTTPlayerView
%hook TTPlayerView
- (void)resetWhenGivebackToPool {
    xzSetPlayerMarkedNonVertical((UIView *)self, NO);
    %orig;
}
- (void)dealloc {
    xzSetPlayerMarkedNonVertical((UIView *)self, NO);
    %orig;
}
- (void)didMoveToSuperview {
    %orig;
    if ([NSThread isMainThread] && gCachedFullBleedOn) {
        UIView *v = (UIView *)self;
        CGRect f = xzRewriteChildPlayerFrameIfFullBleed(v, v.frame);
        if (!CGRectEqualToRect(f, v.frame)) v.frame = f;
    }
}
- (void)didMoveToWindow {
    %orig;
    if ([NSThread isMainThread] && gCachedFullBleedOn) {
        UIView *v = (UIView *)self;
        CGRect f = xzRewriteChildPlayerFrameIfFullBleed(v, v.frame);
        if (!CGRectEqualToRect(f, v.frame)) v.frame = f;
    }
}
- (void)setFrame:(CGRect)frame {
    %orig(xzRewriteChildPlayerFrameIfFullBleed((UIView *)self, frame));
}
// 100% LOCK-FREE PURE ARITHMETIC — called on TTPlayer's C++ decoder thread!
// Never touch UIKit properties, ObjC messages, or NSUserDefaults here.
- (CGRect)scaledRectFrom:(CGRect)bounds ratio:(double)ratio scaleType:(NSInteger)scaleType {
    if (gCachedFullBleedOn
        && gMainWinW >= 250.0 && gMainWinH >= 500.0
        && fabs(bounds.size.width - gMainWinW) < 4.0
        && fabs(bounds.size.height - gMainWinH) < 4.0
        && ratio > 0.05) {
        CGFloat rawAspect = 1.0 / (CGFloat)ratio;
        CGFloat screenAspect = bounds.size.height / bounds.size.width;
        BOOL fitsWithoutHeavyZoom = (rawAspect >= kXZFullscreenMinPortraitAspect)
            && (rawAspect >= screenAspect || (screenAspect / rawAspect) <= kXZMaxAllowedZoomRatio);
        uintptr_t selfPtr = (uintptr_t)(__bridge void *)self;
        BOOL isBlackBordered = xzIsPlayerMarkedNonVertical(selfPtr);
        if (!isBlackBordered && fitsWithoutHeavyZoom) {
            return xzVerticalExpandedFrame(rawAspect, bounds.size);
        }
        // Non-vertical, doesn't fit screen cleanly, OR plain-black-bordered video: DO NOT ZOOM!
        CGFloat normH = xzEffectiveNormalFeedHeight();
        if (normH >= 400.0) {
            CGRect normalBounds = CGRectMake(bounds.origin.x, bounds.origin.y, bounds.size.width, normH);
            return %orig(normalBounds, ratio, scaleType);
        }
    }
    return %orig;
}
%end
%end

%group XZCoverImageView
%hook TTKMediaCoverImageView
- (void)setFrame:(CGRect)frame {
    if ([NSThread isMainThread] && gCachedFullBleedOn) {
        UIImageView *iv = (UIImageView *)self;
        UIImage *img = iv.image;
        BOOL expand = YES;
        if (img && img.size.width > 1.0 && img.size.height > 1.0) {
            int verdict = xzAnalyzeImageVerticalVerdict(img);
            expand = (verdict == 1) || (verdict == -1 && (img.size.height / img.size.width) >= kXZFullscreenMinPortraitAspect);
        }
        if (expand) {
            frame = xzRewriteChildPlayerFrameIfFullBleed((UIView *)self, frame);
        }
    }
    %orig(frame);
}
- (void)setImage:(UIImage *)img {
    %orig(img);
    if ([NSThread isMainThread] && gCachedFullBleedOn && img.size.width > 1.0 && img.size.height > 1.0) {
        UIImageView *iv = (UIImageView *)self;
        if (iv.superview && fabs(iv.superview.bounds.size.height - gMainWinH) < 4.0) {
            xzConfigureCoverImageOnMain(iv, iv.superview.bounds.size);
        }
    }
}
%end
%end

// ============================================================================
// 4. Photo Mode Carousels — Vertical-Only + Plain Black Border Exclusion
// ============================================================================
@interface NSObject (XZPhotoLayoutResultSelectors)
- (CGSize)imageItemSize;
- (void)setImageContainerFrame:(CGRect)frame;
- (void)setImageFrame:(CGRect)frame;
- (void)setClearModeImageContainerFrame:(CGRect)frame;
- (void)setClearModeImageFrame:(CGRect)frame;
- (void)setImageContentMode:(NSInteger)mode;
- (void)setImageContainerCornerRadius:(double)radius;
@end

%group XZPhotoLayoutCalc
%hook TTKPhotoModeImageLayoutCalculator
- (void)calculateImageLayoutWithContext:(id)ctx inSuperViewFrame:(CGRect)superFrame {
    if ([NSThread isMainThread] && gCachedFullBleedOn
        && gMainWinW >= 250.0 && gMainWinH >= 500.0
        && fabs(superFrame.size.width - gMainWinW) < 4.0
        && superFrame.size.height >= gMainWinH - 195.0
        && superFrame.size.height <= gMainWinH + 2.0) {

        if (superFrame.size.height < gMainWinH - 20.0) {
            gNormalFeedH = superFrame.size.height;
        }

        // If pixel analysis detected plain black borders making this photo non-vertical, leave untouched!
        if ([objc_getAssociatedObject(self, kXZCalcBlackBorderedKey) boolValue]) {
            CGFloat normH = xzEffectiveNormalFeedHeight();
            CGRect normSuper = (normH >= 400.0)
                ? CGRectMake(superFrame.origin.x, superFrame.origin.y, superFrame.size.width, normH)
                : superFrame;
            %orig(ctx, normSuper);
            return;
        }

        // Run %orig once on normal superFrame first to read imageItemSize; ONLY expand if genuinely vertical!
        %orig(ctx, superFrame);
        id res = xzFastIvar(self, "result");
        if (res && [res respondsToSelector:@selector(imageItemSize)]) {
            CGSize itemSz = [res imageItemSize];
            if (itemSz.width > 1.0 && itemSz.height > 1.0) {
                CGFloat aspect = itemSz.height / itemSz.width;
                if (aspect >= kXZFullscreenMinPortraitAspect) {
                    CGRect fullSuper = CGRectMake(0.0, 0.0, superFrame.size.width, gMainWinH);
                    CGRect innerRect = CGRectMake(0.0, 0.0, fullSuper.size.width, fullSuper.size.height);
                    if ([res respondsToSelector:@selector(setImageContainerFrame:)]) {
                        [res setImageContainerFrame:fullSuper];
                    }
                    if ([res respondsToSelector:@selector(setImageFrame:)]) {
                        [res setImageFrame:innerRect];
                    }
                    if ([res respondsToSelector:@selector(setClearModeImageContainerFrame:)]) {
                        [res setClearModeImageContainerFrame:fullSuper];
                    }
                    if ([res respondsToSelector:@selector(setClearModeImageFrame:)]) {
                        [res setClearModeImageFrame:innerRect];
                    }
                    if ([res respondsToSelector:@selector(setImageContentMode:)]) {
                        [res setImageContentMode:(NSInteger)UIViewContentModeScaleAspectFill];
                    }
                    if ([res respondsToSelector:@selector(setImageContainerCornerRadius:)]) {
                        [res setImageContainerCornerRadius:0.0];
                    }
                    if (!gLoggedPhotoExpand) {
                        gLoggedPhotoExpand = YES;
                        XZLog(@"photo calculator vertical full-bleed (aspect=%.2f -> %.0fx%.0f)",
                              aspect, fullSuper.size.width, fullSuper.size.height);
                    }
                }
            }
        }
        return;
    }
    %orig(ctx, superFrame);
}
%end
%end

static void xzUnclipPhotoAlbumVCOnce(UIViewController *vc) {
    if (![NSThread isMainThread] || !vc || !vc.isViewLoaded) return;
    UIView *v = vc.view;
    if (!v || !v.window) return;
    xzRefreshCachedPrefsOnMain(v.window);
    if (!gCachedFullBleedOn) return;
    if (!xzFindFeedCellRootOnMain(v, NULL)) return;

    xzUnclipAncestorsOnceOnMain(v, v.window);
    if (v.clipsToBounds) { v.clipsToBounds = NO; v.layer.masksToBounds = NO; }
    UIView *col = xzIvarView(vc, "_collectionView");
    if (col && col.clipsToBounds) {
        col.clipsToBounds = NO;
        col.layer.masksToBounds = NO;
    }
}

%group XZPhotoAlbumVC
%hook AWEPlayPhotoAlbumViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    xzUnclipPhotoAlbumVCOnce((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    xzUnclipPhotoAlbumVCOnce((UIViewController *)self);
}
%end
%end

static void xzCheckPhotoCellBlackBorders(UIView *cell) {
    if (![NSThread isMainThread] || !cell || !gCachedFullBleedOn) return;
    id calc = xzFastIvar(cell, "_imageLayoutCalculator");
    UIView *ivView = xzIvarView(cell, "_imageView");
    if (!calc || ![ivView isKindOfClass:UIImageView.class]) return;
    UIImage *img = ((UIImageView *)ivView).image;
    if (!img || img.size.width < 2.0 || img.size.height < 2.0) return;

    int verdict = xzAnalyzeImageVerticalVerdict(img);
    BOOL nonVert = (verdict == 0);
    BOOL wasMarked = [objc_getAssociatedObject(calc, kXZCalcBlackBorderedKey) boolValue];
    if (nonVert != wasMarked) {
        objc_setAssociatedObject(calc, kXZCalcBlackBorderedKey, @(nonVert), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (nonVert && ![objc_getAssociatedObject(cell, kXZPhotoCellRecalcDoneKey) boolValue]) {
            objc_setAssociatedObject(cell, kXZPhotoCellRecalcDoneKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if ([cell respondsToSelector:@selector(refreshCell)]) {
                [cell refreshCell];
            }
        }
    }
}

static void xzPreparePhotoCellOnce(UIView *cell) {
    if (![NSThread isMainThread] || !cell || !XZPref(XZKeyFullBleedVideo)) return;
    xzHideLayerIfNeeded(xzIvarLayer(cell, "_gradientLayerForLinesOnFullScreenPhoto"));
    xzHideViewIfNeeded(xzIvarView(cell, "_belowGradientBackgroundView"));
    xzHideViewIfNeeded(xzIvarView(cell, "_blurViewForImageContainerOverlap"));
    if (cell.window) {
        xzRefreshCachedPrefsOnMain(cell.window);
        if (xzFindFeedCellRootOnMain(cell, NULL)) {
            if (cell.clipsToBounds) { cell.clipsToBounds = NO; cell.layer.masksToBounds = NO; }
            if ([cell isKindOfClass:UICollectionViewCell.class]) {
                UIView *cv = ((UICollectionViewCell *)cell).contentView;
                if (cv && cv.clipsToBounds) { cv.clipsToBounds = NO; cv.layer.masksToBounds = NO; }
            }
        }
    }
    xzCheckPhotoCellBlackBorders(cell);
}

%group XZPhotoAlbumCell
%hook AWEPlayPhotoAlbumViewCell
- (BOOL)shouldApplyNewRulesToAvoidContentForAllImage {
    return XZPref(XZKeyFullBleedVideo) ? NO : %orig;
}
- (void)prepareForReuse {
    objc_setAssociatedObject(self, kXZPhotoCellRecalcDoneKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    id calc = xzFastIvar(self, "_imageLayoutCalculator");
    if (calc) objc_setAssociatedObject(calc, kXZCalcBlackBorderedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
}
- (void)didMoveToWindow {
    %orig;
    xzPreparePhotoCellOnce((UIView *)self);
}
- (void)configWithImageModel:(id)model cellIndex:(NSInteger)idx {
    objc_setAssociatedObject(self, kXZPhotoCellRecalcDoneKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    id calc = xzFastIvar(self, "_imageLayoutCalculator");
    if (calc) objc_setAssociatedObject(calc, kXZCalcBlackBorderedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
    xzPreparePhotoCellOnce((UIView *)self);
}
- (void)p_notifyBackdropImageGeometryIfChanged {
    %orig;
    xzCheckPhotoCellBlackBorders((UIView *)self);
}
- (void)updateContentMode {
    %orig;
    xzCheckPhotoCellBlackBorders((UIView *)self);
}
- (CGRect)_imageViewLayoutFrame {
    CGRect orig = %orig;
    if ([NSThread isMainThread] && gCachedFullBleedOn && gMainWinW >= 250.0 && gMainWinH >= 500.0) {
        id calc = xzFastIvar(self, "_imageLayoutCalculator");
        if ([objc_getAssociatedObject(calc, kXZCalcBlackBorderedKey) boolValue]) {
            return orig;
        }
        UIView *cell = (UIView *)self;
        if (cell.bounds.size.width >= gMainWinW * 0.90 && orig.size.width > 20.0 && orig.size.height > 20.0) {
            CGFloat aspect = orig.size.height / orig.size.width;
            if (aspect >= kXZFullscreenMinPortraitAspect) {
                return xzVerticalExpandedFrame(aspect, CGSizeMake(gMainWinW, gMainWinH));
            }
        }
    }
    return orig;
}
%end
%end

%group XZRichPlayerBottom
%hook TTKRichContentPlayerViewController
- (BOOL)p_shouldReserveFriendsStoryBottomSpace {
    return XZPref(XZKeyFullBleedVideo) ? NO : %orig;
}
- (void)p_updatePhotoBottomBlur {
    if (XZPref(XZKeyFullBleedVideo)) {
        xzHideViewIfNeeded(xzIvarView(self, "_bottomFillView"));
        xzHideViewIfNeeded(xzIvarView(self, "_videoBottomPlaceholderView"));
        xzHideViewIfNeeded(xzIvarView(self, "_bottomBlurView"));
        xzHideViewIfNeeded(xzIvarView(self, "_bottomImageBlurView"));
        return;
    }
    %orig;
}
- (void)p_updateVideoBottomPlaceholder {
    if (XZPref(XZKeyFullBleedVideo)) return;
    %orig;
}
- (void)p_updateFriendsStoryBottomFill {
    if (XZPref(XZKeyFullBleedVideo)) return;
    %orig;
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (XZPref(XZKeyFullBleedVideo)) {
        xzHideViewIfNeeded(xzIvarView(self, "_bottomFillView"));
        xzHideViewIfNeeded(xzIvarView(self, "_videoBottomPlaceholderView"));
        xzHideViewIfNeeded(xzIvarView(self, "_bottomBlurView"));
        xzHideViewIfNeeded(xzIvarView(self, "_bottomImageBlurView"));
        xzUnclipPhotoAlbumVCOnce((UIViewController *)self);
    }
}
%end
%end

%group XZStoryBottomConfig
%hook TTKStoryConfigImpl
- (BOOL)enableLiquidGlassVideoBottomPlaceholder {
    return XZPref(XZKeyFullBleedVideo) ? NO : %orig;
}
- (BOOL)enableLiquidGlassImageBottomBlur {
    return XZPref(XZKeyFullBleedVideo) ? NO : %orig;
}
- (BOOL)shouldReserveLiquidGlassBottomSpaceForViewportWidth:(double)width pageContext:(id)ctx isLandscape:(BOOL)land {
    return XZPref(XZKeyFullBleedVideo) ? NO : %orig;
}
%end
%end

// ============================================================================
// 5. Profile / Favorites / Reposts Detail Video Feed ("Add comment..." Bottom Bar)
//    Unclips AWENewAwemeDetailTableView & TTKNewAwemeDetailTableWrapperView and clears
//    the opaque backdrop around the detail bottom "Add comment..." bar so vertical videos
//    and photos stretch all the way to the bottom behind the floating comment input pill!
// ============================================================================
static void xzMakeDetailBottomBarTransparent(id svc) {
    if (![NSThread isMainThread] || !svc || !XZPref(XZKeyFullBleedVideo)) return;
    UIView *bc = xzIvarView(svc, "_bottomContainerView");
    if (!bc) return;
    if (bc.backgroundColor && CGColorGetAlpha(bc.backgroundColor.CGColor) > 0.01) {
        bc.backgroundColor = UIColor.clearColor;
    }
    bc.opaque = NO;
    xzHideViewIfNeeded(xzIvarView(bc, "_coloredBackgroundView"));
    xzHideViewIfNeeded(xzIvarView(bc, "_separationView"));
    if (bc.superview && bc.superview.bounds.size.height <= 130.0) {
        if (bc.superview.backgroundColor && CGColorGetAlpha(bc.superview.backgroundColor.CGColor) > 0.01) {
            bc.superview.backgroundColor = UIColor.clearColor;
        }
    }
    for (UIView *sub in bc.subviews) {
        if (sub.hidden) continue;
        // Clear full-width outer comment bar frame while preserving the inner rounded Liquid Glass pill
        if (sub.bounds.size.width >= bc.bounds.size.width * 0.94 && sub.layer.cornerRadius < 6.0) {
            if (sub.backgroundColor && CGColorGetAlpha(sub.backgroundColor.CGColor) > 0.01) {
                sub.backgroundColor = UIColor.clearColor;
            }
            sub.opaque = NO;
            for (UIView *gsub in sub.subviews) {
                if (gsub.bounds.size.width >= sub.bounds.size.width * 0.94 && gsub.layer.cornerRadius < 6.0
                    && ![gsub isKindOfClass:UIVisualEffectView.class]) {
                    if (gsub.backgroundColor && CGColorGetAlpha(gsub.backgroundColor.CGColor) > 0.01) {
                        gsub.backgroundColor = UIColor.clearColor;
                    }
                    gsub.opaque = NO;
                }
            }
        }
    }
}

%group XZDetailTableUnclip
%hook AWENewAwemeDetailTableView
- (void)didMoveToWindow {
    %orig;
    UITableView *tv = (UITableView *)self;
    if (tv.window) {
        xzRefreshCachedPrefsOnMain(tv.window);
        if (gCachedFullBleedOn && tv.clipsToBounds) {
            tv.clipsToBounds = NO;
            tv.layer.masksToBounds = NO;
        }
    }
}
- (void)setClipsToBounds:(BOOL)clips {
    if ([NSThread isMainThread] && XZPref(XZKeyFullBleedVideo)) {
        %orig(NO);
        ((UIView *)self).layer.masksToBounds = NO;
        return;
    }
    %orig(clips);
}
%end
%end

%group XZDetailWrapperUnclip
%hook TTKNewAwemeDetailTableWrapperView
- (void)didMoveToWindow {
    %orig;
    UIView *v = (UIView *)self;
    if (v.window) {
        xzRefreshCachedPrefsOnMain(v.window);
        if (gCachedFullBleedOn && v.clipsToBounds) {
            v.clipsToBounds = NO;
            v.layer.masksToBounds = NO;
        }
    }
}
- (void)setClipsToBounds:(BOOL)clips {
    if ([NSThread isMainThread] && XZPref(XZKeyFullBleedVideo)) {
        %orig(NO);
        ((UIView *)self).layer.masksToBounds = NO;
        return;
    }
    %orig(clips);
}
%end
%end

%group XZDetailBottomBarService
%hook TTKFeedDetailBottomBarViewService
- (void)setupBottomViewIfNeed {
    %orig;
    xzMakeDetailBottomBarTransparent(self);
}
- (void)updateBottomLayout {
    %orig;
    xzMakeDetailBottomBarTransparent(self);
}
- (void)updateBottomLayoutWithSize:(CGSize)sz {
    %orig(sz);
    xzMakeDetailBottomBarTransparent(self);
}
- (void)containerDidLayoutSubviews:(id)arg {
    %orig(arg);
    xzMakeDetailBottomBarTransparent(self);
}
- (void)updateContainerViewWithData:(id)data {
    %orig(data);
    xzMakeDetailBottomBarTransparent(self);
}
%end
%end

%group XZDetailTableService
%hook TTKFeedDetailTableViewService
- (double)_cellHeight {
    double orig = %orig;
    if ([NSThread isMainThread] && gCachedFullBleedOn && gMainWinH >= 500.0 && orig >= gMainWinH - 210.0 && orig < gMainWinH - 2.0) {
        if (gNormalFeedH < 400.0) gNormalFeedH = orig;
        return gMainWinH;
    }
    return orig;
}
%end
%end

%group XZCommentPanelRestore
%hook TTKCommentPanelViewController
- (void)commentContainerDidAppearOnScreen {
    gCommentPanelActive = YES;
    %orig;
}
- (void)commentContainerDidDisappearOnScreen {
    gCommentPanelActive = NO;
    %orig;
    if ([NSThread isMainThread] && gCachedFullBleedOn) {
        xzRestorePlayerAfterCommentExit(nil);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!gCommentPanelActive) xzRestorePlayerAfterCommentExit(nil);
        });
    }
}
%end
%end

%ctor {
    gCachedFullBleedOn = XZPref(XZKeyFullBleedVideo);
    int count = 0;
    if (NSClassFromString(@"TTKPlayInteractionBackgroundView")) { %init(XZPlayInteractionBg); count++; }
    if (objc_getClass("_TtC19TikTokPhotoModeImpl35PhotoModeFoldVerticalBottomBlurView")) { %init(XZPhotoFoldBottomBlur); count++; }
    if (NSClassFromString(@"AWENewFeedTableView")) { %init(XZFeedTableUnclip); count++; }
    if (NSClassFromString(@"AWENewAwemeDetailTableView")) { %init(XZDetailTableUnclip); count++; }
    if (NSClassFromString(@"TTKNewAwemeDetailTableWrapperView")) { %init(XZDetailWrapperUnclip); count++; }
    if (NSClassFromString(@"TTKFeedDetailBottomBarViewService")) { %init(XZDetailBottomBarService); count++; }
    if (NSClassFromString(@"TTKFeedDetailTableViewService")) { %init(XZDetailTableService); count++; }
    if (NSClassFromString(@"TTKCommentPanelViewController")) { %init(XZCommentPanelRestore); count++; }
    if (NSClassFromString(@"TTKFeedInteractionPlayerContainerElement")) { %init(XZFeedPlayerBottom); count++; }
    if (NSClassFromString(@"AWEPlayVideoPlayerControllerBackgroundView")) { %init(XZPlayerBgView); count++; }
    if (NSClassFromString(@"TTKFeedPlayerContainerView")) { %init(XZFeedPlayerContainer); count++; }
    if (NSClassFromString(@"IESVideoPlayerHostView")) { %init(XZIESHostView); count++; }
    if (NSClassFromString(@"TTKMediaPlayerContainerView")) { %init(XZMediaContainerView); count++; }
    if (NSClassFromString(@"TTVideoEnginePlayerViewWrapper")) { %init(XZEngineWrapperView); count++; }
    if (NSClassFromString(@"TTPlayerView")) { %init(XZTTPlayerView); count++; }
    if (NSClassFromString(@"TTKMediaCoverImageView")) { %init(XZCoverImageView); count++; }
    if (NSClassFromString(@"TTKPhotoModeImageLayoutCalculator")) { %init(XZPhotoLayoutCalc); count++; }
    if (NSClassFromString(@"AWEPlayPhotoAlbumViewController")) { %init(XZPhotoAlbumVC); count++; }
    if (NSClassFromString(@"AWEPlayPhotoAlbumViewCell")) { %init(XZPhotoAlbumCell); count++; }
    if (NSClassFromString(@"TTKRichContentPlayerViewController")) { %init(XZRichPlayerBottom); count++; }
    if (NSClassFromString(@"TTKStoryConfigImpl")) { %init(XZStoryBottomConfig); count++; }
    XZLog(@"full-bleed video hooks installed: %d (enabled=%d)", count, gCachedFullBleedOn);
}
