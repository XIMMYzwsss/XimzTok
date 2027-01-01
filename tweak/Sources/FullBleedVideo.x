#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import "XZPrefs.h"
#import "XZLog.h"

// Full-screen video & swipeable photo-carousel expansion for TikTok 48.3.0:
//   1. Video feed branch:
//      AWEPlayVideoPlayerControllerBackgroundView -> IESVideoPlayerHostView -> TTKMediaPlayerContainerView
//   2. Swipeable photo-carousel ("image videos") branch:
//      AWEPlayPhotoAlbumViewController -> AWEPlayPhotoAlbumCollectionView -> AWEPlayPhotoAlbumViewCell
//      and TTKRichContentPlayerViewController
//   3. Removes the floating bottom gradient / bluish blur band at the old y=843 boundary when full-screen is ON.
//   4. Leaves AWEFeedCellViewController.view (428x843) and TTKFeedInteractionMainView controls untouched!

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

// Hide TikTok's bottom vignette / bluish-dark gradient / bottom blur views that sit at the old y=843 line!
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

        // Known bottom blur/placeholder/gradient views at the old tabbar boundary
        BOOL isKnownBottomDecor = [cls containsString:@"SmallDeviceBottom"]
            || [cls containsString:@"BottomBlur"]
            || [cls containsString:@"BottomImageBlur"]
            || [cls containsString:@"VideoBottomPlaceholder"]
            || [cls containsString:@"BottomGradient"]
            || [cls isEqualToString:@"AWEGradientView"];

        CGRect inCell = [sub convertRect:sub.bounds toView:cellRoot];
        BOOL spansWidth = inCell.size.width >= cellSize.width * 0.85;
        // Bottom-anchored gradient/blur band (leaves top status-bar gradient at y == 0 untouched!)
        BOOL sitsAtBottom = (inCell.origin.y > cellSize.height * 0.35)
            && (CGRectGetMaxY(inCell) >= cellSize.height - 20.0)
            && (inCell.size.height >= 20.0 && inCell.size.height <= cellSize.height * 0.65);

        if (spansWidth && sitsAtBottom && !xzHasInteractiveOrTextContent(sub, 0)) {
            BOOL hasGradLayer = [sub.layer isKindOfClass:CAGradientLayer.class];
            if (!hasGradLayer) {
                for (CALayer *ly in sub.layer.sublayers) {
                    if ([ly isKindOfClass:CAGradientLayer.class]) {
                        hasGradLayer = YES;
                        break;
                    }
                }
            }
            if (isKnownBottomDecor || hasGradLayer || [cls containsString:@"Shadow"] || [cls containsString:@"Mask"]) {
                sub.hidden = YES;
                sub.alpha = 0.0;
                continue;
            }
        }

        // Also check direct CAGradientLayer sublayers sitting at the bottom of interaction containers
        if (spansWidth && CGRectGetMaxY(inCell) >= cellSize.height - 10.0) {
            for (CALayer *ly in sub.layer.sublayers) {
                if ([ly isKindOfClass:CAGradientLayer.class]) {
                    CGRect lf = [sub.layer convertRect:ly.frame toLayer:cellRoot.layer];
                    if (lf.size.width >= cellSize.width * 0.85
                        && lf.origin.y > cellSize.height * 0.35
                        && CGRectGetMaxY(lf) >= cellSize.height - 20.0) {
                        ly.hidden = YES;
                        ly.opacity = 0.0f;
                    }
                }
            }
        }

        xzHideBottomGradientsRecursive(sub, cellRoot, cellSize, depth + 1);
    }
}

static int xzUnclipFeedAncestors(UIView *startView, UIWindow *win) {
    int unclipped = 0;
    for (UIView *w = startView; w && w != win; w = w.superview) {
        NSString *wn = NSStringFromClass(w.class);
        if (![w isKindOfClass:UITabBar.class] && ![wn containsString:@"TabBar"]) {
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
    return unclipped;
}

static void xzScaleInnerVideoFrameToFill(UIView *videoView, CGSize targetSize) {
    if (!videoView || targetSize.width < 100.0 || targetSize.height < 100.0) return;
    CGRect vf = videoView.frame;
    if (vf.size.width < 100.0 || vf.size.height < 100.0) return;
    // Only proportionally AspectFill-scale full-height vertical media that was sized for 843pt
    // instead of 926pt; leave letterboxed horizontal 16:9 / 4:3 media centered without distortion!
    if (vf.size.height >= targetSize.height - 145.0 && vf.size.height < targetSize.height - 4.0) {
        CGFloat scale = targetSize.height / vf.size.height;
        CGFloat newW = vf.size.width * scale;
        CGFloat newH = targetSize.height;
        videoView.frame = CGRectMake((targetSize.width - newW) * 0.5, 0.0, newW, newH);
    } else if (vf.origin.y > 0.0 && vf.size.height < targetSize.height * 0.75) {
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
            if (cover && cover.bounds.size.height >= targetSize.height - 145.0) {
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
    xzHideBottomGradientsRecursive(cellRoot, cellRoot, cellRoot.bounds.size, 0);
    if (realGap <= 10.0 || realGap > 140.0) return;

    gExpandingVideo = YES;
    @try {
        int unclipped = xzUnclipFeedAncestors(cellRoot, win);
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

// Expand swipeable Photo / Image carousel posts ("image videos u scroll through") behind the tab bar!
static void xzExpandPhotoAlbumVC(UIViewController *vc) {
    if (gExpandingVideo || !XZPref(XZKeyFullBleedVideo) || !vc || !vc.isViewLoaded) return;
    UIView *v = vc.view;
    if (!v || !v.window || !v.superview) return;
    UIWindow *win = v.window;
    CGSize ws = win.bounds.size;
    if (ws.height < 500.0 || ws.width < 250.0) return;

    UIView *host = v.superview;
    CGRect hostInWin = [host convertRect:host.bounds toView:win];
    if (hostInWin.size.width < ws.width * 0.90 || hostInWin.size.height < ws.height - 160.0) return;
    if (hostInWin.origin.y <= -40.0 || hostInWin.origin.y >= 40.0) return;

    // Hide floating bottom gradient in the enclosing feed cell
    for (UIView *walk = host; walk && walk != win; walk = walk.superview) {
        if (walk.bounds.size.height >= ws.height - 140.0 && walk.bounds.size.height < ws.height - 10.0) {
            xzHideBottomGradientsRecursive(walk, walk, walk.bounds.size, 0);
        }
    }

    CGFloat realGap = ws.height - CGRectGetMaxY(hostInWin);
    if (realGap < 0.0 || realGap > 140.0) return;
    CGFloat desiredH = ws.height - hostInWin.origin.y;
    if (desiredH < ws.height - 20.0) return;

    gExpandingVideo = YES;
    @try {
        xzUnclipFeedAncestors(host, win);
        CGRect target = CGRectMake(0.0, 0.0, host.bounds.size.width, ws.height);
        if (fabs(v.frame.size.height - target.size.height) > 0.5) {
            v.frame = target;
        }
        v.clipsToBounds = YES;

        UIView *col = xzIvarView(vc, @"_collectionView");
        if (col) {
            if (fabs(col.frame.size.height - target.size.height) > 0.5) {
                col.frame = v.bounds;
            }
            if ([col isKindOfClass:UICollectionView.class]) {
                UICollectionViewLayout *layout = ((UICollectionView *)col).collectionViewLayout;
                if ([layout isKindOfClass:UICollectionViewFlowLayout.class]) {
                    UICollectionViewFlowLayout *flow = (UICollectionViewFlowLayout *)layout;
                    if (flow.itemSize.height > 400.0 && fabs(flow.itemSize.height - target.size.height) > 1.0) {
                        flow.itemSize = target.size;
                        [flow invalidateLayout];
                    }
                }
            }
        }

        if (!gLoggedPhotoExpand) {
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
        if ([cls containsString:@"BottomBlur"] || ([cls containsString:@"Overlap"] && [sub isKindOfClass:UIVisualEffectView.class])) {
            sub.hidden = YES;
            sub.alpha = 0.0;
            continue;
        }
        if ([sub isKindOfClass:UIScrollView.class]
            || [cls containsString:@"ImageContainer"]
            || [sub isKindOfClass:UIImageView.class]) {
            if ([sub isKindOfClass:UIImageView.class]) {
                UIImageView *iv = (UIImageView *)sub;
                // Expand full-height portrait photos smoothly to fill behind the tab bar;
                // keep shorter 4:3 / 1:1 / 16:9 photos centered in their aspect ratio!
                if (iv.frame.size.height >= targetSize.height - 150.0 && iv.frame.size.height < targetSize.height - 2.0) {
                    iv.contentMode = UIViewContentModeScaleAspectFill;
                    iv.clipsToBounds = YES;
                    iv.frame = CGRectMake(0.0, 0.0, targetSize.width, targetSize.height);
                }
            } else if (sub.frame.size.height >= targetSize.height - 150.0 && sub.frame.size.height < targetSize.height - 2.0) {
                sub.frame = CGRectMake(sub.frame.origin.x, 0.0, sub.frame.size.width, targetSize.height);
            }
        }
        xzStretchPhotoCellMediaRecursive(sub, targetSize, depth + 1);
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
            UIView *v = xzIvarView(self, iv);
            if (v) { v.hidden = YES; v.alpha = 0.0; }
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

%group XZPhotoAlbumVC
%hook AWEPlayPhotoAlbumViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    xzExpandPhotoAlbumVC((UIViewController *)self);
}
- (void)viewDidLayoutSubviews {
    %orig;
    xzExpandPhotoAlbumVC((UIViewController *)self);
}
%end
%end

%group XZPhotoAlbumCell
%hook AWEPlayPhotoAlbumViewCell
- (void)layoutSubviews {
    %orig;
    if (!XZPref(XZKeyFullBleedVideo)) return;
    UIView *cell = (UIView *)self;
    if (!cell.window || !cell.superview) return;
    CGSize target = cell.superview.bounds.size;
    if (target.height >= cell.window.bounds.size.height - 20.0) {
        if (fabs(cell.frame.size.height - target.height) > 1.0) {
            CGRect cf = cell.frame;
            cf.origin.y = 0.0;
            cf.size.height = target.height;
            cell.frame = cf;
        }
        if ([cell isKindOfClass:UICollectionViewCell.class]) {
            ((UICollectionViewCell *)cell).contentView.frame = cell.bounds;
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
            UIView *v = xzIvarView(self, iv);
            if (v) { v.hidden = YES; v.alpha = 0.0; }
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
            UIView *v = xzIvarView(self, iv);
            if (v) { v.hidden = YES; v.alpha = 0.0; }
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
