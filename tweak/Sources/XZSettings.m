#import "XZSettings.h"
#import "XZPrefs.h"
#import "XZLog.h"
#import <stdlib.h>

@interface XZDebugLogViewController : UIViewController
@end

@implementation XZDebugLogViewController {
    UITextView *_textView;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Debug Log";
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = UIColor.blackColor;

    UIBarButtonItem *copyItem = [[UIBarButtonItem alloc] initWithTitle:@"Copy"
                                                                 style:UIBarButtonItemStylePlain
                                                                target:self
                                                                action:@selector(copyLogs)];
    UIBarButtonItem *clearItem = [[UIBarButtonItem alloc] initWithTitle:@"Clear"
                                                                  style:UIBarButtonItemStylePlain
                                                                 target:self
                                                                 action:@selector(clearLogs)];
    self.navigationItem.rightBarButtonItems = @[copyItem, clearItem];

    _textView = [[UITextView alloc] initWithFrame:self.view.bounds];
    _textView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _textView.backgroundColor = UIColor.blackColor;
    _textView.textColor = UIColor.labelColor;
    _textView.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightRegular];
    _textView.editable = NO;
    _textView.alwaysBounceVertical = YES;
    _textView.textContainerInset = UIEdgeInsetsMake(12, 10, 24, 10);
    [self.view addSubview:_textView];
    [self reloadLogs];
}

- (void)reloadLogs {
    NSArray<NSString *> *logs = XZGetLogs();
    if (logs.count == 0) {
        _textView.text = @"No log entries yet.";
        return;
    }
    _textView.text = [logs componentsJoinedByString:@"\n"];
    if (_textView.text.length > 0) {
        NSRange bottom = NSMakeRange(_textView.text.length - 1, 1);
        [_textView scrollRangeToVisible:bottom];
    }
}

- (void)copyLogs {
    UIPasteboard.generalPasteboard.string = _textView.text ?: @"";
    UIAlertController *done = [UIAlertController alertControllerWithTitle:@"Copied"
                                                                  message:@"Debug log copied to clipboard."
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [done addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:done animated:YES completion:nil];
}

- (void)clearLogs {
    XZClearLogs();
    [self reloadLogs];
}

@end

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
        @{@"title": @"Features",
          @"footer": @"All changes take full effect after restarting TikTok.",
          @"rows": @[
              @{@"t": @"Liquid glass", @"d": @"Tab bar, search, comments, DMs and buttons", @"k": XZKeyGlass},
              @{@"t": @"Tab bar style", @"d": @"Default single bar or split 3-piece layout", @"k": XZKeyTabBarStyle, @"kind": @"picker"},
              @{@"t": @"Full-screen video", @"d": @"Stretch videos down under the tab bar", @"k": XZKeyFullBleedVideo},
              @{@"t": @"Block ads", @"d": @"Hide splash, feed, comment and profile ads", @"k": XZKeyHideAds},
              @{@"t": @"OLED black", @"d": @"Turn dark grey and navy surfaces pure black", @"k": XZKeyOLED},
          ]},
    ];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)promptRestart {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Restart required"
                                                                   message:@"Restart TikTok to apply this change?"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Later"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Restart now"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
        [NSUserDefaults.standardUserDefaults synchronize];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            exit(0);
        });
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)_sections.count + 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if ((NSUInteger)section == _sections.count) return 1;
    if ((NSUInteger)section == _sections.count + 1) return 2;
    return (NSInteger)[_sections[section][@"rows"] count];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if ((NSUInteger)section == _sections.count) return @"Diagnostics";
    if ((NSUInteger)section == _sections.count + 1) return @"About";
    return _sections[section][@"title"];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if ((NSUInteger)section == _sections.count) return @"Shows errors, hook status, and layout info.";
    if ((NSUInteger)section == _sections.count + 1) return nil;
    return _sections[section][@"footer"];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if ((NSUInteger)indexPath.section == _sections.count) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.textLabel.text = @"Debug log";
        NSUInteger total = XZGetLogs().count;
        NSUInteger errs = XZErrorCount();
        if (errs > 0) {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu err / %lu", (unsigned long)errs, (unsigned long)total];
            cell.detailTextLabel.textColor = UIColor.systemRedColor;
        } else {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu entries", (unsigned long)total];
        }
        return cell;
    }

    if ((NSUInteger)indexPath.section == _sections.count + 1) {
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

    NSString *key = row[@"k"];
    if ([row[@"kind"] isEqualToString:@"picker"]) {
        NSString *current = XZStringPref(key);
        BOOL isSplit = [current isEqualToString:@"split"];
        UIButton *dropdown = [UIButton buttonWithType:UIButtonTypeSystem];
        [dropdown setTitle:(isSplit ? @"Split ▾" : @"Default ▾") forState:UIControlStateNormal];
        dropdown.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        [dropdown sizeToFit];
        dropdown.showsMenuAsPrimaryAction = YES;
        __weak typeof(self) weakSelf = self;
        UIAction *splitAction = [UIAction actionWithTitle:@"Split (Home+Shop | + | Inbox+Profile)"
                                                    image:nil
                                               identifier:nil
                                                  handler:^(__kindof UIAction *action) {
            XZSetStringPref(XZKeyTabBarStyle, @"split");
            [weakSelf.tableView reloadData];
            [weakSelf promptRestart];
        }];
        splitAction.state = isSplit ? UIMenuElementStateOn : UIMenuElementStateOff;
        UIAction *defaultAction = [UIAction actionWithTitle:@"Default (Single bar)"
                                                      image:nil
                                                 identifier:nil
                                                    handler:^(__kindof UIAction *action) {
            XZSetStringPref(XZKeyTabBarStyle, @"default");
            [weakSelf.tableView reloadData];
            [weakSelf promptRestart];
        }];
        defaultAction.state = !isSplit ? UIMenuElementStateOn : UIMenuElementStateOff;
        dropdown.menu = [UIMenu menuWithTitle:@"Tab bar style" children:@[splitAction, defaultAction]];
        cell.accessoryView = dropdown;
        return cell;
    }

    UISwitch *toggle = [[UISwitch alloc] init];
    toggle.on = XZPref(key);
    toggle.accessibilityIdentifier = key;
    [toggle addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ((NSUInteger)indexPath.section == _sections.count) {
        XZDebugLogViewController *logVC = [[XZDebugLogViewController alloc] init];
        [self.navigationController pushViewController:logVC animated:YES];
        return;
    }
    if ((NSUInteger)indexPath.section == _sections.count + 1 && indexPath.row == 1) {
        XZResetPrefs();
        [tableView reloadData];
        [self promptRestart];
    }
}

- (void)toggled:(UISwitch *)toggle {
    if (!toggle.accessibilityIdentifier) return;
    XZSetPref(toggle.accessibilityIdentifier, toggle.on);
    [self promptRestart];
}

@end
