#import "XZGlass.h"
#import <objc/message.h>
#import <objc/runtime.h>

UIVisualEffect *XZGlassEffect(void) {
    Class glass = NSClassFromString(@"UIGlassEffect");
    if ([glass respondsToSelector:@selector(effectWithStyle:)]) {
        return ((UIVisualEffect *(*)(id, SEL, NSInteger))objc_msgSend)(glass, @selector(effectWithStyle:), 0);
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark];
}

void XZShapeGlass(UIView *glass, CGFloat radius, BOOL capsule) {
    Class config = NSClassFromString(@"UICornerConfiguration");
    Class cornerRadius = NSClassFromString(@"UICornerRadius");
    id shape = nil;
    if (config && [glass respondsToSelector:@selector(setCornerConfiguration:)]) {
        if (capsule && [config respondsToSelector:@selector(capsuleConfiguration)]) {
            shape = ((id (*)(id, SEL))objc_msgSend)(config, @selector(capsuleConfiguration));
        } else if ([config respondsToSelector:@selector(configurationWithUniformRadius:)]
                   && [cornerRadius respondsToSelector:@selector(fixedRadius:)]) {
            id fixed = ((id (*)(id, SEL, CGFloat))objc_msgSend)(cornerRadius, @selector(fixedRadius:), radius);
            shape = ((id (*)(id, SEL, id))objc_msgSend)(config, @selector(configurationWithUniformRadius:), fixed);
        }
    }
    if (shape) {
        ((void (*)(id, SEL, id))objc_msgSend)(glass, @selector(setCornerConfiguration:), shape);
        glass.clipsToBounds = NO;
    } else {
        glass.layer.cornerRadius = capsule ? glass.bounds.size.height / 2.0 : radius;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        glass.clipsToBounds = YES;
    }
}

static BOOL isGlassName(NSString *name) {
    return [name containsString:@"TUXLiquidGlass"]
        || [name containsString:@"LiquidGlass"]
        || [name containsString:@"UIGlass"];
}

UIVisualEffect *XZExistingGlassEffect(UIView *root) {
    if (!root) return nil;
    Class glass = NSClassFromString(@"UIGlassEffect");
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if ([view isKindOfClass:UIVisualEffectView.class]) {
            UIVisualEffect *effect = ((UIVisualEffectView *)view).effect;
            if (glass && [effect isKindOfClass:glass]) return effect;
        }
        if (isGlassName(NSStringFromClass(view.class))) {
            for (UIView *sub in view.subviews) {
                if (![sub isKindOfClass:UIVisualEffectView.class]) continue;
                UIVisualEffect *effect = ((UIVisualEffectView *)sub).effect;
                if (effect) return effect;
            }
        }
        [stack addObjectsFromArray:view.subviews];
    }
    return nil;
}

BOOL XZViewHasGlass(UIView *root) {
    if (!root) return NO;
    Class glass = NSClassFromString(@"UIGlassEffect");
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if (view.hidden || view.alpha < 0.05) continue;
        if (isGlassName(NSStringFromClass(view.class))) return YES;
        if ([view isKindOfClass:UIVisualEffectView.class]) {
            UIVisualEffect *effect = ((UIVisualEffectView *)view).effect;
            if (glass && [effect isKindOfClass:glass]) return YES;
        }
        [stack addObjectsFromArray:view.subviews];
    }
    return NO;
}
