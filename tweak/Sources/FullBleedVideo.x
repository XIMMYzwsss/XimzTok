#import <UIKit/UIKit.h>
#import "XZPrefs.h"
#import "XZLog.h"

// Native TikTok 48.3.0 video bottom-space hooks verified in MusicallyCore:
// Disabling reserved liquid-glass bottom space lets videos stretch down behind the tab bar.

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
