#import <UIKit/UIKit.h>
#import "XZPrefs.h"
#import "XZLog.h"

static BOOL gLoggedVideoMode;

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
    // Scaling mode 2 = AspectFill (fills full height behind tab bar with no black bar).
    return XZPref(XZKeyFullBleedVideo) ? 2 : orig;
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
    if (NSClassFromString(@"TTKRichContentPlayerViewController")) { %init(XZRichPlayerBottom); count++; }
    if (NSClassFromString(@"TTKStoryConfigImpl")) { %init(XZStoryBottomConfig); count++; }
    XZLog(@"full-bleed video hooks installed: %d (enabled=%d)", count, XZPref(XZKeyFullBleedVideo));
}
