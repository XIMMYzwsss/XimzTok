#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import "XZPrefs.h"
#import "XZLog.h"

// Zero-Hang, Thread-Safe Full-Screen Video & Swipeable Photo-Carousel Layout (TikTok 48.3.0):
//   - ZERO `layoutSubviews` or `viewDidLayoutSubviews` hooks anywhere in this file — completely
//     immune to iOS 26/27 Swift ObservationTracking layout loops.
//   - ZERO UIKit / ObjC calls inside `-[TTPlayerView scaledRectFrom:ratio:scaleType:]` — TTPlayer
//     invokes this on its C++ decoder thread while scrolling, so touching UIView/CALayer/KVO on
//     that thread previously deadlocked `NSKeyValueObservationInfoLock` on Thread 0 while audio
//     kept playing in the background. Now 100% pure lock-free floating-point math!
//   - Intercepts container frames at `-setFrame:` (main thread only, before `%orig`) and hooks
//     `TTKPhotoModeImageLayoutCalculator` directly so both videos and photos lay out in 1 pass:
//       * Portrait media (height/width >= 1.45, e.g. 9:16, 2:3): uniform AspectFill (0..winH), centered.
//       * Smaller aspect ratios (< 1.45, e.g. 4:5, 3:4, 1:1, 16:9): unresized AspectFit, centered in (0..winH).

static const CGFloat kXZFullscreenMinPortraitAspect = 1.45;
static BOOL gCachedFullBleedOn;
static CGFloat gMainWinW;
static CGFloat gMainWinH;
static BOOL gLoggedVideoExpand;
static BOOL gLoggedPhotoExpand;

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

// Pure C math — NO ObjC calls, NO UIKit access, 100% safe on any thread!
static CGRect xzTargetMediaFrameForAspect(CGFloat aspect, CGSize screenSize) {
    CGFloat W = screenSize.width;
    CGFloat H = screenSize.height;
    if (!isfinite(aspect) || aspect <= 0.05 || W < 100.0 || H < 100.0) {
        return CGRectMake(0.0, 0.0, W, H);
    }
    if (aspect >= kXZFullscreenMinPortraitAspect) {
        CGFloat baseW = W;
        CGFloat baseH = W * aspect;
        CGFloat scale = MAX(W / baseW, H / baseH);
        CGFloat newW = ceil(baseW * scale);
        CGFloat newH = ceil(baseH * scale);
        return CGRectMake(floor((W - newW) * 0.5),
                          floor((H - newH) * 0.5),
                          newW,
                          newH);
    } else {
        CGFloat fitW = W;
        CGFloat fitH = round(W * aspect);
        if (fitH > H) {
            fitH = H;
            fitW = round(H / aspect);
        }
        return CGRectMake(floor((W - fitW) * 0.5),
                          floor((H - fitH) * 0.5),
                          fitW,
                          fitH);
    }
}

// Main-thread only: check if `view` is inside a main feed table cell (height = winH - tabBarGap).
static UIView *xzFindFeedCellRootOnMain(UIView *view, CGSize *outScreenSize) {
    if (![NSThread isMainThread] || !view || !view.window) return nil;
    UIWindow *win = view.window;
    xzRefreshCachedPrefsOnMain(win);
    CGSize ws = win.bounds.size;
    if (ws.height < 500.0 || ws.width < 250.0) return nil;

    UIView *feedTableCell = nil;
    UIView *cellHeightHost = nil;
    for (UIView *w = view.superview; w && w != win; w = w.superview) {
        if ([w isKindOfClass:UITableViewCell.class]) {
            CGSize ts = w.bounds.size;
            if (ts.width >= ws.width * 0.90 && ts.height >= ws.height - 150.0 && ts.height <= ws.height + 2.0) {
                feedTableCell = w;
                break;
            }
            return nil;
        }
        CGSize bs = w.bounds.size;
        if (!cellHeightHost && bs.width >= ws.width * 0.90 && bs.height >= ws.height - 150.0 && bs.height < ws.height - 10.0) {
            cellHeightHost = w;
        }
    }
    if (!feedTableCell) return nil;
    if (outScreenSize) *outScreenSize = CGSizeMake(feedTableCell.bounds.size.width, ws.height);
    return cellHeightHost ?: feedTableCell;
}

static int xzUnclipAncestorsOnceOnMain(UIView *startView, UIWindow *win) {
    if (![NSThread isMainThread] || !startView || !win) return 0;
    int unclipped = 0;
    for (UIView *w = startView; w && w != win; w = w.superview) {
        if ([w isKindOfClass:UITabBar.class]) continue;
        NSString *wn = NSStringFromClass(w.class);
        if ([wn containsString:@"TabBar"]) continue;
        if ([w isKindOfClass:UITableViewCell.class]) {
            if (w.clipsToBounds) { w.clipsToBounds = NO; w.layer.masksToBounds = NO; unclipped++; }
            UIView *cv = ((UITableViewCell *)w).contentView;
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

static void xzConfigureCoverImageOnMain(UIImageView *cover, CGSize screenSize) {
    if (![NSThread isMainThread] || ![cover isKindOfClass:UIImageView.class]) return;
    UIImage *img = cover.image;
    UIViewContentMode wantMode = UIViewContentModeScaleAspectFill;
    if (img && img.size.width > 1.0 && img.size.height > 1.0) {
        CGFloat aspect = img.size.height / img.size.width;
        wantMode = (aspect >= kXZFullscreenMinPortraitAspect)
            ? UIViewContentModeScaleAspectFill
            : UIViewContentModeScaleAspectFit;
    }
    if (cover.contentMode != wantMode) cover.contentMode = wantMode;
    if (!cover.clipsToBounds) cover.clipsToBounds = YES;
    CGRect full = CGRectMake(0.0, 0.0, screenSize.width, screenSize.height);
    if (fabs(cover.frame.size.height - full.size.height) > 0.5
        || fabs(cover.frame.size.width - full.size.width) > 0.5
        || fabs(cover.frame.origin.y) > 0.5) {
        cover.frame = full;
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
            XZLog(@"full-bleed attached %@ -> %.0fx%.0f (gap=+%.0f unclipped=%d)",
                  NSStringFromClass(containerView.class), full.size.width, full.size.height, gap, unclipped);
        }
    }
}

// Intercept child player wrapper frames when their superview is already expanded to gMainWinH (926)
// while TikTok tries to size them for the old 843pt cell height — main thread only!
static CGRect xzRewriteChildPlayerFrameIfFullBleed(UIView *v, CGRect frame) {
    if (![NSThread isMainThread] || !gCachedFullBleedOn || gMainWinH < 500.0 || !v) return frame;
    UIView *sup = v.superview;
    if (!sup) return frame;
    CGSize ss = sup.bounds.size;
    if (fabs(ss.width - gMainWinW) < 4.0
        && fabs(ss.height - gMainWinH) < 4.0
        && fabs(frame.size.width - gMainWinW) < 4.0
        && frame.size.height >= gMainWinH - 150.0
        && frame.size.height < gMainWinH - 4.0) {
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
// 2. Feed Table & Small-Device Bottom Space Overrides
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

%group XZFeedPlayerBottom
%hook TTKFeedInteractionPlayerContainerElement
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
// 3. Video Player Containers & Lock-Free TTPlayerView Math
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
            && frame.size.height >= screenSize.height - 150.0
            && frame.size.height < screenSize.height - 4.0) {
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
            && frame.size.height >= screenSize.height - 150.0
            && frame.size.height < screenSize.height - 4.0) {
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
// Never touch `self`, UIKit properties, ObjC messages, or NSUserDefaults here.
- (CGRect)scaledRectFrom:(CGRect)bounds ratio:(double)ratio scaleType:(NSInteger)scaleType {
    if (gCachedFullBleedOn
        && gMainWinW >= 250.0 && gMainWinH >= 500.0
        && fabs(bounds.size.width - gMainWinW) < 4.0
        && fabs(bounds.size.height - gMainWinH) < 4.0
        && ratio > 0.05) {
        CGFloat aspect = 1.0 / (CGFloat)ratio;
        return xzTargetMediaFrameForAspect(aspect, bounds.size);
    }
    return %orig;
}
%end
%end

%group XZCoverImageView
%hook TTKMediaCoverImageView
- (void)setFrame:(CGRect)frame {
    if ([NSThread isMainThread] && gCachedFullBleedOn) {
        frame = xzRewriteChildPlayerFrameIfFullBleed((UIView *)self, frame);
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
// 4. Photo Mode Carousels — Native Calculator Override (Zero layoutSubviews!)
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
        && superFrame.size.height >= gMainWinH - 150.0
        && superFrame.size.height <= gMainWinH + 2.0) {
        CGRect fullSuper = CGRectMake(0.0, 0.0, superFrame.size.width, gMainWinH);
        %orig(ctx, fullSuper);

        id res = xzFastIvar(self, "result");
        if (res && [res respondsToSelector:@selector(imageItemSize)]) {
            CGSize itemSz = [res imageItemSize];
            if (itemSz.width > 1.0 && itemSz.height > 1.0) {
                CGFloat aspect = itemSz.height / itemSz.width;
                CGRect containerRect = (aspect >= kXZFullscreenMinPortraitAspect)
                    ? fullSuper
                    : xzTargetMediaFrameForAspect(aspect, fullSuper.size);
                CGRect innerRect = CGRectMake(0.0, 0.0, containerRect.size.width, containerRect.size.height);
                NSInteger mode = (aspect >= kXZFullscreenMinPortraitAspect)
                    ? (NSInteger)UIViewContentModeScaleAspectFill
                    : (NSInteger)UIViewContentModeScaleAspectFit;

                if ([res respondsToSelector:@selector(setImageContainerFrame:)]) {
                    [res setImageContainerFrame:containerRect];
                }
                if ([res respondsToSelector:@selector(setImageFrame:)]) {
                    [res setImageFrame:innerRect];
                }
                if ([res respondsToSelector:@selector(setClearModeImageContainerFrame:)]) {
                    [res setClearModeImageContainerFrame:containerRect];
                }
                if ([res respondsToSelector:@selector(setClearModeImageFrame:)]) {
                    [res setClearModeImageFrame:innerRect];
                }
                if ([res respondsToSelector:@selector(setImageContentMode:)]) {
                    [res setImageContentMode:mode];
                }
                if (aspect >= kXZFullscreenMinPortraitAspect
                    && [res respondsToSelector:@selector(setImageContainerCornerRadius:)]) {
                    [res setImageContainerCornerRadius:0.0];
                }
                if (!gLoggedPhotoExpand) {
                    gLoggedPhotoExpand = YES;
                    XZLog(@"photo calculator full-bleed (aspect=%.2f -> %.0fx%.0f)",
                          aspect, containerRect.size.width, containerRect.size.height);
                }
            }
        }
        return;
    }
    %orig(ctx, superFrame);
}
- (CGRect)calculateImageContainerFrameInSuperViewFrame:(CGRect)superFrame {
    if ([NSThread isMainThread] && gCachedFullBleedOn
        && gMainWinW >= 250.0 && gMainWinH >= 500.0
        && fabs(superFrame.size.width - gMainWinW) < 4.0
        && superFrame.size.height >= gMainWinH - 150.0
        && superFrame.size.height < gMainWinH - 4.0) {
        superFrame.size.height = gMainWinH;
    }
    return %orig(superFrame);
}
- (CGRect)calculateImageViewFrameInSuperViewFrame:(CGRect)superFrame {
    if ([NSThread isMainThread] && gCachedFullBleedOn
        && gMainWinW >= 250.0 && gMainWinH >= 500.0
        && fabs(superFrame.size.width - gMainWinW) < 4.0
        && superFrame.size.height >= gMainWinH - 150.0
        && superFrame.size.height < gMainWinH - 4.0) {
        superFrame.size.height = gMainWinH;
    }
    return %orig(superFrame);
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
}

%group XZPhotoAlbumCell
%hook AWEPlayPhotoAlbumViewCell
- (BOOL)shouldApplyNewRulesToAvoidContentForAllImage {
    return XZPref(XZKeyFullBleedVideo) ? NO : %orig;
}
- (void)didMoveToWindow {
    %orig;
    xzPreparePhotoCellOnce((UIView *)self);
}
- (void)configWithImageModel:(id)model cellIndex:(NSInteger)idx {
    %orig;
    xzPreparePhotoCellOnce((UIView *)self);
}
- (CGRect)_imageViewLayoutFrame {
    CGRect orig = %orig;
    if ([NSThread isMainThread] && gCachedFullBleedOn && gMainWinW >= 250.0 && gMainWinH >= 500.0) {
        UIView *cell = (UIView *)self;
        if (cell.bounds.size.width >= gMainWinW * 0.90 && orig.size.width > 20.0 && orig.size.height > 20.0) {
            CGFloat aspect = orig.size.height / orig.size.width;
            return xzTargetMediaFrameForAspect(aspect, CGSizeMake(gMainWinW, gMainWinH));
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

%ctor {
    gCachedFullBleedOn = XZPref(XZKeyFullBleedVideo);
    int count = 0;
    if (NSClassFromString(@"TTKPlayInteractionBackgroundView")) { %init(XZPlayInteractionBg); count++; }
    if (objc_getClass("_TtC19TikTokPhotoModeImpl35PhotoModeFoldVerticalBottomBlurView")) { %init(XZPhotoFoldBottomBlur); count++; }
    if (NSClassFromString(@"AWENewFeedTableView")) { %init(XZFeedTableUnclip); count++; }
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
