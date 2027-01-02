#import <UIKit/UIKit.h>
#import <Photos/Photos.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "XZPrefs.h"
#import "XZGlass.h"
#import "XZLog.h"

// Downloader.x — TikTok 48.3.0:
//   1. Context-Aware No-Watermark HD Media Downloader button inside TikTok's Share Menu
//      (`TTKNSharePanelViewController` -> opens `XZMediaDownloadViewController`):
//        - Photo Carousel TikToks: shows ONLY Photo selection checklist (pick exact slides or all)
//          + Audio download (zero video-only clutter!).
//        - Video TikToks: shows ONLY No-Watermark HD Video download + Cover + Audio download
//          (zero photo-carousel clutter!).
//   2. Story Download Button (`XZKeyStoryDownloader`) on Story Viewers (`TTKRichContentDetailViewController`,
//      `TTKStory2FeedViewController`, `TTKStory2ViewerViewController`).

static __weak id gLatestSharedAweme = nil;
static __weak id gLatestDisplayedAweme = nil;
static const NSInteger kXZShareDownloadBtnTag = 0x585A4442;
static const NSInteger kXZStoryDownloadBtnTag = 0x585A5344;

static id xzDLFastIvar(id obj, const char *name) {
    if (!obj || !name) return nil;
    Ivar iv = class_getInstanceVariable(object_getClass(obj), name);
    if (!iv) return nil;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || enc[0] != '@') return nil;
    return object_getIvar(obj, iv);
}

static id xzDLCallObj(id obj, const char *selName) {
    if (!obj || !selName) return nil;
    SEL sel = sel_registerName(selName);
    if (![obj respondsToSelector:sel]) return nil;
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m) return nil;
    char rt[16] = {0};
    method_getReturnType(m, rt, sizeof(rt));
    if (rt[0] != '@') return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
}

static UIWindow *xzDLKeyWindow(void) {
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (w.isKeyWindow && ![NSStringFromClass(w.class) hasPrefix:@"XZ"]) return w;
        }
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (![NSStringFromClass(w.class) hasPrefix:@"XZ"]) return w;
        }
    }
    return nil;
}

static UIViewController *xzDLTopController(void) {
    UIViewController *top = xzDLKeyWindow().rootViewController;
    while (top.presentedViewController) top = top.presentedViewController;
    return top;
}

static void xzDLToast(NSString *msg) {
    if (!msg.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = xzDLKeyWindow();
        if (!win) return;
        UIVisualEffectView *pill = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
        pill.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        pill.layer.borderWidth = 0.5;
        pill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.25].CGColor;

        UILabel *lbl = [[UILabel alloc] init];
        lbl.text = msg;
        lbl.textColor = UIColor.whiteColor;
        lbl.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
        [lbl sizeToFit];

        CGFloat w = MIN(win.bounds.size.width - 36.0, lbl.bounds.size.width + 32.0);
        CGFloat h = 38.0;
        pill.frame = CGRectMake((win.bounds.size.width - w) * 0.5, win.safeAreaInsets.top + 16.0, w, h);
        XZShapeGlass(pill, h * 0.5, YES);
        lbl.frame = pill.bounds;
        lbl.textAlignment = NSTextAlignmentCenter;
        [pill.contentView addSubview:lbl];
        [win addSubview:pill];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.22 animations:^{ pill.alpha = 0.0; } completion:^(BOOL f) { [pill removeFromSuperview]; }];
        });
    });
}

static NSArray<NSString *> *xzURLStringsFromURLModel(id urlModel) {
    if (!urlModel) return @[];
    if ([urlModel isKindOfClass:NSArray.class]) return (NSArray<NSString *> *)urlModel;
    const char *keys[] = {"originURLList", "URLList", "urlList"};
    for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
        id list = xzDLCallObj(urlModel, keys[i]) ?: xzDLFastIvar(urlModel, keys[i]);
        if ([list isKindOfClass:NSArray.class] && ((NSArray *)list).count > 0) {
            return (NSArray<NSString *> *)list;
        }
    }
    return @[];
}

static NSURL *xzBestDownloadURLFromURLModel(id urlModel, BOOL preferMP4) {
    NSArray<NSString *> *urls = xzURLStringsFromURLModel(urlModel);
    NSString *chosen = nil;
    for (NSString *u in urls) {
        if (![u isKindOfClass:NSString.class] || ![u hasPrefix:@"http"]) continue;
        if (preferMP4 && ([u containsString:@"video_mp4"] || [u containsString:@"mime_type=video_mp4"])) {
            chosen = u;
            break;
        }
        if (!chosen) chosen = u;
    }
    return chosen.length ? [NSURL URLWithString:chosen] : nil;
}

static NSURL *xzExtractCleanVideoURL(id aweme) {
    id video = xzDLCallObj(aweme, "video") ?: xzDLFastIvar(aweme, "_video");
    if (!video) return nil;

    // 1. Prefer highest-resolution / bitrate clean stream from bitrateModels
    id bitrates = xzDLCallObj(video, "bitrateModels") ?: xzDLFastIvar(video, "_bitrateModels");
    if ([bitrates isKindOfClass:NSArray.class] && ((NSArray *)bitrates).count > 0) {
        NSURL *bestBitrateURL = nil;
        long long bestBitrateVal = -1;
        for (id bm in (NSArray *)bitrates) {
            id playAddr = xzDLCallObj(bm, "playAddr") ?: xzDLCallObj(bm, "playURL") ?: xzDLFastIvar(bm, "_playAddr");
            NSURL *u = xzBestDownloadURLFromURLModel(playAddr, YES);
            if (!u) continue;
            NSNumber *brNum = xzDLCallObj(bm, "bitRate") ?: xzDLFastIvar(bm, "_bitRate");
            long long br = [brNum isKindOfClass:NSNumber.class] ? brNum.longLongValue : 0;
            if (br > bestBitrateVal || !bestBitrateURL) {
                bestBitrateVal = br;
                bestBitrateURL = u;
            }
        }
        if (bestBitrateURL) return bestBitrateURL;
    }

    // 2. Clean playURL / h264URL / downloadNoWatermarkURL (NEVER watermarked downloadAddr!)
    const char *videoKeys[] = {"downloadNoWatermarkURL", "playURL", "h264URL", "playAddr", "playAddrH264"};
    for (size_t i = 0; i < sizeof(videoKeys) / sizeof(videoKeys[0]); i++) {
        id um = xzDLCallObj(video, videoKeys[i]);
        NSURL *u = xzBestDownloadURLFromURLModel(um, YES);
        if (u) return u;
    }
    return nil;
}

static NSArray<NSURL *> *xzExtractPhotoSlideURLs(id aweme, NSMutableArray<NSString *> *outDimensions) {
    NSMutableArray<NSURL *> *result = [NSMutableArray array];
    id album = xzDLCallObj(aweme, "photoAlbum") ?: xzDLCallObj(aweme, "imageAlbumInfo") ?: xzDLFastIvar(aweme, "_photoAlbum");
    NSArray *photos = nil;
    if (album) {
        id p = xzDLCallObj(album, "photos") ?: xzDLCallObj(album, "images") ?: xzDLFastIvar(album, "_photos");
        if ([p isKindOfClass:NSArray.class]) photos = (NSArray *)p;
    }
    if (!photos.count) {
        id direct = xzDLCallObj(aweme, "images") ?: xzDLCallObj(aweme, "imageInfos");
        if ([direct isKindOfClass:NSArray.class]) photos = (NSArray *)direct;
    }

    for (id photo in photos) {
        NSURL *u = xzBestDownloadURLFromURLModel(xzDLCallObj(photo, "originPhotoURL"), NO)
            ?: xzBestDownloadURLFromURLModel(xzDLCallObj(photo, "displayImageURL"), NO)
            ?: xzBestDownloadURLFromURLModel(xzDLCallObj(photo, "hdPhotoURL"), NO)
            ?: xzBestDownloadURLFromURLModel(xzDLCallObj(photo, "thumbnailURL"), NO)
            ?: xzBestDownloadURLFromURLModel(photo, NO);
        if (u) {
            [result addObject:u];
            if (outDimensions) {
                NSNumber *w = xzDLCallObj(photo, "width") ?: xzDLFastIvar(photo, "_width");
                NSNumber *h = xzDLCallObj(photo, "height") ?: xzDLFastIvar(photo, "_height");
                if ([w isKindOfClass:NSNumber.class] && [h isKindOfClass:NSNumber.class] && w.intValue > 0 && h.intValue > 0) {
                    [outDimensions addObject:[NSString stringWithFormat:@"%d × %d", w.intValue, h.intValue]];
                } else {
                    [outDimensions addObject:@"Full Resolution"];
                }
            }
        }
    }
    return result;
}

static NSURL *xzExtractAudioURL(id aweme, NSString **outTitle) {
    id music = xzDLCallObj(aweme, "music") ?: xzDLFastIvar(aweme, "_music");
    if (!music) return nil;
    if (outTitle) {
        NSString *t = xzDLCallObj(music, "musicName") ?: xzDLCallObj(music, "title") ?: xzDLFastIvar(music, "_musicName");
        if ([t isKindOfClass:NSString.class] && t.length > 0) *outTitle = t;
    }
    id playURL = xzDLCallObj(music, "playURL") ?: xzDLFastIvar(music, "_playURL");
    return xzBestDownloadURLFromURLModel(playURL, NO);
}

static NSURL *xzExtractCoverURL(id aweme) {
    id video = xzDLCallObj(aweme, "video") ?: xzDLFastIvar(aweme, "_video");
    if (!video) return nil;
    return xzBestDownloadURLFromURLModel(xzDLCallObj(video, "originCover"), NO)
        ?: xzBestDownloadURLFromURLModel(xzDLCallObj(video, "coverURL"), NO);
}

static NSString *xzExtractAuthorHandle(id aweme) {
    id author = xzDLCallObj(aweme, "author") ?: xzDLFastIvar(aweme, "_author");
    NSString *uid = xzDLCallObj(author, "uniqueID") ?: xzDLCallObj(author, "socialName") ?: xzDLCallObj(author, "nickname");
    if ([uid isKindOfClass:NSString.class] && uid.length > 0) return uid;
    return @"tiktok";
}

static NSString *xzExtractItemID(id aweme) {
    NSString *iid = xzDLCallObj(aweme, "itemID") ?: xzDLCallObj(aweme, "awemeID") ?: xzDLFastIvar(aweme, "_itemID");
    return ([iid isKindOfClass:NSString.class] && iid.length > 0) ? iid : @"media";
}

// ============================================================================
// XZMediaDownloadViewController — Dedicated Context-Aware Share Download Sheet
// ============================================================================
@interface XZMediaNavigationController : UINavigationController
@end
@implementation XZMediaNavigationController
@end

@interface XZMediaDownloadViewController : UITableViewController
- (instancetype)initWithAweme:(id)aweme;
@end

@implementation XZMediaDownloadViewController {
    id _aweme;
    BOOL _isPhotoCarousel;
    NSArray<NSURL *> *_photoURLs;
    NSMutableArray<NSString *> *_photoDims;
    NSMutableIndexSet *_selectedPhotos;
    NSMutableDictionary<NSNumber *, UIImage *> *_thumbCache;

    NSURL *_videoURL;
    NSURL *_coverURL;
    NSURL *_audioURL;
    NSString *_audioTitle;
    NSString *_authorHandle;
    NSString *_itemID;
    NSString *_videoMetaSubtitle;
    BOOL _isBusy;
    NSString *_statusText;
}

- (instancetype)initWithAweme:(id)aweme {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _aweme = aweme;
        _authorHandle = xzExtractAuthorHandle(aweme);
        _itemID = xzExtractItemID(aweme);
        _photoDims = [NSMutableArray array];
        _photoURLs = xzExtractPhotoSlideURLs(aweme, _photoDims);
        _isPhotoCarousel = (_photoURLs.count > 0);
        _selectedPhotos = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, _photoURLs.count)];
        _thumbCache = [NSMutableDictionary dictionary];

        NSString *mTitle = nil;
        _audioURL = xzExtractAudioURL(aweme, &mTitle);
        _audioTitle = mTitle ?: @"Original Sound";

        if (!_isPhotoCarousel) {
            _videoURL = xzExtractCleanVideoURL(aweme);
            _coverURL = xzExtractCoverURL(aweme);
            id video = xzDLCallObj(aweme, "video") ?: xzDLFastIvar(aweme, "_video");
            NSNumber *w = xzDLCallObj(video, "width") ?: xzDLFastIvar(video, "_width");
            NSNumber *h = xzDLCallObj(video, "height") ?: xzDLFastIvar(video, "_height");
            NSNumber *dur = xzDLCallObj(video, "duration") ?: xzDLFastIvar(video, "_duration");
            int sec = ([dur isKindOfClass:NSNumber.class]) ? (int)llround(dur.doubleValue / (dur.doubleValue > 600.0 ? 1000.0 : 1.0)) : 0;
            if ([w isKindOfClass:NSNumber.class] && [h isKindOfClass:NSNumber.class] && w.intValue > 0) {
                _videoMetaSubtitle = (sec > 0)
                    ? [NSString stringWithFormat:@"@%@ • %d×%d • %ds • No Watermark", _authorHandle, w.intValue, h.intValue, sec]
                    : [NSString stringWithFormat:@"@%@ • %d×%d • No Watermark", _authorHandle, w.intValue, h.intValue];
            } else {
                _videoMetaSubtitle = [NSString stringWithFormat:@"@%@ • HD No Watermark", _authorHandle];
            }
        }
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = _isPhotoCarousel ? @"Download Photos" : @"Download Video";
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = UIColor.blackColor;
    self.tableView.backgroundColor = UIColor.blackColor;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 58.0;

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self
                                                      action:@selector(closeSheet)];
    if (_isPhotoCarousel && _photoURLs.count > 1) {
        self.navigationItem.leftBarButtonItem =
            [[UIBarButtonItem alloc] initWithTitle:@"Select All"
                                             style:UIBarButtonItemStylePlain
                                            target:self
                                            action:@selector(toggleSelectAll)];
        [self syncSelectAllTitle];
    }

    if (_isPhotoCarousel) {
        [self preloadPhotoThumbnails];
    }
}

- (void)closeSheet {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)syncSelectAllTitle {
    if (!self.navigationItem.leftBarButtonItem) return;
    BOOL allSelected = (_selectedPhotos.count == _photoURLs.count);
    self.navigationItem.leftBarButtonItem.title = allSelected ? @"Clear All" : @"Select All";
}

- (void)toggleSelectAll {
    if (_selectedPhotos.count == _photoURLs.count) {
        [_selectedPhotos removeAllIndexes];
    } else {
        [_selectedPhotos addIndexesInRange:NSMakeRange(0, _photoURLs.count)];
    }
    [self syncSelectAllTitle];
    [self.tableView reloadData];
}

- (void)preloadPhotoThumbnails {
    for (NSUInteger i = 0; i < _photoURLs.count; i++) {
        NSURL *u = _photoURLs[i];
        __weak typeof(self) weakSelf = self;
        [[NSURLSession.sharedSession dataTaskWithURL:u completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
            UIImage *img = data ? [UIImage imageWithData:data] : nil;
            if (!img) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) return;
                strongSelf->_thumbCache[@(i)] = img;
                NSIndexPath *ip = [NSIndexPath indexPathForRow:(NSInteger)i inSection:0];
                UITableViewCell *visible = [strongSelf.tableView cellForRowAtIndexPath:ip];
                if (visible) [strongSelf.tableView reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationNone];
            });
        }] resume];
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    if (_isPhotoCarousel) {
        return _audioURL ? 3 : 2;
    }
    return _audioURL ? 2 : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (_isPhotoCarousel) {
        if (section == 0) return (NSInteger)_photoURLs.count;
        if (section == 1) return 2;
        return 2;
    }
    if (section == 0) return _coverURL ? 3 : 2;
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (_isPhotoCarousel) {
        if (section == 0) return [NSString stringWithFormat:@"Select Images (@%@ • %lu slides)", _authorHandle, (unsigned long)_photoURLs.count];
        if (section == 1) return @"Download Selected Images";
        return @"Post Audio";
    }
    if (section == 0) return @"No-Watermark Video";
    return @"Video Audio / Sound";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0 && !_isPhotoCarousel) return _statusText ?: _videoMetaSubtitle;
    if (section == 1 && _isPhotoCarousel && _statusText.length > 0) return _statusText;
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UIColor *accent = XZPref(XZKeyAccentEnabled) ? XZAccentColor() : UIColor.systemBlueColor;
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.numberOfLines = 0;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.tintColor = accent;

    if (_isPhotoCarousel) {
        if (indexPath.section == 0) {
            NSUInteger idx = (NSUInteger)indexPath.row;
            BOOL sel = [_selectedPhotos containsIndex:idx];
            cell.textLabel.text = [NSString stringWithFormat:@"Image %lu", (unsigned long)(idx + 1)];
            cell.detailTextLabel.text = (idx < _photoDims.count) ? _photoDims[idx] : @"Original Quality";
            cell.accessoryType = sel ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
            UIImage *thumb = _thumbCache[@(idx)];
            if (thumb) {
                UIGraphicsBeginImageContextWithOptions(CGSizeMake(44, 44), NO, 0);
                [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 44, 44) cornerRadius:8.0] addClip];
                [thumb drawInRect:CGRectMake(0, 0, 44, 44)];
                cell.imageView.image = UIGraphicsGetImageFromCurrentImageContext();
                UIGraphicsEndImageContext();
            } else {
                cell.imageView.image = [UIImage systemImageNamed:@"photo"];
            }
            return cell;
        }
        if (indexPath.section == 1) {
            NSUInteger cnt = _selectedPhotos.count;
            if (indexPath.row == 0) {
                cell.textLabel.text = [NSString stringWithFormat:@"Save Selected Images (%lu) to Photos", (unsigned long)cnt];
                cell.detailTextLabel.text = @"Full-resolution no-watermark images saved directly to Camera Roll";
                cell.imageView.image = [UIImage systemImageNamed:@"square.and.arrow.down.on.square.fill"];
                cell.textLabel.textColor = (cnt > 0 && !_isBusy) ? accent : UIColor.tertiaryLabelColor;
            } else {
                cell.textLabel.text = [NSString stringWithFormat:@"Share / Save Selected (%lu) to Files", (unsigned long)cnt];
                cell.detailTextLabel.text = @"Export original image files via iOS Share sheet";
                cell.imageView.image = [UIImage systemImageNamed:@"folder.fill"];
                cell.textLabel.textColor = (cnt > 0 && !_isBusy) ? UIColor.labelColor : UIColor.tertiaryLabelColor;
            }
            return cell;
        }
        // Section 2: Audio for photo carousel
        if (indexPath.row == 0) {
            cell.textLabel.text = @"Download Audio / Sound Track";
            cell.detailTextLabel.text = _audioTitle;
            cell.imageView.image = [UIImage systemImageNamed:@"waveform"];
        } else {
            cell.textLabel.text = @"Copy Direct Audio Link";
            cell.detailTextLabel.text = _audioURL.host ?: @"Direct CDN stream";
            cell.imageView.image = [UIImage systemImageNamed:@"link"];
        }
        return cell;
    }

    // Video Post Menu (zero photo-carousel items!)
    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            cell.textLabel.text = @"Save No-Watermark HD Video to Photos";
            cell.detailTextLabel.text = _videoMetaSubtitle;
            cell.textLabel.textColor = _isBusy ? UIColor.tertiaryLabelColor : accent;
            cell.imageView.image = [UIImage systemImageNamed:@"arrow.down.circle.fill"];
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"Share / Save Video to Files";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"@%@_%@.mp4", _authorHandle, _itemID];
            cell.imageView.image = [UIImage systemImageNamed:@"folder.fill"];
        } else {
            cell.textLabel.text = @"Save Video Cover Image to Photos";
            cell.detailTextLabel.text = @"Original high-resolution thumbnail";
            cell.imageView.image = [UIImage systemImageNamed:@"photo.fill"];
        }
        return cell;
    }

    // Section 1: Audio for video post
    if (indexPath.row == 0) {
        cell.textLabel.text = @"Download Audio / Sound Track";
        cell.detailTextLabel.text = _audioTitle;
        cell.imageView.image = [UIImage systemImageNamed:@"music.note"];
    } else {
        cell.textLabel.text = @"Copy Direct Video & Audio URL";
        cell.detailTextLabel.text = (_videoURL ?: _audioURL).host ?: @"Direct CDN URL";
        cell.imageView.image = [UIImage systemImageNamed:@"doc.on.doc"];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (_isBusy) return;

    if (_isPhotoCarousel) {
        if (indexPath.section == 0) {
            NSUInteger idx = (NSUInteger)indexPath.row;
            if ([_selectedPhotos containsIndex:idx]) [_selectedPhotos removeIndex:idx];
            else [_selectedPhotos addIndex:idx];
            [self syncSelectAllTitle];
            [tableView reloadData];
            return;
        }
        if (indexPath.section == 1) {
            if (_selectedPhotos.count == 0) return;
            [self downloadSelectedPhotosSaveToCameraRoll:(indexPath.row == 0)];
            return;
        }
        if (indexPath.row == 0) [self downloadAudioTrack];
        else if (_audioURL) {
            UIPasteboard.generalPasteboard.string = _audioURL.absoluteString;
            xzDLToast(@"Copied Audio URL");
        }
        return;
    }

    if (indexPath.section == 0) {
        if (indexPath.row == 0) [self downloadHDVideoSaveToPhotos:YES];
        else if (indexPath.row == 1) [self downloadHDVideoSaveToPhotos:NO];
        else [self downloadCoverToPhotos];
        return;
    }
    if (indexPath.row == 0) [self downloadAudioTrack];
    else {
        NSURL *u = _videoURL ?: _audioURL;
        if (u) {
            UIPasteboard.generalPasteboard.string = u.absoluteString;
            xzDLToast(@"Copied Direct Stream URL");
        }
    }
}

- (void)setBusy:(BOOL)busy status:(NSString *)status {
    dispatch_async(dispatch_get_main_queue(), ^{
        _isBusy = busy;
        _statusText = status;
        [self.tableView reloadData];
    });
}

- (void)downloadSelectedPhotosSaveToCameraRoll:(BOOL)toPhotos {
    NSMutableArray<NSURL *> *targets = [NSMutableArray array];
    [_selectedPhotos enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        if (idx < _photoURLs.count) [targets addObject:_photoURLs[idx]];
    }];
    if (!targets.count) return;

    [self setBusy:YES status:[NSString stringWithFormat:@"Downloading %lu image(s)…", (unsigned long)targets.count]];
    dispatch_group_t grp = dispatch_group_create();
    NSMutableArray<UIImage *> *images = [NSMutableArray array];
    NSMutableArray<NSURL *> *files = [NSMutableArray array];

    for (NSUInteger i = 0; i < targets.count; i++) {
        dispatch_group_enter(grp);
        NSURL *u = targets[i];
        [[NSURLSession.sharedSession dataTaskWithURL:u completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
            if (data.length > 0) {
                UIImage *img = [UIImage imageWithData:data];
                NSData *jpeg = img ? UIImageJPEGRepresentation(img, 0.98) : data;
                NSString *fn = [NSString stringWithFormat:@"@%@_%@_slide%lu.jpg", _authorHandle, _itemID, (unsigned long)(i + 1)];
                NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:fn];
                [jpeg writeToFile:tmp atomically:YES];
                @synchronized (files) {
                    if (img) [images addObject:img];
                    [files addObject:[NSURL fileURLWithPath:tmp]];
                }
            }
            dispatch_group_leave(grp);
        }] resume];
    }

    dispatch_group_notify(grp, dispatch_get_main_queue(), ^{
        if (toPhotos && images.count > 0) {
            [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                for (UIImage *im in images) {
                    [PHAssetChangeRequest creationRequestForAssetFromImage:im];
                }
            } completionHandler:^(BOOL success, NSError *err) {
                [self setBusy:NO status:nil];
                xzDLToast(success ? [NSString stringWithFormat:@"Saved %lu Image(s) to Photos", (unsigned long)images.count] : @"Photos Permission Needed");
                if (success) {
                    dispatch_async(dispatch_get_main_queue(), ^{ [self closeSheet]; });
                }
            }];
        } else if (files.count > 0) {
            [self setBusy:NO status:nil];
            UIActivityViewController *act = [[UIActivityViewController alloc] initWithActivityItems:files applicationActivities:nil];
            [self presentViewController:act animated:YES completion:nil];
        } else {
            [self setBusy:NO status:@"Failed to download selected images."];
        }
    });
}

- (void)finishVideoDownloadWithFileURL:(NSURL *)localMP4 saveToPhotos:(BOOL)toPhotos {
    if (!localMP4) {
        [self setBusy:NO status:@"Could not fetch HD video stream."];
        return;
    }
    if (toPhotos) {
        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            [PHAssetChangeRequest creationRequestForAssetFromVideoAtFileURL:localMP4];
        } completionHandler:^(BOOL success, NSError *err) {
            [self setBusy:NO status:nil];
            if (success) {
                xzDLToast(@"Saved HD Video to Photos");
                dispatch_async(dispatch_get_main_queue(), ^{ [self closeSheet]; });
            } else {
                dispatch_async(dispatch_get_main_queue(), ^{
                    UIActivityViewController *act = [[UIActivityViewController alloc] initWithActivityItems:@[localMP4] applicationActivities:nil];
                    [self presentViewController:act animated:YES completion:nil];
                });
            }
        }];
    } else {
        [self setBusy:NO status:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            UIActivityViewController *act = [[UIActivityViewController alloc] initWithActivityItems:@[localMP4] applicationActivities:nil];
            [self presentViewController:act animated:YES completion:nil];
        });
    }
}

- (void)downloadHDVideoSaveToPhotos:(BOOL)toPhotos {
    [self setBusy:YES status:@"Downloading no-watermark HD video…"];
    NSString *destPath = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"@%@_%@.mp4", _authorHandle, _itemID]];
    [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];

    if (_videoURL) {
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:_videoURL];
        [req setValue:@"https://www.tiktok.com/" forHTTPHeaderField:@"Referer"];
        [[NSURLSession.sharedSession downloadTaskWithRequest:req completionHandler:^(NSURL *loc, NSURLResponse *resp, NSError *err) {
            NSHTTPURLResponse *http = [resp isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)resp : nil;
            unsigned long long sz = loc ? [[NSFileManager.defaultManager attributesOfItemAtPath:loc.path error:nil] fileSize] : 0;
            if (loc && !err && (!http || http.statusCode < 400) && sz > 16384) {
                [NSFileManager.defaultManager moveItemAtURL:loc toURL:[NSURL fileURLWithPath:destPath] error:nil];
                [self finishVideoDownloadWithFileURL:[NSURL fileURLWithPath:destPath] saveToPhotos:toPhotos];
            } else {
                [self fallbackTikWMDownloadToPath:destPath saveToPhotos:toPhotos];
            }
        }] resume];
    } else {
        [self fallbackTikWMDownloadToPath:destPath saveToPhotos:toPhotos];
    }
}

- (void)fallbackTikWMDownloadToPath:(NSString *)destPath saveToPhotos:(BOOL)toPhotos {
    if (!_itemID.length) {
        [self finishVideoDownloadWithFileURL:nil saveToPhotos:toPhotos];
        return;
    }
    NSString *watch = [NSString stringWithFormat:@"https://www.tiktok.com/@_/video/%@", _itemID];
    NSString *enc = [watch stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet];
    NSURL *api = [NSURL URLWithString:[NSString stringWithFormat:@"https://tikwm.com/api/?url=%@&hd=1", enc]];
    if (!api) {
        [self finishVideoDownloadWithFileURL:nil saveToPhotos:toPhotos];
        return;
    }
    [[NSURLSession.sharedSession dataTaskWithURL:api completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
        NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSDictionary *d = [json isKindOfClass:NSDictionary.class] ? json[@"data"] : nil;
        NSString *hd = [d isKindOfClass:NSDictionary.class] ? (d[@"hdplay"] ?: d[@"play"]) : nil;
        if (![hd isKindOfClass:NSString.class] || !hd.length) {
            [self finishVideoDownloadWithFileURL:nil saveToPhotos:toPhotos];
            return;
        }
        NSString *full = [hd hasPrefix:@"http"] ? hd : [@"https://tikwm.com" stringByAppendingString:hd];
        NSURL *dl = [NSURL URLWithString:full];
        if (!dl) {
            [self finishVideoDownloadWithFileURL:nil saveToPhotos:toPhotos];
            return;
        }
        [[NSURLSession.sharedSession downloadTaskWithURL:dl completionHandler:^(NSURL *loc, NSURLResponse *r2, NSError *e2) {
            if (loc && !e2) {
                [NSFileManager.defaultManager removeItemAtPath:destPath error:nil];
                [NSFileManager.defaultManager moveItemAtURL:loc toURL:[NSURL fileURLWithPath:destPath] error:nil];
                [self finishVideoDownloadWithFileURL:[NSURL fileURLWithPath:destPath] saveToPhotos:toPhotos];
            } else {
                [self finishVideoDownloadWithFileURL:nil saveToPhotos:toPhotos];
            }
        }] resume];
    }] resume];
}

- (void)downloadCoverToPhotos {
    if (!_coverURL) return;
    [self setBusy:YES status:@"Saving cover image…"];
    [[NSURLSession.sharedSession dataTaskWithURL:_coverURL completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
        UIImage *img = data ? [UIImage imageWithData:data] : nil;
        if (!img) {
            [self setBusy:NO status:@"Could not download cover image."];
            return;
        }
        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            [PHAssetChangeRequest creationRequestForAssetFromImage:img];
        } completionHandler:^(BOOL ok, NSError *err) {
            [self setBusy:NO status:nil];
            xzDLToast(ok ? @"Saved Cover Image to Photos" : @"Photos Permission Needed");
        }];
    }] resume];
}

- (void)downloadAudioTrack {
    if (!_audioURL) return;
    [self setBusy:YES status:@"Downloading audio track…"];
    NSString *ext = [_audioURL.pathExtension.lowercaseString isEqualToString:@"m4a"] ? @"m4a" : @"mp3";
    NSString *dest = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"@%@_%@_audio.%@", _authorHandle, _itemID, ext]];
    [NSFileManager.defaultManager removeItemAtPath:dest error:nil];
    [[NSURLSession.sharedSession downloadTaskWithURL:_audioURL completionHandler:^(NSURL *loc, NSURLResponse *r, NSError *e) {
        if (!loc || e) {
            [self setBusy:NO status:@"Failed to download audio."];
            return;
        }
        [NSFileManager.defaultManager moveItemAtURL:loc toURL:[NSURL fileURLWithPath:dest] error:nil];
        [self setBusy:NO status:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            UIActivityViewController *act = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:dest]] applicationActivities:nil];
            [self presentViewController:act animated:YES completion:nil];
        });
    }] resume];
}

@end

// ============================================================================
// 1. Capture Active / Shared Aweme Model & Inject Share Menu Download Button
// ============================================================================
%group XZShareContextCapture
%hook AWEShareContext
- (void)setAweme:(id)aweme {
    if (aweme) gLatestSharedAweme = aweme;
    %orig(aweme);
}
%end
%end

%group XZFeedPlayAuthorModelTrack
%hook AWEPlayInteractionAuthorElement
- (void)updateWithModel:(id)model {
    if (model) gLatestDisplayedAweme = model;
    %orig(model);
}
%end
%end

@interface XZShareButtonTarget : NSObject
@property (nonatomic, weak) UIViewController *shareVC;
@property (nonatomic, strong) id aweme;
- (void)openDownloadMenu;
@end

@implementation XZShareButtonTarget
- (void)openDownloadMenu {
    id model = self.aweme ?: gLatestSharedAweme ?: gLatestDisplayedAweme;
    if (!model) {
        xzDLToast(@"No TikTok media found");
        return;
    }
    UIViewController *svc = self.shareVC;
    void (^presentSheet)(void) = ^{
        UIViewController *top = xzDLTopController();
        if (!top) return;
        XZMediaDownloadViewController *dlVC = [[XZMediaDownloadViewController alloc] initWithAweme:model];
        XZMediaNavigationController *nav = [[XZMediaNavigationController alloc] initWithRootViewController:dlVC];
        nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        if (@available(iOS 15.0, *)) {
            if (nav.sheetPresentationController) {
                nav.sheetPresentationController.detents = @[
                    [UISheetPresentationControllerDetent mediumDetent],
                    [UISheetPresentationControllerDetent largeDetent]
                ];
                nav.sheetPresentationController.prefersGrabberVisible = YES;
            }
        }
        [top presentViewController:nav animated:YES completion:nil];
    };

    if (svc && svc.presentingViewController) {
        [svc dismissViewControllerAnimated:YES completion:presentSheet];
    } else {
        presentSheet();
    }
}
@end

static const void *kXZShareTargetAssocKey = &kXZShareTargetAssocKey;

static void xzInjectShareDownloadButton(UIViewController *shareVC) {
    if (!XZPref(XZKeyMediaDownloader) || !shareVC.isViewLoaded) return;
    UIView *host = shareVC.view;
    if (!host || [host viewWithTag:kXZShareDownloadBtnTag]) return;

    id model = gLatestSharedAweme ?: gLatestDisplayedAweme;
    if (!model) return;

    NSArray *slides = xzExtractPhotoSlideURLs(model, nil);
    NSString *btnTitle = (slides.count > 0)
        ? [NSString stringWithFormat:@" Download (%lu)", (unsigned long)slides.count]
        : @" HD Download";

    UIVisualEffectView *pill = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
    pill.tag = kXZShareDownloadBtnTag;
    pill.translatesAutoresizingMaskIntoConstraints = NO;
    pill.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    pill.layer.borderWidth = 0.6;
    UIColor *accent = XZPref(XZKeyAccentEnabled) ? XZAccentColor() : [UIColor colorWithRed:0.996 green:0.173 blue:0.333 alpha:1.0];
    pill.layer.borderColor = [accent colorWithAlphaComponent:0.65].CGColor;
    XZShapeGlass(pill, 16.0, YES);

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    UIImageSymbolConfiguration *sc = [UIImageSymbolConfiguration configurationWithPointSize:13.5 weight:UIImageSymbolWeightBold];
    [btn setImage:[UIImage systemImageNamed:@"arrow.down.circle.fill" withConfiguration:sc] forState:UIControlStateNormal];
    [btn setTitle:btnTitle forState:UIControlStateNormal];
    btn.tintColor = UIColor.whiteColor;
    [btn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];

    XZShareButtonTarget *target = [[XZShareButtonTarget alloc] init];
    target.shareVC = shareVC;
    target.aweme = model;
    objc_setAssociatedObject(shareVC, kXZShareTargetAssocKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [btn addTarget:target action:@selector(openDownloadMenu) forControlEvents:UIControlEventTouchUpInside];

    [pill.contentView addSubview:btn];
    [host addSubview:pill];

    UIView *anchorRef = xzDLFastIvar(shareVC, "_titleLabel") ?: xzDLFastIvar(shareVC, "_closeButton");
    NSMutableArray<NSLayoutConstraint *> *cs = [NSMutableArray arrayWithArray:@[
        [pill.leadingAnchor constraintEqualToAnchor:host.leadingAnchor constant:14.0],
        [pill.heightAnchor constraintEqualToConstant:32.0],
        [btn.leadingAnchor constraintEqualToAnchor:pill.contentView.leadingAnchor constant:11.0],
        [btn.trailingAnchor constraintEqualToAnchor:pill.contentView.trailingAnchor constant:-12.0],
        [btn.topAnchor constraintEqualToAnchor:pill.contentView.topAnchor],
        [btn.bottomAnchor constraintEqualToAnchor:pill.contentView.bottomAnchor],
    ]];
    if ([anchorRef isKindOfClass:UIView.class] && [anchorRef isDescendantOfView:host]) {
        [cs addObject:[pill.centerYAnchor constraintEqualToAnchor:anchorRef.centerYAnchor]];
    } else {
        [cs addObject:[pill.topAnchor constraintEqualToAnchor:host.topAnchor constant:12.0]];
    }
    [NSLayoutConstraint activateConstraints:cs];
}

%group XZSharePanelHook
%hook TTKNSharePanelViewController
- (void)viewDidLoad {
    %orig;
    xzInjectShareDownloadButton((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    xzInjectShareDownloadButton((UIViewController *)self);
    UIView *b = [((UIViewController *)self).view viewWithTag:kXZShareDownloadBtnTag];
    if (b) [((UIViewController *)self).view bringSubviewToFront:b];
}
%end
%end

// ============================================================================
// 2. Story Download Button (`XZKeyStoryDownloader`)
// ============================================================================
static id xzFindStoryAwemeModel(id root, int depth) {
    if (!root || depth > 2) return nil;
    const char *directs[] = {
        "currentPlayingStory", "currentStory", "playingStory", "storyTransitionCurrentStory",
        "modernTransitionAweme", "transitionAwemeModel", "currentDisplayingAweme",
        "awemeModel", "currentAweme", "model", "story"
    };
    for (size_t i = 0; i < sizeof(directs) / sizeof(directs[0]); i++) {
        id v = xzDLCallObj(root, directs[i]);
        if (v && v != root) {
            if (xzDLCallObj(v, "video") || xzDLCallObj(v, "photoAlbum") || xzDLCallObj(v, "images")) return v;
            id nested = xzFindStoryAwemeModel(v, depth + 1);
            if (nested) return nested;
        }
    }
    const char *containers[] = {"dataService", "storyService", "pageContext", "context", "viewModel", "dataController"};
    for (size_t i = 0; i < sizeof(containers) / sizeof(containers[0]); i++) {
        id c = xzDLCallObj(root, containers[i]);
        if (c && c != root) {
            id found = xzFindStoryAwemeModel(c, depth + 1);
            if (found) return found;
        }
    }
    return gLatestDisplayedAweme;
}

@interface XZStoryDownloadTarget : NSObject
@property (nonatomic, weak) UIViewController *storyVC;
- (void)downloadTapped;
@end

@implementation XZStoryDownloadTarget
- (void)downloadTapped {
    UIViewController *vc = self.storyVC;
    id storyModel = xzFindStoryAwemeModel(vc, 0);
    if (!storyModel) {
        xzDLToast(@"Could not locate current Story");
        return;
    }

    NSArray<NSURL *> *photos = xzExtractPhotoSlideURLs(storyModel, nil);
    if (photos.count > 0) {
        xzDLToast(@"Downloading Story Photo…");
        [[NSURLSession.sharedSession dataTaskWithURL:photos.firstObject completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
            UIImage *img = data ? [UIImage imageWithData:data] : nil;
            if (!img) { xzDLToast(@"Story photo download failed"); return; }
            [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                [PHAssetChangeRequest creationRequestForAssetFromImage:img];
            } completionHandler:^(BOOL ok, NSError *err) {
                xzDLToast(ok ? @"Saved Story Photo to Photos" : @"Photos Permission Needed");
            }];
        }] resume];
        return;
    }

    NSURL *vidURL = xzExtractCleanVideoURL(storyModel);
    if (!vidURL) {
        xzDLToast(@"No Story download URL found");
        return;
    }
    xzDLToast(@"Downloading Story Video…");
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"story_%@.mp4", xzExtractItemID(storyModel)]];
    [NSFileManager.defaultManager removeItemAtPath:tmp error:nil];
    [[NSURLSession.sharedSession downloadTaskWithURL:vidURL completionHandler:^(NSURL *loc, NSURLResponse *r, NSError *e) {
        if (!loc || e) { xzDLToast(@"Story video download failed"); return; }
        [NSFileManager.defaultManager moveItemAtURL:loc toURL:[NSURL fileURLWithPath:tmp] error:nil];
        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            [PHAssetChangeRequest creationRequestForAssetFromVideoAtFileURL:[NSURL fileURLWithPath:tmp]];
        } completionHandler:^(BOOL ok, NSError *err) {
            xzDLToast(ok ? @"Saved Story to Photos" : @"Photos Permission Needed");
        }];
    }] resume];
}
@end

static const void *kXZStoryTargetAssocKey = &kXZStoryTargetAssocKey;

static void xzAttachStoryDownloadButton(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    UIView *host = vc.view;
    UIView *existing = [host viewWithTag:kXZStoryDownloadBtnTag];
    if (!XZPref(XZKeyStoryDownloader)) {
        if (existing) existing.hidden = YES;
        return;
    }
    if (existing) {
        existing.hidden = NO;
        [host bringSubviewToFront:existing];
        return;
    }

    UIVisualEffectView *pod = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
    pod.tag = kXZStoryDownloadBtnTag;
    pod.translatesAutoresizingMaskIntoConstraints = NO;
    pod.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    pod.layer.borderWidth = 0.5;
    pod.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.25].CGColor;
    XZShapeGlass(pod, 19.0, YES);

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    UIImageSymbolConfiguration *sc = [UIImageSymbolConfiguration configurationWithPointSize:16.0 weight:UIImageSymbolWeightSemibold];
    [btn setImage:[UIImage systemImageNamed:@"arrow.down.to.line" withConfiguration:sc] forState:UIControlStateNormal];
    btn.tintColor = UIColor.whiteColor;

    XZStoryDownloadTarget *target = [[XZStoryDownloadTarget alloc] init];
    target.storyVC = vc;
    objc_setAssociatedObject(vc, kXZStoryTargetAssocKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [btn addTarget:target action:@selector(downloadTapped) forControlEvents:UIControlEventTouchUpInside];

    [pod.contentView addSubview:btn];
    [host addSubview:pod];

    [NSLayoutConstraint activateConstraints:@[
        [pod.topAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.topAnchor constant:56.0],
        [pod.trailingAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.trailingAnchor constant:-14.0],
        [pod.widthAnchor constraintEqualToConstant:38.0],
        [pod.heightAnchor constraintEqualToConstant:38.0],
        [btn.centerXAnchor constraintEqualToAnchor:pod.contentView.centerXAnchor],
        [btn.centerYAnchor constraintEqualToAnchor:pod.contentView.centerYAnchor],
        [btn.widthAnchor constraintEqualToConstant:38.0],
        [btn.heightAnchor constraintEqualToConstant:38.0],
    ]];
}

%group XZStoryDL1
%hook TTKRichContentDetailViewController
- (void)viewDidLoad {
    %orig;
    xzAttachStoryDownloadButton((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    xzAttachStoryDownloadButton((UIViewController *)self);
}
%end
%end

%group XZStoryDL2
%hook TTKStory2FeedViewController
- (void)viewDidLoad {
    %orig;
    xzAttachStoryDownloadButton((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    xzAttachStoryDownloadButton((UIViewController *)self);
}
%end
%end

%group XZStoryDL3
%hook TTKStory2ViewerViewController
- (void)viewDidLoad {
    %orig;
    xzAttachStoryDownloadButton((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    xzAttachStoryDownloadButton((UIViewController *)self);
}
%end
%end

%ctor {
    int count = 0;
    if (NSClassFromString(@"AWEShareContext")) { %init(XZShareContextCapture); count++; }
    if (NSClassFromString(@"AWEPlayInteractionAuthorElement")) { %init(XZFeedPlayAuthorModelTrack); count++; }
    if (NSClassFromString(@"TTKNSharePanelViewController")) { %init(XZSharePanelHook); count++; }
    if (NSClassFromString(@"TTKRichContentDetailViewController")) { %init(XZStoryDL1); count++; }
    if (NSClassFromString(@"TTKStory2FeedViewController")) { %init(XZStoryDL2); count++; }
    if (NSClassFromString(@"TTKStory2ViewerViewController")) { %init(XZStoryDL3); count++; }
    XZLog(@"media & story downloader hooks installed: %d", count);
}
