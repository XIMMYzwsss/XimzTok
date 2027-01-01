#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <math.h>
#import "XZPrefs.h"
#import "XZLog.h"

static BOOL gLoggedFeedStretch;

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
    return XZPref(XZKeyFullBleedVideo) ? 2 : %orig;
}
%end
%end

// Debug Log verified on iPhone13,4:
//   feedCell=428x843 super=428x843 win=428x926
// TikTok's feed cell and table/collection view stop 83pt short at the top of the tab bar.
// Stretch only the feed scroll container + cell down to full window height so videos play behind the glass tab bar.
%group XZFeedCellFull
%hook AWEFeedCellViewController
- (void)viewDidLayoutSubviews {
    %orig;
    if (!XZPref(XZKeyFullBleedVideo)) return;
    UIView *v = [(UIViewController *)self view];
    if (!v || !v.window || !v.superview) return;

    CGFloat winH = v.window.bounds.size.height;
    CGFloat gap = winH - v.superview.frame.size.height;
    if (gap > 20.0 && gap <= 120.0) {
        UIView *sup = v.superview;
        CGRect sf = sup.frame;
        sf.size.height = winH - sf.origin.y;
        sup.frame = sf;
        sup.clipsToBounds = NO;
        // Also expand the feed table/collection wrapper if it stops 83pt short.
        if (sup.superview && (winH - sup.superview.frame.size.height) > 20.0 && (winH - sup.superview.frame.size.height) <= 120.0) {
            CGRect pff = sup.superview.frame;
            pff.size.height = winH - pff.origin.y;
            sup.superview.frame = pff;
        }
    }

    if (fabs(v.frame.size.height - winH) > 1.0 && (winH - v.frame.size.height) <= 120.0) {
        CGRect vf = v.frame;
        vf.size.height = winH;
        v.frame = vf;
        if (!gLoggedFeedStretch) {
            gLoggedFeedStretch = YES;
            XZLog(@"stretched feedCell to %.0fx%.0f (win=%.0fx%.0f)", vf.size.width, vf.size.height, v.window.bounds.size.width, winH);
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

%ctor {
    int count = 0;
    if (NSClassFromString(@"TTKFeedInteractionPlayerContainerElement")) { %init(XZFeedPlayerBottom); count++; }
    if (NSClassFromString(@"AWEFeedCellViewController")) { %init(XZFeedCellFull); count++; }
    if (NSClassFromString(@"TTKRichContentPlayerViewController")) { %init(XZRichPlayerBottom); count++; }
    if (NSClassFromString(@"TTKStoryConfigImpl")) { %init(XZStoryBottomConfig); count++; }
    XZLog(@"full-bleed video hooks installed: %d (enabled=%d)", count, XZPref(XZKeyFullBleedVideo));
}
