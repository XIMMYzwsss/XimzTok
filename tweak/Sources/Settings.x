#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "XZSettings.h"
#import "XZLog.h"

// TikTok's own settings classes. Only the members used here are declared.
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
- (void)xzAddRow;
@end

static NSString *const kXZRowID = @"ximztok_settings";

%hook TTKSettingsBaseCellPlugin
- (void)didSelectItemAtIndex:(NSInteger)index {
    if ([self.itemModel.identifier isEqualToString:kXZRowID]) {
        XZPresentSettings();
        return;
    }
    %orig;
}
%end

%hook AWESettingsNormalSectionViewModel
- (void)viewDidLoad {
    %orig;
    if ([self.sectionIdentifier isEqualToString:@"account"]) [self xzAddRow];
}
- (void)setModelsArray:(NSArray *)modelsArray {
    %orig;
    if ([self.sectionIdentifier isEqualToString:@"account"]) [self xzAddRow];
}
%new
- (void)xzAddRow {
    Class pluginClass = NSClassFromString(@"TTKSettingsBaseCellPlugin");
    Class itemClass = NSClassFromString(@"AWESettingItemModel");
    if (!pluginClass || !itemClass) {
        XZLog(@"settings row skipped, plugin %@ item %@", pluginClass ? @"ok" : @"missing", itemClass ? @"ok" : @"missing");
        return;
    }
    for (id existing in self.modelsArray) {
        if (![existing isKindOfClass:pluginClass]) continue;
        if ([((TTKSettingsBaseCellPlugin *)existing).itemModel.identifier isEqualToString:kXZRowID]) return;
    }
    TTKSettingsBaseCellPlugin *cell = [[pluginClass alloc] initWithPluginContext:self.context];
    AWESettingItemModel *item = [[itemClass alloc] initWithIdentifier:kXZRowID];
    item.title = @"XimzTok";
    item.detail = @"Liquid glass and ad blocking";
    item.iconImage = [[UIImage systemImageNamed:@"sparkles"] imageWithTintColor:UIColor.systemGrayColor
                                                                  renderingMode:UIImageRenderingModeAlwaysOriginal];
    item.type = 99;
    cell.itemModel = item;
    [self insertModel:cell atIndex:0 animated:NO];
    XZLog(@"added XimzTok row to settings section %@", self.sectionIdentifier);
}
%end

static const void *kXZTabGestureKey = &kXZTabGestureKey;

// Fallback entry: long-press the tab bar for two seconds.
%hook UITabBar
- (void)didMoveToWindow {
    %orig;
    if (!self.window || objc_getAssociatedObject(self, kXZTabGestureKey)) return;
    objc_setAssociatedObject(self, kXZTabGestureKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(xzTabLongPress:)];
    press.minimumPressDuration = 2.0;
    [self addGestureRecognizer:press];
}
%new
- (void)xzTabLongPress:(UILongPressGestureRecognizer *)press {
    if (press.state == UIGestureRecognizerStateBegan) XZPresentSettings();
}
%end

%ctor {
    %init;
}
