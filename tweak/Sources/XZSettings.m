#import "XZSettings.h"
#import "XZPrefs.h"
#import "XZLog.h"
#import <CoreText/CoreText.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <stdlib.h>

@interface XZSettingsNavigationController : UINavigationController
@end
@implementation XZSettingsNavigationController
@end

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
            if (window.isKeyWindow && ![NSStringFromClass(window.class) hasPrefix:@"XZ"]) {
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
        XZSettingsNavigationController *nav = [[XZSettingsNavigationController alloc] initWithRootViewController:vc];
        nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        [top presentViewController:nav animated:YES completion:nil];
    });
}

@interface XZSettingsViewController () <UIDocumentPickerDelegate, UIColorPickerViewControllerDelegate, UISearchResultsUpdating>
@end

@implementation XZSettingsViewController {
    NSArray<NSDictionary *> *_allSections;
    NSArray<NSDictionary *> *_visibleSections;
    UISearchController *_searchController;
    NSString *_searchQuery;
    NSString *_activeColorPrefKey; // XZKeyAccentColorHex or XZKeyIslandColorHex
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"XimzTok";
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = UIColor.blackColor;
    self.tableView.backgroundColor = UIColor.blackColor;
    // Allow full multi-line descriptions with zero "..." truncation!
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 64.0;

    // Clean native iOS Done / checkmark bar button (never wrapped by TikTok's glass hooks)
    UIBarButtonItem *doneItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                                target:self
                                                                                action:@selector(close)];
    doneItem.tintColor = XZPref(XZKeyAccentEnabled) ? XZAccentColor() : UIColor.whiteColor;
    self.navigationItem.rightBarButtonItem = doneItem;

    // Search bar right inside the XimzTok Settings menu
    _searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    _searchController.searchResultsUpdater = self;
    _searchController.obscuresBackgroundDuringPresentation = NO;
    _searchController.searchBar.placeholder = @"Search XimzTok settings…";
    _searchController.searchBar.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.navigationItem.searchController = _searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;

    [self rebuildSections];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    _searchQuery = [searchController.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    [self applySearchFilter];
    [self.tableView reloadData];
}

- (void)applySearchFilter {
    if (!_searchQuery.length) {
        _visibleSections = _allSections;
        return;
    }
    NSString *q = _searchQuery.lowercaseString;
    NSMutableArray<NSDictionary *> *filtered = [NSMutableArray array];
    for (NSDictionary *sec in _allSections) {
        NSMutableArray<NSDictionary *> *matchedRows = [NSMutableArray array];
        for (NSDictionary *row in sec[@"rows"]) {
            NSString *title = [row[@"t"] lowercaseString] ?: @"";
            NSString *desc = [row[@"d"] lowercaseString] ?: @"";
            if ([title containsString:q] || [desc containsString:q]) {
                [matchedRows addObject:row];
            }
        }
        if (matchedRows.count > 0) {
            [filtered addObject:@{
                @"title": sec[@"title"],
                @"footer": sec[@"footer"] ?: @"",
                @"rows": matchedRows
            }];
        }
    }
    _visibleSections = filtered;
}

- (void)rebuildSections {
    NSMutableArray<NSDictionary *> *sections = [NSMutableArray array];

    // 1. Core Features
    [sections addObject:@{
        @"title": @"Features",
        @"footer": @"Visual layout changes take full effect after restarting TikTok.",
        @"rows": @[
            @{@"t": @"Liquid glass", @"d": @"Tab bar, search, comments, DMs, captions, and buttons across the app", @"k": XZKeyGlass},
            @{@"t": @"Tab bar style", @"d": @"Default single bar or split 3-piece layout with sliding glass pill", @"k": XZKeyTabBarStyle, @"kind": @"picker"},
            @{@"t": @"Full-screen video", @"d": @"Stretch vertical videos and photos under the tab bar and profile add-comment bar (ignores plain black borders)", @"k": XZKeyFullBleedVideo},
            @{@"t": @"Country flag on usernames", @"d": @"Show creator's country flag emoji with a middle dot separator on feed videos and real profiles", @"k": XZKeyCountryFlag, @"live": @YES},
            @{@"t": @"Block ads", @"d": @"Hide splash, feed, comment, and profile ads", @"k": XZKeyHideAds},
            @{@"t": @"OLED black", @"d": @"Turn dark grey and navy surfaces pure black", @"k": XZKeyOLED},
        ]
    }];

    // 2. Appearance, Accent Color & Dynamic Island Border (device-aware!)
    NSMutableArray<NSDictionary *> *appearanceRows = [NSMutableArray arrayWithObject:
        @{@"t": @"Custom accent color",
          @"d": @"Replace TikTok's default pinkish-red accent color across the app",
          @"k": XZKeyAccentEnabled,
          @"live": @YES,
          @"expands": @YES}];
    if (XZPref(XZKeyAccentEnabled)) {
        [appearanceRows addObject:
            @{@"t": @"Pick accent color…",
              @"d": [NSString stringWithFormat:@"Active color: %@", XZStringPref(XZKeyAccentColorHex)],
              @"kind": @"color_picker",
              @"k": XZKeyAccentColorHex}];
    }
    if (XZDeviceHasDynamicIsland()) {
        [appearanceRows addObject:
            @{@"t": @"Dynamic Island border",
              @"d": @"Draw a border around the idle Dynamic Island, automatically sized for your iPhone model",
              @"k": XZKeyDynamicIsland,
              @"live": @YES,
              @"expands": @YES}];
        if (XZPref(XZKeyDynamicIsland)) {
            [appearanceRows addObject:
                @{@"t": @"Border color…",
                  @"d": [NSString stringWithFormat:@"Solid color when rainbow is off: %@", XZStringPref(XZKeyIslandColorHex)],
                  @"kind": @"color_picker",
                  @"k": XZKeyIslandColorHex}];
            [appearanceRows addObject:
                @{@"t": @"Rainbow border",
                  @"d": @"Animate a smooth rotating rainbow gradient around the Dynamic Island",
                  @"k": XZKeyIslandRainbow,
                  @"live": @YES,
                  @"expands": @YES}];
            if (XZPref(XZKeyIslandRainbow)) {
                [appearanceRows addObject:
                    @{@"t": @"Rainbow speed",
                      @"d": [NSString stringWithFormat:@"Current speed: %.1fx", XZFloatPref(XZKeyIslandRainbowSpeed)],
                      @"kind": @"slider",
                      @"k": XZKeyIslandRainbowSpeed}];
            }
        }
    }
    [sections addObject:@{
        @"title": @"Appearance & Island",
        @"footer": XZDeviceHasDynamicIsland()
            ? @"Dynamic Island border automatically matches your iPhone's exact idle pill size."
            : @"Dynamic Island border is hidden automatically because this device does not have a Dynamic Island.",
        @"rows": appearanceRows
    }];

    // 3. Typography (Custom Fonts)
    NSString *fontName = XZStringPref(XZKeyCustomFontName);
    NSString *fontFile = XZStringPref(XZKeyCustomFontFile);
    NSString *fontDetail = fontName.length > 0
        ? [NSString stringWithFormat:@"Active: %@ (%@)", fontName, fontFile]
        : @"Pick a .ttf, .otf, or .ttc font file from iOS Files";

    NSMutableArray<NSDictionary *> *fontRows = [NSMutableArray arrayWithObjects:
        @{@"t": @"Custom font", @"d": @"Apply your imported font across TikTok while preserving SF Symbols and icons", @"k": XZKeyCustomFont},
        @{@"t": @"Select font file…", @"d": fontDetail, @"kind": @"font_picker"},
        nil];
    if (fontFile.length > 0) {
        [fontRows addObject:@{@"t": @"Reset custom font", @"d": @"Delete imported font and restore TikTok default", @"kind": @"font_reset"}];
    }
    [sections addObject:@{
        @"title": @"Typography",
        @"footer": @"Supports .ttf, .otf, and .ttc fonts.",
        @"rows": fontRows
    }];

    // 4. Downloads
    [sections addObject:@{
        @"title": @"Downloads",
        @"footer": @"Media Downloader adds a button in the Share menu that adapts to videos or photo carousels.",
        @"rows": @[
            @{@"t": @"Share menu HD downloader", @"d": @"Save no-watermark HD videos, pick exact slides from photo carousels, or download audio from the Share menu", @"k": XZKeyMediaDownloader, @"live": @YES},
            @{@"t": @"Story download button", @"d": @"Show a floating Liquid Glass download button while viewing someone's Story", @"k": XZKeyStoryDownloader, @"live": @YES},
        ]
    }];

    // 5. Privacy, Receipts & Anti-Delete DMs
    NSMutableArray<NSDictionary *> *receiptRows = [NSMutableArray arrayWithObject:
        @{@"t": @"Remove receipts",
          @"d": @"Choose which read, view, typing, and online receipts to block",
          @"k": XZKeyRemoveReceipts,
          @"live": @YES,
          @"expands": @YES}];
    if (XZPref(XZKeyRemoveReceipts)) {
        [receiptRows addObjectsFromArray:@[
            @{@"t": @"Opened messages", @"d": @"Read DMs and disappearing messages without sending Seen receipts", @"k": XZKeyReceiptMessages, @"live": @YES},
            @{@"t": @"Viewed stories", @"d": @"Watch stories without appearing in Story Viewers", @"k": XZKeyReceiptStories, @"live": @YES},
            @{@"t": @"Viewed profile", @"d": @"Visit profiles without appearing in Profile Views", @"k": XZKeyReceiptProfile, @"live": @YES},
            @{@"t": @"Viewed TikTok video / upload", @"d": @"Watch videos and uploads without appearing in Post Views", @"k": XZKeyReceiptVideo, @"live": @YES},
            @{@"t": @"Typing indicator", @"d": @"Type in DMs without showing 'Typing…' to the other person", @"k": XZKeyReceiptTyping, @"live": @YES},
            @{@"t": @"Online / active status", @"d": @"Browse TikTok without reporting active status", @"k": XZKeyReceiptOnline, @"live": @YES},
        ]];
    }
    [receiptRows addObject:@{
        @"t": @"Anti-delete / anti-unsend DMs",
        @"d": @"Keep unsent or deleted direct messages visible in chat with a badge",
        @"k": XZKeyAntiDeleteDM,
        @"live": @YES
    }];
    [sections addObject:@{
        @"title": @"Privacy & Receipts",
        @"footer": @"All privacy and receipt toggles apply immediately without restarting.",
        @"rows": receiptRows
    }];

    // 6. Face ID / Passcode Locks
    [sections addObject:@{
        @"title": @"Face ID / Passcode Lock",
        @"footer": @"Each lock is independent and re-locks automatically when TikTok enters the background.",
        @"rows": @[
            @{@"t": @"Lock entire TikTok app", @"d": @"Require Face ID or Passcode to open TikTok", @"k": XZKeyLockApp, @"live": @YES},
            @{@"t": @"Lock DMs / Inbox", @"d": @"Require Face ID or Passcode when opening your Inbox or chat messages", @"k": XZKeyLockInbox, @"live": @YES},
            @{@"t": @"Lock Favorites", @"d": @"Require Face ID or Passcode when opening your Favorites tab", @"k": XZKeyLockFavorites, @"live": @YES},
        ]
    }];

    // 7. Profile & Comment Tools
    [sections addObject:@{
        @"title": @"Profile & Comment Tools",
        @"footer": @"Long-press a profile picture or bio to trigger Save / Copy shortcuts.",
        @"rows": @[
            @{@"t": @"Save profile picture", @"d": @"Long-press any profile avatar to save or share the full HD image", @"k": XZKeySaveProfilePic, @"live": @YES},
            @{@"t": @"Copy profile bio", @"d": @"Long-press any profile bio to copy it straight to your clipboard", @"k": XZKeyCopyBio, @"live": @YES},
            @{@"t": @"Copy comment without @username", @"d": @"Strip the leading @username prefix when copying comments", @"k": XZKeyCopyCommentClean, @"live": @YES},
        ]
    }];

    // 8. Action Confirmations
    [sections addObject:@{
        @"title": @"Action Confirmations",
        @"footer": @"Prevent accidental taps with an optional confirmation popup before each action.",
        @"rows": @[
            @{@"t": @"Confirm double-tap like", @"d": @"Ask before liking a video with double-tap", @"k": XZKeyConfirmLike, @"live": @YES},
            @{@"t": @"Confirm follow", @"d": @"Ask before following a user or creator", @"k": XZKeyConfirmFollow, @"live": @YES},
            @{@"t": @"Confirm repost", @"d": @"Ask before reposting a video", @"k": XZKeyConfirmRepost, @"live": @YES},
            @{@"t": @"Confirm DM call", @"d": @"Ask before starting a voice or video call in DMs", @"k": XZKeyConfirmCall, @"live": @YES},
        ]
    }];

    _allSections = sections;
    [self applySearchFilter];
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

- (void)presentColorPickerForKey:(NSString *)key {
    _activeColorPrefKey = key;
    UIColorPickerViewController *picker = [[UIColorPickerViewController alloc] init];
    picker.delegate = self;
    picker.supportsAlpha = NO;
    picker.selectedColor = XZColorFromHex(XZStringPref(key));
    picker.title = [key isEqualToString:XZKeyAccentColorHex] ? @"Accent Color" : @"Dynamic Island Border Color";
    picker.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)viewController {
    if (!_activeColorPrefKey.length) return;
    NSString *hex = XZHexFromColor(viewController.selectedColor);
    XZSetStringPref(_activeColorPrefKey, hex);
    if (self.navigationItem.rightBarButtonItem) {
        self.navigationItem.rightBarButtonItem.tintColor = XZPref(XZKeyAccentEnabled) ? XZAccentColor() : UIColor.whiteColor;
    }
    [self rebuildSections];
    [self.tableView reloadData];
}

- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)viewController {
    [self rebuildSections];
    [self.tableView reloadData];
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

- (BOOL)isFiltering {
    return _searchQuery.length > 0;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return [self isFiltering] ? (NSInteger)_visibleSections.count : (NSInteger)_visibleSections.count + 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (![self isFiltering]) {
        if ((NSUInteger)section == _visibleSections.count) return 1;
        if ((NSUInteger)section == _visibleSections.count + 1) return 2;
    }
    return (NSInteger)[_visibleSections[section][@"rows"] count];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (![self isFiltering]) {
        if ((NSUInteger)section == _visibleSections.count) return @"Diagnostics";
        if ((NSUInteger)section == _visibleSections.count + 1) return @"About";
    }
    return _visibleSections[section][@"title"];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (![self isFiltering]) {
        if ((NSUInteger)section == _visibleSections.count) return @"Shows errors, hook status, and layout info.";
        if ((NSUInteger)section == _visibleSections.count + 1) return nil;
    }
    NSString *f = _visibleSections[section][@"footer"];
    return f.length ? f : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (![self isFiltering] && (NSUInteger)indexPath.section == _visibleSections.count) {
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

    if (![self isFiltering] && (NSUInteger)indexPath.section == _visibleSections.count + 1) {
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

    NSDictionary *row = _visibleSections[indexPath.section][@"rows"][indexPath.row];
    NSString *kind = row[@"kind"];
    NSString *key = row[@"k"];

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.text = row[@"t"];
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.text = row[@"d"];
    cell.detailTextLabel.numberOfLines = 0;
    cell.detailTextLabel.lineBreakMode = NSLineBreakByWordWrapping;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;

    if ([kind isEqualToString:@"font_picker"]) {
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.textLabel.textColor = XZPref(XZKeyAccentEnabled) ? XZAccentColor() : UIColor.systemBlueColor;
        return cell;
    }

    if ([kind isEqualToString:@"font_reset"]) {
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.textLabel.textColor = UIColor.systemRedColor;
        return cell;
    }

    if ([kind isEqualToString:@"color_picker"]) {
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        UIView *swatch = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 26, 26)];
        swatch.layer.cornerRadius = 13.0;
        swatch.layer.borderWidth = 1.5;
        swatch.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
        swatch.backgroundColor = XZColorFromHex(XZStringPref(key));
        cell.accessoryView = swatch;
        return cell;
    }

    if ([kind isEqualToString:@"slider"]) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 140, 30)];
        slider.minimumValue = 0.2f;
        slider.maximumValue = 5.0f;
        slider.value = (float)XZFloatPref(key);
        slider.minimumTrackTintColor = XZPref(XZKeyAccentEnabled) ? XZAccentColor() : UIColor.systemBlueColor;
        slider.accessibilityIdentifier = key;
        [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = slider;
        return cell;
    }

    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if ([kind isEqualToString:@"picker"]) {
        NSString *current = XZStringPref(key);
        BOOL isSplit = [current isEqualToString:@"split"];
        UIButton *dropdown = [UIButton buttonWithType:UIButtonTypeSystem];
        [dropdown setTitle:(isSplit ? @"Split ▾" : @"Default ▾") forState:UIControlStateNormal];
        dropdown.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        dropdown.tintColor = XZPref(XZKeyAccentEnabled) ? XZAccentColor() : UIColor.systemBlueColor;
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
    toggle.onTintColor = XZPref(XZKeyAccentEnabled) ? XZAccentColor() : UIColor.systemGreenColor;
    toggle.accessibilityIdentifier = key;
    [toggle addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (![self isFiltering] && (NSUInteger)indexPath.section == _visibleSections.count) {
        XZDebugLogViewController *logVC = [[XZDebugLogViewController alloc] init];
        [self.navigationController pushViewController:logVC animated:YES];
        return;
    }
    if (![self isFiltering] && (NSUInteger)indexPath.section == _visibleSections.count + 1 && indexPath.row == 1) {
        XZResetPrefs();
        [self rebuildSections];
        [tableView reloadData];
        [self promptRestart];
        return;
    }
    if ((NSUInteger)indexPath.section < _visibleSections.count) {
        NSDictionary *row = _visibleSections[indexPath.section][@"rows"][indexPath.row];
        NSString *kind = row[@"kind"];
        if ([kind isEqualToString:@"font_picker"]) {
            [self presentFontFilePicker];
        } else if ([kind isEqualToString:@"font_reset"]) {
            [self resetCustomFont];
        } else if ([kind isEqualToString:@"color_picker"]) {
            [self presentColorPickerForKey:row[@"k"]];
        }
    }
}

- (void)sliderChanged:(UISlider *)slider {
    NSString *key = slider.accessibilityIdentifier;
    if (!key.length) return;
    double rounded = round(slider.value * 10.0) / 10.0;
    XZSetFloatPref(key, rounded);
    [self rebuildSections];
    // Update the subtitle text of the visible slider cell without interrupting the drag
    for (UITableViewCell *cell in self.tableView.visibleCells) {
        if (cell.accessoryView == slider) {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"Current speed: %.1fx", rounded];
            break;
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

    if ([key isEqualToString:XZKeyAccentEnabled] && self.navigationItem.rightBarButtonItem) {
        self.navigationItem.rightBarButtonItem.tintColor = XZPref(XZKeyAccentEnabled) ? XZAccentColor() : UIColor.whiteColor;
    }

    BOOL isLive = NO;
    BOOL expands = NO;
    NSInteger matchedSection = NSNotFound;
    for (NSUInteger s = 0; s < _visibleSections.count; s++) {
        for (NSDictionary *row in _visibleSections[s][@"rows"]) {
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
        [self.tableView reloadData];
    }

    if (!isLive) {
        [self promptRestart];
    }
}

@end
