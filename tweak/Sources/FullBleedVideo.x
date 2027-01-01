#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import "XZPrefs.h"
#import "XZLog.h"

// Verified in MusicallyCore 48.3.0:
// Main feed video player hierarchy inside AWEFeedCellViewController.view (428x843):
//   Branch A (Video only):
//     TTKFeedInteractionPlayerContainerElement._playerContainerView
//       -> TTKFeedInteractionBackgroundView : AWEPlayVideoPlayerControllerBackgroundView
//         -> IESVideoPlayerHostView (_coverImageView + _playerView)
//           -> TTKMediaPlayerContainerView (_p_videoPlayerView)
//   Branch B (Controls sibling — NEVER touched):
//     TTKFeedInteractionMainView (Like/Comment/Favorite/Share, caption, music, progress bar)
//
// Expanding ONLY Branch A down behind the Liquid Glass tab bar (+83pt -> 428x926) and
// clearing clipsToBounds up the ancestor chain keeps every overlay control in its exact
// native spot and never touches TTVideoEngine's scalingMode enum (zero black-screen risk).

static BOOL gExpandingVideo;
static BOOL gLoggedVideoExpand;

static UIView *xzIvarView(id obj, NSString *name) {
    if (!obj || !name) return nil;
    @try {
        id v = [obj valueForKey:name];
        if ([v isKindOfClass:UIView.class]) return (UIView *)v;
    } @catch (__unused NSException *ex) {
    }
    return nil;
}

static void xzScaleInnerVideoFrameToFill(UIView *videoView, CGSize targetSize) {
    if (!videoView || targetSize.width < 100.0 || targetSize.height < 100.0) return;
    CGRect vf = videoView.frame;
    if (vf.size.width < 100.0 || vf.size.height < 100.0) return;
    // Only proportionally AspectFill-scale full-height vertical videos that were sized for 843pt
    // instead of 926pt; leave letterboxed horizontal 16:9 videos centered without distortion!
    if (vf.size.height >= targetSize.height - 140.0 && vf.size.height < targetSize.height - 4.0) {
        CGFloat scale = targetSize.height / vf.size.height;
        CGFloat newW = vf.size.width * scale;
        CGFloat newH = targetSize.height;
        videoView.frame = CGRectMake((targetSize.width - newW) * 0.5, 0.0, newW, newH);
    } else if (vf.origin.y > 0.0 && vf.size.height < targetSize.height * 0.75) {
        // Horizontal 16:9 video: keep its exact aspect ratio & center vertically.
        return;
    }
    for (CALayer *sub in videoView.layer.sublayers) {
        if (CGSizeEqualToSize(sub.bounds.size, vf.size) && !CGSizeEqualToSize(sub.bounds.size, videoView.bounds.size)) {
            sub.frame = videoView.bounds;
        }
    }
}

static void xzSyncHostAndMediaViews(UIView *root, CGSize targetSize) {
    if (!root) return;
    for (UIView *sub in root.subviews) {
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls isEqualToString:@"IESVideoPlayerHostView"]
            || [cls isEqualToString:@"TTKMediaPlayerContainerView"]) {
            if (!CGRectEqualToRect(sub.frame, root.bounds)) {
                sub.frame = root.bounds;
            }
            UIView *cover = xzIvarView(sub, @"_coverImageView");
            if (cover && cover.bounds.size.height >= targetSize.height - 140.0) {
                cover.contentMode = UIViewContentModeScaleAspectFill;
                cover.clipsToBounds = YES;
                cover.frame = sub.bounds;
            }
            UIView *pView = xzIvarView(sub, @"_p_videoPlayerView") ?: xzIvarView(sub, @"_playerView");
            if (pView) {
                if ([NSStringFromClass(pView.class) isEqualToString:@"TTKMediaPlayerContainerView"]) {
                    pView.frame = sub.bounds;
                    UIView *inner = xzIvarView(pView, @"_p_videoPlayerView");
                    if (inner) xzScaleInnerVideoFrameToFill(inner, targetSize);
                } else {
                    xzScaleInnerVideoFrameToFill(pView, targetSize);
                }
            }
            xzSyncHostAndMediaViews(sub, targetSize);
        }
    }
}

static void xzExpandFeedPlayerBackground(UIView *bgView) {
    if (gExpandingVideo || !XZPref(XZKeyFullBleedVideo) || !bgView || !bgView.window || !bgView.superview) return;
    UIWindow *win = bgView.window;
    CGSize ws = win.bounds.size;
    if (ws.height < 500.0 || ws.width < 250.0) return;

    UIView *cellRoot = bgView.superview;
    CGRect cellInWin = [cellRoot convertRect:cellRoot.bounds toView:win];
    if (cellInWin.size.width < ws.width * 0.90 || cellInWin.size.height < ws.height - 160.0) return;

    // Active on-screen cell sits near y == 0 in window coordinates and stops ~83pt above bottom.
    BOOL isActiveOnScreen = (cellInWin.origin.y > -40.0 && cellInWin.origin.y < 40.0);
    if (!isActiveOnScreen) {
        for (UIView *w = cellRoot; w && w != win; w = w.superview) {
            if ([w isKindOfClass:UITableViewCell.class]) {
                w.layer.zPosition = 0.0;
                break;
            }
        }
        return;
    }

    CGFloat realGap = ws.height - cellRoot.bounds.size.height;
    if (realGap <= 10.0 || realGap > 140.0) return;

    gExpandingVideo = YES;
    @try {
        // Unclip the entire ancestor chain up to UIWindow (UITableView, AWESlidingScrollView,
        // UILayoutContainerView, UITransitionView — ~14 views deep!) and keep the active cell
        // above any preloaded next UITableViewCell sitting at y = 843.
        int unclipped = 0;
        for (UIView *w = cellRoot; w && w != win; w = w.superview) {
            if (![w isKindOfClass:UITabBar.class] && ![NSStringFromClass(w.class) containsString:@"TabBar"]) {
                if (w.clipsToBounds) {
                    w.clipsToBounds = NO;
                    w.layer.masksToBounds = NO;
                    unclipped++;
                }
            }
            if ([w isKindOfClass:UITableViewCell.class]) {
                w.layer.zPosition = 10.0;
                for (UIView *sib in w.superview.subviews) {
                    if (sib != w && [sib isKindOfClass:UITableViewCell.class]) {
                        sib.layer.zPosition = 0.0;
                    }
                }
            }
        }

        CGRect targetFrame = CGRectMake(0.0, 0.0, cellRoot.bounds.size.width, cellRoot.bounds.size.height + realGap);
        if (fabs(bgView.frame.size.height - targetFrame.size.height) > 0.5
            || fabs(bgView.frame.origin.y) > 0.5) {
            bgView.frame = targetFrame;
        }
        bgView.clipsToBounds = YES;
        xzSyncHostAndMediaViews(bgView, targetFrame.size);

        if (!gLoggedVideoExpand) {
            gLoggedVideoExpand = YES;
            XZLog(@"full-bleed expanded %@ -> %.0fx%.0f (gap=+%.0f unclipped=%d)",
                  NSStringFromClass(bgView.class), targetFrame.size.width, targetFrame.size.height, realGap, unclipped);
        }
    } @finally {
        gExpandingVideo = NO;
    }
}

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
            CGRect cellInWin = [v.superview convertRect:v.superview.bounds toView:v.window];
            CGFloat realGap = ws.height - v.superview.bounds.size.height;
            if (ws.height >= 500.0
                && cellInWin.size.width >= ws.width * 0.90
                && cellInWin.origin.y > -40.0 && cellInWin.origin.y < 40.0
                && realGap > 10.0 && realGap <= 140.0
                && fabs(frame.size.height - v.superview.bounds.size.height) < 2.0) {
                frame.origin.y = 0.0;
                frame.size.height = v.superview.bounds.size.height + realGap;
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
        if (sup && v.window && sup.bounds.size.height > v.bounds.size.height + 10.0) {
            v.frame = sup.bounds;
            xzSyncHostAndMediaViews(sup, sup.bounds.size);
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
            if (inner) xzScaleInnerVideoFrameToFill(inner, v.bounds.size);
        }
    }
}
%end
%end

%group XZRichPlayerBottom
%hook TTKRichContentPlayerViewController
- (BOOL)p_shouldReserveFriendsStoryBottomSpace {
    return XZPref(XZKeyFullBleedVideo) ? NO : %orig;
}
%end
%end

%group XZStoryBottomConfig
%hook TTKStoryConfigImpl
- (BOOL)enableLiquidGlassVideoBottomPlaceholder {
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
    if (NSClassFromString(@"TTKFeedInteractionPlayerContainerElement")) { %init(XZFeedPlayerBottom); count++; }
    if (NSClassFromString(@"AWEPlayVideoPlayerControllerBackgroundView")) { %init(XZPlayerBgView); count++; }
    if (NSClassFromString(@"IESVideoPlayerHostView")) { %init(XZIESHostView); count++; }
    if (NSClassFromString(@"TTKMediaPlayerContainerView")) { %init(XZMediaContainerView); count++; }
    if (NSClassFromString(@"TTKRichContentPlayerViewController")) { %init(XZRichPlayerBottom); count++; }
    if (NSClassFromString(@"TTKStoryConfigImpl")) { %init(XZStoryBottomConfig); count++; }
    XZLog(@"full-bleed video hooks installed: %d (enabled=%d)", count, XZPref(XZKeyFullBleedVideo));
}
