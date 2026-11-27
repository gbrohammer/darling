// Copyright (C) 2026 Darling Developers
//
// Constants and classes that programs built against the macOS SDK import
// (Electron 45 / Chromium 156 cannot be loaded without them). Linking this
// test checks that each library exports them; it then checks the values that
// public sources fix:
// - the AuthenticationServices public key credential constants are the W3C
//   Web Authentication strings they stand for (UserVerificationRequirement,
//   AttestationConveyancePreference): https://www.w3.org/TR/webauthn-3/
// - the NSAccessibility search keys are the strings WebKit's
//   CocoaAccessibilityConstants.h uses for the same keys, as observed on
//   macOS 27.2.1 (AXDirectionPrevious included);
// - NSUserActivity bound through CoreServices (where the SDK puts it) is the
//   class Foundation implements, not a second class.

#import <AppKit/AppKit.h>
#import <AuthenticationServices/AuthenticationServices.h>
#import <MediaPlayer/MediaPlayer.h>
#import <VideoToolbox/VideoToolbox.h>
#include <dlfcn.h>
#include <objc/runtime.h>
#include <stdio.h>

static int failures;
#define CHECK(c) do { if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); failures++; } } while (0)

int main(void)
{
	@autoreleasepool {
		const CFStringRef vt[] = {
			kVTCompressionPropertyKey_ContentLightLevelInfo, kVTCompressionPropertyKey_HDRMetadataInsertionMode,
			kVTHDRMetadataInsertionMode_None, kVTHDRMetadataInsertionMode_Auto,
			kVTCompressionPropertyKey_OutputBitDepth, kVTCompressionPropertyKey_PixelTransferProperties,
			kVTCompressionPropertyKey_ReferenceBufferCount, kVTProfileLevel_HEVC_Main42210_AutoLevel,
			kVTCompressionPropertyKey_CalculateMeanSquaredError, kVTSampleAttachmentKey_QualityMetrics,
			kVTSampleAttachmentQualityMetricsKey_LumaMeanSquaredError,
			kVTSampleAttachmentQualityMetricsKey_ChromaBlueMeanSquaredError,
			kVTSampleAttachmentQualityMetricsKey_ChromaRedMeanSquaredError,
		};
		for (size_t i = 0; i < sizeof vt / sizeof vt[0]; i++)
			CHECK(vt[i] != NULL && CFStringGetLength(vt[i]) > 0);
		// values observed on macOS 27.2.1
		CHECK(CFEqual(kVTHDRMetadataInsertionMode_None, CFSTR("HDRMetadataInsertionMode_None")));
		CHECK(CFEqual(kVTHDRMetadataInsertionMode_Auto, CFSTR("HDRMetadataInsertionMode_Auto")));
		CHECK(CFEqual(kVTCompressionPropertyKey_ReferenceBufferCount, CFSTR("ReferenceBufferCount")));
		CHECK([ASAuthorizationErrorDomain isEqualToString:@"com.apple.AuthenticationServices.AuthorizationError"]);

		CHECK(MPNowPlayingInfoPropertyCurrentPlaybackDate.length > 0);

		CHECK(ASAuthorizationErrorDomain.length > 0);
		CHECK([ASAuthorizationPublicKeyCredentialUserVerificationPreferencePreferred isEqualToString:@"preferred"]);
		CHECK([ASAuthorizationPublicKeyCredentialUserVerificationPreferenceRequired isEqualToString:@"required"]);
		CHECK([ASAuthorizationPublicKeyCredentialUserVerificationPreferenceDiscouraged isEqualToString:@"discouraged"]);
		CHECK([ASAuthorizationPublicKeyCredentialAttestationKindNone isEqualToString:@"none"]);
		CHECK([ASAuthorizationPublicKeyCredentialAttestationKindDirect isEqualToString:@"direct"]);
		CHECK([ASAuthorizationPublicKeyCredentialAttestationKindIndirect isEqualToString:@"indirect"]);
		CHECK([ASAuthorizationPublicKeyCredentialAttestationKindEnterprise isEqualToString:@"enterprise"]);

		CHECK([NSAccessibilitySearchCurrentElementKey isEqualToString:@"AXStartElement"]);
		CHECK([NSAccessibilitySearchDirectionKey isEqualToString:@"AXDirection"]);
		CHECK([NSAccessibilitySearchIdentifiersKey isEqualToString:@"AXSearchKey"]);
		CHECK([NSAccessibilitySearchResultsLimitKey isEqualToString:@"AXResultsLimit"]);
		CHECK([NSAccessibilitySearchTextKey isEqualToString:@"AXSearchText"]);
		CHECK([NSAccessibilitySearchDirectionNext isEqualToString:@"AXDirectionNext"]);
		CHECK([NSAccessibilitySearchDirectionPrevious isEqualToString:@"AXDirectionPrevious"]);

		void *coreServices = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW);
		CHECK(coreServices != NULL);
		void *viaCoreServices = coreServices ? dlsym(coreServices, "OBJC_CLASS_$_NSUserActivity") : NULL;
		CHECK(viaCoreServices != NULL);
		CHECK(viaCoreServices == (void *) objc_getClass("NSUserActivity"));
	}
	printf(failures ? "FAILED\n" : "PASSED\n");
	return failures != 0;
}
