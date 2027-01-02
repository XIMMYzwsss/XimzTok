#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "XZPrefs.h"
#import "XZLog.h"

// Remove Receipts Engine for TikTok 48.3.0 (Live-Togglable, Zero Restart Needed):
//   Master toggle `XZKeyRemoveReceipts` gates 4 granular sub-toggles:
//     1. Opened Messages (`XZKeyReceiptMessages`):
//        Clears local unread badges while stripping `sendToServer:NO` on TIMMessageMarkAsReadOperator
//        and blocking `/conversation/mark_read` & `/conversation/batch_mark_read`.
//     2. Viewed Stories (`XZKeyReceiptStories`):
//        Blocks TTKStoryNetworkService, TTKStoryManager, TTKStoryMarkReadService,
//        TTKRichContentMarkReadService, `setAllReadGids:`, `/tiktok/story/view/report/v1`,
//        and `/tiktok/v1/story/highlight/collection/view/report`.
//     3. Viewed Profile (`XZKeyReceiptProfile`):
//        Blocks TTKProfileViewsVisitor (`reportProfileView`, `visit:`, `p_shouldReportProfileView`)
//        and `/tiktok/user/profile/view_record/add/v1`.
//     4. Viewed Video / Upload (`XZKeyReceiptVideo` — Post Views / Video View History):
//        Blocks `/tiktok/video/view/v1`, `/aweme/v1/aweme/stats`, `/aweme/v2/follow/feed/visit_report`,
//        TTKAwemeStatsBatchReporter, TTKFriendsPlayedVideosRecorder, and
//        TTKNoticeRepostItemListDataController (`postViewedAwemeIDsBeforeFeedContainerDisappear`).

static NSString *const kXZBlockedReceiptURL = @"ximztok-receipt-blocked://local";

static BOOL xzShouldBlockReceiptURL(NSString *url) {
    if (![url isKindOfClass:NSString.class] || url.length < 10) return NO;
    if (!XZPref(XZKeyRemoveReceipts)) return NO;

    // 1. Opened Messages (DM Read Receipts)
    if (XZPref(XZKeyReceiptMessages)) {
        if ([url containsString:@"/conversation/mark_read"]
            || [url containsString:@"/conversation/batch_mark_read"]) {
            return YES;
        }
    }

    // 2. Viewed Stories (Story Viewers List)
    if (XZPref(XZKeyReceiptStories)) {
        if ([url containsString:@"/tiktok/story/view/report"]
            || [url containsString:@"/tiktok/story/interaction/report"]
            || [url containsString:@"/story/highlight/collection/view/report"]) {
            return YES;
        }
    }

    // 3. Viewed Profile (Profile Views / Visitors List)
    if (XZPref(XZKeyReceiptProfile)) {
        if ([url containsString:@"/tiktok/user/profile/view_record/add"]) {
            return YES;
        }
    }

    // 4. Viewed Person's TikTok Video / Upload (Post Views / Video View History)
    if (XZPref(XZKeyReceiptVideo)) {
        if ([url containsString:@"/tiktok/video/view/v1"]
            || [url containsString:@"/tiktok/video/view/report"]
            || [url containsString:@"/aweme/v1/aweme/stats"]
            || [url containsString:@"/aweme/v2/follow/feed/visit_report"]) {
            return YES;
        }
    }

    return NO;
}

// ============================================================================
// Network Layer Gate (AWENetworkRequest & TTNetworkManager)
// ============================================================================
static BOOL xzIsOwnViewerListFetch(id req, NSString *url) {
    if (!req || ![url isKindOfClass:NSString.class]) return NO;
    if (![url containsString:@"/tiktok/video/view/v1"]) return NO;
    Ivar iv = class_getInstanceVariable(object_getClass(req), "_modelClass");
    if (!iv) return NO;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || (enc[0] != '#' && enc[0] != '@')) return NO;
    Class cls = (Class)object_getIvar(req, iv);
    if (!cls) return NO;
    NSString *clsName = NSStringFromClass(cls);
    return [clsName isEqualToString:@"TTKCommentViewerListResponseModel"];
}

%group XZReceiptNetworkReq
%hook AWENetworkRequest
- (NSString *)urlString {
    NSString *orig = %orig;
    if (xzShouldBlockReceiptURL(orig) && !xzIsOwnViewerListFetch(self, orig)) {
        return kXZBlockedReceiptURL;
    }
    return orig;
}
- (BOOL)shouldRetryWithError:(NSError *)error {
    Ivar iv = class_getInstanceVariable(object_getClass(self), "_urlString");
    if (iv) {
        id rawURL = object_getIvar(self, iv);
        if ([rawURL isKindOfClass:NSString.class]
            && xzShouldBlockReceiptURL((NSString *)rawURL)
            && !xzIsOwnViewerListFetch(self, (NSString *)rawURL)) {
            return NO;
        }
    }
    return %orig(error);
}
%end
%end

%group XZReceiptTTNetwork
%hook TTNetworkManager
- (id)requestWithURL:(NSString *)url method:(NSString *)method params:(id)params callback:(id)callback {
    if (xzShouldBlockReceiptURL(url)) return nil;
    return %orig(url, method, params, callback);
}
- (id)bdxbridge_requestWithURL:(NSString *)url method:(NSString *)method params:(id)params callback:(id)callback {
    if (xzShouldBlockReceiptURL(url)) return nil;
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
    if (xzShouldBlockReceiptURL(url)) return nil;
    return %orig(url, params, method, needCommon, headers, reqSer, respSer, autoResume, verify, cookie, cb, cbResp, queue);
}
%end
%end

// ============================================================================
// 1. Opened Messages (DM Read Receipts — TIMMessageMarkAsReadOperator)
// ============================================================================
%group XZReceiptMessagesGroup
%hook TIMMessageMarkAsReadOperator
- (void)clientMarkConversationAsRead:(id)conv sendToServer:(BOOL)sendToServer {
    %orig(conv, XZReceiptBlocked(XZKeyReceiptMessages) ? NO : sendToServer);
}
- (void)clientBatchMarkConversationsAsRead:(id)convs sendToServer:(BOOL)sendToServer {
    %orig(convs, XZReceiptBlocked(XZKeyReceiptMessages) ? NO : sendToServer);
}
- (void)clientMarkConversationAsRead:(id)conv
                tillMessagePullIndex:(long long)pullIdx
                     serverMessageID:(long long)msgID
                        sendToServer:(BOOL)sendToServer {
    %orig(conv, pullIdx, msgID, XZReceiptBlocked(XZKeyReceiptMessages) ? NO : sendToServer);
}
- (void)clientMarkAllConversationsAsReadWithSendToServer:(BOOL)sendToServer {
    %orig(XZReceiptBlocked(XZKeyReceiptMessages) ? NO : sendToServer);
}
- (void)p_clientUpdateReadIndexWithEntry:(id)entry
                                 context:(id)ctx
                        currentReadIndex:(long long)readIdx
                 currentContentReadIndex:(long long)contentIdx
                      oldFakeUnreadCount:(long long)oldCount
                            sendToServer:(BOOL)sendToServer {
    %orig(entry, ctx, readIdx, contentIdx, oldCount, XZReceiptBlocked(XZKeyReceiptMessages) ? NO : sendToServer);
}
- (void)p_clientBatchUpdateReadIndexWithUpdate:(id)upd
                                       context:(id)ctx
                   cidToOldFakeUnreadCountMap:(id)map
                                  sendToServer:(BOOL)sendToServer {
    %orig(upd, ctx, map, XZReceiptBlocked(XZKeyReceiptMessages) ? NO : sendToServer);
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
%end
%end

// ============================================================================
// 2. Viewed Stories (Story Viewers Receipts)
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

%group XZReceiptRepostViewedGroup
%hook TTKNoticeRepostItemListDataController
- (void)postViewedAwemeIDsBeforeFeedContainerDisappear {
    if (XZReceiptBlocked(XZKeyReceiptVideo)) return;
    %orig;
}
%end
%end

%ctor {
    int count = 0;
    if (NSClassFromString(@"AWENetworkRequest")) { %init(XZReceiptNetworkReq); count++; }
    if (NSClassFromString(@"TTNetworkManager")) { %init(XZReceiptTTNetwork); count++; }
    if (NSClassFromString(@"TIMMessageMarkAsReadOperator")) { %init(XZReceiptMessagesGroup); count++; }
    if (NSClassFromString(@"TTKStoryNetworkService")) { %init(XZReceiptStoryNetGroup); count++; }
    if (NSClassFromString(@"TTKStoryManager")) { %init(XZReceiptStoryMgrGroup); count++; }
    if (NSClassFromString(@"TTKStoryMarkReadService")) { %init(XZReceiptStoryMarkGroup); count++; }
    if (NSClassFromString(@"TTKRichContentMarkReadService")) { %init(XZReceiptRichMarkGroup); count++; }
    if (NSClassFromString(@"TTKGetUserStoryRequestModel")) { %init(XZReceiptStoryReqGroup); count++; }
    if (NSClassFromString(@"TTKStoryDetailEntranceRequestModel")) { %init(XZReceiptStoryEntranceReqGroup); count++; }
    if (NSClassFromString(@"TTKProfileViewsVisitor")) { %init(XZReceiptProfileGroup); count++; }
    if (NSClassFromString(@"TTKAwemeStatsBatchReporter")) { %init(XZReceiptVideoStatsGroup); count++; }
    if (NSClassFromString(@"TTKFriendsPlayedVideosRecorder")) { %init(XZReceiptFriendsRecorderGroup); count++; }
    if (NSClassFromString(@"TTKNoticeRepostItemListDataController")) { %init(XZReceiptRepostViewedGroup); count++; }
    XZLog(@"receipt blocker hooks installed: %d (master=%d)", count, XZPref(XZKeyRemoveReceipts));
}
