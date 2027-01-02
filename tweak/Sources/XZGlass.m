#import "XZGlass.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <string.h>

UIVisualEffect *XZGlassEffect(void) {
    Class glass = NSClassFromString(@"UIGlassEffect");
    if (glass && [glass respondsToSelector:@selector(effectWithStyle:)]) {
        UIVisualEffect *effect = ((UIVisualEffect *(*)(id, SEL, NSInteger))objc_msgSend)(glass, @selector(effectWithStyle:), 0);
        if (effect) {
            if ([effect respondsToSelector:@selector(setInteractive:)]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, @selector(setInteractive:), YES);
            }
            return effect;
        }
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
}

void XZShapeGlass(UIView *view, CGFloat radius, BOOL capsule) {
    if (!view) return;
    Class config = NSClassFromString(@"UICornerConfiguration");
    Class cornerRadius = NSClassFromString(@"UICornerRadius");
    id shape = nil;
    if (config && [view respondsToSelector:@selector(setCornerConfiguration:)]) {
        if (capsule && [config respondsToSelector:@selector(capsuleConfiguration)]) {
            shape = ((id (*)(id, SEL))objc_msgSend)(config, @selector(capsuleConfiguration));
        } else if ([config respondsToSelector:@selector(configurationWithUniformRadius:)]
                   && cornerRadius
                   && [cornerRadius respondsToSelector:@selector(fixedRadius:)]) {
            id fixed = ((id (*)(id, SEL, CGFloat))objc_msgSend)(cornerRadius, @selector(fixedRadius:), radius);
            shape = ((id (*)(id, SEL, id))objc_msgSend)(config, @selector(configurationWithUniformRadius:), fixed);
        }
    }
    if (shape) {
        ((void (*)(id, SEL, id))objc_msgSend)(view, @selector(setCornerConfiguration:), shape);
        view.clipsToBounds = NO;
    } else {
        CGFloat r = capsule ? (view.bounds.size.height * 0.5) : radius;
        view.layer.cornerRadius = r;
        view.layer.cornerCurve = kCACornerCurveContinuous;
        view.clipsToBounds = YES;
    }
}

// Zero-allocation C class_getName check (fixes NSStringFromClass malloc storm in 000511.ips!)
// Also checks owning UIViewController so XZSettingsNavigationController's native iOS 26
// circular Done checkmark bar button is never touched by TikTok button hooks.
BOOL XZIsOwnView(UIView *view) {
    for (UIView *walk = view; walk; walk = walk.superview) {
        const char *cn = class_getName(object_getClass(walk));
        if (cn && cn[0] == 'X' && cn[1] == 'Z') return YES;
        UIResponder *nr = walk.nextResponder;
        if (nr && ![nr isKindOfClass:UIView.class]) {
            const char *rcn = class_getName(object_getClass(nr));
            if (rcn && rcn[0] == 'X' && rcn[1] == 'Z') return YES;
        }
    }
    return NO;
}
