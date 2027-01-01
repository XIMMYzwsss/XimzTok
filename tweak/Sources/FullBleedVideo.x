#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import "XZPrefs.h"
#import "XZLog.h"

// Clean full-screen video expansion:
// Leaves AWEFeedCellViewController and all overlay UI controls (caption, like/comment/share)
// untouched in their exact native positions — never moving controls or breaking playback!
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

static BOOL gLoggedPlayerStretch;

static void xzExpandPlayerOnly(UIView *playerView) {
    if (!XZPref(XZKeyFullBleedVideo) || !playerView || !playerView.window || !playerView.superview) return;
    UIWindow *win = playerView.window;
    CGSize ws = win.bounds.size;
    if (ws.height < 500.0 || ws.width < 250.0) return;

    CGRect inWin = [playerView.superview convertRect:playerView.frame toView:win];
    // Only stretch full-width vertical feed player views that stop short at the tab bar (typically ~83pt gap).
    if (inWin.size.width < ws.width * 0.90 || inWin.origin.y > 20.0) return;
    CGFloat gap = ws.height - CGRectGetMaxY(inWin);
    if (gap <= 10.0 || gap > 140.0) return;

    // Allow the player view to render beneath the tab bar without resizing the cell or moving overlay controls.
    UIView *walk = playerView.superview;
    for (int i = 0; i < 4 && walk && walk != win; i++, walk = walk.superview) {
        if (walk.clipsToBounds) walk.clipsToBounds = NO;
    }

    CGRect f = playerView.frame;
    f.size.height += gap;
    playerView.frame = f;
    playerView.clipsToBounds = YES;

    if (!gLoggedPlayerStretch) {
        gLoggedPlayerStretch = YES;
        XZLog(@"expanded %@ by +%.0fpt to %.0fx%.0f (win=%.0fx%.0f)",
              NSStringFromClass(playerView.class), gap, f.size.width, f.size.height, ws.width, ws.height);
    }
}

%group XZFeedPlayerContainerView
%hook TTKFeedPlayerContainerView
- (void)layoutSubviews {
    %orig;
    xzExpandPlayerOnly((UIView *)self);
}
%end
%end

%group XZAWEVideoPlayerView
%hook AWEVideoPlayerView
- (void)layoutSubviews {
    %orig;
    xzExpandPlayerOnly((UIView *)self);
}
%end
%end

// Ensure AVPlayerLayer fills smoothly behind the translucent glass tab bar without turning black
// or moving any UI overlay controls.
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
    if (NSClassFromString(@"TTKRichContentPlayerViewController")) { %init(XZRichPlayerBottom); count++; }
    if (NSClassFromString(@"TTKStoryConfigImpl")) { %init(XZStoryBottomConfig); count++; }
    if (NSClassFromString(@"TTKFeedPlayerContainerView")) { %init(XZFeedPlayerContainerView); count++; }
    if (NSClassFromString(@"AWEVideoPlayerView")) { %init(XZAWEVideoPlayerView); count++; }
    XZLog(@"full-bleed video hooks installed: %d (enabled=%d)", count, XZPref(XZKeyFullBleedVideo));
}
