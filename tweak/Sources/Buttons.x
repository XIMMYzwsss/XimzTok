#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import <string.h>
#import "XZGlass.h"
#import "XZPrefs.h"
#import "XZLog.h"

static const void *kXZChromeGlassKey = &kXZChromeGlassKey;
static const void *kXZChromeFrameKey = &kXZChromeFrameKey;
static const void *kXZChromeTintColorKey = &kXZChromeTintColorKey;
static const void *kXZChromeSkipSigKey = &kXZChromeSkipSigKey;
static NSMutableSet<NSString *> *gLoggedClasses;

// Zero-allocation C class_getName check (eliminates NSStringFromClass heap churn in 000511.ips
// and preserves native iOS 26 circular Done checkmark glass inside XZSettingsNavigationController!).
static BOOL xzInsideExcludedArea(UIView *view) {
    if (XZIsOwnView(view)) return YES;
    BOOL insideFeedMain = NO;
    for (UIView *walk = view; walk; walk = walk.superview) {
        if ([walk isKindOfClass:UITabBar.class]) return YES;
        const char *cn = class_getName(object_getClass(walk));
        if (!cn) continue;
        if (cn[0] == 'X' && cn[1] == 'Z') return YES;
        if (strcmp(cn, "TTKTabBar") == 0
            || strcmp(cn, "TTKFakeTabBar") == 0
            || strstr(cn, ".TTKTabBar") != NULL
            || strstr(cn, "TabBarButton") != NULL
            || strstr(cn, "tabBarButton") != NULL
            || strstr(cn, "TabBarPlus") != NULL) {
            return YES;
        }
        // Exclude Home page top-left LIVE button & Home page top-right SEARCH button completely!
        if (strcmp(cn, "TTKFeedTabCornerItemView") == 0
            || strcmp(cn, "TTKSearchEntranceButton") == 0
            || strcmp(cn, "TTKSearchEntranceBar") == 0
            || strcmp(cn, "TTKTemplateSearchEntranceView") == 0
            || strcmp(cn, "AWELiveFeedEntranceView") == 0
            || strcmp(cn, "AWEFeedEntranceView") == 0
            || strcmp(cn, "AWELiveFeedEntranceBubbleView") == 0
            || strcmp(cn, "TTKStudioFeedEntranceView") == 0) {
            return YES;
        }
        // Surgically exclude ONLY the feed right-rail buttons (Like, Comment, Favorite/Bookmark,
        // Share, Avatar, Music disc) — WITHOUT blocking translucent pills/tags/anchors on the feed!
        if (strstr(cn, "PlayInteractionRight") != NULL
            || strstr(cn, "PlayInteractionUniteRight") != NULL
            || strstr(cn, "PlayInteractionUserAvatar") != NULL
            || strstr(cn, "PlayInteractionMusic") != NULL
            || strstr(cn, "AuthorUserNameButton") != NULL
            || strstr(cn, "BottomActionLike") != NULL
            || strstr(cn, "BottomActionComment") != NULL
            || strstr(cn, "BottomActionFavorite") != NULL
            || strstr(cn, "BottomActionShare") != NULL
            || strstr(cn, "DiggButton") != NULL
            || strstr(cn, "LikeButton") != NULL
            || strstr(cn, "CommentButton") != NULL
            || strstr(cn, "FavoriteButton") != NULL
            || strstr(cn, "FavouriteButton") != NULL
            || strstr(cn, "BookmarkButton") != NULL
            || strstr(cn, "CollectionButton") != NULL
            || strstr(cn, "ShareButton") != NULL) {
            return YES;
        }
        if (strstr(cn, "FeedInteractionMainView") != NULL || strstr(cn, "PlayInteractionView") != NULL) {
            insideFeedMain = YES;
        }
    }
    // Geometric guard for the feed right-side icon rail (Like / Comment / Favorite / Share column).
    if (insideFeedMain && view.window && view.bounds.size.width > 0 && view.bounds.size.width <= 76.0) {
        CGSize ws = view.window.bounds.size;
        CGRect inWin = [view convertRect:view.bounds toView:view.window];
        if (ws.width >= 250.0 && CGRectGetMidX(inWin) > ws.width - 76.0 && inWin.origin.y > 110.0) {
            return YES;
        }
    }
    return NO;
}

// Detect whether TikTok ALREADY installed its own native TUXLiquidGlassView / UIGlassEffect
// on or inside this view (e.g. "Edit profile" / "Share profile" buttons on My Profile!).
// If so, we hide our own glass pane so there are NEVER 2 stacked Liquid Glasses!
static BOOL xzHasDescendantNativeGlass(UIView *node, UIView *ourGlass, NSInteger depth) {
    if (!node || depth > 2) return NO;
    Class glassEffectCls = NSClassFromString(@"UIGlassEffect");
    for (UIView *sub in node.subviews) {
        if (sub == ourGlass || sub.hidden || sub.alpha < 0.02) continue;
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"LiquidGlass"]) return YES;
        if (glassEffectCls && [sub isKindOfClass:UIVisualEffectView.class]) {
            UIVisualEffect *eff = ((UIVisualEffectView *)sub).effect;
            if (eff && [eff isKindOfClass:glassEffectCls]) return YES;
        }
        if (xzHasDescendantNativeGlass(sub, ourGlass, depth + 1)) return YES;
    }
    return NO;
}

static BOOL xzAlreadyNativeGlass(UIView *view, UIView *ourGlass) {
    if ([view respondsToSelector:@selector(isLiquidGlassEnabled)]) {
        if (((BOOL (*)(id, SEL))objc_msgSend)(view, @selector(isLiquidGlassEnabled))) {
            return YES;
        }
    }
    SEL cfgSel = NSSelectorFromString(@"liquidGlassConfiguration");
    if ([view respondsToSelector:cfgSel]) {
        id cfg = ((id (*)(id, SEL))objc_msgSend)(view, cfgSel);
        if (cfg != nil) return YES;
    }
    return xzHasDescendantNativeGlass(view, ourGlass, 0);
}

static BOOL xzIsVisibleColor(UIColor *color) {
    return color && CGColorGetAlpha(color.CGColor) >= 0.03;
}

// Guarded background clearing so iOS 26+ ObservationTracking inside layoutSubviews is NEVER dirtied
// when the view is already clear!
static void xzClearViewBgIfNeeded(UIView *view, BOOL clearBorder) {
    if (!view) return;
    if (xzIsVisibleColor(view.backgroundColor)) view.backgroundColor = UIColor.clearColor;
    if (view.layer.backgroundColor && CGColorGetAlpha(view.layer.backgroundColor) >= 0.02) {
        view.layer.backgroundColor = UIColor.clearColor.CGColor;
    }
    if (clearBorder && view.layer.borderWidth != 0.0) view.layer.borderWidth = 0.0;
    if (view.opaque) view.opaque = NO;
}

static BOOL gClearingBgImage;

static UIColor *xzSampleImageCenterColor(UIImage *image) {
    if (!image) return nil;
    CGImageRef cg = image.CGImage;
    if (!cg) return nil;
    size_t w = CGImageGetWidth(cg);
    size_t h = CGImageGetHeight(cg);
    if (w < 2 || h < 2) return nil;
    uint8_t px[4] = {0, 0, 0, 0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, 1, 1, 8, 4, cs,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;
    // Draw the image scaled into 1x1 or offset so the center pixel lands in our 1x1 buffer
    CGFloat cx = (CGFloat)(w / 2);
    CGFloat cy = (CGFloat)(h / 2);
    CGContextDrawImage(ctx, CGRectMake(-cx, -cy, (CGFloat)w, (CGFloat)h), cg);
    CGContextRelease(ctx);
    if (px[3] < 8) return nil;
    CGFloat a = (CGFloat)px[3] / 255.0;
    return [UIColor colorWithRed:MIN(1.0, ((CGFloat)px[0] / 255.0) / a)
                           green:MIN(1.0, ((CGFloat)px[1] / 255.0) / a)
                            blue:MIN(1.0, ((CGFloat)px[2] / 255.0) / a)
                           alpha:a];
}

static UIColor *xzCaptureOriginalColor(UIView *view, UIView *glass) {
    if (xzIsVisibleColor(view.backgroundColor)) return view.backgroundColor;
    if (view.layer.backgroundColor) {
        UIColor *lc = [UIColor colorWithCGColor:view.layer.backgroundColor];
        if (xzIsVisibleColor(lc)) return lc;
    }

    // Many TikTok / AWEIMProfileRelationView buttons (Follow, Message, Profile CTAs) set their fill via
    // setBackgroundImage:forState: rather than backgroundColor, and reset it on profile re-entry!
    if ([view isKindOfClass:UIButton.class]) {
        UIButton *btn = (UIButton *)view;
        UIImage *bgImg = btn.currentBackgroundImage ?: [btn backgroundImageForState:UIControlStateNormal];
        if (bgImg) {
            UIColor *sampled = xzSampleImageCenterColor(bgImg);
            if (xzIsVisibleColor(sampled)) {
                gClearingBgImage = YES;
                [btn setBackgroundImage:nil forState:UIControlStateNormal];
                [btn setBackgroundImage:nil forState:UIControlStateHighlighted];
                [btn setBackgroundImage:nil forState:UIControlStateSelected];
                [btn setBackgroundImage:nil forState:UIControlStateDisabled];
                gClearingBgImage = NO;
                return sampled;
            }
        }
    }

    Class glassEffectCls = NSClassFromString(@"UIGlassEffect");
    CGSize size = view.bounds.size;
    // Check immediate full-size backdrop subview (including legacy UIBlurEffect pills & translucent dark views).
    for (UIView *sub in view.subviews) {
        if (sub == glass || sub.hidden || sub.alpha < 0.05) continue;
        if ([sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIControl.class]) {
            continue;
        }
        if (sub.bounds.size.width >= size.width * 0.82 && sub.bounds.size.height >= size.height * 0.72) {
            if ([sub isKindOfClass:UIVisualEffectView.class]) {
                UIVisualEffectView *vev = (UIVisualEffectView *)sub;
                if (vev.effect && (!glassEffectCls || ![vev.effect isKindOfClass:glassEffectCls])) {
                    vev.effect = nil;
                    vev.hidden = YES;
                    return [UIColor colorWithWhite:1.0 alpha:0.15];
                }
                continue;
            }
            if ([sub isKindOfClass:UIImageView.class]) continue;
            if (xzIsVisibleColor(sub.backgroundColor)) {
                UIColor *captured = sub.backgroundColor;
                sub.backgroundColor = UIColor.clearColor;
                sub.opaque = NO;
                sub.layer.backgroundColor = UIColor.clearColor.CGColor;
                return captured;
            }
            if (sub.layer.backgroundColor) {
                UIColor *lc = [UIColor colorWithCGColor:sub.layer.backgroundColor];
                if (xzIsVisibleColor(lc)) {
                    sub.layer.backgroundColor = UIColor.clearColor.CGColor;
                    return lc;
                }
            }
        }
    }

    // Check immediate full-size CALayer / CAShapeLayer backdrop fills used by translucent TikTok tags & pills.
    for (CALayer *subLayer in view.layer.sublayers) {
        if (subLayer == glass.layer || subLayer.hidden || subLayer.opacity < 0.05f) continue;
        if (subLayer.bounds.size.width >= size.width * 0.82 && subLayer.bounds.size.height >= size.height * 0.72) {
            if (subLayer.backgroundColor) {
                UIColor *lc = [UIColor colorWithCGColor:subLayer.backgroundColor];
                if (xzIsVisibleColor(lc)) {
                    subLayer.backgroundColor = UIColor.clearColor.CGColor;
                    return lc;
                }
            }
            if ([subLayer isKindOfClass:CAShapeLayer.class]) {
                CAShapeLayer *shape = (CAShapeLayer *)subLayer;
                if (shape.fillColor) {
                    UIColor *fc = [UIColor colorWithCGColor:shape.fillColor];
                    if (xzIsVisibleColor(fc)) {
                        shape.fillColor = UIColor.clearColor.CGColor;
                        return fc;
                    }
                }
            }
        }
    }

    return objc_getAssociatedObject(view, kXZChromeTintColorKey);
}

static UIColor *xzResolveEffectiveTintColor(UIColor *origColor) {
    if (!origColor) return nil;
    if (XZIsTikTokBrandRed(origColor, NULL)) {
        return XZAccentColor();
    }
    return origColor;
}

static UIVisualEffect *xzTintedGlassEffect(UIColor *origColor) {
    UIColor *effectiveColor = xzResolveEffectiveTintColor(origColor);
    Class glassCls = NSClassFromString(@"UIGlassEffect");
    if (glassCls && [glassCls respondsToSelector:@selector(effectWithStyle:)]) {
        UIVisualEffect *effect = ((UIVisualEffect *(*)(id, SEL, NSInteger))objc_msgSend)(glassCls, @selector(effectWithStyle:), 0);
        if (effect) {
            if ([effect respondsToSelector:@selector(setInteractive:)]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, @selector(setInteractive:), YES);
            }
            // Only tint saturated colored buttons; keep neutral dark/grey/white buttons
            // and textboxes pure, crystal-clear, see-through Liquid Glass!
            if (effectiveColor && [effect respondsToSelector:@selector(setTintColor:)]) {
                CGFloat h = 0, s = 0, b = 0, a = 0;
                BOOL hasHSB = [effectiveColor getHue:&h saturation:&s brightness:&b alpha:&a];
                if (hasHSB && s > 0.35 && b > 0.25) {
                    UIColor *tint = [effectiveColor colorWithAlphaComponent:0.50];
                    ((void (*)(id, SEL, id))objc_msgSend)(effect, @selector(setTintColor:), tint);
                }
            }
            return effect;
        }
    }
    return XZGlassEffect();
}

static void xzUpdateGlassTint(UIVisualEffectView *glass, UIColor *origColor) {
    if (!glass || !origColor) return;
    UIColor *effectiveColor = xzResolveEffectiveTintColor(origColor);
    glass.effect = xzTintedGlassEffect(effectiveColor);

    CGFloat h = 0, s = 0, b = 0, a = 0;
    BOOL hasHSB = [effectiveColor getHue:&h saturation:&s brightness:&b alpha:&a];
    // Keep contentView strictly clear so no muddy copy of the old background sits behind the glass.
    glass.contentView.backgroundColor = UIColor.clearColor;
    glass.backgroundColor = UIColor.clearColor;
    glass.opaque = NO;
    glass.layer.borderWidth = 0.5;
    glass.layer.borderColor = (hasHSB && s > 0.35)
        ? [effectiveColor colorWithAlphaComponent:0.55].CGColor
        : [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
}

static void xzClearBackdropSubviews(UIView *view, UIView *glass) {
    CGSize size = view.bounds.size;
    for (UIView *sub in view.subviews) {
        if (sub == glass || sub.hidden) continue;
        if ([sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIImageView.class] || [sub isKindOfClass:UIControl.class]) {
            continue;
        }
        if (sub.bounds.size.width >= size.width * 0.85 && sub.bounds.size.height >= size.height * 0.75) {
            xzClearViewBgIfNeeded(sub, NO);
        }
    }
}

// Recursively hide any smaller inner kXZChromeGlassKey pod when an outer button/container already has glass
// (universal fix for "small liquid glass circle inside a bigger liquid glass circle").
static void xzStripDescendantGlass(UIView *outerView, UIView *keepGlass, NSInteger depth) {
    if (!outerView || depth > 4) return;
    for (UIView *sub in outerView.subviews) {
        if (sub == keepGlass) continue;
        UIVisualEffectView *dg = objc_getAssociatedObject(sub, kXZChromeGlassKey);
        if (dg && dg != keepGlass && !dg.hidden) {
            dg.hidden = YES;
        }
        xzStripDescendantGlass(sub, keepGlass, depth + 1);
    }
}

static BOOL xzContainerHasSiblingOrNativeGlass(UIView *container, UIView *excludeBranch) {
    if (!container) return NO;
    if ([container respondsToSelector:@selector(isLiquidGlassEnabled)]) {
        if (((BOOL (*)(id, SEL))objc_msgSend)(container, @selector(isLiquidGlassEnabled))) return YES;
    }
    SEL cfgSel = NSSelectorFromString(@"liquidGlassConfiguration");
    if ([container respondsToSelector:cfgSel]) {
        if (((id (*)(id, SEL))objc_msgSend)(container, cfgSel) != nil) return YES;
    }
    Class glassEffectCls = NSClassFromString(@"UIGlassEffect");
    CGSize cs = container.bounds.size;
    BOOL compactButtonBox = (cs.width <= 96.0 && cs.height <= 96.0);
    for (UIView *sub in container.subviews) {
        if (sub == excludeBranch || sub.hidden || sub.alpha < 0.03) continue;
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"LiquidGlass"]) return YES;
        if ([sub isKindOfClass:UIVisualEffectView.class]) {
            UIVisualEffect *eff = ((UIVisualEffectView *)sub).effect;
            if (eff && ((glassEffectCls && [eff isKindOfClass:glassEffectCls]) || compactButtonBox)) {
                return YES;
            }
        }
        // Check 1 level deeper inside wrapper subviews (e.g. TUXButton._backgroundView -> UIGlassEffect)
        for (UIView *gsub in sub.subviews) {
            if (gsub == excludeBranch || gsub.hidden || gsub.alpha < 0.03) continue;
            NSString *gcls = NSStringFromClass(gsub.class);
            if ([gcls containsString:@"LiquidGlass"]) return YES;
            if ([gsub isKindOfClass:UIVisualEffectView.class]) {
                UIVisualEffect *eff = ((UIVisualEffectView *)gsub).effect;
                if (eff && ((glassEffectCls && [eff isKindOfClass:glassEffectCls]) || compactButtonBox)) {
                    return YES;
                }
            }
        }
    }
    return NO;
}

// Prevent ever stacking a second smaller liquid glass circle/pill inside an ancestor that already has glass.
static BOOL xzHasAncestorGlass(UIView *view) {
    UIView *prevBranch = view;
    for (UIView *walk = view.superview; walk; prevBranch = walk, walk = walk.superview) {
        UIVisualEffectView *ag = objc_getAssociatedObject(walk, kXZChromeGlassKey);
        if (ag && !ag.hidden) return YES;
        NSString *name = NSStringFromClass(walk.class);
        if ([name containsString:@"LiquidGlass"] || [name isEqualToString:@"TTKTabBar"]) return YES;
        CGSize ws = walk.bounds.size;
        if (ws.width > 0.0 && ws.width <= 320.0 && ws.height > 0.0 && ws.height <= 96.0) {
            if (xzContainerHasSiblingOrNativeGlass(walk, prevBranch)) return YES;
        }
    }
    return NO;
}

static BOOL xzIsStandaloneIconButtonCandidate(UIView *view) {
    if (![view isKindOfClass:UIButton.class]) return NO;
    UIButton *btn = (UIButton *)view;
    CGSize s = btn.bounds.size;
    if (s.width < 20.0 || s.height < 20.0 || s.width > 56.0 || s.height > 56.0) return NO;
    if (fabs(s.width - s.height) > 14.0) return NO;
    if (btn.currentTitle.length > 0 || [btn titleForState:UIControlStateNormal].length > 0) return NO;
    for (UIView *sub in btn.subviews) {
        if ([sub isKindOfClass:UILabel.class] && !sub.hidden && ((UILabel *)sub).text.length > 0) {
            return NO;
        }
    }
    BOOL hasIcon = (btn.currentImage != nil || [btn imageForState:UIControlStateNormal] != nil);
    if (!hasIcon) {
        for (UIView *sub in btn.subviews) {
            if ([sub isKindOfClass:UIImageView.class] && ((UIImageView *)sub).image != nil) {
                hasIcon = YES;
                break;
            }
        }
    }
    if (!hasIcon) return NO;

    // Wrap standalone icon buttons across the app (nav bars, profile headers, half-sheets, modals,
    // overlays, inbox/shop/studio headers) — while never wrapping inline table/collection cell buttons
    // (like tiny comment-like hearts) or inner buttons inside text input pills!
    for (UIView *w = btn.superview; w; w = w.superview) {
        if ([w isKindOfClass:UITableViewCell.class] || [w isKindOfClass:UICollectionViewCell.class]) {
            return NO;
        }
        NSString *wn = NSStringFromClass(w.class);
        if ([wn containsString:@"CommentInput"]
            || [wn containsString:@"FakeInputBar"]
            || [wn containsString:@"ChatInput"]
            || [wn containsString:@"SearchBar"]
            || [wn containsString:@"TextBgView"]) {
            return NO;
        }
    }
    return YES;
}

static void xzForceIconGlassPod(UIView *view);

static void xzApplyChromeGlass(UIView *view, BOOL circle, BOOL search) {
    if (!view || view.hidden || view.alpha < 0.05) return;
    UIVisualEffectView *glass = objc_getAssociatedObject(view, kXZChromeGlassKey);
    if (!XZPref(XZKeyGlass)) {
        if (glass && !glass.hidden) glass.hidden = YES;
        return;
    }

    CGSize size = view.bounds.size;
    if (size.width < 20 || size.height < 18) return;
    if (search) {
        if (size.height > 68) return;
    } else {
        if (size.height > 68 || size.width > 420) return;
    }

    // Fast path: if this view was already skipped/processed at the exact same bounds with
    // no visible background change, avoid walking superview/NSStringFromClass on every tick!
    if (glass) {
        NSValue *prevFrame = objc_getAssociatedObject(view, kXZChromeFrameKey);
        if (!glass.hidden && prevFrame && CGRectEqualToRect(prevFrame.CGRectValue, view.bounds)) {
            return;
        }
    } else {
        NSValue *skipSize = objc_getAssociatedObject(view, kXZChromeSkipSigKey);
        if (skipSize && CGSizeEqualToSize(skipSize.CGSizeValue, size) && !xzIsVisibleColor(view.backgroundColor)) {
            return;
        }
    }

    if (xzInsideExcludedArea(view)) {
        if (glass && !glass.hidden) glass.hidden = YES;
        objc_setAssociatedObject(view, kXZChromeSkipSigKey, [NSValue valueWithCGSize:size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    // Never double-stack glass if TikTok added its own TUXLiquidGlassView (fixes My Profile double glass!)
    // or if an ancestor already has Liquid Glass!
    if (xzAlreadyNativeGlass(view, glass) || xzHasAncestorGlass(view)) {
        if (glass && !glass.hidden) glass.hidden = YES;
        objc_setAssociatedObject(view, kXZChromeSkipSigKey, [NSValue valueWithCGSize:size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    UIColor *origColor = xzCaptureOriginalColor(view, glass);
    if (!xzIsVisibleColor(origColor)) {
        if (!search && xzIsStandaloneIconButtonCandidate(view)) {
            xzForceIconGlassPod(view);
            return;
        }
        if (glass && !glass.hidden) glass.hidden = YES;
        objc_setAssociatedObject(view, kXZChromeSkipSigKey, [NSValue valueWithCGSize:size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    objc_setAssociatedObject(view, kXZChromeSkipSigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UIColor *prevColor = objc_getAssociatedObject(view, kXZChromeTintColorKey);
    BOOL colorChanged = !prevColor || ![prevColor isEqual:origColor];
    if (colorChanged) {
        objc_setAssociatedObject(view, kXZChromeTintColorKey, origColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (!glass) {
        glass = [[UIVisualEffectView alloc] initWithEffect:xzTintedGlassEffect(origColor)];
        glass.userInteractionEnabled = NO;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        glass.layer.zPosition = -1;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        objc_setAssociatedObject(view, kXZChromeGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        colorChanged = YES;
    }

    if (colorChanged) {
        xzUpdateGlassTint(glass, origColor);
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
    if (glass.hidden) glass.hidden = NO;
    xzClearViewBgIfNeeded(view, YES);
    xzClearBackdropSubviews(view, glass);
    xzStripDescendantGlass(view, glass, 0);

    NSString *clsName = NSStringFromClass(view.class);
    if (!gLoggedClasses) gLoggedClasses = [NSMutableSet set];
    if (gLoggedClasses.count < 20 && ![gLoggedClasses containsObject:clsName]) {
        [gLoggedClasses addObject:clsName];
        XZLog(@"glass button: %@ (%.0fx%.0f)", clsName, size.width, size.height);
    }
}

// Broad backgrounded-button coverage via UIButton base class.
// Hooks didMoveToWindow, layoutSubviews, setBackgroundColor:, setBackgroundImage:forState:,
// and addSubview: so buttons NEVER revert to default when leaving & re-entering a screen!
%hook UIButton
- (void)didMoveToWindow {
    %orig;
    xzApplyChromeGlass((UIView *)self, NO, NO);
}
- (void)layoutSubviews {
    %orig;
    xzApplyChromeGlass((UIView *)self, NO, NO);
}
- (void)addSubview:(UIView *)subview {
    %orig;
    UIVisualEffectView *glass = objc_getAssociatedObject(self, kXZChromeGlassKey);
    if (glass && subview != glass) {
        // If TikTok dynamically adds its own TUXLiquidGlassView after we attached ours, hide ours immediately!
        if ([NSStringFromClass(subview.class) containsString:@"LiquidGlass"]) {
            if (!glass.hidden) glass.hidden = YES;
            return;
        }
        if (glass.superview == self && ((UIView *)self).subviews.firstObject != glass) {
            [self sendSubviewToBack:glass];
        }
    }
}
- (void)setBackgroundColor:(UIColor *)color {
    if (XZPref(XZKeyGlass) && xzIsVisibleColor(color) && !xzInsideExcludedArea(self)) {
        UIColor *prev = objc_getAssociatedObject(self, kXZChromeTintColorKey);
        BOOL changed = !prev || ![prev isEqual:color];
        if (changed) {
            objc_setAssociatedObject(self, kXZChromeTintColorKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIVisualEffectView *glass = objc_getAssociatedObject(self, kXZChromeGlassKey);
        if (glass) {
            if (changed) xzUpdateGlassTint(glass, color);
            if (glass.hidden) glass.hidden = NO;
            if (glass.superview != self) [self insertSubview:glass atIndex:0];
            %orig(UIColor.clearColor);
            return;
        }
    }
    %orig;
}
- (void)setBackgroundImage:(UIImage *)image forState:(UIControlState)state {
    if (!gClearingBgImage && image && XZPref(XZKeyGlass) && !xzInsideExcludedArea(self)) {
        UIColor *sampled = xzSampleImageCenterColor(image);
        if (xzIsVisibleColor(sampled)) {
            objc_setAssociatedObject(self, kXZChromeTintColorKey, sampled, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            UIVisualEffectView *glass = objc_getAssociatedObject(self, kXZChromeGlassKey);
            if (glass) {
                xzUpdateGlassTint(glass, sampled);
                if (glass.hidden) glass.hidden = NO;
                if (glass.superview != self) [self insertSubview:glass atIndex:0];
                %orig(nil, state);
                return;
            }
        }
    }
    %orig;
}
%end

// Non-UIButton UIControl pills/chips across TikTok (translucent tags, filter pills, interactive badges)
%hook UIControl
- (void)didMoveToWindow {
    %orig;
    if ([self isKindOfClass:UIButton.class] || [self isKindOfClass:UITextField.class] || [self isKindOfClass:UISwitch.class] || [self isKindOfClass:UISegmentedControl.class]) {
        return;
    }
    UIView *v = (UIView *)self;
    if (v.layer.cornerRadius >= 4.0 || v.clipsToBounds) {
        xzApplyChromeGlass(v, NO, NO);
    }
}
- (void)layoutSubviews {
    %orig;
    if ([self isKindOfClass:UIButton.class] || [self isKindOfClass:UITextField.class] || [self isKindOfClass:UISwitch.class] || [self isKindOfClass:UISegmentedControl.class]) {
        return;
    }
    UIView *v = (UIView *)self;
    if (v.layer.cornerRadius >= 4.0 || v.clipsToBounds) {
        xzApplyChromeGlass(v, NO, NO);
    }
}
%end

// Safe now that xzHasAncestorGlass prevents ever placing a second glass pill inside
// a search bar, comment input bar, or DM input bar that already has liquid glass!
%hook UITextField
- (void)didMoveToWindow {
    %orig;
    xzApplyChromeGlass((UIView *)self, NO, YES);
}
- (void)layoutSubviews {
    %orig;
    xzApplyChromeGlass((UIView *)self, NO, YES);
}
%end

// Force sleek circular/pill Liquid Glass pods behind standalone TikTok top/nav/profile icon buttons
// (even when their default background is clear), while keeping feed right-rail Like/Comment/Fav/Share excluded!
static void xzForceIconGlassPod(UIView *view) {
    if (!view || view.hidden || view.alpha < 0.05) return;
    UIVisualEffectView *glass = objc_getAssociatedObject(view, kXZChromeGlassKey);
    if (!XZPref(XZKeyGlass)) {
        if (glass && !glass.hidden) glass.hidden = YES;
        return;
    }
    CGSize s = view.bounds.size;
    if (s.width < 20.0 || s.height < 20.0 || s.width > 120.0 || s.height > 64.0) return;

    CGFloat podH = MIN(s.height, 40.0);
    CGFloat podW = (fabs(s.width - s.height) <= 10.0) ? podH : MIN(s.width, s.width - 2.0);
    CGRect podRect = CGRectMake((s.width - podW) * 0.5, (s.height - podH) * 0.5, podW, podH);
    if (glass && !glass.hidden && glass.superview == view) {
        NSValue *prev = objc_getAssociatedObject(view, kXZChromeFrameKey);
        if (prev && CGRectEqualToRect(prev.CGRectValue, podRect)) {
            return;
        }
    }

    if (xzInsideExcludedArea(view) || xzHasAncestorGlass(view) || xzAlreadyNativeGlass(view, glass)) {
        if (glass && !glass.hidden) glass.hidden = YES;
        return;
    }

    if (!glass) {
        glass = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
        glass.userInteractionEnabled = NO;
        glass.layer.zPosition = -1;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        glass.contentView.backgroundColor = UIColor.clearColor;
        glass.layer.borderWidth = 0.5;
        glass.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
        objc_setAssociatedObject(view, kXZChromeGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != view) [view insertSubview:glass atIndex:0];
    else if (view.subviews.firstObject != glass) [view sendSubviewToBack:glass];

    NSValue *prev = objc_getAssociatedObject(view, kXZChromeFrameKey);
    if (!prev || !CGRectEqualToRect(prev.CGRectValue, podRect)) {
        glass.frame = podRect;
        BOOL isCircle = fabs(podW - podH) <= 6.0;
        XZShapeGlass(glass, podH * 0.5, !isCircle);
        objc_setAssociatedObject(view, kXZChromeFrameKey, [NSValue valueWithCGRect:podRect], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.hidden) glass.hidden = NO;
    xzClearViewBgIfNeeded(view, NO);
    xzClearBackdropSubviews(view, glass);
    xzStripDescendantGlass(view, glass, 0);
}

// Universal native-glass observer: whenever TikTok dynamically inserts a native UIGlassEffect
// UIVisualEffectView inside a button/icon container, hide any smaller inner XimzTok glass circle!
%hook UIVisualEffectView
- (void)didMoveToSuperview {
    %orig;
    if (!XZPref(XZKeyGlass)) return;
    UIView *sup = self.superview;
    if (!sup || XZIsOwnView(self)) return;
    Class glassEffectCls = NSClassFromString(@"UIGlassEffect");
    if (self.effect && glassEffectCls && [self.effect isKindOfClass:glassEffectCls]) {
        CGSize ss = sup.bounds.size;
        if (ss.width <= 320.0 && ss.height <= 96.0) {
            UIVisualEffectView *ownOnSup = objc_getAssociatedObject(sup, kXZChromeGlassKey);
            if (ownOnSup && ownOnSup != self && !ownOnSup.hidden) {
                ownOnSup.hidden = YES;
            }
            xzStripDescendantGlass(sup, (UIView *)self, 0);
            if (sup.superview && sup.superview.bounds.size.width <= 120.0 && sup.superview.bounds.size.height <= 96.0) {
                xzStripDescendantGlass(sup.superview, (UIView *)self, 0);
            }
        }
    }
}
%end

// Navigation, profile, sheet, and action icon buttons -> circular/pill Liquid Glass pods!
// (Home top-left LIVE and Home top-right SEARCH are explicitly excluded via xzInsideExcludedArea.)
%group XZTuxSwiftNavIcon
%hook _TtC8TUXSwift27TUXNavBarIconButtonItemView
- (void)didMoveToWindow { %orig; xzForceIconGlassPod((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceIconGlassPod((UIView *)self); }
%end
%end

%group XZTuxSwiftNavClose
%hook _TtC8TUXSwift22TUXNavBarCloseItemView
- (void)didMoveToWindow { %orig; xzForceIconGlassPod((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceIconGlassPod((UIView *)self); }
%end
%end

%group XZTuxSwiftNavImage
%hook _TtC8TUXSwift22TUXNavBarImageItemView
- (void)didMoveToWindow { %orig; xzForceIconGlassPod((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceIconGlassPod((UIView *)self); }
%end
%end

%group XZTuxNavPosBtn
%hook TUXNavBarPositionButton
- (void)didMoveToWindow { %orig; xzForceIconGlassPod((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceIconGlassPod((UIView *)self); }
%end
%end

%group XZBackBtn
%hook TTKCustomBackButton
- (void)didMoveToWindow { %orig; xzForceIconGlassPod((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceIconGlassPod((UIView *)self); }
%end
%end

%group XZDetailSearch
%hook TTKFeedDetailSearchButton
- (void)didMoveToWindow { %orig; xzForceIconGlassPod((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceIconGlassPod((UIView *)self); }
%end
%end

%group XZAgeNav
%hook TTKAgeGateV2NavButton
- (void)didMoveToWindow { %orig; xzForceIconGlassPod((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceIconGlassPod((UIView *)self); }
%end
%end

%group XZAnchorClose
%hook TTKECAnchorPanelCloseButton
- (void)didMoveToWindow { %orig; xzForceIconGlassPod((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceIconGlassPod((UIView *)self); }
%end
%end

%group XZShareDismissBtn
%hook TTKShareDismissButton
- (void)didMoveToWindow { %orig; xzForceIconGlassPod((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceIconGlassPod((UIView *)self); }
%end
%end

static UIView *xzSafeIvarView(id owner, NSString *key) {
    if (!owner || !key) return nil;
    Ivar iv = class_getInstanceVariable(object_getClass(owner), key.UTF8String);
    if (!iv) return nil;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || enc[0] != '@') return nil;
    id val = object_getIvar(owner, iv);
    return [val isKindOfClass:UIView.class] ? (UIView *)val : nil;
}

static id xzSafeIvarObject(id owner, const char *key) {
    if (!owner || !key) return nil;
    Ivar iv = class_getInstanceVariable(object_getClass(owner), key);
    if (!iv) return nil;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || enc[0] != '@') return nil;
    return object_getIvar(owner, iv);
}

// Find the actual rounded input pill INSIDE an input bar (never the outer full-width row!).
// Searches up to depth 6 for deeply nested SwiftUI/component comment & DM bars,
// and stops immediately after applying glass once so no double stacked glass appears.
static BOOL xzGlassInputPills(UIView *root, NSInteger depth) {
    if (!root || depth > 6 || !XZPref(XZKeyGlass)) return NO;
    if (xzInsideExcludedArea(root) || xzHasAncestorGlass(root)) return NO;
    CGSize rs = root.bounds.size;
    BOOL isRoundedOrField = root.layer.cornerRadius >= 8.0
        || [root isKindOfClass:UITextField.class]
        || [root isKindOfClass:UITextView.class];
    BOOL isFullWidthOuterRow = root.superview && rs.width >= root.superview.bounds.size.width * 0.96 && root.layer.cornerRadius < 8.0;
    if (depth > 0 && !isFullWidthOuterRow && isRoundedOrField && rs.width >= 90.0 && rs.height >= 26.0 && rs.height <= 64.0) {
        UIColor *bg = xzCaptureOriginalColor(root, objc_getAssociatedObject(root, kXZChromeGlassKey));
        if (xzIsVisibleColor(bg)) {
            xzApplyChromeGlass(root, NO, YES);
            return YES;
        }
    }
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha < 0.05) continue;
        if ([sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIImageView.class] || [sub isKindOfClass:UIVisualEffectView.class]) {
            continue;
        }
        if (xzGlassInputPills(sub, depth + 1)) return YES;
    }
    return NO;
}

static void xzGlassInputPillsSoon(UIView *view) {
    if (!view || !XZPref(XZKeyGlass)) return;
    xzGlassInputPills(view, 0);
    __weak UIView *weakView = view;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *v = weakView;
        if (v && v.window) xzGlassInputPills(v, 0);
    });
}

// Search bars — target the REAL inner pill ivars found in MusicallyCore 48.3.0!
%group XZTuxSearch
%hook TUXSearchBar
- (void)layoutSubviews {
    %orig;
    UIView *pill = xzSafeIvarView(self, @"_searchFieldBackgroundView");
    if (pill) xzApplyChromeGlass(pill, NO, YES);
    else xzApplyChromeGlass((UIView *)self, NO, YES);
}
%end
%end

%group XZAweSearch
%hook AWESearchBar
- (void)layoutSubviews {
    %orig;
    UIView *field = xzSafeIvarView(self, @"_ownSearchField");
    if (field) xzApplyChromeGlass(field, NO, YES);
    else xzApplyChromeGlass((UIView *)self, NO, YES);
}
%end
%end

%group XZCommonSearch
%hook AWECommonSearchBar
- (void)layoutSubviews {
    %orig;
    UIView *content = xzSafeIvarView(self, @"_contentView");
    if (content) xzApplyChromeGlass(content, NO, YES);
    else xzApplyChromeGlass((UIView *)self, NO, YES);
}
%end
%end

%group XZIMSearch
%hook AWEIMDirectTranspondSearchBar
- (void)layoutSubviews {
    %orig;
    UIView *content = xzSafeIvarView(self, @"_contentView") ?: xzSafeIvarView(self, @"_searchFieldBackgroundView");
    if (content) xzApplyChromeGlass(content, NO, YES);
    else xzGlassInputPills((UIView *)self, 0);
}
%end
%end

%group XZShareSearch
%hook TTKCIShareMoreSearchBar
- (void)layoutSubviews {
    %orig;
    UIView *content = xzSafeIvarView(self, @"_contentView") ?: xzSafeIvarView(self, @"_searchFieldBackgroundView");
    if (content) xzApplyChromeGlass(content, NO, YES);
    else xzGlassInputPills((UIView *)self, 0);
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

// TUX / TTK / AWE Swift & ObjC backgrounded buttons, chips, segmented controls
%group XZTuxButton
%hook TUXButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTuxSwiftButton
%hook _TtC8TUXSwift14TUXSwiftButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTuxSurfaceButton
%hook _TtC8TUXSwift16TUXSurfaceButton
- (void)didMoveToWindow { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTuxSurfaceClose
%hook _TtC8TUXSwift21TUXSurfaceCloseButton
- (void)didMoveToWindow { %orig; xzForceIconGlassPod((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceIconGlassPod((UIView *)self); }
%end
%end

%group XZTuxChip
%hook _TtC8TUXSwift7TUXChip
- (void)didMoveToWindow { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTuxChipCell
%hook TUXChipCollectionCell
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTuxSeg
%hook TUXSegmentedControl
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZStudioTuxBtn
%hook TTKStudioTUXButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZRelationButton
%hook TTKRelationButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZNaviPill
%hook TTKNaviPillButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZInboxFilter
%hook TTKInboxFilterButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZDetailsAction
%hook TTKDetailsActionButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZCommentSearch
%hook TTKCommentSearchEntranceButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZCommentReply
%hook TTKCommentInteractionReplyButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZProductCardBtn
%hook TTKECProductCardButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZScrollTop
%hook TTKECScrollToTopButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZSEAScrollTop
%hook TTKECSEAScrollToTopButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZCapCutEnt
%hook TTKCapCutEntranceButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZAutoCutEnt
%hook TTKAutoCutEntranceButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTacoBot
%hook AWEFeedTikBotButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

// Force pure see-through Liquid Glass on known exact input pill classes:
//   1. TTKCommentPanelFakeInputBarView._textBgView (the pre-tap collapsed comment bar!)
//   2. _TtC17TikTokCommentImpl10TextBgView (the active/post-tap comment bar!)
//   3. AWEIMChatRoomBlurrableBackgroundView (the DM / Messages chat input bar!)
static void xzForceGlassPill(UIView *view) {
    if (!view || view.hidden || view.alpha < 0.05) return;
    if (xzInsideExcludedArea(view)) return;
    UIVisualEffectView *glass = objc_getAssociatedObject(view, kXZChromeGlassKey);
    if (!XZPref(XZKeyGlass)) {
        if (glass && !glass.hidden) glass.hidden = YES;
        return;
    }

    if (!glass) {
        glass = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
        glass.userInteractionEnabled = NO;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        glass.contentView.backgroundColor = UIColor.clearColor;
        glass.layer.borderWidth = 0.5;
        glass.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
        objc_setAssociatedObject(view, kXZChromeGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != view) [view insertSubview:glass atIndex:0];
    else if (view.subviews.firstObject != glass) [view sendSubviewToBack:glass];

    CGRect bounds = view.bounds;
    if (bounds.size.width >= 40.0 && bounds.size.height >= 20.0 && bounds.size.height <= 84.0) {
        NSValue *prev = objc_getAssociatedObject(view, kXZChromeFrameKey);
        if (!prev || !CGRectEqualToRect(prev.CGRectValue, bounds)) {
            glass.frame = bounds;
            XZShapeGlass(glass, bounds.size.height * 0.5, YES);
            objc_setAssociatedObject(view, kXZChromeFrameKey, [NSValue valueWithCGRect:bounds], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (!CGRectEqualToRect(glass.frame, bounds)) {
        glass.frame = bounds;
    }
    if (glass.hidden) glass.hidden = NO;
    xzClearViewBgIfNeeded(view, YES);
    CGSize size = bounds.size;
    for (UIView *sub in view.subviews) {
        if (sub == glass || sub.hidden) continue;
        if ([sub isKindOfClass:UIVisualEffectView.class]) {
            UIVisualEffectView *vev = (UIVisualEffectView *)sub;
            if (!vev.hidden) vev.hidden = YES;
            if (vev.effect != nil) vev.effect = nil;
        } else if (![sub isKindOfClass:UILabel.class] && ![sub isKindOfClass:UIImageView.class]
                   && ![sub isKindOfClass:UIControl.class] && ![sub isKindOfClass:UITextView.class]
                   && ![sub isKindOfClass:UITextField.class]
                   && size.width > 0 && sub.bounds.size.width >= size.width * 0.85 && sub.bounds.size.height >= size.height * 0.75) {
            xzClearViewBgIfNeeded(sub, NO);
        }
    }
}

static BOOL gLoggedCommentBg;
static BOOL gLoggedFakeCommentBg;

static void xzGlassFakeCommentBar(id fakeBarObj) {
    if (!fakeBarObj) return;
    UIView *fakeBar = [fakeBarObj isKindOfClass:UIView.class] ? (UIView *)fakeBarObj : nil;
    // When full-screen video is active inside Profile / Favorites / Reposts detail feed,
    // clear the outer full-width FakeInputBar row backdrop so the expanded video shines behind the pill!
    if (fakeBar && XZPref(XZKeyFullBleedVideo)) {
        for (UIView *w = fakeBar.superview; w; w = w.superview) {
            const char *cn = class_getName(object_getClass(w));
            if (cn && strcmp(cn, "TTKFeedBottomBarContainerView") == 0) {
                xzClearViewBgIfNeeded(fakeBar, NO);
                xzClearViewBgIfNeeded(w, NO);
                break;
            }
            if ([w isKindOfClass:UIWindow.class]) break;
        }
    }
    if (!XZPref(XZKeyGlass)) return;
    UIView *textBg = xzSafeIvarView(fakeBarObj, @"_textBgView");
    SEL textBgSel = NSSelectorFromString(@"textBgView");
    if (!textBg && textBgSel && [fakeBarObj respondsToSelector:textBgSel]) {
        @try {
            id v = ((id (*)(id, SEL))objc_msgSend)(fakeBarObj, textBgSel);
            if ([v isKindOfClass:UIView.class]) textBg = (UIView *)v;
        } @catch (__unused NSException *ex) {
        }
    }
    if (textBg) {
        xzForceGlassPill(textBg);
        if (!gLoggedFakeCommentBg && textBg.bounds.size.width > 50.0) {
            gLoggedFakeCommentBg = YES;
            XZLog(@"forced glass on FakeInputBar textBgView %.0fx%.0f", textBg.bounds.size.width, textBg.bounds.size.height);
        }
    } else if (fakeBar) {
        xzGlassInputPills(fakeBar, 0);
    }
}

// Direct hook on TTKCommentPanelFakeInputBarView — the collapsed comment bar shown BEFORE tapping to type!
%group XZFakeCommentInputBar
%hook TTKCommentPanelFakeInputBarView
- (void)p_setupUI {
    %orig;
    xzGlassFakeCommentBar(self);
}
- (void)updateWithConfig:(id)config {
    %orig;
    xzGlassFakeCommentBar(self);
}
- (void)didMoveToWindow {
    %orig;
    xzGlassFakeCommentBar(self);
}
- (void)layoutSubviews {
    %orig;
    xzGlassFakeCommentBar(self);
}
%end
%end

%group XZCommentInputComponent
%hook TTKCommentInputViewComponent
- (void)containerViewDidLoad {
    %orig;
    xzGlassFakeCommentBar(xzSafeIvarView(self, @"_fakeInputBarView"));
}
- (void)containerViewWillAppear {
    %orig;
    xzGlassFakeCommentBar(xzSafeIvarView(self, @"_fakeInputBarView"));
}
- (void)containerViewDidAppear {
    %orig;
    xzGlassFakeCommentBar(xzSafeIvarView(self, @"_fakeInputBarView"));
}
- (void)containerViewDidLayoutSubviews {
    %orig;
    xzGlassFakeCommentBar(xzSafeIvarView(self, @"_fakeInputBarView"));
}
- (void)configCommentInputView {
    %orig;
    xzGlassFakeCommentBar(xzSafeIvarView(self, @"_fakeInputBarView"));
}
%end
%end

// Feed translucent pills, anchor tags, bottom banners, and standard buttons discovered in MusicallyCore 48.3.0
%group XZAnchorCarousel
%hook TTKAnchorCarouselView
- (void)layoutSubviews {
    %orig;
    UIView *container = xzSafeIvarView(self, @"_containerView");
    if (container && container.bounds.size.width >= 22.0) {
        xzApplyChromeGlass(container, NO, NO);
    } else {
        xzApplyChromeGlass((UIView *)self, NO, NO);
    }
}
%end
%end

%group XZFeedAnchorCustom
%hook TTKFeedAnchorCommonTemplateCustomView
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZFeedBottomTag
%hook TTKFeedBottomTagView
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

// Force pure see-through Liquid Glass on full-width video bottom bars ("Search · ...", "Playlist · ...",
// UCI Shows bar, Drama/Series bar) AND quick Playlist popup cards — hiding _backgroundGradientLayer!
static void xzHideBarGradientLayers(id barObj, UIView *view, UIView *glass) {
    if (barObj) {
        id gl = xzSafeIvarObject(barObj, "_backgroundGradientLayer");
        if ([gl isKindOfClass:CALayer.class]) {
            CALayer *ly = (CALayer *)gl;
            if (!ly.hidden) ly.hidden = YES;
            if (ly.opacity > 0.001f) ly.opacity = 0.0f;
        }
    }
    if (view) {
        CGSize s = view.bounds.size;
        for (CALayer *ly in view.layer.sublayers) {
            if (ly == glass.layer || ly.hidden) continue;
            if ([ly isKindOfClass:CAGradientLayer.class] && ly.bounds.size.width >= s.width * 0.80) {
                ly.hidden = YES;
                ly.opacity = 0.0f;
            }
        }
    }
}

static void xzClearBarBackdropsDeep(UIView *node, UIView *glass, CGSize barSize, NSInteger depth) {
    if (!node || depth > 3 || barSize.width < 40.0) return;
    Class glassEffectCls = NSClassFromString(@"UIGlassEffect");
    for (UIView *sub in node.subviews) {
        if (sub == glass || sub.hidden) continue;
        if ([sub isKindOfClass:UILabel.class]) continue;
        // Keep small leading/trailing icons (16x16..32x32), but hide full-bar 9-slice backdrop UIImageViews!
        if ([sub isKindOfClass:UIImageView.class]) {
            if (sub.bounds.size.width >= barSize.width * 0.82 && sub.bounds.size.height >= barSize.height * 0.72) {
                sub.hidden = YES;
                sub.alpha = 0.0;
            }
            continue;
        }
        // Do not wipe small trailing CTA pills (e.g. "Next episode" button), only full-bar backdrops!
        if (sub.bounds.size.width >= barSize.width * 0.82 && sub.bounds.size.height >= barSize.height * 0.72) {
            if ([sub isKindOfClass:UIVisualEffectView.class]) {
                UIVisualEffectView *vev = (UIVisualEffectView *)sub;
                if (!glassEffectCls || ![vev.effect isKindOfClass:glassEffectCls]) {
                    if (vev.effect != nil) vev.effect = nil;
                    if (!vev.hidden) vev.hidden = YES;
                }
                continue;
            }
            xzClearViewBgIfNeeded(sub, NO);
            xzHideBarGradientLayers(sub, sub, glass);
            xzClearBarBackdropsDeep(sub, glass, barSize, depth + 1);
        }
    }
}

static void xzClearBarWrapperAncestors(UIView *barView, UIView *glass) {
    if (!barView) return;
    CGSize bs = barView.bounds.size;
    UIView *child = barView;
    int hops = 0;
    for (UIView *sup = barView.superview; sup && hops < 3; child = sup, sup = sup.superview, hops++) {
        CGSize ss = sup.bounds.size;
        if (ss.height > 96.0) break;
        xzClearViewBgIfNeeded(sup, NO);
        xzHideBarGradientLayers(sup, sup, glass);
        UIView *colBg = xzSafeIvarView(sup, @"_coloredBackgroundView");
        if (colBg && !colBg.hidden) { xzClearViewBgIfNeeded(colBg, NO); colBg.hidden = YES; }
        UIView *sep = xzSafeIvarView(sup, @"_separationView");
        if (sep && !sep.hidden) sep.hidden = YES;
        for (UIView *sib in sup.subviews) {
            if (sib == child || sib == glass || sib.hidden) continue;
            if ([sib isKindOfClass:UILabel.class] || [sib isKindOfClass:UIControl.class]) continue;
            if (bs.width > 40.0 && sib.bounds.size.width >= bs.width * 0.82 && sib.bounds.size.height >= bs.height * 0.70) {
                if ([sib isKindOfClass:UIImageView.class]) {
                    sib.hidden = YES;
                } else {
                    xzClearViewBgIfNeeded(sib, NO);
                    xzHideBarGradientLayers(sib, sib, glass);
                }
            }
        }
    }
}

static BOOL xzContainsDedicatedInnerBar(UIView *container, NSInteger depth) {
    if (!container || depth > 3) return NO;
    for (UIView *sub in container.subviews) {
        if (sub.hidden || sub.alpha < 0.05) continue;
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"BannerBodyControl"]
            || [cls isEqualToString:@"TTKPlaylistPanelView"]
            || [cls isEqualToString:@"TTKFeedPlaylistBarView"]
            || [cls isEqualToString:@"TTKFeedPlaylistBannerView"]
            || [cls isEqualToString:@"TTKFeedDetailSearchBar"]) {
            return YES;
        }
        if (xzContainsDedicatedInnerBar(sub, depth + 1)) return YES;
    }
    return NO;
}

static void xzForceBarOrCardGlass(UIView *view) {
    if (!view || view.hidden || view.alpha < 0.05) return;
    UIVisualEffectView *glass = objc_getAssociatedObject(view, kXZChromeGlassKey);
    if (xzInsideExcludedArea(view) || xzHasAncestorGlass(view) || xzAlreadyNativeGlass(view, glass)) {
        if (glass && !glass.hidden) glass.hidden = YES;
        return;
    }
    if (!XZPref(XZKeyGlass)) {
        if (glass && !glass.hidden) glass.hidden = YES;
        return;
    }
    CGSize s = view.bounds.size;
    if (s.width < 48.0 || s.height < 20.0 || s.height > 160.0) return;

    if (!glass) {
        glass = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
        glass.userInteractionEnabled = NO;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        glass.layer.zPosition = -1;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        glass.contentView.backgroundColor = UIColor.clearColor;
        glass.layer.borderWidth = 0.5;
        glass.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        objc_setAssociatedObject(view, kXZChromeGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != view) [view insertSubview:glass atIndex:0];
    else if (view.subviews.firstObject != glass) [view sendSubviewToBack:glass];

    BOOL edgeToEdge = (view.window && s.width >= view.window.bounds.size.width - 4.0 && view.layer.cornerRadius < 4.0);
    CGRect glassRect = edgeToEdge ? CGRectInset(view.bounds, 6.0, 2.0) : view.bounds;
    if (glass && !glass.hidden && glass.superview == view) {
        NSValue *prevCheck = objc_getAssociatedObject(view, kXZChromeFrameKey);
        if (prevCheck && CGRectEqualToRect(prevCheck.CGRectValue, glassRect)) {
            xzClearViewBgIfNeeded(view, NO);
            xzClearBarBackdropsDeep(view, glass, s, 0);
            xzClearBarWrapperAncestors(view, glass);
            return;
        }
    }
    CGFloat radius = (view.layer.cornerRadius >= 6.0) ? view.layer.cornerRadius : MIN(16.0, glassRect.size.height * 0.5);
    NSValue *prev = objc_getAssociatedObject(view, kXZChromeFrameKey);
    if (!prev || !CGRectEqualToRect(prev.CGRectValue, glassRect)) {
        glass.frame = glassRect;
        BOOL isCapsule = (radius >= glassRect.size.height * 0.45);
        XZShapeGlass(glass, radius, isCapsule);
        objc_setAssociatedObject(view, kXZChromeFrameKey, [NSValue valueWithCGRect:glassRect], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.hidden) glass.hidden = NO;
    xzHideBarGradientLayers(view, view, glass);
    xzClearViewBgIfNeeded(view, NO);
    xzClearBarBackdropsDeep(view, glass, s, 0);
    xzClearBarWrapperAncestors(view, glass);
    xzStripDescendantGlass(view, glass, 0);
}

// Block TTKBannerStandardRenderBridge from painting the old dark Playlist banner background behind our glass!
%group XZBannerRenderBridge
%hook TTKBannerStandardRenderBridge
- (void)applyExternalBackgroundStyleWithEnabled:(BOOL)enabled backgroundColor:(id)bgColor gradientLayer:(id)gradLayer {
    if (XZPref(XZKeyGlass)) {
        if ([gradLayer isKindOfClass:CALayer.class]) {
            CALayer *ly = (CALayer *)gradLayer;
            ly.hidden = YES;
            ly.opacity = 0.0f;
        }
        %orig(NO, UIColor.clearColor, nil);
        id selfObj = (id)self;
        SEL hostSel = NSSelectorFromString(@"hostView");
        if (hostSel && [selfObj respondsToSelector:hostSel]) {
            id host = ((id (*)(id, SEL))objc_msgSend)(selfObj, hostSel);
            if ([host isKindOfClass:UIView.class]) {
                xzClearViewBgIfNeeded((UIView *)host, NO);
            }
        }
        return;
    }
    %orig(enabled, bgColor, gradLayer);
}
%end
%end

// Standardized Swift BannerBodyControl — the ACTUAL inner bar inside TTKPlaylistStandardBannerContainerView!
%group XZStdBannerBodyControl
%hook _TtC23TikTokFeedPlatformBasicP33_99B31DCD23A165A5319F1118DE52E3B017BannerBodyControl
- (void)didMoveToWindow { %orig; xzForceBarOrCardGlass((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZStdButtonTemplateView
%hook _TtC23TikTokFeedPlatformBasic18ButtonTemplateView
- (void)didMoveToWindow { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZStdAnchorV2View
%hook _TtC23TikTokFeedPlatformBasic20StandardAnchorV2View
- (void)didMoveToWindow { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZStdTagSlotHostView
%hook _TtC23TikTokFeedPlatformBasic21TagSlotDrivenHostView
- (void)didMoveToWindow { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZFeedBaseBottomBar
%hook TTKFeedBaseBottomBarView
- (void)didMoveToWindow { %orig; xzForceBarOrCardGlass((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZFeedBaseBottomBanner
%hook TTKFeedBaseBottomBannerView
- (void)didMoveToWindow { %orig; xzForceBarOrCardGlass((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZFeedBannerTemplate
%hook TTKFeedBannerTemplateView
- (void)didMoveToWindow { %orig; xzForceBarOrCardGlass((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZPlaylistStdBanner
%hook TTKPlaylistStandardBannerContainerView
- (void)didMoveToWindow {
    %orig;
    UIView *v = (UIView *)self;
    if (XZPref(XZKeyGlass)) xzClearViewBgIfNeeded(v, NO);
    if (!xzContainsDedicatedInnerBar(v, 0)) xzForceBarOrCardGlass(v);
    else {
        UIVisualEffectView *g = objc_getAssociatedObject(v, kXZChromeGlassKey);
        if (g && !g.hidden) g.hidden = YES;
    }
}
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    if (XZPref(XZKeyGlass)) xzClearViewBgIfNeeded(v, NO);
    if (!xzContainsDedicatedInnerBar(v, 0)) xzForceBarOrCardGlass(v);
    else {
        UIVisualEffectView *g = objc_getAssociatedObject(v, kXZChromeGlassKey);
        if (g && !g.hidden) g.hidden = YES;
    }
}
%end
%end

%group XZFeedDetailSearchBar
%hook TTKFeedDetailSearchBar
- (void)didMoveToWindow { %orig; xzForceBarOrCardGlass((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZFeedDetailSearchBarContainer
%hook TTKFeedDetailSearchBarContainer
- (void)didMoveToWindow {
    %orig;
    UIView *v = (UIView *)self;
    if (XZPref(XZKeyGlass)) xzClearViewBgIfNeeded(v, NO);
    if (!xzContainsDedicatedInnerBar(v, 0)) xzForceBarOrCardGlass(v);
}
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    if (XZPref(XZKeyGlass)) xzClearViewBgIfNeeded(v, NO);
    if (!xzContainsDedicatedInnerBar(v, 0)) xzForceBarOrCardGlass(v);
}
%end
%end

%group XZVisualSearchFeedbar
%hook TTKVisualSearchFeedbarBottomBarView
- (void)didMoveToWindow { %orig; xzForceBarOrCardGlass((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZTuxNavBarIcons
%hook TUXNavBar
- (void)layoutSubviews {
    %orig;
    if (!XZPref(XZKeyGlass)) return;
    id starts = xzSafeIvarObject(self, "_startPositionViews");
    if ([starts isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)starts) {
            if ([item isKindOfClass:UIView.class]) xzForceIconGlassPod((UIView *)item);
        }
    }
    id ends = xzSafeIvarObject(self, "_endPositionViews");
    if ([ends isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)ends) {
            if ([item isKindOfClass:UIView.class]) xzForceIconGlassPod((UIView *)item);
        }
    }
}
%end
%end

%group XZFeedBottomBarContainer
%hook TTKFeedBottomBarContainerView
- (void)updateColorBackgroundViewLayout:(id)arg {
    %orig(arg);
    if (XZPref(XZKeyGlass)) {
        UIView *bg = xzSafeIvarView(self, @"_coloredBackgroundView");
        if (bg) { xzClearViewBgIfNeeded(bg, NO); bg.hidden = YES; bg.alpha = 0.0; }
        UIView *sep = xzSafeIvarView(self, @"_separationView");
        if (sep) sep.hidden = YES;
        xzClearViewBgIfNeeded((UIView *)self, NO);
    }
}
- (void)updateCurrentBottomViewLayout:(id)arg {
    %orig(arg);
    if (XZPref(XZKeyGlass)) {
        UIView *bg = xzSafeIvarView(self, @"_coloredBackgroundView");
        if (bg) { xzClearViewBgIfNeeded(bg, NO); bg.hidden = YES; bg.alpha = 0.0; }
        UIView *sep = xzSafeIvarView(self, @"_separationView");
        if (sep) sep.hidden = YES;
        xzClearViewBgIfNeeded((UIView *)self, NO);
    }
}
- (void)didMoveToWindow {
    %orig;
    UIView *v = (UIView *)self;
    UIView *bg = xzSafeIvarView(self, @"_coloredBackgroundView");
    if (bg && !bg.hidden) { xzClearViewBgIfNeeded(bg, NO); bg.hidden = YES; }
    UIView *sep = xzSafeIvarView(self, @"_separationView");
    if (sep && !sep.hidden) sep.hidden = YES;
    if (XZPref(XZKeyGlass)) xzClearViewBgIfNeeded(v, NO);
    if (!xzContainsDedicatedInnerBar(v, 0)) xzForceBarOrCardGlass(v);
    else {
        UIVisualEffectView *g = objc_getAssociatedObject(v, kXZChromeGlassKey);
        if (g && !g.hidden) g.hidden = YES;
    }
}
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    UIView *bg = xzSafeIvarView(self, @"_coloredBackgroundView");
    if (bg && !bg.hidden) { xzClearViewBgIfNeeded(bg, NO); bg.hidden = YES; }
    UIView *sep = xzSafeIvarView(self, @"_separationView");
    if (sep && !sep.hidden) sep.hidden = YES;
    if (XZPref(XZKeyGlass)) xzClearViewBgIfNeeded(v, NO);
    if (!xzContainsDedicatedInnerBar(v, 0)) xzForceBarOrCardGlass(v);
    else {
        UIVisualEffectView *g = objc_getAssociatedObject(v, kXZChromeGlassKey);
        if (g && !g.hidden) g.hidden = YES;
    }
}
%end
%end

%group XZPlaylistBar
%hook TTKFeedPlaylistBarView
- (void)didMoveToWindow { %orig; xzForceBarOrCardGlass((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZPlaylistBanner
%hook TTKFeedPlaylistBannerView
- (void)didMoveToWindow { %orig; xzForceBarOrCardGlass((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZPlaylistPanelPopup
%hook TTKPlaylistPanelView
- (void)didMoveToWindow {
    %orig;
    UIView *pl = xzSafeIvarView(self, @"_playListView");
    UIView *pn = xzSafeIvarView(self, @"_playNextView");
    if (pl) xzForceBarOrCardGlass(pl);
    if (pn) xzForceBarOrCardGlass(pn);
    if (!pl && !pn) xzForceBarOrCardGlass((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    UIView *pl = xzSafeIvarView(self, @"_playListView");
    UIView *pn = xzSafeIvarView(self, @"_playNextView");
    if (pl) xzForceBarOrCardGlass(pl);
    if (pn) xzForceBarOrCardGlass(pn);
    if (!pl && !pn) xzForceBarOrCardGlass((UIView *)self);
}
%end
%end

%group XZPlaylistNextToast
%hook TTKPlaylistNextEpisodeToastView
- (void)didMoveToWindow { %orig; xzForceBarOrCardGlass((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZDramaBottomBar
%hook TTKDramaFeedBottomBarView
- (void)didMoveToWindow { %orig; xzForceBarOrCardGlass((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZDramaPlayControlBar
%hook TTKDramaFeedBottomBarPlayControlView
- (void)didMoveToWindow { %orig; xzForceBarOrCardGlass((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZTUCBanner
%hook _TtC18TUCIntegrationImpl10BannerView
- (void)didMoveToWindow { %orig; xzForceBarOrCardGlass((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

// Profile header Follow / Message / Unfollow / Share / NavBar buttons:
// Ensures glass is re-applied every time the profile rebinds a user or re-enters from cache!
static void xzRefreshProfileRelationButtons(id relView) {
    if (!relView || !XZPref(XZKeyGlass)) return;
    for (NSString *key in @[@"_relationButton", @"_unfollowIconButton", @"_messageButton",
                            @"_messageButtonWithAirplaneIcon", @"_airplaneDMEntryButton",
                            @"_requestedButton", @"_blockButton"]) {
        UIView *b = xzSafeIvarView(relView, key);
        if (b) xzApplyChromeGlass(b, NO, NO);
    }
    if ([relView isKindOfClass:UIView.class]) {
        for (UIView *sub in ((UIView *)relView).subviews) {
            if ([sub isKindOfClass:UIControl.class]) xzApplyChromeGlass(sub, NO, NO);
        }
    }
}

%group XZProfileRelationView
%hook AWEIMProfileRelationView
- (void)didMoveToWindow {
    %orig;
    xzRefreshProfileRelationButtons(self);
}
- (void)layoutSubviews {
    %orig;
    xzRefreshProfileRelationButtons(self);
}
- (void)setUser:(id)user isDeleted:(BOOL)del isGeoBlocked:(BOOL)geo forced:(BOOL)forced {
    %orig;
    xzRefreshProfileRelationButtons(self);
    __weak id weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        xzRefreshProfileRelationButtons(weakSelf);
    });
}
%end
%end

// Profile Share / Bell / Back / More nav bar item background circles!
// Only pod ONE layer (never both _backgroundModeView AND hitTargetView, which created a small circle inside a bigger circle).
static void xzGlassProfileNavItem(id comp) {
    if (!comp || !XZPref(XZKeyGlass)) return;
    UIView *bgMode = xzSafeIvarView(comp, @"_backgroundModeView");
    UIView *hitTarget = nil;
    SEL hitSel = NSSelectorFromString(@"hitTargetView");
    if (hitSel && [comp respondsToSelector:hitSel]) {
        id target = ((id (*)(id, SEL))objc_msgSend)(comp, hitSel);
        if ([target isKindOfClass:UIView.class]) hitTarget = (UIView *)target;
    }
    if (hitTarget) {
        if (bgMode && bgMode != hitTarget) {
            xzClearViewBgIfNeeded(bgMode, YES);
            UIVisualEffectView *innerG = objc_getAssociatedObject(bgMode, kXZChromeGlassKey);
            if (innerG && !innerG.hidden) innerG.hidden = YES;
        }
        xzForceIconGlassPod(hitTarget);
    } else if (bgMode) {
        bgMode.hidden = NO;
        if (bgMode.alpha < 0.9) bgMode.alpha = 1.0;
        xzForceIconGlassPod(bgMode);
    }
}

%group XZProfileNavBaseItem
%hook TTKProfileNavBarBaseItemComponent
- (void)updateUI {
    %orig;
    xzGlassProfileNavItem(self);
}
- (void)applyBackgroundModeStyle {
    %orig;
    xzGlassProfileNavItem(self);
}
%end
%end

%group XZProfileNavContainer
%hook TTKProfileNavBarItemContainerView
- (void)didMoveToWindow {
    %orig;
    for (UIView *sub in ((UIView *)self).subviews) {
        xzForceIconGlassPod(sub);
    }
}
- (void)layoutSubviews {
    %orig;
    for (UIView *sub in ((UIView *)self).subviews) {
        xzForceIconGlassPod(sub);
    }
}
%end
%end

%group XZFeedStdButtonContainer
%hook TTKFeedStandardButtonContainer
- (void)didMoveToWindow { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

// Direct hook on TikTokCommentImpl.TextBgView (verified 404x40 in Debug Log!).
%group XZCommentTextBg
%hook _TtC17TikTokCommentImpl10TextBgView
- (void)didMoveToWindow {
    %orig;
    UIView *v = (UIView *)self;
    xzForceGlassPill(v);
    __weak UIView *wv = v;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (wv && wv.window) xzForceGlassPill(wv);
    });
}
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    xzForceGlassPill(v);
    if (!gLoggedCommentBg && v.bounds.size.width > 50.0) {
        gLoggedCommentBg = YES;
        XZLog(@"forced glass on TextBgView %.0fx%.0f", v.bounds.size.width, v.bounds.size.height);
    }
}
- (void)setBackgroundColor:(UIColor *)color {
    if (XZPref(XZKeyGlass)) {
        %orig(UIColor.clearColor);
        return;
    }
    %orig;
}
%end
%end

// Direct hook on AWEIMChatRoomBlurrableBackgroundView (verified 360x45 r=22 a=0.00 in Debug Log!).
%group XZIMBlurBg
%hook AWEIMChatRoomBlurrableBackgroundView
- (void)didMoveToWindow {
    %orig;
    UIView *v = (UIView *)self;
    xzForceGlassPill(v);
    __weak UIView *wv = v;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (wv && wv.window) xzForceGlassPill(wv);
    });
}
- (void)layoutSubviews {
    %orig;
    xzForceGlassPill((UIView *)self);
}
- (void)setBackgroundColor:(UIColor *)color {
    if (XZPref(XZKeyGlass)) {
        %orig(UIColor.clearColor);
        return;
    }
    %orig;
}
%end
%end

static void xzForceCommentTextBgRecursive(UIView *node, NSInteger depth) {
    if (!node || depth > 6 || !XZPref(XZKeyGlass)) return;
    NSString *name = NSStringFromClass(node.class);
    if ([name containsString:@"TextBgView"] || [name containsString:@"InputBgView"]) {
        xzForceGlassPill(node);
        return;
    }
    for (UIView *sub in node.subviews) {
        if (sub.hidden || sub.alpha < 0.05) continue;
        if ([sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIImageView.class]) continue;
        xzForceCommentTextBgRecursive(sub, depth + 1);
    }
}

%group XZCommentInputViewCtrl
%hook TTKCommentInputViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIView *v = ((UIViewController *)self).view;
    xzForceCommentTextBgRecursive(v, 0);
    xzGlassInputPillsSoon(v);
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *v = ((UIViewController *)self).view;
    xzForceCommentTextBgRecursive(v, 0);
    xzGlassInputPills(v, 0);
}
%end
%end

%group XZCommentInputBar
%hook _TtC17TikTokCommentImpl19TTKCommentInputView
- (void)didMoveToWindow {
    %orig;
    UIView *v = (UIView *)self;
    xzForceCommentTextBgRecursive(v, 0);
    xzGlassInputPillsSoon(v);
}
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    xzForceCommentTextBgRecursive(v, 0);
    xzGlassInputPills(v, 0);
}
%end
%end

%group XZCommentInputText
%hook TTKCommentInputTextView
- (void)didMoveToWindow { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
%end
%end

%group XZGBLCommentInput
%hook GBLCommentInputBarView
- (void)didMoveToWindow {
    %orig;
    UIView *bg = xzSafeIvarView(self, @"_inputBackgroundView");
    if (bg) xzForceGlassPill(bg);
    else xzGlassInputPills((UIView *)self, 0);
}
- (void)layoutSubviews {
    %orig;
    UIView *bg = xzSafeIvarView(self, @"_inputBackgroundView");
    if (bg) xzForceGlassPill(bg);
    else xzGlassInputPills((UIView *)self, 0);
}
%end
%end

%group XZGBLStarCommentInput
%hook GBLStarCommentInputView
- (void)didMoveToWindow { %orig; xzGlassInputPills((UIView *)self, 0); }
- (void)layoutSubviews { %orig; xzGlassInputPills((UIView *)self, 0); }
%end
%end

// ============================================================================
// TikTok LIVE Room UI Backgrounds (GBL / IESLive / TikTokLive HUD capsules,
// streamer profile pill, viewer count pill, ranking/topic/goal pills,
// bottom "Add comment..." pill, and bottom toolbar circular icon buttons)
// ============================================================================
static void xzGlassLiveHUDSubtree(UIView *node, NSInteger depth) {
    if (!node || depth > 3 || node.hidden || node.alpha < 0.05 || !XZPref(XZKeyGlass)) return;
    if ([node isKindOfClass:UILabel.class] || [node isKindOfClass:UIImageView.class] || [node isKindOfClass:UIVisualEffectView.class]) {
        return;
    }
    NSString *cls = NSStringFromClass(node.class);
    if ([cls containsString:@"Avatar"] || [cls containsString:@"Lottie"] || [cls containsString:@"Webp"] || [cls hasPrefix:@"XZ"]) {
        return;
    }
    CGSize s = node.bounds.size;
    BOOL pillSized = (s.width >= 24.0 && s.width <= 380.0 && s.height >= 20.0 && s.height <= 58.0);
    BOOL rounded = (node.layer.cornerRadius >= 6.0) || (pillSized && fabs(s.width - s.height) <= 6.0 && node.clipsToBounds);
    if (pillSized && rounded) {
        BOOL hasGrad = NO;
        for (CALayer *ly in node.layer.sublayers) {
            if ([ly isKindOfClass:CAGradientLayer.class] && !ly.hidden && ly.bounds.size.width >= s.width * 0.75) {
                hasGrad = YES;
                break;
            }
        }
        UIColor *bg = xzCaptureOriginalColor(node, objc_getAssociatedObject(node, kXZChromeGlassKey));
        if (xzIsVisibleColor(bg)) {
            xzApplyChromeGlass(node, fabs(s.width - s.height) <= 6.0, NO);
            return;
        } else if (hasGrad) {
            xzForceBarOrCardGlass(node);
            return;
        }
    }
    for (UIView *sub in node.subviews) {
        xzGlassLiveHUDSubtree(sub, depth + 1);
    }
}

%group XZLiveRoomProfile
%hook GBLRoomProfileView
- (void)didMoveToWindow {
    %orig;
    UIView *bg = xzSafeIvarView(self, @"_backgroundView");
    if (bg) xzForceGlassPill(bg);
    UIView *follow = xzSafeIvarView(self, @"_followButton");
    if (follow) xzApplyChromeGlass(follow, NO, NO);
}
- (void)layoutSubviews {
    %orig;
    UIView *bg = xzSafeIvarView(self, @"_backgroundView");
    if (bg) xzForceGlassPill(bg);
    UIView *follow = xzSafeIvarView(self, @"_followButton");
    if (follow) xzApplyChromeGlass(follow, NO, NO);
}
%end
%end

%group XZLiveProfileFollowBtn
%hook GBLRoomProfileFollowButton
- (void)layoutSubviews {
    %orig;
    UIView *gen = xzSafeIvarView(self, @"_generalFollowButton");
    UIView *biz = xzSafeIvarView(self, @"_businessFollowButton");
    if (gen) xzApplyChromeGlass(gen, NO, NO);
    if (biz) xzApplyChromeGlass(biz, NO, NO);
    if (!gen && !biz) xzApplyChromeGlass((UIView *)self, NO, NO);
}
%end
%end

%group XZLiveFollowBtn
%hook TTKLiveFollowButtonView
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZSwiftLiveFollowBtn
%hook _TtC18TikTokLiveBusiness23TTKLiveFollowButtonView
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZLiveAudienceEnter
%hook IESLiveMTAudienceListEnterView
- (void)layoutSubviews {
    %orig;
    if (XZPref(XZKeyGlass)) {
        id gl = xzSafeIvarObject(self, "_gradientLayer");
        if ([gl isKindOfClass:CALayer.class]) {
            CALayer *ly = (CALayer *)gl;
            if (!ly.hidden) ly.hidden = YES;
        }
        UIView *boostGrad = xzSafeIvarView(self, @"_boostBgGradientView");
        if (boostGrad && !boostGrad.hidden) boostGrad.hidden = YES;
    }
    UIView *bg = xzSafeIvarView(self, @"_bgview");
    if (bg && bg.bounds.size.width >= 20.0) xzForceGlassPill(bg);
    else xzForceGlassPill((UIView *)self);
}
%end
%end

%group XZLiveRankMarquee
%hook IESLiveAnchorRankEntranceMarqueeView
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZLiveTopicEntrance
%hook IESLiveTopicEntranceView
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZLiveViewerGoal
%hook GBLSuperFanViewerGoalView
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZLiveGradientCapsule
%hook _TtC23GBLBizRevenueGrowthImplP33_AE27A7F602914EB913AA3186D3DDFFBB19GradientCapsuleView
- (void)layoutSubviews { %orig; xzForceBarOrCardGlass((UIView *)self); }
%end
%end

%group XZLiveCommentEntranceView
%hook GBLCommentEntranceView
- (void)didMoveToWindow {
    %orig;
    UIView *target = xzSafeIvarView(self, @"_backgroundSalverView") ?: xzSafeIvarView(self, @"_contentView") ?: (UIView *)self;
    xzForceGlassPill(target);
}
- (void)layoutSubviews {
    %orig;
    UIView *target = xzSafeIvarView(self, @"_backgroundSalverView") ?: xzSafeIvarView(self, @"_contentView") ?: (UIView *)self;
    xzForceGlassPill(target);
}
%end
%end

%group XZLiveCommentEntranceBtn
%hook GBLCommentEntranceButton
- (void)didMoveToWindow { %orig; xzForceGlassPill((UIView *)self); }
- (void)layoutSubviews { %orig; xzForceGlassPill((UIView *)self); }
%end
%end

%group XZLiveFakeCommentView
%hook GBLFakeCommentView
- (void)layoutSubviews {
    %orig;
    UIView *target = xzSafeIvarView(self, @"_contentView") ?: (UIView *)self;
    xzForceGlassPill(target);
}
%end
%end

static void xzGlassLiveToolbarCell(UIView *cell) {
    if (!cell || cell.hidden) return;
    UIView *shadow = xzSafeIvarView(cell, @"_shadowView");
    if (shadow && shadow.bounds.size.width >= 20.0) {
        if (shadow.hidden) shadow.hidden = NO;
        xzForceIconGlassPod(shadow);
        return;
    }
    UIView *subContent = xzSafeIvarView(cell, @"_subContentView") ?: xzSafeIvarView(cell, @"containerView");
    if (subContent && subContent.bounds.size.width >= 20.0) {
        xzForceIconGlassPod(subContent);
    } else {
        xzForceIconGlassPod(cell);
    }
}

%group XZLiveToolbarCell
%hook GBLToolbarItemCell
- (void)didMoveToWindow { %orig; xzGlassLiveToolbarCell((UIView *)self); }
- (void)layoutSubviews { %orig; xzGlassLiveToolbarCell((UIView *)self); }
%end
%end

%group XZLiveGuideToolbarCell
%hook GBLGuideToolbarItemCell
- (void)didMoveToWindow { %orig; xzGlassLiveToolbarCell((UIView *)self); }
- (void)layoutSubviews { %orig; xzGlassLiveToolbarCell((UIView *)self); }
%end
%end

%group XZLiveEnhanceToolbarCell
%hook GBLEnhanceToolbarItemCell
- (void)didMoveToWindow { %orig; xzGlassLiveToolbarCell((UIView *)self); }
- (void)layoutSubviews { %orig; xzGlassLiveToolbarCell((UIView *)self); }
%end
%end

%group XZLiveGiftToolbarCell
%hook _TtC21GBLBizFundamentalImpl21GiftToolbarButtonCell
- (void)didMoveToWindow { %orig; xzGlassLiveToolbarCell((UIView *)self); }
- (void)layoutSubviews { %orig; xzGlassLiveToolbarCell((UIView *)self); }
%end
%end

%group XZLiveSpeedGiftBtn
%hook IESLiveMTSpeedGiftButton
- (void)layoutSubviews { %orig; xzForceIconGlassPod((UIView *)self); }
%end
%end

%group XZLiveCapsuleCell
%hook GBLStandardCapsuleCollectionViewCell
- (void)layoutSubviews {
    %orig;
    UIView *cc = xzSafeIvarView(self, @"_contentContainer");
    if (cc) xzForceBarOrCardGlass(cc);
}
%end
%end

static void xzTryGlassLiveContainerAddition(id containerObj, UIView *addedView, NSString *viewType) {
    if (!addedView || !XZPref(XZKeyGlass)) return;
    NSString *cType = nil;
    id vt = xzSafeIvarObject(containerObj, "_viewType");
    if ([vt isKindOfClass:NSString.class]) cType = (NSString *)vt;
    if ((cType && [cType localizedCaseInsensitiveContainsString:@"publicscreen"])
        || (viewType && [viewType localizedCaseInsensitiveContainsString:@"publicscreen"])) {
        return;
    }
    __weak UIView *weakAdded = addedView;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *v = weakAdded;
        if (v && v.window) xzGlassLiveHUDSubtree(v, 0);
    });
}

%group XZLiveLayoutContainer
%hook IESLiveLayoutBaseContainer
- (void)addPluginview:(UIView *)view {
    %orig;
    xzTryGlassLiveContainerAddition(self, view, nil);
}
- (void)addSubview:(UIView *)view viewType:(NSString *)type {
    %orig;
    xzTryGlassLiveContainerAddition(self, view, type);
}
- (void)addSubview:(UIView *)view viewType:(NSString *)type size:(CGSize)sz {
    %orig;
    xzTryGlassLiveContainerAddition(self, view, type);
}
- (void)addSubview:(UIView *)view viewType:(NSString *)type insets:(UIEdgeInsets)ins {
    %orig;
    xzTryGlassLiveContainerAddition(self, view, type);
}
- (void)addSubview:(UIView *)view viewType:(NSString *)type insets:(UIEdgeInsets)ins size:(CGSize)sz {
    %orig;
    xzTryGlassLiveContainerAddition(self, view, type);
}
%end
%end

// Share sheet action & platform icon circles -> Liquid Glass pods!
static void xzGlassShareCellIconContainer(UIView *cell) {
    if (!cell || !XZPref(XZKeyGlass)) return;
    UIView *root = [cell isKindOfClass:UICollectionViewCell.class] ? ((UICollectionViewCell *)cell).contentView : cell;
    for (UIView *sub in root.subviews) {
        if (sub.hidden || [sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIVisualEffectView.class]) continue;
        CGSize s = sub.bounds.size;
        if (s.width >= 38.0 && s.width <= 64.0 && fabs(s.width - s.height) <= 6.0 && sub.layer.cornerRadius >= 12.0) {
            if (![sub isKindOfClass:UIImageView.class]) {
                xzForceIconGlassPod(sub);
            }
            return;
        }
    }
}

%group XZShareActionV2Cell
%hook TTKSharePanelActionV2Cell
- (void)layoutSubviews {
    %orig;
    UIView *rounded = xzSafeIvarView(self, @"_roundedBackgroundView");
    if (rounded) xzForceBarOrCardGlass(rounded);
}
%end
%end

%group XZShareGridCell
%hook TTKShareGridCell
- (void)layoutSubviews { %orig; xzGlassShareCellIconContainer((UIView *)self); }
%end
%end

%group XZSharePlatformsCell
%hook AWEShareVideoPlatformsCollectionViewCell
- (void)layoutSubviews { %orig; xzGlassShareCellIconContainer((UIView *)self); }
%end
%end

%group XZBulletinCommentInput
%hook _TtC16TikTokNoticeImpl29BulletinBoardCommentInputView
- (void)didMoveToWindow { %orig; xzGlassInputPillsSoon((UIView *)self); }
- (void)layoutSubviews { %orig; xzGlassInputPills((UIView *)self, 0); }
%end
%end

// DM / messaging input bars (exact Swift class names from MusicallyCore 48.3.0)
%group XZIMChatInputContainer
%hook _TtC17TikTokIMImplSwift27ChatInputPlainContainerView
- (void)didMoveToWindow { %orig; xzGlassInputPillsSoon((UIView *)self); }
- (void)layoutSubviews { %orig; xzGlassInputPills((UIView *)self, 0); }
%end
%end

%group XZIMChatInputStage
%hook _TtC17TikTokIMImplSwift18ChatInputStageView
- (void)didMoveToWindow { %orig; xzGlassInputPillsSoon((UIView *)self); }
- (void)layoutSubviews { %orig; xzGlassInputPills((UIView *)self, 0); }
%end
%end

%group XZIMChatInputText
%hook _TtC17TikTokIMImplSwiftP33_0440A4F47D4EC7CA59C3FD900FF502E217ChatInputTextView
- (void)didMoveToWindow { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
%end
%end

%group XZIMShareCommentInput
%hook AWEIMShareAndForwardInputCommentView
- (void)didMoveToWindow { %orig; xzGlassInputPills((UIView *)self, 0); }
- (void)layoutSubviews { %orig; xzGlassInputPills((UIView *)self, 0); }
%end
%end

// ============================================================================
// Center Feed Bottom Search / Playlist Bar Between Description Bottom & Timeline Bar
// ============================================================================
static const CGFloat kXZBottomBarLiftPt = 7.0;

static void xzElevateFeedBottomBarConstraint(UIView *mainView) {
    if (!mainView) return;
    id cObj = xzSafeIvarObject(mainView, "_bottomViewBottomAnchor");
    if (![cObj isKindOfClass:NSLayoutConstraint.class]) return;
    NSLayoutConstraint *c = (NSLayoutConstraint *)cObj;
    // Determine which side of the constraint is bottomView vs _bottomLayoutGuide / mainView
    BOOL firstIsGuideOrMain = (c.firstItem == mainView || [c.firstItem isKindOfClass:UILayoutGuide.class]);
    CGFloat desired = firstIsGuideOrMain ? kXZBottomBarLiftPt : -kXZBottomBarLiftPt;
    if (fabs(c.constant - desired) > 0.5) {
        c.constant = desired;
    }
}

%group XZFeedMainBottomPosition
%hook TTKFeedInteractionMainView
- (void)setupBottomViewConstraints:(id)arg {
    %orig(arg);
    xzElevateFeedBottomBarConstraint((UIView *)self);
}
- (void)p_updateBottomViewConstraintsIfNeeded {
    %orig;
    xzElevateFeedBottomBarConstraint((UIView *)self);
}
- (void)updateBottomViewExistStateIfNeed {
    %orig;
    xzElevateFeedBottomBarConstraint((UIView *)self);
}
- (double)p_defaultLeftBottomAnchorConstantWithBottomView:(UIView *)bottomView {
    double orig = %orig(bottomView);
    if (bottomView && !bottomView.hidden && bottomView.alpha > 0.05) {
        id leftC = xzSafeIvarObject(self, "_leftBottomAnchor");
        if ([leftC isKindOfClass:NSLayoutConstraint.class]) {
            NSLayoutConstraint *lc = (NSLayoutConstraint *)leftC;
            if (lc.secondItem == bottomView) {
                // Keep description gap balanced (~7pt) above the lifted Search/Playlist bar
                return MIN(orig, -kXZBottomBarLiftPt);
            }
        }
        return orig - (kXZBottomBarLiftPt - 1.0);
    }
    return orig;
}
%end
%end

// ============================================================================
// Video Closed Captions / Subtitles Background -> See-Through Liquid Glass
// ============================================================================
static void xzGlassCLACaptionSticker(id stickerObj) {
    if (![stickerObj isKindOfClass:UIView.class]) return;
    UIView *sticker = (UIView *)stickerObj;
    UIView *bgView = xzSafeIvarView(stickerObj, @"_backgroundView");
    UIView *blurView = xzSafeIvarView(stickerObj, @"_backgroundBlurView");
    UIView *bottomView = xzSafeIvarView(stickerObj, @"_bottomView");
    UIView *target = (bgView && bgView.bounds.size.width >= 16.0 && bgView.bounds.size.height >= 14.0) ? bgView : sticker;
    UIVisualEffectView *glass = objc_getAssociatedObject(target, kXZChromeGlassKey);

    if (!XZPref(XZKeyGlass) || sticker.hidden || sticker.alpha < 0.05) {
        if (glass && !glass.hidden) glass.hidden = YES;
        return;
    }

    if (blurView) {
        xzClearViewBgIfNeeded(blurView, NO);
        if (!blurView.hidden) blurView.hidden = YES;
    }
    if (bottomView) {
        xzClearViewBgIfNeeded(bottomView, NO);
    }
    if (bgView && bgView != target) {
        xzClearViewBgIfNeeded(bgView, NO);
    }
    xzClearViewBgIfNeeded(sticker, NO);
    xzClearViewBgIfNeeded(target, NO);

    CGSize ts = target.bounds.size;
    if (ts.width < 16.0 || ts.height < 14.0) {
        if (glass && !glass.hidden) glass.hidden = YES;
        return;
    }

    if (!glass) {
        glass = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
        glass.userInteractionEnabled = NO;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        glass.layer.zPosition = -1;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        glass.contentView.backgroundColor = UIColor.clearColor;
        glass.layer.borderWidth = 0.5;
        glass.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
        objc_setAssociatedObject(target, kXZChromeGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != target) [target insertSubview:glass atIndex:0];
    else if (target.subviews.firstObject != glass) [target sendSubviewToBack:glass];

    CGRect bounds = target.bounds;
    NSValue *prev = objc_getAssociatedObject(target, kXZChromeFrameKey);
    if (!prev || !CGRectEqualToRect(prev.CGRectValue, bounds)) {
        glass.frame = bounds;
        CGFloat rad = (target.layer.cornerRadius >= 4.0) ? target.layer.cornerRadius : 10.0;
        XZShapeGlass(glass, rad, NO);
        objc_setAssociatedObject(target, kXZChromeFrameKey, [NSValue valueWithCGRect:bounds], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.hidden) glass.hidden = NO;
}

%group XZCLACaptionSticker
%hook ACCClaCaptionStickerView
- (void)p_setupBackgroundView {
    %orig;
    xzGlassCLACaptionSticker(self);
}
- (void)p_setupBackgroundBlurView {
    %orig;
    xzGlassCLACaptionSticker(self);
}
- (void)refreshUIWithCurrentCaptionWithViewModel:(id)vm {
    %orig(vm);
    xzGlassCLACaptionSticker(self);
}
- (void)updateWithCurrentCaptionViewModel:(id)vm {
    %orig(vm);
    xzGlassCLACaptionSticker(self);
}
- (void)didMoveToWindow {
    %orig;
    xzGlassCLACaptionSticker(self);
}
- (void)layoutSubviews {
    %orig;
    xzGlassCLACaptionSticker(self);
}
%end
%end

static void xzGlassMediaSubtitleView(id subViewObj) {
    if (![subViewObj isKindOfClass:UIView.class]) return;
    UIView *container = (UIView *)subViewObj;
    UIVisualEffectView *glass = objc_getAssociatedObject(container, kXZChromeGlassKey);
    if (!XZPref(XZKeyGlass)) {
        if (glass && !glass.hidden) glass.hidden = YES;
        return;
    }

    // Strip opaque black NSBackgroundColorAttributeName from subtitle attributes & attributedText
    id attrsObj = xzSafeIvarObject(subViewObj, "_attributes");
    if ([attrsObj isKindOfClass:NSMutableDictionary.class]) {
        NSMutableDictionary *dict = (NSMutableDictionary *)attrsObj;
        if (dict[NSBackgroundColorAttributeName]) {
            [dict removeObjectForKey:NSBackgroundColorAttributeName];
        }
    }

    UIView *lblView = xzSafeIvarView(subViewObj, @"_subtitleLabel");
    UILabel *lbl = [lblView isKindOfClass:UILabel.class] ? (UILabel *)lblView : nil;
    if (!lbl || lbl.hidden || lbl.alpha < 0.05) {
        if (glass && !glass.hidden) glass.hidden = YES;
        return;
    }

    NSString *plain = lbl.text ?: lbl.attributedText.string;
    NSString *trimmed = [plain stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length || lbl.frame.size.width < 10.0 || lbl.frame.size.height < 10.0) {
        if (glass && !glass.hidden) glass.hidden = YES;
        return;
    }

    if (lbl.attributedText.length > 0) {
        __block BOOL hadBg = NO;
        [lbl.attributedText enumerateAttribute:NSBackgroundColorAttributeName
                                       inRange:NSMakeRange(0, lbl.attributedText.length)
                                       options:0
                                    usingBlock:^(id val, NSRange r, BOOL *stop) {
            if (val) { hadBg = YES; *stop = YES; }
        }];
        if (hadBg) {
            NSMutableAttributedString *mut = [lbl.attributedText mutableCopy];
            [mut removeAttribute:NSBackgroundColorAttributeName range:NSMakeRange(0, mut.length)];
            lbl.attributedText = mut;
        }
    }
    xzClearViewBgIfNeeded(lbl, NO);

    if (!glass) {
        glass = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
        glass.userInteractionEnabled = NO;
        glass.layer.zPosition = -1;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        glass.contentView.backgroundColor = UIColor.clearColor;
        glass.layer.borderWidth = 0.5;
        glass.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
        objc_setAssociatedObject(container, kXZChromeGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != container) [container insertSubview:glass belowSubview:lbl];

    CGRect pillRect = CGRectInset(lbl.frame, -8.0, -4.0);
    NSValue *prev = objc_getAssociatedObject(container, kXZChromeFrameKey);
    if (!prev || !CGRectEqualToRect(prev.CGRectValue, pillRect)) {
        glass.frame = pillRect;
        XZShapeGlass(glass, 9.0, NO);
        objc_setAssociatedObject(container, kXZChromeFrameKey, [NSValue valueWithCGRect:pillRect], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.hidden) glass.hidden = NO;
}

%group XZMediaSubtitleGlass
%hook TTKMediaSubtitleView
- (id)initWithSubtitleOptions:(id)opts {
    id res = %orig(opts);
    if (res) xzGlassMediaSubtitleView(res);
    return res;
}
- (void)updateWithCaption:(id)cap {
    %orig(cap);
    xzGlassMediaSubtitleView(self);
}
- (void)updatePositionWithContainerSize:(CGSize)sz {
    %orig(sz);
    xzGlassMediaSubtitleView(self);
}
- (void)layoutSubviews {
    %orig;
    xzGlassMediaSubtitleView(self);
}
%end
%end

%group XZCLACaptionGradient
%hook _TtC13TikTokCLAImpl23C24yCaptionGradientView
- (void)didMoveToWindow {
    %orig;
    if (XZPref(XZKeyGlass)) {
        UIView *v = (UIView *)self;
        if (!v.hidden) v.hidden = YES;
        if (v.alpha > 0.001) v.alpha = 0.0;
    }
}
- (void)layoutSubviews {
    %orig;
    if (XZPref(XZKeyGlass)) {
        UIView *v = (UIView *)self;
        if (!v.hidden) v.hidden = YES;
        if (v.alpha > 0.001) v.alpha = 0.0;
    }
}
%end
%end

%ctor {
    %init;
    if (objc_getClass("_TtC8TUXSwift27TUXNavBarIconButtonItemView")) %init(XZTuxSwiftNavIcon);
    if (objc_getClass("_TtC8TUXSwift22TUXNavBarCloseItemView")) %init(XZTuxSwiftNavClose);
    if (objc_getClass("_TtC8TUXSwift22TUXNavBarImageItemView")) %init(XZTuxSwiftNavImage);
    if (NSClassFromString(@"TUXNavBarPositionButton")) %init(XZTuxNavPosBtn);
    if (NSClassFromString(@"TUXNavBar")) %init(XZTuxNavBarIcons);
    if (NSClassFromString(@"TTKCustomBackButton")) %init(XZBackBtn);
    if (NSClassFromString(@"TTKFeedDetailSearchButton")) %init(XZDetailSearch);
    if (NSClassFromString(@"TTKAgeGateV2NavButton")) %init(XZAgeNav);
    if (NSClassFromString(@"TTKECAnchorPanelCloseButton")) %init(XZAnchorClose);
    if (NSClassFromString(@"TTKShareDismissButton")) %init(XZShareDismissBtn);
    if (NSClassFromString(@"TUXSearchBar")) %init(XZTuxSearch);
    if (NSClassFromString(@"AWESearchBar")) %init(XZAweSearch);
    if (NSClassFromString(@"AWECommonSearchBar")) %init(XZCommonSearch);
    if (NSClassFromString(@"AWEIMDirectTranspondSearchBar")) %init(XZIMSearch);
    if (NSClassFromString(@"TTKCIShareMoreSearchBar")) %init(XZShareSearch);
    if (NSClassFromString(@"TTKSearchBarCapsuleView")) %init(XZSearchCapsule);
    if (NSClassFromString(@"TUXButton")) %init(XZTuxButton);
    if (objc_getClass("_TtC8TUXSwift14TUXSwiftButton")) %init(XZTuxSwiftButton);
    if (objc_getClass("_TtC8TUXSwift16TUXSurfaceButton")) %init(XZTuxSurfaceButton);
    if (objc_getClass("_TtC8TUXSwift21TUXSurfaceCloseButton")) %init(XZTuxSurfaceClose);
    if (objc_getClass("_TtC8TUXSwift7TUXChip")) %init(XZTuxChip);
    if (NSClassFromString(@"TUXChipCollectionCell")) %init(XZTuxChipCell);
    if (NSClassFromString(@"TUXSegmentedControl")) %init(XZTuxSeg);
    if (NSClassFromString(@"TTKStudioTUXButton")) %init(XZStudioTuxBtn);
    if (NSClassFromString(@"TTKRelationButton")) %init(XZRelationButton);
    if (NSClassFromString(@"TTKNaviPillButton")) %init(XZNaviPill);
    if (NSClassFromString(@"TTKInboxFilterButton")) %init(XZInboxFilter);
    if (NSClassFromString(@"TTKDetailsActionButton")) %init(XZDetailsAction);
    if (NSClassFromString(@"TTKCommentSearchEntranceButton")) %init(XZCommentSearch);
    if (NSClassFromString(@"TTKCommentInteractionReplyButton")) %init(XZCommentReply);
    if (NSClassFromString(@"TTKECProductCardButton")) %init(XZProductCardBtn);
    if (NSClassFromString(@"TTKECScrollToTopButton")) %init(XZScrollTop);
    if (NSClassFromString(@"TTKECSEAScrollToTopButton")) %init(XZSEAScrollTop);
    if (NSClassFromString(@"TTKCapCutEntranceButton")) %init(XZCapCutEnt);
    if (NSClassFromString(@"TTKAutoCutEntranceButton")) %init(XZAutoCutEnt);
    if (NSClassFromString(@"AWEFeedTikBotButton")) %init(XZTacoBot);
    if (NSClassFromString(@"TTKCommentPanelFakeInputBarView")) %init(XZFakeCommentInputBar);
    if (NSClassFromString(@"TTKCommentInputViewComponent")) %init(XZCommentInputComponent);
    if (NSClassFromString(@"TTKAnchorCarouselView")) %init(XZAnchorCarousel);
    if (NSClassFromString(@"TTKFeedAnchorCommonTemplateCustomView")) %init(XZFeedAnchorCustom);
    if (NSClassFromString(@"TTKFeedBottomTagView")) %init(XZFeedBottomTag);
    if (objc_getClass("_TtC23TikTokFeedPlatformBasicP33_99B31DCD23A165A5319F1118DE52E3B017BannerBodyControl")) %init(XZStdBannerBodyControl);
    if (objc_getClass("_TtC23TikTokFeedPlatformBasic18ButtonTemplateView")) %init(XZStdButtonTemplateView);
    if (objc_getClass("_TtC23TikTokFeedPlatformBasic20StandardAnchorV2View")) %init(XZStdAnchorV2View);
    if (objc_getClass("_TtC23TikTokFeedPlatformBasic21TagSlotDrivenHostView")) %init(XZStdTagSlotHostView);
    if (NSClassFromString(@"TTKFeedBottomBarContainerView")) %init(XZFeedBottomBarContainer);
    if (NSClassFromString(@"TTKFeedBaseBottomBarView")) %init(XZFeedBaseBottomBar);
    if (NSClassFromString(@"TTKFeedBaseBottomBannerView")) %init(XZFeedBaseBottomBanner);
    if (NSClassFromString(@"TTKFeedBannerTemplateView")) %init(XZFeedBannerTemplate);
    if (NSClassFromString(@"TTKPlaylistStandardBannerContainerView")) %init(XZPlaylistStdBanner);
    if (NSClassFromString(@"TTKFeedDetailSearchBar")) %init(XZFeedDetailSearchBar);
    if (NSClassFromString(@"TTKFeedDetailSearchBarContainer")) %init(XZFeedDetailSearchBarContainer);
    if (NSClassFromString(@"TTKVisualSearchFeedbarBottomBarView")) %init(XZVisualSearchFeedbar);
    if (NSClassFromString(@"TTKFeedPlaylistBarView")) %init(XZPlaylistBar);
    if (NSClassFromString(@"TTKFeedPlaylistBannerView")) %init(XZPlaylistBanner);
    if (NSClassFromString(@"TTKPlaylistPanelView")) %init(XZPlaylistPanelPopup);
    if (NSClassFromString(@"TTKPlaylistNextEpisodeToastView")) %init(XZPlaylistNextToast);
    if (NSClassFromString(@"TTKDramaFeedBottomBarView")) %init(XZDramaBottomBar);
    if (NSClassFromString(@"TTKDramaFeedBottomBarPlayControlView")) %init(XZDramaPlayControlBar);
    if (objc_getClass("_TtC18TUCIntegrationImpl10BannerView")) %init(XZTUCBanner);
    if (NSClassFromString(@"AWEIMProfileRelationView")) %init(XZProfileRelationView);
    if (NSClassFromString(@"TTKProfileNavBarBaseItemComponent")) %init(XZProfileNavBaseItem);
    if (NSClassFromString(@"TTKProfileNavBarItemContainerView")) %init(XZProfileNavContainer);
    if (NSClassFromString(@"TTKFeedStandardButtonContainer")) %init(XZFeedStdButtonContainer);
    if (objc_getClass("_TtC17TikTokCommentImpl10TextBgView")) %init(XZCommentTextBg);
    if (NSClassFromString(@"AWEIMChatRoomBlurrableBackgroundView")) %init(XZIMBlurBg);
    if (NSClassFromString(@"TTKCommentInputViewController")) %init(XZCommentInputViewCtrl);
    if (objc_getClass("_TtC17TikTokCommentImpl19TTKCommentInputView")) %init(XZCommentInputBar);
    if (NSClassFromString(@"TTKCommentInputTextView")) %init(XZCommentInputText);
    if (NSClassFromString(@"GBLCommentInputBarView")) %init(XZGBLCommentInput);
    if (NSClassFromString(@"GBLStarCommentInputView")) %init(XZGBLStarCommentInput);
    if (NSClassFromString(@"GBLRoomProfileView")) %init(XZLiveRoomProfile);
    if (NSClassFromString(@"GBLRoomProfileFollowButton")) %init(XZLiveProfileFollowBtn);
    if (NSClassFromString(@"TTKLiveFollowButtonView")) %init(XZLiveFollowBtn);
    if (objc_getClass("_TtC18TikTokLiveBusiness23TTKLiveFollowButtonView")) %init(XZSwiftLiveFollowBtn);
    if (NSClassFromString(@"IESLiveMTAudienceListEnterView")) %init(XZLiveAudienceEnter);
    if (NSClassFromString(@"IESLiveAnchorRankEntranceMarqueeView")) %init(XZLiveRankMarquee);
    if (NSClassFromString(@"IESLiveTopicEntranceView")) %init(XZLiveTopicEntrance);
    if (NSClassFromString(@"GBLSuperFanViewerGoalView")) %init(XZLiveViewerGoal);
    if (objc_getClass("_TtC23GBLBizRevenueGrowthImplP33_AE27A7F602914EB913AA3186D3DDFFBB19GradientCapsuleView")) %init(XZLiveGradientCapsule);
    if (NSClassFromString(@"GBLCommentEntranceView")) %init(XZLiveCommentEntranceView);
    if (NSClassFromString(@"GBLCommentEntranceButton")) %init(XZLiveCommentEntranceBtn);
    if (NSClassFromString(@"GBLFakeCommentView")) %init(XZLiveFakeCommentView);
    if (NSClassFromString(@"GBLToolbarItemCell")) %init(XZLiveToolbarCell);
    if (NSClassFromString(@"GBLGuideToolbarItemCell")) %init(XZLiveGuideToolbarCell);
    if (NSClassFromString(@"GBLEnhanceToolbarItemCell")) %init(XZLiveEnhanceToolbarCell);
    if (objc_getClass("_TtC21GBLBizFundamentalImpl21GiftToolbarButtonCell")) %init(XZLiveGiftToolbarCell);
    if (NSClassFromString(@"IESLiveMTSpeedGiftButton")) %init(XZLiveSpeedGiftBtn);
    if (NSClassFromString(@"GBLStandardCapsuleCollectionViewCell")) %init(XZLiveCapsuleCell);
    if (NSClassFromString(@"IESLiveLayoutBaseContainer")) %init(XZLiveLayoutContainer);
    if (NSClassFromString(@"TTKSharePanelActionV2Cell")) %init(XZShareActionV2Cell);
    if (NSClassFromString(@"TTKShareGridCell")) %init(XZShareGridCell);
    if (NSClassFromString(@"AWEShareVideoPlatformsCollectionViewCell")) %init(XZSharePlatformsCell);
    if (objc_getClass("_TtC16TikTokNoticeImpl29BulletinBoardCommentInputView")) %init(XZBulletinCommentInput);
    if (objc_getClass("_TtC17TikTokIMImplSwift27ChatInputPlainContainerView")) %init(XZIMChatInputContainer);
    if (objc_getClass("_TtC17TikTokIMImplSwift18ChatInputStageView")) %init(XZIMChatInputStage);
    if (objc_getClass("_TtC17TikTokIMImplSwiftP33_0440A4F47D4EC7CA59C3FD900FF502E217ChatInputTextView")) %init(XZIMChatInputText);
    if (NSClassFromString(@"AWEIMShareAndForwardInputCommentView")) %init(XZIMShareCommentInput);
    if (NSClassFromString(@"TTKBannerStandardRenderBridge")) %init(XZBannerRenderBridge);
    if (NSClassFromString(@"TTKFeedInteractionMainView")) %init(XZFeedMainBottomPosition);
    if (NSClassFromString(@"ACCClaCaptionStickerView")) %init(XZCLACaptionSticker);
    if (NSClassFromString(@"TTKMediaSubtitleView")) %init(XZMediaSubtitleGlass);
    if (objc_getClass("_TtC13TikTokCLAImpl23C24yCaptionGradientView")) %init(XZCLACaptionGradient);
}
