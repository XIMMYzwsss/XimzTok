#import <UIKit/UIKit.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <Photos/Photos.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "XZPrefs.h"
#import "XZGlass.h"
#import "XZLog.h"

// SocialTools.x — TikTok 48.3.0:
//   1. Anti-Delete / Anti-Unsend DMs (`XZKeyAntiDeleteDM`)
//   2. Face ID / Passcode Locks (`XZKeyLockApp`, `XZKeyLockInbox`, `XZKeyLockFavorites`)
//   3. Save HD Profile Picture (`XZKeySaveProfilePic`), Copy Bio (`XZKeyCopyBio`),
//      and Copy Comment Without `@username` Prefix (`XZKeyCopyCommentClean`)
//   4. Action Confirmations (`XZKeyConfirmLike`, `XZKeyConfirmFollow`,
//      `XZKeyConfirmRepost`, `XZKeyConfirmCall`)

static id xzObjIvar(id obj, const char *name) {
    if (!obj || !name) return nil;
    Ivar iv = class_getInstanceVariable(object_getClass(obj), name);
    if (!iv) return nil;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || enc[0] != '@') return nil;
    return object_getIvar(obj, iv);
}

static id xzCallGetter(id obj, const char *selName) {
    if (!obj || !selName) return nil;
    SEL sel = sel_registerName(selName);
    if (![obj respondsToSelector:sel]) return nil;
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m) return nil;
    char rt[16] = {0};
    method_getReturnType(m, rt, sizeof(rt));
    if (rt[0] == '@') {
        return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
    }
    if (rt[0] == 'q' || rt[0] == 'Q' || rt[0] == 'i' || rt[0] == 'I') {
        long long v = ((long long (*)(id, SEL))objc_msgSend)(obj, sel);
        return v != 0 ? [NSString stringWithFormat:@"%lld", v] : nil;
    }
    return nil;
}

static UIWindow *xzKeyWindow(void) {
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)sc;
        for (UIWindow *w in ws.windows) {
            if (w.isKeyWindow && ![NSStringFromClass(w.class) hasPrefix:@"XZ"]) return w;
        }
        for (UIWindow *w in ws.windows) {
            if (![NSStringFromClass(w.class) hasPrefix:@"XZ"]) return w;
        }
    }
    return nil;
}

static UIViewController *xzTopVisibleVC(void) {
    UIViewController *top = xzKeyWindow().rootViewController;
    while (top.presentedViewController) {
        top = top.presentedViewController;
    }
    return top;
}

static void xzShowQuickToast(NSString *text) {
    if (!text.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = xzKeyWindow();
        if (!win) return;
        UIVisualEffectView *pill = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
        pill.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        pill.layer.borderWidth = 0.5;
        pill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.25].CGColor;

        UILabel *lbl = [[UILabel alloc] init];
        lbl.text = text;
        lbl.textColor = UIColor.whiteColor;
        lbl.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
        [lbl sizeToFit];

        CGFloat w = MIN(win.bounds.size.width - 40.0, lbl.bounds.size.width + 32.0);
        CGFloat h = 38.0;
        pill.frame = CGRectMake((win.bounds.size.width - w) * 0.5, win.safeAreaInsets.top + 14.0, w, h);
        XZShapeGlass(pill, h * 0.5, YES);
        lbl.frame = pill.bounds;
        lbl.textAlignment = NSTextAlignmentCenter;
        [pill.contentView addSubview:lbl];

        pill.alpha = 0.0;
        pill.transform = CGAffineTransformMakeTranslation(0, -10.0);
        [win addSubview:pill];
        [UIView animateWithDuration:0.22 animations:^{
            pill.alpha = 1.0;
            pill.transform = CGAffineTransformIdentity;
        } completion:^(BOOL finished) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [UIView animateWithDuration:0.22 animations:^{
                    pill.alpha = 0.0;
                } completion:^(BOOL f2) {
                    [pill removeFromSuperview];
                }];
            });
        }];
    });
}

// ============================================================================
// 1. Anti-Delete / Anti-Unsend DMs (`XZKeyAntiDeleteDM`)
// ============================================================================
static NSMutableSet<NSString *> *gRecalledMsgIDs;
static NSMutableDictionary<NSString *, NSString *> *gCachedDMTexts;
static BOOL gAntiDeleteLoaded;
static BOOL gAntiDeleteSavePending;
static const NSInteger kXZDeletedBadgeTag = 0x585A444C;

static void xzLoadAntiDeleteStore(void) {
    if (gAntiDeleteLoaded) return;
    gAntiDeleteLoaded = YES;
    gRecalledMsgIDs = [NSMutableSet set];
    gCachedDMTexts = [NSMutableDictionary dictionary];
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSArray *savedIDs = [d arrayForKey:@"xz_recalled_dm_ids"];
    for (id item in savedIDs) {
        if ([item isKindOfClass:NSString.class]) [gRecalledMsgIDs addObject:(NSString *)item];
    }
    NSDictionary *savedTexts = [d dictionaryForKey:@"xz_deleted_dm_texts"];
    if ([savedTexts isKindOfClass:NSDictionary.class]) {
        [gCachedDMTexts addEntriesFromDictionary:savedTexts];
    }
}

static void xzScheduleAntiDeleteSave(void) {
    if (gAntiDeleteSavePending) return;
    gAntiDeleteSavePending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gAntiDeleteSavePending = NO;
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        NSArray *allIDs = gRecalledMsgIDs.allObjects;
        if (allIDs.count > 1500) {
            allIDs = [allIDs subarrayWithRange:NSMakeRange(allIDs.count - 1500, 1500)];
        }
        [d setObject:(allIDs ?: @[]) forKey:@"xz_recalled_dm_ids"];
        [d setObject:(gCachedDMTexts ?: @{}) forKey:@"xz_deleted_dm_texts"];
    });
}

static void xzRecordRecalledIDString(NSString *idStr) {
    if (!idStr.length || [idStr isEqualToString:@"0"]) return;
    xzLoadAntiDeleteStore();
    if (![gRecalledMsgIDs containsObject:idStr]) {
        [gRecalledMsgIDs addObject:idStr];
        xzScheduleAntiDeleteSave();
    }
}

static void xzRecordRecalledFromMsgObject(id msgObj) {
    if (!msgObj) return;
    const char *keys[] = {"serverMessageID", "serverMessageId", "messageID", "msgID", "localID", "identifier", "uuid", "clientMessageID"};
    for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
        id val = xzCallGetter(msgObj, keys[i]);
        NSString *s = [val isKindOfClass:NSString.class] ? (NSString *)val : ([val respondsToSelector:@selector(stringValue)] ? [val stringValue] : nil);
        if (s.length && ![s isEqualToString:@"0"]) {
            xzRecordRecalledIDString(s);
        }
    }
}

static NSString *xzExtractDMMessageKey(id vm) {
    if (!vm) return nil;
    NSMutableArray *candidates = [NSMutableArray arrayWithObject:vm];
    const char *inners[] = {"getUnderlyingMessage", "originMessage", "messageModel", "model", "message"};
    for (size_t i = 0; i < sizeof(inners) / sizeof(inners[0]); i++) {
        id sub = xzCallGetter(vm, inners[i]);
        if (sub) [candidates addObject:sub];
    }
    const char *idKeys[] = {"serverMessageID", "serverMessageId", "messageID", "msgID", "clientMessageID", "uuid", "localID"};
    for (id obj in candidates) {
        for (size_t k = 0; k < sizeof(idKeys) / sizeof(idKeys[0]); k++) {
            id val = xzCallGetter(obj, idKeys[k]);
            NSString *s = [val isKindOfClass:NSString.class] ? (NSString *)val : ([val respondsToSelector:@selector(stringValue)] ? [val stringValue] : nil);
            if (s.length && ![s isEqualToString:@"0"]) return s;
        }
    }
    return nil;
}

static NSString *xzExtractDMText(id obj, int depth) {
    if (!obj || depth > 3) return nil;
    const char *textKeys[] = {"displayText", "displayTextContent", "previewText", "text", "content"};
    for (size_t i = 0; i < sizeof(textKeys) / sizeof(textKeys[0]); i++) {
        id val = xzCallGetter(obj, textKeys[i]);
        if ([val isKindOfClass:NSString.class] && ((NSString *)val).length > 0) return (NSString *)val;
    }
    const char *nested[] = {"getUnderlyingMessage", "originMessage", "originalMessage", "recalledMessage", "messageModel", "cellViewModel", "viewModel", "model"};
    for (size_t i = 0; i < sizeof(nested) / sizeof(nested[0]); i++) {
        NSString *found = xzExtractDMText(xzCallGetter(obj, nested[i]), depth + 1);
        if (found.length) return found;
    }
    return nil;
}

static void xzDecorateDMCell(UIView *cell, id vm) {
    if (![cell isKindOfClass:UIView.class]) return;
    [[cell viewWithTag:kXZDeletedBadgeTag] removeFromSuperview];
    if (!vm || !XZPref(XZKeyAntiDeleteDM)) {
        if (cell.alpha < 0.99 && cell.alpha > 0.55) cell.alpha = 1.0;
        return;
    }
    xzLoadAntiDeleteStore();

    NSString *msgKey = xzExtractDMMessageKey(vm);
    BOOL isRecalledHit = NO;
    if (gRecalledMsgIDs.count > 0) {
        NSMutableArray *objs = [NSMutableArray arrayWithObject:vm];
        const char *inners[] = {"getUnderlyingMessage", "originMessage", "messageModel", "model", "message"};
        for (size_t i = 0; i < sizeof(inners) / sizeof(inners[0]); i++) {
            id sub = xzCallGetter(vm, inners[i]);
            if (sub) [objs addObject:sub];
        }
        id cellMsg = xzCallGetter(cell, "message");
        if (cellMsg) [objs addObject:cellMsg];

        const char *idKeys[] = {"serverMessageID", "serverMessageId", "messageID", "msgID", "localID", "clientMessageID", "uuid"};
        for (id o in objs) {
            for (size_t k = 0; k < sizeof(idKeys) / sizeof(idKeys[0]); k++) {
                id val = xzCallGetter(o, idKeys[k]);
                NSString *s = [val isKindOfClass:NSString.class] ? (NSString *)val : ([val respondsToSelector:@selector(stringValue)] ? [val stringValue] : nil);
                if (s.length && [gRecalledMsgIDs containsObject:s]) {
                    isRecalledHit = YES;
                    break;
                }
            }
            if (isRecalledHit) break;
        }
    }

    if (isRecalledHit) {
        cell.alpha = 0.65;
        UILabel *badge = [[UILabel alloc] init];
        badge.tag = kXZDeletedBadgeTag;
        badge.text = @" 🗑 Unsent ";
        badge.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold];
        badge.textColor = [UIColor colorWithRed:1.0 green:0.45 blue:0.45 alpha:1.0];
        badge.backgroundColor = [UIColor colorWithWhite:0.12 alpha:0.88];
        badge.layer.cornerRadius = 7.0;
        badge.layer.masksToBounds = YES;
        badge.userInteractionEnabled = NO;
        [badge sizeToFit];
        CGRect bf = badge.frame;
        bf.size.width += 4.0;
        bf.size.height = 16.0;

        UIView *bub = xzCallGetter(cell, "gestureBubbleView") ?: xzCallGetter(cell, "mainContentView");
        if ([bub isKindOfClass:UIView.class] && bub.superview && bub.bounds.size.width > 4.0) {
            CGRect br = [bub convertRect:bub.bounds toView:cell];
            BOOL isMine = (CGRectGetMidX(br) > cell.bounds.size.width * 0.5);
            bf.origin.x = isMine ? MAX(4.0, CGRectGetMinX(br) - bf.size.width - 4.0) : MIN(cell.bounds.size.width - bf.size.width - 4.0, CGRectGetMaxX(br) + 4.0);
            bf.origin.y = MAX(2.0, CGRectGetMinY(br) + 2.0);
        } else {
            bf.origin = CGPointMake(12.0, 2.0);
        }
        badge.frame = bf;
        [cell addSubview:badge];
        return;
    }

    cell.alpha = 1.0;
    NSString *clsName = NSStringFromClass(object_getClass(vm));
    BOOL looksRecalledVM = [clsName containsString:@"Recall"] || [clsName containsString:@"Unavailable"];
    if (!looksRecalledVM) {
        NSString *txt = xzExtractDMText(vm, 0);
        if (msgKey.length && txt.length && ![gCachedDMTexts[msgKey] isEqualToString:txt]) {
            if (gCachedDMTexts.count > 800) [gCachedDMTexts removeAllObjects];
            gCachedDMTexts[msgKey] = txt;
            xzScheduleAntiDeleteSave();
        }
    } else if (msgKey.length && gCachedDMTexts[msgKey].length) {
        UILabel *restored = [[UILabel alloc] initWithFrame:CGRectInset(cell.bounds, 16.0, 4.0)];
        restored.tag = kXZDeletedBadgeTag;
        restored.numberOfLines = 0;
        restored.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightRegular];
        restored.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
        restored.text = [NSString stringWithFormat:@"🗑 %@", gCachedDMTexts[msgKey]];
        restored.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [cell addSubview:restored];
    }
}

static void xzInstallAntiDeleteCellOverlayHooks(void) {
    Class baseCls = NSClassFromString(@"AWEIMMessageBaseCellView");
    SEL cfgSel = NSSelectorFromString(@"p_configWithCellViewModel:oldCellViewModel:");
    if (!baseCls || !cfgSel) return;

    unsigned int count = 0;
    Class *classes = objc_copyClassList(&count);
    for (unsigned int i = 0; i < count; i++) {
        Class c = classes[i];
        BOOL isSub = NO;
        for (Class s = c; s; s = class_getSuperclass(s)) {
            if (s == baseCls) { isSub = YES; break; }
        }
        if (!isSub) continue;
        unsigned int mc = 0;
        Method *mlist = class_copyMethodList(c, &mc);
        Method targetMethod = NULL;
        for (unsigned int j = 0; j < mc; j++) {
            if (method_getName(mlist[j]) == cfgSel) {
                targetMethod = mlist[j];
                break;
            }
        }
        free(mlist);
        if (!targetMethod) continue;

        __block IMP origIMP = NULL;
        IMP blockIMP = imp_implementationWithBlock(^(UIView *cell, id vm, id oldVM) {
            if (origIMP) ((void (*)(id, SEL, id, id))origIMP)(cell, cfgSel, vm, oldVM);
            xzDecorateDMCell(cell, vm);
        });
        origIMP = method_setImplementation(targetMethod, blockIMP);
    }
    free(classes);
}

%group XZAntiDeleteActors
%hook TIMCommandActorRecallMessage
- (void)performRecallMessageWithServerMessageID:(long long)msgID recallUID:(long long)uid context:(id)ctx {
    if (XZPref(XZKeyAntiDeleteDM)) {
        if (msgID != 0) xzRecordRecalledIDString([NSString stringWithFormat:@"%lld", msgID]);
        return;
    }
    %orig(msgID, uid, ctx);
}
%end

%hook TIMStatusMessageHandlerRecallMessage
- (void)handleStatusMessage:(id)m entity:(id)e value:(id)v context:(id)ctx {
    if (XZPref(XZKeyAntiDeleteDM)) return;
    %orig(m, e, v, ctx);
}
%end

%hook TIMStatusMessageHandlerDeleteMessage
- (void)handleStatusMessage:(id)m entity:(id)e value:(id)v context:(id)ctx {
    if (XZPref(XZKeyAntiDeleteDM)) return;
    %orig(m, e, v, ctx);
}
%end

%hook TIMStatusMessageHandlerHideViolativeMessage
- (void)handleStatusMessage:(id)m entity:(id)e value:(id)v context:(id)ctx {
    if (XZPref(XZKeyAntiDeleteDM)) return;
    %orig(m, e, v, ctx);
}
%end

%hook TIMMessageUpdater
- (void)scanAndCleanupRecalledMessages {
    if (XZPref(XZKeyAntiDeleteDM)) return;
    %orig;
}
- (void)startUndoRecallCleanup {
    if (XZPref(XZKeyAntiDeleteDM)) return;
    %orig;
}
%end
%end

%group XZAntiDeleteChangeInfo1
%hook _TtC17TikTokIMImplSwift22AWEIMMessageChangeInfo
- (BOOL)hasUpdatedToRecalled {
    return XZPref(XZKeyAntiDeleteDM) ? NO : %orig;
}
%end
%end

%group XZAntiDeleteChangeInfo2
%hook _TtC17TikTokIMFlowModel26TTKIMFlowMessageChangeInfo
- (BOOL)hasUpdatedToRecalled {
    return XZPref(XZKeyAntiDeleteDM) ? NO : %orig;
}
%end
%end

%group XZAntiDeleteMsgTIMO
%hook TIMOMessage
- (BOOL)recalled {
    return XZPref(XZKeyAntiDeleteDM) ? NO : %orig;
}
- (void)setRecalled:(BOOL)rec {
    if (rec && XZPref(XZKeyAntiDeleteDM)) {
        xzRecordRecalledFromMsgObject(self);
        %orig(NO);
        return;
    }
    %orig(rec);
}
%end
%end

%group XZAntiDeleteMsgAWE
%hook AWEIMMessage
- (BOOL)recalled {
    return XZPref(XZKeyAntiDeleteDM) ? NO : %orig;
}
- (void)setRecalled:(BOOL)rec {
    if (rec && XZPref(XZKeyAntiDeleteDM)) {
        xzRecordRecalledFromMsgObject(self);
        %orig(NO);
        return;
    }
    %orig(rec);
}
%end
%end

%group XZAntiDeleteMsgORM
%hook TIMMessageORM
- (BOOL)recalled {
    return XZPref(XZKeyAntiDeleteDM) ? NO : %orig;
}
- (void)setRecalled:(BOOL)rec {
    if (rec && XZPref(XZKeyAntiDeleteDM)) {
        xzRecordRecalledFromMsgObject(self);
        %orig(NO);
        return;
    }
    %orig(rec);
}
%end
%end

// ============================================================================
// 2. Face ID / Passcode Locks (`XZKeyLockApp`, `XZKeyLockInbox`, `XZKeyLockFavorites`)
// ============================================================================
static BOOL gAppSessionUnlocked = NO;
static BOOL gInboxSessionUnlocked = NO;
static BOOL gFavoritesSessionUnlocked = NO;
static UIWindow *gLockWindow = nil;
static BOOL gIsAuthPromptActive = NO;

@interface XZLockShieldViewController : UIViewController
@property (nonatomic, copy) NSString *lockTitle;
@property (nonatomic, copy) void (^onUnlock)(void);
@property (nonatomic, copy) void (^onCancel)(void);
@property (nonatomic, assign) BOOL allowCancel;
- (void)triggerBiometricPrompt;
@end

@implementation XZLockShieldViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = UIColor.clearColor;

    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark]];
    blur.frame = self.view.bounds;
    blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:blur];

    UIVisualEffectView *card = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.layer.borderWidth = 0.6;
    card.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    XZShapeGlass(card, 24.0, NO);
    [self.view addSubview:card];

    UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:40.0 weight:UIImageSymbolWeightSemibold];
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"faceid" withConfiguration:symCfg]];
    icon.tintColor = XZPref(XZKeyAccentEnabled) ? XZAccentColor() : UIColor.whiteColor;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *titleLbl = [[UILabel alloc] init];
    titleLbl.text = self.lockTitle ?: @"TikTok Locked";
    titleLbl.textColor = UIColor.whiteColor;
    titleLbl.font = [UIFont systemFontOfSize:19.0 weight:UIFontWeightBold];
    titleLbl.textAlignment = NSTextAlignmentCenter;
    titleLbl.translatesAutoresizingMaskIntoConstraints = NO;

    UIButton *unlockBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [unlockBtn setTitle:@"Unlock with Face ID / Passcode" forState:UIControlStateNormal];
    [unlockBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    unlockBtn.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    unlockBtn.backgroundColor = XZPref(XZKeyAccentEnabled) ? XZAccentColor() : [UIColor colorWithRed:0.996 green:0.173 blue:0.333 alpha:1.0];
    unlockBtn.layer.cornerRadius = 14.0;
    unlockBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [unlockBtn addTarget:self action:@selector(triggerBiometricPrompt) forControlEvents:UIControlEventTouchUpInside];

    [card.contentView addSubview:icon];
    [card.contentView addSubview:titleLbl];
    [card.contentView addSubview:unlockBtn];

    NSMutableArray<NSLayoutConstraint *> *cs = [NSMutableArray arrayWithArray:@[
        [card.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:300.0],
        [icon.topAnchor constraintEqualToAnchor:card.contentView.topAnchor constant:26.0],
        [icon.centerXAnchor constraintEqualToAnchor:card.contentView.centerXAnchor],
        [titleLbl.topAnchor constraintEqualToAnchor:icon.bottomAnchor constant:14.0],
        [titleLbl.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:16.0],
        [titleLbl.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-16.0],
        [unlockBtn.topAnchor constraintEqualToAnchor:titleLbl.bottomAnchor constant:22.0],
        [unlockBtn.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:20.0],
        [unlockBtn.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-20.0],
        [unlockBtn.heightAnchor constraintEqualToConstant:46.0],
    ]];

    if (self.allowCancel) {
        UIButton *cancelBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [cancelBtn setTitle:@"Go Back" forState:UIControlStateNormal];
        [cancelBtn setTitleColor:UIColor.secondaryLabelColor forState:UIControlStateNormal];
        cancelBtn.titleLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
        cancelBtn.translatesAutoresizingMaskIntoConstraints = NO;
        [cancelBtn addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
        [card.contentView addSubview:cancelBtn];
        [cs addObjectsFromArray:@[
            [cancelBtn.topAnchor constraintEqualToAnchor:unlockBtn.bottomAnchor constant:10.0],
            [cancelBtn.centerXAnchor constraintEqualToAnchor:card.contentView.centerXAnchor],
            [cancelBtn.bottomAnchor constraintEqualToAnchor:card.contentView.bottomAnchor constant:-18.0],
        ]];
    } else {
        [cs addObject:[unlockBtn.bottomAnchor constraintEqualToAnchor:card.contentView.bottomAnchor constant:-24.0]];
    }
    [NSLayoutConstraint activateConstraints:cs];
}

- (void)cancelTapped {
    void (^cb)(void) = self.onCancel;
    gLockWindow.hidden = YES;
    gLockWindow = nil;
    if (cb) cb();
}

- (void)triggerBiometricPrompt {
    if (gIsAuthPromptActive) return;
    LAContext *ctx = [[LAContext alloc] init];
    NSError *err = nil;
    if (![ctx canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&err]) {
        void (^ok)(void) = self.onUnlock;
        gLockWindow.hidden = YES;
        gLockWindow = nil;
        if (ok) ok();
        return;
    }
    gIsAuthPromptActive = YES;
    NSString *reason = self.lockTitle ?: @"Unlock XimzTok protected area";
    [ctx evaluatePolicy:LAPolicyDeviceOwnerAuthentication localizedReason:reason reply:^(BOOL success, NSError *evalErr) {
        dispatch_async(dispatch_get_main_queue(), ^{
            gIsAuthPromptActive = NO;
            if (success) {
                void (^ok)(void) = self.onUnlock;
                gLockWindow.hidden = YES;
                gLockWindow = nil;
                if (ok) ok();
            }
        });
    }];
}

@end

static void xzPresentLockShield(NSString *title, BOOL allowCancel, void (^onUnlock)(void), void (^onCancel)(void)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gLockWindow && !gLockWindow.hidden) return;
        UIWindowScene *activeScene = nil;
        for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
            if ([sc isKindOfClass:UIWindowScene.class]) {
                activeScene = (UIWindowScene *)sc;
                if (sc.activationState == UISceneActivationStateForegroundActive) break;
            }
        }
        if (!activeScene) return;

        XZLockShieldViewController *vc = [[XZLockShieldViewController alloc] init];
        vc.lockTitle = title;
        vc.allowCancel = allowCancel;
        vc.onUnlock = onUnlock;
        vc.onCancel = onCancel;

        UIWindow *win = [[UIWindow alloc] initWithWindowScene:activeScene];
        win.frame = activeScene.coordinateSpace.bounds;
        win.windowLevel = UIWindowLevelAlert + 12.0;
        win.backgroundColor = UIColor.clearColor;
        win.rootViewController = vc;
        gLockWindow = win;
        [win makeKeyAndVisible];
        [vc triggerBiometricPrompt];
    });
}

%group XZAppLockGroup
%hook AppDelegate
- (void)applicationDidBecomeActive:(id)app {
    %orig(app);
    if (XZPref(XZKeyLockApp) && !gAppSessionUnlocked) {
        if (gLockWindow && !gLockWindow.hidden) {
            XZLockShieldViewController *vc = (XZLockShieldViewController *)gLockWindow.rootViewController;
            if ([vc isKindOfClass:XZLockShieldViewController.class]) {
                [vc triggerBiometricPrompt];
            }
        } else {
            xzPresentLockShield(@"TikTok Locked", NO, ^{
                gAppSessionUnlocked = YES;
            }, nil);
        }
    }
}
- (void)applicationDidEnterBackground:(id)app {
    %orig(app);
    gAppSessionUnlocked = NO;
    gInboxSessionUnlocked = NO;
    gFavoritesSessionUnlocked = NO;
    if (XZPref(XZKeyLockApp) && !gLockWindow) {
        // Put up blur shield immediately so App Switcher hides TikTok content
        UIWindowScene *activeScene = nil;
        for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
            if ([sc isKindOfClass:UIWindowScene.class]) { activeScene = (UIWindowScene *)sc; break; }
        }
        if (activeScene) {
            XZLockShieldViewController *vc = [[XZLockShieldViewController alloc] init];
            vc.lockTitle = @"TikTok Locked";
            vc.allowCancel = NO;
            vc.onUnlock = ^{ gAppSessionUnlocked = YES; };
            UIWindow *win = [[UIWindow alloc] initWithWindowScene:activeScene];
            win.frame = activeScene.coordinateSpace.bounds;
            win.windowLevel = UIWindowLevelAlert + 12.0;
            win.rootViewController = vc;
            gLockWindow = win;
            win.hidden = NO;
        }
    }
}
%end
%end

static void xzEnforceInboxLockForVC(UIViewController *vc) {
    if (!XZPref(XZKeyLockInbox) || gInboxSessionUnlocked) return;
    __weak UIViewController *weakVC = vc;
    xzPresentLockShield(@"DMs & Inbox Locked", YES, ^{
        gInboxSessionUnlocked = YES;
    }, ^{
        UIViewController *strongVC = weakVC;
        if (strongVC.navigationController && strongVC.navigationController.viewControllers.count > 1) {
            [strongVC.navigationController popViewControllerAnimated:YES];
        } else if (strongVC.tabBarController) {
            strongVC.tabBarController.selectedIndex = 0;
        } else if (strongVC.presentingViewController) {
            [strongVC dismissViewControllerAnimated:YES completion:nil];
        }
    });
}

%group XZInboxLockMsgList
%hook AWEIMMessageListViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig(animated);
    xzEnforceInboxLockForVC((UIViewController *)self);
}
%end
%end

%group XZInboxLockSplit
%hook TTKInboxSplitViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig(animated);
    xzEnforceInboxLockForVC((UIViewController *)self);
}
%end
%end

static void xzEnforceFavoritesLockForVC(UIViewController *vc) {
    if (!XZPref(XZKeyLockFavorites) || gFavoritesSessionUnlocked) return;
    UIView *v = vc.view;
    v.alpha = 0.0;
    __weak UIViewController *weakVC = vc;
    xzPresentLockShield(@"Favorites Locked", YES, ^{
        gFavoritesSessionUnlocked = YES;
        weakVC.view.alpha = 1.0;
    }, ^{
        UIViewController *strongVC = weakVC;
        strongVC.view.alpha = 0.0;
        if (strongVC.navigationController && strongVC.navigationController.viewControllers.count > 1) {
            [strongVC.navigationController popViewControllerAnimated:YES];
        } else if (strongVC.presentingViewController) {
            [strongVC dismissViewControllerAnimated:YES completion:nil];
        }
    });
}

%group XZFavLock1
%hook AWEFavoriteAwemeViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig(animated);
    xzEnforceFavoritesLockForVC((UIViewController *)self);
}
%end
%end

%group XZFavLock2
%hook TTKFavoriteMergedPostsViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig(animated);
    xzEnforceFavoritesLockForVC((UIViewController *)self);
}
%end
%end

%group XZFavLock3
%hook TTKFavoriteAwemeCollectionsViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig(animated);
    xzEnforceFavoritesLockForVC((UIViewController *)self);
}
%end
%end

// ============================================================================
// 3. Save HD Profile Picture, Copy Bio, & Clean Comment Copy (No `@username`)
// ============================================================================
static NSURL *xzExtractBestURLFromURLModel(id urlModel) {
    if (!urlModel) return nil;
    NSArray *lists = @[@"originURLList", @"URLList", @"urlList"];
    for (NSString *k in lists) {
        id arr = xzCallGetter(urlModel, k.UTF8String);
        if ([arr isKindOfClass:NSArray.class]) {
            for (id item in (NSArray *)arr) {
                if ([item isKindOfClass:NSString.class] && [((NSString *)item) hasPrefix:@"http"]) {
                    NSURL *u = [NSURL URLWithString:(NSString *)item];
                    if (u) return u;
                }
            }
        }
    }
    return nil;
}

static void xzPresentAvatarSaveMenu(id avatarComp) {
    if (!avatarComp || !XZPref(XZKeySaveProfilePic)) return;
    id ctx = xzCallGetter(avatarComp, "profileContext") ?: xzObjIvar(avatarComp, "_profileContext");
    id user = ctx ? (xzObjIvar(ctx, "_currentPageUser") ?: xzCallGetter(ctx, "user")) : nil;
    if (!user) {
        id common = xzObjIvar(avatarComp, "_common");
        user = common ? xzObjIvar(common, "_userProfileInfo") : nil;
    }

    NSURL *hdURL = nil;
    if (user) {
        const char *avatarKeys[] = {"avatarLarger", "avatar1080", "avatarMedium", "avatarThumb"};
        for (size_t i = 0; i < sizeof(avatarKeys) / sizeof(avatarKeys[0]); i++) {
            hdURL = xzExtractBestURLFromURLModel(xzCallGetter(user, avatarKeys[i]));
            if (hdURL) break;
        }
    }

    UIViewController *top = xzTopVisibleVC();
    if (!top || !hdURL) return;

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Profile Picture"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    sheet.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [sheet addAction:[UIAlertAction actionWithTitle:@"Save HD Profile Picture to Photos"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        [[NSURLSession.sharedSession dataTaskWithURL:hdURL completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            UIImage *img = data ? [UIImage imageWithData:data] : nil;
            if (!img) {
                xzShowQuickToast(@"Failed to download profile picture");
                return;
            }
            [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                [PHAssetChangeRequest creationRequestForAssetFromImage:img];
            } completionHandler:^(BOOL success, NSError *pErr) {
                xzShowQuickToast(success ? @"Saved HD Profile Picture" : @"Photos permission required");
            }];
        }] resume];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Share / Save to Files"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        [[NSURLSession.sharedSession dataTaskWithURL:hdURL completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            if (!data.length) return;
            NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:@"profile_avatar_hd.jpg"];
            [data writeToFile:tmp atomically:YES];
            dispatch_async(dispatch_get_main_queue(), ^{
                UIActivityViewController *act = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:tmp]] applicationActivities:nil];
                [xzTopVisibleVC() presentViewController:act animated:YES completion:nil];
            });
        }] resume];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Copy HD Image URL"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        UIPasteboard.generalPasteboard.string = hdURL.absoluteString;
        xzShowQuickToast(@"Copied HD Avatar Link");
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = top.view;
        sheet.popoverPresentationController.sourceRect = CGRectMake(top.view.bounds.size.width * 0.5, 160, 1, 1);
    }
    [top presentViewController:sheet animated:YES completion:nil];
}

static const void *kXZAvatarLongPressKey = &kXZAvatarLongPressKey;
static const void *kXZBioLongPressKey = &kXZBioLongPressKey;

@interface XZProfileGestureTarget : NSObject
@property (nonatomic, weak) id component;
@property (nonatomic, assign) BOOL isBio;
- (void)handleLongPress:(UILongPressGestureRecognizer *)gr;
@end

@implementation XZProfileGestureTarget
- (void)handleLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateBegan) return;
    id comp = self.component;
    if (!comp) return;
    if (self.isBio) {
        if (!XZPref(XZKeyCopyBio)) return;
        NSString *sig = xzObjIvar(comp, "_translatedSignatureDisplay");
        BOOL isTrans = NO;
        SEL trSel = sel_registerName("isBioTranslated");
        if ([comp respondsToSelector:trSel]) {
            isTrans = ((BOOL (*)(id, SEL))objc_msgSend)(comp, trSel);
        }
        NSString *bioText = (isTrans && sig.length > 0) ? sig : xzObjIvar(comp, "_signature");
        if (![bioText isKindOfClass:NSString.class] || !bioText.length) {
            bioText = xzCallGetter(comp, "signature");
        }
        if ([bioText isKindOfClass:NSString.class] && bioText.length > 0) {
            UIPasteboard.generalPasteboard.string = bioText;
            UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
            [gen impactOccurred];
            xzShowQuickToast(@"Copied Profile Bio");
        }
    } else {
        if (!XZPref(XZKeySaveProfilePic)) return;
        UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        [gen impactOccurred];
        xzPresentAvatarSaveMenu(comp);
    }
}
@end

static void xzAttachProfileLongPress(UIView *view, id comp, BOOL isBio) {
    if (![view isKindOfClass:UIView.class] || !comp) return;
    const void *key = isBio ? kXZBioLongPressKey : kXZAvatarLongPressKey;
    if (objc_getAssociatedObject(view, key)) return;
    view.userInteractionEnabled = YES;
    XZProfileGestureTarget *target = [[XZProfileGestureTarget alloc] init];
    target.component = comp;
    target.isBio = isBio;
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:target action:@selector(handleLongPress:)];
    lp.minimumPressDuration = 0.45;
    [view addGestureRecognizer:lp];
    objc_setAssociatedObject(view, key, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%group XZSaveAvatarGroup
%hook TTKProfileAvatarNormalComponent
- (void)updateUI {
    %orig;
    UIView *av = xzObjIvar(self, "_avatar");
    if ([av isKindOfClass:UIView.class]) {
        xzAttachProfileLongPress(av, self, NO);
    }
}
- (void)p_handleLongPress:(UILongPressGestureRecognizer *)ges {
    if (XZPref(XZKeySaveProfilePic)) {
        if (!ges || ges.state == UIGestureRecognizerStateBegan) {
            xzPresentAvatarSaveMenu(self);
        }
        return;
    }
    %orig(ges);
}
%end
%end

%group XZCopyBioGroup
%hook TTKProfileBIOSignatureComponent
- (void)updateUI {
    %orig;
    UIView *touchView = xzObjIvar(self, "_bioTouchAreaView");
    if ([touchView isKindOfClass:UIView.class]) {
        xzAttachProfileLongPress(touchView, self, YES);
    }
}
%end
%end

static NSString *xzStripLeadingUsernamePrefix(NSString *text) {
    if (![text isKindOfClass:NSString.class] || text.length < 2) return text;
    if ([text hasPrefix:@"@"]) {
        NSRange r = [text rangeOfString:@"^@\\S+[:\\s]+" options:NSRegularExpressionSearch];
        if (r.location == 0 && r.length < text.length) {
            return [text substringFromIndex:r.length];
        }
    }
    // Also handle "username: comment text" format if TikTok prepends without '@'
    NSRange colonRange = [text rangeOfString:@"^[A-Za-z0-9._]{2,32}:\\s+" options:NSRegularExpressionSearch];
    if (colonRange.location == 0 && colonRange.length < text.length) {
        return [text substringFromIndex:colonRange.length];
    }
    return text;
}

%group XZCleanCommentCopyGroup
%hook TTKCommentCopyOperation
+ (void)copyContent:(NSString *)content identifier:(id)ident {
    if (XZPref(XZKeyCopyCommentClean)) content = xzStripLeadingUsernamePrefix(content);
    %orig(content, ident);
}
+ (void)copyContent:(NSString *)content tokenText:(id)tok identifier:(id)ident {
    if (XZPref(XZKeyCopyCommentClean)) content = xzStripLeadingUsernamePrefix(content);
    %orig(content, tok, ident);
}
+ (void)copyInputDisplayText:(NSString *)content tokenText:(id)tok {
    if (XZPref(XZKeyCopyCommentClean)) content = xzStripLeadingUsernamePrefix(content);
    %orig(content, tok);
}
%end
%end

// ============================================================================
// 4. Action Confirmations (`XZKeyConfirmLike`, `XZKeyConfirmFollow`, `XZKeyConfirmRepost`, `XZKeyConfirmCall`)
// ============================================================================
static CFAbsoluteTime gRepostBypassUntil = 0.0;

static void xzAskActionConfirmation(NSString *title, NSString *msg, NSString *confirmLabel, void (^onConfirm)(void), void (^onCancel)(void)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = xzTopVisibleVC();
        if (!top) {
            if (onConfirm) onConfirm();
            return;
        }
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                       message:msg
                                                                preferredStyle:UIAlertControllerStyleAlert];
        alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
            if (onCancel) onCancel();
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:(confirmLabel ?: @"Confirm") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            if (onConfirm) onConfirm();
        }]];
        [top presentViewController:alert animated:YES completion:nil];
    });
}

%group XZConfirmDoubleTapLikeGroup
%hook TTKFeedInteractionLikeManager
- (void)doubleTapLikeWithAnimation:(id)arg {
    if (XZPref(XZKeyConfirmLike)) {
        xzAskActionConfirmation(@"Like Video?", @"Confirm double-tap like on this video?", @"Like", ^{
            %orig(arg);
        }, nil);
        return;
    }
    %orig(arg);
}
%end
%end

%group XZConfirmAvatarFollowGroup
%hook AWEPlayInteractionUserAvatarElement
- (void)onFollowViewClicked:(id)sender {
    if (XZPref(XZKeyConfirmFollow)) {
        xzAskActionConfirmation(@"Follow Creator?", @"Are you sure you want to follow this creator?", @"Follow", ^{
            %orig(sender);
        }, nil);
        return;
    }
    %orig(sender);
}
%end
%end

%group XZConfirmRelationBtnGroup
%hook TTKRelationButton
- (void)onButtonClicked {
    if (XZPref(XZKeyConfirmFollow)) {
        UILabel *tl = xzObjIvar(self, "_titleLabel");
        NSString *t = [tl isKindOfClass:UILabel.class] ? tl.text : nil;
        if (!t.length) {
            UIButton *innerBtn = xzObjIvar(self, "_button");
            if ([innerBtn isKindOfClass:UIButton.class]) t = innerBtn.currentTitle;
        }
        NSString *low = t.lowercaseString ?: @"";
        BOOL isFollowTap = (!low.length || ([low containsString:@"follow"] && ![low containsString:@"following"] && ![low containsString:@"unfollow"]));
        if (isFollowTap) {
            xzAskActionConfirmation(@"Follow User?", @"Are you sure you want to follow this user?", @"Follow", ^{
                %orig;
            }, nil);
            return;
        }
    }
    %orig;
}
%end
%end

%group XZConfirmRepostChannelGroup
%hook TTKUpvoteShareChannel
- (void)publishUpvoteClicked:(id)arg withCompletion:(void (^)(BOOL, id))comp {
    if (XZPref(XZKeyConfirmRepost) && CFAbsoluteTimeGetCurrent() >= gRepostBypassUntil) {
        xzAskActionConfirmation(@"Repost Video?", @"Are you sure you want to repost this video?", @"Repost", ^{
            gRepostBypassUntil = CFAbsoluteTimeGetCurrent() + 6.0;
            %orig(arg, comp);
        }, ^{
            if (comp) comp(NO, nil);
        });
        return;
    }
    %orig(arg, comp);
}
%end
%end

%group XZConfirmRepostMgrGroup
%hook TTKPlayInteractionUpvoteManager
- (void)publishWithAction:(id)action {
    if (XZPref(XZKeyConfirmRepost) && CFAbsoluteTimeGetCurrent() >= gRepostBypassUntil) {
        xzAskActionConfirmation(@"Repost Video?", @"Are you sure you want to repost this video?", @"Repost", ^{
            gRepostBypassUntil = CFAbsoluteTimeGetCurrent() + 6.0;
            %orig(action);
        }, nil);
        return;
    }
    %orig(action);
}
%end
%end

%group XZConfirmCallKitGroup
%hook TikTokIMCallKitService
- (void)requestStartCallWithInfo:(id)info completion:(void (^)(NSError *))comp {
    if (XZPref(XZKeyConfirmCall)) {
        xzAskActionConfirmation(@"Start DM Call?", @"Are you sure you want to start a call?", @"Call", ^{
            %orig(info, comp);
        }, ^{
            if (comp) comp([NSError errorWithDomain:@"com.ximztok.call" code:1 userInfo:nil]);
        });
        return;
    }
    %orig(info, comp);
}
%end
%end

%group XZConfirmCallLogTapGroup
%hook AWEIMCallComponent
- (void)didTapCallLogWithMessage:(id)msg {
    if (XZPref(XZKeyConfirmCall)) {
        xzAskActionConfirmation(@"Call Back?", @"Are you sure you want to start a call from this chat?", @"Call", ^{
            %orig(msg);
        }, nil);
        return;
    }
    %orig(msg);
}
%end
%end

%ctor {
    int count = 0;
    if (NSClassFromString(@"TIMCommandActorRecallMessage")) { %init(XZAntiDeleteActors); count++; }
    if (objc_getClass("_TtC17TikTokIMImplSwift22AWEIMMessageChangeInfo")) { %init(XZAntiDeleteChangeInfo1); count++; }
    if (objc_getClass("_TtC17TikTokIMFlowModel26TTKIMFlowMessageChangeInfo")) { %init(XZAntiDeleteChangeInfo2); count++; }
    if (NSClassFromString(@"TIMOMessage")) { %init(XZAntiDeleteMsgTIMO); count++; }
    if (NSClassFromString(@"AWEIMMessage")) { %init(XZAntiDeleteMsgAWE); count++; }
    if (NSClassFromString(@"TIMMessageORM")) { %init(XZAntiDeleteMsgORM); count++; }
    xzInstallAntiDeleteCellOverlayHooks();

    if (NSClassFromString(@"AppDelegate")) { %init(XZAppLockGroup); count++; }
    if (NSClassFromString(@"AWEIMMessageListViewController")) { %init(XZInboxLockMsgList); count++; }
    if (NSClassFromString(@"TTKInboxSplitViewController")) { %init(XZInboxLockSplit); count++; }
    if (NSClassFromString(@"AWEFavoriteAwemeViewController")) { %init(XZFavLock1); count++; }
    if (NSClassFromString(@"TTKFavoriteMergedPostsViewController")) { %init(XZFavLock2); count++; }
    if (NSClassFromString(@"TTKFavoriteAwemeCollectionsViewController")) { %init(XZFavLock3); count++; }

    if (NSClassFromString(@"TTKProfileAvatarNormalComponent")) { %init(XZSaveAvatarGroup); count++; }
    if (NSClassFromString(@"TTKProfileBIOSignatureComponent")) { %init(XZCopyBioGroup); count++; }
    if (NSClassFromString(@"TTKCommentCopyOperation")) { %init(XZCleanCommentCopyGroup); count++; }

    if (NSClassFromString(@"TTKFeedInteractionLikeManager")) { %init(XZConfirmDoubleTapLikeGroup); count++; }
    if (NSClassFromString(@"AWEPlayInteractionUserAvatarElement")) { %init(XZConfirmAvatarFollowGroup); count++; }
    if (NSClassFromString(@"TTKRelationButton")) { %init(XZConfirmRelationBtnGroup); count++; }
    if (NSClassFromString(@"TTKUpvoteShareChannel")) { %init(XZConfirmRepostChannelGroup); count++; }
    if (NSClassFromString(@"TTKPlayInteractionUpvoteManager")) { %init(XZConfirmRepostMgrGroup); count++; }
    if (NSClassFromString(@"TikTokIMCallKitService")) { %init(XZConfirmCallKitGroup); count++; }
    if (NSClassFromString(@"AWEIMCallComponent")) { %init(XZConfirmCallLogTapGroup); count++; }
    XZLog(@"social tools & security hooks installed: %d", count);
}
