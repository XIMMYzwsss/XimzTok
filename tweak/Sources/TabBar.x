#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import "XZGlass.h"
#import "XZPrefs.h"
#import "XZLog.h"

static const void *kXZTabBarGlassKey = &kXZTabBarGlassKey;
static const void *kXZTabBarPillKey = &kXZTabBarPillKey;
static const void *kXZTabBarPanKey = &kXZTabBarPanKey;
static const void *kXZTabBarSizeKey = &kXZTabBarSizeKey;
static const void *kXZTabBarTargetMidYKey = &kXZTabBarTargetMidYKey;
static const void *kXZTabBarSelectedIdxKey = &kXZTabBarSelectedIdxKey;
static const void *kXZTabBarDraggingKey = &kXZTabBarDraggingKey;
static const void *kXZTabBarHapticKey = &kXZTabBarHapticKey;
static const void *kXZTabBarHoverIdxKey = &kXZTabBarHoverIdxKey;
static BOOL gLoggedRealBar;
static BOOL gUpdatingTabBar;

@interface XZTabBarPanDelegate : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIView *bar;
@end

@implementation XZTabBarPanDelegate
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *bar = self.bar;
    if (!bar) return NO;
    UIVisualEffectView *glass = objc_getAssociatedObject(bar, kXZTabBarGlassKey);
    if (!glass || glass.hidden) return NO;
    CGPoint pt = [touch locationInView:bar];
    return CGRectContainsPoint(CGRectInset(glass.frame, -4.0, -8.0), pt);
}
@end

static const void *kXZTabBarPanDelegateKey = &kXZTabBarPanDelegateKey;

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

static BOOL xzIsGlassOrChromeClass(NSString *name) {
    return [name containsString:@"TabBarBackground"]
        || [name containsString:@"TabBarBlur"]
        || [name containsString:@"TabBarGradient"]
        || [name containsString:@"LiquidGlass"]
        || [name containsString:@"_UIBarBackground"]
        || [name containsString:@"_UITabBarPlatter"];
}

static void xzHideChromeRecursive(UIView *node, UIView *bar, UIView *glass, UIView *pill) {
    if (!node || node == glass || node == pill) return;
    for (UIView *sub in node.subviews) {
        if (sub == glass || sub == pill || xzIsTabButton(sub, bar)) continue;
        NSString *name = NSStringFromClass(sub.class);
        if ([name hasPrefix:@"XZ"]) continue;

        BOOL isBlurOrGlass = [sub isKindOfClass:UIVisualEffectView.class]
            || xzIsGlassOrChromeClass(name);
        BOOL isHairline = sub.bounds.size.height > 0 && sub.bounds.size.height <= 1.5
            && sub.bounds.size.width >= bar.bounds.size.width * 0.5;

        if (isBlurOrGlass || isHairline) {
            if ([sub isKindOfClass:UIVisualEffectView.class]) {
                ((UIVisualEffectView *)sub).effect = nil;
            }
            sub.hidden = YES;
            sub.alpha = 0;
            continue;
        }

        if (sub.bounds.size.width >= bar.bounds.size.width * 0.65
            && sub.bounds.size.height >= 28.0
            && ![sub isKindOfClass:UIControl.class]
            && ![sub isKindOfClass:UILabel.class]
            && ![sub isKindOfClass:UIImageView.class]) {
            sub.backgroundColor = UIColor.clearColor;
            sub.opaque = NO;
            sub.layer.backgroundColor = UIColor.clearColor.CGColor;
        }
        xzHideChromeRecursive(sub, bar, glass, pill);
    }
}

static void xzHideSiblingGlass(UIView *bar, UIView *glass, UIView *pill) {
    UIView *parent = bar.superview;
    if (!parent) return;
    CGRect barFrame = bar.frame;
    for (UIView *sibling in parent.subviews) {
        if (sibling == bar || sibling == glass || sibling == pill) continue;
        NSString *name = NSStringFromClass(sibling.class);
        if ([name hasPrefix:@"XZ"]) continue;
        BOOL glassLike = [sibling isKindOfClass:UIVisualEffectView.class]
            || xzIsGlassOrChromeClass(name);
        if (!glassLike) continue;
        if (sibling.frame.size.width < barFrame.size.width * 0.6) continue;
        if (!CGRectIntersectsRect(CGRectInset(barFrame, -10.0, -24.0), sibling.frame)) continue;
        if ([sibling isKindOfClass:UIVisualEffectView.class]) {
            ((UIVisualEffectView *)sibling).effect = nil;
        }
        sibling.hidden = YES;
        sibling.alpha = 0;
    }
}

static void xzCollectButtonsFromHierarchy(UIView *node, UIView *bar, UIView *glass, UIView *pill, NSMutableArray<UIView *> *out) {
    if (!node || node == glass || node == pill) return;
    for (UIView *sub in node.subviews) {
        if (sub == glass || sub == pill) continue;
        if (xzIsTabButton(sub, bar)) {
            if (![out containsObject:sub]) [out addObject:sub];
            continue;
        }
        xzCollectButtonsFromHierarchy(sub, bar, glass, pill, out);
    }
}

static NSArray<UIView *> *xzRealTabButtons(UIView *bar, UIView *glass, UIView *pill) {
    NSMutableArray<UIView *> *result = [NSMutableArray array];
    SEL buttonsSel = @selector(buttons);
    if ([bar respondsToSelector:buttonsSel]) {
        @try {
            id obj = ((id (*)(id, SEL))objc_msgSend)(bar, buttonsSel);
            if ([obj isKindOfClass:NSArray.class]) {
                for (id item in (NSArray *)obj) {
                    if ([item isKindOfClass:UIView.class]) {
                        UIView *v = (UIView *)item;
                        if (v != glass && v != pill && ![result containsObject:v]) {
                            [result addObject:v];
                        }
                    }
                }
            }
        } @catch (NSException *ex) {
            XZError(@"TTKTabBar.buttons threw: %@", ex.reason ?: ex.name);
        }
    }
    xzCollectButtonsFromHierarchy(bar, bar, glass, pill, result);
    [result sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ax = CGRectGetMidX([a convertRect:a.bounds toView:bar]);
        CGFloat bx = CGRectGetMidX([b convertRect:b.bounds toView:bar]);
        if (ax < bx) return NSOrderedAscending;
        if (ax > bx) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    return result;
}

static UIView *xzOwningRealBar(UIView *btn) {
    for (UIView *walk = btn.superview; walk; walk = walk.superview) {
        if (xzIsRealTabBar(walk)) return walk;
    }
    return nil;
}

static CGFloat xzTargetCenterYInSuperview(UIView *btn, UIView *bar, CGFloat glassMidY) {
    CGPoint targetInSuper = [bar convertPoint:CGPointMake(0, glassMidY) toView:btn.superview];
    return targetInSuper.y;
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

static void xzPlacePillAtButton(UIView *bar, UIView *pill, UIView *btn, BOOL animated) {
    if (!bar || !pill || !btn) return;
    UIVisualEffectView *glass = objc_getAssociatedObject(bar, kXZTabBarGlassKey);
    if (!glass || glass.hidden) return;
    CGRect glassFrame = glass.frame;
    CGRect bf = [btn convertRect:btn.bounds toView:bar];
    CGFloat pillH = MAX(38.0, glassFrame.size.height - 8.0);
    CGFloat pillW = MIN(MAX(58.0, bf.size.width - 8.0), glassFrame.size.width * 0.35);
    CGFloat minX = glassFrame.origin.x + 4.0 + pillW * 0.5;
    CGFloat maxX = CGRectGetMaxX(glassFrame) - 4.0 - pillW * 0.5;
    CGFloat targetX = MIN(maxX, MAX(minX, CGRectGetMidX(bf)));
    CGFloat targetY = CGRectGetMidY(glassFrame);
    void (^apply)(void) = ^{
        pill.transform = CGAffineTransformIdentity;
        pill.bounds = CGRectMake(0, 0, pillW, pillH);
        pill.center = CGPointMake(targetX, targetY);
        XZShapeGlass(pill, pillH * 0.5, YES);
    };
    if (animated) {
        [UIView animateWithDuration:0.26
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

static NSInteger xzDetectSelectedIndex(NSArray<UIView *> *buttons) {
    for (NSUInteger i = 0; i < buttons.count; i++) {
        UIView *b = buttons[i];
        if ([b respondsToSelector:@selector(currentStatus)]) {
            NSInteger st = ((NSInteger (*)(id, SEL))objc_msgSend)(b, @selector(currentStatus));
            if (st == 1) return (NSInteger)i;
        } else if ([b respondsToSelector:@selector(status)]) {
            NSInteger st = ((NSInteger (*)(id, SEL))objc_msgSend)(b, @selector(status));
            if (st == 1) return (NSInteger)i;
        }
    }
    return NSNotFound;
}

static void xzActivateTabButton(UIView *btn) {
    if (!btn) return;
    SEL tapSel = @selector(onTouchUpInside:);
    SEL tapSenderSel = @selector(onTapWithSender:);
    SEL plusClickSel = @selector(buttonClicked);
    if ([btn respondsToSelector:plusClickSel]) {
        ((void (*)(id, SEL))objc_msgSend)(btn, plusClickSel);
    } else if ([btn isKindOfClass:UIControl.class]) {
        [(UIControl *)btn sendActionsForControlEvents:UIControlEventTouchUpInside];
    } else if ([btn respondsToSelector:tapSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(btn, tapSel, btn);
    } else if ([btn respondsToSelector:tapSenderSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(btn, tapSenderSel, nil);
    }
}

static void xzUpdateTabBarGlass(UIView *bar) {
    if (gUpdatingTabBar || !bar || !bar.window || bar.hidden || bar.alpha < 0.05) return;
    if (xzIsFakeTabBar(bar)) return;
    gUpdatingTabBar = YES;
    @try {
        UIVisualEffectView *glass = objc_getAssociatedObject(bar, kXZTabBarGlassKey);
        UIVisualEffectView *pill = objc_getAssociatedObject(bar, kXZTabBarPillKey);
        NSArray<UIView *> *buttons = xzRealTabButtons(bar, glass, pill);

        if (!XZPref(XZKeyGlass)) {
            if (glass) glass.hidden = YES;
            if (pill) pill.hidden = YES;
            return;
        }

        CGSize size = bar.bounds.size;
        if (size.width < 180 || size.height < 40) return;

        bar.clipsToBounds = NO;
        bar.backgroundColor = UIColor.clearColor;
        bar.opaque = NO;
        bar.layer.backgroundColor = UIColor.clearColor.CGColor;

        if (!glass) {
            glass = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
            glass.userInteractionEnabled = NO;
            glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
            glass.layer.borderWidth = 0.5;
            glass.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
            objc_setAssociatedObject(bar, kXZTabBarGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        if (!pill) {
            UIVisualEffect *pillEffect = XZGlassEffect();
            if ([pillEffect respondsToSelector:@selector(setInteractive:)]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(pillEffect, @selector(setInteractive:), YES);
            }
            pill = [[UIVisualEffectView alloc] initWithEffect:pillEffect];
            pill.userInteractionEnabled = NO;
            pill.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
            pill.contentView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
            pill.layer.borderWidth = 0.5;
            pill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.26].CGColor;
            objc_setAssociatedObject(bar, kXZTabBarPillKey, pill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        xzHideChromeRecursive(bar, bar, glass, pill);
        xzHideSiblingGlass(bar, glass, pill);

        if (glass.superview != bar) [bar insertSubview:glass atIndex:0];
        else if (bar.subviews.firstObject != glass) [bar sendSubviewToBack:glass];

        if (pill.superview != bar) [bar insertSubview:pill aboveSubview:glass];
        else if (bar.subviews.count > 1 && bar.subviews[1] != pill) [bar insertSubview:pill aboveSubview:glass];

        // Exact lowered liquid glass capsule position.
        CGFloat bottomInset = bar.safeAreaInsets.bottom;
        CGFloat contentHeight = MAX(48.0, size.height - bottomInset);
        CGFloat capsuleHeight = 52.0;
        CGFloat horizontalMargin = 14.0;
        CGFloat width = MAX(100.0, size.width - horizontalMargin * 2.0);
        CGFloat baseY = (contentHeight - capsuleHeight) * 0.5;
        CGFloat bottomBreathing = bottomInset >= 20.0 ? 12.0 : 4.0;
        CGFloat maxY = MAX(0.0, size.height - bottomBreathing - capsuleHeight);
        CGFloat targetY = MIN(maxY, MAX(baseY, baseY + (bottomInset >= 20.0 ? 12.0 : 2.0)));

        CGRect target = CGRectMake(horizontalMargin, targetY, width, capsuleHeight);
        NSValue *prev = objc_getAssociatedObject(bar, kXZTabBarSizeKey);
        if (!prev || !CGRectEqualToRect(prev.CGRectValue, target)) {
            glass.frame = target;
            XZShapeGlass(glass, capsuleHeight * 0.5, YES);
            objc_setAssociatedObject(bar, kXZTabBarSizeKey, [NSValue valueWithCGRect:target], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        glass.hidden = NO;
        pill.hidden = buttons.count == 0;

        CGFloat glassMidY = CGRectGetMidY(target);
        objc_setAssociatedObject(bar, kXZTabBarTargetMidYKey, @(glassMidY), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        NSUInteger laidOut = 0;
        for (UIView *btn in buttons) {
            if (btn.bounds.size.height >= 16.0 && btn.bounds.size.width >= 16.0) {
                laidOut++;
                xzCenterSingleButton(btn, bar, glassMidY);
            }
        }

        // Attach draggable selection-pill gesture with delegate so TikTok's own
        // recognizers never steal or block horizontal pill dragging.
        if (!objc_getAssociatedObject(bar, kXZTabBarPanKey)) {
            XZTabBarPanDelegate *del = [XZTabBarPanDelegate new];
            del.bar = bar;
            UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:bar action:@selector(xzHandleGlassPillPan:)];
            pan.cancelsTouchesInView = NO;
            pan.maximumNumberOfTouches = 1;
            pan.delegate = del;
            [bar addGestureRecognizer:pan];
            objc_setAssociatedObject(bar, kXZTabBarPanDelegateKey, del, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(bar, kXZTabBarPanKey, pan, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        BOOL isDragging = [objc_getAssociatedObject(bar, kXZTabBarDraggingKey) boolValue];
        if (!isDragging && laidOut >= 2) {
            NSInteger idx = xzDetectSelectedIndex(buttons);
            if (idx == NSNotFound) {
                NSNumber *saved = objc_getAssociatedObject(bar, kXZTabBarSelectedIdxKey);
                idx = saved ? saved.integerValue : 0;
            }
            if (idx < 0 || idx >= (NSInteger)buttons.count) idx = 0;
            objc_setAssociatedObject(bar, kXZTabBarSelectedIdxKey, @(idx), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            xzPlacePillAtButton(bar, pill, buttons[idx], NO);
        }

        if (!gLoggedRealBar && laidOut >= 4) {
            gLoggedRealBar = YES;
            XZLog(@"realBar=%@ size=%.0fx%.0f safeB=%.0f laidOut=%lu glassMid=%.1f",
                  NSStringFromClass(bar.class), size.width, size.height, bottomInset,
                  (unsigned long)laidOut, glassMidY);
        }
    } @finally {
        gUpdatingTabBar = NO;
    }
}

static void xzHandlePan(UIView *bar, UIPanGestureRecognizer *pan) {
    if (!XZPref(XZKeyGlass) || !bar || !pan) return;
    UIVisualEffectView *glass = objc_getAssociatedObject(bar, kXZTabBarGlassKey);
    UIVisualEffectView *pill = objc_getAssociatedObject(bar, kXZTabBarPillKey);
    if (!glass || !pill || glass.hidden) return;
    NSArray<UIView *> *buttons = xzRealTabButtons(bar, glass, pill);
    if (buttons.count == 0) return;

    CGPoint loc = [pan locationInView:bar];
    CGRect gf = glass.frame;
    CGFloat halfW = pill.bounds.size.width * 0.5;
    CGFloat minX = gf.origin.x + 4.0 + halfW;
    CGFloat maxX = CGRectGetMaxX(gf) - 4.0 - halfW;
    CGFloat clampedX = MIN(maxX, MAX(minX, loc.x));

    UISelectionFeedbackGenerator *haptic = objc_getAssociatedObject(bar, kXZTabBarHapticKey);
    if (!haptic) {
        haptic = [UISelectionFeedbackGenerator new];
        objc_setAssociatedObject(bar, kXZTabBarHapticKey, haptic, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    NSInteger nearestIdx = 0;
    CGFloat bestDist = CGFLOAT_MAX;
    for (NSUInteger i = 0; i < buttons.count; i++) {
        CGFloat bx = CGRectGetMidX([buttons[i] convertRect:buttons[i].bounds toView:bar]);
        CGFloat d = fabs(bx - clampedX);
        if (d < bestDist) {
            bestDist = d;
            nearestIdx = (NSInteger)i;
        }
    }

    if (pan.state == UIGestureRecognizerStateBegan) {
        objc_setAssociatedObject(bar, kXZTabBarDraggingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kXZTabBarHoverIdxKey, @(nearestIdx), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [haptic prepare];
        [UIView animateWithDuration:0.14 animations:^{
            pill.center = CGPointMake(clampedX, CGRectGetMidY(gf));
            pill.transform = CGAffineTransformMakeScale(1.08, 1.08);
        }];
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        pill.center = CGPointMake(clampedX, CGRectGetMidY(gf));
        NSNumber *prevHover = objc_getAssociatedObject(bar, kXZTabBarHoverIdxKey);
        if (!prevHover || prevHover.integerValue != nearestIdx) {
            objc_setAssociatedObject(bar, kXZTabBarHoverIdxKey, @(nearestIdx), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [haptic selectionChanged];
        }
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled || pan.state == UIGestureRecognizerStateFailed) {
        objc_setAssociatedObject(bar, kXZTabBarDraggingKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kXZTabBarSelectedIdxKey, @(nearestIdx), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIView *targetBtn = buttons[nearestIdx];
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
