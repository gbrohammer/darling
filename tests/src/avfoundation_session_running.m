/*
 This file is part of Darling.

 Copyright (C) 2026 Darling Developers

 Darling is free software: you can redistribute it and/or modify
 it under the terms of the GNU General Public License as published by
 the Free Software Foundation, either version 3 of the License, or
 (at your option) any later version.

 Darling is distributed in the hope that it will be useful,
 but WITHOUT ANY WARRANTY; without even the implied warranty of
 MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 GNU General Public License for more details.

 You should have received a copy of the GNU General Public License
 along with Darling.  If not, see <http://www.gnu.org/licenses/>.
*/

// How a capture session tells it runs, as on macOS 27.2.1 (a session without inputs runs too): observers of
// "running" hear 0 -> 1 on the thread that calls startRunning, before it returns, and 1 -> 0 for
// stopRunning; AVCaptureSessionDidStartRunningNotification and ...DidStopRunningNotification come after the
// call (made on the main thread) has returned, on the main thread, also when the session was started on another
// thread (then possibly before that call returns). Microsoft
// Teams' capturer registers for them and takes frames only once it has heard its session runs.
// Prints PASS/FAIL lines; the exit code is the number of failures.
#import <AVFoundation/AVFoundation.h>
#include <pthread.h>
#include <stdio.h>

static int failures;
#define CHECK(cond, ...) do { if (cond) printf("PASS: "); else { printf("FAIL: "); failures++; } printf(__VA_ARGS__); printf("\n"); } while (0)

@interface RunningObserver : NSObject
@property (atomic) int changes;
@property (atomic) BOOL lastValue;
@property (atomic) BOOL onCallingThread;
@property (atomic) pthread_t callingThread;
@end

@implementation RunningObserver
- (void) observeValueForKeyPath: (NSString *) keyPath ofObject: (id) object change: (NSDictionary *) change
                        context: (void *) context {
	self.changes++;
	self.lastValue = [change[NSKeyValueChangeNewKey] boolValue];
	self.onCallingThread = pthread_equal(pthread_self(), self.callingThread);
}
@end

static void spin(double seconds) {
	[[NSRunLoop mainRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: seconds]];
}

int main(void) {
	setvbuf(stdout, NULL, _IONBF, 0);
	@autoreleasepool {
		AVCaptureSession *session = [[AVCaptureSession alloc] init];
		RunningObserver *observer = [[RunningObserver alloc] init];
		[session addObserver: observer forKeyPath: @"running"
		             options: NSKeyValueObservingOptionNew context: NULL];
		__block int started = 0, stopped = 0;
		__block BOOL startedOnMain = NO, stoppedOnMain = NO;
		__block BOOL startedInsideCall = NO;
		__block BOOL insideCall = NO;
		id startToken = [[NSNotificationCenter defaultCenter] addObserverForName: AVCaptureSessionDidStartRunningNotification
		                                                                  object: session queue: nil
		                                                              usingBlock: ^(NSNotification *note) {
			started++;
			startedOnMain = pthread_main_np();
			startedInsideCall = insideCall;
		}];
		id stopToken = [[NSNotificationCenter defaultCenter] addObserverForName: AVCaptureSessionDidStopRunningNotification
		                                                                 object: session queue: nil
		                                                             usingBlock: ^(NSNotification *note) {
			stopped++;
			stoppedOnMain = pthread_main_np();
		}];

		// Started on another thread.
		__block BOOL kvoBeforeReturn = NO;
		dispatch_semaphore_t done = dispatch_semaphore_create(0);
		dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
			observer.callingThread = pthread_self();
			insideCall = YES;
			[session startRunning];
			insideCall = NO;
			kvoBeforeReturn = observer.changes == 1;
			dispatch_semaphore_signal(done);
		});
		while (dispatch_semaphore_wait(done, DISPATCH_TIME_NOW) != 0)
			spin(0.01);
		CHECK(session.running, "the session runs after startRunning");
		CHECK(kvoBeforeReturn && observer.lastValue && observer.onCallingThread,
		      "\"running\" 0 -> 1 is observed on the starting thread before startRunning returns (%d changes)", observer.changes);
		spin(0.5);
		CHECK(started == 1 && startedOnMain, "DidStartRunning is posted once, on the main thread (%d, main %d)",
		      started, startedOnMain);

		observer.callingThread = pthread_self();
		[session stopRunning];
		CHECK(observer.changes == 2 && !observer.lastValue && observer.onCallingThread,
		      "\"running\" 1 -> 0 is observed on the stopping thread before stopRunning returns");
		CHECK(stopped == 0, "DidStopRunning has not been posted when stopRunning returns");
		spin(0.5);
		CHECK(stopped == 1 && stoppedOnMain, "DidStopRunning is posted once, on the main thread");

		[session startRunning];
		[session startRunning];
		spin(0.3);
		CHECK(observer.changes == 3 && started == 2, "starting a running session again reports nothing");
		[session stopRunning];
		spin(0.3);

		[session removeObserver: observer forKeyPath: @"running"];
		[[NSNotificationCenter defaultCenter] removeObserver: startToken];
		[[NSNotificationCenter defaultCenter] removeObserver: stopToken];
	}
	printf(failures ? "FAILED %d\n" : "ALL PASSED\n", failures);
	return failures;
}
