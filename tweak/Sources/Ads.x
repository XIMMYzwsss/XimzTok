#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <string.h>
#import "XZLog.h"
#import "XZPrefs.h"

static BOOL sg_loggedAds;

static void eachView(UIView *view, void (^fn)(UIView *)) {
    if (!view) return;
    fn(view);
    for (UIView *sub in view.subviews) eachView(sub, fn);
}

static BOOL modelIsAd(id model) {
    if (!model || !XZPref(XZKeyHideAds)) return NO;
    NSArray<NSString *> *selectors = @[
        @"isAds",
        @"isSoftAds",
        @"isAdsOrPseudoAds",
        @"isAd",
        @"isCPCAd",
        @"isBiddingAdVideo",
        @"isNoAccountAd",
    ];
    for (NSString *selName in selectors) {
        SEL sel = NSSelectorFromString(selName);
        if (![model respondsToSelector:sel]) continue;
        NSMethodSignature *sig = [model methodSignatureForSelector:sel];
        if (!sig || strcmp(sig.methodReturnType, @encode(BOOL)) != 0) continue;
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.selector = sel;
        [inv invokeWithTarget:model];
        BOOL result = NO;
        [inv getReturnValue:&result];
        if (result) return YES;
    }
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
    if (!window || !XZPref(XZKeyHideAds)) return;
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
    if (XZPref(XZKeyHideAds) && isAdChrome(subview)) {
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
    if (!XZPref(XZKeyHideAds)) %orig;
}
- (void)tryToShowSplashInSilent:(BOOL)silent {
    if (!XZPref(XZKeyHideAds)) %orig;
}
- (void)tryToShowSplashInSilent:(BOOL)silent isColdStart:(BOOL)cold {
    if (!XZPref(XZKeyHideAds)) %orig;
}
%end
%end

%group XZAwesomeSplash
%hook AWEAwesomeSplashManager
- (BOOL)shouldShowAwesomeSplash {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
- (BOOL)canShowSplashModelWithSplashID:(id)splashID {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
- (BOOL)canAwesomeSplashShow {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
- (void)showAwesomeSplash {
    if (!XZPref(XZKeyHideAds)) %orig;
}
%end
%end

%group XZBDASplash
%hook BDASplashManager
- (void)showSplashControllerViewOnKeyWindow:(id)window model:(id)model {
    if (!XZPref(XZKeyHideAds)) %orig;
}
- (BOOL)shouldShowSplashAccordingToUDP {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
%end
%end

%group XZMoreSplash
%hook AWEAwesomeSplashManager
- (BOOL)hasAwesomeSplash {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
- (BOOL)canShowSplashWithTabType:(NSInteger)tab {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
- (BOOL)likelyShowSplashInColdLaunch {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
%end
%hook BDASplashManager
- (BOOL)shouldShowSplashAccordingToUDPAndPreloadData:(id)data {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
%end
%end

%group XZUDPSplash
%hook TTAdSplashUDPManager
- (BOOL)shouldShowAdWithUDPResult {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
%end
%end

%group XZSplashAdapter
%hook TTKSplashSDKi18NNewAdapter
- (BOOL)canShowSplashModel:(id)model {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
- (BOOL)isAwesomeSplashModelValid:(id)model {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
%end
%end

%group XZProfileAds
%hook TTKCommerceProfileAdDataHelper
- (BOOL)shouldAddAd:(id)ad {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
%end
%end

%group XZDetailCommerce
%hook TTKFeedDetailCommerceComponent
- (BOOL)shouldAddAdInProfile {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
%end
%end

%group XZCommentAds
%hook TTKCommentAdsCellComponent
- (BOOL)hasValidAdsCell {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
%end
%end

%group XZCommentHeaderAds
%hook AWECommentListHeaderView
- (BOOL)shouldShowAdAnoleSlotView {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
%end
%end

%group XZCommentGuideAds
%hook TTKCommentADGuideViewComponent
- (BOOL)shouldShowAdCommmetGuide:(id)arg {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
- (BOOL)shouldShowAdCommmetGuideAtIndexPath:(id)path tableView:(id)table {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
%end
%end

%group XZMidRoll
%hook TTKCommerceInteractionMidRollLongVideoManager
- (void)requestMidRollAd {
    if (!XZPref(XZKeyHideAds)) %orig;
}
%end
%end

// Ad videos are dropped while the feed JSON is parsed, so they never reach the player.
%group XZAwemeModel
%hook AWEAwemeModel
- (id)initWithDictionary:(id)dictionary error:(id *)error {
    id orig = %orig;
    return orig && modelIsAd(orig) ? nil : orig;
}
%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"AWEListDataController")) %init(XZListAds);
    if (NSClassFromString(@"AWEHotListDataController")) %init(XZHotAds);
    if (NSClassFromString(@"AWESplashManager")) %init(XZSplashManager);
    if (NSClassFromString(@"AWEAwesomeSplashManager")) {
        %init(XZAwesomeSplash);
        %init(XZMoreSplash);
    }
    if (NSClassFromString(@"BDASplashManager")) %init(XZBDASplash);
    if (NSClassFromString(@"TTAdSplashUDPManager")) %init(XZUDPSplash);
    if (NSClassFromString(@"TTKSplashSDKi18NNewAdapter")) %init(XZSplashAdapter);
    if (NSClassFromString(@"TTKCommerceProfileAdDataHelper")) %init(XZProfileAds);
    if (NSClassFromString(@"TTKFeedDetailCommerceComponent")) %init(XZDetailCommerce);
    if (NSClassFromString(@"TTKCommentAdsCellComponent")) %init(XZCommentAds);
    if (NSClassFromString(@"AWECommentListHeaderView")) %init(XZCommentHeaderAds);
    if (NSClassFromString(@"TTKCommentADGuideViewComponent")) %init(XZCommentGuideAds);
    if (NSClassFromString(@"TTKCommerceInteractionMidRollLongVideoManager")) %init(XZMidRoll);
    if (NSClassFromString(@"AWEAwemeModel")) %init(XZAwemeModel);
    XZLog(@"ad blocking is %@", XZPref(XZKeyHideAds) ? @"on" : @"off");
}