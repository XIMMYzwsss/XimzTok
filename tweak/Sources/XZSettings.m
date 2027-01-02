#import "XZSettings.h"
#import "XZPrefs.h"
#import "XZLog.h"
#import <CoreText/CoreText.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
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

@interface XZSettingsViewController () <UIDocumentPickerDelegate>
@end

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
    [self rebuildSections];
}

- (void)rebuildSections {
    NSString *fontName = XZStringPref(XZKeyCustomFontName);
    NSString *fontFile = XZStringPref(XZKeyCustomFontFile);
    NSString *fontDetail = fontName.length > 0
        ? [NSString stringWithFormat:@"Active: %@ (%@)", fontName, fontFile]
        : @"Pick a .ttf, .otf, or .ttc font file from Files";

    NSMutableArray<NSDictionary *> *fontRows = [NSMutableArray arrayWithObjects:
        @{@"t": @"Custom font", @"d": @"Apply your imported font across TikTok", @"k": XZKeyCustomFont},
        @{@"t": @"Select font file…", @"d": fontDetail, @"kind": @"font_picker"},
        nil];
    if (fontFile.length > 0) {
        [fontRows addObject:@{@"t": @"Reset custom font", @"d": @"Delete imported font and restore TikTok default", @"kind": @"font_reset"}];
    }

    NSMutableArray<NSDictionary *> *receiptRows = [NSMutableArray arrayWithObject:
        @{@"t": @"Remove receipts",
          @"d": @"Choose which read & view receipts to block",
          @"k": XZKeyRemoveReceipts,
          @"live": @YES,
          @"expands": @YES}];
    if (XZPref(XZKeyRemoveReceipts)) {
        [receiptRows addObjectsFromArray:@[
            @{@"t": @"Opened messages",
              @"d": @"Read DMs without sending Seen receipts",
              @"k": XZKeyReceiptMessages,
              @"live": @YES},
            @{@"t": @"Viewed stories",
              @"d": @"Watch stories without appearing in Story Viewers",
              @"k": XZKeyReceiptStories,
              @"live": @YES},
            @{@"t": @"Viewed profile",
              @"d": @"Visit profiles without appearing in Profile Views",
              @"k": XZKeyReceiptProfile,
              @"live": @YES},
            @{@"t": @"Viewed TikTok video / upload",
              @"d": @"Watch videos & uploads without appearing in Post Views",
              @"k": XZKeyReceiptVideo,
              @"live": @YES},
            @{@"t": @"Typing indicator",
              @"d": @"Type in DMs without showing 'Typing…' to the other person",
              @"k": XZKeyReceiptTyping,
              @"live": @YES},
            @{@"t": @"Online / active status",
              @"d": @"Browse TikTok without reporting active status",
              @"k": XZKeyReceiptOnline,
              @"live": @YES},
        ]];
    }

    _sections = @[
        @{@"title": @"Features",
          @"footer": @"Visual layout changes take full effect after restarting TikTok.",
          @"rows": @[
              @{@"t": @"Liquid glass", @"d": @"Tab bar, search, comments, DMs and buttons", @"k": XZKeyGlass},
              @{@"t": @"Tab bar style", @"d": @"Default single bar or split 3-piece layout", @"k": XZKeyTabBarStyle, @"kind": @"picker"},
              @{@"t": @"Full-screen video", @"d": @"Stretch vertical videos & photos under the tab bar", @"k": XZKeyFullBleedVideo},
              @{@"t": @"Country flag on usernames", @"d": @"Show creator's country flag on videos and real profiles", @"k": XZKeyCountryFlag, @"live": @YES},
              @{@"t": @"Block ads", @"d": @"Hide splash, feed, comment and profile ads", @"k": XZKeyHideAds},
              @{@"t": @"OLED black", @"d": @"Turn dark grey and navy surfaces pure black", @"k": XZKeyOLED},
          ]},
        @{@"title": @"Typography",
          @"footer": @"Supports .ttf, .otf, and .ttc fonts. SF Symbols and TikTok icons are preserved.",
          @"rows": fontRows},
        @{@"title": @"Privacy & Receipts",
          @"footer": @"Receipt toggles apply immediately without restarting.",
          @"rows": receiptRows},
    ];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self rebuildSections];
    [self.tableView reloadData];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)promptRestartWithMessage:(NSString *)msg {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Restart required"
                                                                   message:(msg ?: @"Restart TikTok to apply this change?")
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

- (void)promptRestart {
    [self promptRestartWithMessage:nil];
}

- (void)presentFontFilePicker {
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    if (UTTypeFont) [types addObject:UTTypeFont];
    UTType *ttf = [UTType typeWithFilenameExtension:@"ttf"];
    if (ttf) [types addObject:ttf];
    UTType *otf = [UTType typeWithFilenameExtension:@"otf"];
    if (otf) [types addObject:otf];
    UTType *ttc = [UTType typeWithFilenameExtension:@"ttc"];
    if (ttc) [types addObject:ttc];
    if (types.count == 0 && UTTypeData) [types addObject:UTTypeData];

    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    picker.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *pickedURL = urls.firstObject;
    if (!pickedURL) return;

    BOOL accessing = [pickedURL startAccessingSecurityScopedResource];
    NSString *ext = pickedURL.pathExtension.lowercaseString;
    if (![@[@"ttf", @"otf", @"ttc"] containsObject:ext]) {
        if (accessing) [pickedURL stopAccessingSecurityScopedResource];
        UIAlertController *err = [UIAlertController alertControllerWithTitle:@"Invalid Font File"
                                                                     message:@"Please pick a .ttf, .otf, or .ttc font file."
                                                              preferredStyle:UIAlertControllerStyleAlert];
        [err addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:err animated:YES completion:nil];
        return;
    }

    NSString *destDir = XZFontsDirectory();
    NSString *oldFile = XZStringPref(XZKeyCustomFontFile);
    if (oldFile.length > 0) {
        [NSFileManager.defaultManager removeItemAtPath:[destDir stringByAppendingPathComponent:oldFile] error:nil];
    }

    NSString *safeName = [NSString stringWithFormat:@"custom_font.%@", ext];
    NSString *destPath = [destDir stringByAppendingPathComponent:safeName];
    [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];

    NSError *copyErr = nil;
    BOOL copied = [NSFileManager.defaultManager copyItemAtURL:pickedURL
                                                        toURL:[NSURL fileURLWithPath:destPath]
                                                        error:&copyErr];
    if (accessing) [pickedURL stopAccessingSecurityScopedResource];

    if (!copied) {
        XZError(@"font copy failed: %@", copyErr.localizedDescription);
        UIAlertController *err = [UIAlertController alertControllerWithTitle:@"Import Failed"
                                                                     message:(copyErr.localizedDescription ?: @"Could not copy font file.")
                                                              preferredStyle:UIAlertControllerStyleAlert];
        [err addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:err animated:YES completion:nil];
        return;
    }

    NSURL *savedURL = [NSURL fileURLWithPath:destPath];
    CFErrorRef cfErr = NULL;
    CTFontManagerRegisterFontsForURL((__bridge CFURLRef)savedURL, kCTFontManagerScopeProcess, &cfErr);
    if (cfErr) CFRelease(cfErr);

    NSString *resolvedPSName = nil;
    NSArray *descs = CFBridgingRelease(CTFontManagerCreateFontDescriptorsFromURL((__bridge CFURLRef)savedURL));
    for (id descObj in descs) {
        id attr = CFBridgingRelease(CTFontDescriptorCopyAttribute((__bridge CTFontDescriptorRef)descObj, kCTFontNameAttribute));
        if ([attr isKindOfClass:NSString.class] && ((NSString *)attr).length > 0) {
            resolvedPSName = (NSString *)attr;
            if ([UIFont fontWithName:resolvedPSName size:15.0] != nil) {
                break;
            }
        }
    }

    if (!resolvedPSName.length) {
        [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];
        UIAlertController *err = [UIAlertController alertControllerWithTitle:@"Unsupported Font"
                                                                     message:@"CoreText could not read a valid font face from this file."
                                                              preferredStyle:UIAlertControllerStyleAlert];
        [err addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:err animated:YES completion:nil];
        return;
    }

    XZSetStringPref(XZKeyCustomFontFile, safeName);
    XZSetStringPref(XZKeyCustomFontName, resolvedPSName);
    XZSetPref(XZKeyCustomFont, YES);
    XZLog(@"imported custom font: %@ (%@)", resolvedPSName, pickedURL.lastPathComponent);

    [self rebuildSections];
    [self.tableView reloadData];
    [self promptRestartWithMessage:[NSString stringWithFormat:@"Font \"%@\" imported. Restart TikTok now to apply it across the app?", resolvedPSName]];
}

- (void)resetCustomFont {
    NSString *oldFile = XZStringPref(XZKeyCustomFontFile);
    if (oldFile.length > 0) {
        [NSFileManager.defaultManager removeItemAtPath:[XZFontsDirectory() stringByAppendingPathComponent:oldFile] error:nil];
    }
    XZSetStringPref(XZKeyCustomFontFile, @"");
    XZSetStringPref(XZKeyCustomFontName, @"");
    XZSetPref(XZKeyCustomFont, NO);
    [self rebuildSections];
    [self.tableView reloadData];
    [self promptRestartWithMessage:@"Custom font cleared. Restart TikTok to restore the default font?"];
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

    NSDictionary *row = _sections[indexPath.section][@"rows"][indexPath.row];
    NSString *kind = row[@"kind"];

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.text = row[@"t"];
    cell.detailTextLabel.text = row[@"d"];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;

    if ([kind isEqualToString:@"font_picker"]) {
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.textLabel.textColor = UIColor.systemBlueColor;
        return cell;
    }

    if ([kind isEqualToString:@"font_reset"]) {
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.textLabel.textColor = UIColor.systemRedColor;
        return cell;
    }

    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    NSString *key = row[@"k"];
    if ([kind isEqualToString:@"picker"]) {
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
            [weakSelf rebuildSections];
            [weakSelf.tableView reloadData];
            [weakSelf promptRestart];
        }];
        splitAction.state = isSplit ? UIMenuElementStateOn : UIMenuElementStateOff;
        UIAction *defaultAction = [UIAction actionWithTitle:@"Default (Single bar)"
                                                      image:nil
                                                 identifier:nil
                                                    handler:^(__kindof UIAction *action) {
            XZSetStringPref(XZKeyTabBarStyle, @"default");
            [weakSelf rebuildSections];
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
        [self rebuildSections];
        [tableView reloadData];
        [self promptRestart];
        return;
    }
    if ((NSUInteger)indexPath.section < _sections.count) {
        NSDictionary *row = _sections[indexPath.section][@"rows"][indexPath.row];
        NSString *kind = row[@"kind"];
        if ([kind isEqualToString:@"font_picker"]) {
            [self presentFontFilePicker];
        } else if ([kind isEqualToString:@"font_reset"]) {
            [self resetCustomFont];
        }
    }
}

- (void)toggled:(UISwitch *)toggle {
    NSString *key = toggle.accessibilityIdentifier;
    if (!key.length) return;
    XZSetPref(key, toggle.on);

    if ([key isEqualToString:XZKeyCustomFont] && toggle.on && XZStringPref(XZKeyCustomFontFile).length == 0) {
        [self presentFontFilePicker];
        return;
    }

    // Find matching row metadata to check whether this toggle expands rows or applies live
    BOOL isLive = NO;
    BOOL expands = NO;
    NSInteger matchedSection = NSNotFound;
    for (NSUInteger s = 0; s < _sections.count; s++) {
        for (NSDictionary *row in _sections[s][@"rows"]) {
            if ([row[@"k"] isEqualToString:key]) {
                isLive = [row[@"live"] boolValue];
                expands = [row[@"expands"] boolValue];
                matchedSection = (NSInteger)s;
                break;
            }
        }
        if (matchedSection != NSNotFound) break;
    }

    if (expands && matchedSection != NSNotFound) {
        [self rebuildSections];
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:(NSUInteger)matchedSection]
                      withRowAnimation:UITableViewRowAnimationAutomatic];
    }

    if (!isLive) {
        [self promptRestart];
    }
}

@end
