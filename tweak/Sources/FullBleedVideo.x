#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import "XZPrefs.h"
#import "XZLog.h"

static BOOL gLoggedVideoMode;
static BOOL gLoggedFeedCell;

// Native TikTok 48.3.0 video bottom-space & scaling hooks verified in MusicallyCore.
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
    if (XZPref(XZKeyFullBleedVideo)) {
        if (host && base.size.height < host.bounds.size.height - 20.0) {
            CGRect full = base;
            full.origin.y = 0.0;
            full.size.height = host.bounds.size.height;
            return full;
        }
        return base;
    }
    return %orig;
}
- (NSInteger)p_effectivePlayerScalingMode {
    NSInteger orig = %orig;
    if (!gLoggedVideoMode) {
        gLoggedVideoMode = YES;
        XZLog(@"video scaling orig=%ld fullBleed=%d", (long)orig, XZPref(XZKeyFullBleedVideo));
    }
    return XZPref(XZKeyFullBleedVideo) ? 2 : orig;
}
%end
%end

// Ensure the feed cell view itself stretches to the full window height when Full-screen video is ON.
%group XZFeedCellFull
%hook AWEFeedCellViewController
- (void)viewDidLayoutSubviews {
    %orig;
    if (!XZPref(XZKeyFullBleedVideo)) return;
    UIView *v = [(UIViewController *)self view];
    if (!v || !v.window || !v.superview) return;
    CGFloat winH = v.window.bounds.size.height;
    if (!gLoggedFeedCell && v.bounds.size.height > 200.0) {
        gLoggedFeedCell = YES;
        XZLog(@"feedCell=%.0fx%.0f super=%.0fx%.0f win=%.0fx%.0f",
              v.bounds.size.width, v.bounds.size.height,
              v.superview.bounds.size.width, v.superview.bounds.size.height,
              v.window.bounds.size.width, winH);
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

%ctor {
    int count = 0;
    if (NSClassFromString(@"TTKFeedInteractionPlayerContainerElement")) { %init(XZFeedPlayerBottom); count++; }
    if (NSClassFromString(@"AWEFeedCellViewController")) { %init(XZFeedCellFull); count++; }
    if (NSClassFromString(@"TTKRichContentPlayerViewController")) { %init(XZRichPlayerBottom); count++; }
    if (NSClassFromString(@"TTKStoryConfigImpl")) { %init(XZStoryBottomConfig); count++; }
    XZLog(@"full-bleed video hooks installed: %d (enabled=%d)", count, XZPref(XZKeyFullBleedVideo));
}
