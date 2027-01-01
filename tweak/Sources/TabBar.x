#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import "XZGlass.h"
#import "XZPrefs.h"
#import "XZLog.h"

static const void *kXZLeftGlassKey = &kXZLeftGlassKey;
static const void *kXZPlusGlassKey = &kXZPlusGlassKey;
static const void *kXZRightGlassKey = &kXZRightGlassKey;
static const void *kXZTabBarPillKey = &kXZTabBarPillKey;
static const void *kXZTabBarPanKey = &kXZTabBarPanKey;
static const void *kXZTabBarPanDelegateKey = &kXZTabBarPanDelegateKey;
static const void *kXZTabBarTargetMidYKey = &kXZTabBarTargetMidYKey;
static const void *kXZTabBarSelectedBtnKey = &kXZTabBarSelectedBtnKey;
static const void *kXZTabBarDraggingKey = &kXZTabBarDraggingKey;
static const void *kXZTabBarHapticKey = &kXZTabBarHapticKey;
static const void *kXZTabBarHoverIdxKey = &kXZTabBarHoverIdxKey;
static const void *kXZTabBarLastFramesKey = &kXZTabBarLastFramesKey;
static BOOL gLoggedRealBar;
static BOOL gUpdatingTabBar;

static BOOL xzIsFakeTabBar(UIView *bar) {
    if (!bar) return NO;
    NSString *name = NSStringFromClass(bar.class);
    return [name isEqualToString:@"TTKFakeTabBar"] || [name hasSuffix:@".TTKFakeTabBar"];
}

static BOOL xzIsRealTabBar(UIView *view) {
    if (!view) return NO;
    NSString *name = NSStringFromClass(view.class);
    return [name isEqualToString:@"TTKTabBar"] || [name hasSuffix:@".TTKTabBar"];
}

static BOOL xzIsPlusButton(UIView *view) {
    if (!view) return NO;
    NSString *name = NSStringFromClass(view.class);
    return [name localizedCaseInsensitiveContainsString:@"tabbarplus"]
        || [name isEqualToString:@"AWETabBarPlusButton"];
}

static BOOL xzIsTabButtonName(NSString *name) {
    if (!name.length) return NO;
    return [name localizedCaseInsensitiveContainsString:@"tabbarbutton"]
        || [name localizedCaseInsensitiveContainsString:@"tabbarplus"];
}

static BOOL xzIsTabButton(UIView *view, UIView *bar) {
    if (!view || view == bar || view.hidden || view.alpha < 0.05) return NO;
    NSString *name = NSStringFromClass(view.class);
    if ([name hasPrefix:@"XZ"]) return NO;
    if (xzIsTabButtonName(name)) return YES;
    if ([view isKindOfClass:UIControl.class] && bar.bounds.size.width >= 180.0) {
        CGSize s = view.bounds.size;
        if (s.width >= 32.0 && s.width <= bar.bounds.size.width * 0.45
            && s.height >= 28.0 && s.height <= bar.bounds.size.height + 12.0) {
            return YES;
        }
    }
    return NO;
}

static BOOL xzIsOwnChrome(UIView *bar, UIView *v) {
    if (!v || !bar) return NO;
    return v == objc_getAssociatedObject(bar, kXZLeftGlassKey)
        || v == objc_getAssociatedObject(bar, kXZPlusGlassKey)
        || v == objc_getAssociatedObject(bar, kXZRightGlassKey)
        || v == objc_getAssociatedObject(bar, kXZTabBarPillKey);
}

static BOOL xzIsGlassOrChromeClass(NSString *name) {
    return [name containsString:@"TabBarBackground"]
        || [name containsString:@"TabBarBlur"]
        || [name containsString:@"TabBarGradient"]
        || [name containsString:@"LiquidGlass"]
        || [name containsString:@"_UIBarBackground"]
        || [name containsString:@"_UITabBarPlatter"];
}

static void xzHideChromeRecursive(UIView *node, UIView *bar) {
    if (!node || xzIsOwnChrome(bar, node)) return;
    for (UIView *sub in node.subviews) {
        if (xzIsOwnChrome(bar, sub) || xzIsTabButton(sub, bar)) continue;
        NSString *name = NSStringFromClass(sub.class);
        if ([name hasPrefix:@"XZ"]) continue;

        BOOL isBlurOrGlass = [sub isKindOfClass:UIVisualEffectView.class]
            || xzIsGlassOrChromeClass(name);
        BOOL isHairline = sub.bounds.size.height > 0 && sub.bounds.size.height <= 1.5
            && sub.bounds.size.width >= bar.bounds.size.width * 0.5;

        if (isBlurOrGlass || isHairline) {
            if ([sub isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)sub).effect != nil) {
                ((UIVisualEffectView *)sub).effect = nil;
            }
            if (!sub.hidden) sub.hidden = YES;
            if (sub.alpha > 0.001) sub.alpha = 0;
            continue;
        }

        if (sub.bounds.size.width >= bar.bounds.size.width * 0.65
            && sub.bounds.size.height >= 28.0
            && ![sub isKindOfClass:UIControl.class]
            && ![sub isKindOfClass:UILabel.class]
            && ![sub isKindOfClass:UIImageView.class]) {
            if (sub.backgroundColor && CGColorGetAlpha(sub.backgroundColor.CGColor) >= 0.01) {
                sub.backgroundColor = UIColor.clearColor;
            }
            if (sub.opaque) sub.opaque = NO;
            if (sub.layer.backgroundColor && CGColorGetAlpha(sub.layer.backgroundColor) >= 0.01) {
                sub.layer.backgroundColor = UIColor.clearColor.CGColor;
            }
        }
        xzHideChromeRecursive(sub, bar);
    }
}

static void xzHideSiblingGlass(UIView *bar) {
    UIView *parent = bar.superview;
    if (!parent) return;
    CGRect barFrame = bar.frame;
    for (UIView *sibling in parent.subviews) {
        if (sibling == bar || xzIsOwnChrome(bar, sibling)) continue;
        NSString *name = NSStringFromClass(sibling.class);
        if ([name hasPrefix:@"XZ"]) continue;
        BOOL glassLike = [sibling isKindOfClass:UIVisualEffectView.class]
            || xzIsGlassOrChromeClass(name);
        if (!glassLike) continue;
        if (sibling.frame.size.width < barFrame.size.width * 0.6) continue;
        if (!CGRectIntersectsRect(CGRectInset(barFrame, -10.0, -24.0), sibling.frame)) continue;
        if ([sibling isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)sibling).effect != nil) {
            ((UIVisualEffectView *)sibling).effect = nil;
        }
        if (!sibling.hidden) sibling.hidden = YES;
        if (sibling.alpha > 0.001) sibling.alpha = 0;
    }
}

static void xzCollectButtonsFromHierarchy(UIView *node, UIView *bar, NSMutableArray<UIView *> *out) {
    if (!node || xzIsOwnChrome(bar, node)) return;
    for (UIView *sub in node.subviews) {
        if (xzIsOwnChrome(bar, sub)) continue;
        if (xzIsTabButton(sub, bar)) {
            if (![out containsObject:sub]) [out addObject:sub];
            continue;
        }
        xzCollectButtonsFromHierarchy(sub, bar, out);
    }
}

static NSArray<UIView *> *xzRealTabButtons(UIView *bar) {
    NSMutableArray<UIView *> *result = [NSMutableArray array];
    SEL buttonsSel = @selector(buttons);
    if ([bar respondsToSelector:buttonsSel]) {
        @try {
            id obj = ((id (*)(id, SEL))objc_msgSend)(bar, buttonsSel);
            if ([obj isKindOfClass:NSArray.class]) {
                for (id item in (NSArray *)obj) {
                    if ([item isKindOfClass:UIView.class]) {
                        UIView *v = (UIView *)item;
                        if (!xzIsOwnChrome(bar, v) && ![result containsObject:v]) {
                            [result addObject:v];
                        }
                    }
                }
            }
        } @catch (NSException *ex) {
            XZError(@"TTKTabBar.buttons threw: %@", ex.reason ?: ex.name);
        }
    }
    xzCollectButtonsFromHierarchy(bar, bar, result);
    [result sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ax = CGRectGetMidX([a convertRect:a.bounds toView:bar]);
        CGFloat bx = CGRectGetMidX([b convertRect:b.bounds toView:bar]);
        if (ax < bx) return NSOrderedAscending;
        if (ax > bx) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    return result;
}

static NSArray<UIView *> *xzNavButtonsOnly(NSArray<UIView *> *all) {
    NSMutableArray<UIView *> *nav = [NSMutableArray arrayWithCapacity:all.count];
    for (UIView *b in all) {
        if (!xzIsPlusButton(b)) [nav addObject:b];
    }
    return nav;
}

static UIView *xzOwningRealBar(UIView *btn) {
    for (UIView *walk = btn.superview; walk; walk = walk.superview) {
        if (xzIsRealTabBar(walk)) return walk;
    }
    return nil;
}

static CGFloat xzTargetCenterYInSuperview(UIView *btn, UIView *bar, CGFloat glassMidY) {
    return [bar convertPoint:CGPointMake(0, glassMidY) toView:btn.superview].y;
}

static void xzCenterSingleButton(UIView *btn, UIView *bar, CGFloat glassMidY) {
    if (!btn || !bar || !btn.superview || btn.hidden || btn.alpha < 0.05) return;
    if (btn.bounds.size.height < 16.0 || btn.bounds.size.width < 16.0) return;

    CGFloat targetY = xzTargetCenterYInSuperview(btn, bar, glassMidY);
    CGPoint c = btn.center;
    if (fabs(c.y - targetY) > 0.5) {
        btn.center = CGPointMake(c.x, targetY);
    }
}

static void xzCenterButtonFromSelf(UIView *btn) {
    if (gUpdatingTabBar || !XZPref(XZKeyGlass) || !btn || !btn.window) return;
    UIView *bar = xzOwningRealBar(btn);
    if (!bar) return;
    NSNumber *mid = objc_getAssociatedObject(bar, kXZTabBarTargetMidYKey);
    if (!mid) return;
    gUpdatingTabBar = YES;
    @try {
        xzCenterSingleButton(btn, bar, mid.doubleValue);
    } @finally {
        gUpdatingTabBar = NO;
    }
}

static UIView *xzMakePillView(UIView *bar) {
    UIView *pill = objc_getAssociatedObject(bar, kXZTabBarPillKey);
    if (!pill) {
        // Fully transparent rounded lens rim (no foggy fill or nested UIGlassEffect artifact box).
        pill = [[UIView alloc] init];
        pill.userInteractionEnabled = NO;
        pill.backgroundColor = UIColor.clearColor;
        pill.opaque = NO;
        pill.layer.backgroundColor = UIColor.clearColor.CGColor;
        pill.layer.borderWidth = 0.75;
        pill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
        pill.layer.cornerCurve = kCACornerCurveContinuous;
        pill.clipsToBounds = YES;
        objc_setAssociatedObject(bar, kXZTabBarPillKey, pill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return pill;
}

static UIVisualEffectView *xzMakeGlassPane(UIView *bar, const void *key) {
    UIVisualEffectView *pane = objc_getAssociatedObject(bar, key);
    if (!pane) {
        pane = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
        pane.userInteractionEnabled = NO;
        pane.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        pane.contentView.backgroundColor = UIColor.clearColor;
        pane.layer.borderWidth = 0.5;
        pane.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        objc_setAssociatedObject(bar, key, pane, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return pane;
}

static CGRect xzOwnerCapsuleForButton(UIView *bar, UIView *btn) {
    UIVisualEffectView *left = objc_getAssociatedObject(bar, kXZLeftGlassKey);
    UIVisualEffectView *right = objc_getAssociatedObject(bar, kXZRightGlassKey);
    if (!right || right.hidden) return left ? left.frame : bar.bounds;
    CGFloat bx = CGRectGetMidX([btn convertRect:btn.bounds toView:bar]);
    return (fabs(bx - CGRectGetMidX(left.frame)) <= fabs(bx - CGRectGetMidX(right.frame))) ? left.frame : right.frame;
}

static void xzSymmetricPillGeometry(CGRect owner, CGFloat desiredX, CGFloat *outCenterX, CGFloat *outWidth) {
    CGFloat pad = 4.0;
    CGFloat minHalfW = 22.0;
    CGFloat maxCapHalf = MAX(minHalfW, (owner.size.width * 0.25) - 3.0);
    CGFloat baseHalfW = MIN(37.0, maxCapHalf);
    CGFloat lo = CGRectGetMinX(owner) + pad + minHalfW;
    CGFloat hi = CGRectGetMaxX(owner) - pad - minHalfW;
    CGFloat cx = (hi >= lo) ? MIN(hi, MAX(lo, desiredX)) : CGRectGetMidX(owner);
    CGFloat availL = cx - (CGRectGetMinX(owner) + pad);
    CGFloat availR = (CGRectGetMaxX(owner) - pad) - cx;
    // Match both sides of the pill around the icon/finger so when near an end,
    // the inner side shrinks to match the outer side instead of sticking out lopsided.
    CGFloat halfW = MAX(minHalfW, MIN(baseHalfW, MIN(availL, availR)));
    if (outCenterX) *outCenterX = cx;
    if (outWidth) *outWidth = halfW * 2.0;
}

static void xzPlacePillAtButton(UIView *bar, UIView *pill, UIView *btn, BOOL animated) {
    if (!bar || !pill || !btn || xzIsPlusButton(btn)) return;
    NSNumber *mid = objc_getAssociatedObject(bar, kXZTabBarTargetMidYKey);
    CGRect owner = xzOwnerCapsuleForButton(bar, btn);
    CGFloat targetY = mid ? mid.doubleValue : CGRectGetMidY(owner);
    CGRect bf = [btn convertRect:btn.bounds toView:bar];
    CGFloat pillH = 44.0;
    CGFloat targetX = CGRectGetMidX(bf);
    CGFloat pillW = 72.0;
    xzSymmetricPillGeometry(owner, CGRectGetMidX(bf), &targetX, &pillW);
    CGRect desiredBounds = CGRectMake(0, 0, pillW, pillH);
    CGPoint desiredCenter = CGPointMake(targetX, targetY);
    if (!animated
        && fabs(pill.alpha - 1.0) < 0.01
        && CGAffineTransformIsIdentity(pill.transform)
        && fabs(pill.bounds.size.width - pillW) < 0.25
        && fabs(pill.bounds.size.height - pillH) < 0.25
        && fabs(pill.center.x - targetX) < 0.25
        && fabs(pill.center.y - targetY) < 0.25) {
        return;
    }
    void (^apply)(void) = ^{
        if (fabs(pill.alpha - 1.0) > 0.01) pill.alpha = 1.0;
        if (!CGAffineTransformIsIdentity(pill.transform)) pill.transform = CGAffineTransformIdentity;
        if (!CGRectEqualToRect(pill.bounds, desiredBounds)) pill.bounds = desiredBounds;
        if (!CGPointEqualToPoint(pill.center, desiredCenter)) pill.center = desiredCenter;
        if (fabs(pill.layer.cornerRadius - pillH * 0.5) > 0.1) pill.layer.cornerRadius = pillH * 0.5;
    };
    if (animated) {
        [UIView animateWithDuration:0.28
                              delay:0
             usingSpringWithDamping:0.80
              initialSpringVelocity:0.35
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:apply
                         completion:nil];
    } else {
        apply();
    }
}

static void xzRecordSelectedButton(UIView *btn, BOOL animated) {
    if (!btn || xzIsPlusButton(btn)) return;
    UIView *bar = xzOwningRealBar(btn);
    if (!bar) return;
    objc_setAssociatedObject(bar, kXZTabBarSelectedBtnKey, btn, OBJC_ASSOCIATION_ASSIGN);
    UIVisualEffectView *pill = objc_getAssociatedObject(bar, kXZTabBarPillKey);
    BOOL isDragging = [objc_getAssociatedObject(bar, kXZTabBarDraggingKey) boolValue];
    if (pill && !isDragging && XZPref(XZKeyGlass)) {
        pill.hidden = NO;
        xzPlacePillAtButton(bar, pill, btn, animated);
    }
}

static void xzActivateTabButton(UIView *btn) {
    if (!btn) return;
    // If this tab is ALREADY selected (currentStatus == 2 in TikTok 48.3.0), do NOT re-tap it —
    // re-tapping an already-active Home tab triggers pull-to-refresh on the Home feed!
    if ([btn respondsToSelector:@selector(currentStatus)]) {
        NSInteger status = ((NSInteger (*)(id, SEL))objc_msgSend)(btn, @selector(currentStatus));
        if (status == 2) return;
    }
    // Try TikTok's real single-tap handler first (verified in MusicallyCore 48.3.0).
    if ([btn respondsToSelector:@selector(onTapWithSender:)]) {
        UIGestureRecognizer *tap = nil;
        for (UIGestureRecognizer *g in btn.gestureRecognizers) {
            if ([g isKindOfClass:UITapGestureRecognizer.class] && ((UITapGestureRecognizer *)g).numberOfTapsRequired == 1) {
                tap = g;
                break;
            }
        }
        ((void (*)(id, SEL, id))objc_msgSend)(btn, @selector(onTapWithSender:), tap);
    } else if ([btn respondsToSelector:@selector(buttonClicked)]) {
        ((void (*)(id, SEL))objc_msgSend)(btn, @selector(buttonClicked));
    } else if ([btn isKindOfClass:UIControl.class]) {
        [(UIControl *)btn sendActionsForControlEvents:UIControlEventTouchUpInside];
    } else if ([btn respondsToSelector:@selector(onTouchUpInside:)]) {
        ((void (*)(id, SEL, id))objc_msgSend)(btn, @selector(onTouchUpInside:), btn);
    }
}

@interface XZTabBarPanDelegate : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIView *bar;
@end

@implementation XZTabBarPanDelegate
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    // Never recognize simultaneously with another pan/swipe gesture (such as TikTok's video progress-bar seek pan!).
    if ([otherGestureRecognizer isKindOfClass:UIPanGestureRecognizer.class]
        || [otherGestureRecognizer isKindOfClass:UISwipeGestureRecognizer.class]) {
        return NO;
    }
    return NO;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    // When a drag starts inside our glass tab capsules, block TikTok's video seek pan from stealing or sharing it.
    // Touches above the capsules (on the video seek bar) are rejected in shouldReceiveTouch:, so normal video seeking still works 100%!
    if ([otherGestureRecognizer isKindOfClass:UIPanGestureRecognizer.class] && otherGestureRecognizer.view != self.bar) {
        return YES;
    }
    return NO;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *bar = self.bar;
    if (!bar) return NO;
    UIVisualEffectView *left = objc_getAssociatedObject(bar, kXZLeftGlassKey);
    UIVisualEffectView *right = objc_getAssociatedObject(bar, kXZRightGlassKey);
    if (!left || left.hidden) return NO;
    CGPoint pt = [touch locationInView:bar];
    // Strictly confine touch reception to the glass capsules (no upward bleed into the video seek bar at y=0).
    CGRect span = left.frame;
    if (right && !right.hidden) span = CGRectUnion(span, right.frame);
    return CGRectContainsPoint(CGRectInset(span, -2.0, 0.0), pt);
}
@end

static void xzUpdateTabBarGlass(UIView *bar) {
    if (gUpdatingTabBar || !bar || !bar.window || bar.hidden || bar.alpha < 0.05) return;
    if (xzIsFakeTabBar(bar)) return;
    gUpdatingTabBar = YES;
    @try {
        UIVisualEffectView *leftGlass = xzMakeGlassPane(bar, kXZLeftGlassKey);
        UIVisualEffectView *plusGlass = xzMakeGlassPane(bar, kXZPlusGlassKey);
        UIVisualEffectView *rightGlass = xzMakeGlassPane(bar, kXZRightGlassKey);
        UIView *pill = xzMakePillView(bar);

        NSArray<UIView *> *buttons = xzRealTabButtons(bar);
        if (!XZPref(XZKeyGlass)) {
            if (!leftGlass.hidden) leftGlass.hidden = YES;
            if (!plusGlass.hidden) plusGlass.hidden = YES;
            if (!rightGlass.hidden) rightGlass.hidden = YES;
            if (!pill.hidden) pill.hidden = YES;
            return;
        }

        CGSize size = bar.bounds.size;
        if (size.width < 180 || size.height < 40) return;

        if (bar.clipsToBounds) bar.clipsToBounds = NO;
        if (bar.backgroundColor && CGColorGetAlpha(bar.backgroundColor.CGColor) >= 0.01) {
            bar.backgroundColor = UIColor.clearColor;
        }
        if (bar.opaque) bar.opaque = NO;
        if (bar.layer.backgroundColor && CGColorGetAlpha(bar.layer.backgroundColor) >= 0.01) {
            bar.layer.backgroundColor = UIColor.clearColor.CGColor;
        }

        xzHideChromeRecursive(bar, bar);
        xzHideSiblingGlass(bar);

        // Keep glass panes at indices 0..2 and selection pill at index 3 WITHOUT permuting
        // bar.subviews on every layoutSubviews (which causes a 120Hz layout loop on iOS 26+)!
        NSArray<UIView *> *orderedChrome = @[leftGlass, plusGlass, rightGlass, pill];
        for (NSUInteger idx = 0; idx < orderedChrome.count; idx++) {
            UIView *chromeView = orderedChrome[idx];
            if (chromeView.superview != bar) {
                [bar insertSubview:chromeView atIndex:(NSInteger)MIN(idx, bar.subviews.count)];
            } else {
                NSUInteger curIdx = [bar.subviews indexOfObjectIdenticalTo:chromeView];
                if (curIdx != NSNotFound && curIdx >= orderedChrome.count) {
                    [bar insertSubview:chromeView atIndex:(NSInteger)MIN(idx, bar.subviews.count - 1)];
                }
            }
        }

        CGFloat bottomInset = bar.safeAreaInsets.bottom;
        CGFloat contentHeight = MAX(48.0, size.height - bottomInset);
        CGFloat capsuleHeight = 52.0;
        CGFloat baseY = (contentHeight - capsuleHeight) * 0.5;
        CGFloat bottomBreathing = bottomInset >= 20.0 ? 12.0 : 4.0;
        CGFloat maxY = MAX(0.0, size.height - bottomBreathing - capsuleHeight);
        CGFloat targetY = MIN(maxY, MAX(baseY, baseY + (bottomInset >= 20.0 ? 12.0 : 2.0)));
        CGFloat glassMidY = targetY + capsuleHeight * 0.5;
        objc_setAssociatedObject(bar, kXZTabBarTargetMidYKey, @(glassMidY), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        NSUInteger laidOut = 0;
        UIView *plusBtn = nil;
        for (UIView *btn in buttons) {
            if (xzIsPlusButton(btn)) plusBtn = btn;
            if (btn.bounds.size.height >= 16.0 && btn.bounds.size.width >= 16.0) {
                laidOut++;
                xzCenterSingleButton(btn, bar, glassMidY);
            }
        }

        BOOL isSplit = [XZStringPref(XZKeyTabBarStyle) isEqualToString:@"split"];
        CGFloat margin = 8.0;
        CGFloat gap = 10.0;
        CGFloat plusSize = capsuleHeight; // 52x52 circle
        CGFloat centerMidX = size.width * 0.5;
        if (plusBtn && plusBtn.bounds.size.width >= 16.0) {
            centerMidX = CGRectGetMidX([plusBtn convertRect:plusBtn.bounds toView:bar]);
        }

        CGRect leftRect, plusRect, rightRect;
        if (isSplit) {
            plusRect = CGRectMake(centerMidX - plusSize * 0.5, targetY, plusSize, plusSize);
            leftRect = CGRectMake(margin, targetY, MAX(96.0, CGRectGetMinX(plusRect) - gap - margin), capsuleHeight);
            CGFloat rightX = CGRectGetMaxX(plusRect) + gap;
            rightRect = CGRectMake(rightX, targetY, MAX(96.0, size.width - margin - rightX), capsuleHeight);
        } else {
            leftRect = CGRectMake(margin, targetY, MAX(120.0, size.width - margin * 2.0), capsuleHeight);
            plusRect = CGRectZero;
            rightRect = CGRectZero;
        }

        NSString *frameSig = [NSString stringWithFormat:@"%d:%.0f,%.0f,%.0f,%.0f,%.0f",
                              isSplit, leftRect.size.width, plusRect.origin.x, rightRect.origin.x, rightRect.size.width, targetY];
        NSString *prevSig = objc_getAssociatedObject(bar, kXZTabBarLastFramesKey);
        if (!prevSig || ![prevSig isEqualToString:frameSig]) {
            leftGlass.frame = leftRect;
            XZShapeGlass(leftGlass, capsuleHeight * 0.5, YES);
            if (isSplit) {
                plusGlass.frame = plusRect;
                XZShapeGlass(plusGlass, plusSize * 0.5, YES);
                rightGlass.frame = rightRect;
                XZShapeGlass(rightGlass, capsuleHeight * 0.5, YES);
            }
            objc_setAssociatedObject(bar, kXZTabBarLastFramesKey, frameSig, OBJC_ASSOCIATION_COPY_NONATOMIC);
        }
        if (leftGlass.hidden) leftGlass.hidden = NO;
        BOOL hidePlus = (!isSplit || !plusBtn);
        if (plusGlass.hidden != hidePlus) plusGlass.hidden = hidePlus;
        BOOL hideRight = !isSplit;
        if (rightGlass.hidden != hideRight) rightGlass.hidden = hideRight;

        // Attach pan gesture spanning Left -> Plus -> Right so the pill drags across all 4 nav tabs.
        if (!objc_getAssociatedObject(bar, kXZTabBarPanKey)) {
            XZTabBarPanDelegate *del = [XZTabBarPanDelegate new];
            del.bar = bar;
            UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:bar action:@selector(xzHandleGlassPillPan:)];
            pan.cancelsTouchesInView = YES;
            pan.maximumNumberOfTouches = 1;
            pan.delegate = del;
            [bar addGestureRecognizer:pan];
            objc_setAssociatedObject(bar, kXZTabBarPanDelegateKey, del, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(bar, kXZTabBarPanKey, pan, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        NSArray<UIView *> *navButtons = xzNavButtonsOnly(buttons);
        BOOL isDragging = [objc_getAssociatedObject(bar, kXZTabBarDraggingKey) boolValue];
        if (!isDragging && navButtons.count >= 2 && laidOut >= 4) {
            UIView *selected = nil;
            // Verified in TikTok 48.3.0 Debug Log: statuses=[ 2 1 -1 1 1] -> 2 = SELECTED!
            for (UIView *b in navButtons) {
                if ([b respondsToSelector:@selector(currentStatus)]) {
                    NSInteger s = ((NSInteger (*)(id, SEL))objc_msgSend)(b, @selector(currentStatus));
                    if (s == 2) {
                        selected = b;
                        break;
                    }
                }
            }
            if (!selected) {
                selected = objc_getAssociatedObject(bar, kXZTabBarSelectedBtnKey);
            }
            if (!selected || ![navButtons containsObject:selected]) {
                selected = navButtons.firstObject;
            }
            objc_setAssociatedObject(bar, kXZTabBarSelectedBtnKey, selected, OBJC_ASSOCIATION_ASSIGN);
            if (pill.hidden) pill.hidden = NO;
            xzPlacePillAtButton(bar, pill, selected, NO);
        } else if (navButtons.count == 0) {
            if (!pill.hidden) pill.hidden = YES;
        }

        if (!gLoggedRealBar && laidOut >= 4) {
            gLoggedRealBar = YES;
            NSMutableString *st = [NSMutableString string];
            for (UIView *b in buttons) {
                NSInteger s = -1;
                if ([b respondsToSelector:@selector(currentStatus)]) s = ((NSInteger (*)(id, SEL))objc_msgSend)(b, @selector(currentStatus));
                [st appendFormat:@" %ld", (long)s];
            }
            XZLog(@"3-piece bar %.0fx%.0f mid=%.1f btns=%lu statuses=[%@]",
                  size.width, size.height, glassMidY, (unsigned long)laidOut, st);
        }
    } @finally {
        gUpdatingTabBar = NO;
    }
}

static void xzHandlePan(UIView *bar, UIPanGestureRecognizer *pan) {
    if (!XZPref(XZKeyGlass) || !bar || !pan) return;
    UIVisualEffectView *left = objc_getAssociatedObject(bar, kXZLeftGlassKey);
    UIVisualEffectView *plus = objc_getAssociatedObject(bar, kXZPlusGlassKey);
    UIVisualEffectView *right = objc_getAssociatedObject(bar, kXZRightGlassKey);
    UIView *pill = objc_getAssociatedObject(bar, kXZTabBarPillKey);
    if (!left || !pill || left.hidden) return;

    NSArray<UIView *> *navButtons = xzNavButtonsOnly(xzRealTabButtons(bar));
    if (navButtons.count == 0) return;

    CGPoint loc = [pan locationInView:bar];
    CGRect activeOwner = left.frame;
    if (right && !right.hidden) {
        activeOwner = (loc.x >= CGRectGetMidX(bar.bounds)) ? right.frame : left.frame;
    }
    CGFloat pillH = 44.0;
    CGFloat clampedX = loc.x;
    CGFloat dragPillW = 72.0;
    xzSymmetricPillGeometry(activeOwner, loc.x, &clampedX, &dragPillW);
    NSNumber *mid = objc_getAssociatedObject(bar, kXZTabBarTargetMidYKey);
    CGFloat midY = mid ? mid.doubleValue : CGRectGetMidY(left.frame);

    // Hide/fade the pill while dragging over the center Upload circle so it never sits on top of '+'.
    BOOL overMiddle = (plus && !plus.hidden && CGRectContainsPoint(CGRectInset(plus.frame, -6.0, -8.0), CGPointMake(loc.x, midY)));
    CGFloat dragAlpha = overMiddle ? 0.0 : 1.0;

    UISelectionFeedbackGenerator *haptic = objc_getAssociatedObject(bar, kXZTabBarHapticKey);
    if (!haptic) {
        haptic = [UISelectionFeedbackGenerator new];
        objc_setAssociatedObject(bar, kXZTabBarHapticKey, haptic, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    NSInteger nearestIdx = 0;
    CGFloat bestDist = CGFLOAT_MAX;
    for (NSUInteger i = 0; i < navButtons.count; i++) {
        CGFloat bx = CGRectGetMidX([navButtons[i] convertRect:navButtons[i].bounds toView:bar]);
        CGFloat d = fabs(bx - loc.x);
        if (d < bestDist) {
            bestDist = d;
            nearestIdx = (NSInteger)i;
        }
    }

    if (pan.state == UIGestureRecognizerStateBegan) {
        objc_setAssociatedObject(bar, kXZTabBarDraggingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kXZTabBarHoverIdxKey, @(nearestIdx), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [haptic prepare];
        pill.hidden = NO;
        [UIView animateWithDuration:0.14 animations:^{
            pill.alpha = dragAlpha;
            pill.bounds = CGRectMake(0, 0, dragPillW, pillH);
            pill.center = CGPointMake(clampedX, midY);
            pill.layer.cornerRadius = pillH * 0.5;
            pill.transform = CGAffineTransformMakeScale(1.05, 1.05);
        }];
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        pill.bounds = CGRectMake(0, 0, dragPillW, pillH);
        pill.center = CGPointMake(clampedX, midY);
        pill.layer.cornerRadius = pillH * 0.5;
        if (fabs(pill.alpha - dragAlpha) > 0.05) {
            [UIView animateWithDuration:0.10 animations:^{ pill.alpha = dragAlpha; }];
        }
        NSNumber *prevHover = objc_getAssociatedObject(bar, kXZTabBarHoverIdxKey);
        if (!prevHover || prevHover.integerValue != nearestIdx) {
            objc_setAssociatedObject(bar, kXZTabBarHoverIdxKey, @(nearestIdx), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [haptic selectionChanged];
        }
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled || pan.state == UIGestureRecognizerStateFailed) {
        objc_setAssociatedObject(bar, kXZTabBarDraggingKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIView *targetBtn = navButtons[nearestIdx];
        objc_setAssociatedObject(bar, kXZTabBarSelectedBtnKey, targetBtn, OBJC_ASSOCIATION_ASSIGN);
        xzPlacePillAtButton(bar, pill, targetBtn, YES);
        if (pan.state == UIGestureRecognizerStateEnded) {
            xzActivateTabButton(targetBtn);
        }
    }
}

%hook UITabBar
- (void)layoutSubviews {
    %orig;
    xzUpdateTabBarGlass(self);
}
- (void)setBackgroundColor:(UIColor *)color {
    if (xzIsFakeTabBar(self)) { %orig(UIColor.clearColor); return; }
    %orig(XZPref(XZKeyGlass) ? UIColor.clearColor : color);
}
%end

%group XZTTKTabBar
%hook TTKTabBar
- (void)layoutSubviews {
    %orig;
    xzUpdateTabBarGlass((UIView *)self);
}
- (void)setBackgroundColor:(UIColor *)color {
    %orig(XZPref(XZKeyGlass) ? UIColor.clearColor : color);
}
- (void)updateLiquidGlassSelectionIndicatorWithSelectedButton:(UIView *)btn animated:(BOOL)animated {
    %orig;
    xzRecordSelectedButton(btn, animated);
}
- (void)updateLiquidGlassSelectionIndicatorForDeferredPrimarySwitchWithSelectedButton:(UIView *)btn animated:(BOOL)animated {
    %orig;
    xzRecordSelectedButton(btn, animated);
}
%new
- (void)xzHandleGlassPillPan:(UIPanGestureRecognizer *)pan {
    xzHandlePan((UIView *)self, pan);
}
%end
%end

%group XZTTKTabBarBtn
%hook TTKTabBarButton
- (void)layoutSubviews {
    %orig;
    xzCenterButtonFromSelf((UIView *)self);
}
- (void)onTapWithSender:(id)sender {
    %orig;
    xzRecordSelectedButton((UIView *)self, YES);
}
- (void)setCenter:(CGPoint)center {
    if (!gUpdatingTabBar && XZPref(XZKeyGlass)) {
        UIView *v = (UIView *)self;
        UIView *bar = xzOwningRealBar(v);
        NSNumber *mid = bar ? objc_getAssociatedObject(bar, kXZTabBarTargetMidYKey) : nil;
        if (mid && v.bounds.size.height >= 16.0 && v.superview) {
            center.y = xzTargetCenterYInSuperview(v, bar, mid.doubleValue);
        }
    }
    %orig(center);
}
- (void)setFrame:(CGRect)frame {
    if (!gUpdatingTabBar && XZPref(XZKeyGlass) && frame.size.height >= 16.0) {
        UIView *v = (UIView *)self;
        UIView *bar = xzOwningRealBar(v);
        NSNumber *mid = bar ? objc_getAssociatedObject(bar, kXZTabBarTargetMidYKey) : nil;
        if (mid && v.superview) {
            CGFloat targetMidY = xzTargetCenterYInSuperview(v, bar, mid.doubleValue);
            frame.origin.y = targetMidY - frame.size.height * 0.5;
        }
    }
    %orig(frame);
}
%end
%end

%group XZPlusBtn
%hook AWETabBarPlusButton
- (void)layoutSubviews {
    %orig;
    xzCenterButtonFromSelf((UIView *)self);
}
- (void)setCenter:(CGPoint)center {
    if (!gUpdatingTabBar && XZPref(XZKeyGlass)) {
        UIView *v = (UIView *)self;
        UIView *bar = xzOwningRealBar(v);
        NSNumber *mid = bar ? objc_getAssociatedObject(bar, kXZTabBarTargetMidYKey) : nil;
        if (mid && v.bounds.size.height >= 16.0 && v.superview) {
            center.y = xzTargetCenterYInSuperview(v, bar, mid.doubleValue);
        }
    }
    %orig(center);
}
- (void)setFrame:(CGRect)frame {
    if (!gUpdatingTabBar && XZPref(XZKeyGlass) && frame.size.height >= 16.0) {
        UIView *v = (UIView *)self;
        UIView *bar = xzOwningRealBar(v);
        NSNumber *mid = bar ? objc_getAssociatedObject(bar, kXZTabBarTargetMidYKey) : nil;
        if (mid && v.superview) {
            CGFloat targetMidY = xzTargetCenterYInSuperview(v, bar, mid.doubleValue);
            frame.origin.y = targetMidY - frame.size.height * 0.5;
        }
    }
    %orig(frame);
}
%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"TTKTabBar")) %init(XZTTKTabBar);
    else XZWarn(@"TTKTabBar class missing; using UITabBar only");
    if (NSClassFromString(@"TTKTabBarButton")) %init(XZTTKTabBarBtn);
    if (NSClassFromString(@"AWETabBarPlusButton")) %init(XZPlusBtn);
}
