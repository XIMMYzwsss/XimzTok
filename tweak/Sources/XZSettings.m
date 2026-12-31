#import "XZSettings.h"
#import "XZPrefs.h"

static UIViewController *xzTopController(void) {
    UIWindow *key = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) {
                key = window;
                break;
            }
        }
        if (key) break;
    }
    UIViewController *top = key.rootViewController;
    while (top.presentedViewController) {
        top = top.presentedViewController;
    }
    return top;
}

void XZPresentSettings(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = xzTopController();
        if (!top) return;
        if ([top isKindOfClass:UINavigationController.class]) {
            UINavigationController *existing = (UINavigationController *)top;
            if ([existing.viewControllers.firstObject isKindOfClass:XZSettingsViewController.class]) return;
        }
        XZSettingsViewController *vc = [[XZSettingsViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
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
    self.view.backgroundColor = UIColor.blackColor;
    self.tableView.backgroundColor = UIColor.blackColor;
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self
                                                      action:@selector(close)];
    _sections = @[
        @{@"title": @"Liquid Glass",
          @"footer": @"Some changes apply fully after restarting TikTok.",
          @"rows": @[
              @{@"t": @"Liquid glass", @"d": @"Master switch for glass effects", @"k": XZKeyGlass},
              @{@"t": @"Tab bar", @"d": @"Glass capsule behind the bottom bar", @"k": XZKeyGlassTabBar},
              @{@"t": @"Navigation & search", @"d": @"Nav icons, back/close buttons and search bars", @"k": XZKeyGlassButtons},
          ]},
        @{@"title": @"Ads",
          @"footer": @"Blocks splash, feed, profile, comment and mid-roll ads.",
          @"rows": @[
              @{@"t": @"Block ads", @"d": @"Hide ads across TikTok", @"k": XZKeyHideAds},
          ]},
        @{@"title": @"Appearance",
          @"rows": @[
              @{@"t": @"OLED black", @"d": @"Turn dark grey and navy surfaces pure black", @"k": XZKeyOLED},
          ]},
    ];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)_sections.count + 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if ((NSUInteger)section == _sections.count) return 2;
    return (NSInteger)[_sections[section][@"rows"] count];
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
    if ((NSUInteger)indexPath.section == _sections.count) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        if (indexPath.row == 0) {
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"Version";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%s", XZ_VERSION];
        } else {
            cell.textLabel.text = @"Reset to defaults";
            cell.textLabel.textColor = UIColor.systemRedColor;
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
        }
        return cell;
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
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

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ((NSUInteger)indexPath.section == _sections.count && indexPath.row == 1) {
        XZResetPrefs();
        [tableView reloadData];
    }
}

- (void)toggled:(UISwitch *)toggle {
    if (!toggle.accessibilityIdentifier) return;
    XZSetPref(toggle.accessibilityIdentifier, toggle.on);
}

@end
