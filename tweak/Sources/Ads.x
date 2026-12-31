#import <UIKit/UIKit.h>
#import <string.h>
#import "XZPrefs.h"
#import "XZLog.h"

static BOOL gLoggedFirstAdBlock;

static BOOL xzModelIsAd(id model) {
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
    for (NSString *name in selectors) {
        SEL sel = NSSelectorFromString(name);
        if (![model respondsToSelector:sel]) continue;
        @try {
            NSMethodSignature *sig = [model methodSignatureForSelector:sel];
            if (!sig || strcmp(sig.methodReturnType, @encode(BOOL)) != 0) continue;
            NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
            inv.selector = sel;
            [inv invokeWithTarget:model];
            BOOL value = NO;
            [inv getReturnValue:&value];
            if (value) {
                if (!gLoggedFirstAdBlock) {
                    gLoggedFirstAdBlock = YES;
                    XZLog(@"blocked ad model via %@", name);
                }
                return YES;
            }
        } @catch (NSException *ex) {
            XZError(@"ad check %@ threw: %@", name, ex.reason ?: ex.name);
        }
    }
    return NO;
}

// Returns a new filtered array without mutating the backing NSMutableArray in place,
// avoiding index-out-of-bounds crashes during table/collection view updates.
static id xzFilterAdList(id list) {
    if (!XZPref(XZKeyHideAds) || ![list isKindOfClass:NSArray.class]) return list;
    NSArray *array = (NSArray *)list;
    BOOL found = NO;
    for (id item in array) {
        if (xzModelIsAd(item)) {
            found = YES;
            break;
        }
    }
    if (!found) return list;
    NSMutableArray *kept = [NSMutableArray arrayWithCapacity:array.count];
    for (id item in array) {
        if (!xzModelIsAd(item)) [kept addObject:item];
    }
    return kept;
}

static BOOL xzIsAdView(UIView *view) {
    if (!view) return NO;
    NSString *name = NSStringFromClass(view.class);
    return [name containsString:@"BDASplash"]
        || [name containsString:@"AwesomeSplash"]
        || [name containsString:@"SplashAd"]
        || [name isEqualToString:@"AWESplashFakeLaunchScreenView"];
}

// O(1) check on newly added window subviews only — never recursively walks the view tree.
%hook UIWindow
- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (XZPref(XZKeyHideAds) && xzIsAdView(subview)) {
        subview.hidden = YES;
        subview.alpha = 0;
        subview.userInteractionEnabled = NO;
    }
}
%end

%group XZListAds
%hook AWEListDataController
- (id)dataSource {
    return xzFilterAdList(%orig);
}
%end
%end

%group XZHotAds
%hook AWEHotListDataController
- (id)dataSource {
    return xzFilterAdList(%orig);
}
%end
%end

%group XZAwemeModel
%hook AWEAwemeModel
- (id)initWithDictionary:(id)dict error:(id *)error {
    id orig = %orig;
    return orig && xzModelIsAd(orig) ? nil : orig;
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
- (BOOL)hasAwesomeSplash {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
- (BOOL)canShowSplashWithTabType:(NSInteger)tab {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
- (BOOL)canShowSplashModelWithSplashID:(id)splashID {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
- (BOOL)canAwesomeSplashShow {
    return XZPref(XZKeyHideAds) ? NO : %orig;
}
- (BOOL)likelyShowSplashInColdLaunch {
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

%ctor {
    %init;
    if (NSClassFromString(@"AWEListDataController")) %init(XZListAds);
    if (NSClassFromString(@"AWEHotListDataController")) %init(XZHotAds);
    if (NSClassFromString(@"AWEAwemeModel")) %init(XZAwemeModel);
    if (NSClassFromString(@"AWESplashManager")) %init(XZSplashManager);
    if (NSClassFromString(@"AWEAwesomeSplashManager")) %init(XZAwesomeSplash);
    if (NSClassFromString(@"BDASplashManager")) %init(XZBDASplash);
    if (NSClassFromString(@"TTAdSplashUDPManager")) %init(XZUDPSplash);
    if (NSClassFromString(@"TTKSplashSDKi18NNewAdapter")) %init(XZSplashAdapter);
    if (NSClassFromString(@"TTKCommerceProfileAdDataHelper")) %init(XZProfileAds);
    if (NSClassFromString(@"TTKFeedDetailCommerceComponent")) %init(XZDetailCommerce);
    if (NSClassFromString(@"TTKCommentAdsCellComponent")) %init(XZCommentAds);
    if (NSClassFromString(@"AWECommentListHeaderView")) %init(XZCommentHeaderAds);
    if (NSClassFromString(@"TTKCommentADGuideViewComponent")) %init(XZCommentGuideAds);
    if (NSClassFromString(@"TTKCommerceInteractionMidRollLongVideoManager")) %init(XZMidRoll);
}
