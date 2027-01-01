#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "XZPrefs.h"
#import "XZLog.h"

// Native TikTok 48.3.0 Liquid Glass switches discovered in MusicallyCore:
// Enabling TikTok's own TUXExperiments and component flags gives genuine,
// smooth, native iOS 26 Liquid Glass across buttons, menus, sheets, dialogs,
// toasts, popovers, notices, push banners, search/nav bars, and relation pills.

static BOOL xzGlassOn(void) {
    return XZPref(XZKeyGlass);
}

%group XZTUXExperiments
%hook _TtC12TUXSwiftBase14TUXExperiments
- (BOOL)isLiquidGlassButtonEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isLiquidGlassMenuEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isLiquidGlassIntroPanelEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isLiquidGlassToastEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isLiquidGlassCenterToastEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isLiquidGlassBottomToastEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isLiquidGlassFloatingNoticeEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isLiquidGlassInAppPushEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isLiquidGlassModalEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isLiquidGlassPopoverEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isLiquidGlassSheetEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isLiquidGlassDialogEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isNavBarUpdateEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isSwiftNavBarUpdateEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isSearchBarUpdateEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)isSegmentedControlUpdateEnabled { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZTUXAppInfo
%hook _TtC12TUXSwiftBase15TUXAppInfoUtils
+ (BOOL)supportLiquidGlass { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZInAppPush
%hook TTKInAppPushContainerView
- (BOOL)p_enableLiquidGlass { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZInAppPushLeft
%hook TTKInAppPushLeftTemplateView
- (BOOL)p_enableLiquidGlass { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZDetailsBtnGlass
%hook TTKAnimatedDetailsActionButton
- (BOOL)enableLiquidGlass { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZRelationBtnGlass
%hook TTKRelationButton
- (BOOL)disableLiquidGlass { return xzGlassOn() ? NO : %orig; }
%end
%end

%group XZRelationAvatarGlass
%hook TTKRelationAvatarIconButton
- (BOOL)disableLiquidGlass { return xzGlassOn() ? NO : %orig; }
%end
%end

%group XZRelationStoryGlass
%hook TTKRelationImmersiveStoryBottomButton
- (BOOL)disableLiquidGlass { return xzGlassOn() ? NO : %orig; }
%end
%end

%group XZVisualSearchConfig
%hook TTKVisualSearchAppearanceConfig
- (BOOL)feedTagLiquidGlassEnabled { return xzGlassOn() ? YES : %orig; }
- (BOOL)resultLiquidGlassEnabled { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZVisualSearchContent
%hook TTKSearchVisualSearchContentView
- (BOOL)usesLiquidGlassPanel { return xzGlassOn() ? YES : %orig; }
- (BOOL)usesLiquidGlassAppearance { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZVisualSearchTag
%hook TTKVisualSearchTagView
- (BOOL)usesLiquidGlassSurface { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZSearchBubble
%hook SearchVisualResultBubbleController
- (BOOL)usesLiquidGlassSurface { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZBigCardGlass
%hook TTKFeedUserRecommendCardCollectionViewCell
- (BOOL)p_isBigCardLiquidGlassEnabled { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZBigCardLayoutGlass
%hook TTKFeedUserRecommendCardLayout
- (BOOL)liquidGlassEnabled { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZRelationLabelGlass
%hook TTKRelationLabel
- (BOOL)disableLiquidGlass { return xzGlassOn() ? NO : %orig; }
%end
%end

%group XZRefECBannerGlass
%hook TTKReferralECommerceBannerView
- (BOOL)isLiquidGlassEnabled { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZRefVideoBannerGlass
%hook TTKReferralFeedVideoBannerView
- (BOOL)isLiquidGlassEnabled { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZPhotoModeABGlass
%hook TTKPhotoModeABTest
+ (BOOL)enablePhotomodeLiquidGlassAdaption { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZTTKABTestGlass
%hook TTKABTest
+ (BOOL)feedStandardButtonEnableLiquidGlass { return xzGlassOn() ? YES : %orig; }
+ (BOOL)ugFeedCardLiquidGlassEnable { return xzGlassOn() ? YES : %orig; }
+ (BOOL)enableBigCardLiquidGlass { return xzGlassOn() ? YES : %orig; }
+ (BOOL)studioMusicDetailBottomButtonLiquidGlass { return xzGlassOn() ? YES : %orig; }
+ (BOOL)studioTextEditorAdaptLiquidGlass { return xzGlassOn() ? YES : %orig; }
+ (BOOL)storyFixViewerListRelationButtonLiquidGlass { return xzGlassOn() ? YES : %orig; }
+ (BOOL)innerPushLiquidGlassEnableFlag { return xzGlassOn() ? YES : %orig; }
+ (BOOL)innerPushLiquidGlassEnable { return xzGlassOn() ? YES : %orig; }
+ (BOOL)innerPushLiquidGlassInteractiveEnableFlag { return xzGlassOn() ? YES : %orig; }
+ (BOOL)innerPushLiquidGlassInteractiveEnable { return xzGlassOn() ? YES : %orig; }
+ (BOOL)ecPdpStoreV2EnableLiquidGlass { return xzGlassOn() ? YES : %orig; }
+ (BOOL)ecMixMallLiquidGlassEnabled { return xzGlassOn() ? YES : %orig; }
%end
%end

%group XZABTestCodeGenGlass
%hook ABTestCodeGen
- (BOOL)feedStandardButtonEnableLiquidGlass { return xzGlassOn() ? YES : %orig; }
- (BOOL)ugFeedCardLiquidGlassEnable { return xzGlassOn() ? YES : %orig; }
- (BOOL)enableBigCardLiquidGlass { return xzGlassOn() ? YES : %orig; }
- (BOOL)studioMusicDetailBottomButtonLiquidGlass { return xzGlassOn() ? YES : %orig; }
- (BOOL)studioTextEditorAdaptLiquidGlass { return xzGlassOn() ? YES : %orig; }
- (BOOL)storyFixViewerListRelationButtonLiquidGlass { return xzGlassOn() ? YES : %orig; }
- (BOOL)innerPushLiquidGlassEnableFlag { return xzGlassOn() ? YES : %orig; }
- (BOOL)innerPushLiquidGlassEnable { return xzGlassOn() ? YES : %orig; }
- (BOOL)innerPushLiquidGlassInteractiveEnableFlag { return xzGlassOn() ? YES : %orig; }
- (BOOL)innerPushLiquidGlassInteractiveEnable { return xzGlassOn() ? YES : %orig; }
- (BOOL)ecPdpStoreV2EnableLiquidGlass { return xzGlassOn() ? YES : %orig; }
- (BOOL)ecMixMallLiquidGlassEnabled { return xzGlassOn() ? YES : %orig; }
%end
%end

%ctor {
    int count = 0;
    if (objc_getClass("_TtC12TUXSwiftBase14TUXExperiments")) { %init(XZTUXExperiments); count++; }
    else XZWarn(@"TUXExperiments missing");
    if (objc_getClass("_TtC12TUXSwiftBase15TUXAppInfoUtils")) { %init(XZTUXAppInfo); count++; }
    if (NSClassFromString(@"TTKInAppPushContainerView")) { %init(XZInAppPush); count++; }
    if (NSClassFromString(@"TTKInAppPushLeftTemplateView")) { %init(XZInAppPushLeft); count++; }
    if (NSClassFromString(@"TTKAnimatedDetailsActionButton")) { %init(XZDetailsBtnGlass); count++; }
    if (NSClassFromString(@"TTKRelationButton")) { %init(XZRelationBtnGlass); count++; }
    if (NSClassFromString(@"TTKRelationAvatarIconButton")) { %init(XZRelationAvatarGlass); count++; }
    if (NSClassFromString(@"TTKRelationImmersiveStoryBottomButton")) { %init(XZRelationStoryGlass); count++; }
    if (NSClassFromString(@"TTKVisualSearchAppearanceConfig")) { %init(XZVisualSearchConfig); count++; }
    if (NSClassFromString(@"TTKSearchVisualSearchContentView")) { %init(XZVisualSearchContent); count++; }
    if (NSClassFromString(@"TTKVisualSearchTagView")) { %init(XZVisualSearchTag); count++; }
    if (NSClassFromString(@"SearchVisualResultBubbleController")) { %init(XZSearchBubble); count++; }
    if (NSClassFromString(@"TTKFeedUserRecommendCardCollectionViewCell")) { %init(XZBigCardGlass); count++; }
    if (NSClassFromString(@"TTKFeedUserRecommendCardLayout")) { %init(XZBigCardLayoutGlass); count++; }
    if (NSClassFromString(@"TTKRelationLabel")) { %init(XZRelationLabelGlass); count++; }
    if (NSClassFromString(@"TTKReferralECommerceBannerView")) { %init(XZRefECBannerGlass); count++; }
    if (NSClassFromString(@"TTKReferralFeedVideoBannerView")) { %init(XZRefVideoBannerGlass); count++; }
    if (NSClassFromString(@"TTKPhotoModeABTest")) { %init(XZPhotoModeABGlass); count++; }
    if (NSClassFromString(@"TTKABTest")) { %init(XZTTKABTestGlass); count++; }
    if (NSClassFromString(@"ABTestCodeGen")) { %init(XZABTestCodeGenGlass); count++; }
    XZLog(@"native liquid glass groups installed: %d", count);
}
