#import "XZSettings.h"
#import "XZPrefs.h"

static UIViewController *topController(void) {
    UIWindow *key = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) key = window;
        }
    }
    UIViewController *top = key.rootViewController;
    while (top.presentedViewController) top = top.presentedViewController;
    return top;
}

void XZPresentSettings(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = topController();
        if (!top) return;
        XZSettingsViewController *settings = [[XZSettingsViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:settings];
        nav.modalPresentationStyle = UIModalPresentationFullScreen;
        [top presentViewController:nav animated:YES completion:nil];
    });
}

@implementation XZSettingsViewController {
    NSArray<NSDictionary *> *_sections;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"XimzTok";
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    _sections = @[
        @{@"title": @"Liquid glass",
          @"footer": @"Restart TikTok after changing these so every screen redraws.",
          @"rows": @[
              @{@"t": @"Liquid glass", @"d": @"Master switch for everything below", @"k": XZKeyGlass},
              @{@"t": @"Tab bar", @"d": @"Glass capsule behind the bottom icons", @"k": XZKeyGlassTabBar},
              @{@"t": @"Buttons", @"d": @"Follow, search and navigation buttons", @"k": XZKeyGlassButtons},
              @{@"t": @"Extra chrome", @"d": @"Comment, entrance and share buttons", @"k": XZKeyGlassExtra},
          ]},
        @{@"title": @"Ads",
          @"footer": @"Blocks feed ads, splash ads, comment ads and profile ads.",
          @"rows": @[
              @{@"t": @"Block ads", @"d": @"Hide ads across the app", @"k": XZKeyHideAds},
          ]},
        @{@"title": @"Appearance",
          @"rows": @[
              @{@"t": @"OLED black", @"d": @"Dark greys and navy turn pure black", @"k": XZKeyOLED},
          ]},
    ];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return _sections.count + 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if ((NSUInteger)section == _sections.count) return 1;
    return [_sections[section][@"rows"] count];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if ((NSUInteger)section == _sections.count) return @"About";
    return _sections[section][@"title"];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if ((NSUInteger)section == _sections.count) return nil;
    return _sections[section][@"footer"];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if ((NSUInteger)indexPath.section == _sections.count) {
        cell.textLabel.text = @"XimzTok";
        cell.detailTextLabel.text = [NSString stringWithFormat:@"Version %s", XZ_VERSION];
        return cell;
    }
    NSDictionary *row = _sections[indexPath.section][@"rows"][indexPath.row];
    cell.textLabel.text = row[@"t"];
    cell.detailTextLabel.text = row[@"d"];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    UISwitch *toggle = [[UISwitch alloc] init];
    NSString *key = row[@"k"];
    toggle.on = XZPref(key);
    toggle.accessibilityIdentifier = key;
    [toggle addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (void)toggled:(UISwitch *)toggle {
    if (toggle.accessibilityIdentifier) XZSetPref(toggle.accessibilityIdentifier, toggle.on);
}

@end
