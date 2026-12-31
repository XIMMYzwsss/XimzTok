#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "XZLog.h"

static BOOL sg_loggedAds;

static void eachView(UIView *view, void (^fn)(UIView *)) {
    if (!view) return;
    fn(view);
    for (UIView *sub in view.subviews) eachView(sub, fn);
}

static BOOL modelIsAd(id model) {
    if (!model) return NO;
    if ([model respondsToSelector:@selector(isAds)] && ((BOOL (*)(id, SEL))objc_msgSend)(model, @selector(isAds))) return YES;
    if ([model respondsToSelector:@selector(isSoftAds)] && ((BOOL (*)(id, SEL))objc_msgSend)(model, @selector(isSoftAds))) return YES;
    if ([model respondsToSelector:@selector(isAdsOrPseudoAds)] && ((BOOL (*)(id, SEL))objc_msgSend)(model, @selector(isAdsOrPseudoAds))) return YES;
    if ([model respondsToSelector:@selector(isAd)] && ((BOOL (*)(id, SEL))objc_msgSend)(model, @selector(isAd))) return YES;
    return NO;
}

static id filteredList(id list) {
    if (![list isKindOfClass:NSArray.class]) return list;
    NSMutableArray *kept = [NSMutableArray array];
    BOOL changed = NO;
    for (id model in (NSArray *)list) {
        if (modelIsAd(model)) {
            changed = YES;
            continue;
        }
        [kept addObject:model];
    }
    if (!changed) return list;
    if ([list isKindOfClass:NSMutableArray.class]) {
        [(NSMutableArray *)list setArray:kept];
        return list;
    }
    return kept;
}

static BOOL isAdChrome(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    return [name containsString:@"BDASplash"]
        || [name containsString:@"AwesomeSplash"]
        || [name containsString:@"SplashAd"]
        || [name containsString:@"FeedAdDisclaimer"]
        || [name containsString:@"FeedDetailAdOperation"]
        || [name containsString:@"AdOperationView"]
        || [name containsString:@"CommerceAd"]
        || [name isEqualToString:@"AWESplashFakeLaunchScreenView"];
}

static void hideAdViews(UIWindow *window) {
    if (!window) return;
    eachView(window, ^(UIView *view) {
        if (!isAdChrome(view) || view.hidden) return;
        view.hidden = YES;
        view.alpha = 0;
        view.userInteractionEnabled = NO;
        if (!sg_loggedAds) {
            sg_loggedAds = YES;
            XZLog(@"hid ad view %@", NSStringFromClass(view.class));
        }
    });
}

%hook UIWindow
- (void)layoutSubviews {
    %orig;
    hideAdViews((UIWindow *)self);
}
- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (isAdChrome(subview)) {
        subview.hidden = YES;
        subview.alpha = 0;
        subview.userInteractionEnabled = NO;
    }
}
%end

%group XZListAds
%hook AWEListDataController
- (id)dataSource {
    return filteredList(%orig);
}
%end
%end

%group XZHotAds
%hook AWEHotListDataController
- (id)dataSource {
    return filteredList(%orig);
}
%end
%end

%group XZSplashManager
%hook AWESplashManager
- (void)tryToShowSplash {
}
- (void)tryToShowSplashInSilent:(BOOL)silent {
}
- (void)tryToShowSplashInSilent:(BOOL)silent isColdStart:(BOOL)cold {
}
%end
%end

%group XZAwesomeSplash
%hook AWEAwesomeSplashManager
- (BOOL)shouldShowAwesomeSplash {
    return NO;
}
- (BOOL)canShowSplashModelWithSplashID:(id)splashID {
    return NO;
}
- (BOOL)canAwesomeSplashShow {
    return NO;
}
- (void)showAwesomeSplash {
}
%end
%end

%group XZBDASplash
%hook BDASplashManager
- (void)showSplashControllerViewOnKeyWindow:(id)window model:(id)model {
}
- (BOOL)shouldShowSplashAccordingToUDP {
    return NO;
}
%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"AWEListDataController")) %init(XZListAds);
    if (NSClassFromString(@"AWEHotListDataController")) %init(XZHotAds);
    if (NSClassFromString(@"AWESplashManager")) %init(XZSplashManager);
    if (NSClassFromString(@"AWEAwesomeSplashManager")) %init(XZAwesomeSplash);
    if (NSClassFromString(@"BDASplashManager")) %init(XZBDASplash);
    XZLog(@"ad blocking is on");
}
