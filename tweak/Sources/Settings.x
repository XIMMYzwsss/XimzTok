#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "XZSettings.h"
#import "XZLog.h"

@interface AWESettingItemModel : NSObject
- (instancetype)initWithIdentifier:(NSString *)identifier;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *detail;
@property (nonatomic, strong) UIImage *iconImage;
@property (nonatomic, assign) NSInteger type;
@end

@interface TTKSettingsBaseCellPlugin : NSObject
- (instancetype)initWithPluginContext:(id)context;
@property (nonatomic, strong) AWESettingItemModel *itemModel;
@end

@interface AWESettingsNormalSectionViewModel : NSObject
@property (nonatomic, copy) NSString *sectionIdentifier;
@property (nonatomic, strong) NSArray *modelsArray;
@property (nonatomic, strong) id context;
- (void)insertModel:(id)model atIndex:(NSInteger)index animated:(BOOL)animated;
- (void)xzInsertSettingsRowIfNeeded;
@end

static NSString *const kXZSettingsRowID = @"ximztok_settings";
static const void *kXZTabGestureKey = &kXZTabGestureKey;

%group XZSettingsRow
%hook TTKSettingsBaseCellPlugin
- (void)didSelectItemAtIndex:(NSInteger)index {
    if ([self.itemModel.identifier isEqualToString:kXZSettingsRowID]) {
        XZPresentSettings();
        return;
    }
    %orig;
}
%end

%hook AWESettingsNormalSectionViewModel
- (void)viewDidLoad {
    %orig;
    if ([self.sectionIdentifier isEqualToString:@"account"]) [self xzInsertSettingsRowIfNeeded];
}
- (void)setModelsArray:(NSArray *)modelsArray {
    %orig;
    if ([self.sectionIdentifier isEqualToString:@"account"]) [self xzInsertSettingsRowIfNeeded];
}
%new
- (void)xzInsertSettingsRowIfNeeded {
    Class pluginClass = NSClassFromString(@"TTKSettingsBaseCellPlugin");
    Class itemClass = NSClassFromString(@"AWESettingItemModel");
    if (!pluginClass || !itemClass) return;

    for (id existing in self.modelsArray) {
        if (![existing isKindOfClass:pluginClass]) continue;
        AWESettingItemModel *item = ((TTKSettingsBaseCellPlugin *)existing).itemModel;
        if ([item.identifier isEqualToString:kXZSettingsRowID]) return;
    }

    TTKSettingsBaseCellPlugin *plugin = [[pluginClass alloc] initWithPluginContext:self.context];
    AWESettingItemModel *item = [[itemClass alloc] initWithIdentifier:kXZSettingsRowID];
    item.title = @"XimzTok";
    item.detail = @"Liquid glass, OLED and ad blocking";
    UIImage *icon = [UIImage systemImageNamed:@"sparkles"];
    if (icon) {
        item.iconImage = [icon imageWithTintColor:UIColor.systemGrayColor
                                    renderingMode:UIImageRenderingModeAlwaysOriginal];
    }
    item.type = 99;
    plugin.itemModel = item;
    [self insertModel:plugin atIndex:0 animated:NO];
}
%end
%end

static void xzAttachFallbackGesture(UIView *bar) {
    if (!bar || !bar.window || objc_getAssociatedObject(bar, kXZTabGestureKey)) return;
    objc_setAssociatedObject(bar, kXZTabGestureKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc]
        initWithTarget:bar action:@selector(xzHandleTabBarLongPress:)];
    press.minimumPressDuration = 2.0;
    [bar addGestureRecognizer:press];
}

%hook UITabBar
- (void)didMoveToWindow {
    %orig;
    xzAttachFallbackGesture(self);
}
%new
- (void)xzHandleTabBarLongPress:(UILongPressGestureRecognizer *)press {
    if (press.state == UIGestureRecognizerStateBegan) XZPresentSettings();
}
%end

%ctor {
    %init;
    if (NSClassFromString(@"TTKSettingsBaseCellPlugin")
        && NSClassFromString(@"AWESettingItemModel")
        && NSClassFromString(@"AWESettingsNormalSectionViewModel")) {
        %init(XZSettingsRow);
        XZLog(@"settings row hook installed");
    } else {
        XZWarn(@"settings row classes missing; long-press fallback active");
    }
}
