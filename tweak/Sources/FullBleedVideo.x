#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>
#import "XZPrefs.h"
#import "XZLog.h"

// Full-screen video & instant swipeable photo-carousel expansion for TikTok 48.3.0:
//   - Eliminates the black bottom gradient via TTKPlayInteractionBackgroundView._disablesBottomGradient
//     (_bottomLayer / _midLayer / _fullscreenNewView) and PhotoModeFoldVerticalBottomBlurView.
//   - AspectFill-scales 9:16 (428x761) and all portrait videos to full 428x926 so they are NEVER
//     pulled down with a black bar at the top.
//   - Pre-expands AWEPlayPhotoAlbumViewController during cell preload and syncs active cell clipping
//     on every AWENewFeedTableView scroll tick for 0.000s instant photo full-screen!
//   - Strictly guards all UIKit property writes inside layoutSubviews to avoid iOS 26+
//     ObservationTracking layout loops.

static BOOL gExpandingVideo;
static BOOL gLoggedVideoExpand;
static BOOL gLoggedPhotoExpand;

static UIView *xzIvarView(id obj, NSString *name) {
    if (!obj || !name) return nil;
    @try {
        id v = [obj valueForKey:name];
        if ([v isKindOfClass:UIView.class]) return (UIView *)v;
    } @catch (__unused NSException *ex) {
    }
    return nil;
}

static CALayer *xzIvarLayer(id obj, NSString *name) {
    if (!obj || !name) return nil;
    @try {
        id v = [obj valueForKey:name];
        if ([v isKindOfClass:CALayer.class]) return (CALayer *)v;
    } @catch (__unused NSException *ex) {
    }
    return nil;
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

static BOOL xzHasInteractiveOrTextContent(UIView *view, NSInteger depth) {
    if (!view || depth > 3) return NO;
    if ([view isKindOfClass:UIControl.class]
        || [view isKindOfClass:UILabel.class]
        || [view isKindOfClass:UITextView.class]
        || [view isKindOfClass:UIScrollView.class]) {
        return YES;
    }
    for (UIView *sub in view.subviews) {
        if (!sub.hidden && sub.alpha > 0.01 && xzHasInteractiveOrTextContent(sub, depth + 1)) {
            return YES;
        }
    }
    return NO;
}

static void xzHideBottomGradientsRecursive(UIView *node, UIView *cellRoot, CGSize cellSize, NSInteger depth) {
    if (!node || !cellRoot || depth > 3 || cellSize.width < 200.0 || cellSize.height < 400.0) return;
    for (UIView *sub in node.subviews) {
        if (sub.hidden) continue;
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"VideoPlayer"]
            || [cls containsString:@"PhotoAlbum"]
            || [cls containsString:@"MediaPlayer"]
            || [cls hasPrefix:@"XZ"]) {
            continue;
        }

        if ([cls isEqualToString:@"TTKPlayInteractionBackgroundView"]
            || [cls containsString:@"PhotoModeFoldVerticalBottomBlurView"]
            || [cls containsString:@"SmallDeviceBottom"]
            || [cls containsString:@"VideoBottomPlaceholder"]
            || [cls containsString:@"BottomImageBlur"]) {
            if ([cls isEqualToString:@"TTKPlayInteractionBackgroundView"]) {
                for (NSString *ln in @[@"_bottomLayer", @"_midLayer", @"_fullScreenLayer", @"_clearModeBottomLayer", @"_fullScreenNewViewLayer"]) {
                    xzHideLayerIfNeeded(xzIvarLayer(sub, ln));
                }
                xzHideViewIfNeeded(xzIvarView(sub, @"_fullscreenNewView"));
            } else {
                xzHideViewIfNeeded(sub);
            }
            continue;
        }

        CGRect inCell = [sub convertRect:sub.bounds toView:cellRoot];
        BOOL spansWidth = inCell.size.width >= cellSize.width * 0.85;
        BOOL sitsAtBottom = (inCell.origin.y > cellSize.height * 0.30)
            && (CGRectGetMaxY(inCell) >= cellSize.height - 24.0)
            && (inCell.size.height >= 20.0 && inCell.size.height <= cellSize.height * 0.70);

        if (spansWidth && sitsAtBottom && !xzHasInteractiveOrTextContent(sub, 0)) {
            BOOL isGradOrShadow = [cls isEqualToString:@"AWEGradientView"]
                || [cls containsString:@"BottomBlur"]
                || [cls containsString:@"BottomGradient"]
                || [cls containsString:@"Shadow"]
                || [sub.layer isKindOfClass:CAGradientLayer.class];
            if (!isGradOrShadow) {
                for (CALayer *ly in sub.layer.sublayers) {
                    if ([ly isKindOfClass:CAGradientLayer.class] || [NSStringFromClass(ly.class) containsString:@"ShadingLayer"]) {
                        isGradOrShadow = YES;
                        break;
                    }
                }
            }
            if (isGradOrShadow) {
                xzHideViewIfNeeded(sub);
                continue;
            }
        }

        if (spansWidth && CGRectGetMaxY(inCell) >= cellSize.height - 12.0) {
            for (CALayer *ly in sub.layer.sublayers) {
                if ([ly isKindOfClass:CAGradientLayer.class] || [NSStringFromClass(ly.class) containsString:@"ShadingLayer"]) {
                    CGRect lf = [sub.layer convertRect:ly.frame toLayer:cellRoot.layer];
                    if (lf.size.width >= cellSize.width * 0.85
                        && lf.origin.y > cellSize.height * 0.30
                        && CGRectGetMaxY(lf) >= cellSize.height - 24.0) {
                        xzHideLayerIfNeeded(ly);
                    }
                }
            }
        }

        xzHideBottomGradientsRecursive(sub, cellRoot, cellSize, depth + 1);
    }
}

static int xzUnclipContainersAboveTable(UIView *startView, UIWindow *win, BOOL isActiveCell) {
    int unclipped = 0;
    for (UIView *w = startView; w && w != win; w = w.superview) {
        NSString *wn = NSStringFromClass(w.class);
        if ([w isKindOfClass:UITabBar.class] || [wn containsString:@"TabBar"]) continue;
        if ([w isKindOfClass:UITableViewCell.class]) {
            if (isActiveCell) {
                if (w.clipsToBounds) { w.clipsToBounds = NO; w.layer.masksToBounds = NO; unclipped++; }
                if (w.layer.zPosition != 10.0) w.layer.zPosition = 10.0;
                UIView *cv = ((UITableViewCell *)w).contentView;
                if (cv && cv.clipsToBounds) { cv.clipsToBounds = NO; cv.layer.masksToBounds = NO; }
            } else {
                // Keep preloaded offscreen cells clipped & below active cell until scrolled onto screen!
                if (!w.clipsToBounds) { w.clipsToBounds = YES; w.layer.masksToBounds = YES; }
                if (w.layer.zPosition != 0.0) w.layer.zPosition = 0.0;
            }
            continue;
        }
        // Only unclip the table view and upper containers, or cell-internal wrappers of an active cell
        BOOL aboveOrIsTable = [w isKindOfClass:UITableView.class] || [w isKindOfClass:UIScrollView.class];
        if (isActiveCell || aboveOrIsTable) {
            if (w.clipsToBounds) {
                w.clipsToBounds = NO;
                w.layer.masksToBounds = NO;
                unclipped++;
            }
        }
    }
    return unclipped;
}

static void xzScaleInnerVideoFrameToFill(UIView *videoView, CGSize targetSize, CGFloat origCellHeight) {
    if (!videoView || targetSize.width < 100.0 || targetSize.height < 100.0) return;
    CGRect vf = videoView.frame;
    if (vf.size.width < 80.0 || vf.size.height < 80.0) return;

    // ANY portrait/vertical video (e.g. 9:16 = 428x761, 4:5, etc. where height > width * 1.08):
    // True AspectFill to targetSize (428x926) from y=0 to y=926 — eliminates the black bar at the top!
    if (vf.size.height > vf.size.width * 1.08) {
        CGFloat scale = MAX(targetSize.width / vf.size.width, targetSize.height / vf.size.height);
        CGFloat newW = ceil(vf.size.width * scale);
        CGFloat newH = ceil(vf.size.height * scale);
        CGRect desired = CGRectMake(floor((targetSize.width - newW) * 0.5),
                                    floor((targetSize.height - newH) * 0.5),
                                    newW, newH);
        if (fabs(vf.origin.x - desired.origin.x) > 0.5
            || fabs(vf.origin.y - desired.origin.y) > 0.5
            || fabs(vf.size.width - desired.size.width) > 0.5
            || fabs(vf.size.height - desired.size.height) > 0.5) {
            videoView.frame = desired;
        }
    } else if (origCellHeight > 400.0 && origCellHeight < targetSize.height - 10.0) {
        // Horizontal 16:9 / square 1:1 video: keep centered in the original visible viewport
        // (y = origCellHeight * 0.5) so expanding bgView to 926 doesn't pull it downward!
        CGFloat desiredY = floor((origCellHeight - vf.size.height) * 0.5);
        if (desiredY >= 0.0 && fabs(vf.origin.y - desiredY) > 1.0 && fabs(CGRectGetMidY(vf) - targetSize.height * 0.5) < 8.0) {
            CGRect fixed = vf;
            fixed.origin.y = desiredY;
            videoView.frame = fixed;
        }
    }

    CGRect curBounds = videoView.bounds;
    for (CALayer *sub in videoView.layer.sublayers) {
        if (sub.bounds.size.width >= 80.0 && !CGSizeEqualToSize(sub.frame.size, curBounds.size)) {
            if (fabs(sub.bounds.size.width - vf.size.width) < 2.0 && fabs(sub.bounds.size.height - vf.size.height) < 2.0) {
                sub.frame = curBounds;
            }
        }
    }
}

static void xzSyncHostAndMediaViews(UIView *root, CGSize targetSize, CGFloat origCellHeight) {
    if (!root) return;
    for (UIView *sub in root.subviews) {
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls isEqualToString:@"IESVideoPlayerHostView"]
            || [cls isEqualToString:@"TTKMediaPlayerContainerView"]) {
            if (!CGRectEqualToRect(sub.frame, root.bounds)) {
                sub.frame = root.bounds;
            }
            UIView *cover = xzIvarView(sub, @"_coverImageView");
            if (cover && cover.bounds.size.height > cover.bounds.size.width * 1.08) {
                if (cover.contentMode != UIViewContentModeScaleAspectFill) {
                    cover.contentMode = UIViewContentModeScaleAspectFill;
                }
                if (!cover.clipsToBounds) cover.clipsToBounds = YES;
                if (!CGRectEqualToRect(cover.frame, sub.bounds)) cover.frame = sub.bounds;
            }
            UIView *pView = xzIvarView(sub, @"_p_videoPlayerView") ?: xzIvarView(sub, @"_playerView");
            if (pView) {
                if ([NSStringFromClass(pView.class) isEqualToString:@"TTKMediaPlayerContainerView"]) {
                    if (!CGRectEqualToRect(pView.frame, sub.bounds)) pView.frame = sub.bounds;
                    UIView *inner = xzIvarView(pView, @"_p_videoPlayerView");
                    if (inner) xzScaleInnerVideoFrameToFill(inner, targetSize, origCellHeight);
                } else {
                    xzScaleInnerVideoFrameToFill(pView, targetSize, origCellHeight);
                }
            }
            xzSyncHostAndMediaViews(sub, targetSize, origCellHeight);
        }
    }
}

static void xzExpandFeedPlayerBackground(UIView *bgView) {
    if (gExpandingVideo || !XZPref(XZKeyFullBleedVideo) || !bgView || !bgView.window || !bgView.superview) return;
    UIWindow *win = bgView.window;
    CGSize ws = win.bounds.size;
    if (ws.height < 500.0 || ws.width < 250.0) return;

    UIView *cellRoot = bgView.superview;
    CGSize cs = cellRoot.bounds.size;
    if (cs.width < ws.width * 0.90 || cs.height < ws.height - 160.0) return;

    CGFloat realGap = ws.height - cs.height;
    xzHideBottomGradientsRecursive(cellRoot, cellRoot, cs, 0);
    if (realGap <= 10.0 || realGap > 140.0) return;

    CGRect cellInWin = [cellRoot convertRect:cellRoot.bounds toView:win];
    BOOL isActiveOnScreen = (cellInWin.origin.y > -ws.height * 0.45 && cellInWin.origin.y < ws.height * 0.45);

    gExpandingVideo = YES;
    @try {
        int unclipped = xzUnclipContainersAboveTable(cellRoot, win, isActiveOnScreen);
        CGRect targetFrame = CGRectMake(0.0, 0.0, cs.width, ws.height);
        if (fabs(bgView.frame.size.height - targetFrame.size.height) > 0.5
            || fabs(bgView.frame.origin.y) > 0.5) {
            bgView.frame = targetFrame;
        }
        if (!bgView.clipsToBounds) bgView.clipsToBounds = YES;
        xzSyncHostAndMediaViews(bgView, targetFrame.size, cs.height);

        if (!gLoggedVideoExpand && isActiveOnScreen) {
            gLoggedVideoExpand = YES;
            XZLog(@"full-bleed expanded %@ -> %.0fx%.0f (gap=+%.0f unclipped=%d)",
                  NSStringFromClass(bgView.class), targetFrame.size.width, targetFrame.size.height, realGap, unclipped);
        }
    } @finally {
        gExpandingVideo = NO;
    }
}

// Pre-expand swipeable Photo / Image carousel posts EVEN during preload so frame 0 is already full-screen!
static void xzExpandPhotoAlbumVC(UIViewController *vc) {
    if (gExpandingVideo || !XZPref(XZKeyFullBleedVideo) || !vc || !vc.isViewLoaded) return;
    UIView *v = vc.view;
    if (!v || !v.window || !v.superview) return;
    UIWindow *win = v.window;
    CGSize ws = win.bounds.size;
    if (ws.height < 500.0 || ws.width < 250.0) return;

    UIView *host = v.superview;
    if (host.bounds.size.width < ws.width * 0.90 || host.bounds.size.height < ws.height - 160.0) return;

    CGRect hostInWin = [host convertRect:host.bounds toView:win];
    BOOL isActiveOnScreen = (hostInWin.origin.y > -ws.height * 0.45 && hostInWin.origin.y < ws.height * 0.45);

    for (UIView *walk = host; walk && walk != win; walk = walk.superview) {
        if (walk.bounds.size.height >= ws.height - 140.0 && walk.bounds.size.height < ws.height - 10.0) {
            xzHideBottomGradientsRecursive(walk, walk, walk.bounds.size, 0);
        }
    }

    gExpandingVideo = YES;
    @try {
        xzUnclipContainersAboveTable(host, win, isActiveOnScreen);
        CGRect target = CGRectMake(0.0, 0.0, host.bounds.size.width, ws.height);
        if (fabs(v.frame.size.height - target.size.height) > 0.5 || fabs(v.frame.origin.y) > 0.5) {
            v.frame = target;
        }
        if (!v.clipsToBounds) v.clipsToBounds = YES;

        UIView *col = xzIvarView(vc, @"_collectionView");
        if (col && (fabs(col.frame.size.height - target.size.height) > 0.5 || fabs(col.frame.origin.y) > 0.5)) {
            col.frame = v.bounds;
        }

        if (!gLoggedPhotoExpand && isActiveOnScreen) {
            gLoggedPhotoExpand = YES;
            XZLog(@"full-bleed expanded photo carousel %@ -> %.0fx%.0f",
                  NSStringFromClass(vc.class), target.size.width, target.size.height);
        }
    } @finally {
        gExpandingVideo = NO;
    }
}

static void xzStretchPhotoCellMediaRecursive(UIView *node, CGSize targetSize, NSInteger depth) {
    if (!node || depth > 4) return;
    for (UIView *sub in node.subviews) {
        if (sub.hidden) continue;
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"BottomBlur"]
            || [cls containsString:@"PhotoModeFoldVerticalBottomBlurView"]
            || ([cls containsString:@"Overlap"] && [sub isKindOfClass:UIVisualEffectView.class])) {
            xzHideViewIfNeeded(sub);
            continue;
        }
        if ([sub isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)sub;
            CGRect f = iv.frame;
            // Portrait photo (height > width * 1.08): true AspectFill from y=0 to y=926
            if (f.size.width >= 100.0 && f.size.height > f.size.width * 1.08 && f.size.height < targetSize.height - 2.0) {
                if (iv.contentMode != UIViewContentModeScaleAspectFill) {
                    iv.contentMode = UIViewContentModeScaleAspectFill;
                }
                if (!iv.clipsToBounds) iv.clipsToBounds = YES;
                CGRect desired = CGRectMake(0.0, 0.0, targetSize.width, targetSize.height);
                if (!CGRectEqualToRect(f, desired)) iv.frame = desired;
            }
        } else if ([sub isKindOfClass:UIScrollView.class] || [cls containsString:@"ImageContainer"]) {
            CGRect f = sub.frame;
            if (f.size.height >= targetSize.height - 160.0 && f.size.height < targetSize.height - 2.0) {
                sub.frame = CGRectMake(f.origin.x, 0.0, f.size.width, targetSize.height);
            }
        }
        xzStretchPhotoCellMediaRecursive(sub, targetSize, depth + 1);
    }
}

// Direct hook on TTKPlayInteractionBackgroundView — the ACTUAL black bottom gradient layer host in TikTok 48.3.0!
static void xzSuppressInteractionBgBottomGradient(id bgObj) {
    if (!bgObj || !XZPref(XZKeyFullBleedVideo)) return;
    for (NSString *ln in @[@"_bottomLayer", @"_midLayer", @"_fullScreenLayer", @"_clearModeBottomLayer", @"_fullScreenNewViewLayer"]) {
        xzHideLayerIfNeeded(xzIvarLayer(bgObj, ln));
    }
    xzHideViewIfNeeded(xzIvarView(bgObj, @"_fullscreenNewView"));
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
- (void)layoutSubviews {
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
- (void)layoutSubviews {
    %orig;
    if (XZPref(XZKeyFullBleedVideo)) xzHideViewIfNeeded((UIView *)self);
}
%end
%end

// Instant 0ms active-cell unclipping on every scroll tick of AWENewFeedTableView!
%group XZFeedTableScrollSync
%hook AWENewFeedTableView
- (void)layoutSubviews {
    %orig;
    if (gExpandingVideo || !XZPref(XZKeyFullBleedVideo)) return;
    UITableView *tv = (UITableView *)self;
    UIWindow *win = tv.window;
    if (!win) return;
    CGSize ws = win.bounds.size;
    if (ws.height < 500.0) return;

    if (tv.clipsToBounds) {
        tv.clipsToBounds = NO;
        tv.layer.masksToBounds = NO;
    }
    for (UITableViewCell *cell in tv.visibleCells) {
        CGRect inWin = [cell convertRect:cell.bounds toView:win];
        BOOL active = (inWin.origin.y > -ws.height * 0.45 && inWin.origin.y < ws.height * 0.45);
        if (active) {
            if (cell.clipsToBounds) { cell.clipsToBounds = NO; cell.layer.masksToBounds = NO; }
            if (cell.contentView.clipsToBounds) { cell.contentView.clipsToBounds = NO; cell.contentView.layer.masksToBounds = NO; }
            if (cell.layer.zPosition != 10.0) cell.layer.zPosition = 10.0;
            for (UIView *sub in cell.contentView.subviews) {
                if (sub.clipsToBounds && sub.bounds.size.height < ws.height - 10.0) {
                    sub.clipsToBounds = NO;
                    sub.layer.masksToBounds = NO;
                }
            }
        } else {
            if (!cell.clipsToBounds) { cell.clipsToBounds = YES; cell.layer.masksToBounds = YES; }
            if (cell.layer.zPosition != 0.0) cell.layer.zPosition = 0.0;
        }
    }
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
        for (NSString *iv in @[@"_smallDeviceBottomBlurView", @"_smallDeviceBottomSolidView", @"_smallDeviceBottomMirrorView", @"_smallDeviceBottomAdMaskView", @"_bottomImageGaussianBlurView"]) {
            xzHideViewIfNeeded(xzIvarView(self, iv));
        }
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

%group XZFeedMainViewGradient
%hook TTKFeedInteractionMainView
- (void)layoutSubviews {
    %orig;
    if (XZPref(XZKeyFullBleedVideo)) {
        UIView *v = (UIView *)self;
        UIView *root = v.superview ?: v;
        xzHideBottomGradientsRecursive(root, root, root.bounds.size, 0);
    }
}
%end
%end

%group XZPlayerBgView
%hook AWEPlayVideoPlayerControllerBackgroundView
- (void)didMoveToWindow {
    %orig;
    xzExpandFeedPlayerBackground((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    xzExpandFeedPlayerBackground((UIView *)self);
}
- (void)setFrame:(CGRect)frame {
    if (!gExpandingVideo && XZPref(XZKeyFullBleedVideo)) {
        UIView *v = (UIView *)self;
        if (v.window && v.superview) {
            CGSize ws = v.window.bounds.size;
            CGSize cs = v.superview.bounds.size;
            CGFloat realGap = ws.height - cs.height;
            if (ws.height >= 500.0
                && cs.width >= ws.width * 0.90
                && realGap > 10.0 && realGap <= 140.0
                && fabs(frame.size.height - cs.height) < 2.0) {
                frame.origin.y = 0.0;
                frame.size.height = ws.height;
            }
        }
    }
    %orig(frame);
}
%end
%end

%group XZIESHostView
%hook IESVideoPlayerHostView
- (void)layoutSubviews {
    %orig;
    if (!gExpandingVideo && XZPref(XZKeyFullBleedVideo)) {
        UIView *v = (UIView *)self;
        UIView *sup = v.superview;
        if (sup && v.window) {
            if (sup.bounds.size.height > v.bounds.size.height + 10.0) {
                v.frame = sup.bounds;
            }
            CGFloat origCellH = sup.superview ? sup.superview.bounds.size.height : (v.window.bounds.size.height - 83.0);
            xzSyncHostAndMediaViews(sup, sup.bounds.size, origCellH);
        }
    }
}
%end
%end

%group XZMediaContainerView
%hook TTKMediaPlayerContainerView
- (void)layoutSubviews {
    %orig;
    if (!gExpandingVideo && XZPref(XZKeyFullBleedVideo)) {
        UIView *v = (UIView *)self;
        UIView *sup = v.superview;
        if (sup && v.window) {
            if (sup.bounds.size.height > v.bounds.size.height + 10.0) {
                v.frame = sup.bounds;
            }
            UIView *inner = xzIvarView(v, @"_p_videoPlayerView");
            CGFloat origCellH = v.window.bounds.size.height - 83.0;
            if (inner) xzScaleInnerVideoFrameToFill(inner, v.bounds.size, origCellH);
        }
    }
}
%end
%end

%group XZPhotoAlbumVC
%hook AWEPlayPhotoAlbumViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    xzExpandPhotoAlbumVC((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    xzExpandPhotoAlbumVC((UIViewController *)self);
}
- (void)viewDidLayoutSubviews {
    %orig;
    xzExpandPhotoAlbumVC((UIViewController *)self);
}
- (void)notifyFeedCellDidFullyDisplayForStickers {
    %orig;
    xzExpandPhotoAlbumVC((UIViewController *)self);
}
- (void)updatePageIndicatorFrame {
    %orig;
    xzExpandPhotoAlbumVC((UIViewController *)self);
}
%end
%end

%group XZPhotoAlbumCell
%hook AWEPlayPhotoAlbumViewCell
- (void)didMoveToWindow {
    %orig;
    if (!XZPref(XZKeyFullBleedVideo)) return;
    xzHideLayerIfNeeded(xzIvarLayer(self, @"_gradientLayerForLinesOnFullScreenPhoto"));
    xzHideViewIfNeeded(xzIvarView(self, @"_belowGradientBackgroundView"));
}
- (void)layoutSubviews {
    %orig;
    if (!XZPref(XZKeyFullBleedVideo)) return;
    UIView *cell = (UIView *)self;
    xzHideLayerIfNeeded(xzIvarLayer(self, @"_gradientLayerForLinesOnFullScreenPhoto"));
    xzHideViewIfNeeded(xzIvarView(self, @"_belowGradientBackgroundView"));
    if (!cell.window || !cell.superview) return;
    CGSize ws = cell.window.bounds.size;
    CGSize target = CGSizeMake(cell.bounds.size.width > 100.0 ? cell.bounds.size.width : ws.width, ws.height);
    if (ws.height >= 500.0 && target.width >= ws.width * 0.90) {
        if (fabs(cell.frame.size.height - target.height) > 1.0) {
            CGRect cf = cell.frame;
            cf.origin.y = 0.0;
            cf.size.height = target.height;
            cell.frame = cf;
        }
        if ([cell isKindOfClass:UICollectionViewCell.class]) {
            UIView *cv = ((UICollectionViewCell *)cell).contentView;
            if (!CGRectEqualToRect(cv.frame, cell.bounds)) cv.frame = cell.bounds;
        }
        xzStretchPhotoCellMediaRecursive(cell, target, 0);
    }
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
        for (NSString *iv in @[@"_bottomFillView", @"_videoBottomPlaceholderView", @"_bottomBlurView", @"_bottomImageBlurView"]) {
            xzHideViewIfNeeded(xzIvarView(self, iv));
        }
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
- (void)viewWillLayoutSubviews {
    %orig;
    if (XZPref(XZKeyFullBleedVideo)) {
        for (NSString *iv in @[@"_bottomFillView", @"_videoBottomPlaceholderView", @"_bottomBlurView", @"_bottomImageBlurView"]) {
            xzHideViewIfNeeded(xzIvarView(self, iv));
        }
        xzExpandPhotoAlbumVC((UIViewController *)self);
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

%hook AVPlayerLayer
- (void)setVideoGravity:(AVLayerVideoGravity)videoGravity {
    if (XZPref(XZKeyFullBleedVideo)) {
        %orig(AVLayerVideoGravityResizeAspectFill);
        return;
    }
    %orig;
}
%end

%ctor {
    %init;
    int count = 0;
    if (NSClassFromString(@"TTKPlayInteractionBackgroundView")) { %init(XZPlayInteractionBg); count++; }
    if (objc_getClass("_TtC19TikTokPhotoModeImpl35PhotoModeFoldVerticalBottomBlurView")) { %init(XZPhotoFoldBottomBlur); count++; }
    if (NSClassFromString(@"AWENewFeedTableView")) { %init(XZFeedTableScrollSync); count++; }
    if (NSClassFromString(@"TTKFeedInteractionPlayerContainerElement")) { %init(XZFeedPlayerBottom); count++; }
    if (NSClassFromString(@"TTKFeedInteractionMainView")) { %init(XZFeedMainViewGradient); count++; }
    if (NSClassFromString(@"AWEPlayVideoPlayerControllerBackgroundView")) { %init(XZPlayerBgView); count++; }
    if (NSClassFromString(@"IESVideoPlayerHostView")) { %init(XZIESHostView); count++; }
    if (NSClassFromString(@"TTKMediaPlayerContainerView")) { %init(XZMediaContainerView); count++; }
    if (NSClassFromString(@"AWEPlayPhotoAlbumViewController")) { %init(XZPhotoAlbumVC); count++; }
    if (NSClassFromString(@"AWEPlayPhotoAlbumViewCell")) { %init(XZPhotoAlbumCell); count++; }
    if (NSClassFromString(@"TTKRichContentPlayerViewController")) { %init(XZRichPlayerBottom); count++; }
    if (NSClassFromString(@"TTKStoryConfigImpl")) { %init(XZStoryBottomConfig); count++; }
    XZLog(@"full-bleed video hooks installed: %d (enabled=%d)", count, XZPref(XZKeyFullBleedVideo));
}
