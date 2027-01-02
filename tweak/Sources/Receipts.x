#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "XZPrefs.h"
#import "XZLog.h"

// Multi-Layer Receipt Blocker for TikTok 48.3.0 (Live-Togglable, Zero Restart Needed):
//   Intercepts at ALL 4 network layers (AWENetworkRequest, TTNetworkManager, TTHttpRequest,
//   AND Chromium's lowest-level TTHttpRequestChromium socket layer used by TTIMSDK & Swift)
//   PLUS the exact Objective-C & Swift service classes from Infinitok and MusicallyCore 48.3.0:
//     1. Opened Messages (`XZKeyReceiptMessages`):
//        Full no-op on TIMMessageMarkAsReadOperator (all 17 client/server/bump methods, matching
//        Infinitok so TIMAutoRetryMarkReadHandler & WebSocket sync never fire), blocks
//        TIMConversationMarkReadRequest, AWEIMDisappearingMessageViewReporter, `/conversation/mark_read`,
//        `/conversation/batch_mark_read`, and `message/report_disappearing_message_view`.
//     2. Viewed Stories (`XZKeyReceiptStories`):
//        Blocks TTKStoryNetworkService, TTKStoryManager, TTKStoryMarkReadService,
//        TTKRichContentMarkReadService, `setAllReadGids:`, `/tiktok/story/view/report`,
//        `/tiktok/story/reveal/report`, `/tiktok/story/interaction/report`,
//        `/tiktok/story/celebration/report`, and `/story/highlight/collection/view/report`.
//     3. Viewed Profile (`XZKeyReceiptProfile`):
//        Blocks TTKProfileViewsVisitor (`p_shouldReportProfileView`, `p_shouldReportHasVeiwedProfileForUser:`,
//        `reportProfileView`, `visit:`) and `/tiktok/user/profile/view_record/add`.
//     4. Viewed TikTok Video / Upload (`XZKeyReceiptVideo`):
//        Blocks outgoing `/tiktok/video/view/v1` view reports (while allowing your own video's
//        TTKCommentViewerListDataController viewer-list fetch!), `/tiktok/video/view/report`,
//        `/aweme/v1/aweme/stats`, `/aweme/v2/follow/feed/visit_report`, TTKAwemeStatsBatchReporter,
//        TTKFriendsPlayedVideosRecorder, TTKFollowPlayedVideosRecorder, and
//        TTKNoticeRepostItemListDataController.
//     5. Typing Indicator (`XZKeyReceiptTyping`):
//        Blocks TIMOInputStatusManager and TTKTypingFeatureTracker.
//     6. Online / Active Status (`XZKeyReceiptOnline`):
//        Blocks AWEIMActivityStatusReportManager (all 10 methods), AWEIMActivityStatusReportNetworkService,
//        and `/tiktok/v1/activity_status/report`.

static NSString *const kXZBlockedReceiptURLStr = @"ximztok-receipt-blocked://local";
static _Thread_local int gOwnViewerListFetchDepth = 0;

static NSURL *xzBlockedReceiptNSURL(void) {
    static NSURL *u;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        u = [NSURL URLWithString:kXZBlockedReceiptURLStr];
    });
    return u;
}

static BOOL xzLooksLikeViewerListPaginationURL(NSString *url) {
    return [url containsString:@"count="]
        || [url containsString:@"cursor="]
        || [url containsString:@"offset="]
        || [url containsString:@"insert_viewer_ids="];
}

static BOOL xzShouldBlockReceiptURL(NSString *url, BOOL isOwnViewerListModel) {
    if (![url isKindOfClass:NSString.class] || url.length < 10) return NO;
    if ([url hasPrefix:@"ximztok-receipt-blocked://"]) return NO;
    if (!XZPref(XZKeyRemoveReceipts)) return NO;

    // 1. Opened Messages & Disappearing DM View Receipts
    if (XZPref(XZKeyReceiptMessages)) {
        if ([url containsString:@"/conversation/mark_read"]
            || [url containsString:@"/conversation/batch_mark_read"]
            || [url containsString:@"message/report_disappearing_message_view"]) {
            return YES;
        }
    }

    // 2. Viewed Stories (Story Viewers & Story Reveal Receipts)
    if (XZPref(XZKeyReceiptStories)) {
        if ([url containsString:@"/tiktok/story/view/report"]
            || [url containsString:@"/tiktok/story/reveal/report"]
            || [url containsString:@"/tiktok/story/interaction/report"]
            || [url containsString:@"/tiktok/story/celebration/report"]
            || [url containsString:@"/story/highlight/collection/view/report"]) {
            return YES;
        }
    }

    // 3. Viewed Profile (Profile Visitor History)
    if (XZPref(XZKeyReceiptProfile)) {
        if ([url containsString:@"/tiktok/user/profile/view_record/add"]) {
            return YES;
        }
    }

    // 4. Viewed Person's TikTok Video / Upload (Post Views & Video View History)
    if (XZPref(XZKeyReceiptVideo)) {
        if ([url containsString:@"/tiktok/video/view/v1"]) {
            if (!isOwnViewerListModel
                && gOwnViewerListFetchDepth <= 0
                && !xzLooksLikeViewerListPaginationURL(url)) {
                return YES;
            }
        } else if ([url containsString:@"/tiktok/video/view/report"]
                   || [url containsString:@"/aweme/v1/aweme/stats"]
                   || [url containsString:@"/aweme/v2/follow/feed/visit_report"]) {
            return YES;
        }
    }

    // 6. Online / Active Status
    if (XZPref(XZKeyReceiptOnline)) {
        if ([url containsString:@"/tiktok/v1/activity_status/report"]) {
            return YES;
        }
    }

    return NO;
}

static BOOL xzIsOwnViewerListFetchRequest(id req, NSString *url) {
    if (gOwnViewerListFetchDepth > 0) return YES;
    if (!req || ![url isKindOfClass:NSString.class]) return NO;
    if (![url containsString:@"/tiktok/video/view/v1"]) return NO;
    if (xzLooksLikeViewerListPaginationURL(url)) return YES;
    Ivar iv = class_getInstanceVariable(object_getClass(req), "_modelClass");
    if (!iv) return NO;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || (enc[0] != '#' && enc[0] != '@')) return NO;
    Class cls = (Class)object_getIvar(req, iv);
    if (!cls) return NO;
    return [NSStringFromClass(cls) isEqualToString:@"TTKCommentViewerListResponseModel"];
}

// ============================================================================
// Network Layer Gates (AWENetworkRequest, TTNetworkManager, TTHttpRequest, TTHttpRequestChromium)
// ============================================================================
%group XZReceiptNetworkReq
%hook AWENetworkRequest
- (NSString *)urlString {
    NSString *orig = %orig;
    if (xzShouldBlockReceiptURL(orig, xzIsOwnViewerListFetchRequest(self, orig))) {
        return kXZBlockedReceiptURLStr;
    }
    return orig;
}
- (void)setUrlString:(NSString *)url {
    if (xzShouldBlockReceiptURL(url, xzIsOwnViewerListFetchRequest(self, url))) {
        %orig(kXZBlockedReceiptURLStr);
        return;
    }
    %orig(url);
}
- (BOOL)shouldRetryWithError:(NSError *)error {
    Ivar iv = class_getInstanceVariable(object_getClass(self), "_urlString");
    if (iv) {
        id rawURL = object_getIvar(self, iv);
        if ([rawURL isKindOfClass:NSString.class]) {
            NSString *u = (NSString *)rawURL;
            if ([u hasPrefix:@"ximztok-receipt-blocked://"]
                || xzShouldBlockReceiptURL(u, xzIsOwnViewerListFetchRequest(self, u))) {
                return NO;
            }
        }
    }
    return %orig(error);
}
%end
%end

%group XZReceiptTTNetwork
%hook TTNetworkManager
- (id)requestWithURL:(NSString *)url method:(NSString *)method params:(id)params callback:(id)callback {
    if (xzShouldBlockReceiptURL(url, NO)) return nil;
    return %orig(url, method, params, callback);
}
- (id)bdxbridge_requestWithURL:(NSString *)url method:(NSString *)method params:(id)params callback:(id)callback {
    if (xzShouldBlockReceiptURL(url, NO)) return nil;
    return %orig(url, method, params, callback);
}
- (id)tspk_requestForJSONWithURL_:(NSString *)url
                           params:(id)params
                           method:(id)method
                 needCommonParams:(BOOL)needCommon
                      headerField:(id)headers
                requestSerializer:(Class)reqSer
               responseSerializer:(Class)respSer
                       autoResume:(BOOL)autoResume
                    verifyRequest:(BOOL)verify
               isCustomizedCookie:(BOOL)cookie
                         callback:(id)cb
             callbackWithResponse:(id)cbResp
                   dispatch_queue:(id)queue {
    if (xzShouldBlockReceiptURL(url, NO)) return nil;
    return %orig(url, params, method, needCommon, headers, reqSer, respSer, autoResume, verify, cookie, cb, cbResp, queue);
}
%end
%end

// Lowest-level Chromium / TTNet HTTP Request hooks — catches TTIMSDK Swift requests too!
%group XZReceiptTTHttpReq
%hook TTHttpRequest
- (NSURL *)URL {
    NSURL *orig = %orig;
    if (orig && xzShouldBlockReceiptURL(orig.absoluteString, NO)) {
        return xzBlockedReceiptNSURL();
    }
    return orig;
}
- (void)setURL:(NSURL *)url {
    if (url && xzShouldBlockReceiptURL(url.absoluteString, NO)) {
        %orig(xzBlockedReceiptNSURL());
        return;
    }
    %orig(url);
}
%end
%end

%group XZReceiptTTHttpReqChromium
%hook TTHttpRequestChromium
- (id)initWithURL:(NSString *)url method:(NSString *)method multipartForm:(id)form {
    if (xzShouldBlockReceiptURL(url, NO)) {
        return %orig(kXZBlockedReceiptURLStr, method, form);
    }
    return %orig(url, method, form);
}
- (NSString *)urlString {
    NSString *orig = %orig;
    if (xzShouldBlockReceiptURL(orig, NO)) {
        return kXZBlockedReceiptURLStr;
    }
    return orig;
}
- (void)setUrlString:(NSString *)url {
    if (xzShouldBlockReceiptURL(url, NO)) {
        %orig(kXZBlockedReceiptURLStr);
        return;
    }
    %orig(url);
}
- (NSURL *)URL {
    NSURL *orig = %orig;
    if (orig && xzShouldBlockReceiptURL(orig.absoluteString, NO)) {
        return xzBlockedReceiptNSURL();
    }
    return orig;
}
- (void)setURL:(NSURL *)url {
    if (url && xzShouldBlockReceiptURL(url.absoluteString, NO)) {
        %orig(xzBlockedReceiptNSURL());
        return;
    }
    %orig(url);
}
%end
%end

// ============================================================================
// 1. Opened Messages (DM Read Receipts — Full Infinitok-Parity No-Op + Disappearing DMs)
// ============================================================================
%group XZReceiptMessagesGroup
%hook TIMMessageMarkAsReadOperator
- (void)clientMarkConversationAsRead:(id)conv sendToServer:(BOOL)sendToServer {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(conv, sendToServer);
}
- (void)clientBatchMarkConversationsAsRead:(id)convs sendToServer:(BOOL)sendToServer {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(convs, sendToServer);
}
- (void)clientMarkConversationAsRead:(id)conv
                tillMessagePullIndex:(long long)pullIdx
                     serverMessageID:(long long)msgID
                        sendToServer:(BOOL)sendToServer {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(conv, pullIdx, msgID, sendToServer);
}
- (void)clientMarkAllConversationsAsReadWithSendToServer:(BOOL)sendToServer {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(sendToServer);
}
- (void)p_clientUpdateReadIndexWithEntry:(id)entry
                                 context:(id)ctx
                        currentReadIndex:(long long)readIdx
                 currentContentReadIndex:(long long)contentIdx
                      oldFakeUnreadCount:(long long)oldCount
                            sendToServer:(BOOL)sendToServer {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(entry, ctx, readIdx, contentIdx, oldCount, sendToServer);
}
- (void)p_clientBatchUpdateReadIndexWithUpdate:(id)upd
                                       context:(id)ctx
                   cidToOldFakeUnreadCountMap:(id)map
                                  sendToServer:(BOOL)sendToServer {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(upd, ctx, map, sendToServer);
}
- (void)serverMarkConversationAsRead:(id)conv
                       tillPullIndex:(long long)idx
                      readBadgeCount:(long long)badge
                       trackerReason:(id)reason {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(conv, idx, badge, reason);
}
- (void)p_sendBatchMarkReadRequestWithUpdate:(id)upd
                                     context:(id)ctx
                 cidToOldFakeUnreadCountMap:(id)map {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(upd, ctx, map);
}
- (void)serverBumpParentThreadReadIndex:(long long)idx forConversation:(id)conv {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(idx, conv);
}
- (void)serverBumpParentThreadReadIndex:(long long)idx forConversation:(id)conv completion:(id)comp {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(idx, conv, comp);
}
- (void)bumpReadIndexTo:(long long)idx forConversation:(id)conv {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(idx, conv);
}
- (BOOL)p_bumpReadIndexTo:(long long)idx forConversation:(id)conv force:(BOOL)force {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return NO;
    return %orig(idx, conv, force);
}
- (void)bumpContentReadIndexTo:(long long)idx forConversation:(id)conv {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(idx, conv);
}
- (void)p_batchBumpContentReadIndexes:(id)arg {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(arg);
}
- (void)p_batchBumpReadIndexes:(id)arg {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(arg);
}
- (void)markPinsReadInConversation:(id)conv completion:(id)comp {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(conv, comp);
}
- (void)markAllThreadsAsReadWithParentConversationID:(id)cid completion:(id)comp {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(cid, comp);
}
%end
%end

%group XZReceiptDisappearingMsgGroup
%hook AWEIMDisappearingMessageViewReporter
+ (void)reportViewOfMessage:(id)msg {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return;
    %orig(msg);
}
%end
%end

%group XZReceiptSwiftMarkReadReqGroup
%hook _TtC7TTIMSDK30TIMConversationMarkReadRequest
- (id)initWithConversationID:(id)cid
         conversationShortID:(long long)shortID
            conversationType:(int)cType
                       inbox:(int)inbox
                   readIndex:(long long)rIdx
            contentReadIndex:(long long)crIdx
              readBadgeCount:(long long)badge
             fakeUnreadCount:(int)fakeCount
               markReadModel:(id)model {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return nil;
    return %orig(cid, shortID, cType, inbox, rIdx, crIdx, badge, fakeCount, model);
}
- (id)initPinReadOnlyWithConversationID:(id)cid
                    conversationShortID:(long long)shortID
                       conversationType:(int)cType
                                  inbox:(int)inbox
                           pinReadIndex:(long long)pIdx {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return nil;
    return %orig(cid, shortID, cType, inbox, pIdx);
}
- (id)initThreadReadOnlyWithConversationID:(id)cid
                       conversationShortID:(long long)shortID
                          conversationType:(int)cType
                                     inbox:(int)inbox
                           serverMessageID:(long long)msgID
                          readMessageIndex:(long long)mIdx {
    if (XZReceiptBlocked(XZKeyReceiptMessages)) return nil;
    return %orig(cid, shortID, cType, inbox, msgID, mIdx);
}
%end
%end

// ============================================================================
// 2. Viewed Stories (Story Viewers & Reveal Receipts)
// ============================================================================
%group XZReceiptStoryNetGroup
%hook TTKStoryNetworkService
+ (void)reportStoryViewedWithStoryID:(id)storyID uid:(id)uid completion:(id)completion {
    if (XZReceiptBlocked(XZKeyReceiptStories)) return;
    %orig(storyID, uid, completion);
}
+ (void)reportStoryViewedWithStoryID:(id)storyID uid:(id)uid unlocked:(BOOL)unlocked completion:(id)completion {
    if (XZReceiptBlocked(XZKeyReceiptStories)) return;
    %orig(storyID, uid, unlocked, completion);
}
+ (void)reportViewHighlightCollectionWithCollectionID:(id)colID completion:(id)completion {
    if (XZReceiptBlocked(XZKeyReceiptStories)) return;
    %orig(colID, completion);
}
%end
%end

%group XZReceiptStoryMgrGroup
%hook TTKStoryManager
- (void)_reportStoryRead:(id)story authorID:(id)authorID unlocked:(BOOL)unlocked retryCnt:(NSInteger)cnt {
    if (XZReceiptBlocked(XZKeyReceiptStories)) return;
    %orig(story, authorID, unlocked, cnt);
}
- (void)reportMarkRead:(id)story {
    if (XZReceiptBlocked(XZKeyReceiptStories)) return;
    %orig(story);
}
- (void)retryReportMarkReadIfNeeded:(id)story {
    if (XZReceiptBlocked(XZKeyReceiptStories)) return;
    %orig(story);
}
- (void)markStoryReaded:(id)story {
    if (XZReceiptBlocked(XZKeyReceiptStories)) return;
    %orig(story);
}
%end
%end

%group XZReceiptStoryMarkGroup
%hook TTKStoryMarkReadService
- (void)markAsRead:(id)story {
    if (XZReceiptBlocked(XZKeyReceiptStories)) return;
    %orig(story);
}
%end
%end

%group XZReceiptRichMarkGroup
%hook TTKRichContentMarkReadService
- (void)markAsRead:(id)item {
    if (XZReceiptBlocked(XZKeyReceiptStories)) return;
    %orig(item);
}
%end
%end

%group XZReceiptStoryReqGroup
%hook TTKGetUserStoryRequestModel
- (void)setAllReadGids:(id)gids {
    if (XZReceiptBlocked(XZKeyReceiptStories)) {
        %orig(nil);
        return;
    }
    %orig(gids);
}
%end
%end

%group XZReceiptStoryEntranceReqGroup
%hook TTKStoryDetailEntranceRequestModel
- (void)setAllReadGids:(id)gids {
    if (XZReceiptBlocked(XZKeyReceiptStories)) {
        %orig(nil);
        return;
    }
    %orig(gids);
}
%end
%end

// ============================================================================
// 3. Viewed Profile (Profile Visitor History Receipts)
// ============================================================================
%group XZReceiptProfileGroup
%hook TTKProfileViewsVisitor
- (BOOL)p_shouldReportProfileView {
    return XZReceiptBlocked(XZKeyReceiptProfile) ? NO : %orig;
}
- (BOOL)p_shouldReportHasVeiwedProfileForUser:(id)user {
    return XZReceiptBlocked(XZKeyReceiptProfile) ? NO : %orig(user);
}
- (void)reportProfileView {
    if (XZReceiptBlocked(XZKeyReceiptProfile)) return;
    %orig;
}
- (void)visit:(id)user {
    if (XZReceiptBlocked(XZKeyReceiptProfile)) return;
    %orig(user);
}
%end
%end

// ============================================================================
// 4. Viewed Person's TikTok Video / Upload (Post Views & Video View Receipts)
// ============================================================================
%group XZOwnViewerListAllowGroup
%hook TTKCommentViewerListDataController
- (void)requestData {
    gOwnViewerListFetchDepth++;
    %orig;
    gOwnViewerListFetchDepth--;
}
- (void)refreshWithCompletion:(id)comp {
    gOwnViewerListFetchDepth++;
    %orig(comp);
    gOwnViewerListFetchDepth--;
}
- (void)loadMoreWithCompletion:(id)comp {
    gOwnViewerListFetchDepth++;
    %orig(comp);
    gOwnViewerListFetchDepth--;
}
- (void)loadMore {
    gOwnViewerListFetchDepth++;
    %orig;
    gOwnViewerListFetchDepth--;
}
%end
%end

%group XZReceiptVideoStatsGroup
%hook TTKAwemeStatsBatchReporter
- (void)enqueueItem:(id)item {
    if (XZReceiptBlocked(XZKeyReceiptVideo)) return;
    %orig(item);
}
- (void)reportPending {
    if (XZReceiptBlocked(XZKeyReceiptVideo)) return;
    %orig;
}
%end
%end

%group XZReceiptFriendsRecorderGroup
%hook TTKFriendsPlayedVideosRecorder
- (void)recordForAwemeId:(id)awemeID {
    if (XZReceiptBlocked(XZKeyReceiptVideo)) return;
    %orig(awemeID);
}
- (void)insertOrReplaceRecordToDatabase:(id)rec {
    if (XZReceiptBlocked(XZKeyReceiptVideo)) return;
    %orig(rec);
}
- (void)insertRecord:(id)rec {
    if (XZReceiptBlocked(XZKeyReceiptVideo)) return;
    %orig(rec);
}
- (void)insertRecord:(id)rec isUnread:(BOOL)unread {
    if (XZReceiptBlocked(XZKeyReceiptVideo)) return;
    %orig(rec, unread);
}
- (void)insertRecord:(id)rec isUnread:(BOOL)unread originRecord:(id)origRec {
    if (XZReceiptBlocked(XZKeyReceiptVideo)) return;
    %orig(rec, unread, origRec);
}
%end
%end

%group XZReceiptFollowRecorderGroup
%hook TTKFollowPlayedVideosRecorder
- (void)recordGIDWithGid:(id)gid {
    if (XZReceiptBlocked(XZKeyReceiptVideo)) return;
    %orig(gid);
}
%end
%end

%group XZReceiptRepostViewedGroup
%hook TTKNoticeRepostItemListDataController
- (void)postViewedAwemeIDsBeforeFeedContainerDisappear {
    if (XZReceiptBlocked(XZKeyReceiptVideo)) return;
    %orig;
}
%end
%end

// ============================================================================
// 5. Typing Indicator (`XZKeyReceiptTyping`)
// ============================================================================
%group XZReceiptTypingMgrGroup
%hook TIMOInputStatusManager
- (void)sendInputStatusWithConversationID:(id)cid inputStatus:(NSInteger)status {
    if (XZReceiptBlocked(XZKeyReceiptTyping)) return;
    %orig(cid, status);
}
%end
%end

%group XZReceiptTypingTrackerGroup
%hook TTKTypingFeatureTracker
- (void)reportInputEventsWithContextParams:(id)params {
    if (XZReceiptBlocked(XZKeyReceiptTyping)) return;
    %orig(params);
}
%end
%end

// ============================================================================
// 6. Online / Active Status (`XZKeyReceiptOnline`)
// ============================================================================
%group XZReceiptOnlineMgrGroup
%hook AWEIMActivityStatusReportManager
- (BOOL)p_enableReportOnlineStatus {
    return XZReceiptBlocked(XZKeyReceiptOnline) ? NO : %orig;
}
- (void)p_reportActivityStatusIfNeededWithParams:(id)params {
    if (XZReceiptBlocked(XZKeyReceiptOnline)) return;
    %orig(params);
}
- (void)p_reportActivityStatusWithParams:(id)params {
    if (XZReceiptBlocked(XZKeyReceiptOnline)) return;
    %orig(params);
}
- (void)reportActivityStatusForRegularIfNeeded {
    if (XZReceiptBlocked(XZKeyReceiptOnline)) return;
    %orig;
}
- (void)reportActivityStatusForColdLaunchIfNeeded {
    if (XZReceiptBlocked(XZKeyReceiptOnline)) return;
    %orig;
}
- (void)reportActivityStatusForSwitchAccountIfNeeded {
    if (XZReceiptBlocked(XZKeyReceiptOnline)) return;
    %orig;
}
- (void)reportActivityStatusForEnableActivityStatusSwitchIfNeeded {
    if (XZReceiptBlocked(XZKeyReceiptOnline)) return;
    %orig;
}
- (void)reportActivityStatusForEnableActivityStatusPushSwitchIfNeeded {
    if (XZReceiptBlocked(XZKeyReceiptOnline)) return;
    %orig;
}
- (void)p_reportOnlineIfNeededWithScene:(id)scene {
    if (XZReceiptBlocked(XZKeyReceiptOnline)) return;
    %orig(scene);
}
%end
%end

%group XZReceiptOnlineNetGroup
%hook AWEIMActivityStatusReportNetworkService
+ (void)requestReportCurrentUserActivityStatusWithType:(NSInteger)t sceneType:(id)sc onCompletion:(id)comp {
    if (XZReceiptBlocked(XZKeyReceiptOnline)) return;
    %orig(t, sc, comp);
}
%end
%end

%ctor {
    int count = 0;
    if (NSClassFromString(@"AWENetworkRequest")) { %init(XZReceiptNetworkReq); count++; }
    if (NSClassFromString(@"TTNetworkManager")) { %init(XZReceiptTTNetwork); count++; }
    if (NSClassFromString(@"TTHttpRequest")) { %init(XZReceiptTTHttpReq); count++; }
    if (NSClassFromString(@"TTHttpRequestChromium")) { %init(XZReceiptTTHttpReqChromium); count++; }
    if (NSClassFromString(@"TIMMessageMarkAsReadOperator")) { %init(XZReceiptMessagesGroup); count++; }
    if (NSClassFromString(@"AWEIMDisappearingMessageViewReporter")) { %init(XZReceiptDisappearingMsgGroup); count++; }
    if (objc_getClass("_TtC7TTIMSDK30TIMConversationMarkReadRequest")) { %init(XZReceiptSwiftMarkReadReqGroup); count++; }
    if (NSClassFromString(@"TTKStoryNetworkService")) { %init(XZReceiptStoryNetGroup); count++; }
    if (NSClassFromString(@"TTKStoryManager")) { %init(XZReceiptStoryMgrGroup); count++; }
    if (NSClassFromString(@"TTKStoryMarkReadService")) { %init(XZReceiptStoryMarkGroup); count++; }
    if (NSClassFromString(@"TTKRichContentMarkReadService")) { %init(XZReceiptRichMarkGroup); count++; }
    if (NSClassFromString(@"TTKGetUserStoryRequestModel")) { %init(XZReceiptStoryReqGroup); count++; }
    if (NSClassFromString(@"TTKStoryDetailEntranceRequestModel")) { %init(XZReceiptStoryEntranceReqGroup); count++; }
    if (NSClassFromString(@"TTKProfileViewsVisitor")) { %init(XZReceiptProfileGroup); count++; }
    if (NSClassFromString(@"TTKCommentViewerListDataController")) { %init(XZOwnViewerListAllowGroup); count++; }
    if (NSClassFromString(@"TTKAwemeStatsBatchReporter")) { %init(XZReceiptVideoStatsGroup); count++; }
    if (NSClassFromString(@"TTKFriendsPlayedVideosRecorder")) { %init(XZReceiptFriendsRecorderGroup); count++; }
    if (NSClassFromString(@"TTKFollowPlayedVideosRecorder")) { %init(XZReceiptFollowRecorderGroup); count++; }
    if (NSClassFromString(@"TTKNoticeRepostItemListDataController")) { %init(XZReceiptRepostViewedGroup); count++; }
    if (NSClassFromString(@"TIMOInputStatusManager")) { %init(XZReceiptTypingMgrGroup); count++; }
    if (NSClassFromString(@"TTKTypingFeatureTracker")) { %init(XZReceiptTypingTrackerGroup); count++; }
    if (NSClassFromString(@"AWEIMActivityStatusReportManager")) { %init(XZReceiptOnlineMgrGroup); count++; }
    if (NSClassFromString(@"AWEIMActivityStatusReportNetworkService")) { %init(XZReceiptOnlineNetGroup); count++; }
    XZLog(@"receipt blocker hooks installed: %d (master=%d)", count, XZPref(XZKeyRemoveReceipts));
}
