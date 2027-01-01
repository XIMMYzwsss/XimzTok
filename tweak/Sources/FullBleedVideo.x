#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>
#import "XZPrefs.h"
#import "XZLog.h"

// Full-screen & centered video + swipeable photo-carousel layout for TikTok 48.3.0:
//   1. FREEZE FIX (TikTok-2027-01-01-224029.ips): NEVER mutates any UIViewController.view.frame,
//      UICollectionView.frame, or UICollectionViewCell.frame (which triggered an infinite UIKit
//      -[UIViewController _updateContentOverlayInsetsFromParentIfNecessary] loop). Instead, keeps
//      child VC / collection views at native frames with clipsToBounds=NO and frames plain
//      UIImageView / TTPlayerView render surfaces directly across the 0..winHeight viewport.
//   2. ALL VIDEO PLAYERS: Hooks AWEPlayVideoPlayerControllerBackgroundView, TTKFeedPlayerContainerView,
//      IESVideoPlayerHostView, TTKMediaPlayerContainerView, TTVideoEnginePlayerViewWrapper, and
//      TTPlayerView (-layoutSubviews / -updateVideoFrame / -_updateVideoFrame / -updateForAlignMode:).
//   3. SMART ASPECT RATIO CENTERING (Videos & Photos):
//      - Tall portrait media (height / width >= 1.45, e.g. 2:3, 9:16, 9:19.5): uniformly AspectFill
//        across full screen (0..winHeight) and center — zero distortion, zero top/bottom black bars.
//      - Smaller aspect ratio media (height / width < 1.45, e.g. 4:5, 3:4, 1:1, 4:3, 16:9): do NOT
//        zoom/stretch; fit width and center vertically in the full screen (midY = winHeight * 0.5).

static const CGFloat kXZFullscreenMinPortraitAspect = 1.45;
static BOOL gExpandingVideo;
static BOOL gLoggedVideoExpand;
static BOOL gLoggedPhotoExpand;

static id xzFastIvar(id obj, const char *name) {
    if (!obj || !name) return nil;
    Ivar iv = class_getInstanceVariable(object_getClass(obj), name);
    if (!iv) return nil;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || enc[0] != '@') return nil;
    return object_getIvar(obj, iv);
}

static UIView *xzIvarView(id obj, NSString *name) {
    if (!obj || !name) return nil;
    id v = xzFastIvar(obj, name.UTF8String);
    return [v isKindOfClass:UIView.class] ? (UIView *)v : nil;
}

static CALayer *xzIvarLayer(id obj, NSString *name) {
    if (!obj || !name) return nil;
    id v = xzFastIvar(obj, name.UTF8String);
    return [v isKindOfClass:CALayer.class] ? (CALayer *)v : nil;
}

static CGSize xzReadTTPlayerVideoSize(UIView *ttPlayerView) {
    if (!ttPlayerView) return CGSizeZero;
    Ivar iv = class_getInstanceVariable(ttPlayerView.class, "_previousValidVideoSize");
    if (!iv) return CGSizeZero;
    ptrdiff_t off = ivar_getOffset(iv);
    if (off <= 0) return CGSizeZero;
    CGSize sz = CGSizeZero;
    memcpy(&sz, ((const uint8_t *)(__bridge const void *)ttPlayerView) + off, sizeof(CGSize));
    if (!isfinite(sz.width) || !isfinite(sz.height) || sz.width < 2.0 || sz.height < 2.0) {
        return CGSizeZero;
    }
    return sz;
}

// Apply a centered frame using bounds + center (safe with autoresizing & transforms)
// so a tall AspectFill video NEVER ends up shifted to the left with a negative origin.x.
static void xzSetFrameIfNeeded(UIView *v, CGRect desired) {
    if (!v) return;
    if (CGAffineTransformIsIdentity(v.transform)) {
        CGRect cur = v.frame;
        if (fabs(cur.origin.x - desired.origin.x) > 0.5
            || fabs(cur.origin.y - desired.origin.y) > 0.5
            || fabs(cur.size.width - desired.size.width) > 0.5
            || fabs(cur.size.height - desired.size.height) > 0.5) {
            v.frame = desired;
        }
    } else {
        CGRect desiredBounds = CGRectMake(0.0, 0.0, desired.size.width, desired.size.height);
        CGPoint desiredCenter = CGPointMake(CGRectGetMidX(desired), CGRectGetMidY(desired));
        if (fabs(v.bounds.size.width - desiredBounds.size.width) > 0.5
            || fabs(v.bounds.size.height - desiredBounds.size.height) > 0.5) {
            v.bounds = desiredBounds;
        }
        if (fabs(v.center.x - desiredCenter.x) > 0.5
            || fabs(v.center.y - desiredCenter.y) > 0.5) {
            v.center = desiredCenter;
        }
    }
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

// Compute the centered full-screen or centered aspect-fit frame for media with aspect = mh / mw
// inside full screen viewport (W x H):
//   - aspect >= 1.45 (tall portrait 2:3, 9:16, etc.): uniform AspectFill to (W x H), centered.
//   - aspect <  1.45 (4:5, 3:4, 1:1, 4:3, 16:9): keep unscaled AspectFit width W, centered at H * 0.5.
static CGRect xzTargetMediaFrameForAspect(CGFloat aspect, CGSize screenSize) {
    CGFloat W = screenSize.width;
    CGFloat H = screenSize.height;
    if (!isfinite(aspect) || aspect <= 0.05 || W < 100.0 || H < 100.0) {
        return CGRectMake(0.0, 0.0, W, H);
    }
    if (aspect >= kXZFullscreenMinPortraitAspect) {
        // Uniform scale so neither axis is ever stretched disproportionately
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
            || [cls containsString:@"TTPlayer"]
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

// Verify that `view` lives inside a main full-width feed table cell (height = winHeight - tabBarGap),
// NEVER inside profile grid thumbnails, PiP, Stories bubbles, or Live preview cards!
static UIView *xzFindFeedCellRoot(UIView *view, CGSize *outScreenSize) {
    if (!view || !view.window) return nil;
    UIWindow *win = view.window;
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
                if (!w.clipsToBounds) { w.clipsToBounds = YES; w.layer.masksToBounds = YES; }
                if (w.layer.zPosition != 0.0) w.layer.zPosition = 0.0;
            }
            continue;
        }
        BOOL aboveOrIsTable = [w isKindOfClass:UITableView.class];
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

// Layout the actual Metal / AV output surface inside TTPlayerView using true aspect ratio:
//   - Portrait (>= 1.45): full-screen uniform AspectFill (0..926), centered.
//   - Smaller aspect (< 1.45): unscaled AspectFit, centered vertically in (0..926).
static void xzLayoutTTPlayerViewSurface(UIView *ttPlayerView, CGSize screenSize) {
    if (!ttPlayerView || screenSize.width < 100.0 || screenSize.height < 100.0) return;
    CGRect fullBounds = CGRectMake(0.0, 0.0, screenSize.width, screenSize.height);
    xzSetFrameIfNeeded(ttPlayerView, fullBounds);
    if (!ttPlayerView.clipsToBounds) ttPlayerView.clipsToBounds = YES;

    UIView *renderView = xzIvarView(ttPlayerView, @"_view") ?: xzIvarView(ttPlayerView, @"_outputView");
    if (!renderView) {
        for (UIView *sub in ttPlayerView.subviews) {
            if (sub.bounds.size.width >= 60.0 && sub.bounds.size.height >= 60.0) {
                renderView = sub;
                break;
            }
        }
    }
    if (!renderView) return;

    CGFloat aspect = 0.0;
    CGRect rf = renderView.frame;
    // Prefer renderView's own aspect ratio first because TTPlayerView._updateVideoFrame already
    // accounts for stream rotation (90/270 deg metadata) when computing renderView.frame!
    if (rf.size.width >= 40.0 && rf.size.height >= 40.0) {
        // Guard against a raw uninitialized full-container frame before first video size arrives
        BOOL looksUninitializedContainer = (fabs(rf.size.width - screenSize.width) < 1.5
            && (fabs(rf.size.height - screenSize.height) < 1.5 || fabs(rf.size.height - (screenSize.height - 83.0)) < 4.0));
        if (!looksUninitializedContainer) {
            aspect = rf.size.height / rf.size.width;
        }
    }
    if (aspect <= 0.05) {
        CGSize raw = xzReadTTPlayerVideoSize(ttPlayerView);
        if (raw.width > 1.0 && raw.height > 1.0) {
            aspect = raw.height / raw.width;
        } else if (rf.size.width >= 40.0 && rf.size.height >= 40.0) {
            aspect = rf.size.height / rf.size.width;
        }
    }
    if (aspect <= 0.05) return;

    CGRect desired = xzTargetMediaFrameForAspect(aspect, screenSize);
    // Clear autoresizingMask on the render surface so resizing ttPlayerView from 843 -> 926
    // never adds a bogus delta that leaves origin.x shifted to the left!
    if (renderView.autoresizingMask != UIViewAutoresizingNone) {
        renderView.autoresizingMask = UIViewAutoresizingNone;
    }
    xzSetFrameIfNeeded(renderView, desired);

    UIView *alpha3D = xzIvarView(ttPlayerView, @"_alpha3DView");
    if (alpha3D && !alpha3D.hidden) {
        if (alpha3D.autoresizingMask != UIViewAutoresizingNone) {
            alpha3D.autoresizingMask = UIViewAutoresizingNone;
        }
        xzSetFrameIfNeeded(alpha3D, desired);
    }
}

static void xzLayoutCoverImageView(UIImageView *cover, CGSize screenSize) {
    if (!cover || ![cover isKindOfClass:UIImageView.class]) return;
    UIImage *img = cover.image;
    CGRect fullRect = CGRectMake(0.0, 0.0, screenSize.width, screenSize.height);
    if (img && img.size.width > 1.0 && img.size.height > 1.0) {
        CGFloat aspect = img.size.height / img.size.width;
        UIViewContentMode wantMode = (aspect >= kXZFullscreenMinPortraitAspect)
            ? UIViewContentModeScaleAspectFill
            : UIViewContentModeScaleAspectFit;
        if (cover.contentMode != wantMode) cover.contentMode = wantMode;
        if (!cover.clipsToBounds) cover.clipsToBounds = YES;
        xzSetFrameIfNeeded(cover, fullRect);
    } else if (cover.bounds.size.width >= 60.0 && cover.bounds.size.height >= 60.0) {
        CGFloat aspect = cover.bounds.size.height / cover.bounds.size.width;
        if (aspect >= kXZFullscreenMinPortraitAspect) {
            if (cover.contentMode != UIViewContentModeScaleAspectFill) cover.contentMode = UIViewContentModeScaleAspectFill;
            if (!cover.clipsToBounds) cover.clipsToBounds = YES;
            xzSetFrameIfNeeded(cover, fullRect);
        } else {
            xzSetFrameIfNeeded(cover, xzTargetMediaFrameForAspect(aspect, screenSize));
        }
    }
}

static void xzSyncPlayerHierarchyRecursive(UIView *node, CGSize screenSize, NSInteger depth) {
    if (!node || depth > 6) return;
    CGRect fullBounds = CGRectMake(0.0, 0.0, screenSize.width, screenSize.height);

    for (UIView *sub in node.subviews) {
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls isEqualToString:@"TTPlayerView"]) {
            xzLayoutTTPlayerViewSurface(sub, screenSize);
            continue;
        }
        if ([cls isEqualToString:@"IESVideoPlayerHostView"]
            || [cls isEqualToString:@"TTKMediaPlayerContainerView"]
            || [cls isEqualToString:@"TTKFeedPlayerContainerView"]
            || [cls isEqualToString:@"TTVideoEnginePlayerViewWrapper"]) {
            xzSetFrameIfNeeded(sub, fullBounds);
            UIView *cover = xzIvarView(sub, @"_coverImageView");
            if ([cover isKindOfClass:UIImageView.class]) {
                xzLayoutCoverImageView((UIImageView *)cover, screenSize);
            }
            xzSyncPlayerHierarchyRecursive(sub, screenSize, depth + 1);
            continue;
        }
        if ([sub isKindOfClass:UIImageView.class] && [cls containsString:@"CoverImageView"]) {
            xzLayoutCoverImageView((UIImageView *)sub, screenSize);
            continue;
        }
        // Check AVPlayerLayer-backed player views if a fallback AVPlayer is active
        for (CALayer *ly in sub.layer.sublayers) {
            if ([ly isKindOfClass:AVPlayerLayer.class]) {
                AVPlayerLayer *avLayer = (AVPlayerLayer *)ly;
                xzSetFrameIfNeeded(sub, fullBounds);
                if (!CGSizeEqualToSize(avLayer.frame.size, screenSize)) {
                    avLayer.frame = fullBounds;
                }
                CGSize nat = avLayer.player.currentItem.presentationSize;
                if (nat.width > 1.0 && nat.height > 1.0) {
                    CGFloat aspect = nat.height / nat.width;
                    AVLayerVideoGravity want = (aspect >= kXZFullscreenMinPortraitAspect)
                        ? AVLayerVideoGravityResizeAspectFill
                        : AVLayerVideoGravityResizeAspect;
                    if (![avLayer.videoGravity isEqualToString:want]) {
                        avLayer.videoGravity = want;
                    }
                }
            }
        }
    }
}

static void xzExpandFeedPlayerContainer(UIView *containerView) {
    if (gExpandingVideo || !XZPref(XZKeyFullBleedVideo) || !containerView || !containerView.window || !containerView.superview) {
        return;
    }
    CGSize screenSize = CGSizeZero;
    UIView *cellRoot = xzFindFeedCellRoot(containerView, &screenSize);
    if (!cellRoot || screenSize.height < 500.0) return;

    UIWindow *win = containerView.window;
    CGSize cs = cellRoot.bounds.size;
    CGFloat realGap = screenSize.height - cs.height;
    xzHideBottomGradientsRecursive(cellRoot, cellRoot, cs, 0);

    CGRect cellInWin = [cellRoot convertRect:cellRoot.bounds toView:win];
    BOOL isActiveOnScreen = (cellInWin.origin.y > -screenSize.height * 0.45 && cellInWin.origin.y < screenSize.height * 0.45);

    gExpandingVideo = YES;
    @try {
        int unclipped = xzUnclipContainersAboveTable(containerView, win, isActiveOnScreen);
        CGRect targetFrame = CGRectMake(0.0, 0.0, screenSize.width, screenSize.height);
        xzSetFrameIfNeeded(containerView, targetFrame);
        if (!containerView.clipsToBounds) containerView.clipsToBounds = YES;
        xzSyncPlayerHierarchyRecursive(containerView, screenSize, 0);

        if (!gLoggedVideoExpand && isActiveOnScreen && realGap > 10.0) {
            gLoggedVideoExpand = YES;
            XZLog(@"full-bleed expanded %@ -> %.0fx%.0f (gap=+%.0f unclipped=%d)",
                  NSStringFromClass(containerView.class), targetFrame.size.width, targetFrame.size.height, realGap, unclipped);
        }
    } @finally {
        gExpandingVideo = NO;
    }
}

// Photo Carousel VC: ONLY unclip views (NEVER mutate vc.view.frame or collectionView.frame,
// which caused UIKit's _updateContentOverlayInsetsFromParentIfNecessary freeze loop!).
static void xzPreparePhotoAlbumVCForFullBleed(UIViewController *vc) {
    if (gExpandingVideo || !XZPref(XZKeyFullBleedVideo) || !vc || !vc.isViewLoaded) return;
    UIView *v = vc.view;
    if (!v || !v.window) return;
    CGSize screenSize = CGSizeZero;
    UIView *cellRoot = xzFindFeedCellRoot(v, &screenSize);
    if (!cellRoot) return;

    UIWindow *win = v.window;
    xzHideBottomGradientsRecursive(cellRoot, cellRoot, cellRoot.bounds.size, 0);
    CGRect cellInWin = [cellRoot convertRect:cellRoot.bounds toView:win];
    BOOL isActive = (cellInWin.origin.y > -screenSize.height * 0.45 && cellInWin.origin.y < screenSize.height * 0.45);

    gExpandingVideo = YES;
    @try {
        xzUnclipContainersAboveTable(v, win, isActive);
        if (v.clipsToBounds) { v.clipsToBounds = NO; v.layer.masksToBounds = NO; }
        UIView *col = xzIvarView(vc, @"_collectionView");
        if (col && col.clipsToBounds) {
            col.clipsToBounds = NO;
            col.layer.masksToBounds = NO;
        }
    } @finally {
        gExpandingVideo = NO;
    }
}

static void xzLayoutPhotoAlbumCell(UIView *cell) {
    if (gExpandingVideo || !XZPref(XZKeyFullBleedVideo) || !cell || !cell.window) return;
    xzHideLayerIfNeeded(xzIvarLayer(cell, @"_gradientLayerForLinesOnFullScreenPhoto"));
    xzHideViewIfNeeded(xzIvarView(cell, @"_belowGradientBackgroundView"));
    xzHideViewIfNeeded(xzIvarView(cell, @"_blurViewForImageContainerOverlap"));

    CGSize screenSize = CGSizeZero;
    UIView *cellRoot = xzFindFeedCellRoot(cell, &screenSize);
    if (!cellRoot || screenSize.height < 500.0) return;

    if (cell.clipsToBounds) { cell.clipsToBounds = NO; cell.layer.masksToBounds = NO; }
    if ([cell isKindOfClass:UICollectionViewCell.class]) {
        UIView *cv = ((UICollectionViewCell *)cell).contentView;
        if (cv && cv.clipsToBounds) { cv.clipsToBounds = NO; cv.layer.masksToBounds = NO; }
    }

    UIImageView *imgView = (UIImageView *)xzIvarView(cell, @"_imageView");
    UIImageView *imgContainer = (UIImageView *)xzIvarView(cell, @"_imageContainerView");
    if (![imgView isKindOfClass:UIImageView.class]) imgView = nil;
    if (![imgContainer isKindOfClass:UIImageView.class]) imgContainer = nil;

    // Fallback for Swift PhotoModeImageCell (ivar `imageView`)
    if (!imgView) {
        UIView *swiftIv = xzIvarView(cell, @"imageView");
        if ([swiftIv isKindOfClass:UIImageView.class]) imgView = (UIImageView *)swiftIv;
    }
    xzHideViewIfNeeded(xzIvarView(cell, @"searchAICoverBottomGradientView"));

    UIImage *img = imgView.image ?: imgContainer.image;
    CGFloat aspect = 0.0;
    if (img && img.size.width > 1.0 && img.size.height > 1.0) {
        aspect = img.size.height / img.size.width;
    } else if (imgView && imgView.bounds.size.width >= 60.0 && imgView.bounds.size.height >= 60.0) {
        aspect = imgView.bounds.size.height / imgView.bounds.size.width;
    }
    if (aspect <= 0.05) return;

    gExpandingVideo = YES;
    @try {
        if (aspect >= kXZFullscreenMinPortraitAspect) {
            CGRect fullRect = CGRectMake(0.0, 0.0, screenSize.width, screenSize.height);
            if (imgContainer) {
                if (!imgContainer.clipsToBounds) imgContainer.clipsToBounds = YES;
                if (imgContainer.layer.cornerRadius != 0.0) imgContainer.layer.cornerRadius = 0.0;
                xzSetFrameIfNeeded(imgContainer, fullRect);
                if (imgView) {
                    if (imgView.contentMode != UIViewContentModeScaleAspectFill) {
                        imgView.contentMode = UIViewContentModeScaleAspectFill;
                    }
                    if (!imgView.clipsToBounds) imgView.clipsToBounds = YES;
                    UIView *ivParent = imgView.superview;
                    CGRect ivTarget = (ivParent == imgContainer) ? imgContainer.bounds : fullRect;
                    xzSetFrameIfNeeded(imgView, ivTarget);
                }
            } else if (imgView) {
                if (imgView.contentMode != UIViewContentModeScaleAspectFill) {
                    imgView.contentMode = UIViewContentModeScaleAspectFill;
                }
                if (!imgView.clipsToBounds) imgView.clipsToBounds = YES;
                xzSetFrameIfNeeded(imgView, fullRect);
            }
        } else {
            CGRect centeredRect = xzTargetMediaFrameForAspect(aspect, screenSize);
            if (imgContainer) {
                xzSetFrameIfNeeded(imgContainer, centeredRect);
                if (imgView) {
                    if (imgView.contentMode != UIViewContentModeScaleAspectFit) {
                        imgView.contentMode = UIViewContentModeScaleAspectFit;
                    }
                    UIView *ivParent = imgView.superview;
                    CGRect ivTarget = (ivParent == imgContainer)
                        ? CGRectMake(0.0, 0.0, centeredRect.size.width, centeredRect.size.height)
                        : centeredRect;
                    xzSetFrameIfNeeded(imgView, ivTarget);
                }
            } else if (imgView) {
                if (imgView.contentMode != UIViewContentModeScaleAspectFit) {
                    imgView.contentMode = UIViewContentModeScaleAspectFit;
                }
                xzSetFrameIfNeeded(imgView, centeredRect);
            }
        }

        if (!gLoggedPhotoExpand) {
            gLoggedPhotoExpand = YES;
            XZLog(@"full-bleed photo cell %@ laid out (aspect=%.2f screen=%.0fx%.0f)",
                  NSStringFromClass(cell.class), aspect, screenSize.width, screenSize.height);
        }
    } @finally {
        gExpandingVideo = NO;
    }
}

// Direct hook on TTKPlayInteractionBackgroundView — hides the bottom dark shading gradient in Full-Screen mode!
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
- (void)didMoveToWindow {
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
    xzExpandFeedPlayerContainer((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    xzExpandFeedPlayerContainer((UIView *)self);
}
- (void)setFrame:(CGRect)frame {
    if (!gExpandingVideo && XZPref(XZKeyFullBleedVideo)) {
        UIView *v = (UIView *)self;
        CGSize screenSize = CGSizeZero;
        UIView *cellRoot = xzFindFeedCellRoot(v, &screenSize);
        if (cellRoot && fabs(frame.size.height - cellRoot.bounds.size.height) < 3.0) {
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
    xzExpandFeedPlayerContainer((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    xzExpandFeedPlayerContainer((UIView *)self);
}
%end
%end

%group XZIESHostView
%hook IESVideoPlayerHostView
- (void)layoutSubviews {
    %orig;
    if (!gExpandingVideo && XZPref(XZKeyFullBleedVideo)) {
        UIView *v = (UIView *)self;
        CGSize screenSize = CGSizeZero;
        if (xzFindFeedCellRoot(v, &screenSize)) {
            gExpandingVideo = YES;
            @try {
                CGRect fullBounds = CGRectMake(0.0, 0.0, screenSize.width, screenSize.height);
                xzSetFrameIfNeeded(v, fullBounds);
                UIView *cover = xzIvarView(v, @"_coverImageView");
                if ([cover isKindOfClass:UIImageView.class]) {
                    xzLayoutCoverImageView((UIImageView *)cover, screenSize);
                }
                xzSyncPlayerHierarchyRecursive(v, screenSize, 0);
            } @finally {
                gExpandingVideo = NO;
            }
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
        CGSize screenSize = CGSizeZero;
        if (xzFindFeedCellRoot(v, &screenSize)) {
            gExpandingVideo = YES;
            @try {
                xzSetFrameIfNeeded(v, CGRectMake(0.0, 0.0, screenSize.width, screenSize.height));
                xzSyncPlayerHierarchyRecursive(v, screenSize, 0);
            } @finally {
                gExpandingVideo = NO;
            }
        }
    }
}
%end
%end

%group XZEngineWrapperView
%hook TTVideoEnginePlayerViewWrapper
- (void)layoutSubviews {
    %orig;
    if (!gExpandingVideo && XZPref(XZKeyFullBleedVideo)) {
        UIView *v = (UIView *)self;
        CGSize screenSize = CGSizeZero;
        if (xzFindFeedCellRoot(v, &screenSize)) {
            gExpandingVideo = YES;
            @try {
                xzSetFrameIfNeeded(v, CGRectMake(0.0, 0.0, screenSize.width, screenSize.height));
                xzSyncPlayerHierarchyRecursive(v, screenSize, 0);
            } @finally {
                gExpandingVideo = NO;
            }
        }
    }
}
%end
%end

static void xzRefreshTTPlayerViewIfFeed(UIView *v) {
    if (gExpandingVideo || !XZPref(XZKeyFullBleedVideo) || !v || !v.window) return;
    CGSize screenSize = CGSizeZero;
    if (!xzFindFeedCellRoot(v, &screenSize)) return;
    gExpandingVideo = YES;
    @try {
        if (v.superview && [NSStringFromClass(v.superview.class) isEqualToString:@"TTVideoEnginePlayerViewWrapper"]) {
            xzSetFrameIfNeeded(v.superview, CGRectMake(0.0, 0.0, screenSize.width, screenSize.height));
        }
        xzLayoutTTPlayerViewSurface(v, screenSize);
    } @finally {
        gExpandingVideo = NO;
    }
}

%group XZTTPlayerView
%hook TTPlayerView
- (CGRect)scaledRectFrom:(CGRect)bounds ratio:(double)ratio scaleType:(NSInteger)scaleType {
    if (XZPref(XZKeyFullBleedVideo) && bounds.size.width >= 200.0 && bounds.size.height >= 400.0) {
        CGSize screenSize = CGSizeZero;
        if (xzFindFeedCellRoot((UIView *)self, &screenSize)) {
            if (ratio > 0.05) {
                // TTPlayerView passes width / height as `ratio`, so media aspect (H/W) is 1.0 / ratio.
                CGFloat aspect = 1.0 / ratio;
                return xzTargetMediaFrameForAspect(aspect, screenSize);
            }
        }
    }
    return %orig;
}
- (void)updateVideoFrame {
    %orig;
    xzRefreshTTPlayerViewIfFeed((UIView *)self);
}
- (void)_updateVideoFrame {
    %orig;
    xzRefreshTTPlayerViewIfFeed((UIView *)self);
}
- (void)updateForAlignMode:(NSInteger)mode {
    %orig;
    xzRefreshTTPlayerViewIfFeed((UIView *)self);
}
%end
%end

%group XZPhotoAlbumVC
%hook AWEPlayPhotoAlbumViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    xzPreparePhotoAlbumVCForFullBleed((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    xzPreparePhotoAlbumVCForFullBleed((UIViewController *)self);
}
- (void)viewDidLayoutSubviews {
    %orig;
    xzPreparePhotoAlbumVCForFullBleed((UIViewController *)self);
}
%end
%end

%group XZPhotoAlbumCell
%hook AWEPlayPhotoAlbumViewCell
- (void)didMoveToWindow {
    %orig;
    xzLayoutPhotoAlbumCell((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    xzLayoutPhotoAlbumCell((UIView *)self);
}
- (void)configWithImageModel:(id)model cellIndex:(NSInteger)idx {
    %orig;
    xzLayoutPhotoAlbumCell((UIView *)self);
}
- (void)refreshCell {
    %orig;
    xzLayoutPhotoAlbumCell((UIView *)self);
}
%end
%end

%group XZSwiftPhotoModeCell
%hook _TtC19TikTokPhotoModeImpl18PhotoModeImageCell
- (void)didMoveToWindow {
    %orig;
    xzLayoutPhotoAlbumCell((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    xzLayoutPhotoAlbumCell((UIView *)self);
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
- (void)viewDidLayoutSubviews {
    %orig;
    if (XZPref(XZKeyFullBleedVideo)) {
        for (NSString *iv in @[@"_bottomFillView", @"_videoBottomPlaceholderView", @"_bottomBlurView", @"_bottomImageBlurView"]) {
            xzHideViewIfNeeded(xzIvarView(self, iv));
        }
        xzPreparePhotoAlbumVCForFullBleed((UIViewController *)self);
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
    int count = 0;
    if (NSClassFromString(@"TTKPlayInteractionBackgroundView")) { %init(XZPlayInteractionBg); count++; }
    if (objc_getClass("_TtC19TikTokPhotoModeImpl35PhotoModeFoldVerticalBottomBlurView")) { %init(XZPhotoFoldBottomBlur); count++; }
    if (NSClassFromString(@"AWENewFeedTableView")) { %init(XZFeedTableScrollSync); count++; }
    if (NSClassFromString(@"TTKFeedInteractionPlayerContainerElement")) { %init(XZFeedPlayerBottom); count++; }
    if (NSClassFromString(@"TTKFeedInteractionMainView")) { %init(XZFeedMainViewGradient); count++; }
    if (NSClassFromString(@"AWEPlayVideoPlayerControllerBackgroundView")) { %init(XZPlayerBgView); count++; }
    if (NSClassFromString(@"TTKFeedPlayerContainerView")) { %init(XZFeedPlayerContainer); count++; }
    if (NSClassFromString(@"IESVideoPlayerHostView")) { %init(XZIESHostView); count++; }
    if (NSClassFromString(@"TTKMediaPlayerContainerView")) { %init(XZMediaContainerView); count++; }
    if (NSClassFromString(@"TTVideoEnginePlayerViewWrapper")) { %init(XZEngineWrapperView); count++; }
    if (NSClassFromString(@"TTPlayerView")) { %init(XZTTPlayerView); count++; }
    if (NSClassFromString(@"AWEPlayPhotoAlbumViewController")) { %init(XZPhotoAlbumVC); count++; }
    if (NSClassFromString(@"AWEPlayPhotoAlbumViewCell")) { %init(XZPhotoAlbumCell); count++; }
    if (objc_getClass("_TtC19TikTokPhotoModeImpl18PhotoModeImageCell")) { %init(XZSwiftPhotoModeCell); count++; }
    if (NSClassFromString(@"TTKRichContentPlayerViewController")) { %init(XZRichPlayerBottom); count++; }
    if (NSClassFromString(@"TTKStoryConfigImpl")) { %init(XZStoryBottomConfig); count++; }
    XZLog(@"full-bleed video hooks installed: %d (enabled=%d)", count, XZPref(XZKeyFullBleedVideo));
}
