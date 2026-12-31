#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "XZGlass.h"
#import "XZPrefs.h"

static const void *kXZChromeGlassKey = &kXZChromeGlassKey;
static const void *kXZChromeFrameKey = &kXZChromeFrameKey;

// Non-destructive liquid glass: applied directly to dedicated nav/search chrome.
// Primary CTA buttons (Follow, Login, Post, Share) are intentionally untouched so
// their contrast, icons, and colors never break.
static void xzApplyChromeGlass(UIView *view, BOOL circle, BOOL search) {
    if (!view || !view.window || view.hidden || view.alpha < 0.05 || XZIsOwnView(view)) return;

    UIVisualEffectView *glass = objc_getAssociatedObject(view, kXZChromeGlassKey);
    if (!XZGlassEnabled(XZKeyGlassButtons)) {
        if (glass) glass.hidden = YES;
        return;
    }

    CGSize size = view.bounds.size;
    if (size.width < 28 || size.height < 28) return;
    if (search) {
        if (size.height > 64) return;
    } else {
        if (size.height > 54 || size.width > 120) return;
    }

    if (!glass) {
        glass = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
        glass.userInteractionEnabled = NO;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        glass.layer.borderWidth = 0.5;
        glass.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
        objc_setAssociatedObject(view, kXZChromeGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (glass.superview != view) {
        [view insertSubview:glass atIndex:0];
    } else if (view.subviews.firstObject != glass) {
        [view sendSubviewToBack:glass];
    }

    CGRect bounds = view.bounds;
    NSValue *prev = objc_getAssociatedObject(view, kXZChromeFrameKey);
    if (!prev || !CGRectEqualToRect(prev.CGRectValue, bounds)) {
        glass.frame = bounds;
        BOOL isCapsule = !circle && (search || size.width > size.height + 6.0);
        XZShapeGlass(glass, bounds.size.height * 0.5, isCapsule);
        objc_setAssociatedObject(view, kXZChromeFrameKey, [NSValue valueWithCGRect:bounds], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    glass.hidden = NO;
    view.backgroundColor = UIColor.clearColor;
    view.opaque = NO;
}

%group XZNavIcon
%hook TUXNavBarIconButtonItemView
- (void)layoutSubviews {
    %orig;
    xzApplyChromeGlass((UIView *)self, YES, NO);
}
%end
%end

%group XZNavClose
%hook TUXNavBarCloseItemView
- (void)layoutSubviews {
    %orig;
    xzApplyChromeGlass((UIView *)self, YES, NO);
}
%end
%end

%group XZBackBtn
%hook TTKCustomBackButton
- (void)layoutSubviews {
    %orig;
    xzApplyChromeGlass((UIView *)self, YES, NO);
}
%end
%end

%group XZSearchEnt
%hook TTKSearchEntranceButton
- (void)layoutSubviews {
    %orig;
    xzApplyChromeGlass((UIView *)self, YES, NO);
}
%end
%end

%group XZDetailSearch
%hook TTKFeedDetailSearchButton
- (void)layoutSubviews {
    %orig;
    xzApplyChromeGlass((UIView *)self, YES, NO);
}
%end
%end

%group XZTuxSearch
%hook TUXSearchBar
- (void)layoutSubviews {
    %orig;
    xzApplyChromeGlass((UIView *)self, NO, YES);
}
%end
%end

%group XZAweSearch
%hook AWESearchBar
- (void)layoutSubviews {
    %orig;
    xzApplyChromeGlass((UIView *)self, NO, YES);
}
%end
%end

%group XZSearchCapsule
%hook TTKSearchBarCapsuleView
- (void)layoutSubviews {
    %orig;
    xzApplyChromeGlass((UIView *)self, NO, YES);
}
%end
%end

%ctor {
    if (NSClassFromString(@"TUXNavBarIconButtonItemView")) %init(XZNavIcon);
    if (NSClassFromString(@"TUXNavBarCloseItemView")) %init(XZNavClose);
    if (NSClassFromString(@"TTKCustomBackButton")) %init(XZBackBtn);
    if (NSClassFromString(@"TTKSearchEntranceButton")) %init(XZSearchEnt);
    if (NSClassFromString(@"TTKFeedDetailSearchButton")) %init(XZDetailSearch);
    if (NSClassFromString(@"TUXSearchBar")) %init(XZTuxSearch);
    if (NSClassFromString(@"AWESearchBar")) %init(XZAweSearch);
    if (NSClassFromString(@"TTKSearchBarCapsuleView")) %init(XZSearchCapsule);
}
