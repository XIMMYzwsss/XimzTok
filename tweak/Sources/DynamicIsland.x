#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "XZPrefs.h"
#import "XZLog.h"

// Dynamic Island Border Overlay (auto-sized to exact iPhone hardware pill):
//   - Only activates on Dynamic Island iPhones (XZDeviceHasDynamicIsland() == YES).
//   - Automatically detects Original Dynamic Island vs New Smaller Pill dimensions via
//     XZDynamicIslandFrameForWindow() (systemApertureLayoutGuide + hw.machine fallback).
//   - Supports solid custom border color OR smooth rotating rainbow gradient with speed slider.
//   - Uses a pass-through UIWindow (userInteractionEnabled = NO) above TikTok content.

@interface XZDynamicIslandView : UIView
- (void)refreshAppearance;
@end

@implementation XZDynamicIslandView {
    CAShapeLayer *_solidBorderLayer;
    CAGradientLayer *_rainbowLayer;
    CAShapeLayer *_rainbowMask;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;

        _solidBorderLayer = [CAShapeLayer layer];
        _solidBorderLayer.fillColor = UIColor.clearColor.CGColor;
        _solidBorderLayer.lineWidth = 2.0;
        [self.layer addSublayer:_solidBorderLayer];

        _rainbowLayer = [CAGradientLayer layer];
        _rainbowLayer.type = kCAGradientLayerConic;
        _rainbowLayer.startPoint = CGPointMake(0.5, 0.5);
        _rainbowLayer.endPoint = CGPointMake(1.0, 0.5);
        _rainbowLayer.colors = @[
            (id)[UIColor colorWithHue:0.00 saturation:0.95 brightness:1.0 alpha:1.0].CGColor,
            (id)[UIColor colorWithHue:0.14 saturation:0.95 brightness:1.0 alpha:1.0].CGColor,
            (id)[UIColor colorWithHue:0.30 saturation:0.95 brightness:1.0 alpha:1.0].CGColor,
            (id)[UIColor colorWithHue:0.50 saturation:0.95 brightness:1.0 alpha:1.0].CGColor,
            (id)[UIColor colorWithHue:0.66 saturation:0.95 brightness:1.0 alpha:1.0].CGColor,
            (id)[UIColor colorWithHue:0.83 saturation:0.95 brightness:1.0 alpha:1.0].CGColor,
            (id)[UIColor colorWithHue:1.00 saturation:0.95 brightness:1.0 alpha:1.0].CGColor,
        ];
        _rainbowMask = [CAShapeLayer layer];
        _rainbowMask.fillColor = UIColor.clearColor.CGColor;
        _rainbowMask.strokeColor = UIColor.whiteColor.CGColor;
        _rainbowMask.lineWidth = 2.2;
        _rainbowLayer.mask = _rainbowMask;
        _rainbowLayer.hidden = YES;
        [self.layer addSublayer:_rainbowLayer];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self refreshAppearance];
}

- (void)refreshAppearance {
    BOOL enabled = XZDeviceHasDynamicIsland() && XZPref(XZKeyDynamicIsland);
    self.hidden = !enabled;
    if (!enabled) {
        [_rainbowLayer removeAnimationForKey:@"xzRainbowSpin"];
        return;
    }

    // Pad slightly outward so the border hugs the outside edge of the idle hardware pill cleanly.
    CGRect strokeRect = CGRectInset(self.bounds, -1.0, -1.0);
    CGFloat radius = strokeRect.size.height * 0.5;
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:strokeRect cornerRadius:radius];

    BOOL rainbow = XZPref(XZKeyIslandRainbow);
    if (rainbow) {
        _solidBorderLayer.hidden = YES;
        _rainbowLayer.hidden = NO;

        // Square conic gradient frame centered on the pill so rotation never clips the ends.
        CGFloat side = MAX(strokeRect.size.width, strokeRect.size.height) + 12.0;
        CGFloat cx = CGRectGetMidX(self.bounds);
        CGFloat cy = CGRectGetMidY(self.bounds);
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _rainbowLayer.frame = CGRectMake(cx - side * 0.5, cy - side * 0.5, side, side);
        _rainbowMask.frame = _rainbowLayer.bounds;
        UIBezierPath *maskPath = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(
            strokeRect.origin.x - _rainbowLayer.frame.origin.x,
            strokeRect.origin.y - _rainbowLayer.frame.origin.y,
            strokeRect.size.width,
            strokeRect.size.height
        ) cornerRadius:radius];
        _rainbowMask.path = maskPath.CGPath;
        [CATransaction commit];

        double speed = XZFloatPref(XZKeyIslandRainbowSpeed);
        if (speed < 0.15) speed = 0.15;
        if (speed > 8.0) speed = 8.0;
        CFTimeInterval duration = 4.0 / speed;

        CABasicAnimation *existing = (CABasicAnimation *)[_rainbowLayer animationForKey:@"xzRainbowSpin"];
        if (!existing || fabs(existing.duration - duration) > 0.05) {
            [_rainbowLayer removeAnimationForKey:@"xzRainbowSpin"];
            CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
            spin.fromValue = @(0.0);
            spin.toValue = @(M_PI * 2.0);
            spin.duration = duration;
            spin.repeatCount = HUGE_VALF;
            spin.removedOnCompletion = NO;
            [_rainbowLayer addAnimation:spin forKey:@"xzRainbowSpin"];
        }
    } else {
        [_rainbowLayer removeAnimationForKey:@"xzRainbowSpin"];
        _rainbowLayer.hidden = YES;
        _solidBorderLayer.hidden = NO;

        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _solidBorderLayer.frame = self.bounds;
        _solidBorderLayer.path = path.CGPath;
        _solidBorderLayer.strokeColor = XZIslandBorderColor().CGColor;
        [CATransaction commit];
    }
}

@end

@interface XZDynamicIslandWindow : UIWindow
@property (nonatomic, strong) XZDynamicIslandView *borderView;
@end

@implementation XZDynamicIslandWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    return nil; // Always pass touches straight through to TikTok
}
@end

static XZDynamicIslandWindow *gIslandWindow;
static BOOL gIslandObserverInstalled;

static UIWindowScene *xzFindActiveScene(void) {
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        if (sc.activationState == UISceneActivationStateForegroundActive) {
            return (UIWindowScene *)sc;
        }
    }
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if ([sc isKindOfClass:UIWindowScene.class]) return (UIWindowScene *)sc;
    }
    return nil;
}

static void xzSyncDynamicIslandOverlay(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!XZDeviceHasDynamicIsland() || !XZPref(XZKeyDynamicIsland)) {
            if (gIslandWindow) {
                gIslandWindow.hidden = YES;
                [gIslandWindow.borderView refreshAppearance];
            }
            return;
        }

        UIWindowScene *scene = xzFindActiveScene();
        if (!scene) return;

        if (!gIslandWindow || gIslandWindow.windowScene != scene) {
            gIslandWindow = [[XZDynamicIslandWindow alloc] initWithWindowScene:scene];
            gIslandWindow.frame = scene.coordinateSpace.bounds;
            gIslandWindow.windowLevel = UIWindowLevelStatusBar + 50.0;
            gIslandWindow.backgroundColor = UIColor.clearColor;
            gIslandWindow.userInteractionEnabled = NO;
            gIslandWindow.rootViewController = [[UIViewController alloc] init];
            gIslandWindow.rootViewController.view.backgroundColor = UIColor.clearColor;
            gIslandWindow.rootViewController.view.userInteractionEnabled = NO;

            XZDynamicIslandView *bv = [[XZDynamicIslandView alloc] initWithFrame:CGRectZero];
            gIslandWindow.borderView = bv;
            [gIslandWindow.rootViewController.view addSubview:bv];
        }

        gIslandWindow.frame = scene.coordinateSpace.bounds;
        UIWindow *refWin = nil;
        for (UIWindow *w in scene.windows) {
            if (w != gIslandWindow && w.isKeyWindow) {
                refWin = w;
                break;
            }
        }
        if (!refWin) {
            for (UIWindow *w in scene.windows) {
                if (w != gIslandWindow) { refWin = w; break; }
            }
        }
        CGRect pill = XZDynamicIslandFrameForWindow(refWin ?: gIslandWindow);
        gIslandWindow.borderView.frame = pill;
        [gIslandWindow.borderView refreshAppearance];
        gIslandWindow.hidden = NO;
    });
}

%ctor {
    if (gIslandObserverInstalled) return;
    gIslandObserverInstalled = YES;
    [NSNotificationCenter.defaultCenter addObserverForName:XZDynamicIslandDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) {
        xzSyncDynamicIslandOverlay();
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) {
        xzSyncDynamicIslandOverlay();
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidChangeStatusBarOrientationNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) {
        xzSyncDynamicIslandOverlay();
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (XZDeviceHasDynamicIsland() && XZPref(XZKeyDynamicIsland)) {
            xzSyncDynamicIslandOverlay();
            XZLog(@"dynamic island border overlay active");
        }
    });
}
