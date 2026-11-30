// Copyright (C) 2026 Lubos Dolezel
//
// ScreenCaptureKit over the desktop's ScreenCast portal (PipeWire), what can be checked without the portal's
// dialog: shareable content completes asynchronously, with the displays and no error; an output is required;
// stopping a stream that never started fails with SCStreamErrorAttemptToStopStreamState; configuration objects
// keep the values apps set on them. (Starting a stream asks the user through the desktop's dialog.)
// It replaces screencapturekit_declined.m, written when ScreenCaptureKit declined every request.
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <dispatch/dispatch.h>
#include <stdio.h>

static int failures;

#define CHECK(cond) do { if (!(cond)) { printf("FAIL: %s (line %d)\n", #cond, __LINE__); failures++; } } while (0)

int main(void)
{
	@autoreleasepool {
		dispatch_semaphore_t sem = dispatch_semaphore_create(0);
		__block SCShareableContent* content = nil;
		__block NSError* error = (NSError*) 1;
		__block BOOL calledInline = YES;
		__block BOOL returned = NO;

		[SCShareableContent getShareableContentWithCompletionHandler:^(SCShareableContent* c, NSError* e) {
			calledInline = !returned;
			content = [c retain];
			error = [e retain];
			dispatch_semaphore_signal(sem);
		}];
		returned = YES;

		long timedOut = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
		CHECK(timedOut == 0);
		CHECK(!calledInline);
		CHECK(error == nil);
		CHECK(content != nil);
		CHECK([[content displays] count] >= 1);
		SCDisplay* display = [[content displays] firstObject];
		CHECK(display == nil || (display.width > 0 && display.height > 0 && display.displayID != 0));
		[content release];

		SCStreamConfiguration* config = [[SCStreamConfiguration alloc] init];
		SCContentFilter* filter = display ? [[SCContentFilter alloc] initWithDisplay:display excludingWindows:@[]] : nil;
		SCStream* stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:nil];

		// An output is required.
		NSError* addError = nil;
		CHECK(![stream addStreamOutput:nil type:SCStreamOutputTypeScreen sampleHandlerQueue:nil error:&addError]);
		CHECK([[addError domain] isEqualToString:SCStreamErrorDomain]);
		CHECK([addError code] == SCStreamErrorInvalidParameter);

		// A stream that never started cannot be stopped; completion handlers are optional.
		__block NSError* stopError = nil;
		[stream stopCaptureWithCompletionHandler:^(NSError* e) {
			stopError = [e retain];
			dispatch_semaphore_signal(sem);
		}];
		timedOut = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
		CHECK(timedOut == 0);
		CHECK([stopError code] == SCStreamErrorAttemptToStopStreamState);
		[stopError release];
		[stream stopCaptureWithCompletionHandler:nil];

		// Properties round-trip.
		config.width = 640;
		config.height = 480;
		config.showsCursor = YES;
		config.queueDepth = 5;
		CHECK(config.width == 640 && config.height == 480);
		CHECK(config.showsCursor == YES);
		CHECK(config.queueDepth == 5);

		[stream release];
		[filter release];
		[config release];
		dispatch_release(sem);
	}

	if (failures) {
		return 1;
	}
	puts("OK");
	return 0;
}
