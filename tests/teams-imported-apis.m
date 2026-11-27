// Copyright (C) 2026 Darling Developers
//
// The small APIs Microsoft Teams (26289.204) imports beyond SwiftUI, AppIntents,
// WidgetKit and JavaScriptCore. Values and behaviour observed on macOS 27.2.1;
// where Darling differs by design (no Spotlight index, no network services, no
// consent database), the test accepts what each system documents.

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <AVFAudio/AVFAudio.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreML/CoreML.h>
#import <CoreSpotlight/CoreSpotlight.h>
#import <CoreVideo/CoreVideo.h>
#import <Intents/Intents.h>
#import <MetricKit/MetricKit.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <UserNotifications/UserNotifications.h>
#import <VideoToolbox/VideoToolbox.h>
#include <stdio.h>
#include <unistd.h>

static int failures;
#define CHECK(c) do { if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); failures++; } } while (0)
#define CFEQ(a, b) ((a) != NULL && CFEqual((a), (b)))

int main(void)
{
	@autoreleasepool {
		// VideoToolbox, AVFoundation, UserNotifications, CoreSpotlight constants
		CHECK(CFEQ(kVTCompressionPropertyKey_BaseLayerBitRateFraction, CFSTR("BaseLayerBitRateFraction")));
		CHECK(CFEQ(kVTCompressionPropertyKey_EnableLTR, CFSTR("EnableLTR")));
		CHECK(CFEQ(kVTCompressionPropertyKey_MaxAllowedFrameQP, CFSTR("MaxAllowedFrameQP")));
		CHECK(CFEQ(kVTCompressionPropertyKey_MinAllowedFrameQP, CFSTR("MinAllowedFrameQP")));
		CHECK(CFEQ(kVTCompressionPropertyKey_SupportsBaseFrameQP, CFSTR("SupportsBaseFrameQP")));
		CHECK(CFEQ(kVTEncodeFrameOptionKey_AcknowledgedLTRTokens, CFSTR("AcknowledgedLTRTokens")));
		CHECK(CFEQ(kVTEncodeFrameOptionKey_ForceLTRRefresh, CFSTR("ForceLTRRefresh")));
		CHECK(CFEQ(kVTProfileLevel_H264_ConstrainedBaseline_AutoLevel, CFSTR("H264_ConstrainedBaseline_AutoLevel")));
		CHECK(CFEQ(kVTProfileLevel_H264_ConstrainedHigh_AutoLevel, CFSTR("H264_ConstrainedHigh_AutoLevel")));
		CHECK(CFEQ(kVTSampleAttachmentKey_RequireLTRAcknowledgementToken, CFSTR("RequireLTRAcknowledgementToken")));
		CHECK([AVVideoCodecTypeH264 isEqualToString:@"avc1"]);
		CHECK([AVVideoAllowFrameReorderingKey isEqualToString:@"AllowFrameReordering"]);
		CHECK([AVVideoExpectedSourceFrameRateKey isEqualToString:@"ExpectedFrameRate"]);
		CHECK([AVVideoProfileLevelKey isEqualToString:@"ProfileLevel"]);
		CHECK([AVVideoProfileLevelH264BaselineAutoLevel isEqualToString:@"H264_Baseline_AutoLevel"]);
		CHECK([UNErrorDomain isEqualToString:@"UNErrorDomain"]);
		CHECK([CSSearchableItemActionType isEqualToString:@"com.apple.corespotlightitem"]);
		CHECK([CSSearchableItemActivityIdentifier isEqualToString:@"kCSSearchableItemActivityIdentifier"]);
		CHECK([CSIndexErrorDomain isEqualToString:@"CSIndexErrorDomain"]);

		// AVAudioApplication: one shared instance; the mute state round-trips
		AVAudioApplication *app = [AVAudioApplication sharedInstance];
		CHECK(app == [AVAudioApplication sharedInstance]);
		CHECK([AVAudioApplicationInputMuteStateChangeNotification isEqualToString:@"AVAudioApplicationInputMuteStateChangeNotification"]);
		CHECK([AVAudioApplicationMuteStateKey isEqualToString:@"AVAudioApplicationMuteStateKey"]);
		AVAudioApplicationRecordPermission permission = app.recordPermission;
		CHECK(permission == AVAudioApplicationRecordPermissionUndetermined || permission == AVAudioApplicationRecordPermissionDenied
			|| permission == AVAudioApplicationRecordPermissionGranted);
		// muting needs a mute state change handler first (paramErr without one)
		NSError *muteError = nil;
		CHECK(![app setInputMuted:YES error:&muteError]);
		CHECK([muteError.domain isEqualToString:NSOSStatusErrorDomain] && muteError.code == -50);
		CHECK([app setInputMuteStateChangeHandler:^BOOL(BOOL inputShouldBeMuted) { return YES; } error:nil]);
		CHECK([app setInputMuted:YES error:nil] && app.inputMuted);
		CHECK([app setInputMuted:NO error:nil] && !app.inputMuted);
		CHECK([app setInputMuteStateChangeHandler:nil error:nil]);

		// CoreGraphics: a display without a mirror set is its own primary display
		CGDirectDisplayID main = CGMainDisplayID();
		if (main != kCGNullDirectDisplay)
			CHECK(CGDisplayPrimaryDisplay(main) == main);
		CHECK(CGDisplayPrimaryDisplay(12345) == 0xFFFFFFFF);
		CHECK(CFEQ(kCGSessionUserNameKey, CFSTR("kCGSSessionUserNameKey")));
		CHECK(CFEQ(kCGSessionUserIDKey, CFSTR("kCGSSessionUserIDKey")));
		CHECK(CFEQ(kCGSessionOnConsoleKey, CFSTR("kCGSSessionOnConsoleKey")));
		CHECK(CFEQ(kCGSessionLoginDoneKey, CFSTR("kCGSessionLoginDoneKey")));
		CHECK(CFEQ(kCGSessionConsoleSetKey, CFSTR("kCGSSessionConsoleSetKey")));
		NSDictionary *session = CFBridgingRelease(CGSessionCopyCurrentDictionary());
		CHECK([session[(__bridge NSString *) kCGSessionUserIDKey] intValue] == (int) getuid());
		CHECK([session[(__bridge NSString *) kCGSessionUserNameKey] length] > 0);

		// CoreVideo: a buffer created without extended pixels has none
		CVPixelBufferRef buffer = NULL;
		CVPixelBufferCreate(NULL, 16, 16, kCVPixelFormatType_32BGRA, NULL, &buffer);
		size_t l = 9, r = 9, t = 9, b = 9;
		CVPixelBufferGetExtendedPixels(buffer, &l, &r, &t, &b);
		CHECK(l == 0 && r == 0 && t == 0 && b == 0);
		CVPixelBufferRelease(buffer);

		// SystemConfiguration: a list of services, each with an id
		SCPreferencesRef prefs = SCPreferencesCreate(NULL, CFSTR("teams-imported-apis"), NULL);
		CFArrayRef services = SCNetworkServiceCopyAll(prefs);
		CHECK(services != NULL);
		for (CFIndex i = 0; services != NULL && i < CFArrayGetCount(services); i++) {
			SCNetworkServiceRef service = (SCNetworkServiceRef) CFArrayGetValueAtIndex(services, i);
			CHECK(CFGetTypeID(service) == SCNetworkServiceGetTypeID());
			CHECK(SCNetworkServiceGetServiceID(service) != NULL);
		}
		CHECK(SCNetworkServiceGetTypeID() != 0);
		if (services) CFRelease(services);
		if (prefs) CFRelease(prefs);

		// CoreSpotlight: an item without an identifier gets a UUID and expires in about 30 days
		CSSearchableItemAttributeSet *attributes = [[CSSearchableItemAttributeSet alloc] init];
		attributes.title = @"Title";
		attributes.contentType = @"public.content";
		CSSearchableItem *item = [[CSSearchableItem alloc] initWithUniqueIdentifier:nil domainIdentifier:@"chats" attributeSet:attributes];
		CHECK([[NSUUID alloc] initWithUUIDString:item.uniqueIdentifier] != nil);
		CHECK([item.domainIdentifier isEqualToString:@"chats"] && [item.attributeSet.title isEqualToString:@"Title"]);
		NSTimeInterval untilExpiry = [item.expirationDate timeIntervalSinceNow];
		CHECK(untilExpiry > 29.9 * 86400 && untilExpiry < 31.1 * 86400);
		item.expirationDate = nil;
		CHECK(item.expirationDate != nil);
		CSSearchableIndex *index = [[CSSearchableIndex alloc] initWithName:@"teams-imported-apis" protectionClass:nil];
		CHECK(index != nil);
		if (![CSSearchableIndex isIndexingAvailable]) {
			dispatch_semaphore_t done = dispatch_semaphore_create(0);
			__block NSError *indexError = nil;
			[index indexSearchableItems:@[ item ] completionHandler:^(NSError *error) {
				indexError = error;
				dispatch_semaphore_signal(done);
			}];
			CHECK(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) == 0);
			CHECK([indexError.domain isEqualToString:CSIndexErrorDomain] && indexError.code == CSIndexErrorCodeIndexingUnsupported);
		}

		// MetricKit and Intents
		CHECK([MXMetricManager sharedManager] == [MXMetricManager sharedManager]);
		CHECK([MXMetricManager sharedManager].pastPayloads != nil);
		INFocusStatusCenter *focus = [INFocusStatusCenter defaultCenter];
		CHECK(focus == [INFocusStatusCenter defaultCenter]);
		CHECK(focus.focusStatus != nil);
		CHECK(focus.authorizationStatus <= INFocusStatusAuthorizationStatusAuthorized);

		// CoreML: a model asset from data that is not a model fails with an error
		NSError *modelError = nil;
		CHECK([MLModelAsset modelAssetWithSpecificationData:[NSData data] error:&modelError] == nil && modelError != nil);
	}
	printf(failures ? "FAILED\n" : "PASSED\n");
	return failures != 0;
}
